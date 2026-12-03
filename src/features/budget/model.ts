import { z } from "zod";
import { amountInputSchema, gregorianDateSchema, workspaceVersionSchema } from "@/features/setup/model";

export const budgetsPath = "/more/budgets";
export const monthInput = z.string().regex(/^\d{4}-(0[1-9]|1[0-2])$/)
  .refine((month) => gregorianDateSchema.safeParse(month + "-01").success);
const baisa = z.string().regex(/^\d+$/);
export const budgetCategoryId = z.guid();

const usageSchema = z.object({
  limit_baisa: baisa.nullable(), spent_baisa: baisa, remaining_baisa: z.string().regex(/^-?\d+$/).nullable(),
});
const categorySchema = usageSchema.extend({ id: budgetCategoryId, name: z.string(), is_archived: z.boolean() });

export const budgetWorkspaceSchema = z.object({
  month_start: gregorianDateSchema, today: gregorianDateSchema, data_version: workspaceVersionSchema,
  overall: usageSchema, categories: z.array(categorySchema), has_more: z.boolean(),
  expenses: z.array(z.object({
    id: z.guid(), amount_baisa: baisa, effective_on: gregorianDateSchema, description: z.string(), category_name: z.string(),
  })),
});

export const capDraft = z.union([z.literal(""), amountInputSchema]);
export type BudgetUsage = z.infer<typeof usageSchema>;
export type BudgetCategory = z.infer<typeof categorySchema>;

export function budgetAllocationBalance(overall: BudgetUsage, categories: readonly BudgetCategory[]) {
  if (overall.limit_baisa === null) return null;
  return categories.reduce((unallocated, category) =>
    unallocated - BigInt(category.limit_baisa ?? "0"), BigInt(overall.limit_baisa)).toString();
}

export function findDashboardBudgetCategory(categories: readonly BudgetCategory[], categoryId: string | null) {
  return categories.find((category) => category.id === categoryId && category.limit_baisa !== null);
}

export function budgetHref(month: string, options: { category?: string; edit?: string; page?: number; saved?: boolean } = {}) {
  const params = new URLSearchParams({ month });
  if (options.category) params.set("category", options.category);
  if (options.edit) params.set("edit", options.edit);
  if (options.page && options.page > 1) params.set("page", String(options.page));
  if (options.saved) params.set("saved", "1");
  return budgetsPath + "?" + params.toString();
}
