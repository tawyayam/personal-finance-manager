import "server-only";

import { redirect } from "next/navigation";
import { pageSize } from "@/features/core/model";
import { createRequestAuthClient, getAuthConfig, getGoogleSessionUser } from "@/lib/supabase/server";
import { principalWorkspaceSchema, type PrincipalDirection } from "./model";

export async function loadPrincipalWorkspace(direction: PrincipalDirection, arrangementKey?: string, page = 1) {
  const config = getAuthConfig();
  if (!config) redirect("/login");
  const client = await createRequestAuthClient(config);
  const subject = await getGoogleSessionUser(client);
  if (!subject) redirect("/login");
  const { data, error } = await client.rpc("get_principal_workspace", {
    direction, arrangement_key: arrangementKey ?? null, page_offset: (page - 1) * pageSize,
  });
  if (error?.code === "P5002") redirect("/setup");
  if (error?.code === "42501" || error?.code === "PGRST301") redirect("/login");
  const parsed = principalWorkspaceSchema.safeParse(data);
  return !error && parsed.success ? { subject, workspace: parsed.data } : null;
}
