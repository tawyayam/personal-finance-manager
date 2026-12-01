import Link from "next/link";
import { budgetHref } from "@/features/budget/model";
import { BudgetUsageSummary } from "@/features/budget/usage";
import { DateValue, Heading, inputStyle, LoadError, Money, panel, secondary, Status } from "@/features/core/presentation";
import { loadReport } from "./data";
import { ActivityReport } from "./activity";
import { maxReportPage, reportFilters, reportHref, reportLabels, reportsPath, type ReadyReport, type Report, type ReportFilters, type ReportView } from "./model";
import { PositionSummary } from "./position";

const subsectionLink = "inline-flex min-h-11 items-center text-sm font-medium text-accent hover:underline";

export async function Reports({ query }: { query: Record<string, string | string[] | undefined> }) {
  const parsed = reportFilters.safeParse(query);
  const view = parsed.success ? parsed.data.view : undefined;

  return (
    <>
      <Heading title="التقارير المالية" back={{ href: "/more", title: "المزيد" }} />
      <nav aria-label="أنواع التقارير" className="mb-5 flex flex-wrap gap-2">
        {Object.entries(reportLabels).map(([key, label]) => (
          <Link key={key} href={reportHref({ view: key as ReportView })} aria-current={key === view ? "page" : undefined}
            className={secondary + (key === view ? " border-accent bg-accent-surface" : "")}>{label}</Link>
        ))}
      </nav>
      {parsed.success ? <SelectedReport filters={parsed.data} /> :
        <ReportMessage href={reportsPath} alert>راجع نوع التقرير والتواريخ وعوامل التصفية.</ReportMessage>}
    </>
  );
}

async function SelectedReport({ filters }: { filters: ReportFilters }) {
  const report = await loadReport(filters);
  const reset = reportHref({ view: filters.view });
  if (!report) return <LoadError href={reportHref(filters)} />;
  if (report === "missing") return <ReportMessage href={reset} alert>الحساب أو التصنيف المحدد غير متاح.</ReportMessage>;
  if (report === "invalid") return <ReportMessage href={reset} alert>راجع التواريخ وعوامل التصفية.</ReportMessage>;

  return (
    <div className="space-y-5">
      <ReportFilterForm key={reportHref(filters)} filters={filters} report={report} />
      {report.status === "unavailable" ? (
        <ReportMessage href={reset}>
          {report.opening_date > report.today
            ? <>تبدأ مساحة العمل في <DateValue date={report.opening_date} />. تتوفر التقارير من تاريخ الافتتاح.</>
            : <>اختر تاريخًا أو فترة بين افتتاح مساحة العمل في <DateValue date={report.opening_date} /> واليوم.</>}
        </ReportMessage>
      ) : <ReportContent filters={filters} report={report} />}
    </div>
  );
}

function ReportFilterForm({ filters, report }: { filters: ReportFilters; report: Report }) {
  const ready = report.status === "ready" ? report : null;
  const range = ready?.view === "activity" || ready?.view === "accounts" ? ready : null;
  const defaultMonth = ready?.view === "budget" ? ready.budget.month_start.slice(0, 7) : report.today.slice(0, 7);

  return (
    <form action={reportsPath} method="get" aria-label="عوامل تصفية التقرير"
      className={panel + " flex flex-wrap items-end gap-3 p-4"}>
      <input type="hidden" name="view" value={filters.view} />
      {filters.view === "position" && <DateFilter name="asOf" label="حتى نهاية يوم"
        value={ready?.view === "position" ? ready.as_of : filters.asOf || report.today} />}
      {(filters.view === "activity" || filters.view === "accounts") && <>
        <DateFilter name="from" label="من تاريخ" value={range?.from_on ?? filters.from} />
        <DateFilter name="through" label="إلى تاريخ" value={range?.through_on ?? (filters.through || report.today)} />
      </>}
      {filters.view === "budget" && <label className="min-w-0">
        <span className="mb-1.5 block text-sm font-medium">الشهر الميلادي</span>
        <input name="month" type="month" required dir="ltr" defaultValue={filters.month || defaultMonth} className={inputStyle} />
      </label>}
      {ready?.view === "accounts" && ready.account_options.length > 0 && <label className="min-w-0 grow sm:max-w-64">
        <span className="mb-1.5 block text-sm font-medium">الحساب</span>
        <select name="account" defaultValue={ready.account_id ?? ""} className={inputStyle}>
          {ready.account_options.map((a) => <option key={a.id} value={a.id}>{a.name}{a.deactivated_on ? " (غير نشط)" : ""}</option>)}
        </select>
      </label>}
      {ready?.view === "activity" && <label className="min-w-0 grow sm:max-w-64">
        <span className="mb-1.5 block text-sm font-medium">التصنيف</span>
        <select name="category" defaultValue={filters.category ?? ""} className={inputStyle}>
          <option value="">كل التصنيفات</option>
          {(["income", "expense"] as const).map((kind) => <optgroup key={kind} label={kind === "income" ? "الدخل" : "المصروفات"}>
            {ready.category_options.filter((c) => c.kind === kind).map((c) =>
              <option key={c.id} value={c.id}>{c.name}{c.is_archived ? " (مؤرشف)" : ""}</option>)}
          </optgroup>)}
        </select>
      </label>}
      {!ready && filters.account && <input type="hidden" name="account" value={filters.account} />}
      {!ready && filters.category && <input type="hidden" name="category" value={filters.category} />}
      <button type="submit" className={secondary}>عرض التقرير</button>
      {ready && Object.entries(filters).some(([key, value]) => key !== "view" && value) &&
        <Link href={reportHref({ view: filters.view })} className={subsectionLink}>إعادة ضبط</Link>}
    </form>
  );
}

function DateFilter({ label, name, value }: { label: string; name: string; value?: string }) {
  return <label className="min-w-0">
    <span className="mb-1.5 block text-sm font-medium">{label}</span>
    <input name={name} type="date" defaultValue={value} className={inputStyle} dir="ltr" />
  </label>;
}

function ReportMessage({ href, alert, children }: { href: string; alert?: boolean; children: React.ReactNode }) {
  return <div role={alert ? "alert" : "status"} className={panel + " p-4"}>
    <p className="text-sm text-muted">{children}</p>
    <Link href={href} className={subsectionLink}>إعادة ضبط التصفية</Link>
  </div>;
}

function ReportContent({ report, filters }: { report: ReadyReport; filters: ReportFilters }) {
  switch (report.view) {
    case "position": return <PositionReport report={report} />;
    case "activity": return <ActivityReport report={report} filters={filters} />;
    case "accounts": return <AccountsReport report={report} page={Number(filters.page ?? "1")} />;
    case "budget": return <BudgetReport budget={report.budget} today={report.today} />;
  }
}

function PositionReport({ report }: { report: Extract<ReadyReport, { view: "position" }> }) {
  const obligationGroups = [
    { kind: "entrusted", path: "/more/entrusted-money", title: "الأمانات المستحقة" },
    { kind: "receivable", path: "/more/receivables", title: "المبالغ المستحقة لك" },
    { kind: "payable", path: "/more/payables", title: "المبالغ المستحقة عليك" },
  ] as const;

  return <>
    <PositionSummary position={report.position} date={report.as_of} />
    <div className="grid items-start gap-4 md:grid-cols-2">
      <AmountList title="أرصدة الحسابات" empty="لا توجد حسابات في هذا التاريخ."
        rows={report.accounts.map((a) => ({ ...a, amount_baisa: a.current_baisa,
          href: reportHref({ view: "accounts", account: a.id, through: report.as_of }),
        }))} />
      <AmountList title="المبالغ المحجوزة للادخار" empty="لا توجد مخصصات محجوزة في هذا التاريخ."
        rows={report.savings.map((g) => ({ ...g, href: "/more/savings/" + g.id }))} />
      {obligationGroups.map((group) => <AmountList key={group.kind} title={group.title}
        empty="لا توجد أرصدة مستحقة في هذا التاريخ."
        rows={report.obligations.filter((o) => o.kind === group.kind).map((o) => ({ ...o, href: group.path + "/" + o.id }))} />)}
    </div>
  </>;
}

function AmountList({ title, rows, empty }: {
  title: string; empty: string; rows: { id: string; name: string; href: string; amount_baisa: string }[];
}) {
  return <section className={panel + " p-4"}>
    <h2 className="mb-2 text-lg font-semibold">{title}</h2>
    {rows.length === 0 ? <p className="text-sm text-muted">{empty}</p> : (
      <dl className="divide-y divide-divider">
        {rows.map((row) => <div key={row.id} className="flex flex-wrap items-baseline justify-between gap-x-3">
          <dt className="min-w-0 wrap-anywhere"><Link href={row.href} className={subsectionLink}><bdi>{row.name}</bdi></Link></dt>
          <dd className="text-sm font-medium"><Money baisa={row.amount_baisa} /></dd>
        </div>)}
      </dl>
    )}
  </section>;
}

function AccountsReport({ report, page }: { report: Extract<ReadyReport, { view: "accounts" }>; page: number }) {
  const pagination = (next: number) => reportHref({
    view: "accounts", account: report.account_id ?? undefined, from: report.from_on, through: report.through_on,
    page: next === 1 ? undefined : String(next),
  });
  return <section className={panel + " p-4 sm:p-5"}>
    <h2 className="text-lg font-semibold">أرصدة نهاية اليوم</h2>
    <p className="mt-1 text-sm text-muted"><DateValue date={report.from_on} /> إلى <DateValue date={report.through_on} /></p>
    {report.balances.length === 0 ? <p className="mt-3 text-sm text-muted">
      {report.account_opening_date && report.account_opening_date > report.through_on ?
        <>افتُتح الحساب في <DateValue date={report.account_opening_date} />، بعد الفترة المحددة.</> : "لا توجد أرصدة في هذه الصفحة."}
    </p> : <table className="mt-3 w-full text-start text-sm">
      <thead className="bg-surface-subtle text-muted"><tr>
        <th scope="col" className="p-2 text-start font-medium">التاريخ</th>
        <th scope="col" className="p-2 text-end font-medium">الرصيد</th>
      </tr></thead>
      <tbody className="divide-y divide-divider">
        {report.balances.map((row) => <tr key={row.effective_on}>
          <th scope="row" className="p-2 text-start font-normal"><DateValue date={row.effective_on} /></th>
          <td className="p-2 text-end font-medium"><Money baisa={row.amount_baisa} /></td>
        </tr>)}
      </tbody>
    </table>}
    {(page > 1 || report.has_more) && <nav aria-label="صفحات أرصدة الحساب" className="mt-3 flex flex-wrap gap-2">
      {page > 1 && <Link className={secondary} href={pagination(page - 1)}>الصفحة السابقة</Link>}
      {report.has_more && page < maxReportPage && <Link className={secondary} href={pagination(page + 1)}>الصفحة التالية</Link>}
    </nav>}
  </section>;
}

function BudgetReport({ budget, today }: { budget: Extract<ReadyReport, { view: "budget" }>["budget"]; today: string }) {
  const month = budget.month_start.slice(0, 7);
  return <>
    <section className={panel + " p-4 sm:p-5"}>
      <div className="mb-3 flex flex-wrap items-center justify-between gap-2">
        <div>
          <h2 className="text-lg font-semibold">الحد الشهري الإجمالي</h2>
          <p className="mt-1 text-sm text-muted">
            <DateValue date={month} />{today.startsWith(month) && <> · حتى نهاية يوم <DateValue date={today} /></>}
          </p>
        </div>
        <Link href={budgetHref(month, { edit: "overall" })} className={subsectionLink}>
          {budget.overall.limit_baisa === null ? "تعيين الحد" : "تعديل الحد"}
        </Link>
      </div>
      <BudgetUsageSummary title="الإنفاق الإجمالي" value={budget.overall} />
    </section>
    <section>
      <h2 className="mb-3 text-lg font-semibold">الإنفاق حسب حدود التصنيفات</h2>
      {budget.categories.length === 0 ? <p className={panel + " p-4 text-muted"}>لا توجد تصنيفات مصروفات.</p> :
        <ul className={panel + " divide-y divide-divider"}>
          {budget.categories.map((c) => <li key={c.id} className="p-4 sm:p-5">
            <div className="mb-2 flex flex-wrap items-center justify-between gap-2">
              <h3 className="min-w-0 wrap-anywhere font-semibold"><bdi>{c.name}</bdi>
                {c.is_archived && <span className="ms-2 text-sm"><Status>مؤرشف</Status></span>}
              </h3>
              <Link href={budgetHref(month, { category: c.id }) + "#budget-expenses"}
                className={subsectionLink}>عرض المصروفات</Link>
            </div>
            <BudgetUsageSummary title={c.name} value={c} />
          </li>)}
        </ul>}
    </section>
  </>;
}
