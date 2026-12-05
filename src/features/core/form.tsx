"use client";

import { unstable_rethrow, useRouter } from "next/navigation";
import { useEffect, useRef, useState, useTransition, type FormEvent, type ReactNode } from "react";
import type { CoreResult } from "./actions";
import { categoryKindSchema, coreTransactionKindSchema, coreTransactionKinds, type Account, type Category, type Transaction, type CoreTransactionKind } from "./model";
import { accountTypes, formatBaisa, openingAccountLabel } from "@/features/setup/model";
import { inputStyle, primary, secondary } from "./presentation";
import { keepTransactionSearch } from "./transaction-search-model";

type Option = { value: string; label: string };
type FormValues = Record<string, string>;
type FormState = Exclude<CoreResult, { id: string }>;
type FormId = { id: string; version: string };
export type FormConfig =
  | (FormId & { entity: "account"; operation: "create"; today: string; openingDate: string })
  | (FormId & { entity: "account"; operation: "details" | "opening"; account: Account })
  | (FormId & { entity: "account"; operation: "deactivate"; label: string })
  | (FormId & { entity: "category"; operation: "create" })
  | (FormId & { entity: "category"; operation: "rename" | "archive"; category: Category })
  | (FormId & { entity: "transaction"; operation: "create" | "edit";
      accounts: Account[]; categories: Category[]; today: string; openingDate: string;
      transaction?: Transaction; initialKind?: CoreTransactionKind; initialSource?: string })
  | (FormId & { entity: "transaction"; operation: "void"; label: string });

export type Confirmation = { label: string; title: string; description: string; submit: string };

type FieldProps = {
  name: string; label: string; error?: string; optional?: boolean; defaultValue?: string;
  type?: "text" | "date" | "amount" | "textarea"; min?: string; max?: string; options?: Option[];
};

export function Field({ name, label, error, optional, defaultValue, type = "text", min, max, options }: FieldProps) {
  const field = { name, defaultValue, required: !optional, "aria-invalid": !!error, className: inputStyle };
  return (
    <label className="block min-w-0 space-y-1.5">
      <span className="block text-sm font-medium">{label}{optional && <span className="ms-2 font-normal text-muted">اختياري</span>}</span>
      {options ? (
        <select {...field} defaultValue={defaultValue ?? ""}>
          <option value="" disabled>اختر من القائمة</option>
          {options.map((option) => <option key={option.value} value={option.value}>{option.label}</option>)}
        </select>
      ) : type === "textarea" ? (
        <textarea {...field} rows={3} />
      ) : (
        <input
          {...field}
          type={type === "date" ? "date" : "text"}
          inputMode={type === "amount" ? "decimal" : undefined}
          dir={type === "date" || type === "amount" ? "ltr" : undefined}
          min={min}
          max={max}
        />
      )}
      {error && <span className="block text-sm text-danger">{error}</span>}
    </label>
  );
}

const accountOptions = Object.entries(accountTypes).map(([value, label]) => ({ value, label }));
const kindOptions = categoryKindSchema.options.map((value) => ({ value, label: coreTransactionKinds[value] }));
export const rawOmr = (baisa: string) => formatBaisa(baisa).replaceAll(",", "");

function AccountFields({ config, errors }: { config: Extract<FormConfig, { entity: "account" }>; errors: FormState["fields"] }) {
  if (config.operation === "deactivate") return null;
  if (config.operation === "opening") {
    return <Field name="amount" label="الرصيد الافتتاحي (ر.ع.)" type="amount" defaultValue={rawOmr(config.account.opening_baisa)} error={errors?.amount} />;
  }
  const existing = config.operation === "details" ? config.account : undefined;
  return (
    <div className="grid gap-4 sm:grid-cols-2">
      <Field name="name" label="اسم الحساب" defaultValue={existing?.name} error={errors?.name} />
      <Field name="account_type" label="نوع الحساب" options={accountOptions} defaultValue={existing?.account_type} error={errors?.account_type} />
      {config.operation === "create" && (
        <>
          <Field name="opening_date" label="تاريخ افتتاح الحساب" type="date" min={config.openingDate} max={config.today} defaultValue={config.today} error={errors?.opening_date} />
          <Field name="amount" label="الرصيد الافتتاحي (ر.ع.)" type="amount" defaultValue="0.000" error={errors?.amount} />
        </>
      )}
    </div>
  );
}

function CategoryFields({ config, errors }: { config: Extract<FormConfig, { entity: "category" }>; errors: FormState["fields"] }) {
  if (config.operation === "archive") return null;
  return (
    <div className="grid gap-4 sm:grid-cols-2">
      <Field name="name" label="اسم التصنيف" defaultValue={config.operation === "rename" ? config.category.name : undefined} error={errors?.name} />
      {config.operation === "create" && <Field name="kind" label="نوع التصنيف" options={kindOptions} error={errors?.kind} />}
    </div>
  );
}

function TransactionFields({ config, errors }: {
  config: Extract<FormConfig, { entity: "transaction"; operation: "create" | "edit" }>;
  errors: FormState["fields"];
}) {
  const previous = config.transaction;
  const [kind, setKind] = useState<CoreTransactionKind>(
    coreTransactionKindSchema.safeParse(previous?.kind).data ?? config.initialKind ?? "expense",
  );
  const accountChoices = config.accounts.flatMap((account, index) => (
    account.deactivated_on && account.id !== previous?.source_account_id && account.id !== previous?.destination_account_id
      ? []
      : [{ value: account.id, label: openingAccountLabel(config.accounts, index) + (account.deactivated_on ? " (متوقف)" : "") }]
  ));
  const categoriesForKind = config.categories.filter((category) => category.kind === kind);
  const categoryChoices = categoriesForKind.flatMap((category, index) => (
    category.is_archived && category.id !== previous?.category_id
      ? []
      : [{ value: category.id, label: openingAccountLabel(categoriesForKind, index) + (category.is_archived ? " (مؤرشف)" : "") }]
  ));

  return (
    <>
      <fieldset className="space-y-2">
        <legend className="text-sm font-medium">نوع المعاملة</legend>
        <div className="grid grid-cols-3 gap-2">
          {coreTransactionKindSchema.options.map((value) => (
            <label key={value} className="relative cursor-pointer">
              <input className="peer sr-only" type="radio" name="kind" value={value} checked={kind === value} onChange={() => setKind(value)} />
              <span className="flex min-h-11 items-center justify-center rounded-md border border-divider px-1.5 py-2 text-center text-sm font-medium peer-checked:border-accent peer-checked:bg-accent-surface peer-checked:text-accent peer-focus-visible:outline-2 peer-focus-visible:outline-offset-2 peer-focus-visible:outline-accent">
                {coreTransactionKinds[value]}
              </span>
            </label>
          ))}
        </div>
      </fieldset>
      <div className="grid gap-4 sm:grid-cols-2">
        <Field name="amount" label="المبلغ (ر.ع.)" type="amount" defaultValue={previous ? rawOmr(previous.amount_baisa) : undefined} error={errors?.amount} />
        <Field name="effective_on" label="تاريخ المعاملة" type="date" min={config.openingDate} defaultValue={previous?.effective_on ?? config.today} error={errors?.effective_on} />
        {kind !== "income" && <Field name="source_account_id" label={kind === "transfer" ? "من حساب" : "الحساب"} options={accountChoices} defaultValue={previous?.source_account_id ?? config.initialSource} error={errors?.source_account_id} />}
        {kind !== "expense" && <Field name="destination_account_id" label={kind === "transfer" ? "إلى حساب" : "الحساب"} options={accountChoices} defaultValue={previous?.destination_account_id ?? undefined} error={errors?.destination_account_id} />}
        {kind !== "transfer" && <Field key={kind} name="category_id" label="التصنيف" options={categoryChoices} defaultValue={previous?.category_id ?? undefined} error={errors?.category_id} />}
      </div>
      <Field name="description" label="الوصف" defaultValue={previous?.description} error={errors?.description} />
      <Field name="notes" label="ملاحظات" type="textarea" optional defaultValue={previous?.notes ?? undefined} error={errors?.notes} />
    </>
  );
}

export function CoreFormClient({ config, save, confirmation, submit }: {
  config: FormConfig;
  save: (values: FormValues) => Promise<CoreResult>;
  confirmation?: Confirmation;
  submit?: string;
}) {
  return (
    <FinancialForm save={(values) => {
      if (config.entity === "transaction" && config.operation !== "void") {
        for (const reference of ["source_account_id", "destination_account_id", "category_id"]) values[reference] ??= "";
      }
      return save(values);
    }}
    successHref={(id) => {
      if (config.entity === "account" && config.operation === "create") return "/accounts/" + id + "?saved=1";
      if (config.entity === "transaction" && config.operation !== "void") return "/transactions/" + id + "?saved=1";
      if (config.entity === "category" && config.operation === "create") return "/more/categories?saved=1";
    }} confirmation={confirmation} submit={submit}
      successMessage={config.operation === "void" ? "أُلغيت المعاملة." : "حُفظ التغيير."}>
      {(errors) => <>
        {config.entity === "account" && <AccountFields config={config} errors={errors} />}
        {config.entity === "category" && <CategoryFields config={config} errors={errors} />}
        {config.entity === "transaction" && config.operation !== "void" && <TransactionFields config={config} errors={errors} />}
      </>}
    </FinancialForm>
  );
}

export function FinancialForm({ save, confirmation, submit = "حفظ", children, successHref, successMessage = "حُفظ التغيير." }: {
  save: (values: FormValues) => Promise<CoreResult>;
  confirmation?: Confirmation;
  submit?: string;
  children?: (errors: FormState["fields"]) => ReactNode;
  successHref?: (id: string) => string | undefined;
  successMessage?: string;
}) {
  const router = useRouter();
  const [failure, setFailure] = useState<FormState | null>(null);
  const [notice, setNotice] = useState("");
  const [pending, startTransition] = useTransition();
  const submitting = useRef(false);
  const errorRef = useRef<HTMLDivElement>(null);
  const footerRef = useRef<HTMLDivElement>(null);
  const dialog = useRef<HTMLDialogElement>(null);
  useEffect(() => {
    if (!failure) return;
    errorRef.current?.focus({ preventScroll: true });
    footerRef.current?.scrollIntoView({ block: "nearest" });
  }, [failure]);

  function onSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (submitting.current || pending) return;
    const formData = new FormData(event.currentTarget);
    const values: FormValues = Object.fromEntries(Array.from(formData, ([key, value]) => [key, String(value)]));
    submitting.current = true;
    setFailure(null);
    setNotice("");
    startTransition(async () => {
      try {
        const result = await save(values);
        if ("message" in result) {
          setFailure(result);
          return;
        }

        dialog.current?.close();
        const href = successHref?.(result.id);
        if (href) router.push(keepTransactionSearch(href, window.location));
        else setNotice(successMessage);
      } catch (error) {
        unstable_rethrow(error);
        setFailure({ message: "تعذّر الاتصال للحفظ. حاول مرة أخرى، وستبقى البيانات في النموذج." });
      } finally {
        submitting.current = false;
      }
    });
  }

  const form = (
    <form noValidate onSubmit={onSubmit} aria-busy={pending} className="space-y-4">
      <fieldset disabled={pending} className="space-y-4">
        {children?.(failure?.fields)}
        <div ref={footerRef} className="space-y-4">
          {failure && (
            <div ref={errorRef} tabIndex={-1} role="alert" className="rounded-md border border-danger/30 px-3 py-2 text-sm text-danger">
              <p>{failure.message}</p>
              {failure.sessionExpired && <a href="/login" target="_blank" rel="noreferrer" className="mt-1 inline-flex min-h-11 items-center underline">سجّل الدخول في تبويب جديد</a>}
            </div>
          )}
          {notice && !confirmation && <p role="status" className="text-sm text-success">{notice}</p>}
          <div className="flex flex-wrap gap-2">
            <button type="submit" disabled={pending} className={primary + " cursor-pointer disabled:cursor-wait"}>
              {pending ? "جارٍ الحفظ…" : confirmation?.submit ?? submit}
            </button>
            {confirmation && <button type="button" className={secondary + " cursor-pointer"} onClick={() => dialog.current?.close()}>رجوع</button>}
          </div>
        </div>
      </fieldset>
      {pending && <p role="status" className="sr-only">جارٍ الحفظ…</p>}
    </form>
  );

  if (!confirmation) return form;

  return (
    <>
      <button type="button" className={secondary + " cursor-pointer text-danger"} onClick={() => { setFailure(null); dialog.current?.showModal(); }}>
        {confirmation.label}
      </button>
      <dialog
        ref={dialog}
        onCancel={(event) => { if (pending) event.preventDefault(); }}
        aria-label={confirmation.title}
        className="m-auto w-[calc(100%-2rem)] max-w-md rounded-lg border border-divider bg-surface p-5 text-foreground backdrop:bg-foreground/30"
      >
        <h2 className="text-xl font-semibold">{confirmation.title}</h2>
        <p className="mb-4 mt-2 wrap-anywhere text-muted">{confirmation.description}</p>
        {form}
      </dialog>
    </>
  );
}
