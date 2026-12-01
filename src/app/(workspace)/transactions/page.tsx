import type { Metadata } from "next";
import { TransactionsScreen } from "@/features/core/transaction-screens";
import { workspaceRoutes } from "@/lib/workspace-routes";

export const metadata: Metadata = { title: workspaceRoutes.transactions.label };

export default async function TransactionsPage({ searchParams }: PageProps<"/transactions">) {
  return <TransactionsScreen query={await searchParams} />;
}
