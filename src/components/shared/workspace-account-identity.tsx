"use client";

import { UserRound } from "lucide-react";
import Image from "next/image";
import { useState } from "react";

type WorkspaceAccountIdentityProps = {
  email: string | null;
  avatarUrl: string | null;
};

export function WorkspaceAccountIdentity({ email, avatarUrl }: WorkspaceAccountIdentityProps) {
  const [failedAvatar, setFailedAvatar] = useState<string | null>(null);

  return (
    <div className="ms-auto flex min-w-0 max-w-full items-center gap-2 lg:ms-0 lg:border-t lg:border-divider lg:pt-3">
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
      <span className="min-w-0 wrap-anywhere text-sm text-muted">
        <span className="sr-only">الحساب المسجّل: </span>
        {email ? <bdi dir="ltr">{email}</bdi> : "حساب Google"}
      </span>
    </div>
  );
}
