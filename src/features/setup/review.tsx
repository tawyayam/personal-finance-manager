import Link from "next/link";
import { Check } from "lucide-react";
import { accountTypes, formatBaisa, obligationTypes, openingAccountLabel, type SavedSetup, type SetupPayload } from "./model";

export const primaryButton = "inline-flex min-h-11 cursor-pointer items-center justify-center rounded-md bg-accent px-5 py-2 font-medium text-on-accent hover:brightness-95 disabled:cursor-not-allowed disabled:opacity-60";
export const secondaryButton = "inline-flex min-h-11 cursor-pointer items-center justify-center rounded-md border border-divider px-4 py-2 font-medium text-accent hover:bg-surface-hover";

type Totals = SavedSetup["totals"];
type ReviewModel = {
  date: string;
  accounts: { name: string; amount_baisa: string; account_type: keyof typeof accountTypes }[];
  obligations: (SetupPayload["obligations"][number] & { accountName?: string })[];
  savings: SetupPayload["savings"];
  totals: Totals;
  categories?: SavedSetup["categories"];
};

const metrics: { key: keyof Totals; label: string }[] = [
  { key: "cash", label: "إجمالي أرصدة الحسابات" },
  { key: "receivables", label: "المبالغ المستحقة لك" },
  { key: "assets", label: "إجمالي الأصول المالية" },
  { key: "entrusted", label: "الأمانات القائمة" },
  { key: "payables", label: "المبالغ المستحقة عليك" },
  { key: "net", label: "صافي المركز المالي الشخصي" },
  { key: "allocated", label: "المبلغ المخصّص للادخار" },
];

function Money({ value }: { value: string }) {
  return <span className="whitespace-nowrap"><bdi dir="ltr" className="tabular-nums">{formatBaisa(value)}</bdi> ر.ع.</span>;
}

function RecordGroup({ title, empty, children }: { title: string; empty?: boolean; children: React.ReactNode }) {
  return (
    <section className="border-t border-divider pt-4">
      <h3 className="font-semibold">{title}</h3>
      {empty ? <p className="mt-2 text-sm text-muted">لا توجد سجلات.</p> : <ul className="mt-1 divide-y divide-divider">{children}</ul>}
    </section>
  );
}

function ReviewRow({ title, amount, children }: { title: string; amount: string; children: React.ReactNode }) {
  return (
    <li className="flex flex-wrap items-start justify-between gap-x-4 gap-y-1 py-3">
      <div className="min-w-0 flex-1 basis-40 break-words">
        <bdi className="font-medium">{title}</bdi>
        <div className="mt-1 space-y-1 text-sm text-muted">{children}</div>
      </div>
      <span className="font-medium"><Money value={amount} /></span>
    </li>
  );
}

export function OpeningReview({ date, accounts, obligations, savings, totals, categories }: ReviewModel) {
  return (
    <div className="space-y-5">
      <p className="font-medium text-muted">تاريخ الافتتاح <bdi dir="ltr" className="ms-2 text-foreground">{date}</bdi></p>
      <section aria-label="ملخّص المركز الافتتاحي" className="rounded-md border border-divider bg-surface-subtle">
        <div className="flex flex-wrap items-baseline justify-between gap-x-4 gap-y-1 border-b border-divider px-4 py-4">
          <h3 className="font-semibold">الأموال الشخصية المتاحة</h3>
          <span className="text-xl font-semibold text-accent"><Money value={totals.available} /></span>
        </div>
        <dl className="divide-y divide-divider px-4">
          {metrics.map(({ key, label }) => (
            <div key={key} className="flex flex-wrap justify-between gap-x-4 gap-y-1 py-2.5 text-sm">
              <dt>{label}</dt>
              <dd className="font-medium"><Money value={totals[key]} /></dd>
            </div>
          ))}
        </dl>
      </section>
      <RecordGroup title="الحسابات الافتتاحية">
        {accounts.map((account, index) => (
          <ReviewRow key={index} title={openingAccountLabel(accounts, index)} amount={account.amount_baisa}><p>{accountTypes[account.account_type]}</p></ReviewRow>
        ))}
      </RecordGroup>
      <RecordGroup title="الالتزامات والمبالغ المستحقة" empty={obligations.length === 0}>
        {obligations.map((row, index) => (
          <ReviewRow key={index} title={row.counterparty} amount={row.amount_baisa}>
            <p>{obligationTypes[row.kind]}{row.accountName && <> · <bdi>{row.accountName}</bdi></>}</p>
            {row.original_amount_baisa && <p>المبلغ الأصلي <Money value={row.original_amount_baisa} /></p>}
            {row.original_on && <p>التاريخ الأصلي <bdi dir="ltr">{row.original_on}</bdi></p>}
            {row.due_on && <p>تاريخ الاستحقاق <bdi dir="ltr">{row.due_on}</bdi></p>}
            {row.notes && <p className="whitespace-pre-wrap">{row.notes}</p>}
          </ReviewRow>
        ))}
      </RecordGroup>
      <RecordGroup title="الادخار والمخصصات" empty={savings.length === 0}>
        {savings.map((row, index) => (
          <ReviewRow key={index} title={row.name} amount={row.amount_baisa}>
            {row.target_baisa && <p>المبلغ المستهدف <Money value={row.target_baisa} /></p>}
            {row.target_on && <p>التاريخ المستهدف <bdi dir="ltr">{row.target_on}</bdi></p>}
          </ReviewRow>
        ))}
      </RecordGroup>
      {categories && (
        <section className="border-t border-divider pt-4">
          <h3 className="font-semibold">التصنيفات النشطة</h3>
          <dl className="mt-2 space-y-2 text-sm text-muted">
            <div><dt className="inline font-medium text-foreground">الدخل </dt><dd className="inline">{categories.filter((category) => category.kind === "income").map((category) => category.name).join("، ")}</dd></div>
            <div><dt className="inline font-medium text-foreground">المصروفات </dt><dd className="inline">{categories.filter((category) => category.kind === "expense").map((category) => category.name).join("، ")}</dd></div>
          </dl>
        </section>
      )}
    </div>
  );
}

export function SetupComplete({ saved, alreadyFinalized = false }: { saved: SavedSetup; alreadyFinalized?: boolean }) {
  return (
    <section className="mx-auto mt-8 max-w-3xl rounded-lg border border-divider bg-surface p-5 shadow-panel sm:p-8" aria-labelledby="setup-complete">
      <h1 id="setup-complete" tabIndex={-1} className="mb-5 flex items-center gap-2 text-2xl font-semibold">
        <Check aria-hidden="true" className="size-6 shrink-0 text-success" />
        {alreadyFinalized ? "إعداد مساحة العمل محفوظ بالفعل" : "تم حفظ إعداد مساحة العمل"}
      </h1>
      {alreadyFinalized && <p className="mb-4 text-muted">تظهر أدناه الأرصدة الافتتاحية المحفوظة سابقًا.</p>}
      <OpeningReview
        date={saved.opening_date}
        accounts={saved.accounts}
        obligations={saved.obligations.map((row) => {
          const index = saved.accounts.findIndex((account) => account.id === row.account_id);
          return { ...row, account_index: null, accountName: index < 0 ? undefined : openingAccountLabel(saved.accounts, index) };
        })}
        savings={saved.savings}
        totals={saved.totals}
        categories={saved.categories}
      />
      <Link className={`mt-6 ${primaryButton}`} href="/">الانتقال إلى مساحة العمل</Link>
    </section>
  );
}
