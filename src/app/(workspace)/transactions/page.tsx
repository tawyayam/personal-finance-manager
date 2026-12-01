import type { Metadata } from "next";
import { SectionPlaceholder } from "@/components/shared/section-placeholder";
import { workspaceRoutes } from "@/lib/workspace-routes";

export const metadata: Metadata = { title: workspaceRoutes.transactions.label };

export default function TransactionsPage() {
  return <SectionPlaceholder title={workspaceRoutes.transactions.label} />;
}
