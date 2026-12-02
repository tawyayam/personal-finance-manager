import { z } from "zod";
import { amountInputSchema, gregorianDateSchema, workspaceVersionSchema } from "@/features/setup/model";
import { accountSchema, categorySchema, historyPage, transactionKindSchema, transactionSchema } from "./model";

const guid = z.guid();
const text = z.string().trim().max(200, "اكتب 200 حرف أو أقل.");
const optionalField = <T extends z.ZodType>(schema: T) => z.union([z.literal(""), schema]).optional();

const filters = z.object({
  q: optionalField(text),
  from: optionalField(gregorianDateSchema),
  through: optionalField(gregorianDateSchema),
  amount: optionalField(amountInputSchema),
  account: optionalField(guid),
  kind: optionalField(transactionKindSchema),
  category: optionalField(guid),
}).refine((value) => !value.from || !value.through || value.from <= value.through, {
  path: ["through"], message: "يجب أن يكون تاريخ النهاية في تاريخ البداية أو بعده.",
});

const filterKeys = ["q", "from", "through", "amount", "account", "kind", "category"] as const;
type FilterKey = typeof filterKeys[number];
export type SearchParams = Record<string, string | string[] | undefined>;
export type SearchFields = Record<FilterKey, string>;
export type TransactionFilters = z.output<typeof filters>;

export function parseTransactionSearch(query: SearchParams) {
  const result = filters.safeParse(query);
  const fields = Object.fromEntries(filterKeys.map((key) => {
    const value = query[key];
    return [key, typeof value === "string" ? value : ""];
  })) as SearchFields;
  const params = new URLSearchParams();
  for (const key of filterKeys) {
    if (fields[key].trim()) params.set(key, fields[key].trim());
  }
  const page = historyPage(query.page);
  if (page > 1) params.set("page", String(page));
  return { result, fields, page, params, restore: guid.safeParse(query.restore).data };
}

function parseListOrigin(value: string | string[] | undefined) {
  if (typeof value !== "string" || value.length > 3000) return undefined;
  const entries = new URLSearchParams(value);
  const query: SearchParams = {};
  for (const key of [...filterKeys, "page"]) {
    const values = entries.getAll(key);
    if (values.length > 1) return undefined;
    query[key] = values[0];
  }
  const origin = parseTransactionSearch(query);
  return origin.result.success ? origin.params : undefined;
}

export function transactionLocation(id: string, origin?: string | string[], edit = false) {
  const params = new URLSearchParams();
  const list = parseListOrigin(origin);
  if (list) params.set("list", list.toString());
  return "/transactions/" + id + (edit ? "/edit" : "") + (params.size ? "?" + params : "");
}

export function transactionListLocation(origin: SearchParams["list"], id: string) {
  const params = parseListOrigin(origin);
  if (!params) return "/transactions";
  params.set("restore", id);
  return "/transactions?" + params;
}

export function keepTransactionSearch(href: string, location: Pick<Location, "pathname" | "search">) {
  const [path, query] = href.split("?");
  if (!/^\/transactions\/[0-9a-f-]+$/i.test(path)
    || (location.pathname !== path && location.pathname !== path + "/edit")) return href;
  const origin = parseListOrigin(new URLSearchParams(location.search).get("list") ?? undefined);
  if (!origin) return href;
  const params = new URLSearchParams(query);
  params.set("list", origin.toString());
  return path + "?" + params;
}

export const transactionSearchSchema = z.object({
  today: gregorianDateSchema,
  has_transactions: z.boolean(),
  has_more: z.boolean(),
  accounts: z.array(accountSchema.pick({ id: true, name: true, deactivated_on: true })),
  categories: z.array(categorySchema),
  transactions: z.array(transactionSchema.extend({ is_corrected: z.boolean() })),
});
export type TransactionSearch = z.infer<typeof transactionSearchSchema>;

const previousValues = transactionSchema.pick({
  kind: true, amount_baisa: true, effective_on: true, description: true, notes: true,
  source_account_id: true, destination_account_id: true, category_id: true, obligation_id: true, goal_id: true,
}).extend({
  counterparty: z.string().nullable().optional(),
  due_on: gregorianDateSchema.nullable().optional(),
});

const label = z.string().nullable();
const revisionSchema = z.object({
  id: guid,
  action: z.enum(["edit", "void"]),
  changed_at: z.iso.datetime({ offset: true }),
  previous_values: previousValues,
  current_labels: z.object({
    source_account: label, destination_account: label, category: label, obligation: label, goal: label,
  }),
});

export const transactionHistorySchema = z.object({
  today: gregorianDateSchema,
  data_version: workspaceVersionSchema,
  transaction: transactionSchema,
  is_corrected: z.boolean(),
  has_more: z.boolean(),
  revisions: z.array(revisionSchema),
});
export type TransactionHistory = z.infer<typeof transactionHistorySchema>;
