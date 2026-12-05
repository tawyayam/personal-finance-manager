import { ChevronLeft } from "lucide-react";
import type { Metadata } from "next";
import Link from "next/link";
import { signOut } from "@/app/auth/actions";
import { NavigationPending } from "@/components/shared/navigation-pending";
import { moreSections, workspaceRoutes } from "@/lib/workspace-routes";

export const metadata: Metadata = { title: workspaceRoutes.more.label };

export default function MorePage() {
  return (
    <>
      <h1 className="text-3xl leading-tight font-semibold sm:text-4xl">{workspaceRoutes.more.label}</h1>
      <ul role="list" className="mt-6 divide-y divide-divider rounded-lg border border-divider bg-surface shadow-panel">
        {moreSections.map(({ slug, label }) => (
          <li key={slug} className="first:[&>a]:rounded-t-lg last:[&>a]:rounded-b-lg">
            <Link
              href={`${workspaceRoutes.more.href}/${slug}`}
              prefetch={false}
              className="relative flex min-h-12 items-center justify-between gap-3 px-4 py-3 font-medium hover:bg-surface-hover sm:px-6"
            >
              <span className="min-w-0 wrap-anywhere">{label}</span>
              <ChevronLeft aria-hidden="true" className="size-5 shrink-0 text-muted" />
              <NavigationPending />
            </Link>
          </li>
        ))}
      </ul>
      <form action={signOut} className="mt-6">
        <button
          type="submit"
          className="min-h-11 cursor-pointer rounded-md border border-divider bg-surface px-4 py-2 font-medium text-foreground hover:bg-surface-hover"
        >
          تسجيل الخروج
        </button>
      </form>
    </>
  );
}
