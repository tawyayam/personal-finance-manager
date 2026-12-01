import { z } from "zod";

export const defaultAccounts = ["Bank Nizwa", "Bank Muscat"] as const;
export const accountTypes = {
  bank: "حساب بنكي",
  cash: "نقد",
  e_wallet: "محفظة إلكترونية",
  other: "حساب آخر",
} as const;
export const obligationTypes = {
  entrusted: "أمانة",
  receivable: "مبلغ مستحق لك",
  payable: "مبلغ مستحق عليك",
} as const;

export function openingAccountLabel(accounts: { name: string }[], index: number) {
  const name = accounts[index].name;
  if (accounts.filter((account) => account.name === name).length < 2) return name;
  const position = accounts.slice(0, index + 1).filter((account) => account.name === name).length;
  return `${name} (${position})`;
}

const maxBaisa = BigInt("9223372036854775807");
const zero = BigInt(0);
const baisaPerRial = BigInt(1000);
const accountType = z.enum(["bank", "cash", "e_wallet", "other"]);
const obligationType = z.enum(["entrusted", "receivable", "payable"]);
const name = z.string().trim().min(1, "أدخل الاسم.");
const date = z.iso.date({ error: "أدخل تاريخًا ميلاديًا صحيحًا." })
  .refine((value) => !value.startsWith("0000"), "أدخل تاريخًا ميلاديًا صحيحًا.");
const optionalDate = z.union([date, z.literal("")], { error: "أدخل تاريخًا ميلاديًا صحيحًا." });
const amount = z.string().trim()
  .regex(/^[0-9]{1,16}(?:\.[0-9]{1,3})?$/, "أدخل مبلغًا غير سالب بالأرقام 0–9 وبحد أقصى ثلاث منازل عشرية.")
  .transform((value, context) => {
    const [rials, baisa = ""] = value.split(".");
    const total = BigInt(rials) * baisaPerRial + BigInt(baisa.padEnd(3, "0"));
    if (total > maxBaisa) {
      context.addIssue({ code: "custom", message: "يتجاوز المبلغ الحد المسموح به." });
      return z.NEVER;
    }
    return total.toString();
  });
const positiveAmount = amount.refine((value) => value !== "0", "أدخل مبلغًا أكبر من صفر.");
export {
  accountType as accountTypeSchema,
  date as gregorianDateSchema,
  amount as amountInputSchema,
  positiveAmount as positiveAmountInputSchema,
};

const optionalAmount = z.union([positiveAmount, z.literal("")], {
  error: "أدخل مبلغًا أكبر من صفر وبحد أقصى ثلاث منازل عشرية، أو اترك الحقل فارغًا.",
});

export function calculateOpeningTotals(input: {
  accounts: { amount_baisa: string }[];
  obligations: { kind: keyof typeof obligationTypes; amount_baisa: string }[];
  savings: { amount_baisa: string }[];
}) {
  const sum = (rows: { amount_baisa: string }[]) =>
    rows.reduce((total, row) => total + BigInt(row.amount_baisa), zero);
  const cash = sum(input.accounts);
  const receivables = sum(input.obligations.filter((row) => row.kind === "receivable"));
  const entrusted = sum(input.obligations.filter((row) => row.kind === "entrusted"));
  const payables = sum(input.obligations.filter((row) => row.kind === "payable"));
  const allocated = sum(input.savings);
  const beforeAllocation = cash - entrusted - payables;
  const remaining = beforeAllocation - allocated;

  return {
    cash: cash.toString(),
    receivables: receivables.toString(),
    entrusted: entrusted.toString(),
    payables: payables.toString(),
    allocated: allocated.toString(),
    assets: (cash + receivables).toString(),
    net: (cash + receivables - entrusted - payables).toString(),
    available: (remaining > zero ? remaining : zero).toString(),
    allocationLimit: (beforeAllocation > zero ? beforeAllocation : zero).toString(),
  };
}

export const setupDraftSchema = z.strictObject({
  opening_date: date,
  accounts: z.array(z.strictObject({ key: z.string().min(1), name, account_type: accountType, amount })),
  obligations: z.array(z.strictObject({
    key: z.string().min(1),
    kind: obligationType,
    counterparty: name,
    amount: positiveAmount,
    account_key: z.string(),
    original_amount: optionalAmount,
    original_on: optionalDate,
    due_on: optionalDate,
    notes: z.string().trim(),
  })),
  savings: z.array(z.strictObject({ key: z.string().min(1), name, amount, target: optionalAmount, target_on: optionalDate })),
}).superRefine((draft, context) => {
  defaultAccounts.forEach((bank, index) => {
    if (draft.accounts[index]?.name !== bank || draft.accounts[index].account_type !== "bank") {
      context.addIssue({ code: "custom", path: ["accounts"], message: "أدخل رصيدي الحسابين الافتراضيين." });
    }
  });
  const keys = draft.accounts.map((account) => account.key);
  if (new Set(keys).size !== keys.length) {
    context.addIssue({ code: "custom", path: ["accounts"], message: "تكرّر معرّف أحد الحسابات. أعد إضافة الحساب." });
  }
  draft.obligations.forEach((row, index) => {
    if (row.kind === "entrusted" && !keys.includes(row.account_key)) {
      context.addIssue({ code: "custom", path: ["obligations", index, "account_key"], message: "اختر حسابًا من قائمة الحسابات الافتتاحية." });
    }
    if (row.original_on && row.original_on > draft.opening_date) {
      context.addIssue({ code: "custom", path: ["obligations", index, "original_on"], message: "يجب أن يكون التاريخ الأصلي في تاريخ الافتتاح أو قبله." });
    }
    if (row.kind !== "entrusted" && /^[0-9]+$/.test(row.original_amount) && /^[0-9]+$/.test(row.amount)
      && BigInt(row.original_amount) < BigInt(row.amount)) {
      context.addIssue({ code: "custom", path: ["obligations", index, "original_amount"], message: "يجب ألا يقل المبلغ الأصلي عن المبلغ المتبقي." });
    }
  });
}).transform((draft) => ({
  opening_date: draft.opening_date,
  accounts: draft.accounts.map(({ name, account_type, amount }) => ({ name, account_type, amount_baisa: amount })),
  obligations: draft.obligations.map((row) => ({
    kind: row.kind,
    counterparty: row.counterparty,
    amount_baisa: row.amount,
    account_index: row.kind === "entrusted" ? draft.accounts.findIndex((account) => account.key === row.account_key) + 1 : null,
    original_amount_baisa: row.original_amount || null,
    original_on: row.original_on || null,
    due_on: row.due_on || null,
    notes: row.notes || null,
  })),
  savings: draft.savings.map((row) => ({
    name: row.name,
    amount_baisa: row.amount,
    target_baisa: row.target || null,
    target_on: row.target_on || null,
  })),
})).superRefine((payload, context) => {
  const totals = calculateOpeningTotals(payload);
  if (BigInt(totals.allocated) > BigInt(totals.allocationLimit)) {
    context.addIssue({
      code: "custom",
      path: ["savings"],
      message: `مجموع المخصصات يتجاوز المبلغ المتاح للتخصيص (ر.ع. ${formatBaisa(totals.allocationLimit)}).`,
    });
  }
});

export type SetupDraft = z.input<typeof setupDraftSchema>;
export type SetupPayload = z.output<typeof setupDraftSchema>;

const nonnegativeBaisa = z.string().regex(/^[0-9]+$/);
export const workspaceVersionSchema = nonnegativeBaisa.regex(/^[0-9]{1,19}$/);
export const setupStatusSchema = z.object({ opening_date: date.nullable(), data_version: workspaceVersionSchema });
export const savedSetupSchema = z.object({
  opening_date: date,
  data_version: workspaceVersionSchema,
  accounts: z.array(z.object({ id: z.guid(), name, account_type: accountType, amount_baisa: nonnegativeBaisa })),
  categories: z.array(z.object({ name, kind: z.enum(["income", "expense"]) })),
  obligations: z.array(z.object({
    id: z.uuid(),
    kind: obligationType,
    counterparty: name,
    account_id: z.guid().nullable(),
    amount_baisa: nonnegativeBaisa,
    original_amount_baisa: nonnegativeBaisa.nullable(),
    original_on: date.nullable(),
    due_on: date.nullable(),
    notes: z.string().nullable(),
  })),
  savings: z.array(z.object({
    id: z.uuid(), name, amount_baisa: nonnegativeBaisa, target_baisa: nonnegativeBaisa.nullable(), target_on: date.nullable(),
  })),
  totals: z.object({
    cash: nonnegativeBaisa,
    receivables: nonnegativeBaisa,
    entrusted: nonnegativeBaisa,
    payables: nonnegativeBaisa,
    allocated: nonnegativeBaisa,
    assets: nonnegativeBaisa,
    net: z.string().regex(/^-?[0-9]+$/),
    available: nonnegativeBaisa,
  }),
});

export type SavedSetup = z.output<typeof savedSetupSchema>;
const integerFormatter = new Intl.NumberFormat("en-OM", { numberingSystem: "latn" });

export function formatBaisa(value: string) {
  const amount = BigInt(value);
  const absolute = amount < zero ? -amount : amount;
  return `${amount < zero ? "-" : ""}${integerFormatter.format(absolute / baisaPerRial)}.${(absolute % baisaPerRial).toString().padStart(3, "0")}`;
}
