import "server-only";

import { revalidatePath } from "next/cache";
import { z } from "zod";
import { createRequestAuthClient, getAuthConfig, getGoogleSessionUser } from "@/lib/supabase/server";
import { accountDraft, categoryDraft, transactionDraft, type CoreEntity } from "./model";

export type CoreResult =
  | { id: string }
  | { message: string; fields?: Record<string, string>; sessionExpired?: boolean };

const balanceDetail = z.object({ account: z.string(), date: z.iso.date() });

function balanceError(message: string, details: string | null) {
  try {
    const detail = balanceDetail.safeParse(JSON.parse(details ?? ""));
    if (detail.success) return message + " (" + detail.data.account + "، " + detail.data.date + ").";
  } catch {
    // An unexpected error detail falls back to the same message without account data.
  }
  return message + ".";
}

export async function saveCore(entity: CoreEntity, originalSubject: string, draft: unknown): Promise<CoreResult> {
  const config = getAuthConfig();
  if (!config) return { message: "الحفظ غير متاح الآن. حاول مرة أخرى لاحقًا." };

  const client = await createRequestAuthClient(config, true);
  const subject = await getGoogleSessionUser(client);
  if (!subject || subject !== originalSubject) {
    return { message: "سجّل الدخول بحساب Google الذي بدأت به، ثم عد إلى هذه الصفحة للحفظ.", sessionExpired: true };
  }

  const parsed = { account: accountDraft, category: categoryDraft, transaction: transactionDraft }[entity].safeParse(draft);
  if (!parsed.success) {
    return {
      message: "راجع الحقول المحددة قبل الحفظ.",
      fields: Object.fromEntries(parsed.error.issues.map((issue) => [issue.path.join("."), issue.message])),
    };
  }
  const { id, operation, version, ...values } = parsed.data;
  // Send baisa strings and only the references applicable to the chosen kind.
  const payload: Record<string, string> = {};
  for (const [field, value] of Object.entries(values)) {
    payload[field === "amount" ? "amount_baisa" : field] = value;
  }
  if (entity === "transaction") {
    if (payload.kind !== "transfer") delete payload[payload.kind === "income" ? "source_account_id" : "destination_account_id"];
    else delete payload.category_id;
  }
  const args = { operation, expected_version: version, payload };
  const { data, error } = await (entity === "account"
    ? client.rpc("save_core_account", { ...args, account_id: id })
    : entity === "category"
      ? client.rpc("save_core_category", { ...args, category_key: id })
      : client.rpc("save_core_transaction", { ...args, transaction_key: id }));

  const failure = financialWriteError(error, entity);
  if (failure) return failure;
  const saved = z.guid().safeParse(data);
  if (error || !saved.success) return { message: "تعذّر تأكيد الحفظ. حاول مرة أخرى." };

  revalidateCoreActivity();
  revalidatePath("/more/categories");
  if (entity !== "transaction") revalidatePath("/setup");
  return { id: saved.data };
}

export function financialWriteError(error: { code: string; details: string | null } | null, entity: CoreEntity = "transaction"):
  Exclude<CoreResult, { id: string }> | undefined {
  switch (error?.code) {
    case "42501":
    case "PGRST301":
      return { message: "انتهت جلستك. سجّل الدخول مجددًا ثم عد إلى هذه الصفحة.", sessionExpired: true };
    case "PT409":
      return { message: "تغيّرت بيانات مساحة العمل. افتح هذه الصفحة في تبويب جديد وراجع آخر البيانات قبل إعادة الحفظ." };
    case "PT404":
      return { message: "السجل أو أحد الحسابات المحددة غير متاح. راجع أحدث البيانات في تبويب جديد." };
    case "PT422":
      return { message: balanceError("يؤدي هذا التغيير إلى رصيد سالب في نهاية اليوم", error.details) };
    case "P5001":
      return { message: balanceError("يجب أن يكون رصيد الحساب صفرًا يوم إيقافه وألا تليه حركات", error.details) };
    case "P5002":
      return { message: "أكمل إعداد مساحة العمل أولًا." };
    case "P5003":
      return { message: entity === "account"
        ? "اختر تاريخًا بين تاريخ افتتاح مساحة العمل واليوم."
        : "يجب أن يكون التاريخ في يوم افتتاح مساحة العمل وكل حساب معني أو بعده.",
        fields: { [entity === "account" ? "opening_date" : "effective_on"]: "راجع تاريخ الافتتاح." } };
    case "P5004":
      return { message: "يؤدي هذا الرصيد إلى تجاوز مخصصات الادخار للأموال المتاحة في تاريخ الافتتاح." };
    case "P5005":
      return { message: "اختر تصنيفًا متاحًا يطابق نوع المعاملة.", fields: { category_id: "اختر تصنيفًا متاحًا." } };
    case "P5006":
      return { message: "أحد الحسابات متوقف. اختر حسابًا نشطًا أو راجع تاريخ المعاملة المسجلة." };
    case "P8003": {
      const message = "يؤدي هذا التغيير إلى تجاوز مخصّص ادخار مسجّل للأموال الشخصية المتاحة";
      try {
        const details = z.object({ date: z.iso.date() }).safeParse(JSON.parse(error.details ?? ""));
        if (details.success) return { message: message + " (" + details.data.date + ")." };
      } catch {
        // A date is optional when reporting an affected allocation.
      }
      return { message: message + "." };
    }
  }
  if (error && /^(22|23)/.test(error.code)) {
    return { message: "تعذّر قبول أحد المبالغ أو الارتباطات. راجع البيانات قبل الحفظ." };
  }
}

export function revalidateCoreActivity() {
  revalidatePath("/");
  revalidatePath("/more/reports");
  revalidatePath("/accounts");
  revalidatePath("/accounts/[id]", "page");
  revalidatePath("/transactions");
  revalidatePath("/transactions/[id]", "page");
  revalidatePath("/transactions/new");
  revalidatePath("/more/entrusted-money");
  revalidatePath("/more/entrusted-money/[id]", "page");
  revalidatePath("/more/receivables");
  revalidatePath("/more/receivables/[id]", "page");
  revalidatePath("/more/payables");
  revalidatePath("/more/payables/[id]", "page");
  revalidatePath("/more/budgets");
  revalidatePath("/more/savings");
  revalidatePath("/more/savings/[id]", "page");
}
