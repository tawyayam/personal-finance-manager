import { Wallet } from "lucide-react";
import Link from "next/link";
import { redirect } from "next/navigation";
import { WorkspaceAccountIdentity } from "@/components/shared/workspace-account-identity";
import { WorkspaceNavigation } from "@/components/shared/workspace-navigation";
import { getSetupStatus } from "@/features/setup/queries";
import { createRequestAuthClient, getAuthConfig, getGoogleAccountIdentity } from "@/lib/supabase/server";
import { appName, workspaceRoutes } from "@/lib/workspace-routes";

export default async function WorkspaceLayout({ children }: LayoutProps<"/">) {
  const config = getAuthConfig();
  if (!config) redirect("/login");

  const supabase = await createRequestAuthClient(config);
  const identity = await getGoogleAccountIdentity(supabase);
  if (!identity) redirect("/login");
  const setup = await getSetupStatus(supabase);
  if (!setup?.opening_date) redirect("/setup");

  return (
    <div className="flex min-h-svh flex-col lg:grid lg:grid-cols-[15rem_minmax(0,1fr)] lg:grid-rows-[auto_1fr]">
      <a
        href="#main-content"
        className="sr-only focus:not-sr-only focus:fixed focus:start-4 focus:top-4 focus:z-20 focus:rounded-md focus:bg-accent focus:px-4 focus:py-2 focus:font-medium focus:text-on-accent"
      >
        انتقل إلى المحتوى
      </a>
      <header className="flex flex-wrap items-center gap-x-3 gap-y-1 border-b border-divider bg-surface px-4 py-3 lg:col-start-1 lg:row-start-1 lg:flex-col lg:items-stretch lg:gap-3 lg:border-e lg:bg-surface-subtle lg:px-5 lg:py-5">
        <Link
          href={workspaceRoutes.home.href}
          className="inline-flex min-h-11 w-fit items-center gap-3 rounded-md font-semibold"
        >
          <span className="grid size-9 shrink-0 place-items-center rounded-md bg-accent-surface text-accent">
            <Wallet aria-hidden="true" className="size-5" />
          </span>
          {appName}
        </Link>
        <WorkspaceAccountIdentity key={identity.email} {...identity} />
      </header>
      <WorkspaceNavigation />
      <main
        id="main-content"
        tabIndex={-1}
        className="mx-auto w-full max-w-5xl flex-1 px-4 pt-8 pb-[calc(6rem+env(safe-area-inset-bottom))] sm:px-6 lg:col-start-2 lg:row-span-2 lg:row-start-1 lg:px-8 lg:py-12"
      >
        {children}
      </main>
    </div>
  );
}
