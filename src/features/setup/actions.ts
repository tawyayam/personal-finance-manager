import "server-only";

import { createRequestAuthClient, getAuthConfig, getGoogleSessionUser } from "@/lib/supabase/server";
import { savedSetupSchema, setupDraftSchema, workspaceVersionSchema, type SavedSetup } from "./model";

export type SetupResult =
  | { saved: SavedSetup; alreadyFinalized: boolean }
  | { message: string; sessionExpired?: boolean; fields?: Record<string, string> };

export async function finalizeSetup(originalSubject: string, draft: unknown, version: unknown): Promise<SetupResult> {
  const config = getAuthConfig();
  if (!config) return { message: "إعداد مساحة العمل غير متاح حاليًا. حاول مرة أخرى لاحقًا." };

  const client = await createRequestAuthClient(config, true);
  const subject = await getGoogleSessionUser(client);
  if (!subject) {
    return { message: "انتهت جلستك. سجّل الدخول مجددًا، ثم عد إلى هذه الصفحة للحفظ.", sessionExpired: true };
  }
  if (subject !== originalSubject) {
    return { message: "هذا الإعداد يخص حساب Google آخر. سجّل الدخول بالحساب الذي بدأت به، ثم عد إلى هذه الصفحة.", sessionExpired: true };
  }

  const parsedVersion = workspaceVersionSchema.safeParse(version);
  if (!parsedVersion.success) return { message: "تعذّر التحقّق من نسخة إعدادك. افتح الإعداد في تبويب جديد للتحقّق من آخر حالة محفوظة." };

  const parsed = setupDraftSchema.safeParse(draft);
  if (!parsed.success) {
    const fields = Object.fromEntries(parsed.error.issues.map((issue) => [issue.path.join("."), issue.message]));
    return { message: "راجع الحقول المحددة قبل الحفظ.", fields };
  }

  const { data, error } = await client.rpc("finalize_workspace_setup", {
    payload: parsed.data,
    expected_version: parsedVersion.data,
  });

  if (error?.code === "42501" || error?.code === "PGRST301") {
    return { message: "تعذّر التحقّق من جلستك. سجّل الدخول مجددًا، ثم عد إلى هذه الصفحة.", sessionExpired: true };
  }
  if (error?.code === "PT409") {
    return { message: "تغيّرت حالة الإعداد. افتح صفحة الإعداد في تبويب جديد للتحقّق من آخر حالة محفوظة." };
  }
  if (error?.code === "PT422") {
    return { message: "مجموع المخصصات يتجاوز الأموال المتاحة. راجع المبالغ في خطوة الالتزامات والمخصصات." };
  }
  if (error && /^(22|23)/.test(error.code)) {
    return { message: "تعذّر التحقّق من أحد مبالغ الافتتاح أو تواريخه أو ارتباطاته. راجع السجلات قبل إعادة الحفظ." };
  }

  const saved = savedSetupSchema.safeParse(data);
  if (error || !saved.success) {
    return { message: "تعذّر تأكيد الحفظ. حاول مرة أخرى للتحقّق من حالة الإعداد." };
  }
  return { saved: saved.data, alreadyFinalized: data?.already_finalized === true };
}
