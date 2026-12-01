import { SectionPlaceholder } from "@/components/shared/section-placeholder";
import { workspaceRoutes } from "@/lib/workspace-routes";

export default function HomePage() {
  return <SectionPlaceholder title={workspaceRoutes.home.label} />;
}
