import "server-only";

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import { z } from "zod";
import { financialWriteError, revalidateCoreActivity, type CoreResult } from "@/features/core/actions";
import { pageSize } from "@/features/core/model";
import { createRequestAuthClient, getAuthConfig, getGoogleSessionUser } from "@/lib/supabase/server";
import { goalDraft, newGoalDraft, openingDraft, savingsMovementDraft, savingsWorkspaceSchema, type SavingsKind } from "./model";

export type SavingsOperation = { goal: string; version: string } & (
  | { operation: "create-goal" | "details" | "opening" | "archive" }
  | { operation: "create" | "edit"; transaction: string; kind: SavingsKind }
  | { operation: "void"; transaction: string }
);

export async function loadSavingsWorkspace(goal?: string, page = 1) {
  const config = getAuthConfig();
  if (!config) redirect("/login");
  const client = await createRequestAuthClient(config);
  const subject = await getGoogleSessionUser(client);
  if (!subject) redirect("/login");
  const { data, error } = await client.rpc("get_savings_workspace", {
    goal_key: goal ?? null, page_offset: (page - 1) * pageSize,
  });
  if (error?.code === "P5002") redirect("/setup");
  if (error?.code === "42501" || error?.code === "PGRST301") redirect("/login");
  const parsed = savingsWorkspaceSchema.safeParse(data);
  return !error && parsed.success ? { subject, workspace: parsed.data } : null;
}

function invalidDraft(error: z.ZodError) {
  return { message: "راجع الحقول المحددة قبل الحفظ.",
    fields: Object.fromEntries(error.issues.map((issue) => [issue.path.join("."), issue.message])) };
}

function datedError(message: string, details: string | null) {
  try {
    const date = z.object({ date: z.iso.date() }).safeParse(JSON.parse(details ?? ""));
    if (date.success) return message + " (" + date.data.date + ").";
  } catch {
    // The date is optional in error responses.
  }
  return message + ".";
}

export async function saveSavings(subject: string, command: SavingsOperation, values: Record<string, string>): Promise<CoreResult> {
  const config = getAuthConfig();
  if (!config) return { message: "الحفظ غير متاح الآن. حاول مرة أخرى لاحقًا." };
  const client = await createRequestAuthClient(config, true);
  if ((await getGoogleSessionUser(client)) !== subject) {
    return { message: "سجّل الدخول بحساب Google الذي بدأت به، ثم عد إلى هذه الصفحة للحفظ.", sessionExpired: true };
  }

  let payload: Record<string, string | null> = {};
  if (command.operation === "create-goal" || command.operation === "details") {
    const schema = command.operation === "create-goal" ? newGoalDraft : goalDraft;
    const parsed = schema.safeParse(values);
    if (!parsed.success) return invalidDraft(parsed.error);
    payload = { name: parsed.data.name, target_baisa: parsed.data.target || null, target_on: parsed.data.target_on || null };
    if (command.operation === "create-goal") payload.started_on = values.started_on;
  } else if (command.operation === "opening") {
    const parsed = openingDraft.safeParse(values);
    if (!parsed.success) return invalidDraft(parsed.error);
    payload = { amount_baisa: parsed.data.amount };
  } else if (command.operation === "create" || command.operation === "edit") {
    const parsed = savingsMovementDraft.safeParse(values);
    if (!parsed.success) return invalidDraft(parsed.error);
    const { amount, ...movement } = parsed.data;
    payload = { ...movement, kind: command.kind, amount_baisa: amount };
  }

  const args = { goal_key: command.goal, payload, expected_version: command.version };
  const { data, error } = "transaction" in command
    ? await client.rpc("save_savings_movement", { ...args, operation: command.operation, transaction_key: command.transaction })
    : await client.rpc("save_savings_goal", { ...args, operation: command.operation === "create-goal" ? "create" : command.operation });
  if (error?.code === "P8001") return { message: datedError(
    "يؤدي هذا التغيير إلى تحرير مبلغ أكبر من المخصّص للهدف في نهاية اليوم", error.details,
  ) };
  if (error?.code === "P8002") return { message: "تتطلب الأرشفة تحرير المبلغ المخصّص وإلغاء الحركات المستقبلية. الحركات الجديدة متاحة للأهداف النشطة." };
  if (error?.code === "P8003") return { message: datedError(
    "يتجاوز هذا التخصيص الأموال الشخصية المتاحة في نهاية اليوم", error.details,
  ) };
  if (error?.code === "P8004") return command.operation === "create-goal"
    ? { message: "اختر تاريخ بدء بين افتتاح مساحة العمل واليوم.", fields: { started_on: "راجع تاريخ البدء." } }
    : { message: "يجب أن يوافق تاريخ الحركة تاريخ بدء الهدف أو يأتي بعده.", fields: { effective_on: "راجع تاريخ الحركة." } };
  const failure = financialWriteError(error);
  if (failure) return failure;
  const id = z.guid().safeParse(data);
  if (error || !id.success) return { message: "تعذّر تأكيد الحفظ. حاول مرة أخرى." };
  revalidateCoreActivity();
  if (command.operation === "opening" || command.operation === "details") revalidatePath("/setup");
  return { id: id.data };
}
