"use client";

import type { CoreResult } from "@/features/core/actions";
import { Field, FinancialForm, rawOmr } from "@/features/core/form";
import { transactionKinds, type Account, type Transaction } from "@/features/core/model";
import { Money } from "@/features/core/presentation";
import { openingAccountLabel } from "@/features/setup/model";
import type { PrincipalOperation } from "./actions";
import { principalSections, type PrincipalArrangement } from "./model";

export type PrincipalFormContext = {
  accounts: Account[]; openingDate: string; today: string;
  arrangement?: PrincipalArrangement; movement?: Transaction; fillRemaining?: boolean;
};

export function PrincipalFormClient({ command, context, save }: {
  command: PrincipalOperation; context?: PrincipalFormContext;
  save: (values: Record<string, string>) => Promise<CoreResult>;
}) {
  if (command.operation === "void") {
    return <FinancialForm save={save} successHref={() => "/transactions/" + command.transaction + "?voided=1"}
      confirmation={{
        label: "إلغاء المعاملة", title: "إلغاء معاملة أصل المبلغ", submit: "إلغاء المعاملة",
        description: "سيُستبعد أثر المعاملة من رصيد الحساب والمبلغ المستحق، وستبقى ظاهرة في السجل بحالة ملغاة.",
      }} />;
  }
  if (!context) return null;
  const section = principalSections[command.direction];
  const { accounts, openingDate, today, arrangement, movement, fillRemaining } = context;
  const arrangementHref = (id: string) => section.path + "/" + id + "?saved=1";
  if (command.operation === "opening") {
    return (
      <FinancialForm save={save} successHref={arrangementHref} submit="حفظ المبلغ الافتتاحي">
        {(errors) => <>
          <p className="text-sm text-muted">يصحّح هذا الإجراء أصل المبلغ المستحق عند افتتاح مساحة العمل. يبقى رصيد الحساب وسجل الحركات كما هما.</p>
          <Field name="amount" label="المبلغ الافتتاحي (ر.ع.)" type="amount"
            defaultValue={arrangement?.opening_baisa ? rawOmr(arrangement.opening_baisa) : undefined} error={errors?.amount} />
          <div className="grid gap-4 sm:grid-cols-2">
            <Field name="original_amount" label="المبلغ الأصلي (ر.ع.)" type="amount" optional
              defaultValue={arrangement?.original_baisa ? rawOmr(arrangement.original_baisa) : undefined} error={errors?.original_amount} />
            <Field name="original_on" label="التاريخ الأصلي" type="date" optional max={openingDate}
              defaultValue={arrangement?.original_on ?? undefined} error={errors?.original_on} />
          </div>
        </>}
      </FinancialForm>
    );
  }

  const isOrigination = command.kind === section.originationKind;
  const fromAccount = command.kind === "principal_lent" || command.kind === "principal_repaid";
  const oldAccount = movement?.source_account_id ?? movement?.destination_account_id;
  const choices = accounts.flatMap((account, index) => account.deactivated_on && account.id !== oldAccount ? [] : [{
    value: account.id, label: openingAccountLabel(accounts, index) + (account.deactivated_on ? " (متوقف)" : ""),
  }]);
  const earliest = isOrigination ? openingDate : arrangement?.starts_on ?? openingDate;
  const defaultAmount = movement?.amount_baisa ?? (fillRemaining ? arrangement?.outstanding_baisa : undefined);
  return (
    <FinancialForm save={save}
      successHref={command.operation === "edit" ? () => "/transactions/" + command.transaction + "?saved=1" : arrangementHref}
      submit={command.operation === "edit" ? "حفظ التعديل" : isOrigination ? section.create : section.repay}>
      {(errors) => <>
        {!isOrigination && arrangement && (
          <p className="text-sm text-muted">المبلغ المتبقي اليوم <strong><Money baisa={arrangement.outstanding_baisa} /></strong></p>
        )}
        {isOrigination && <Field name="counterparty" label={section.person} defaultValue={arrangement?.counterparty} error={errors?.counterparty} />}
        <div className="grid gap-4 sm:grid-cols-2">
          <Field name="amount" label="أصل المبلغ (ر.ع.)" type="amount"
            defaultValue={defaultAmount ? rawOmr(defaultAmount) : undefined} error={errors?.amount} />
          <Field name="effective_on" label="تاريخ المعاملة" type="date" min={earliest}
            defaultValue={movement?.effective_on ?? (today < earliest ? earliest : today)} error={errors?.effective_on} />
          <Field name="account_id" label={fromAccount ? "الحساب الذي خرج منه المبلغ" : "الحساب المستلِم"}
            options={choices} defaultValue={oldAccount ?? undefined} error={errors?.account_id} />
          {isOrigination && <Field name="due_on" label="تاريخ السداد المتوقع" type="date" optional
            defaultValue={arrangement?.due_on ?? undefined} error={errors?.due_on} />}
        </div>
        <Field name="description" label="الوصف" defaultValue={movement?.description ?? transactionKinds[command.kind]} error={errors?.description} />
        <Field name="notes" label="ملاحظات" type="textarea" optional defaultValue={movement?.notes ?? undefined} error={errors?.notes} />
      </>}
    </FinancialForm>
  );
}
