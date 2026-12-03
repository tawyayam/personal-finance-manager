"use client";

import { useActionState } from "react";
import type { CoreResult } from "@/features/core/actions";
import { Field, FinancialForm, rawOmr } from "@/features/core/form";

export function BudgetLimitForm({ previous, href, save }: {
  previous: string | null; href: string; save: (values: Record<string, string>) => Promise<CoreResult>;
}) {
  return <FinancialForm save={save} successHref={() => href} submit="حفظ الحد">
    {(fields) => <>
      <p className="text-sm text-muted">اترك المبلغ فارغًا لإزالة الحد. إذا أدخلت صفرًا، سيُحسب أي إنفاق كتجاوز.</p>
      <Field name="amount" label="حد الإنفاق (ر.ع.)" optional type="amount"
        defaultValue={previous === null ? undefined : rawOmr(previous)} error={fields?.amount} />
    </>}
  </FinancialForm>;
}

export function DashboardCategoryForm({ categoryId, name, selected, save }: {
  categoryId: string; name: string; selected: boolean;
  save: (previous: string | null, data: FormData) => Promise<string | null>;
}) {
  const [error, action, pending] = useActionState(save, null);

  if (selected) return <span role="status" className="inline-flex min-h-11 items-center text-success">معروض في الرئيسية</span>;

  return (
    <form action={action} aria-busy={pending}>
      <input type="hidden" name="category" value={categoryId} />
      <button type="submit" disabled={pending} aria-label={"عرض في الرئيسية — " + name}
        className="inline-flex min-h-11 cursor-pointer items-center hover:underline disabled:cursor-default disabled:opacity-60">
        {pending ? "جارٍ الحفظ…" : "عرض في الرئيسية"}
      </button>
      {error && <p role="alert" className="max-w-60 text-danger">{error}</p>}
    </form>
  );
}
