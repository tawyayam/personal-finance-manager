export function SectionPlaceholder({ title }: { title: string }) {
  return (
    <>
      <h1 className="text-3xl leading-tight font-semibold sm:text-4xl">{title}</h1>
      <p className="mt-6 rounded-lg border border-divider bg-surface p-5 leading-relaxed text-muted shadow-panel sm:p-6">
        هذا القسم قيد الإعداد.
      </p>
    </>
  );
}
