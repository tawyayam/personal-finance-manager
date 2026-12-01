import { z } from "zod";
import {
  accountTypeSchema, amountInputSchema, gregorianDateSchema, positiveAmountInputSchema, workspaceVersionSchema,
} from "@/features/setup/model";

export const coreTransactionKinds = { income: "دخل", expense: "مصروف", transfer: "تحويل داخلي" } as const;
export const transactionKinds = {
  ...coreTransactionKinds, entrusted_initial: "استلام أمانة", entrusted_top_up: "استلام مبلغ إضافي",
  entrusted_use: "دفع نيابةً عن صاحب الأمانة", entrusted_return: "إرجاع أمانة",
  principal_lent: "إقراض مبلغ", principal_collected: "تحصيل مبلغ مستحق",
  principal_borrowed: "اقتراض مبلغ", principal_repaid: "سداد مبلغ مستحق",
  savings_allocate: "تخصيص للادخار", savings_release: "تحرير مخصص ادخار",
} as const;
export const coreTransactionKindSchema = z.enum(["income", "expense", "transfer"]);
export const transactionKindSchema = z.enum([
  ...coreTransactionKindSchema.options, "entrusted_initial", "entrusted_top_up", "entrusted_use", "entrusted_return",
  "principal_lent", "principal_collected", "principal_borrowed", "principal_repaid",
  "savings_allocate", "savings_release",
]);
export const categoryKindSchema = z.enum(["income", "expense"]);
const name = z.string().trim().min(1, "أدخل الاسم.");
const description = z.string().trim().min(1, "أدخل وصف المعاملة.");
const id = z.guid();
const baisa = z.string().regex(/^[0-9]+$/);
const ticket = { id, version: workspaceVersionSchema };

export const accountSchema = z.object({
  id, name, account_type: accountTypeSchema,
  opening_date: gregorianDateSchema, opening_baisa: baisa, current_baisa: baisa,
  created_at: z.string(), deactivated_on: gregorianDateSchema.nullable(),
});
export const categorySchema = z.object({
  id, name, kind: categoryKindSchema, is_archived: z.boolean(),
});
export const transactionSchema = z.object({
  id, kind: transactionKindSchema, amount_baisa: baisa, effective_on: gregorianDateSchema,
  description, notes: z.string().nullable(), is_voided: z.boolean(),
  source_account_id: id.nullable(), destination_account_id: id.nullable(), category_id: id.nullable(),
  source_name: z.string().nullable(), destination_name: z.string().nullable(), category_name: z.string().nullable(),
  obligation_id: id.nullable().default(null), obligation_owner: z.string().nullable().default(null),
  goal_id: id.nullable().default(null), goal_name: z.string().nullable().default(null),
});
export const coreWorkspaceSchema = z.object({
  opening_date: gregorianDateSchema, today: gregorianDateSchema, data_version: workspaceVersionSchema,
  accounts: z.array(accountSchema), categories: z.array(categorySchema),
  transactions: z.array(transactionSchema), has_more: z.boolean(),
});

export type Account = z.infer<typeof accountSchema>;
export type Category = z.infer<typeof categorySchema>;
export type Transaction = z.infer<typeof transactionSchema>;
export type CoreTransactionKind = z.infer<typeof coreTransactionKindSchema>;
export function transactionLabel(row: Pick<Transaction, "kind" | "obligation_id">) {
  return row.kind === "transfer" && row.obligation_id ? "تحويل مرتبط بأمانة" : transactionKinds[row.kind];
}

export const accountDraft = z.discriminatedUnion("operation", [
  z.strictObject({ operation: z.literal("create"), ...ticket, name, account_type: accountTypeSchema, opening_date: gregorianDateSchema, amount: amountInputSchema }),
  z.strictObject({ operation: z.literal("details"), ...ticket, name, account_type: accountTypeSchema }),
  z.strictObject({ operation: z.literal("opening"), ...ticket, amount: amountInputSchema }),
  z.strictObject({ operation: z.literal("deactivate"), ...ticket }),
]);

export const categoryDraft = z.discriminatedUnion("operation", [
  z.strictObject({ operation: z.literal("create"), ...ticket, name, kind: categoryKindSchema }),
  z.strictObject({ operation: z.literal("rename"), ...ticket, name }),
  z.strictObject({ operation: z.literal("archive"), ...ticket }),
]);

const transactionDraftFields = {
  ...ticket, kind: coreTransactionKindSchema, amount: positiveAmountInputSchema, effective_on: gregorianDateSchema,
  description, notes: z.string().trim(), source_account_id: z.string(),
  destination_account_id: z.string(), category_id: z.string(),
};

export const transactionDraft = z.discriminatedUnion("operation", [
  z.strictObject({ operation: z.literal("create"), ...transactionDraftFields }),
  z.strictObject({ operation: z.literal("edit"), ...transactionDraftFields }),
  z.strictObject({ operation: z.literal("void"), ...ticket }),
]).superRefine((draft, context) => {
  if (draft.operation === "void") return;

  function check(field: string, value: string, used: boolean) {
    if (used && !id.safeParse(value).success) {
      context.addIssue({ code: "custom", path: [field], message: "اختر قيمة من القائمة." });
    }
  }

  check("source_account_id", draft.source_account_id, draft.kind !== "income");
  check("destination_account_id", draft.destination_account_id, draft.kind !== "expense");
  check("category_id", draft.category_id, draft.kind !== "transfer");
  if (draft.kind === "transfer" && draft.source_account_id && draft.source_account_id === draft.destination_account_id) {
    context.addIssue({ code: "custom", path: ["destination_account_id"], message: "اختر حسابًا مختلفًا للتحويل إليه." });
  }
});

export type CoreEntity = "account" | "category" | "transaction";
export type CoreView = "accounts" | "account" | "categories" | "transactions" | "transaction";

export const pageSize = 50;
export function historyPage(value: string | string[] | undefined) {
  if (typeof value !== "string" || !/^[1-9][0-9]{0,7}$/.test(value)) return 1;
  return Math.min(Number(value), 42_949_672);
}
