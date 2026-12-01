import type { Metadata } from "next";
import { AccountScreen } from "@/features/core/account-screens";

export const metadata: Metadata = { title: "الحساب" };

export default async function Page({ params, searchParams }: PageProps<"/accounts/[id]">) {
  const { id } = await params;
  return <AccountScreen id={id} query={await searchParams} />;
}
