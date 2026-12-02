import { z } from "zod";
import { budgetWorkspaceSchema, monthInput } from "@/features/budget/model";
import { categorySchema, transactionSchema } from "@/features/core/model";
import { gregorianDateSchema as date } from "@/features/setup/model";

export const reportsPath = "/more/reports";
export const reportLabels = {
  position: "المركز المالي",
  activity: "الدخل والمصروفات",
  accounts: "تاريخ أرصدة الحسابات",
  budget: "أداء الميزانية",
} as const;
const reportView = z.enum(["position", "activity", "accounts", "budget"]);
export const reportViewSchema = reportView.default("position");
export type ReportView = z.infer<typeof reportView>;
const id = z.guid();
const baisa = z.string().regex(/^\d+$/);
const amountWithSign = z.string().regex(/^-?\d+$/);
const optionalDate = z.union([date, z.literal("")]).optional();
const optionalId = z.union([id, z.literal("")]).optional();

export const maxReportPage = 42_949_673;

export const reportFilters = z.object({
  view: reportViewSchema,
  asOf: optionalDate,
  from: optionalDate,
  through: optionalDate,
  account: optionalId,
  category: optionalId,
  month: z.union([monthInput, z.literal("")]).optional(),
  page: z.string().regex(/^[1-9]\d{0,7}$/).refine((page) => Number(page) <= maxReportPage).optional(),
}).refine(({ from, through }) => !from || !through || from <= through)
  .refine(({ view, asOf, from, through, account, category, month, page }) => {
    if (view === "position") return !from && !through && !account && !category && !month && !page;
    if (view === "activity") return !asOf && !account && !month;
    if (view === "accounts") return !asOf && !category && !month;
    return !asOf && !from && !through && !account && !category && !page;
  });
export type ReportFilters = z.infer<typeof reportFilters>;

export function reportHref(filters: ReportFilters) {
  const query = new URLSearchParams();
  for (const [key, value] of Object.entries(filters)) {
    if (value) query.set(key, value);
  }
  return reportsPath + "?" + query.toString();
}

const positionSchema = z.object({
  cash_baisa: baisa, receivables_baisa: baisa, assets_baisa: baisa, net_baisa: amountWithSign,
  available_baisa: baisa, entrusted_baisa: baisa, payables_baisa: baisa, allocated_baisa: baisa,
});
export type Position = z.infer<typeof positionSchema>;

const budgetSummary = budgetWorkspaceSchema.pick({ month_start: true, overall: true, categories: true });
const namedRow = z.object({ id, name: z.string() });
const accountBalanceRow = namedRow.extend({ current_baisa: baisa });
export type AccountBalanceRow = z.infer<typeof accountBalanceRow>;

export const dashboardSchema = z.discriminatedUnion("status", [
  z.object({
    status: z.literal("ready"), today: date, month_start: date, position: positionSchema, budget: budgetSummary,
    active_accounts: z.array(accountBalanceRow), income_baisa: baisa, recent: z.array(transactionSchema).max(5),
  }),
  z.object({ status: z.literal("unavailable"), today: date, opening_date: date }),
]);

const amountRow = namedRow.extend({ amount_baisa: baisa });
const context = z.object({ today: date, opening_date: date });
const ready = context.extend({ status: z.literal("ready") });
const range = ready.extend({ from_on: date, through_on: date });
const positionReport = ready.extend({
  view: z.literal("position"), as_of: date, position: positionSchema,
  accounts: z.array(accountBalanceRow),
  obligations: z.array(amountRow.extend({ kind: z.enum(["entrusted", "receivable", "payable"]) })),
  savings: z.array(amountRow),
});
const ordinaryTotals = z.object({ income_baisa: baisa, expense_baisa: baisa });
const activityReport = range.extend({
  view: z.literal("activity"), ...ordinaryTotals.shape, category_options: z.array(categorySchema),
  breakdown: z.array(amountRow.extend({ kind: categorySchema.shape.kind })),
  months: z.array(ordinaryTotals.extend({ month_start: date, partial: z.boolean() })).max(50),
  monthly_scale_baisa: baisa, has_more: z.boolean(),
});
const accountsReport = range.extend({
  view: z.literal("accounts"), account_id: id.nullable(), account_opening_date: date.nullable(),
  account_options: z.array(namedRow.extend({ deactivated_on: date.nullable() })),
  balances: z.array(z.object({ effective_on: date, amount_baisa: baisa })).max(50), has_more: z.boolean(),
});
const budgetReport = ready.extend({ view: z.literal("budget"), budget: budgetSummary });
export const reportSchema = z.union([
  z.discriminatedUnion("view", [positionReport, activityReport, accountsReport, budgetReport]),
  context.extend({ view: reportView, status: z.literal("unavailable") }),
]);
export type Report = z.infer<typeof reportSchema>;
export type ReadyReport = Extract<Report, { status: "ready" }>;
