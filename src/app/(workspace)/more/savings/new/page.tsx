import type { Metadata } from "next";
import { NewSavingsScreen } from "@/features/savings/screens";

export const metadata: Metadata = { title: "إضافة هدف ادخار" };

export default function Page() {
  return <NewSavingsScreen />;
}
