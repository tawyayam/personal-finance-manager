import Link from "next/link";
import { notFound } from "next/navigation";
import { z } from "zod";
import { historyPage, transactionKinds, type Transaction } from "@/features/core/model";
import { AmountProgress, DateValue, Heading, HistoryPages, LoadError, Money, panel, secondary, Status, TransactionList } from "@/features/core/presentation";
import { loadSavingsWorkspace } from "./data";
import { SavingsForm } from "./form";
import { savingsKind, savingsPath, type SavingsGoal } from "./model";

const back = { title: "الادخار والمخصصات", href: savingsPath };
const createTitle = "إضافة هدف ادخار";
const correctionTitle = "تصحيح المخصّص الافتتاحي";
const actionTitles = {
  allocate: transactionKinds.savings_allocate, release: transactionKinds.savings_release,
  details: "تعديل تفاصيل الهدف", opening: correctionTitle,
};

function GoalStatus({ goal }: { goal: SavingsGoal }) {
  if (goal.is_archived) return <Status>مؤرشف</Status>;
  if (goal.target_baisa !== null && BigInt(goal.reserved_baisa) >= BigInt(goal.target_baisa)) {
    return <span className="font-medium text-success">اكتمل الهدف</span>;
  }
  return <Status>نشط</Status>;
}

export async function SavingsListScreen() {
  const result = await loadSavingsWorkspace();
  return (
    <>
      <Heading title={back.title} action={{ title: createTitle, href: savingsPath + "/new", create: true }} />
      {!result ? <LoadError href={savingsPath} /> : <>
        <dl className={panel + " mb-5 grid gap-px overflow-hidden bg-divider sm:grid-cols-3"}>
          {[
            ["إجمالي أرصدة الحسابات", result.workspace.cash_baisa],
            ["إجمالي المخصّصات", result.workspace.allocated_baisa],
            ["الأموال الشخصية المتاحة", result.workspace.available_baisa],
          ].map(([label, value]) => (
            <div key={label} className="bg-surface p-4">
              <dt className="text-sm text-muted">{label}</dt>
              <dd className="text-xl font-semibold"><Money baisa={value} /></dd>
            </div>
          ))}
        </dl>
        {result.workspace.goals.length === 0 ? <p className={panel + " p-4 text-muted"}>لا توجد أهداف ادخار مسجّلة.</p> : (
          <ul className={panel + " divide-y divide-divider"}>
            {result.workspace.goals.map((goal) => (
              <li key={goal.id}>
                <Link href={savingsPath + "/" + goal.id} className="block min-w-0 space-y-2 p-4 hover:bg-surface-hover sm:px-5">
                  <div className="flex flex-wrap items-start justify-between gap-2">
                    <bdi className="min-w-0 wrap-anywhere font-semibold">{goal.name}</bdi>
                    <span className="text-sm font-semibold"><Money baisa={goal.reserved_baisa} /></span>
                  </div>
                  <div className="flex flex-wrap justify-between gap-2 text-sm">
                    <GoalStatus goal={goal} />
                    {goal.target_baisa && <span className="text-muted">من <Money baisa={goal.target_baisa} /></span>}
                  </div>
                  {goal.target_baisa && <AmountProgress amount={goal.reserved_baisa} target={goal.target_baisa} label={"تقدّم " + goal.name} />}
                </Link>
              </li>
            ))}
          </ul>
        )}
      </>}
    </>
  );
}

export async function NewSavingsScreen() {
  const result = await loadSavingsWorkspace();
  return (
    <>
      <Heading title={createTitle} back={back} />
      {!result ? <LoadError href={savingsPath + "/new"} /> : (
        <section className={panel + " max-w-2xl p-4 sm:p-6"}>
          <SavingsForm subject={result.subject} command={{ operation: "create-goal", goal: crypto.randomUUID(),
            version: result.workspace.data_version }} context={{ openingDate: result.workspace.opening_date, today: result.workspace.today }} />
        </section>
      )}
    </>
  );
}

export async function SavingsDetailScreen({ id, query }: {
  id: string; query: { page?: string | string[]; action?: string | string[]; saved?: string | string[] };
}) {
  if (!z.guid().safeParse(id).success) notFound();
  const path = savingsPath + "/" + id;
  const page = historyPage(query.page);
  const result = await loadSavingsWorkspace(id, page);
  if (!result) return <><Heading title="هدف الادخار" back={back} /><LoadError href={path} /></>;
  const { subject, workspace } = result;
  const goal = workspace.goals[0];
  if (!goal) notFound();
  const action = z.enum(["allocate", "release", "details", "opening"]).safeParse(query.action).data;
  const ticket = { goal: id, version: workspace.data_version };

  if (action) {
    const movement = action === "allocate" || action === "release";
    if ((movement && goal.is_archived) || (action === "opening" && goal.opening_baisa === null)) notFound();
    return (
      <>
        <Heading title={actionTitles[action]} back={{ title: goal.name, href: path }} />
        <section className={panel + " max-w-2xl p-4 sm:p-6"}>
          <SavingsForm key={action} subject={subject} command={movement ? { ...ticket, operation: "create",
            kind: action === "allocate" ? "savings_allocate" : "savings_release", transaction: crypto.randomUUID() } :
            { ...ticket, operation: action }}
            context={{ goal, openingDate: workspace.opening_date, today: workspace.today }} />
        </section>
      </>
    );
  }

  return (
    <>
      <Heading title={goal.name} back={back} />
      {query.saved === "1" && <p role="status" className="mb-4 text-sm text-success">حُفظ التغيير.</p>}
      <section className={panel + " mb-6 max-w-3xl overflow-hidden"} aria-label="تفاصيل الهدف">
        <dl className="divide-y divide-divider">
          <div className="flex flex-wrap items-baseline justify-between gap-2 bg-surface-subtle p-4 sm:px-6">
            <dt className="font-medium">المبلغ المخصّص</dt>
            <dd className="text-xl font-semibold"><Money baisa={goal.reserved_baisa} /></dd>
          </div>
          <div className="grid grid-cols-2 gap-4 p-4 text-sm sm:px-6">
            <div><dt className="text-muted">الحالة</dt><dd><GoalStatus goal={goal} /></dd></div>
            <div><dt className="text-muted">{goal.opening_baisa === null ? "تاريخ بدء الهدف" : "تاريخ افتتاح مساحة العمل"}</dt>
              <dd><DateValue date={goal.starts_on} /></dd></div>
            {goal.opening_baisa !== null && <div><dt className="text-muted">المخصّص الافتتاحي</dt>
              <dd><Money baisa={goal.opening_baisa} /></dd></div>}
            {goal.target_on && <div><dt className="text-muted">التاريخ المستهدف</dt><dd><DateValue date={goal.target_on} /></dd></div>}
            {goal.target_baisa && <div className="col-span-2 space-y-1">
              <dt className="text-muted">المبلغ المستهدف</dt><dd><Money baisa={goal.target_baisa} /></dd>
              <dd><AmountProgress amount={goal.reserved_baisa} target={goal.target_baisa} label={"تقدّم " + goal.name} /></dd>
            </div>}
          </div>
        </dl>
        <div className="flex flex-wrap gap-2 border-t border-divider p-4 sm:px-6">
          {!goal.is_archived && <>
            <Link className={secondary} href={path + "?action=allocate"}>{actionTitles.allocate}</Link>
            <Link className={secondary} href={path + "?action=release"}>{actionTitles.release}</Link>
          </>}
          <Link className={secondary} href={path + "?action=details"}>{actionTitles.details}</Link>
          {goal.opening_baisa !== null && <Link className={secondary} href={path + "?action=opening"}>{correctionTitle}</Link>}
          {!goal.is_archived && <SavingsForm subject={subject} command={{ ...ticket, operation: "archive" }} />}
        </div>
      </section>
      <section aria-labelledby="savings-history">
        <h2 id="savings-history" className="mb-3 text-xl font-semibold">سجل الحركات</h2>
        {goal.opening_baisa !== null && <p className="mb-3 text-sm text-muted">يبدأ الرصيد من المخصّص الافتتاحي أعلاه.</p>}
        <TransactionList rows={workspace.transactions} today={workspace.today} />
        <HistoryPages path={path} page={page} hasMore={workspace.has_more} />
      </section>
    </>
  );
}

export async function SavingsEditScreen({ movement, version, detailHref, editHref }: {
  movement: Transaction; version: string; detailHref: string; editHref: string;
}) {
  const kind = savingsKind.safeParse(movement.kind);
  if (!movement.goal_id || movement.is_voided || !kind.success) notFound();
  const result = await loadSavingsWorkspace(movement.goal_id);
  if (!result || result.workspace.data_version !== version) return <LoadError href={editHref} />;
  const { subject, workspace } = result;
  const goal = workspace.goals[0];
  if (!goal) notFound();
  return (
    <>
      <Heading title="تعديل حركة الادخار" back={{ title: "تفاصيل المعاملة", href: detailHref }} />
      <section className={panel + " max-w-2xl p-4 sm:p-6"}>
        <SavingsForm subject={subject} command={{ operation: "edit", goal: goal.id, transaction: movement.id,
          kind: kind.data, version }} context={{ goal, movement, openingDate: workspace.opening_date, today: workspace.today }} />
      </section>
    </>
  );
}
