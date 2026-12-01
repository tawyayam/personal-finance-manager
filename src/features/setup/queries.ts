import type { createAuthClient } from "@/lib/supabase/server";
import { savedSetupSchema, setupStatusSchema } from "./model";

type AuthClient = ReturnType<typeof createAuthClient>;

export async function getSetupStatus(client: AuthClient) {
  const { data, error } = await client.rpc("get_workspace_setup");
  const parsed = setupStatusSchema.safeParse(data);
  return !error && parsed.success ? parsed.data : null;
}

export async function getSavedSetup(client: AuthClient) {
  const { data, error } = await client.rpc("get_workspace_setup", { include_records: true });
  const parsed = savedSetupSchema.safeParse(data);
  return !error && parsed.success ? parsed.data : null;
}
