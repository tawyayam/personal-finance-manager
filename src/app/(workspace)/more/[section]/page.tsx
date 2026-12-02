import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { SectionPlaceholder } from "@/components/shared/section-placeholder";
import { CategoryScreen } from "@/features/core/category-screen";
import { moreSections } from "@/lib/workspace-routes";

export const dynamicParams = false;

export function generateStaticParams() {
  return moreSections.filter(({ slug }) => !["entrusted-money", "receivables", "payables", "budgets", "savings", "reports", "data"].includes(slug))
    .map(({ slug }) => ({ section: slug }));
}

function getSection(slug: string) {
  const section = moreSections.find((entry) => entry.slug === slug);

  if (!section) {
    notFound();
  }

  return section;
}

export async function generateMetadata({ params }: PageProps<"/more/[section]">): Promise<Metadata> {
  const { label } = getSection((await params).section);
  return { title: label };
}

export default async function MoreSectionPage({ params, searchParams }: PageProps<"/more/[section]">) {
  const { label, slug } = getSection((await params).section);
  if (slug === "categories") return <CategoryScreen saved={(await searchParams).saved === "1"} />;
  return <SectionPlaceholder title={label} />;
}
