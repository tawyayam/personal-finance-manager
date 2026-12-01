import { Banknote, Building2, ChevronLeft, Wallet, WalletCards } from "lucide-react";
import Link from "next/link";
import { notFound } from "next/navigation";
import { z } from "zod";
import { accountTypes } from "@/features/setup/model";
import { CoreForm } from "./form-action";
import { loadCoreWorkspace } from "./queries";
import { historyPage } from "./model";
import { DateValue, Heading, HistoryPages, LoadError, Money, panel, secondary, Status, TransactionList } from "./presentation";

const accountIcons = { bank: Building2, cash: Banknote, e_wallet: WalletCards, other: Wallet };
const back = { title: "الحسابات", href: "/accounts" };
const creationDate = new Intl.DateTimeFormat("en-CA", {
  dateStyle: "short", timeZone: "Asia/Muscat", calendar: "gregory", numberingSystem: "latn",
});

export async function AccountsScreen() {
  const data = await loadCoreWorkspace("accounts");

  return (
    <>
      <Heading title="الحسابات" action={{ title: "إضافة حساب", href: "/accounts/new", create: true }} />
      {!data ? <LoadError href="/accounts" /> : data.workspace.accounts.length === 0 ? (
        <p className={panel + " p-5 text-muted"}>أضف حسابًا لتسجيل رصيده وحركاته.</p>
      ) : (
        <ul className={panel + " divide-y divide-divider overflow-hidden"}>
          {data.workspace.accounts.map((account) => {
            const Icon = accountIcons[account.account_type];
            return (
              <li key={account.id}>
                <Link href={"/accounts/" + account.id} className="flex min-h-17 flex-wrap items-center justify-between gap-x-4 gap-y-1 px-4 py-3 hover:bg-surface-hover sm:px-5">
                  <span className="flex min-w-0 flex-1 items-center gap-3">
                    <span className="grid size-10 shrink-0 place-items-center rounded-md bg-accent-surface text-accent">
                      <Icon aria-hidden="true" className="size-5" />
                    </span>
                    <span className="min-w-0 wrap-anywhere">
                      <bdi className="block font-medium">{account.name}</bdi>
                      <span className="block text-sm text-muted">{accountTypes[account.account_type]} · {account.deactivated_on ? "متوقف" : "نشط"}</span>
                    </span>
                  </span>
                  <span className="flex items-center gap-3 font-semibold">
                    <Money baisa={account.current_baisa} />
                    <ChevronLeft aria-hidden="true" className="size-4 text-muted" />
                  </span>
                </Link>
              </li>
            );
          })}
        </ul>
      )}
    </>
  );
}

export async function NewAccountScreen() {
  const data = await loadCoreWorkspace("accounts");
  return (
    <>
      <Heading title="إضافة حساب" back={back} />
      {!data ? <LoadError href="/accounts/new" /> : (
        <section className={panel + " max-w-2xl p-4 sm:p-6"}>
          <CoreForm subject={data.subject} config={{
            entity: "account", operation: "create", id: crypto.randomUUID(), version: data.workspace.data_version,
            today: data.workspace.today, openingDate: data.workspace.opening_date,
          }} submit="إضافة الحساب" />
        </section>
      )}
    </>
  );
}

export async function AccountScreen({ id, query, edit = false }: {
  id: string; query?: { page?: string | string[]; saved?: string | string[] }; edit?: boolean;
}) {
  if (!z.guid().safeParse(id).success) notFound();
  const page = edit ? 1 : historyPage(query?.page);
  const path = "/accounts/" + id;
  const data = await loadCoreWorkspace("account", id, page);
  if (!data) return <><Heading title="الحساب" back={back} /><LoadError href={edit ? path + "/edit" : path} /></>;
  const { workspace, subject } = data;
  const account = workspace.accounts[0];
  if (!account) notFound();
  const form = { entity: "account", id, version: workspace.data_version } as const;

  if (edit) {
    return (
      <>
        <Heading title="تعديل الحساب" back={{ title: account.name, href: path }} />
        <div className="grid max-w-2xl gap-4">
          <section className={panel + " space-y-3 p-4 sm:p-6"} aria-labelledby="account-details">
            <h2 id="account-details" className="font-semibold">اسم الحساب ونوعه</h2>
            <CoreForm subject={subject} config={{ ...form, operation: "details", account }} submit="حفظ بيانات الحساب" />
          </section>
          <section className={panel + " space-y-3 p-4 sm:p-6"} aria-labelledby="account-opening">
            <h2 id="account-opening" className="font-semibold">تصحيح الرصيد الافتتاحي</h2>
            <p className="text-sm text-muted">يُعاد احتساب الرصيد من تاريخ افتتاح الحساب مع إبقاء المعاملات المسجلة في السجل.</p>
            <CoreForm subject={subject} config={{ ...form, operation: "opening", account }} submit="حفظ تصحيح الرصيد" />
          </section>
        </div>
      </>
    );
  }

  return (
    <>
      <Heading title={account.name} back={back} action={{ title: "تعديل الحساب", href: path + "/edit" }} />
      {query?.saved === "1" && <p role="status" className="mb-4 text-sm text-success">أُضيف الحساب.</p>}
      <section className={panel + " overflow-hidden"} aria-label="أرصدة الحساب وبياناته">
        <dl className="grid gap-y-3 bg-surface-subtle p-4 sm:grid-cols-2 sm:p-6">
          <div className="min-w-0 border-b border-divider pb-3 sm:border-b-0 sm:border-e sm:pb-0 sm:pe-4">
            <dt className="text-sm text-muted">الرصيد الحالي</dt>
            <dd className="mt-1 text-xl font-semibold text-accent sm:text-2xl"><Money baisa={account.current_baisa} /></dd>
          </div>
          <div className="min-w-0 sm:ps-5">
            <dt className="text-sm text-muted">الرصيد الافتتاحي · <DateValue date={account.opening_date} /></dt>
            <dd className="mt-1 text-xl font-semibold sm:text-2xl"><Money baisa={account.opening_baisa} /></dd>
          </div>
        </dl>
        <dl className="grid gap-2 border-t border-divider px-4 py-3 text-sm sm:grid-cols-3 sm:px-6">
          <div><dt className="inline text-muted">النوع </dt><dd className="inline">{accountTypes[account.account_type]}</dd></div>
          <div><dt className="inline text-muted">تاريخ الإنشاء </dt><dd className="inline"><DateValue date={creationDate.format(new Date(account.created_at))} /></dd></div>
          <div><dt className="inline text-muted">الحالة </dt><dd className="inline">{account.deactivated_on ? <Status tone="warning">متوقف · <DateValue date={account.deactivated_on} /></Status> : "نشط"}</dd></div>
        </dl>
      </section>
      <section className="mt-6" aria-labelledby="account-history">
        <div className="mb-3 flex flex-wrap items-center justify-between gap-3">
          <h2 id="account-history" className="text-xl font-semibold">سجل الحساب</h2>
          {!account.deactivated_on && <Link href={"/transactions/new?account=" + id + "&kind=transfer"} className={secondary}>تحويل من الحساب</Link>}
        </div>
        <TransactionList rows={workspace.transactions} today={workspace.today} accountId={id} />
        <HistoryPages path={path} page={page} hasMore={workspace.has_more} />
      </section>
      {!account.deactivated_on && (
        <div className="mt-6">
          <CoreForm subject={subject} config={{ ...form, operation: "deactivate", label: account.name }} confirmation={{
            label: "إيقاف الحساب", title: "إيقاف الحساب", submit: "إيقاف الحساب",
            description: 'يبقى سجل حساب «' + account.name + '» متاحًا. يتم إيقاف الحساب إذا كان رصيده صفرًا ولا توجد حركات بعد اليوم.',
          }} />
        </div>
      )}
    </>
  );
}
