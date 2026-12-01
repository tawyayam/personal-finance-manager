import type { Metadata } from "next";
import { SavingsListScreen } from "@/features/savings/screens";

export const metadata: Metadata = { title: "الادخار والمخصصات" };

export default function Page() {
  return <SavingsListScreen />;
}
