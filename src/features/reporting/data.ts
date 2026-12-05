import "server-only";

import { redirect } from "next/navigation";
import { readDashboardBudgetCategory } from "@/features/budget/dashboard-preference";
import { findDashboardBudgetCategory } from "@/features/budget/model";
import { pageSize } from "@/features/core/model";
import { createRequestAuthClient, getAuthConfig, getGoogleSessionUser } from "@/lib/supabase/server";
import { readGoogleWorkspace } from "@/lib/supabase/workspace-read";
import { dashboardSchema, reportSchema, type ReportFilters } from "./model";

async function reportClient() {
  const config = getAuthConfig();
  if (!config) redirect("/login");
  const client = await createRequestAuthClient(config);
  const subject = await getGoogleSessionUser(client);
  if (!subject) redirect("/login");
  return { client, subject };
}

function handleAccessError(code?: string) {
  if (code === "P5002") redirect("/setup");
  if (code === "42501" || code === "PGRST301") redirect("/login");
}

export async function loadDashboard() {
  const { result } = await readGoogleWorkspace((client, verifiedUser) => Promise.all([
    client.rpc("get_dashboard"), verifiedUser.then((subject) => readDashboardBudgetCategory(client, subject)),
  ]));
  const [{ data, error }, dashboardCategoryId] = result;
  handleAccessError(error?.code);
  const dashboard = error ? null : dashboardSchema.safeParse(data).data ?? null;
  return dashboard?.status === "ready" ? {
    ...dashboard, featuredCategory: findDashboardBudgetCategory(dashboard.budget.categories, dashboardCategoryId),
  } : dashboard;
}

export async function loadReport(filters: ReportFilters) {
  const { client } = await reportClient();
  const { data, error } = await client.rpc("get_financial_report", {
    view_name: filters.view,
    from_on: filters.from || null,
    through_on: filters.asOf || filters.through || null,
    account_key: filters.account || null,
    category_key: filters.category || null,
    month_key: filters.month ? filters.month + "-01" : null,
    page_offset: (Number(filters.page ?? "1") - 1) * pageSize,
  });
  handleAccessError(error?.code);
  if (error?.code === "PT404") return "missing";
  if (error?.code === "22023") return "invalid";
  const result = reportSchema.safeParse(data);
  return !error && result.success && result.data.view === filters.view ? result.data : null;
}
