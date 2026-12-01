import type { Metadata } from "next";
import { TransactionScreen } from "@/features/core/transaction-screens";

export const metadata: Metadata = { title: "المعاملة" };

export default async function Page({ params, searchParams }: PageProps<"/transactions/[id]">) {
  return <TransactionScreen id={(await params).id} mode="view" query={await searchParams} />;
}
