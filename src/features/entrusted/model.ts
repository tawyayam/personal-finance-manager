import { z } from "zod";
import { coreWorkspaceSchema } from "@/features/core/model";
import { gregorianDateSchema, positiveAmountInputSchema } from "@/features/setup/model";

export const entrustedPath = "/more/entrusted-money";
export const actionKinds = {
  receive: "entrusted_top_up", transfer: "transfer", pay: "entrusted_use", return: "entrusted_return",
} as const;
export const actionLabels = {
  entrusted_initial: "تسجيل أمانة جديدة",
  entrusted_top_up: "استلام مبلغ إضافي",
  transfer: "تحويل بين حساباتي",
  entrusted_use: "دفع نيابةً عن صاحب الأمانة",
  entrusted_return: "إرجاع مبلغ",
} as const;
export type EntrustedKind = keyof typeof actionLabels;
export const isEntrustedKind = (kind: string): kind is EntrustedKind => Object.hasOwn(actionLabels, kind);

export const statusLabels = {
  outstanding: "قائمة", settled: "مسوّاة", upcoming: "بتاريخ لاحق", voided: "ملغاة",
} as const;
const baisa = z.string().regex(/^[0-9]+$/);
const arrangementSchema = z.object({
  id: z.guid(), counterparty: z.string(), notes: z.string().nullable(), account_id: z.guid(),
  account_name: z.string(), opening_baisa: baisa.nullable(), initial_baisa: baisa,
  receipt_on: gregorianDateSchema.nullable(), starts_on: gregorianDateSchema, due_on: gregorianDateSchema.nullable(),
  outstanding_baisa: baisa, status: z.enum(["outstanding", "settled", "upcoming", "voided"]),
});
export const entrustedWorkspaceSchema = coreWorkspaceSchema.extend({
  arrangements: z.array(arrangementSchema), cash_baisa: baisa, entrusted_baisa: baisa,
  payables_baisa: baisa, allocated_baisa: baisa, available_baisa: baisa,
});
export type Arrangement = z.infer<typeof arrangementSchema>;

const accountId = z.guid({ error: "اختر حسابًا من القائمة." });
const cashFields = {
  amount: positiveAmountInputSchema,
  effective_on: gregorianDateSchema,
  description: z.string().trim().min(1, "أدخل وصف المعاملة."),
  notes: z.string().trim().optional(),
};
export const movementDraft = z.discriminatedUnion("kind", [
  z.strictObject({ kind: z.literal("entrusted_initial"), ...cashFields, destination_account_id: accountId,
    counterparty: z.string().trim().min(1, "أدخل اسم صاحب الأمانة.").optional() }),
  z.strictObject({ kind: z.literal("entrusted_top_up"), ...cashFields, destination_account_id: accountId }),
  z.strictObject({ kind: z.literal("transfer"), ...cashFields, source_account_id: accountId, destination_account_id: accountId }),
  z.strictObject({ kind: z.literal("entrusted_use"), ...cashFields, source_account_id: accountId,
    authorized: z.literal("yes", { error: "أكّد أن هذا الدفع يسوّي مبلغًا مستحقًا لصاحب الأمانة." }) }),
  z.strictObject({ kind: z.literal("entrusted_return"), ...cashFields, source_account_id: accountId }),
]).refine((draft) => draft.kind !== "transfer" || draft.source_account_id !== draft.destination_account_id,
  { path: ["destination_account_id"], message: "اختر حسابًا مختلفًا للتحويل إليه." });
