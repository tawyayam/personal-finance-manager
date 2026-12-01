import type { Metadata } from "next";
import { AccountScreen } from "@/features/core/account-screens";

export const metadata: Metadata = { title: "تعديل الحساب" };

export default async function Page({ params }: PageProps<"/accounts/[id]/edit">) {
  return <AccountScreen id={(await params).id} edit />;
}
