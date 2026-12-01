import type { Metadata } from "next";
import { EntrustedListScreen } from "@/features/entrusted/screens";

export const metadata: Metadata = { title: "الأمانات" };

export default function Page() {
  return <EntrustedListScreen />;
}
