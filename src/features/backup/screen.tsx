"use client";

import { Download, Upload } from "lucide-react";
import { useRef, useState, type FormEvent } from "react";
import { DateValue, Heading, panel, primary, secondary } from "@/features/core/presentation";
import {
  backupCollectionNames, backupExportFileName, backupMaxBytes, backupMaxMiB, backupPreviewSchema,
  restoreResultSchema, type BackupPreview,
} from "./model";

const endpoint = "/api/workspace-backup";
const labels: Record<(typeof backupCollectionNames)[number], string> = {
  financial_accounts: "الحسابات", categories: "التصنيفات", obligations: "الأمانات والمبالغ المستحقة",
  savings_goals: "أهداف الادخار", financial_transactions: "المعاملات", budgets: "الميزانيات",
  budget_category_limits: "حدود التصنيفات", transaction_revisions: "سجل التعديلات",
};

function backupErrorMessage(result: unknown, fallback: string) {
  return result && typeof result === "object" && "message" in result && typeof result.message === "string"
    ? result.message : fallback;
}

async function requestBackup(input: object): Promise<unknown> {
  const response = await fetch(endpoint, {
    method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(input),
  });
  const result: unknown = await response.json().catch(() => null);
  if (!response.ok) throw new Error(backupErrorMessage(result, "تعذّر الاتصال. حاول مرة أخرى."));
  return result;
}

async function selectUpload(file: File) {
  const bytes = await file.arrayBuffer();
  const hash = await crypto.subtle.digest("SHA-256", bytes);
  const fileDigest = Array.from(new Uint8Array(hash), (part) => part.toString(16).padStart(2, "0")).join("");
  const result = await requestBackup({ operation: "upload", size: file.size });
  if (!result || typeof result !== "object" || !("uploadUrl" in result) || typeof result.uploadUrl !== "string") {
    throw new Error("تعذّر تجهيز رفع الملف.");
  }
  const response = await fetch(result.uploadUrl, {
    method: "PUT",
    headers: { "Content-Type": "application/json", "Cache-Control": "max-age=0",
      apikey: process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY ?? "" },
    body: bytes,
    credentials: "omit", referrerPolicy: "no-referrer", redirect: "error",
  });
  if (!response.ok) throw new Error("تعذّر رفع الملف. اختره وحاول مرة أخرى.");
  return fileDigest;
}

function PreviewTable({ preview }: { preview: BackupPreview }) {
  return (
    <table className="w-full table-fixed text-start text-sm">
      <caption className="sr-only">مقارنة السجلات الحالية والنسخة الاحتياطية</caption>
      <thead>
        <tr className="border-b border-divider">
          <th scope="col" className="w-1/2 pb-2 pe-2 text-start">البيانات</th>
          <th scope="col" className="pb-2 pe-1 text-start">الحالية</th>
          <th scope="col" className="pb-2 text-start">في النسخة</th>
        </tr>
      </thead>
      <tbody className="divide-y divide-divider">
        <tr>
          <th scope="row" className="py-2 pe-2 text-start font-medium">تاريخ الافتتاح</th>
          <td className="py-2 pe-1">{preview.current.opening_date ? <DateValue date={preview.current.opening_date} /> : "—"}</td>
          <td className="py-2"><DateValue date={preview.incoming.opening_date} /></td>
        </tr>
        {backupCollectionNames.map((name) => (
          <tr key={name}>
            <th scope="row" className="py-2 pe-2 text-start font-medium">{labels[name]}</th>
            <td className="py-2 pe-1"><bdi>{preview.current.counts[name]}</bdi></td>
            <td className="py-2"><bdi>{preview.incoming.counts[name]}</bdi></td>
          </tr>
        ))}
      </tbody>
    </table>
  );
}

export function BackupScreen({ canExport }: { canExport: boolean }) {
  const [file, setFile] = useState<File>();
  const [fileDigest, setFileDigest] = useState<string>();
  const [preview, setPreview] = useState<BackupPreview>();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [success, setSuccess] = useState(false);
  const [ready, setReady] = useState(false);
  const [exporting, setExporting] = useState(false);
  const [exportError, setExportError] = useState("");
  const previewHeading = useRef<HTMLHeadingElement>(null);
  const input = useRef<HTMLInputElement>(null);

  async function downloadBackup() {
    const fallback = "تعذّر تنزيل النسخة الاحتياطية. حاول مرة أخرى.";
    setExportError("");
    setExporting(true);
    try {
      const response = await fetch(endpoint, { cache: "no-store" });
      if (!response.ok) {
        setExportError(backupErrorMessage(await response.json().catch(() => null), fallback));
        return;
      }
      const url = URL.createObjectURL(await response.blob());
      const link = document.createElement("a");
      link.href = url;
      link.download = backupExportFileName;
      document.body.append(link);
      link.click();
      link.remove();
      setTimeout(() => URL.revokeObjectURL(url), 60_000);
    } catch {
      setExportError(fallback);
    } finally {
      setExporting(false);
    }
  }

  function changeFile(next?: File) {
    setFile(next);
    setFileDigest(undefined);
    setPreview(undefined);
    setReady(false);
    setError("");
  }

  async function prepare(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setError("");
    setPreview(undefined);
    setReady(false);
    if (!file || !file.name.toLowerCase().endsWith(".json") || file.size === 0) {
      setError("اختر ملف JSON صالحًا.");
      return;
    }
    if (file.size > backupMaxBytes) {
      setError(`حجم الملف أكبر من الحد المدعوم (${backupMaxMiB} ميبيبايت).`);
      return;
    }
    setBusy(true);
    try {
      const selected = fileDigest ?? await selectUpload(file);
      setFileDigest(selected);
      const response = backupPreviewSchema.safeParse(await requestBackup({ operation: "preview", fileDigest: selected }));
      if (!response.success) throw new Error("تعذّر عرض المعاينة.");
      setPreview(response.data);
      requestAnimationFrame(() => previewHeading.current?.focus());
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : "تعذّر عرض المعاينة. حاول مرة أخرى.");
    } finally {
      setBusy(false);
    }
  }

  async function discard() {
    const digest = fileDigest;
    changeFile();
    if (input.current) {
      input.current.value = "";
      input.current.focus();
    }
    if (digest) {
      setBusy(true);
      await requestBackup({ operation: "discard", fileDigest: digest }).catch(() => undefined);
      setBusy(false);
    }
  }

  async function restore(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!ready || !fileDigest || !preview || busy) return;
    setBusy(true);
    setError("");
    try {
      const result = restoreResultSchema.safeParse(await requestBackup({
        operation: "restore", fileDigest, workspaceVersion: preview.workspace_version,
        previewDigest: preview.digest, confirmed: true,
      }));
      if (!result.success) throw new Error("لم يصل تأكيد الاستعادة. أعد المحاولة للتحقق من النتيجة.");
      setSuccess(true);
      setPreview(undefined);
      await requestBackup({ operation: "discard", fileDigest }).catch(() => undefined);
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : "تعذّرت الاستعادة. حاول مرة أخرى.");
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="max-w-3xl">
      <Heading title={canExport ? "البيانات" : "استعادة نسخة احتياطية"}
        back={{ href: canExport ? "/more" : "/setup", title: canExport ? "المزيد" : "إعداد مساحة العمل" }} />
      {canExport && (
        <section aria-labelledby="backup-export" className={panel + " mb-4 space-y-3 p-4 sm:p-6"}>
          <h2 id="backup-export" className="text-lg font-semibold">تصدير البيانات</h2>
          <p className="text-sm text-muted">نزّل نسخة JSON كاملة من بيانات مساحة العمل واحفظها في مكان آمن.</p>
          <button type="button" onClick={downloadBackup} disabled={exporting} className={secondary}>
            <Download aria-hidden="true" className="size-4" /> تنزيل نسخة احتياطية
          </button>
          {exporting && <p role="status" className="text-sm text-muted">جارٍ تجهيز النسخة الاحتياطية…</p>}
          {exportError && <p role="alert" className="text-sm text-danger">{exportError}</p>}
        </section>
      )}
      <section aria-labelledby="backup-restore" className={panel + " space-y-4 p-4 sm:p-6"}>
        <h2 id="backup-restore" className="text-lg font-semibold">استعادة البيانات</h2>
        {success ? (
          <div className="space-y-3">
            <p role="status" className="font-medium text-success">تمت استعادة بيانات مساحة العمل.</p>
            <form action="/" method="get">
              <button type="submit" className={primary}>فتح مساحة العمل</button>
            </form>
          </div>
        ) : (
          <>
            <form onSubmit={prepare} className="space-y-3">
              <div>
                <label htmlFor="backup-file" className="mb-2 block text-sm font-medium">ملف النسخة الاحتياطية</label>
                <div className="relative">
                  <input id="backup-file" ref={input} type="file" accept=".json,application/json" disabled={busy}
                    onChange={(event) => changeFile(event.currentTarget.files?.[0])}
                    className="peer absolute inset-0 z-10 h-full w-full cursor-pointer opacity-0 disabled:cursor-default" />
                  <div aria-hidden="true"
                    className="flex min-h-11 items-center gap-3 rounded-md border border-divider p-2 text-sm peer-focus-visible:outline-2 peer-focus-visible:outline-offset-2 peer-focus-visible:outline-accent peer-disabled:opacity-60">
                    <span className="shrink-0 rounded bg-surface-subtle px-2 py-1 font-medium text-accent">اختيار ملف</span>
                    <bdi className="min-w-0 truncate text-muted">{file?.name ?? "لم يُحدّد ملف"}</bdi>
                  </div>
                </div>
              </div>
              <button type="submit" disabled={busy} className={secondary}>
                <Upload aria-hidden="true" className="size-4" /> {preview ? "عرض معاينة جديدة" : "التحقق وعرض المعاينة"}
              </button>
            </form>
            {busy && <p role="status" className="text-sm text-muted">جارٍ معالجة النسخة الاحتياطية…</p>}
            {error && <p role="alert" className="text-sm text-danger">{error}</p>}
            {preview ? (
              <section aria-labelledby="backup-preview" className="space-y-4 border-t border-divider pt-4">
                <h3 id="backup-preview" ref={previewHeading} tabIndex={-1} className="font-semibold">معاينة الاستبدال</h3>
                <PreviewTable preview={preview} />
                <form onSubmit={restore} className="space-y-4">
                  <p id="backup-warning" className="rounded-md border border-danger p-3 text-sm text-danger">
                    سيؤدي الاستبدال إلى حذف جميع البيانات الحالية وسجل تعديلاتها واستعادتها من هذا الملف. لا يمكن التراجع عن الاستبدال.
                  </p>
                  <label className="flex min-h-11 items-center gap-3 text-sm">
                    <input type="checkbox" checked={ready} onChange={(event) => setReady(event.currentTarget.checked)}
                      disabled={busy} aria-describedby="backup-warning" className="size-5 shrink-0 accent-danger" />
                    أوافق على استبدال بيانات مساحة العمل الحالية.
                  </label>
                  <div className="flex flex-col gap-2 sm:flex-row">
                    <button type="submit" disabled={!ready || busy}
                      className="min-h-11 rounded-md border border-danger px-4 font-semibold text-danger hover:bg-surface-hover disabled:opacity-60">
                      استبدال بيانات مساحة العمل
                    </button>
                    <button type="button" disabled={busy} className={secondary} onClick={discard}>إلغاء</button>
                  </div>
                </form>
              </section>
            ) : file && <button type="button" disabled={busy} className={secondary} onClick={discard}>إلغاء</button>}
          </>
        )}
      </section>
    </div>
  );
}
