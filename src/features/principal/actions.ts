import "server-only";

import { revalidatePath } from "next/cache";
import { z } from "zod";
import { financialWriteError, revalidateCoreActivity, type CoreResult } from "@/features/core/actions";
import { createRequestAuthClient, getAuthConfig, getGoogleSessionUser } from "@/lib/supabase/server";
import { movementDraft, openingDraft, originationDraft, principalSections, type PrincipalDirection, type PrincipalKind } from "./model";

export type PrincipalOperation = {
  direction: PrincipalDirection; arrangement: string; version: string;
} & (
  | { operation: "create" | "edit"; transaction: string; kind: PrincipalKind }
  | { operation: "void"; transaction: string }
  | { operation: "opening" }
);

const principalDetail = z.object({ counterparty: z.string(), date: z.iso.date() });

function withPrincipalDetail(message: string, details: string | null) {
  try {
    const parsed = principalDetail.safeParse(JSON.parse(details ?? ""));
    if (parsed.success) return message + " (" + parsed.data.counterparty + "، " + parsed.data.date + ").";
  } catch {
    // The main message also works when the optional details are absent.
  }
  return message + ".";
}

export async function savePrincipal(subject: string, command: PrincipalOperation, values: Record<string, string>): Promise<CoreResult> {
  const config = getAuthConfig();
  if (!config) return { message: "الحفظ غير متاح الآن. حاول مرة أخرى لاحقًا." };
  const client = await createRequestAuthClient(config, true);
  if ((await getGoogleSessionUser(client)) !== subject) {
    return { message: "سجّل الدخول بحساب Google الذي بدأت به، ثم عد إلى هذه الصفحة للحفظ.", sessionExpired: true };
  }

  let payload: Record<string, string | null | undefined> = {};
  if (command.operation === "opening") {
    const parsed = openingDraft.safeParse(values);
    if (!parsed.success) return { message: "راجع بيانات الافتتاح قبل الحفظ.",
      fields: Object.fromEntries(parsed.error.issues.map((issue) => [issue.path.join("."), issue.message])) };
    payload = { amount_baisa: parsed.data.amount, original_amount_baisa: parsed.data.original_amount || null,
      original_on: parsed.data.original_on || null };
  }
  if (command.operation === "create" || command.operation === "edit") {
    const isOrigination = command.kind === principalSections[command.direction].originationKind;
    const parsed = (isOrigination ? originationDraft : movementDraft).safeParse(values);
    if (!parsed.success) return { message: "راجع الحقول المحددة قبل الحفظ.",
      fields: Object.fromEntries(parsed.error.issues.map((issue) => [issue.path.join("."), issue.message])) };
    const { amount, ...movement } = parsed.data;
    payload = { ...movement, kind: command.kind, amount_baisa: amount };
    if (isOrigination) payload.due_on = values.due_on || null;
  }

  const { data, error } = await client.rpc("save_principal_movement", {
    operation: command.operation, direction: command.direction, arrangement_key: command.arrangement,
    transaction_key: "transaction" in command ? command.transaction : null,
    expected_version: command.version, payload,
  });
  if (error?.code === "P7001") return { message: withPrincipalDetail(
    "راجع تاريخ بدء الالتزام. يجب أن تليه الدفعات، ويجب إلغاء الدفعات المرتبطة قبل إلغاء المعاملة الأصلية", error.details,
  ) };
  if (error?.code === "P7002") return { message: withPrincipalDetail(
    "يؤدي هذا التغيير إلى تجاوز أصل المبلغ المستحق في نهاية اليوم", error.details,
  ) };
  if (error?.code === "P7003") return { message: "يجب ألا يتجاوز المبلغ الافتتاحي المبلغ الأصلي المسجّل.",
    fields: { amount: "راجع المبلغ الافتتاحي." } };
  if (error?.code === "P7004") return { message: "يجب أن يكون التاريخ الأصلي في تاريخ الافتتاح أو قبله.",
    fields: { original_on: "راجع التاريخ الأصلي." } };
  const failure = financialWriteError(error);
  if (failure) return failure;
  const saved = z.guid().safeParse(data);
  if (error || !saved.success) return { message: "تعذّر تأكيد الحفظ. حاول مرة أخرى." };
  revalidateCoreActivity();
  if (command.operation === "opening") revalidatePath("/setup");
  return { id: saved.data };
}
