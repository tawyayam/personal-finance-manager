import { LoaderCircle } from "lucide-react";

export default function WorkspaceLoading() {
  return (
    <div data-workspace-loading role="status"
      className="flex items-center gap-2 rounded-lg border border-divider bg-surface px-4 py-3 text-sm text-muted">
      <LoaderCircle aria-hidden="true" className="size-4 shrink-0 text-accent motion-safe:animate-spin" />
      جارٍ تحميل الصفحة…
    </div>
  );
}
