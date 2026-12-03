import Link from "next/link";
import { notFound } from "next/navigation";
import { historyPage } from "@/features/core/model";
import { DateValue, Heading, inputStyle, LoadError, Money, panel, secondary, Status } from "@/features/core/presentation";
import { loadBudgetWorkspace, saveBudgetLimit, saveDashboardBudgetCategory } from "./data";
import { BudgetLimitForm, DashboardCategoryForm } from "./form";
import { budgetCategoryId, budgetHref, budgetsPath, monthInput } from "./model";
import { BudgetUsageSummary } from "./usage";

export async function BudgetScreen({ query }: {
  query: { month?: string | string[]; category?: string | string[]; edit?: string | string[]; page?: string | string[]; saved?: string | string[] };
}) {
  const month = monthInput.safeParse(query.month).data;
  const category = budgetCategoryId.safeParse(query.category).data;
  const page = historyPage(query.page);
  const result = await loadBudgetWorkspace(month, category, page);
  if (result === "category-missing") notFound();
  if (!result) return <><Heading title="الميزانيات" /><LoadError href={month ? budgetHref(month) : budgetsPath} /></>;

  const { subject, workspace, dashboardCategoryId, unallocated } = result;
  const selectedMonth = workspace.month_start.slice(0, 7);
  const limit = query.edit === "overall" ? workspace.overall : workspace.categories.find((item) => item.id === query.edit);
  const editCategory = query.edit === "overall" ? undefined : workspace.categories.find((item) => item.id === query.edit);
  const closeHref = budgetHref(selectedMonth, { category, page });
  const version = workspace.data_version;
  const editCategoryId = editCategory?.id ?? null;

  async function save(values: Record<string, string>) {
    "use server";
    return saveBudgetLimit(subject, selectedMonth, editCategoryId, version, values);
  }

  async function selectDashboardCategory(_previous: string | null, data: FormData) {
    "use server";
    return saveDashboardBudgetCategory(subject, selectedMonth, data.get("category"));
  }

  return (
    <>
      <Heading title="الميزانيات" />
      <form action={budgetsPath} className={panel + " mb-5 flex flex-wrap items-end gap-3 p-4"}>
        <label className="min-w-0 space-y-1.5">
          <span className="block text-sm font-medium">الشهر الميلادي</span>
          <input className={inputStyle} name="month" type="month" dir="ltr" defaultValue={selectedMonth} required />
        </label>
        <button className={secondary} type="submit">عرض الشهر</button>
      </form>
      {query.saved === "1" && <p role="status" className="mb-4 text-sm text-success">حُفظ حد الإنفاق.</p>}
      {limit && !(editCategory?.is_archived && editCategory.limit_baisa === null) && (
        <section className={panel + " mb-5 max-w-xl p-4"} aria-labelledby="budget-edit">
          <div className="mb-3 flex flex-wrap items-center justify-between gap-2">
            <h2 id="budget-edit" className="min-w-0 break-words text-lg font-semibold">
              {editCategory ? <>حد <bdi>{editCategory.name}</bdi></> : "الحد الشهري الإجمالي"}
            </h2>
            <Link className="text-sm font-medium text-accent hover:underline" href={closeHref}>إغلاق التعديل</Link>
          </div>
          <BudgetLimitForm key={editCategoryId ?? "overall"} previous={limit.limit_baisa}
            href={budgetHref(selectedMonth, { category, page, saved: true })} save={save} />
        </section>
      )}
      <section className={panel + " mb-6 p-4 sm:p-5"} aria-labelledby="budget-overall">
        <div className="mb-3 flex flex-wrap items-center justify-between gap-2">
          <h2 id="budget-overall" className="text-lg font-semibold">الحد الشهري الإجمالي</h2>
          <Link className={secondary} href={budgetHref(selectedMonth, { category, edit: "overall", page })}>
            {workspace.overall.limit_baisa === null ? "تعيين الحد" : "تعديل الحد"}
          </Link>
        </div>
        <BudgetUsageSummary title="الإنفاق الإجمالي" value={workspace.overall} unallocated={unallocated} />
      </section>
      <section className="mb-6" aria-labelledby="budget-categories">
        <h2 id="budget-categories" className="mb-3 text-xl font-semibold">حدود التصنيفات</h2>
        {workspace.categories.length === 0 ? <p className={panel + " p-4 text-muted"}>لا توجد تصنيفات مصروفات.</p> : (
          <ul className={panel + " divide-y divide-divider"}>
            {workspace.categories.map((item) => (
              <li key={item.id} className="p-4 sm:p-5">
                <div className="mb-2 flex flex-wrap items-center justify-between gap-x-4 gap-y-1">
                  <div className="min-w-0 wrap-anywhere">
                    <h3 className="inline font-semibold"><bdi>{item.name}</bdi></h3>
                    {item.is_archived && <span className="ms-2 text-xs"><Status>مؤرشف</Status></span>}
                  </div>
                  <div className="flex flex-wrap gap-3 text-sm font-medium text-accent">
                    {(!item.is_archived || item.limit_baisa !== null) &&
                      <Link className="inline-flex min-h-11 items-center hover:underline" href={budgetHref(selectedMonth, { category, edit: item.id, page })}>
                        <span>{item.limit_baisa === null ? "تعيين الحد" : "تعديل الحد"}</span>
                      </Link>}
                    <Link className="inline-flex min-h-11 items-center hover:underline" href={budgetHref(selectedMonth, { category: item.id }) + "#budget-expenses"}>
                      عرض المصروفات
                    </Link>
                    {(item.limit_baisa !== null || dashboardCategoryId === item.id) &&
                      <DashboardCategoryForm categoryId={item.id} name={item.name}
                        selected={dashboardCategoryId === item.id} save={selectDashboardCategory} />}
                  </div>
                </div>
                <BudgetUsageSummary title={item.name} value={item} />
              </li>
            ))}
          </ul>
        )}
      </section>
      <section id="budget-expenses" aria-labelledby="budget-expense-title">
        <div className="mb-3 flex flex-wrap items-center gap-3">
          <h2 id="budget-expense-title" className="text-xl font-semibold">مصروفات الشهر</h2>
          {category && <>
            <bdi className="text-muted">{workspace.categories.find((item) => item.id === category)?.name}</bdi>
            <Link className="text-sm font-medium text-accent hover:underline" href={budgetHref(selectedMonth) + "#budget-expenses"}>عرض كل المصروفات</Link>
          </>}
        </div>
        {workspace.expenses.length === 0 ? <p className={panel + " p-4 text-muted"}>لا توجد مصروفات في هذه الصفحة.</p> : (
          <ul className={panel + " divide-y divide-divider"}>
            {workspace.expenses.map((entry) => (
              <li key={entry.id}>
                <Link href={"/transactions/" + entry.id} className="grid grid-cols-[minmax(0,1fr)_auto] gap-3 p-4 hover:bg-surface-hover">
                  <div className="min-w-0 wrap-anywhere">
                    <bdi className="block font-medium">{entry.description}</bdi>
                    <span className="text-sm text-muted"><bdi>{entry.category_name}</bdi> · <DateValue date={entry.effective_on} /></span>
                  </div>
                  <span className="text-sm font-semibold"><Money baisa={entry.amount_baisa} /></span>
                </Link>
              </li>
            ))}
          </ul>
        )}
        {(page > 1 || workspace.has_more) && <nav className="mt-3 flex flex-wrap items-center gap-3" aria-label="صفحات المصروفات">
          {page > 1 && <Link className={secondary} href={budgetHref(selectedMonth, { category, page: page - 1 }) + "#budget-expenses"}>الصفحة السابقة</Link>}
          {workspace.has_more && <Link className={secondary} href={budgetHref(selectedMonth, { category, page: page + 1 }) + "#budget-expenses"}>الصفحة التالية</Link>}
        </nav>}
      </section>
    </>
  );
}
