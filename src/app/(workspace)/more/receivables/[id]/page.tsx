import type { Metadata } from "next";
import { principalSections } from "@/features/principal/model";
import { PrincipalDetailScreen } from "@/features/principal/screens";

export const metadata: Metadata = { title: principalSections.receivable.title };

export default async function Page({ params, searchParams }: PageProps<"/more/receivables/[id]">) {
  return <PrincipalDetailScreen direction="receivable" id={(await params).id} query={await searchParams} />;
}
