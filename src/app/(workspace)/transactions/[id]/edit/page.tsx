import type { Metadata } from "next";
import { TransactionScreen } from "@/features/core/transaction-screens";

export const metadata: Metadata = { title: "تعديل المعاملة" };

export default async function Page({ params, searchParams }: PageProps<"/transactions/[id]/edit">) {
  return <TransactionScreen id={(await params).id} mode="edit" query={await searchParams} />;
}
