import { z } from "zod";
import { coreWorkspaceSchema } from "@/features/core/model";
import { amountInputSchema, gregorianDateSchema, positiveAmountInputSchema } from "@/features/setup/model";

export const savingsPath = "/more/savings";
export const savingsKind = z.enum(["savings_allocate", "savings_release"]);
export type SavingsKind = z.infer<typeof savingsKind>;

const baisa = z.string().regex(/^\d+$/);
const goalSchema = z.object({
  id: z.guid(), name: z.string(), target_baisa: baisa.nullable(), target_on: gregorianDateSchema.nullable(),
  opening_baisa: baisa.nullable(), starts_on: gregorianDateSchema, is_archived: z.boolean(), reserved_baisa: baisa,
});

export const savingsWorkspaceSchema = coreWorkspaceSchema.extend({
  goals: z.array(goalSchema), cash_baisa: baisa, allocated_baisa: baisa, available_baisa: baisa,
});
export type SavingsGoal = z.infer<typeof goalSchema>;

export const goalDraft = z.object({
  name: z.string().trim().min(1, "أدخل اسم الهدف."),
  target: z.union([z.literal(""), positiveAmountInputSchema]),
  target_on: z.union([z.literal(""), gregorianDateSchema]),
});
export const newGoalDraft = goalDraft.extend({ started_on: gregorianDateSchema });
export const openingDraft = z.object({ amount: amountInputSchema });
export const savingsMovementDraft = z.object({
  amount: positiveAmountInputSchema, effective_on: gregorianDateSchema,
  description: z.string().trim().min(1, "أدخل وصف الحركة."),
  notes: z.string().trim(),
});
