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
  const [identity, setup] = await Promise.all([getGoogleAccountIdentity(supabase), getSetupStatus(supabase)]);
  if (!identity) redirect("/login");
  if (!setup?.opening_date) redirect("/setup");

  return (
    <div className="flex min-h-svh flex-col lg:grid lg:grid-cols-[15rem_minmax(0,1fr)]">
      <a
        href="#main-content"
        className="sr-only focus:not-sr-only focus:fixed focus:start-4 focus:top-4 focus:z-20 focus:rounded-md focus:bg-accent focus:px-4 focus:py-2 focus:font-medium focus:text-on-accent"
      >
        انتقل إلى المحتوى
      </a>
      <div className="lg:sticky lg:top-0 lg:flex lg:h-svh lg:flex-col lg:self-start lg:overflow-y-auto lg:border-e lg:border-divider lg:bg-surface-subtle">
        <header className="flex items-center border-b border-divider bg-surface px-4 py-3 lg:shrink-0 lg:bg-transparent lg:px-5 lg:py-5">
          <Link
            href={workspaceRoutes.home.href}
            className="inline-flex min-h-11 w-fit items-center gap-3 rounded-md font-semibold"
          >
            <span className="grid size-9 shrink-0 place-items-center rounded-md bg-accent-surface text-accent">
              <Wallet aria-hidden="true" className="size-5" />
            </span>
            {appName}
          </Link>
        </header>
        <WorkspaceNavigation />
        <footer className="mt-auto hidden shrink-0 border-t border-divider px-5 py-4 lg:block">
          <WorkspaceAccountIdentity key={identity.email} placement="sidebar" {...identity} />
        </footer>
      </div>
      <main
        id="main-content"
        tabIndex={-1}
        className="mx-auto w-full max-w-5xl flex-1 px-4 pt-8 pb-[calc(6rem+env(safe-area-inset-bottom))] sm:px-6 lg:px-8 lg:py-12"
      >
        {children}
        <WorkspaceAccountIdentity key={identity.email} placement="more" {...identity} />
      </main>
    </div>
  );
}
