import { DateValue, Money, panel } from "@/features/core/presentation";
import type { Position } from "./model";

export function PositionSummary({ position, date }: { position: Position; date: string }) {
  return (
    <section aria-labelledby="financial-position" className={panel + " overflow-hidden shadow-panel"}>
      <header className="flex flex-wrap items-baseline justify-between gap-2 border-b border-divider px-4 py-3 sm:px-6">
        <h2 id="financial-position" className="text-lg font-semibold">المركز المالي الشخصي</h2>
        <p className="text-sm text-muted">حتى نهاية يوم <DateValue date={date} /></p>
      </header>
      <div className="grid lg:grid-cols-[minmax(0,0.92fr)_minmax(0,1fr)]">
        <dl className="grid content-center gap-4 border-b border-divider bg-accent-surface p-4 sm:p-6 lg:border-e lg:border-b-0">
          <div>
            <dt className="font-semibold text-accent">الأموال الشخصية المتاحة</dt>
            <dd className={position.available_baisa.length > 12 ? "mt-1 text-2xl font-semibold" : "mt-1 text-3xl font-semibold sm:text-4xl"}>
              <Money baisa={position.available_baisa} />
            </dd>
          </div>
          <div className="border-t border-divider pt-4">
            <dt className="text-sm text-muted">صافي المركز المالي الشخصي</dt>
            <dd className="mt-1 text-xl font-semibold"><Money baisa={position.net_baisa} /></dd>
          </div>
        </dl>
        <dl className="divide-y divide-divider px-4 text-sm sm:px-6">
          <PositionRow label="إجمالي أرصدة الحسابات" amount={position.cash_baisa} />
          <PositionRow label="المبالغ المستحقة لك" amount={position.receivables_baisa} />
          <PositionRow label="إجمالي الأصول المالية" amount={position.assets_baisa} strong />
          <PositionRow label="الأمانات المستحقة" amount={position.entrusted_baisa} />
          <PositionRow label="المبالغ المستحقة عليك" amount={position.payables_baisa} />
          <PositionRow label="المبالغ المحجوزة للادخار" amount={position.allocated_baisa} />
        </dl>
      </div>
    </section>
  );
}

function PositionRow({ label, amount, strong = false }: { label: string; amount: string; strong?: boolean }) {
  return (
    <div className="flex flex-wrap items-baseline justify-between gap-x-3 gap-y-1 py-2.5">
      <dt className={strong ? "font-semibold" : "text-muted"}>{label}</dt>
      <dd className={strong ? "font-semibold" : "font-medium"}><Money baisa={amount} /></dd>
    </div>
  );
}
