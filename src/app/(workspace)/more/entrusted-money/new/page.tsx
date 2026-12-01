import type { Metadata } from "next";
import { NewEntrustedScreen } from "@/features/entrusted/screens";

export const metadata: Metadata = { title: "تسجيل أمانة جديدة" };

export default function Page() {
  return <NewEntrustedScreen />;
}
