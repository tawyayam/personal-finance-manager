import { z } from "zod";
import { coreWorkspaceSchema, type Transaction } from "@/features/core/model";
import { amountInputSchema, gregorianDateSchema, positiveAmountInputSchema } from "@/features/setup/model";

export const principalSections = {
  receivable: {
    path: "/more/receivables", title: "مبالغ مستحقة لك", create: "تسجيل إقراض", repay: "تسجيل تحصيل",
    full: "تحصيل المتبقي", person: "اسم المدين", originationKind: "principal_lent", repaymentKind: "principal_collected",
  },
  payable: {
    path: "/more/payables", title: "مبالغ عليك", create: "تسجيل اقتراض", repay: "تسجيل سداد",
    full: "سداد المتبقي", person: "اسم الدائن", originationKind: "principal_borrowed", repaymentKind: "principal_repaid",
  },
} as const;

export type PrincipalDirection = keyof typeof principalSections;
export type PrincipalKind = (typeof principalSections)[PrincipalDirection]["originationKind" | "repaymentKind"];

export function principalMovement(kind: Transaction["kind"]): { direction: PrincipalDirection; kind: PrincipalKind } | null {
  if (kind === "principal_lent" || kind === "principal_collected") return { direction: "receivable", kind };
  if (kind === "principal_borrowed" || kind === "principal_repaid") return { direction: "payable", kind };
  return null;
}

export const principalStatusLabels = {
  outstanding: "قائم", settled: "مسدّد", upcoming: "بتاريخ لاحق", voided: "ملغى",
} as const;

const baisa = z.string().regex(/^[0-9]+$/);
const arrangementSchema = z.object({
  id: z.guid(), counterparty: z.string(), notes: z.string().nullable(), due_on: gregorianDateSchema.nullable(),
  opening_baisa: baisa.nullable(), original_baisa: baisa.nullable(), original_on: gregorianDateSchema.nullable(),
  starts_on: gregorianDateSchema, outstanding_baisa: baisa, repaid_baisa: baisa,
  repaid_total_baisa: baisa.nullable(),
  status: z.enum(["outstanding", "settled", "upcoming", "voided"]),
});
export const principalWorkspaceSchema = coreWorkspaceSchema.extend({
  arrangements: z.array(arrangementSchema), cash_baisa: baisa, receivables_baisa: baisa,
  payables_baisa: baisa, assets_baisa: baisa, available_baisa: baisa,
});
export type PrincipalArrangement = z.infer<typeof arrangementSchema>;

export const movementDraft = z.object({
  amount: positiveAmountInputSchema,
  effective_on: gregorianDateSchema,
  account_id: z.guid("اختر حسابًا من القائمة."),
  description: z.string().trim().min(1, "أدخل وصف المعاملة."),
  notes: z.string().trim().optional(),
});
export const originationDraft = movementDraft.extend({
  counterparty: z.string().trim().min(1, "أدخل الاسم."),
  due_on: z.union([gregorianDateSchema, z.literal("")]).optional(),
});

export const openingDraft = z.object({
  amount: amountInputSchema,
  original_amount: z.union([positiveAmountInputSchema, z.literal("")]),
  original_on: z.union([gregorianDateSchema, z.literal("")]),
});
