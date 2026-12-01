"use client";

import { useEffect, useRef, useState, useTransition, type FormEvent, type ReactNode } from "react";
import Link from "next/link";
import { Check, Plus } from "lucide-react";
import type { SetupResult } from "./actions";
import { accountTypes, calculateOpeningTotals, defaultAccounts, obligationTypes, openingAccountLabel, setupDraftSchema, type SetupDraft } from "./model";
import { OpeningReview, primaryButton, secondaryButton, SetupComplete } from "./review";

const steps = ["تاريخ الافتتاح والحسابات", "الالتزامات والمخصصات", "المراجعة والحفظ"];
const controlClass = "mt-1 min-h-11 w-full rounded-md border border-divider bg-surface px-3 py-2 text-foreground aria-invalid:border-danger";
const rowClass = "space-y-4 rounded-md border border-divider bg-surface-subtle p-4";
const gridClass = "grid gap-4 sm:grid-cols-2";
const removeClass = "min-h-11 cursor-pointer rounded-md px-2 text-sm font-medium text-danger hover:bg-surface-hover";

type Fields = Record<string, string>;
type Problem = { message: string; fields?: Fields; sessionExpired?: boolean };

function Field({ label, id, error, children }: {
  label: ReactNode;
  id: string;
  error?: string;
  children: (props: { id: string; className: string; "aria-invalid": boolean; "aria-describedby"?: string }) => ReactNode;
}) {
  return (
    <div className="min-w-0">
      <label className="block text-sm font-medium" htmlFor={id}>{label}</label>
      {children({ id, className: controlClass, "aria-invalid": !!error, "aria-describedby": error ? `${id}-error` : undefined })}
      {error && <span id={`${id}-error`} className="mt-1 block text-sm text-danger">{error}</span>}
    </div>
  );
}

function TextField({ label, id, error, value, onChange, kind = "text" }: {
  label: string;
  id: string;
  error?: string;
  value: string;
  onChange: (value: string) => void;
  kind?: "text" | "date" | "amount";
}) {
  return (
    <Field label={label} id={id} error={error}>
      {(props) => <input {...props} type={kind === "date" ? "date" : "text"}
        dir={kind === "text" ? "auto" : "ltr"} inputMode={kind === "amount" ? "decimal" : undefined}
        value={value} onChange={(event) => onChange(event.target.value)} />}
    </Field>
  );
}

function appendRow<K extends "accounts" | "obligations" | "savings">(
  draft: SetupDraft, section: K, row: SetupDraft[K][number],
) {
  return { ...draft, [section]: [...draft[section], row] };
}

export function SetupForm({ version, saveAction }: {
  version: string;
  saveAction: (draft: SetupDraft, version: string) => Promise<SetupResult>;
}) {
  const [draft, setDraft] = useState<SetupDraft>(() => ({
    opening_date: "",
    accounts: defaultAccounts.map((name, index) => ({ key: `default-${index}`, name, account_type: "bank", amount: "" })),
    obligations: [],
    savings: [],
  }));
  const [step, setStep] = useState(0);
  const [problem, setProblem] = useState<Problem | null>(null);
  const [completed, setCompleted] = useState<Extract<SetupResult, { saved: unknown }> | null>(null);
  const [pending, startTransition] = useTransition();
  const heading = useRef<HTMLHeadingElement>(null);
  const errorSummary = useRef<HTMLDivElement>(null);
  const errors = problem?.fields ?? {};
  const preview = step === 2 ? setupDraftSchema.safeParse(draft) : null;

  useEffect(() => {
    if (completed) document.getElementById("setup-complete")?.focus();
    else if (problem) errorSummary.current?.focus();
    else if (step > 0) heading.current?.focus();
  }, [step, problem, completed]);

  function updateRow<K extends "accounts" | "obligations" | "savings">(
    section: K, index: number, change: Partial<SetupDraft[K][number]>,
  ) {
    setDraft((current) => ({
      ...current,
      [section]: current[section].map((row, position) => position === index ? { ...row, ...change } : row),
    }));
  }

  function removeRow(section: "accounts" | "obligations" | "savings", index: number) {
    setProblem(null);
    setDraft((current) => ({
      ...current,
      [section]: current[section].filter((_, position) => position !== index),
    }));
  }

  function showProblem(next: Problem) {
    const fields = Object.keys(next.fields ?? {});
    if (fields.some((key) => key === "opening_date" || key.startsWith("accounts"))) setStep(0);
    else if (fields.length) setStep(1);
    setProblem(next);
  }

  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (pending) return;
    const result = setupDraftSchema.safeParse(draft);
    if (!result.success) {
      const issues = result.error.issues.filter((issue) =>
        step !== 0 || issue.path[0] === "accounts" || issue.path[0] === "opening_date",
      );
      if (issues.length) {
        showProblem({
          message: "راجع الحقول المحددة للمتابعة.",
          fields: Object.fromEntries(issues.map((issue) => [issue.path.join("."), issue.message])),
        });
        return;
      }
    }
    setProblem(null);
    if (step < 2) {
      setStep(step + 1);
      return;
    }
    startTransition(async () => {
      try {
        const response = await saveAction(draft, version);
        if ("saved" in response) setCompleted(response);
        else showProblem(response);
      } catch {
        setProblem({ message: "تعذّر الاتصال لتأكيد الحفظ. تحقّق من اتصالك ثم حاول مرة أخرى." });
      }
    });
  }

  if (completed) return <SetupComplete saved={completed.saved} alreadyFinalized={completed.alreadyFinalized} />;

  return (
    <div className="items-start gap-8 py-8 md:grid md:grid-cols-[13rem_minmax(0,1fr)]">
      <aside className="mb-6 md:sticky md:top-6 md:mb-0">
        <h1 className="text-xl font-semibold">إعداد مساحة العمل</h1>
        <ol className="mt-3 space-y-1 border-s border-divider pe-1">
          {steps.map((title, index) => (
            <li key={title} aria-current={index === step ? "step" : undefined}
              className={`flex min-h-9 items-center gap-2 border-s-2 px-3 py-1.5 text-sm ${index === step ? "border-accent font-semibold text-accent" : "border-transparent text-muted"}`}>
              {index < step ? <Check aria-label="مكتملة" className="size-4 shrink-0 text-success" /> : <span aria-hidden="true" className="w-4 shrink-0 tabular-nums">{index + 1}</span>}
              {title}
            </li>
          ))}
        </ol>
      </aside>

      <form noValidate onSubmit={submit} aria-busy={pending}
        className="min-w-0 rounded-lg border border-divider bg-surface p-4 shadow-panel sm:p-6 lg:p-8">
        <h2 ref={heading} tabIndex={-1} className="text-2xl font-semibold">{steps[step]}</h2>
        <p className="mt-1 text-sm text-muted">
          {step === 0 ? "أدخل الأرصدة التي كانت في حساباتك في التاريخ الذي اخترته لبداية التتبّع."
            : step === 1 ? "أضف المبالغ المتبقية والمخصصات القائمة في تاريخ الافتتاح. يمكنك ترك الأقسام غير المطلوبة فارغة."
              : "راجع أرصدة البداية قبل الحفظ. تُحفظ هذه الأرقام كسجلات افتتاحية، ولا تُضاف إلى دخل أو مصروفات الشهر."}
        </p>

        {problem && (
          <div ref={errorSummary} tabIndex={-1} role="alert" className="mt-4 rounded-md border border-danger px-3 py-2 text-sm text-danger">
            <p>{problem.message}</p>
            {["accounts", "savings"].map((key) => errors[key] && <p key={key}>{errors[key]}</p>)}
            {problem.sessionExpired && (
              <Link href="/login" target="_blank" rel="noopener" className="inline-flex min-h-11 items-center underline underline-offset-4">
                سجّل الدخول في تبويب جديد
              </Link>
            )}
          </div>
        )}

        <fieldset disabled={pending} className="mt-6 min-w-0 space-y-6">
          {step === 0 && (
            <>
              <div className="max-w-xs">
                <TextField label="تاريخ افتتاح مساحة العمل" id="opening_date" kind="date" value={draft.opening_date}
                  error={errors.opening_date} onChange={(opening_date) => setDraft((current) => ({ ...current, opening_date }))} />
              </div>
              <section className="space-y-3" aria-labelledby="opening-accounts">
                <h3 id="opening-accounts" className="border-t border-divider pt-4 font-semibold">أرصدة الحسابات</h3>
                {draft.accounts.map((account, index) => {
                  const path = `accounts.${index}`;
                  return (
                    <div key={account.key} className={rowClass}>
                      {index < defaultAccounts.length ? <h4 className="font-medium"><bdi lang="en">{account.name}</bdi></h4> : (
                        <>
                          <div className="flex items-center justify-between gap-2">
                            <h4 className="font-medium">حساب إضافي</h4>
                            <button className={removeClass} type="button" onClick={() => removeRow("accounts", index)}>إزالة الحساب</button>
                          </div>
                          <div className={gridClass}>
                            <TextField label="اسم الحساب" id={`${path}.name`} error={errors[`${path}.name`]} value={account.name}
                              onChange={(name) => updateRow("accounts", index, { name })} />
                            <Field label="نوع الحساب" id={`${path}.account_type`} error={errors[`${path}.account_type`]}>
                              {(props) => (
                                <select {...props} value={account.account_type}
                                  onChange={(event) => updateRow("accounts", index, { account_type: event.target.value as keyof typeof accountTypes })}>
                                  {Object.entries(accountTypes).map(([value, name]) => <option key={value} value={value}>{name}</option>)}
                                </select>
                              )}
                            </Field>
                          </div>
                        </>
                      )}
                      <div className="max-w-xs">
                        <TextField label="الرصيد الافتتاحي (ر.ع.)" id={`${path}.amount`} kind="amount" error={errors[`${path}.amount`]} value={account.amount}
                          onChange={(amount) => updateRow("accounts", index, { amount })} />
                      </div>
                    </div>
                  );
                })}
                <button className={secondaryButton} type="button" onClick={() => setDraft((current) =>
                  appendRow(current, "accounts", { key: crypto.randomUUID(), name: "", account_type: "cash", amount: "" }),
                )}><Plus aria-hidden="true" className="me-2 size-4" /> إضافة حساب</button>
              </section>
            </>
          )}
          {step === 1 && (
            <>
              <section className="space-y-3" aria-labelledby="opening-obligations">
                <h3 id="opening-obligations" className="font-semibold">الأمانات والمبالغ المستحقة</h3>
                <p className="text-sm text-muted">إذا كان مال الأمانة أو القرض موجودًا بالفعل في أحد الحسابات، أدخله ضمن رصيد الحساب مرة واحدة وسجّل الالتزام هنا.</p>
                {draft.obligations.map((row, index) => {
                  const path = `obligations.${index}`;
                  return (
                    <div className={rowClass} key={row.key}>
                      <div className="flex items-center justify-between gap-2">
                        <h4 className="font-medium">{obligationTypes[row.kind]}</h4>
                        <button className={removeClass} type="button" onClick={() => removeRow("obligations", index)}>إزالة السجل</button>
                      </div>
                      <div className={gridClass}>
                        <Field label="نوع السجل" id={`${path}.kind`} error={errors[`${path}.kind`]}>
                          {(props) => (
                            <select {...props} value={row.kind}
                              onChange={(event) => updateRow("obligations", index, { kind: event.target.value as keyof typeof obligationTypes })}>
                              {Object.entries(obligationTypes).map(([value, name]) => <option key={value} value={value}>{name}</option>)}
                            </select>
                          )}
                        </Field>
                        <TextField label={row.kind === "entrusted" ? "صاحب الأمانة" : row.kind === "receivable" ? "اسم المدين" : "اسم الدائن"}
                          id={`${path}.counterparty`} error={errors[`${path}.counterparty`]} value={row.counterparty}
                          onChange={(counterparty) => updateRow("obligations", index, { counterparty })} />
                        <TextField label="المبلغ المتبقي (ر.ع.)" id={`${path}.amount`} kind="amount" error={errors[`${path}.amount`]} value={row.amount}
                          onChange={(amount) => updateRow("obligations", index, { amount })} />
                        {row.kind === "entrusted" && (
                          <Field label="الحساب المرتبط" id={`${path}.account_key`} error={errors[`${path}.account_key`]}>
                            {(props) => (
                              <select {...props} value={draft.accounts.some((account) => account.key === row.account_key) ? row.account_key : ""}
                                onChange={(event) => updateRow("obligations", index, { account_key: event.target.value })}>
                                <option value="">اختر حسابًا</option>
                                {draft.accounts.map((account, index) => (
                                  <option key={account.key} value={account.key} dir="auto">{openingAccountLabel(draft.accounts, index)}</option>
                                ))}
                              </select>
                            )}
                          </Field>
                        )}
                      </div>
                      <details open={errors[`${path}.original_amount`] || errors[`${path}.original_on`] || errors[`${path}.due_on`] ? true : undefined}>
                        <summary className="min-h-11 cursor-pointer py-2 text-sm font-medium text-accent">تفاصيل اختيارية</summary>
                        <div className={gridClass}>
                          <TextField label="المبلغ الأصلي (ر.ع.)" id={`${path}.original_amount`} kind="amount" error={errors[`${path}.original_amount`]} value={row.original_amount}
                            onChange={(original_amount) => updateRow("obligations", index, { original_amount })} />
                          <TextField label="التاريخ الأصلي" id={`${path}.original_on`} kind="date" error={errors[`${path}.original_on`]} value={row.original_on}
                            onChange={(original_on) => updateRow("obligations", index, { original_on })} />
                          <TextField label="تاريخ الاستحقاق" id={`${path}.due_on`} kind="date" error={errors[`${path}.due_on`]} value={row.due_on}
                            onChange={(due_on) => updateRow("obligations", index, { due_on })} />
                          <Field label="ملاحظات" id={`${path}.notes`} error={errors[`${path}.notes`]}>
                            {(props) => <textarea {...props} dir="auto" rows={2} value={row.notes}
                              onChange={(event) => updateRow("obligations", index, { notes: event.target.value })} />}
                          </Field>
                        </div>
                      </details>
                    </div>
                  );
                })}
                <button className={secondaryButton} type="button" onClick={() => setDraft((current) =>
                  appendRow(current, "obligations", { key: crypto.randomUUID(), kind: "entrusted", counterparty: "",
                    amount: "", account_key: "", original_amount: "", original_on: "", due_on: "", notes: "" }),
                )}><Plus aria-hidden="true" className="me-2 size-4" /> إضافة التزام أو مبلغ مستحق</button>
              </section>
              <section className="space-y-3 border-t border-divider pt-5" aria-labelledby="opening-savings">
                <h3 id="opening-savings" className="font-semibold">الادخار والمخصصات</h3>
                <p className="text-sm text-muted">تُحجز المخصصات من أموالك المتاحة دون تغيير أرصدة الحسابات.</p>
                {draft.savings.map((row, index) => {
                  const path = `savings.${index}`;
                  return (
                    <div className={rowClass} key={row.key}>
                      <div className="flex items-center justify-between gap-2">
                        <h4 className="font-medium">مخصّص افتتاحي</h4>
                        <button className={removeClass} type="button" onClick={() => removeRow("savings", index)}>إزالة المخصّص</button>
                      </div>
                      <div className={gridClass}>
                        <TextField label="اسم المخصّص" id={`${path}.name`} error={errors[`${path}.name`]} value={row.name}
                          onChange={(name) => updateRow("savings", index, { name })} />
                        <TextField label="المبلغ المخصّص (ر.ع.)" id={`${path}.amount`} kind="amount" error={errors[`${path}.amount`]} value={row.amount}
                          onChange={(amount) => updateRow("savings", index, { amount })} />
                        <TextField label="المبلغ المستهدف (ر.ع.، اختياري)" id={`${path}.target`} kind="amount" error={errors[`${path}.target`]} value={row.target}
                          onChange={(target) => updateRow("savings", index, { target })} />
                        <TextField label="التاريخ المستهدف (اختياري)" id={`${path}.target_on`} kind="date" error={errors[`${path}.target_on`]} value={row.target_on}
                          onChange={(target_on) => updateRow("savings", index, { target_on })} />
                      </div>
                    </div>
                  );
                })}
                <button className={secondaryButton} type="button" onClick={() => setDraft((current) =>
                  appendRow(current, "savings", { key: crypto.randomUUID(), name: "", amount: "", target: "", target_on: "" }),
                )}><Plus aria-hidden="true" className="me-2 size-4" /> إضافة مخصّص</button>
              </section>
            </>
          )}
          {preview?.success && (
            <OpeningReview date={preview.data.opening_date} accounts={preview.data.accounts}
              obligations={preview.data.obligations.map((row) => ({
                ...row,
                accountName: row.account_index ? openingAccountLabel(preview.data.accounts, row.account_index - 1) : undefined,
              }))}
              savings={preview.data.savings} totals={calculateOpeningTotals(preview.data)} />
          )}
          <div className="flex flex-wrap items-center justify-end gap-3 border-t border-divider pt-4">
            {step > 0 && <button className={secondaryButton} type="button" onClick={() => { setProblem(null); setStep(step - 1); }}>السابق</button>}
            <button className={primaryButton} type="submit" disabled={pending}>
              {pending ? "جارٍ حفظ الأرصدة الافتتاحية…" : step === 2 ? "حفظ الأرصدة الافتتاحية" : "التالي"}
            </button>
          </div>
        </fieldset>
        {pending && <p className="sr-only" role="status">جارٍ حفظ الأرصدة الافتتاحية.</p>}
      </form>
    </div>
  );
}
