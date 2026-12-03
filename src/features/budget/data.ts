import "server-only";

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import { financialWriteError, type CoreResult } from "@/features/core/actions";
import { pageSize } from "@/features/core/model";
import { createRequestAuthClient, getAuthConfig, getGoogleSessionUser } from "@/lib/supabase/server";
import { readDashboardBudgetCategory, writeDashboardBudgetCategory } from "./dashboard-preference";
import { budgetAllocationBalance, budgetCategoryId, budgetWorkspaceSchema, budgetsPath, capDraft, findDashboardBudgetCategory, monthInput } from "./model";

export async function loadBudgetWorkspace(month?: string, category?: string, page = 1) {
  const config = getAuthConfig();
  if (!config) redirect("/login");
  const client = await createRequestAuthClient(config);
  const subject = await getGoogleSessionUser(client);
  if (!subject) redirect("/login");
  const [{ data, error }, dashboardCategoryId] = await Promise.all([
    client.rpc("get_budget_workspace", {
      month_key: month ? month + "-01" : null, category_key: category ?? null, page_offset: (page - 1) * pageSize,
    }),
    readDashboardBudgetCategory(client, subject),
  ]);
  if (error?.code === "P5002") redirect("/setup");
  if (error?.code === "42501" || error?.code === "PGRST301") redirect("/login");
  if (error?.code === "PT404") return "category-missing";
  const parsed = budgetWorkspaceSchema.safeParse(data);
  return !error && parsed.success ? {
    subject, workspace: parsed.data, dashboardCategoryId,
    unallocated: budgetAllocationBalance(parsed.data.overall, parsed.data.categories),
  } : null;
}

export async function saveDashboardBudgetCategory(subject: string, month: string, category: FormDataEntryValue | null) {
  const monthKey = monthInput.safeParse(month).data;
  const categoryId = budgetCategoryId.safeParse(category).data;
  if (!monthKey || !categoryId) return "تعذّر تحديد التصنيف. حدّث الصفحة وحاول مرة أخرى.";

  const config = getAuthConfig();
  if (!config) return "الحفظ غير متاح الآن. حاول مرة أخرى لاحقًا.";
  const client = await createRequestAuthClient(config, true);
  if ((await getGoogleSessionUser(client)) !== subject) return "سجّل الدخول مجددًا بحساب Google نفسه ثم حاول مرة أخرى.";

  const { data, error } = await client.rpc("get_budget_workspace", {
    month_key: monthKey + "-01", category_key: categoryId, page_offset: 0,
  });
  const workspace = budgetWorkspaceSchema.safeParse(data).data;
  if (error || !workspace || !findDashboardBudgetCategory(workspace.categories, categoryId)) {
    return "تعذّر اختيار هذا التصنيف. تأكّد من أن له حدًا في الشهر المعروض.";
  }
  if (!(await writeDashboardBudgetCategory(client, categoryId))) return "تعذّر حفظ التصنيف. حاول مرة أخرى.";

  revalidatePath(budgetsPath);
  revalidatePath("/");
  return null;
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
