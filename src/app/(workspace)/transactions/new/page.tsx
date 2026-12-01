import type { Metadata } from "next";
import { TransactionScreen } from "@/features/core/transaction-screens";

export const metadata: Metadata = { title: "إضافة معاملة" };

export default async function Page({ searchParams }: PageProps<"/transactions/new">) {
  return <TransactionScreen mode="new" query={await searchParams} />;
}
