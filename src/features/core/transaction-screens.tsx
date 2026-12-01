import Link from "next/link";
import { notFound } from "next/navigation";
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
import { loadCoreWorkspace } from "./queries";
import { coreTransactionKindSchema, historyPage, transactionLabel } from "./model";
import { DateValue, Heading, HistoryPages, LoadError, Money, panel, secondary, Status, TransactionList } from "./presentation";

const back = { title: "المعاملات", href: "/transactions" };

export async function TransactionsScreen({ query }: { query: { page?: string | string[] } }) {
  const page = historyPage(query.page);
  const data = await loadCoreWorkspace("transactions", undefined, page);

  return (
    <>
      <Heading title="المعاملات" action={{ title: "إضافة معاملة", href: "/transactions/new", create: true }} />
      {!data ? <LoadError href="/transactions" /> : (
        <>
          <TransactionList rows={data.workspace.transactions} today={data.workspace.today} />
          <HistoryPages path="/transactions" page={page} hasMore={data.workspace.has_more} />
        </>
      )}
    </>
  );
}

export async function TransactionScreen({ id, mode, query }: {
  id?: string;
  mode: "new" | "view" | "edit";
  query?: { account?: string | string[]; kind?: string | string[]; saved?: string | string[]; voided?: string | string[] };
}) {
  if (id && !z.guid().safeParse(id).success) notFound();
  const path = id ? "/transactions/" + id : "/transactions/new";
  const data = await loadCoreWorkspace("transaction", id);
  if (!data) return <><Heading title="المعاملة" back={back} /><LoadError href={mode === "edit" ? path + "/edit" : path} /></>;
  const { workspace, subject } = data;
  const row = workspace.transactions[0];
  if (id && !row) notFound();
  const principal = row ? principalMovement(row.kind) : null;
  if (mode === "edit" && row.is_voided) notFound();
  if (mode === "edit" && row.goal_id) return <SavingsEditScreen movement={row} version={workspace.data_version} />;
  if (mode === "edit" && row.obligation_id) {
    if (principal) return <PrincipalEditScreen {...principal} movement={row} version={workspace.data_version} />;
    return <EntrustedEditScreen movement={row} version={workspace.data_version} />;
  }

  const form = { entity: "transaction", id: id ?? crypto.randomUUID(), version: workspace.data_version } as const;

  if (mode !== "view") {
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

  return (
    <>
      <Heading title={row.description} back={back} action={!row.is_voided ? { title: "تعديل المعاملة", href: path + "/edit" } : undefined} />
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
          {!row.is_voided && row.effective_on > workspace.today && (
            <DetailRow label="الحالة"><Status>بتاريخ لاحق</Status></DetailRow>
          )}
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
      {!row.is_voided && (
        <div className="mt-5">
          {row.goal_id ? (
            <SavingsForm subject={subject} command={{
              operation: "void", goal: row.goal_id, transaction: row.id, version: workspace.data_version,
            }} />
          ) : row.obligation_id && principal ? (
            <PrincipalForm subject={subject} command={{
              direction: principal.direction, operation: "void", arrangement: row.obligation_id,
              transaction: row.id, version: workspace.data_version,
            }} />
          ) : row.obligation_id ? (
            <EntrustedForm subject={subject} command={{
              operation: "void", arrangement: row.obligation_id, transaction: row.id, version: workspace.data_version,
            }} />
          ) : <CoreForm
            subject={subject}
            config={{ ...form, operation: "void", label: row.description }}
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
