import { ArrowLeft, ChevronLeft, Plus } from "lucide-react";
import Link from "next/link";
import { NavigationPending } from "@/components/shared/navigation-pending";
import { transactionLocation } from "./transaction-search-model";
import { formatBaisa } from "@/features/setup/model";
import { transactionLabel, type Transaction } from "./model";

export const panel = "rounded-lg border border-divider bg-surface";
export const primary = "inline-flex min-h-11 items-center justify-center gap-2 rounded-md bg-accent px-4 py-2 font-medium text-on-accent hover:brightness-95 disabled:opacity-60";
export const secondary = "inline-flex min-h-11 items-center justify-center gap-2 rounded-md border border-divider bg-surface px-4 py-2 font-medium text-accent hover:bg-surface-hover disabled:opacity-60";
export const inputStyle = "min-h-11 w-full rounded-md border border-divider bg-surface px-3 py-2 text-foreground aria-invalid:border-danger";

export function Money({ baisa, prefix }: { baisa: string; prefix?: "+" | "-" }) {
  return <span className="whitespace-nowrap"><bdi dir="ltr" className="tabular-nums">{prefix}{formatBaisa(baisa)}</bdi> ر.ع.</span>;
}

export function DateValue({ date }: { date: string }) {
  return <bdi dir="ltr" className="whitespace-nowrap tabular-nums">{date}</bdi>;
}

export function AmountProgress({ amount, target, label, tone = "success" }: {
  amount: string; target: string; label: string; tone?: "success" | "warning" | "accent";
}) {
  if (target === "0") return null;
  const full = BigInt(1000);
  const tenths = BigInt(amount) * full / BigInt(target);
  const width = Number(tenths > full ? full : tenths) / 10;
  const fraction = tenths % BigInt(10);
  const percent = tenths === full && BigInt(amount) > BigInt(target)
    ? ">100%" : (tenths / BigInt(10)).toString() + (fraction ? "." + fraction : "") + "%";
  const fill = { success: "bg-success", warning: "bg-warning", accent: "bg-accent" }[tone];
  return (
    <div className="flex min-w-0 items-center gap-2 text-xs text-muted">
      <div role="progressbar" aria-label={label} aria-valuenow={width}
        aria-valuetext={percent} className="h-1.5 min-w-0 flex-1 overflow-hidden rounded-full bg-divider">
        <div className={"h-full rounded-full " + fill} style={{ width: width + "%" }} />
      </div>
      <bdi dir="ltr" className="tabular-nums">{percent}</bdi>
    </div>
  );
}

export function Heading({ title, action, back }: {
  title: string;
  action?: { title: string; href: string; create?: boolean };
  back?: { title: string; href: string };
}) {
  return (
    <header className="mb-6">
      {back && (
        <Link href={back.href} className="relative mb-2 inline-flex min-h-11 items-center gap-2 text-sm font-medium text-accent hover:underline">
          <ArrowLeft aria-hidden="true" className="size-4 rtl:rotate-180" />
          {back.title}
          <NavigationPending />
        </Link>
      )}
      <div className="flex flex-wrap items-center justify-between gap-3">
        <h1 className="min-w-0 wrap-anywhere text-3xl font-semibold leading-tight"><bdi>{title}</bdi></h1>
        {action && (
          <Link href={action.href} className={"relative " + primary}>
            {action.create && <Plus aria-hidden="true" className="size-4" />}
            {action.title}
            <NavigationPending />
          </Link>
        )}
      </div>
    </header>
  );
}

export function Status({ children, tone = "neutral" }: { children: React.ReactNode; tone?: "neutral" | "warning" }) {
  return (
    <span className={tone === "warning" ? "font-medium text-warning" : "text-muted"}>{children}</span>
  );
}

export function LoadError({ href }: { href: string }) {
  return (
    <section role="alert" className={panel + " space-y-3 p-5"}>
      <h2 className="font-semibold">تعذّر تحميل البيانات</h2>
      <Link href={href} className={secondary} replace>أعد المحاولة</Link>
    </section>
  );
}

export function TransactionList({ rows, today, accountId, listOrigin }: {
  rows: (Transaction & { is_corrected?: boolean })[]; today: string; accountId?: string; listOrigin?: string;
}) {
  if (rows.length === 0) return <p className={panel + " px-4 py-5 text-muted"}>لا توجد معاملات في هذه الصفحة.</p>;

  return (
    <ul className={panel + " divide-y divide-divider overflow-hidden"}>
      {rows.map((row) => {
        const prefix = row.is_voided ? undefined : accountId
          ? row.destination_account_id === accountId ? "+" : "-"
          : row.kind === "income" ? "+" : row.kind === "expense" ? "-" : undefined;
        const amountClass = prefix === "+" ? "text-success" : prefix === "-" ? "text-danger" : "text-foreground";

        return (
          <li key={row.id}>
            <Link id={listOrigin !== undefined ? "transaction-" + row.id : undefined} href={transactionLocation(row.id, listOrigin)}
              className="grid scroll-mt-24 scroll-mb-24 grid-cols-[minmax(0,1fr)_auto] gap-x-4 gap-y-1 px-4 py-3.5 hover:bg-surface-hover sm:grid-cols-[7.7rem_minmax(0,1fr)_auto_auto] sm:items-center sm:px-5 lg:scroll-mb-0">
              <span className="row-start-2 text-xs text-muted sm:col-start-1 sm:row-start-1 sm:text-sm"><DateValue date={row.effective_on} /></span>
              <span className="col-start-1 row-start-1 min-w-0 wrap-anywhere sm:col-start-2">
                <span className="block font-medium"><bdi>{row.description}</bdi></span>
                <span className="block text-sm text-muted">
                  {transactionLabel(row)}
                  {row.category_name && <> · <bdi>{row.category_name}</bdi></>}
                  {!accountId && (row.source_name || row.destination_name) && (
                    <> · <bdi>{[row.source_name, row.destination_name].filter(Boolean).join(" / ")}</bdi></>
                  )}
                </span>
              </span>
              <span className={"col-start-2 row-span-2 row-start-1 self-center text-end text-sm font-semibold sm:col-start-3 sm:row-span-1 " + amountClass}>
                <Money baisa={row.amount_baisa} prefix={prefix} />
                {row.is_voided && <span className="block text-xs"><Status tone="warning">ملغاة</Status></span>}
                {!row.is_voided && row.effective_on > today && <span className="block text-xs"><Status>بتاريخ لاحق</Status></span>}
                {!row.is_voided && row.is_corrected && <span className="block text-xs"><Status>معدّلة</Status></span>}
              </span>
              <ChevronLeft aria-hidden="true" className="hidden size-4 text-muted sm:block" />
            </Link>
          </li>
        );
      })}
    </ul>
  );
}

export function HistoryPages({ path, page, hasMore, pageKey = "page", label = "صفحات المعاملات" }: {
  path: string; page: number; hasMore: boolean; pageKey?: string; label?: string;
}) {
  if (page === 1 && !hasMore) return null;
  function pageHref(number: number) {
    const [pathname, query] = path.split("?");
    const params = new URLSearchParams(query);
    if (number > 1) params.set(pageKey, String(number));
    else params.delete(pageKey);
    return pathname + (params.size ? "?" + params : "");
  }
  return (
    <nav aria-label={label} className="mt-3 flex flex-wrap items-center gap-3 text-sm">
      {page > 1 && <Link href={pageHref(page - 1)} className={secondary}>الصفحة السابقة</Link>}
      <span className="text-muted">صفحة <bdi dir="ltr">{page}</bdi></span>
      {hasMore && <Link href={pageHref(page + 1)} className={secondary}>الصفحة التالية</Link>}
    </nav>
  );
}
