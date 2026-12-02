import type { Metadata } from "next";
import { Wallet } from "lucide-react";
import Link from "next/link";
import { redirect } from "next/navigation";
import { signOut } from "@/app/auth/actions";
import { finalizeSetup } from "@/features/setup/actions";
import { SetupForm } from "@/features/setup/form";
import { SetupComplete } from "@/features/setup/review";
import { getSavedSetup, getSetupStatus } from "@/features/setup/queries";
import { createRequestAuthClient, getAuthConfig, getGoogleSessionUser } from "@/lib/supabase/server";
import { appName } from "@/lib/workspace-routes";

export const metadata: Metadata = { title: "إعداد مساحة العمل" };

export default async function SetupPage() {
  const config = getAuthConfig();
  if (!config) redirect("/login");
  const client = await createRequestAuthClient(config);
  const subject = await getGoogleSessionUser(client);
  if (!subject) redirect("/login");

  const status = await getSetupStatus(client);
  const saved = status?.opening_date ? await getSavedSetup(client) : null;
  const originalSubject = subject;
  async function saveAction(draft: unknown, version: unknown) {
    "use server";
    return finalizeSetup(originalSubject, draft, version);
  }

  return (
    <main className="mx-auto w-full max-w-6xl px-4 pb-12 sm:px-8">
      <header className="flex items-center justify-between gap-4 border-b border-divider py-4">
        <span className="flex items-center gap-2 font-semibold">
          <Wallet aria-hidden="true" className="size-5 shrink-0 text-accent" />
          {appName}
        </span>
        <form action={signOut}>
          <button className="min-h-11 cursor-pointer rounded-md px-2 text-sm font-medium text-muted hover:bg-surface-hover">
            تسجيل الخروج
          </button>
        </form>
      </header>
      {saved ? <SetupComplete saved={saved} /> : status && !status.opening_date ? (
        <>
          <Link href="/setup/restore" className="mt-4 inline-flex min-h-11 items-center text-sm font-medium text-accent underline-offset-4 hover:underline">
            استعادة نسخة احتياطية
          </Link>
          <SetupForm version={status.data_version} saveAction={saveAction} />
        </>
      ) : (
        <section className="mt-8 max-w-xl rounded-lg border border-divider bg-surface p-6">
          <h1 className="text-xl font-semibold">تعذّر تحميل إعداد مساحة العمل</h1>
          <p className="mt-2 text-muted">أعد تحميل الصفحة للمحاولة مجددًا.</p>
          <a className="mt-3 inline-flex min-h-11 items-center font-medium text-accent underline underline-offset-4" href="/setup">
            إعادة التحميل
          </a>
        </section>
      )}
    </main>
  );
}
