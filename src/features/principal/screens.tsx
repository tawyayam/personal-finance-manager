import Link from "next/link";
import { notFound } from "next/navigation";
import { z } from "zod";
import { historyPage, type Transaction } from "@/features/core/model";
import { DateValue, Heading, HistoryPages, LoadError, Money, panel, secondary, Status, TransactionList } from "@/features/core/presentation";
import { PrincipalForm } from "./form";
import { principalSections, principalStatusLabels, type PrincipalDirection, type PrincipalKind } from "./model";
import { loadPrincipalWorkspace } from "./queries";

const correctionTitle = "تصحيح المبلغ الافتتاحي";
const owedLabel = { receivable: "إجمالي المبالغ المستحقة لك", payable: "إجمالي المبالغ المستحقة عليك" };

function SummaryAmount({ label, amount }: { label: string; amount: string }) {
  return <div className="bg-surface px-4 py-3 sm:p-5"><dt className="text-sm text-muted">{label}</dt>
    <dd className="mt-0.5 text-xl font-semibold"><Money baisa={amount} /></dd></div>;
}

export async function PrincipalListScreen({ direction }: { direction: PrincipalDirection }) {
  const section = principalSections[direction];
  const data = await loadPrincipalWorkspace(direction);
  const workspace = data?.workspace;
  return (
    <>
      <Heading title={section.title} action={{ title: section.create, href: section.path + "/new", create: true }} />
      {!workspace ? <LoadError href={section.path} /> : <>
        <dl className={panel + " mb-6 grid gap-px overflow-hidden bg-divider sm:grid-cols-3"}>
          <SummaryAmount label={owedLabel[direction]} amount={direction === "receivable" ? workspace.receivables_baisa : workspace.payables_baisa} />
          <SummaryAmount label={direction === "receivable" ? "إجمالي الأصول المالية" : "إجمالي أرصدة الحسابات"}
            amount={direction === "receivable" ? workspace.assets_baisa : workspace.cash_baisa} />
          <SummaryAmount label="الأموال الشخصية المتاحة" amount={workspace.available_baisa} />
        </dl>
        {workspace.arrangements.length === 0 ? <p className={panel + " p-5 text-muted"}>لا توجد مبالغ مسجّلة هنا.</p> :
          <ul className={panel + " divide-y divide-divider"}>
            {workspace.arrangements.map((item) => (
              <li key={item.id}>
                <Link href={section.path + "/" + item.id} className="grid grid-cols-[minmax(0,1fr)_auto] gap-2 p-4 hover:bg-surface-hover sm:px-5">
                  <span className="min-w-0 wrap-anywhere">
                    <bdi className="block font-semibold">{item.counterparty}</bdi>
                    {item.due_on && <span className="block text-sm text-muted">السداد المتوقع <DateValue date={item.due_on} /></span>}
                  </span>
                  <span className="text-end text-sm font-medium">
                    <Money baisa={item.outstanding_baisa} />
                    <span className="block"><Status>{principalStatusLabels[item.status]}</Status></span>
                  </span>
                </Link>
              </li>
            ))}
          </ul>}
      </>}
    </>
  );
}

function AddAccount() {
  return <><p className="mb-3 text-muted">أضف حسابًا نشطًا لتسجيل المعاملة.</p><Link href="/accounts/new" className={secondary}>إضافة حساب</Link></>;
}

export async function NewPrincipalScreen({ direction }: { direction: PrincipalDirection }) {
  const section = principalSections[direction];
  const data = await loadPrincipalWorkspace(direction);
  return (
    <>
      <Heading title={section.create} back={{ title: section.title, href: section.path }} />
      {!data ? <LoadError href={section.path + "/new"} /> : (
        <section className={panel + " max-w-2xl p-4 sm:p-6"}>
          {data.workspace.accounts.every((account) => account.deactivated_on) ? <AddAccount /> : (
            <PrincipalForm subject={data.subject} command={{
              direction, operation: "create", kind: section.originationKind,
              arrangement: crypto.randomUUID(), transaction: crypto.randomUUID(), version: data.workspace.data_version,
            }} context={{ accounts: data.workspace.accounts, openingDate: data.workspace.opening_date, today: data.workspace.today }} />
          )}
        </section>
      )}
    </>
  );
}

function Detail({ label, children }: { label: string; children: React.ReactNode }) {
  return <div className="min-w-0"><dt className="text-sm text-muted">{label}</dt><dd>{children}</dd></div>;
}

export async function PrincipalDetailScreen({ direction, id, query }: {
  direction: PrincipalDirection; id: string; query: { page?: string | string[]; action?: string | string[]; saved?: string | string[] };
}) {
  if (!z.guid().safeParse(id).success) notFound();
  const section = principalSections[direction];
  const path = section.path + "/" + id;
  const back = { title: section.title, href: section.path };
  const page = historyPage(query.page);
  const data = await loadPrincipalWorkspace(direction, id, page);
  if (!data) return <><Heading title={section.title} back={back} /><LoadError href={path} /></>;
  const { workspace, subject } = data;
  const arrangement = workspace.arrangements[0];
  if (!arrangement) notFound();
  const action = z.enum(["repay", "full", "opening"]).safeParse(query.action).data;
  const canRepay = arrangement.status === "outstanding" || arrangement.status === "upcoming";
  const canPayFull = arrangement.status === "outstanding";
  const isOpening = arrangement.opening_baisa !== null;

  if (action) {
    if (action === "opening" ? !isOpening : action === "full" ? !canPayFull : !canRepay) notFound();
    const ticket = { direction, arrangement: id, version: workspace.data_version };
    return (
      <>
        <Heading title={action === "opening" ? correctionTitle : action === "full" ? section.full : section.repay}
          back={{ title: arrangement.counterparty, href: path }} />
        <section className={panel + " max-w-2xl p-4 sm:p-6"}>
          {action !== "opening" && workspace.accounts.every((account) => account.deactivated_on) ? <AddAccount /> : (
            <PrincipalForm key={action} subject={subject} command={action === "opening" ? { ...ticket, operation: "opening" } :
              { ...ticket, operation: "create", kind: section.repaymentKind, transaction: crypto.randomUUID() }}
              context={{ arrangement, accounts: workspace.accounts, openingDate: workspace.opening_date,
                today: workspace.today, fillRemaining: action === "full" }} />
          )}
        </section>
      </>
    );
  }

  return (
    <>
      <Heading title={arrangement.counterparty} back={back} />
      {query.saved === "1" && <p role="status" className="mb-4 text-sm text-success">حُفظ التغيير.</p>}
      <section className={panel + " mb-6 max-w-3xl overflow-hidden"} aria-label="تفاصيل المبلغ المستحق">
        <dl className="divide-y divide-divider">
          <div className="flex flex-wrap items-baseline justify-between gap-2 bg-surface-subtle p-4 sm:px-6">
            <dt className="font-medium">أصل المبلغ المتبقي</dt>
            <dd className="text-xl font-semibold"><Money baisa={arrangement.outstanding_baisa} /></dd>
          </div>
          <div className="grid grid-cols-1 gap-4 p-4 sm:grid-cols-2 sm:px-6">
            <Detail label="الحالة"><Status>{principalStatusLabels[arrangement.status]}</Status></Detail>
            {arrangement.original_baisa && <Detail label="المبلغ الأصلي"><Money baisa={arrangement.original_baisa} /></Detail>}
            {arrangement.original_on && <Detail label="التاريخ الأصلي"><DateValue date={arrangement.original_on} /></Detail>}
            {arrangement.opening_baisa !== null && <>
              <Detail label="تاريخ الافتتاح"><DateValue date={arrangement.starts_on} /></Detail>
              <Detail label="المبلغ المتبقي عند الافتتاح"><Money baisa={arrangement.opening_baisa} /></Detail>
            </>}
            {arrangement.repaid_total_baisa !== null && <Detail label="إجمالي المبلغ المسدّد">
              <Money baisa={arrangement.repaid_total_baisa} />
            </Detail>}
            {isOpening && <Detail label="المبلغ المسدّد منذ الافتتاح"><Money baisa={arrangement.repaid_baisa} /></Detail>}
            {arrangement.due_on && <Detail label="تاريخ السداد المتوقع"><DateValue date={arrangement.due_on} /></Detail>}
            {arrangement.notes && <div className="sm:col-span-2"><Detail label="ملاحظات">
              <p className="wrap-anywhere whitespace-pre-wrap">{arrangement.notes}</p>
            </Detail></div>}
          </div>
        </dl>
        {(canRepay || isOpening) && <div className="flex flex-wrap gap-2 border-t border-divider p-4 sm:px-6">
          {canRepay && <Link className={secondary} href={path + "?action=repay"}>{section.repay}</Link>}
          {canPayFull && <Link className={secondary} href={path + "?action=full"}>{section.full}</Link>}
          {isOpening && <Link className={secondary} href={path + "?action=opening"}>{correctionTitle}</Link>}
        </div>}
      </section>
      <section aria-labelledby="principal-history">
        <h2 id="principal-history" className="mb-3 text-xl font-semibold">سجل الحركات</h2>
        <TransactionList rows={workspace.transactions} today={workspace.today} />
        <HistoryPages path={path} page={page} hasMore={workspace.has_more} />
      </section>
    </>
  );
}

export async function PrincipalEditScreen({ direction, kind, movement, version, detailHref, editHref }: {
  direction: PrincipalDirection; kind: PrincipalKind; movement: Transaction; version: string; detailHref: string; editHref: string;
}) {
  if (!movement.obligation_id || movement.is_voided) notFound();
  const data = await loadPrincipalWorkspace(direction, movement.obligation_id);
  if (!data || data.workspace.data_version !== version) return <LoadError href={editHref} />;
  const { workspace, subject } = data;
  const arrangement = workspace.arrangements[0];
  if (!arrangement) notFound();
  return (
    <>
      <Heading title="تعديل المعاملة" back={{ title: "تفاصيل المعاملة", href: detailHref }} />
      <section className={panel + " max-w-2xl p-4 sm:p-6"}>
        <PrincipalForm subject={subject} command={{ direction, operation: "edit", arrangement: arrangement.id,
          transaction: movement.id, kind, version }}
          context={{ arrangement, movement, accounts: workspace.accounts, openingDate: workspace.opening_date, today: workspace.today }} />
      </section>
    </>
  );
}
