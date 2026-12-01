import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { SectionPlaceholder } from "@/components/shared/section-placeholder";
import { moreSections } from "@/lib/workspace-routes";

export const dynamicParams = false;

export function generateStaticParams() {
  return moreSections.map(({ slug }) => ({ section: slug }));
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

export default async function MoreSectionPage({ params }: PageProps<"/more/[section]">) {
  const { label } = getSection((await params).section);
  return <SectionPlaceholder title={label} />;
}
