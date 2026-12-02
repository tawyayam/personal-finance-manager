import Link from "next/link";
import { notFound } from "next/navigation";
import { z } from "zod";
import { historyPage, type Transaction } from "@/features/core/model";
import { DateValue, Heading, HistoryPages, LoadError, Money, panel, secondary, Status, TransactionList } from "@/features/core/presentation";
import { EntrustedForm } from "./form";
import { actionKinds, actionLabels, entrustedPath, isEntrustedKind, statusLabels } from "./model";
import { loadEntrustedWorkspace } from "./queries";

const back = { title: "الأمانات", href: entrustedPath };
const newAction = { title: "تسجيل أمانة جديدة", href: entrustedPath + "/new", create: true };
const correctionTitle = "تصحيح مبلغ الأمانة الافتتاحي";

export async function EntrustedListScreen() {
  const data = await loadEntrustedWorkspace();
  return (
    <>
      <Heading title="الأمانات" action={newAction} />
      {!data ? <LoadError href={entrustedPath} /> : (
        <>
          <dl className={panel + " mb-6 grid gap-px overflow-hidden bg-divider sm:grid-cols-3"}>
            <SummaryValue label="إجمالي أرصدة الحسابات" amount={data.workspace.cash_baisa} />
            <SummaryValue label="الأمانات القائمة" amount={data.workspace.entrusted_baisa} />
            <SummaryValue label="الأموال الشخصية المتاحة" amount={data.workspace.available_baisa} />
          </dl>
          {data.workspace.arrangements.length === 0 ? (
            <p className={panel + " p-5 text-muted"}>لا توجد أمانات مسجلة.</p>
          ) : (
            <ul className={panel + " divide-y divide-divider"}>
              {data.workspace.arrangements.map((item) => (
                <li key={item.id}>
                  <Link href={entrustedPath + "/" + item.id}
                    className="grid grid-cols-[minmax(0,1fr)_auto] gap-2 p-4 hover:bg-surface-hover sm:px-5">
                    <span className="min-w-0 wrap-anywhere">
                      <bdi className="block font-semibold">{item.counterparty}</bdi>
                      <bdi className="block text-sm text-muted">{item.account_name}</bdi>
                    </span>
                    <span className="text-end text-sm font-medium">
                      <Money baisa={item.outstanding_baisa} />
                      <span className="block"><Status>{statusLabels[item.status]}</Status></span>
                    </span>
                  </Link>
                </li>
              ))}
            </ul>
          )}
        </>
      )}
    </>
  );
}

function SummaryValue({ label, amount }: { label: string; amount: string }) {
  return <div className="bg-surface px-4 py-3 sm:p-5"><dt className="text-sm text-muted">{label}</dt>
    <dd className="mt-0.5 text-xl font-semibold"><Money baisa={amount} /></dd></div>;
}

export async function NewEntrustedScreen() {
  const data = await loadEntrustedWorkspace();
  return (
    <>
      <Heading title={newAction.title} back={back} />
      {!data ? <LoadError href={newAction.href} /> : (
        <section className={panel + " max-w-2xl p-4 sm:p-6"}>
          {data.workspace.accounts.every((account) => account.deactivated_on) ? (
            <><p className="mb-3 text-muted">أضف حسابًا نشطًا لاستلام الأمانة فيه.</p>
              <Link href="/accounts/new" className={secondary}>إضافة حساب</Link></>
          ) : (
            <EntrustedForm subject={data.subject} command={{
              operation: "create", kind: "entrusted_initial",
              arrangement: crypto.randomUUID(), transaction: crypto.randomUUID(), version: data.workspace.data_version,
            }} context={{ accounts: data.workspace.accounts, openingDate: data.workspace.opening_date, today: data.workspace.today }} />
          )}
        </section>
      )}
    </>
  );
}

export async function EntrustedDetailScreen({ id, query }: {
  id: string; query: { page?: string | string[]; action?: string | string[]; saved?: string | string[] };
}) {
  if (!z.guid().safeParse(id).success) notFound();
  const path = entrustedPath + "/" + id;
  const page = historyPage(query.page);
  const data = await loadEntrustedWorkspace(id, page);
  if (!data) return <><Heading title="الأمانة" back={back} /><LoadError href={path} /></>;
  const { workspace, subject } = data;
  const arrangement = workspace.arrangements[0];
  if (!arrangement) notFound();
  const action = z.enum(["receive", "transfer", "pay", "return", "opening"]).safeParse(query.action).data;

  if (action) {
    if (arrangement.status === "voided" || (action === "opening" && arrangement.opening_baisa === null)) notFound();
    const ticket = { arrangement: id, version: workspace.data_version };
    return (
      <>
        <Heading title={action === "opening" ? correctionTitle : actionLabels[actionKinds[action]]}
          back={{ title: arrangement.counterparty, href: path }} />
        <section className={panel + " max-w-2xl p-4 sm:p-6"}>
          <EntrustedForm key={action} subject={subject}
            command={action === "opening" ? { ...ticket, operation: "opening" } :
              { ...ticket, operation: "create", kind: actionKinds[action], transaction: crypto.randomUUID() }}
            context={{ arrangement, accounts: workspace.accounts, openingDate: workspace.opening_date, today: workspace.today }} />
        </section>
      </>
    );
  }

  return (
    <>
      <Heading title={arrangement.counterparty} back={back} />
      {query.saved === "1" && <p role="status" className="mb-4 text-sm text-success">حُفظ التغيير.</p>}
      <section className={panel + " mb-6 max-w-3xl overflow-hidden"} aria-label="تفاصيل الأمانة">
        <dl className="divide-y divide-divider">
          <div className="flex flex-wrap items-baseline justify-between gap-2 bg-surface-subtle p-4 sm:px-6">
            <dt className="font-medium">المبلغ المتبقي</dt>
            <dd className="text-xl font-semibold"><Money baisa={arrangement.outstanding_baisa} /></dd>
          </div>
          <div className="grid gap-4 p-4 sm:grid-cols-2 sm:px-6">
            <div><dt className="text-sm text-muted">الحساب المرتبط</dt><dd>
              <Link className="font-medium text-accent hover:underline" href={"/accounts/" + arrangement.account_id}>
                <bdi>{arrangement.account_name}</bdi>
              </Link>
            </dd></div>
            <div><dt className="text-sm text-muted">الحالة</dt><dd><Status>{statusLabels[arrangement.status]}</Status></dd></div>
            {arrangement.receipt_on && <div><dt className="text-sm text-muted">تاريخ الاستلام</dt><dd><DateValue date={arrangement.receipt_on} /></dd></div>}
            {arrangement.due_on && <div><dt className="text-sm text-muted">تاريخ الاستحقاق</dt><dd><DateValue date={arrangement.due_on} /></dd></div>}
            {arrangement.opening_baisa !== null ? (
              <>
                <div><dt className="text-sm text-muted">تاريخ الافتتاح</dt><dd><DateValue date={arrangement.starts_on} /></dd></div>
                <div><dt className="text-sm text-muted">مبلغ الأمانة الافتتاحي</dt><dd><Money baisa={arrangement.opening_baisa} /></dd></div>
                {arrangement.initial_baisa !== arrangement.opening_baisa &&
                  <div><dt className="text-sm text-muted">المبلغ الأصلي</dt><dd><Money baisa={arrangement.initial_baisa} /></dd></div>}
              </>
            ) : <div><dt className="text-sm text-muted">مبلغ الاستلام الأول</dt><dd><Money baisa={arrangement.initial_baisa} /></dd></div>}
            {arrangement.notes && <div className="sm:col-span-2"><dt className="text-sm text-muted">ملاحظات</dt>
              <dd className="wrap-anywhere whitespace-pre-wrap">{arrangement.notes}</dd></div>}
          </div>
        </dl>
        {arrangement.status !== "voided" && (
          <div className="flex flex-wrap gap-2 border-t border-divider p-4 sm:px-6">
            {Object.entries(actionKinds).map(([key, kind]) => (
              <Link key={key} className={secondary} href={path + "?action=" + key}>{actionLabels[kind]}</Link>
            ))}
            {arrangement.opening_baisa !== null && <Link className={secondary} href={path + "?action=opening"}>{correctionTitle}</Link>}
          </div>
        )}
      </section>
      <section aria-labelledby="entrusted-history">
        <h2 id="entrusted-history" className="mb-3 text-xl font-semibold">سجل الحركات</h2>
        {arrangement.opening_baisa !== null && <p className="mb-3 text-sm text-muted">يبدأ هذا السجل من مبلغ الأمانة الافتتاحي أعلاه.</p>}
        <TransactionList rows={workspace.transactions} today={workspace.today} />
        <HistoryPages path={path} page={page} hasMore={workspace.has_more} />
      </section>
    </>
  );
}

export async function EntrustedEditScreen({ movement, version, detailHref, editHref }: {
  movement: Transaction; version: string; detailHref: string; editHref: string;
}) {
  if (!movement.obligation_id || movement.is_voided || !isEntrustedKind(movement.kind)) notFound();
  const data = await loadEntrustedWorkspace(movement.obligation_id);
  if (!data || data.workspace.data_version !== version) return <LoadError href={editHref} />;
  const { workspace, subject } = data;
  const arrangement = workspace.arrangements[0];
  if (!arrangement) notFound();
  return (
    <>
      <Heading title="تعديل حركة الأمانة" back={{ title: "تفاصيل المعاملة", href: detailHref }} />
      <section className={panel + " max-w-2xl p-4 sm:p-6"}>
        <EntrustedForm subject={subject} command={{ operation: "edit", kind: movement.kind, arrangement: arrangement.id,
          transaction: movement.id, version: workspace.data_version }}
          context={{ accounts: workspace.accounts, openingDate: workspace.opening_date, today: workspace.today, arrangement, movement }} />
      </section>
    </>
  );
}
