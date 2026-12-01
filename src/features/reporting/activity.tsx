import Link from "next/link";
import { DateValue, Money, panel, secondary } from "@/features/core/presentation";
import { maxReportPage, reportHref, type ReadyReport, type ReportFilters } from "./model";

type Activity = Extract<ReadyReport, { view: "activity" }>;

export function ActivityReport({ report, filters }: { report: Activity; filters: ReportFilters }) {
  const totals = [
    { kind: "income", title: "الدخل", value: report.income_baisa, tone: "text-success" },
    { kind: "expense", title: "المصروفات", value: report.expense_baisa, tone: "text-danger" },
  ] as const;
  const largest = BigInt(report.monthly_scale_baisa);
  const page = Number(filters.page ?? "1");
  const pagination = (next: number) => reportHref({
    view: "activity", category: filters.category, from: report.from_on, through: report.through_on,
    page: next === 1 ? undefined : String(next),
  });

  return <>
    <p className="text-sm text-muted">الفترة المعروضة من <DateValue date={report.from_on} /> إلى نهاية يوم <DateValue date={report.through_on} /></p>
    <div className="grid items-start gap-3 md:grid-cols-2">
      {totals.map((total) => {
        const rows = report.breakdown.filter((row) => row.kind === total.kind);
        return <section key={total.kind} className={panel + " p-4 sm:p-5"}>
          <div className="mb-3 flex flex-wrap items-baseline justify-between gap-2">
            <h2 className="text-lg font-semibold">{total.title} حسب التصنيف</h2>
            <span className={"font-semibold " + total.tone}><Money baisa={total.value} /></span>
          </div>
          {rows.length === 0 ? <p className="text-sm text-muted">لا توجد معاملات من هذا النوع ضمن التصفية.</p> :
            <dl className="divide-y divide-divider">
              {rows.map((row) => <div key={row.id} className="flex flex-wrap justify-between gap-2 py-2 text-sm">
                <dt className="min-w-0 wrap-anywhere"><bdi>{row.name}</bdi></dt>
                <dd className="font-medium"><Money baisa={row.amount_baisa} /></dd>
              </div>)}
            </dl>}
        </section>;
      })}
    </div>
    <section className={panel + " p-3 sm:p-5"} aria-labelledby="monthly-comparison">
      <h2 className="px-1 text-lg font-semibold" id="monthly-comparison">المقارنة الشهرية</h2>
      {report.months.length === 0 ? <p className="mt-3 text-sm text-muted">لا توجد أشهر في هذه الصفحة.</p> :
      <table className="mt-3 w-full text-sm" aria-labelledby="monthly-comparison">
        <thead className="bg-surface-subtle text-muted"><tr>
          <th scope="col" className="p-2 text-start font-medium">الشهر</th>
          <th scope="col" className="p-2 text-start font-medium">الدخل</th>
          <th scope="col" className="p-2 text-start font-medium">المصروفات</th>
        </tr></thead>
        <tbody className="divide-y divide-divider">
          {report.months.map((month) => <tr key={month.month_start}>
            <th scope="row" className="p-2 text-start font-normal">
              <DateValue date={month.month_start.slice(0, 7)} />
              {month.partial && <span className="block text-xs text-muted">شهر جزئي</span>}
            </th>
            <td className="p-2"><ComparisonValue baisa={month.income_baisa} largest={largest} color="bg-success" /></td>
            <td className="p-2"><ComparisonValue baisa={month.expense_baisa} largest={largest} color="bg-danger" /></td>
          </tr>)}
        </tbody>
      </table>}
      {(page > 1 || report.has_more) && <nav aria-label="صفحات المقارنة الشهرية" className="mt-3 flex flex-wrap gap-2">
        {page > 1 && <Link className={secondary} href={pagination(page - 1)}>الصفحة السابقة</Link>}
        {report.has_more && page < maxReportPage && <Link className={secondary} href={pagination(page + 1)}>الصفحة التالية</Link>}
      </nav>}
    </section>
  </>;
}

function ComparisonValue({ baisa, largest, color }: { baisa: string; largest: bigint; color: string }) {
  const width = largest === BigInt(0) ? 0 : Number(BigInt(baisa) * BigInt(1000) / largest) / 10;
  return <>
    <div className="wrap-anywhere font-medium [&_span]:whitespace-normal"><Money baisa={baisa} /></div>
    {width > 0 && <div aria-hidden="true" className="mt-1 h-1.5 w-full rounded-full bg-divider">
      <div className={"h-full rounded-full " + color} style={{ width: width + "%" }} />
    </div>}
  </>;
}
