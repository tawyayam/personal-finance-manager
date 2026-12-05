"use client";

import { Ellipsis, House, List, WalletCards } from "lucide-react";
import Link from "next/link";
import { usePathname } from "next/navigation";
import { workspaceRoutes } from "@/lib/workspace-routes";
import { NavigationPending } from "./navigation-pending";

const destinations = [
  { ...workspaceRoutes.home, icon: House },
  { ...workspaceRoutes.transactions, icon: List },
  { ...workspaceRoutes.accounts, icon: WalletCards },
  { ...workspaceRoutes.more, icon: Ellipsis },
];

export function WorkspaceNavigation() {
  const pathname = usePathname();

  return (
    <nav
      aria-label="التنقل الرئيسي"
      className="fixed inset-x-0 bottom-0 z-10 border-t border-divider bg-surface px-2 pt-2 pb-[max(0.5rem,env(safe-area-inset-bottom))] lg:static lg:shrink-0 lg:border-t-0 lg:bg-transparent lg:p-4"
    >
      <ul role="list" className="grid grid-cols-4 gap-2 lg:grid-cols-1">
        {destinations.map(({ href, label, icon: Icon }) => {
          const isCurrentPage = pathname === href;
          const isCurrentSection = href !== "/" && pathname.startsWith(`${href}/`);
          const active = isCurrentPage || isCurrentSection;

          return (
            <li key={href} className="min-w-0">
              <Link
                href={href}
                prefetch={href === workspaceRoutes.home.href || href === workspaceRoutes.transactions.href ? undefined : false}
                aria-current={isCurrentPage ? "page" : isCurrentSection ? "location" : undefined}
                className={`relative flex min-h-14 flex-col items-center justify-center gap-1 rounded-md border-b-2 border-transparent px-1 py-1 text-center text-sm leading-tight lg:min-h-12 lg:flex-row lg:justify-start lg:gap-3 lg:border-s-2 lg:border-b-0 lg:px-3 lg:text-start lg:text-base ${
                  active
                    ? "border-b-accent bg-accent-surface font-semibold text-accent lg:border-s-accent"
                    : "font-medium text-muted hover:bg-surface-hover hover:text-foreground"
                }`}
              >
                <Icon aria-hidden="true" className="size-5 shrink-0" />
                <span className="min-w-0 max-w-full wrap-anywhere">{label}</span>
                <NavigationPending />
              </Link>
            </li>
          );
        })}
      </ul>
    </nav>
  );
}
