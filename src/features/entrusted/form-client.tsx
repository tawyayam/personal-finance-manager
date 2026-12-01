"use client";

import { useState } from "react";
import type { CoreResult } from "@/features/core/actions";
import { Field, FinancialForm, rawOmr } from "@/features/core/form";
import type { Account, Transaction } from "@/features/core/model";
import { Money } from "@/features/core/presentation";
import { openingAccountLabel } from "@/features/setup/model";
import type { EntrustedOperation } from "./actions";
import { actionKinds, actionLabels, entrustedPath, isEntrustedKind, type Arrangement } from "./model";

export type EntrustedFormContext = {
  accounts: Account[]; openingDate: string; today: string; arrangement?: Arrangement; movement?: Transaction;
};

export function EntrustedFormClient({ command, context, save }: {
  command: EntrustedOperation; context?: EntrustedFormContext;
  save: (values: Record<string, string>) => Promise<CoreResult>;
}) {
  if (command.operation === "void") {
    return (
      <FinancialForm save={save} successHref={() => "/transactions/" + command.transaction + "?voided=1"}
        confirmation={{
          label: "إلغاء المعاملة", title: "إلغاء حركة الأمانة", submit: "إلغاء المعاملة",
          description: "سيُستبعد أثر هذه الحركة من الأرصدة، وستبقى ظاهرة في السجل بحالة ملغاة.",
        }}
      />
    );
  }
  if (!context) return null;
  const { arrangement } = context;
  if (command.operation === "opening") {
    return (
      <FinancialForm save={save} successHref={(id) => entrustedPath + "/" + id + "?saved=1"} submit="حفظ الرصيد الافتتاحي">
        {(errors) => (
          <>
            <p className="text-sm text-muted">يصحّح هذا الإجراء الالتزام عند افتتاح مساحة العمل. يبقى رصيد الحساب وسجل الحركات كما هما.</p>
            <Field name="amount" label="مبلغ الأمانة الافتتاحي (ر.ع.)" type="amount"
              defaultValue={arrangement?.opening_baisa ? rawOmr(arrangement.opening_baisa) : undefined} error={errors?.amount} />
          </>
        )}
      </FinancialForm>
    );
  }
  return <MovementForm command={command} context={context} save={save} />;
}

function MovementForm({ command, context, save }: {
  command: Extract<EntrustedOperation, { kind: string }>;
  context: EntrustedFormContext;
  save: (values: Record<string, string>) => Promise<CoreResult>;
}) {
  const { accounts, openingDate, today, arrangement, movement } = context;
  const [kind, setKind] = useState(command.kind);
  const showSource = kind === "transfer" || kind === "entrusted_use" || kind === "entrusted_return";
  const showDestination = !showSource || kind === "transfer";
  const activeAssociation = accounts.find((account) => account.id === arrangement?.account_id && !account.deactivated_on)?.id;
  const choices = accounts.flatMap((account, index) => {
    const historical = account.id === movement?.source_account_id || account.id === movement?.destination_account_id;
    return !account.deactivated_on || historical
      ? [{ value: account.id, label: openingAccountLabel(accounts, index) + (account.deactivated_on ? " (متوقف)" : "") }]
      : [];
  });
  const earliestDate = kind === "entrusted_initial" ? openingDate : arrangement?.starts_on ?? openingDate;
  const defaultDate = today < earliestDate ? earliestDate : today;
  return (
    <FinancialForm save={save}
      successHref={(id) => command.operation === "edit" ? "/transactions/" + command.transaction + "?saved=1" : entrustedPath + "/" + id + "?saved=1"}
      submit={command.operation === "edit" ? "حفظ التعديل" : actionLabels[kind]}>
      {(errors) => (
        <>
          {command.operation === "edit" && command.kind !== "entrusted_initial" && (
            <label className="block space-y-1.5 text-sm font-medium">
              <span className="block">نوع الحركة</span>
              <select name="kind" value={kind} className="min-h-11 w-full rounded-md border border-divider bg-surface px-3 py-2"
                aria-invalid={!!errors?.kind} onChange={(event) => {
                  if (isEntrustedKind(event.target.value)) setKind(event.target.value);
                }}>
                {Object.values(actionKinds).map((option) => <option key={option} value={option}>{actionLabels[option]}</option>)}
              </select>
              {errors?.kind && <span className="text-danger">{errors.kind}</span>}
            </label>
          )}
          {kind === "transfer" && <p className="text-sm text-muted">ينتقل المبلغ بين حساباتك ويبقى الالتزام لصاحب الأمانة قائمًا بالمبلغ نفسه.</p>}
          {kind === "entrusted_return" && arrangement && (
            <p className="text-sm text-muted">المبلغ المتبقي اليوم <strong><Money baisa={arrangement.outstanding_baisa} /></strong></p>
          )}
          {kind === "entrusted_initial" && command.operation === "create" && (
            <Field name="counterparty" label="اسم صاحب الأمانة" error={errors?.counterparty} />
          )}
          <div className="grid gap-4 sm:grid-cols-2">
            <Field name="amount" label="المبلغ (ر.ع.)" type="amount"
              defaultValue={movement ? rawOmr(movement.amount_baisa) : undefined} error={errors?.amount} />
            <Field name="effective_on" label="تاريخ المعاملة" type="date" min={earliestDate}
              defaultValue={movement?.effective_on ?? defaultDate} error={errors?.effective_on} />
            {showSource && <Field name="source_account_id" label={kind === "transfer" ? "من حساب" : "الحساب الذي خرج منه المبلغ"}
              options={choices} defaultValue={movement?.source_account_id ?? activeAssociation} error={errors?.source_account_id} />}
            {showDestination && <Field name="destination_account_id" label={kind === "transfer" ? "إلى حساب" : "الحساب المستلِم"}
              options={choices} defaultValue={movement?.destination_account_id ?? (kind !== "transfer" ? activeAssociation : undefined)}
              error={errors?.destination_account_id} />}
          </div>
          <Field name="description" label="الوصف" defaultValue={movement?.description ?? actionLabels[kind]} error={errors?.description} />
          <Field name="notes" label="ملاحظات" type="textarea" optional defaultValue={movement?.notes ?? undefined} error={errors?.notes} />
          {kind === "entrusted_use" && (
            <label className="flex min-h-11 items-start gap-2 text-sm">
              <input className="mt-1 size-4 shrink-0 accent-accent" type="checkbox" name="authorized" value="yes"
                aria-invalid={!!errors?.authorized} />
              <span>أؤكّد أن هذا الدفع تم بإذن صاحب الأمانة ويسوّي مبلغًا مستحقًا له.
                {errors?.authorized && <span className="block text-danger">{errors.authorized}</span>}
              </span>
            </label>
          )}
        </>
      )}
    </FinancialForm>
  );
}
