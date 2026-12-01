import type { Metadata } from "next";
import { principalSections } from "@/features/principal/model";
import { PrincipalDetailScreen } from "@/features/principal/screens";

export const metadata: Metadata = { title: principalSections.payable.title };

export default async function Page({ params, searchParams }: PageProps<"/more/payables/[id]">) {
  return <PrincipalDetailScreen direction="payable" id={(await params).id} query={await searchParams} />;
}
