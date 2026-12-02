import Link from "next/link";
import { notFound, redirect } from "next/navigation";
import { z } from "zod";
import { EntrustedForm } from "@/features/entrusted/form";
import { entrustedPath } from "@/features/entrusted/model";
import { EntrustedEditScreen } from "@/features/entrusted/screens";
import { PrincipalForm } from "@/features/principal/form";
import { principalMovement, principalSections } from "@/features/principal/model";
import { PrincipalEditScreen } from "@/features/principal/screens";
import { SavingsForm } from "@/features/savings/form";
import { savingsPath } from "@/features/savings/model";
import { SavingsEditScreen } from "@/features/savings/screens";
import { CoreForm } from "./form-action";
import { loadCoreWorkspace, loadTransactionHistory, searchTransactions } from "./queries";
import { coreTransactionKindSchema, historyPage, transactionLabel } from "./model";
import { DateValue, Heading, HistoryPages, LoadError, Money, panel, secondary, Status, TransactionList } from "./presentation";
import { RevisionHistory } from "./revision-history";
import { RestoreTransactionFocus, TransactionSearchControls } from "./transaction-search-controls";
import { parseTransactionSearch, transactionListLocation, transactionLocation, type SearchParams } from "./transaction-search-model";

const back = { title: "المعاملات", href: "/transactions" };

export async function TransactionsScreen({ query }: { query: SearchParams }) {
  const { page, fields, params, result, restore } = parseTransactionSearch(query);
  const location = "/transactions" + (params.size ? "?" + params : "");
  const match = result.success ? await searchTransactions(result.data, page) : "invalid";
  const invalid = match === "invalid";
  const options = invalid ? await searchTransactions({}, 1) : match;
  const data = options === "invalid" ? null : options;
  const list = match === "invalid" ? null : match;
  const filtered = Object.values(fields).some((value) => value.trim());
  const issue = result.error?.issues[0];
  const inputError = issue?.path[0] === "amount" ? "أدخل مبلغًا صحيحًا بحد أقصى ثلاث منازل عشرية ضمن النطاق المسموح."
    : issue?.path[0] === "from" || issue?.path[0] === "through"
      ? issue.code === "custom" ? issue.message : "أدخل تاريخًا ميلاديًا صحيحًا."
      : invalid ? "تحقق من قيم الفلاتر ثم حاول مرة أخرى." : undefined;

  if (restore && page > 1 && list && !list.transactions.length) {
    params.delete("page");
    params.set("restore", restore);
    redirect("/transactions?" + params);
  }

  return (
    <>
      <Heading title="المعاملات" action={{ title: "إضافة معاملة", href: "/transactions/new", create: true }} />
      <TransactionSearchControls key={location} fields={fields} accounts={data?.accounts ?? []}
        categories={data?.categories ?? []} error={inputError} />
      {!data && <LoadError href={location} />}
      {list && (
        <section aria-labelledby="transaction-results">
          <h2 id="transaction-results" tabIndex={-1} className="mb-3 scroll-my-24 text-base font-semibold">
            {filtered ? "نتائج البحث" : "سجل المعاملات"}
          </h2>
          {restore && <RestoreTransactionFocus id={restore} />}
          {list.transactions.length ? (
            <>
              {filtered && <p role="status" className="mb-3 text-sm text-muted">
                معاملات في هذه الصفحة <bdi dir="ltr">{list.transactions.length}</bdi>
              </p>}
              <TransactionList rows={list.transactions} today={list.today} listOrigin={params.toString()} />
            </>
          ) : (
            <p role="status" className={panel + " px-4 py-5 text-muted"}>
              {!list.has_transactions ? "لا توجد معاملات بعد. يمكنك إضافة معاملتك الأولى."
                : page > 1 ? "لا توجد معاملات في هذه الصفحة."
                  : "لا توجد معاملات تطابق الفلاتر. جرّب تعديلها أو مسحها."}
            </p>
          )}
          <HistoryPages path={location} page={page} hasMore={list.has_more} />
        </section>
      )}
    </>
  );
}

export async function TransactionScreen({ id, mode, query }: {
  id?: string;
  mode: "new" | "view" | "edit";
  query?: SearchParams;
}) {
  if (id && !z.guid().safeParse(id).success) notFound();
  if (mode === "view") {
    if (!id) notFound();
    return <TransactionDetails id={id} query={query ?? {}} />;
  }
  const path = id ? transactionLocation(id, query?.list) : "/transactions/new";
  const editPath = id ? transactionLocation(id, query?.list, true) : path;
  const data = await loadCoreWorkspace("transaction", id);
  if (!data) return <><Heading title="المعاملة" back={back} /><LoadError href={editPath} /></>;
  const { workspace, subject } = data;
  const row = workspace.transactions[0];
  if (id && !row) notFound();
  const principal = row ? principalMovement(row.kind) : null;
  if (mode === "edit" && row.is_voided) notFound();
  if (mode === "edit" && row.goal_id) return <SavingsEditScreen movement={row} version={workspace.data_version} detailHref={path} editHref={editPath} />;
  if (mode === "edit" && row.obligation_id) {
    if (principal) return <PrincipalEditScreen {...principal} movement={row} version={workspace.data_version} detailHref={path} editHref={editPath} />;
    return <EntrustedEditScreen movement={row} version={workspace.data_version} detailHref={path} editHref={editPath} />;
  }

  const form = { entity: "transaction", id: id ?? crypto.randomUUID(), version: workspace.data_version } as const;

  const kind = coreTransactionKindSchema.safeParse(query?.kind).data;
  const source = workspace.accounts.find((account) => !account.deactivated_on && account.id === query?.account)?.id;
  return (
    <>
      <Heading title={mode === "edit" ? "تعديل المعاملة" : "إضافة معاملة"} back={mode === "edit" ? { title: "تفاصيل المعاملة", href: path } : back} />
      {mode === "new" && workspace.accounts.every((account) => account.deactivated_on) ? (
        <section className={panel + " max-w-2xl p-4 sm:p-6"}>
          <p className="mb-3 text-muted">أضف حسابًا نشطًا لتسجيل معاملة.</p>
          <Link href="/accounts/new" className={secondary}>إضافة حساب</Link>
        </section>
      ) : (
        <section className={panel + " max-w-2xl p-4 sm:p-6"}>
          <CoreForm subject={subject} config={{
            ...form, operation: mode === "edit" ? "edit" : "create", transaction: row,
            accounts: workspace.accounts, categories: workspace.categories,
            openingDate: workspace.opening_date, today: workspace.today,
            initialKind: kind, initialSource: source,
          }} submit={mode === "edit" ? "حفظ التعديل" : "إضافة المعاملة"} />
        </section>
      )}
    </>
  );
}

async function TransactionDetails({ id, query }: { id: string; query: SearchParams }) {
  const page = historyPage(query.revisionPage);
  const path = transactionLocation(id, query.list);
  const listBack = { ...back, href: transactionListLocation(query.list, id) };
  const data = await loadTransactionHistory(id, page);
  if (!data) return <><Heading title="المعاملة" back={listBack} /><LoadError href={path} /></>;
  const { history, subject } = data;
  const row = history.transaction;
  const principal = principalMovement(row.kind);

  return (
    <>
      <Heading title={row.description} back={listBack} action={!row.is_voided
        ? { title: "تعديل المعاملة", href: transactionLocation(id, query.list, true) } : undefined} />
      {query?.saved === "1" && <p role="status" className="mb-4 text-sm text-success">حُفظت المعاملة.</p>}
      {query?.voided === "1" && row.is_voided && <p role="status" className="mb-4 text-sm text-success">أُلغيت المعاملة.</p>}
      <section className={panel + " max-w-2xl overflow-hidden"} aria-label="تفاصيل المعاملة">
        <div className="flex flex-wrap items-baseline justify-between gap-3 border-b border-divider bg-surface-subtle p-4 sm:px-6">
          <span className="font-medium">{transactionLabel(row)}</span>
          <span className="text-xl font-semibold"><Money baisa={row.amount_baisa} /></span>
        </div>
        <dl className="divide-y divide-divider px-4 sm:px-6">
          <DetailRow label="تاريخ المعاملة"><DateValue date={row.effective_on} /></DetailRow>
          {row.is_voided && <DetailRow label="الحالة"><Status tone="warning">ملغاة</Status></DetailRow>}
          {!row.is_voided && row.effective_on > history.today && (
            <DetailRow label="الحالة"><Status>بتاريخ لاحق</Status></DetailRow>
          )}
          {!row.is_voided && history.is_corrected && <DetailRow label="التصحيح"><Status>معدّلة</Status></DetailRow>}
          {row.source_account_id && <DetailRow label={row.kind === "transfer" ? "من حساب" : "الحساب"}><AccountLink id={row.source_account_id} name={row.source_name} /></DetailRow>}
          {row.destination_account_id && <DetailRow label={row.kind === "transfer" ? "إلى حساب" : "الحساب"}><AccountLink id={row.destination_account_id} name={row.destination_name} /></DetailRow>}
          {row.obligation_id && (
            <DetailRow label={principal ? "المبلغ المستحق المرتبط" : "الأمانة المرتبطة"}><Link
              href={(principal ? principalSections[principal.direction].path : entrustedPath) + "/" + row.obligation_id}
              className="font-medium text-accent hover:underline">
              <bdi>{row.obligation_owner}</bdi>
            </Link></DetailRow>
          )}
          {row.category_name && <DetailRow label="التصنيف"><bdi>{row.category_name}</bdi></DetailRow>}
          {row.goal_id && <DetailRow label="هدف الادخار"><Link href={savingsPath + "/" + row.goal_id}
            className="font-medium text-accent hover:underline"><bdi>{row.goal_name}</bdi></Link></DetailRow>}
          {row.notes && <DetailRow label="ملاحظات"><span className="whitespace-pre-wrap">{row.notes}</span></DetailRow>}
        </dl>
      </section>
      <RevisionHistory history={history} path={path} page={page} />
      {!row.is_voided && (
        <div className="mt-5">
          {row.goal_id ? (
            <SavingsForm subject={subject} command={{
              operation: "void", goal: row.goal_id, transaction: row.id, version: history.data_version,
            }} />
          ) : row.obligation_id && principal ? (
            <PrincipalForm subject={subject} command={{
              direction: principal.direction, operation: "void", arrangement: row.obligation_id,
              transaction: row.id, version: history.data_version,
            }} />
          ) : row.obligation_id ? (
            <EntrustedForm subject={subject} command={{
              operation: "void", arrangement: row.obligation_id, transaction: row.id, version: history.data_version,
            }} />
          ) : <CoreForm
            subject={subject}
            config={{ entity: "transaction", id, version: history.data_version, operation: "void", label: row.description }}
            confirmation={{
              label: "إلغاء المعاملة", title: "إلغاء المعاملة", submit: "إلغاء المعاملة",
              description: 'سيُستبعد أثر «' + row.description + '» عند احتساب الأرصدة، وستبقى المعاملة ظاهرة في السجل بحالة ملغاة.',
            }}
          />}
        </div>
      )}
    </>
  );
}

function DetailRow({ label, children }: { label: string; children: React.ReactNode }) {
  return <div className="grid gap-1 py-3 text-sm sm:grid-cols-[9rem_minmax(0,1fr)]"><dt className="text-muted">{label}</dt><dd className="wrap-anywhere">{children}</dd></div>;
}

function AccountLink({ id, name }: { id: string; name: string | null }) {
  return <Link href={"/accounts/" + id} className="font-medium text-accent hover:underline"><bdi>{name}</bdi></Link>;
}
