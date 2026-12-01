import type { Metadata } from "next";
import { Reports } from "@/features/reporting/reports";

export const metadata: Metadata = { title: "التقارير المالية" };

export default async function ReportsPage({ searchParams }: PageProps<"/more/reports">) {
  return <Reports query={await searchParams} />;
}
