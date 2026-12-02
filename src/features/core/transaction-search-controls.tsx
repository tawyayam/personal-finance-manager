"use client";

import Link from "next/link";
import { useEffect, useState } from "react";
import { ListFilter } from "lucide-react";
import { openingAccountLabel } from "@/features/setup/model";
import { transactionKinds } from "./model";
import { DateValue, inputStyle, panel, primary, secondary } from "./presentation";
import type { SearchFields, TransactionSearch } from "./transaction-search-model";

export function TransactionSearchControls({ fields, accounts, categories, error }: {
  fields: SearchFields;
  accounts: TransactionSearch["accounts"];
  categories: TransactionSearch["categories"];
  error?: string;
}) {
  const [expanded, setExpanded] = useState(Boolean(error));
  const account = accounts.find(({ id }) => id === fields.account);
  const category = categories.find(({ id }) => id === fields.category);
  const kindLabel = Object.entries(transactionKinds).find(([kind]) => kind === fields.kind)?.[1];
  const active = Object.values(fields).some((value) => value.trim());
  const dateFilter = fields.from || fields.through;
  const hasRange = fields.from && fields.through && fields.from !== fields.through;
  const labelStyle = "block min-w-0 space-y-1.5 text-sm font-medium";
  const chip = "rounded-md bg-surface-subtle px-2.5 py-1 wrap-anywhere";

  return (
    <section className={panel + " mb-4 p-4 sm:p-5"} aria-label="البحث وتصفية المعاملات">
      <form action="/transactions" className="space-y-4" role="search" aria-label="البحث في المعاملات">
        <div className="flex flex-wrap items-end gap-3">
          <label className={labelStyle + " grow basis-40"}>
            <span>البحث في وصف المعاملة</span>
            <input className={inputStyle} type="search" name="q" defaultValue={fields.q} maxLength={200} dir="auto" />
          </label>
          <button type="button" className={secondary + " md:hidden"} aria-controls="transaction-filters"
            aria-expanded={expanded} onClick={() => setExpanded(!expanded)}>
            <ListFilter aria-hidden="true" className="size-4" /> الفلاتر
          </button>
        </div>
        <div id="transaction-filters" className={(expanded ? "grid" : "hidden md:grid") + " gap-3 sm:grid-cols-2 md:grid-cols-3"}>
          <label className={labelStyle}>
            <span>من تاريخ</span>
            <input className={inputStyle} name="from" type="date" dir="ltr" defaultValue={fields.from} />
          </label>
          <label className={labelStyle}>
            <span>إلى تاريخ</span>
            <input className={inputStyle} name="through" type="date" dir="ltr" defaultValue={fields.through} />
          </label>
          <label className={labelStyle}>
            <span>المبلغ المطابق (ر.ع.)</span>
            <input className={inputStyle} name="amount" type="text" inputMode="decimal" dir="ltr" defaultValue={fields.amount} />
          </label>
          <label className={labelStyle}>
            <span>الحساب</span>
            <select className={inputStyle} name="account" defaultValue={fields.account}>
              <option value="">كل الحسابات</option>
              {accounts.map((item, i) => <option key={item.id} value={item.id}>
                {openingAccountLabel(accounts, i)}{item.deactivated_on ? " (متوقف)" : ""}
              </option>)}
            </select>
          </label>
          <label className={labelStyle}>
            <span>نوع المعاملة</span>
            <select className={inputStyle} name="kind" defaultValue={fields.kind}>
              <option value="">كل الأنواع</option>
              {Object.entries(transactionKinds).map(([kind, title]) => <option key={kind} value={kind}>{title}</option>)}
            </select>
          </label>
          <label className={labelStyle}>
            <span>التصنيف</span>
            <select className={inputStyle} name="category" defaultValue={fields.category}>
              <option value="">كل التصنيفات</option>
              {categories.map((item) => <option key={item.id} value={item.id}>
                {item.name} · {transactionKinds[item.kind]}{item.is_archived ? " (مؤرشف)" : ""}
              </option>)}
            </select>
          </label>
          <p className="text-xs text-muted sm:col-span-2 md:col-span-3">لاختيار يوم واحد، أدخل تاريخًا في حقل واحد.</p>
        </div>
        <div className="flex flex-wrap items-center gap-2">
          <button type="submit" className={primary}>بحث</button>
          {active && <Link href="/transactions" className={secondary}>مسح الفلاتر</Link>}
        </div>
        {error && <p className="text-sm text-danger" role="alert">{error}</p>}
      </form>
      {active && !error && (
        <ul className="mt-4 flex flex-wrap gap-2 text-xs text-muted" aria-label="الفلاتر النشطة">
          {fields.q.trim() && <li className={chip}>الوصف <bdi>{fields.q}</bdi></li>}
          {dateFilter && <li className={chip}>التاريخ <DateValue date={dateFilter} />
            {hasRange && <> إلى <DateValue date={fields.through} /></>}
          </li>}
          {fields.amount && <li className={chip}>المبلغ <bdi dir="ltr">{fields.amount}</bdi> ر.ع.</li>}
          {account && <li className={chip}>الحساب <bdi>{account.name}</bdi></li>}
          {kindLabel && <li className={chip}>النوع {kindLabel}</li>}
          {category && <li className={chip}>التصنيف <bdi>{category.name}</bdi></li>}
        </ul>
      )}
    </section>
  );
}

export function RestoreTransactionFocus({ id }: { id: string }) {
  useEffect(() => {
    const target = document.getElementById("transaction-" + id) ?? document.getElementById("transaction-results");
    target?.focus({ preventScroll: true });
    target?.scrollIntoView({ block: "nearest" });
  }, [id]);
  return null;
}
