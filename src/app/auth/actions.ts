"use server";

import { redirect } from "next/navigation";
import { createRequestAuthClient, getAuthConfig } from "@/lib/supabase/server";

export async function signInWithGoogle() {
  const config = getAuthConfig();
  if (!config) redirect("/login?error=configuration");

  const supabase = await createRequestAuthClient(config, true);
  const { data, error } = await supabase.auth.signInWithOAuth({
    provider: "google",
    options: { redirectTo: new URL("/auth/callback", config.appUrl).href },
  });

  if (error || !data.url) redirect("/login?error=sign-in");
  redirect(data.url);
}

export async function signOut() {
  const config = getAuthConfig();
  if (!config) redirect("/login?error=configuration");

  const supabase = await createRequestAuthClient(config, true);
  const { error } = await supabase.auth.signOut({ scope: "local" });

  if (error) redirect("/login?error=sign-out");
  redirect("/login");
}
