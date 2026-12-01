import "server-only";

import { redirect } from "next/navigation";
import { createRequestAuthClient, getAuthConfig, getGoogleSessionUser } from "@/lib/supabase/server";
import { coreWorkspaceSchema, pageSize, type CoreView } from "./model";

export async function loadCoreWorkspace(viewName: CoreView, recordId?: string, page = 1) {
  const config = getAuthConfig();
  if (!config) redirect("/login");
  const client = await createRequestAuthClient(config);
  const subject = await getGoogleSessionUser(client);
  if (!subject) redirect("/login");

  const { data, error } = await client.rpc("get_core_workspace", {
    view_name: viewName,
    record_id: recordId ?? null,
    page_offset: (page - 1) * pageSize,
  });
  if (error?.code === "P5002") redirect("/setup");
  if (error?.code === "42501" || error?.code === "PGRST301") redirect("/login");
  const parsed = coreWorkspaceSchema.safeParse(data);
  return !error && parsed.success ? { subject, workspace: parsed.data } : null;
}
