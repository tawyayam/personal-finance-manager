import type { Metadata } from "next";
import { BudgetScreen } from "@/features/budget/screen";

export const metadata: Metadata = { title: "الميزانيات" };

export default async function Page({ searchParams }: PageProps<"/more/budgets">) {
  return <BudgetScreen query={await searchParams} />;
}
