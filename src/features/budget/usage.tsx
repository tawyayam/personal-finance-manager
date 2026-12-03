import type { ReactNode } from "react";
import { AmountProgress, Money, Status } from "@/features/core/presentation";
import type { BudgetUsage } from "./model";

export function BudgetDifference({ amount, label, exceededLabel }: {
  amount: string; label: ReactNode; exceededLabel: ReactNode;
}) {
  const exceeded = amount.startsWith("-");
  return (
    <div>
      <dt className={exceeded ? "wrap-anywhere text-warning" : "wrap-anywhere text-muted"}>{exceeded ? exceededLabel : label}</dt>
      <dd className={exceeded ? "font-semibold text-warning" : "font-medium"}>
        <Money baisa={exceeded ? amount.slice(1) : amount} />
      </dd>
    </div>
  );
}

export function BudgetUsageSummary({ value, title, unallocated }: { value: BudgetUsage; title: string; unallocated?: string | null }) {
  const exceeded = value.remaining_baisa?.startsWith("-") ?? false;
  return (
    <div className="space-y-3">
      <dl className="flex flex-wrap gap-x-6 gap-y-2 text-sm">
        <div><dt className="text-muted">الحد</dt><dd className="font-medium">
          {value.limit_baisa === null ? "غير محدد" : <Money baisa={value.limit_baisa} />}
        </dd></div>
        <div><dt className="text-muted">الإنفاق الفعلي</dt><dd className="font-medium"><Money baisa={value.spent_baisa} /></dd></div>
        {value.remaining_baisa !== null && <BudgetDifference amount={value.remaining_baisa} label="المتبقي" exceededLabel="مقدار التجاوز" />}
        {unallocated != null && <BudgetDifference amount={unallocated} label="غير موزّع" exceededLabel="موزّع فوق الحد الإجمالي" />}
      </dl>
      {value.limit_baisa === "0" ? <Status tone={exceeded ? "warning" : "neutral"}>
        {exceeded ? "تم تجاوز الحد" : "ضمن الحد"}
      </Status> : value.limit_baisa !== null && <AmountProgress amount={value.spent_baisa} target={value.limit_baisa}
        label={"استخدام حد " + title} tone={exceeded ? "warning" : "accent"} />}
    </div>
  );
}
