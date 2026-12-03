"use client";

import { UserRound } from "lucide-react";
import Image from "next/image";
import { usePathname } from "next/navigation";
import { useState } from "react";
import { workspaceRoutes } from "@/lib/workspace-routes";

type WorkspaceAccountIdentityProps = {
  email: string | null;
  avatarUrl: string | null;
  placement: "sidebar" | "more";
};

export function WorkspaceAccountIdentity({ email, avatarUrl, placement }: WorkspaceAccountIdentityProps) {
  const pathname = usePathname();
  const [failedAvatar, setFailedAvatar] = useState<string | null>(null);
  const inSidebar = placement === "sidebar";

  if (!inSidebar && pathname !== workspaceRoutes.more.href) return null;

  return (
    <div className={`flex min-w-0 items-center gap-2 ${inSidebar ? "" : "mt-6 rounded-lg border border-divider bg-surface px-4 py-3 shadow-panel sm:px-6 lg:hidden"}`}>
      <span aria-hidden="true" className="grid size-8 shrink-0 place-items-center overflow-hidden rounded-full bg-accent-surface text-accent">
        {avatarUrl && avatarUrl !== failedAvatar ? (
          <Image
            src={avatarUrl}
            alt=""
            width={32}
            height={32}
            unoptimized
            referrerPolicy="no-referrer"
            className="size-full object-cover"
            onError={() => setFailedAvatar(avatarUrl)}
          />
        ) : (
          <UserRound className="size-4" />
        )}
      </span>
      <span className="group relative min-w-0 flex-1 text-sm text-muted">
        <span className="sr-only">الحساب المسجّل: </span>
        {email ? (
          <bdi
            dir="ltr"
            title={inSidebar ? email : undefined}
            tabIndex={inSidebar ? 0 : undefined}
            className={inSidebar ? "block truncate rounded-sm focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-focus" : "wrap-anywhere"}
          >
            {email}
          </bdi>
        ) : "حساب Google"}
        {inSidebar && email && (
          <bdi dir="ltr" aria-hidden="true" className="pointer-events-none absolute inset-x-0 bottom-full z-10 mb-2 hidden wrap-anywhere rounded-md border border-divider bg-surface p-2 text-foreground shadow-panel group-focus-within:block">
            {email}
          </bdi>
        )}
      </span>
    </div>
  );
}
