import type { Metadata } from "next";
import { SectionPlaceholder } from "@/components/shared/section-placeholder";
import { workspaceRoutes } from "@/lib/workspace-routes";

export const metadata: Metadata = { title: workspaceRoutes.accounts.label };

export default function AccountsPage() {
  return <SectionPlaceholder title={workspaceRoutes.accounts.label} />;
}
