import type { Metadata } from "next";
import { SavingsDetailScreen } from "@/features/savings/screens";

export const metadata: Metadata = { title: "هدف الادخار" };

export default async function Page({ params, searchParams }: PageProps<"/more/savings/[id]">) {
  return <SavingsDetailScreen id={(await params).id} query={await searchParams} />;
}
