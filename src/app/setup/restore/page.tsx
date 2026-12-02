import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { BackupScreen } from "@/features/backup/screen";
import { getSetupStatus } from "@/features/setup/queries";
import { createRequestAuthClient, getAuthConfig, getGoogleSessionUser } from "@/lib/supabase/server";

export const metadata: Metadata = { title: "استعادة نسخة احتياطية" };

export default async function SetupRestorePage() {
  const config = getAuthConfig();
  if (!config) redirect("/login");
  const client = await createRequestAuthClient(config);
  if (!(await getGoogleSessionUser(client))) redirect("/login");
  if ((await getSetupStatus(client))?.opening_date) redirect("/more/data");

  return (
    <main className="mx-auto w-full max-w-3xl px-4 py-8 sm:px-6">
      <BackupScreen canExport={false} />
    </main>
  );
}
