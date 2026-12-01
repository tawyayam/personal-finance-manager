import { AmountProgress, Money, Status } from "@/features/core/presentation";
import type { BudgetUsage } from "./model";

export function BudgetUsageSummary({ value, title }: { value: BudgetUsage; title: string }) {
  const exceeded = value.remaining_baisa?.startsWith("-") ?? false;
  return (
    <div className="space-y-3">
      <dl className="flex flex-wrap gap-x-6 gap-y-2 text-sm">
        <div><dt className="text-muted">الحد</dt><dd className="font-medium">
          {value.limit_baisa === null ? "غير محدد" : <Money baisa={value.limit_baisa} />}
        </dd></div>
        <div><dt className="text-muted">الإنفاق الفعلي</dt><dd className="font-medium"><Money baisa={value.spent_baisa} /></dd></div>
        {value.remaining_baisa !== null && <div>
          <dt className={exceeded ? "text-warning" : "text-muted"}>{exceeded ? "مقدار التجاوز" : "المتبقي"}</dt>
          <dd className={exceeded ? "font-semibold text-warning" : "font-medium"}>
            <Money baisa={exceeded ? value.remaining_baisa.slice(1) : value.remaining_baisa} />
          </dd>
        </div>}
      </dl>
      {value.limit_baisa === "0" ? <Status tone={exceeded ? "warning" : "neutral"}>
        {exceeded ? "تم تجاوز الحد" : "ضمن الحد"}
      </Status> : value.limit_baisa !== null && <AmountProgress amount={value.spent_baisa} target={value.limit_baisa}
        label={"استخدام حد " + title} tone={exceeded ? "warning" : "accent"} />}
    </div>
  );
}
