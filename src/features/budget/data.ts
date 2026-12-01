import "server-only";

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import { financialWriteError, type CoreResult } from "@/features/core/actions";
import { pageSize } from "@/features/core/model";
import { createRequestAuthClient, getAuthConfig, getGoogleSessionUser } from "@/lib/supabase/server";
import { budgetWorkspaceSchema, budgetsPath, capDraft } from "./model";

export async function loadBudgetWorkspace(month?: string, category?: string, page = 1) {
  const config = getAuthConfig();
  if (!config) redirect("/login");
  const client = await createRequestAuthClient(config);
  const subject = await getGoogleSessionUser(client);
  if (!subject) redirect("/login");
  const { data, error } = await client.rpc("get_budget_workspace", {
    month_key: month ? month + "-01" : null, category_key: category ?? null, page_offset: (page - 1) * pageSize,
  });
  if (error?.code === "P5002") redirect("/setup");
  if (error?.code === "42501" || error?.code === "PGRST301") redirect("/login");
  if (error?.code === "PT404") return "category-missing";
  const parsed = budgetWorkspaceSchema.safeParse(data);
  return !error && parsed.success ? { subject, workspace: parsed.data } : null;
}

export async function saveBudgetLimit(subject: string, month: string, category: string | null,
  version: string, values: Record<string, string>): Promise<CoreResult> {
  const config = getAuthConfig();
  if (!config) return { message: "الحفظ غير متاح الآن. حاول مرة أخرى لاحقًا." };
  const client = await createRequestAuthClient(config, true);
  if ((await getGoogleSessionUser(client)) !== subject) {
    return { message: "سجّل الدخول بحساب Google الذي بدأت به، ثم عد إلى هذه الصفحة للحفظ.", sessionExpired: true };
  }
  const amount = capDraft.safeParse(values.amount?.trim());
  if (!amount.success) return { message: "راجع حد الإنفاق.", fields: { amount: amount.error.issues[0].message } };
  const { data, error } = await client.rpc("save_budget_limit", {
    month_key: month + "-01", category_key: category, amount_baisa: amount.data || null, expected_version: version,
  });
  const failure = financialWriteError(error);
  if (failure) return failure;
  if (error || data !== month + "-01") return { message: "تعذّر تأكيد الحفظ. حاول مرة أخرى." };
  revalidatePath(budgetsPath);
  revalidatePath("/");
  revalidatePath("/more/reports");
  return { id: data };
}
