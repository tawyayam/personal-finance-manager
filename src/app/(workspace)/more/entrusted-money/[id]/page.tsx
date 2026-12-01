import type { Metadata } from "next";
import { EntrustedDetailScreen } from "@/features/entrusted/screens";

export const metadata: Metadata = { title: "تفاصيل الأمانة" };

export default async function Page({ params, searchParams }: PageProps<"/more/entrusted-money/[id]">) {
  return <EntrustedDetailScreen id={(await params).id} query={await searchParams} />;
}
