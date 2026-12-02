import { z } from "zod";
import { categoryKindSchema, transactionKindSchema } from "@/features/core/model";
import { accountTypeSchema, gregorianDateSchema, workspaceVersionSchema } from "@/features/setup/model";

export const backupBucket = "workspace-restore";
export const backupFileName = "restore.json";
export const backupExportFileName = "personal-finance-backup-v1.json";
export const backupMaxMiB = 16;
export const backupMaxBytes = backupMaxMiB * 1024 * 1024;

const id = z.guid().regex(/^[0-9a-f-]+$/);
const text = z.string().refine((value) => !value.includes("\0"));
const name = text.refine((value) => value.trim().length > 0);
const timestamp = z.iso.datetime({ offset: true });
const amount = z.string().regex(/^(0|[1-9][0-9]{0,18})$/)
  .refine((value) => value.length < 19 || value <= "9223372036854775807");
const positive = amount.refine((value) => value !== "0");
const obligationKind = z.enum(["entrusted", "receivable", "payable"]);

const transaction = z.strictObject({
    id: id,
    kind: transactionKindSchema,
    amount_baisa: positive,
    effective_on: gregorianDateSchema,
    description: name,
    notes: text.nullable(),
    source_account_id: id.nullable(),
    destination_account_id: id.nullable(),
    category_id: id.nullable(),
    obligation_id: id.nullable(),
    goal_id: id.nullable(),
    voided_at: timestamp.nullable(),
});

const revisionSnapshot = transaction.extend({
  counterparty: name.nullable().optional(),
  due_on: gregorianDateSchema.nullable().optional(),
});

const backupCollections = {
  financial_accounts: z.array(z.strictObject({
    id: id,
    name: name,
    account_type: accountTypeSchema,
    opening_date: gregorianDateSchema,
    opening_amount_baisa: amount,
    created_at: timestamp,
    deactivated_on: gregorianDateSchema.nullable(),
  })),
  categories: z.array(z.strictObject({
    id: id,
    name: name,
    kind: categoryKindSchema,
    is_archived: z.boolean(),
  })),
  obligations: z.array(z.strictObject({
    id: id,
    kind: obligationKind,
    counterparty: name,
    account_id: id.nullable(),
    opening_outstanding_baisa: amount.nullable(),
    original_amount_baisa: positive.nullable(),
    original_on: gregorianDateSchema.nullable(),
    due_on: gregorianDateSchema.nullable(),
    notes: text.nullable(),
  })),
  savings_goals: z.array(z.strictObject({
    id: id,
    name: name,
    starting_allocation_baisa: amount,
    target_baisa: positive.nullable(),
    target_on: gregorianDateSchema.nullable(),
    is_archived: z.boolean(),
    started_on: gregorianDateSchema.nullable(),
  })),
  budgets: z.array(z.strictObject({
    month_start: gregorianDateSchema,
    overall_limit_baisa: amount.nullable(),
  })),
  budget_category_limits: z.array(z.strictObject({
    month_start: gregorianDateSchema,
    category_id: id,
    limit_baisa: amount,
  })),
  financial_transactions: z.array(transaction),
  transaction_revisions: z.array(z.strictObject({
    id: id,
    transaction_id: id,
    action: z.enum(["edit", "void"]),
    changed_at: timestamp,
    previous_values: revisionSnapshot,
  })),
};

export const backupCollectionNames = Object.keys(backupCollections) as (keyof typeof backupCollections)[];

const backupV1 = z.strictObject({
  format_version: z.literal(1),
  opening_date: gregorianDateSchema,
  ...backupCollections,
});

function validateLinks(backup: z.infer<typeof backupV1>, context: z.RefinementCtx) {
  function index<Row>(rows: Row[], keyOf: (row: Row) => string, collection: string) {
    const indexed = new Map<string, Row>();
    for (const row of rows) {
      const key = keyOf(row);
      if (indexed.has(key)) {
        context.addIssue({ code: "custom", path: [collection], message: "معرّف مكرر." });
      }
      indexed.set(key, row);
    }
    return indexed;
  }

  function requireLink(valid: boolean, collection: string) {
    if (!valid) context.addIssue({ code: "custom", path: [collection], message: "مرجع غير صالح." });
  }

  const accounts = index(backup.financial_accounts, (row) => row.id, "financial_accounts");
  const categories = index(backup.categories, (row) => row.id, "categories");
  const obligations = index(backup.obligations, (row) => row.id, "obligations");
  const goals = index(backup.savings_goals, (row) => row.id, "savings_goals");
  const budgets = index(backup.budgets, (row) => row.month_start, "budgets");
  const transactions = index(backup.financial_transactions, (row) => row.id, "financial_transactions");
  index(backup.budget_category_limits, (row) => row.month_start + row.category_id, "budget_category_limits");
  index(backup.transaction_revisions, (row) => row.id, "transaction_revisions");

  for (const row of obligations.values()) {
    requireLink(row.kind === "entrusted" ? row.account_id !== null && accounts.has(row.account_id) : row.account_id === null,
      "obligations");
  }
  for (const row of backup.budget_category_limits) {
    requireLink(budgets.has(row.month_start) && categories.get(row.category_id)?.kind === "expense",
      "budget_category_limits");
  }

  function movementLinks(row: z.infer<typeof transaction>, collection: string) {
    const source = row.source_account_id !== null;
    const destination = row.destination_account_id !== null;
    const category = row.category_id ? categories.get(row.category_id)?.kind : null;
    const obligation = row.obligation_id ? obligations.get(row.obligation_id)?.kind : null;
    const goal = row.goal_id !== null;
    const hasAccounts = (!source || (row.source_account_id !== null && accounts.has(row.source_account_id)))
      && (!destination || (row.destination_account_id !== null && accounts.has(row.destination_account_id)));
    let shape: boolean;
    switch (row.kind) {
      case "income":
      case "expense":
        shape = category === row.kind && obligation === null && !goal
          && source === (row.kind === "expense") && destination === (row.kind === "income");
        break;
      case "transfer":
        shape = source && destination && row.source_account_id !== row.destination_account_id
          && category === null && (obligation === null || obligation === "entrusted") && !goal;
        break;
      case "savings_allocate":
      case "savings_release":
        shape = !source && !destination && category === null && obligation === null
          && row.goal_id !== null && goals.has(row.goal_id);
        break;
      default: {
        const incoming = ["entrusted_initial", "entrusted_top_up", "principal_collected", "principal_borrowed"].includes(row.kind);
        const expectedObligation = row.kind.startsWith("entrusted_") ? "entrusted"
          : row.kind === "principal_lent" || row.kind === "principal_collected" ? "receivable" : "payable";
        shape = source === !incoming && destination === incoming && obligation === expectedObligation
          && category === null && !goal;
      }
    }
    requireLink(hasAccounts && shape, collection);
  }

  for (const row of transactions.values()) movementLinks(row, "financial_transactions");
  for (const row of backup.transaction_revisions) {
    requireLink(transactions.has(row.transaction_id) && row.previous_values.id === row.transaction_id, "transaction_revisions");
    movementLinks(row.previous_values, "transaction_revisions");
  }
}

export const backupSchema = backupV1.superRefine(validateLinks);
export type WorkspaceBackup = z.infer<typeof backupSchema>;

export const backupCountsSchema = z.strictObject(Object.fromEntries(
  backupCollectionNames.map((key) => [key, z.number().int().nonnegative()]),
) as Record<keyof typeof backupCollections, z.ZodNumber>);

export const backupPreviewSchema = z.strictObject({
  workspace_version: workspaceVersionSchema,
  digest: z.string().regex(/^[0-9a-f]{64}$/),
  current: z.strictObject({ opening_date: gregorianDateSchema.nullable(), counts: backupCountsSchema }),
  incoming: z.strictObject({ opening_date: gregorianDateSchema, counts: backupCountsSchema }),
});

export type BackupPreview = z.infer<typeof backupPreviewSchema>;
export const restoreResultSchema = z.strictObject({
  workspace_version: workspaceVersionSchema,
  already_restored: z.boolean(),
});
