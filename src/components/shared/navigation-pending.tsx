"use client";

import { LoaderCircle } from "lucide-react";
import { useLinkStatus } from "next/link";

export function NavigationPending() {
  const { pending } = useLinkStatus();
  return pending ? (
    <span data-navigation-pending role="status"
      className="pointer-events-none absolute end-1 top-1 grid size-5 place-items-center rounded-full bg-surface text-accent">
      <LoaderCircle aria-hidden="true" className="size-3.5 motion-safe:animate-spin" />
      <span className="sr-only">جارٍ فتح الصفحة…</span>
    </span>
  ) : null;
}
