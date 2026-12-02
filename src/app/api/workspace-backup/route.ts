import { createHash } from "node:crypto";
import { z } from "zod";
import {
  backupBucket, backupExportFileName, backupFileName, backupMaxBytes, backupMaxMiB,
  backupPreviewSchema, backupSchema, restoreResultSchema,
} from "@/features/backup/model";
import { workspaceVersionSchema } from "@/features/setup/model";
import { createRequestAuthClient, getAuthConfig, getGoogleSessionUser } from "@/lib/supabase/server";

export const maxDuration = 60;

const headers = { "Cache-Control": "private, no-store" };
const digest = z.string().regex(/^[0-9a-f]{64}$/);
const requestSchema = z.discriminatedUnion("operation", [
  z.strictObject({ operation: z.literal("upload"), size: z.number().int().positive().max(backupMaxBytes) }),
  z.strictObject({ operation: z.literal("preview"), fileDigest: digest }),
  z.strictObject({
    operation: z.literal("restore"), fileDigest: digest, workspaceVersion: workspaceVersionSchema,
    previewDigest: digest, confirmed: z.literal(true),
  }),
  z.strictObject({ operation: z.literal("discard"), fileDigest: digest }),
]);

function problem(message: string, status: number) {
  return Response.json({ message }, { status, headers });
}

async function authenticate() {
  const config = getAuthConfig();
  if (!config) return null;
  const client = await createRequestAuthClient(config, true);
  const owner = await getGoogleSessionUser(client);
  return owner ? { client, owner, origin: config.appUrl } : null;
}

async function readBytes(stream: ReadableStream<Uint8Array> | null, max: number) {
  if (!stream) return null;
  const reader = stream.getReader();
  const chunks: Uint8Array[] = [];
  let size = 0;
  try {
    for (;;) {
      const { value, done } = await reader.read();
      if (done) return Buffer.concat(chunks, size);
      size += value.byteLength;
      if (size > max) {
        await reader.cancel();
        return null;
      }
      chunks.push(value);
    }
  } finally {
    reader.releaseLock();
  }
}

function parseJson(bytes: Uint8Array): unknown {
  return JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(bytes));
}

export async function GET() {
  const session = await authenticate();
  if (!session) return problem("سجّل الدخول لتنزيل نسخة من بياناتك.", 401);

  const { data, error } = await session.client.rpc("export_workspace_backup");
  if (error) return problem("تعذّر تصدير البيانات. حاول مرة أخرى.", 502);
  if (data?.opening_date === null) return problem("أكمل إعداد مساحة العمل لتصدير بياناتها.", 409);

  const parsed = backupSchema.safeParse(data);
  if (!parsed.success) return problem("تعذّر إنشاء نسخة صالحة من بيانات مساحة العمل.", 502);

  const json = JSON.stringify(parsed.data);
  if (Buffer.byteLength(json, "utf8") > backupMaxBytes) {
    return problem(
      `يتجاوز حجم النسخة الاحتياطية لمساحة العمل الحدّ المدعوم (${backupMaxMiB} ميبيبايت)، لذلك لا يمكن تصديرها. تواصل مع مسؤول التطبيق للمساعدة.`,
      413,
    );
  }

  const bytes = new TextEncoder().encode(json);
  let offset = 0;
  const stream = new ReadableStream<Uint8Array>({
    pull(controller) {
      const end = Math.min(offset + 65536, bytes.length);
      controller.enqueue(bytes.subarray(offset, end));
      offset = end;
      if (offset === bytes.length) controller.close();
    },
  });
  return new Response(stream, {
    headers: {
      ...headers,
      "Content-Type": "application/json; charset=utf-8",
      "Content-Disposition": `attachment; filename="${backupExportFileName}"`,
      "X-Content-Type-Options": "nosniff",
    },
  });
}

export async function POST(request: Request) {
  const session = await authenticate();
  if (!session) return problem("انتهت الجلسة. سجّل الدخول وحاول مرة أخرى.", 401);
  if (request.headers.get("Origin") !== session.origin) return problem("تعذّر التحقق من مصدر الطلب.", 403);

  const raw = await readBytes(request.body, 2048).catch(() => null);
  let input: unknown;
  try {
    input = raw && parseJson(raw);
  } catch {
    return problem("طلب النسخة الاحتياطية غير صالح.", 400);
  }
  const parsed = requestSchema.safeParse(input);
  if (!parsed.success) return problem("طلب النسخة الاحتياطية غير صالح.", 400);

  const action = parsed.data;
  const path = session.owner + "/" + backupFileName;
  const bucket = session.client.storage.from(backupBucket);
  if (action.operation === "upload") {
    const { error: removalError } = await bucket.remove([path]);
    if (removalError) return problem("تعذّر تجهيز مكان رفع النسخة. حاول مرة أخرى.", 502);
    const { data: upload, error } = await bucket.createSignedUploadUrl(path);
    if (error || !upload) return problem("تعذّر تجهيز رفع النسخة. حاول مرة أخرى.", 502);
    return Response.json({ uploadUrl: upload.signedUrl }, { headers });
  }

  const { data: download, error: downloadError } = await bucket.download(path, {}, { cache: "no-store" }).asStream();
  if (downloadError || !download) return problem("النسخة المرفوعة غير متاحة. اختر الملف وارفعه مرة أخرى.", 409);
  const bytes = await readBytes(download, backupMaxBytes).catch(() => null);
  if (!bytes) return problem("تعذّرت قراءة الملف أو تجاوز حجمه الحد المدعوم.", 413);
  if (createHash("sha256").update(bytes).digest("hex") !== action.fileDigest) {
    return problem("تغيّر الملف المرفوع. اختر الملف واعرض معاينة جديدة.", 409);
  }
  if (action.operation === "discard") {
    const { error } = await bucket.remove([path]);
    return error ? problem("تعذّر إزالة الملف المرفوع.", 502) : Response.json({ discarded: true }, { headers });
  }

  let imported: unknown;
  try {
    imported = parseJson(bytes);
  } catch {
    return problem("تعذّرت قراءة الملف. اختر نسخة JSON صالحة.", 422);
  }
  if (imported && typeof imported === "object" && "format_version" in imported && imported.format_version !== 1) {
    return problem("إصدار النسخة الاحتياطية غير مدعوم.", 422);
  }
  const backup = backupSchema.safeParse(imported);
  if (!backup.success) return problem("الملف غير مكتمل أو يحتوي على قيم أو روابط غير صالحة.", 422);

  if (action.operation === "preview") {
    const { data, error } = await session.client.rpc("preview_workspace_backup", { payload: backup.data });
    if (error?.code === "PT422") return problem("تحتوي النسخة على سجلات أو أرصدة لا تتوافق مع قواعد مساحة العمل.", 422);
    const preview = backupPreviewSchema.safeParse(data);
    return !error && preview.success ? Response.json(preview.data, { headers })
      : problem("تعذّر عرض المعاينة. حاول مرة أخرى.", 502);
  }

  const { data, error } = await session.client.rpc("restore_workspace_backup", {
    payload: backup.data, expected_version: action.workspaceVersion, preview_digest: action.previewDigest, confirmed: action.confirmed,
  });
  if (error?.code === "PT409") {
    return problem(error.message === "Conflicting backup record"
      ? "تحتوي النسخة على معرّف متعارض. اختر نسخة أخرى."
      : "تغيّرت البيانات منذ المعاينة. اعرض معاينة جديدة قبل الاستبدال.", 409);
  }
  if (error?.code === "PT422") return problem("تعذّر التحقق من النسخة ولم يُطبّق الاستبدال.", 422);

  const restored = restoreResultSchema.safeParse(data);
  return !error && restored.success ? Response.json(restored.data, { headers })
    : problem("لم يصل تأكيد الاستعادة. أعد المحاولة للتحقق من النتيجة.", 502);
}
