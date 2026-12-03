import "server-only";

import type { createAuthClient } from "@/lib/supabase/server";
import { budgetCategoryId } from "./model";

const metadataKey = "finance_dashboard_budget_category_id";
type AuthClient = ReturnType<typeof createAuthClient>;

export async function readDashboardBudgetCategory(client: AuthClient, subject: string) {
  const { data, error } = await client.auth.getUser();
  const user = data.user;
  if (error || user?.id !== subject) return null;
  return budgetCategoryId.safeParse(user.user_metadata[metadataKey]).data ?? null;
}

export async function writeDashboardBudgetCategory(client: AuthClient, categoryId: string) {
  const { error } = await client.auth.updateUser({ data: { [metadataKey]: categoryId } });
  return !error;
}
