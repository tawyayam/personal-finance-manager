import type { Metadata } from "next";
import { principalSections } from "@/features/principal/model";
import { NewPrincipalScreen } from "@/features/principal/screens";

export const metadata: Metadata = { title: principalSections.receivable.create };

export default function Page() {
  return <NewPrincipalScreen direction="receivable" />;
}
