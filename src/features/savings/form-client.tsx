"use client";

import type { CoreResult } from "@/features/core/actions";
import { Field, FinancialForm, rawOmr } from "@/features/core/form";
import { transactionKinds, type Transaction } from "@/features/core/model";
import { Money } from "@/features/core/presentation";
import type { SavingsOperation } from "./data";
import { savingsPath, type SavingsGoal } from "./model";

export type SavingsFormContext = { openingDate: string; today: string; goal?: SavingsGoal; movement?: Transaction };

export function SavingsFormClient({ command, context, save }: {
  command: SavingsOperation; context?: SavingsFormContext; save: (values: Record<string, string>) => Promise<CoreResult>;
}) {
  const goalHref = (id: string) => savingsPath + "/" + id + "?saved=1";
  if (command.operation === "void") return (
    <FinancialForm save={save} successHref={() => "/transactions/" + command.transaction + "?voided=1"} confirmation={{
      label: "إلغاء المعاملة", title: "إلغاء حركة الادخار", submit: "إلغاء المعاملة",
      description: "يُستبعد أثر الحركة من المبلغ المخصّص، وتبقى ظاهرة في السجل بحالة ملغاة.",
    }} />
  );
  if (command.operation === "archive") return (
    <FinancialForm save={save} successHref={goalHref} confirmation={{
      label: "أرشفة الهدف", title: "أرشفة الهدف", submit: "أرشفة الهدف",
      description: "يبقى سجل الحركات متاحًا. يمكنك أرشفة الهدف بعد تحرير كامل المخصّص وإلغاء الحركات المستقبلية.",
    }} />
  );
  if (!context) return null;
  const { openingDate, today, goal, movement } = context;
  if (command.operation === "create" || command.operation === "edit") return (
    <FinancialForm save={save} successHref={command.operation === "edit"
      ? () => "/transactions/" + command.transaction + "?saved=1" : goalHref}
      submit={command.operation === "edit" ? "حفظ التعديل" : transactionKinds[command.kind]}>
      {(fields) => <>
        {goal && <p className="text-sm text-muted">المبلغ المخصّص اليوم <strong><Money baisa={goal.reserved_baisa} /></strong></p>}
        <div className="grid gap-4 sm:grid-cols-2">
          <Field name="amount" label="المبلغ (ر.ع.)" type="amount" defaultValue={movement ? rawOmr(movement.amount_baisa) : undefined}
            error={fields?.amount} />
          <Field name="effective_on" label="تاريخ الحركة" type="date" min={goal?.starts_on ?? openingDate}
            defaultValue={movement?.effective_on ?? today} error={fields?.effective_on} />
        </div>
        <Field name="description" label="الوصف" defaultValue={movement?.description ?? transactionKinds[command.kind]} error={fields?.description} />
        <Field name="notes" label="ملاحظات" type="textarea" optional defaultValue={movement?.notes ?? undefined} error={fields?.notes} />
      </>}
    </FinancialForm>
  );
  if (command.operation === "opening") return (
    <FinancialForm save={save} successHref={goalHref} submit="حفظ المخصّص الافتتاحي">
      {(fields) => <>
        <p className="text-sm text-muted">يصحّح هذا الإجراء المبلغ المخصّص عند افتتاح مساحة العمل. يبقى سجل الحركات ورصيد الحسابات كما هما.</p>
        <Field name="amount" label="المخصّص الافتتاحي (ر.ع.)" type="amount"
          defaultValue={goal?.opening_baisa ? rawOmr(goal.opening_baisa) : undefined} error={fields?.amount} />
      </>}
    </FinancialForm>
  );
  const creating = command.operation === "create-goal";
  return (
    <FinancialForm save={save} successHref={goalHref} submit={creating ? "إضافة الهدف" : "حفظ التعديل"}>
      {(fields) => <>
        <Field name="name" label="اسم الهدف" defaultValue={goal?.name} error={fields?.name} />
        <div className="grid gap-4 sm:grid-cols-2">
          <Field name="target" label="المبلغ المستهدف (ر.ع.)" type="amount" optional
            defaultValue={goal?.target_baisa ? rawOmr(goal.target_baisa) : undefined} error={fields?.target} />
          <Field name="target_on" label="التاريخ المستهدف" type="date" optional
            defaultValue={goal?.target_on ?? undefined} error={fields?.target_on} />
          {creating && <Field name="started_on" label="تاريخ بدء الهدف" type="date" min={openingDate} max={today}
            defaultValue={today} error={fields?.started_on} />}
        </div>
      </>}
    </FinancialForm>
  );
}
