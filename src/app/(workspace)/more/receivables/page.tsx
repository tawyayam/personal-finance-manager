import type { Metadata } from "next";
import { principalSections } from "@/features/principal/model";
import { PrincipalListScreen } from "@/features/principal/screens";

export const metadata: Metadata = { title: principalSections.receivable.title };

export default function Page() {
  return <PrincipalListScreen direction="receivable" />;
}
