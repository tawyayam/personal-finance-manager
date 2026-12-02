import Link from "next/link";
import { entrustedPath } from "@/features/entrusted/model";
import { principalMovement, principalSections } from "@/features/principal/model";
import { savingsPath } from "@/features/savings/model";
import { transactionLabel } from "./model";
import { DateValue, HistoryPages, Money, panel } from "./presentation";
import type { TransactionHistory } from "./transaction-search-model";

const revisionTime = new Intl.DateTimeFormat("en-GB", {
  timeZone: "Asia/Muscat", calendar: "gregory", numberingSystem: "latn",
  year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit", second: "2-digit",
});

export function RevisionHistory({ history, path, page }: { history: TransactionHistory; path: string; page: number }) {
  return (
    <section className={panel + " mt-5 max-w-2xl p-4 sm:p-6"} aria-labelledby="transaction-revisions">
      <h2 id="transaction-revisions" className="font-semibold">سجل التعديلات</h2>
      {history.revisions.length ? (
        <ol className="divide-y divide-divider">
          {history.revisions.map((revision) => <Revision key={revision.id} revision={revision} />)}
        </ol>
      ) : <p className="mt-2 text-sm text-muted">
        {page === 1 ? "لا توجد تعديلات أو عمليات إلغاء مسجّلة." : "لا توجد تعديلات في هذه الصفحة."}
      </p>}
      <HistoryPages path={path} page={page} hasMore={history.has_more} pageKey="revisionPage" label="صفحات سجل التعديلات" />
    </section>
  );
}

function Revision({ revision }: { revision: TransactionHistory["revisions"][number] }) {
  const { previous_values: row, current_labels: labels } = revision;
  const principal = principalMovement(row.kind);
  const obligationPath = principal ? principalSections[principal.direction].path : entrustedPath;
  return (
    <li className="py-4 last:pb-0">
      <div className="flex flex-wrap items-baseline justify-between gap-2 text-sm">
        <h3 className="font-semibold">{revision.action === "void" ? "إلغاء المعاملة" : "تعديل المعاملة"}</h3>
        <span className="text-muted">
          <time dateTime={revision.changed_at}><bdi dir="ltr">{revisionTime.format(new Date(revision.changed_at))}</bdi></time> بتوقيت مسقط
        </span>
      </div>
      <p className="mt-3 text-sm font-medium">القيم قبل {revision.action === "void" ? "الإلغاء" : "التعديل"}</p>
      <dl className="mt-2 grid gap-x-5 gap-y-2 sm:grid-cols-2">
        <HistoryField label="نوع المعاملة">{transactionLabel(row)}</HistoryField>
        <HistoryField label="المبلغ"><Money baisa={row.amount_baisa} /></HistoryField>
        <HistoryField label="تاريخ المعاملة"><DateValue date={row.effective_on} /></HistoryField>
        <HistoryField label="الوصف"><bdi>{row.description}</bdi></HistoryField>
        {row.notes !== null && <HistoryField label="ملاحظات"><bdi className="whitespace-pre-wrap">{row.notes}</bdi></HistoryField>}
        {row.counterparty != null && <HistoryField label="الطرف الآخر"><bdi>{row.counterparty}</bdi></HistoryField>}
        {row.due_on !== undefined && <HistoryField label="تاريخ الاستحقاق">
          {row.due_on ? <DateValue date={row.due_on} /> : "غير محدد"}
        </HistoryField>}
      </dl>
      {(row.source_account_id || row.destination_account_id || row.category_id || row.obligation_id || row.goal_id) && (
        <>
          <p className="mt-3 text-sm text-muted">السجلات المرتبطة بالقيم السابقة · الأسماء الحالية</p>
          <dl className="mt-2 grid gap-x-5 gap-y-2 sm:grid-cols-2">
            {row.source_account_id && <HistoryField label={row.kind === "transfer" ? "من حساب" : "الحساب"}>
              <HistoryReference id={row.source_account_id} name={labels.source_account} path="/accounts" />
            </HistoryField>}
            {row.destination_account_id && <HistoryField label={row.kind === "transfer" ? "إلى حساب" : "الحساب"}>
              <HistoryReference id={row.destination_account_id} name={labels.destination_account} path="/accounts" />
            </HistoryField>}
            {row.category_id && <HistoryField label="التصنيف">
              <HistoryReference id={row.category_id} name={labels.category} />
            </HistoryField>}
            {row.obligation_id && <HistoryField label={principal ? "المبلغ المستحق المرتبط" : "الأمانة المرتبطة"}>
              <HistoryReference id={row.obligation_id} name={labels.obligation} path={obligationPath} />
            </HistoryField>}
            {row.goal_id && <HistoryField label="هدف الادخار">
              <HistoryReference id={row.goal_id} name={labels.goal} path={savingsPath} />
            </HistoryField>}
          </dl>
        </>
      )}
    </li>
  );
}

function HistoryField({ label, children }: { label: string; children: React.ReactNode }) {
  return <div className="text-sm"><dt className="text-muted">{label}</dt><dd className="wrap-anywhere">{children}</dd></div>;
}

function HistoryReference({ id, name, path }: { id: string; name: string | null; path?: string }) {
  if (!name) return <bdi>{id}</bdi>;
  if (!path) return <bdi>{name}</bdi>;
  return <Link href={path + "/" + id} className="font-medium text-accent hover:underline"><bdi>{name}</bdi></Link>;
}
