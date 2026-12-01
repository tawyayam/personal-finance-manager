import "server-only";

import { revalidatePath } from "next/cache";
import { z } from "zod";
import { financialWriteError, revalidateCoreActivity, type CoreResult } from "@/features/core/actions";
import { amountInputSchema } from "@/features/setup/model";
import { createRequestAuthClient, getAuthConfig, getGoogleSessionUser } from "@/lib/supabase/server";
import { movementDraft, type EntrustedKind } from "./model";

export type EntrustedOperation = {
  arrangement: string; version: string;
} & (
  | { operation: "create" | "edit"; transaction: string; kind: EntrustedKind }
  | { operation: "void"; transaction: string }
  | { operation: "opening" }
);

const liabilityDetail = z.object({ counterparty: z.string(), date: z.iso.date() });
function liabilityError(message: string, details: string | null) {
  try {
    const parsed = liabilityDetail.safeParse(JSON.parse(details ?? ""));
    if (parsed.success) return message + " (" + parsed.data.counterparty + "، " + parsed.data.date + ").";
  } catch {
    // The short message is sufficient when no date or counterparty can be shown.
  }
  return message + ".";
}

export async function saveEntrusted(subject: string, command: EntrustedOperation, values: Record<string, string>): Promise<CoreResult> {
  const config = getAuthConfig();
  if (!config) return { message: "الحفظ غير متاح الآن. حاول مرة أخرى لاحقًا." };
  const client = await createRequestAuthClient(config, true);
  if ((await getGoogleSessionUser(client)) !== subject) {
    return { message: "سجّل الدخول بحساب Google الذي بدأت به، ثم عد إلى هذه الصفحة للحفظ.", sessionExpired: true };
  }

  let payload: Record<string, string | boolean> = {};
  if (command.operation === "opening") {
    const amount = amountInputSchema.safeParse(values.amount);
    if (!amount.success) return { message: "راجع مبلغ الأمانة الافتتاحي.", fields: { amount: amount.error.issues[0].message } };
    payload = { amount_baisa: amount.data };
  }
  if (command.operation === "create" || command.operation === "edit") {
    const canChangeKind = command.operation === "edit" && command.kind !== "entrusted_initial";
    const parsed = movementDraft.safeParse({ ...values, kind: canChangeKind ? values.kind : command.kind });
    if (!parsed.success) return { message: "راجع الحقول المحددة قبل الحفظ.",
      fields: Object.fromEntries(parsed.error.issues.map((issue) => [issue.path.join("."), issue.message])) };
    if (command.operation === "create" && parsed.data.kind === "entrusted_initial" && !parsed.data.counterparty) {
      return { message: "أدخل اسم صاحب الأمانة.", fields: { counterparty: "أدخل اسم صاحب الأمانة." } };
    }
    const { amount, ...movement } = parsed.data;
    payload = { ...movement, amount_baisa: amount };
    if (parsed.data.kind === "entrusted_use") payload.authorized = true;
  }

  const { data, error } = await client.rpc("save_entrusted_movement", {
    operation: command.operation, arrangement_key: command.arrangement,
    transaction_key: "transaction" in command ? command.transaction : null,
    expected_version: command.version, payload,
  });
  if (error?.code === "P6001") return { message: liabilityError(
    "تحقّق من تاريخ بدء الأمانة والحركات المرتبطة بها قبل تغيير هذا السجل", error.details,
  ) };
  if (error?.code === "P6002") return { message: liabilityError(
    "يؤدي هذا التغيير إلى تجاوز مبلغ الأمانة القائم في نهاية اليوم", error.details,
  ) };
  if (error?.code === "P6003") return { message: "أكّد أن الدفع يسوّي مبلغًا مستحقًا لصاحب الأمانة." };
  const failure = financialWriteError(error);
  if (failure) return failure;
  const saved = z.guid().safeParse(data);
  if (error || !saved.success) return { message: "تعذّر تأكيد الحفظ. حاول مرة أخرى." };
  revalidateCoreActivity();
  if (command.operation === "opening") revalidatePath("/setup");
  return { id: saved.data };
}
