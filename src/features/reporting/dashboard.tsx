import Link from "next/link";
import { BudgetDifference, BudgetUsageSummary } from "@/features/budget/usage";
import { budgetHref } from "@/features/budget/model";
import { DateValue, Heading, LoadError, Money, panel, secondary, TransactionList } from "@/features/core/presentation";
import { loadDashboard } from "./data";
import { reportHref, reportsPath, type AccountBalanceRow } from "./model";
import { PositionSummary } from "./position";

export async function Dashboard() {
  const data = await loadDashboard();
  const categoryLimits = data?.status === "ready"
    ? data.budget.categories.filter((category) => category.limit_baisa !== null) : [];
  const featuredCategory = data?.status === "ready" ? data.featuredCategory : undefined;
  return (
    <>
      <Heading title="الرئيسية" action={{ title: "إضافة معاملة", href: "/transactions/new", create: true }} />
      {!data ? <LoadError href="/" /> : data.status === "unavailable" ? (
        <p className={panel + " p-4 text-muted"}>
          تبدأ مساحة العمل في <DateValue date={data.opening_date} />. تظهر الأرصدة والنشاط من تاريخ الافتتاح.
        </p>
      ) : (
        <div className="space-y-7">
          <PositionSummary position={data.position} date={data.today} />
          <ActiveAccountBalances accounts={data.active_accounts} />
          <section aria-labelledby="monthly-activity">
            <div className="mb-3 flex flex-wrap items-baseline justify-between gap-2">
              <h2 id="monthly-activity" className="text-xl font-semibold">نشاط الشهر</h2>
              <p className="text-sm text-muted"><DateValue date={data.month_start} /> إلى <DateValue date={data.today} /></p>
            </div>
            <div className="grid gap-3 lg:grid-cols-[minmax(0,0.75fr)_minmax(0,1fr)]">
              <div className={panel + " p-4 sm:p-5"}>
                <dl className="flex flex-wrap gap-x-6 gap-y-3">
                  <div>
                    <dt className="text-sm text-muted">الدخل</dt>
                    <dd className="mt-1 text-lg font-semibold text-success"><Money baisa={data.income_baisa} /></dd>
                  </div>
                  <div>
                    <dt className="text-sm text-muted">المصروفات</dt>
                    <dd className="mt-1 text-lg font-semibold text-danger"><Money baisa={data.budget.overall.spent_baisa} /></dd>
                  </div>
                </dl>
                <Link className="inline-flex min-h-11 items-center text-sm font-medium text-accent hover:underline"
                  href={reportHref({ view: "activity", from: data.month_start, through: data.today })}>تفاصيل الدخل والمصروفات</Link>
              </div>
              <div className={panel + " p-4 sm:p-5"}>
                <div className="mb-2 flex flex-wrap items-center justify-between gap-x-3">
                  <h3 className="font-semibold">الميزانية الشهرية</h3>
                  <Link className="inline-flex min-h-11 items-center text-sm font-medium text-accent hover:underline"
                    href={data.budget.overall.limit_baisa === null && categoryLimits.length === 0 ? budgetHref(data.month_start.slice(0, 7), { edit: "overall" })
                      : reportHref({ view: "budget", month: data.month_start.slice(0, 7) })}>
                    {data.budget.overall.limit_baisa === null && categoryLimits.length === 0 ? "تعيين الحد" : "عرض الأداء"}
                  </Link>
                </div>
                <BudgetUsageSummary value={data.budget.overall} title="الإنفاق الإجمالي" />
                {featuredCategory && featuredCategory.remaining_baisa !== null && (
                  <dl className="mt-3 border-t border-divider pt-3 text-sm">
                    <BudgetDifference amount={featuredCategory.remaining_baisa}
                      label={<><bdi>{featuredCategory.name}</bdi> · المتبقي</>}
                      exceededLabel={<><bdi>{featuredCategory.name}</bdi> · مقدار التجاوز</>} />
                  </dl>
                )}
                {data.budget.overall.limit_baisa === null && categoryLimits.length > 0 &&
                  <p className="mt-2 text-sm text-muted">حدود التصنيفات متاحة في تقرير أداء الميزانية.</p>}
              </div>
            </div>
          </section>
          <section aria-labelledby="recent-transactions">
            <header className="mb-3 flex flex-wrap items-center justify-between gap-2">
              <h2 id="recent-transactions" className="text-xl font-semibold">أحدث المعاملات</h2>
              <Link className="inline-flex min-h-11 items-center text-sm font-medium text-accent hover:underline" href="/transactions">كل المعاملات</Link>
            </header>
            {data.recent.length ? <TransactionList rows={data.recent} today={data.today} /> :
              <p className={panel + " p-4 text-sm text-muted"}>لا توجد معاملات مسجّلة حتى اليوم.</p>}
          </section>
          <Link className={secondary} href={reportsPath}>عرض التقارير المالية</Link>
        </div>
      )}
    </>
  );
}

function ActiveAccountBalances({ accounts }: { accounts: AccountBalanceRow[] }) {
  const total = accounts.reduce((sum, account) => sum + BigInt(account.current_baisa), BigInt(0)).toString();

  return (
    <section aria-labelledby="active-account-balances">
      <h2 id="active-account-balances" className="mb-3 text-xl font-semibold">أرصدة حساباتي</h2>
      <div className={panel}>
        {accounts.length === 0 && <p className="px-4 py-3 text-sm text-muted sm:px-5">لا توجد حسابات نشطة.</p>}
        <dl className="divide-y divide-divider">
          {accounts.map((account) => (
            <div key={account.id} className="flex flex-wrap items-center justify-between gap-x-4 px-4 py-2 sm:px-5">
              <dt className="min-w-0 wrap-anywhere">
                <Link className="inline-flex min-h-11 items-center font-medium text-accent hover:underline" href={"/accounts/" + account.id}>
                  <bdi>{account.name}</bdi>
                </Link>
              </dt>
              <dd className="font-medium"><Money baisa={account.current_baisa} /></dd>
            </div>
          ))}
          <div className="flex flex-wrap items-baseline justify-between gap-x-4 rounded-b-lg border-t border-divider bg-surface-subtle px-4 py-3 font-semibold sm:px-5">
            <dt>إجمالي أرصدة الحسابات النشطة</dt>
            <dd><Money baisa={total} /></dd>
          </div>
        </dl>
      </div>
    </section>
  );
}
