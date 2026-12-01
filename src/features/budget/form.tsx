"use client";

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
