import { type NextRequest, NextResponse } from "next/server";
import { createRequestAuthClient, getAuthConfig, hasGoogleSession } from "@/lib/supabase/server";

export async function GET(request: NextRequest) {
  const config = getAuthConfig();

  function redirectTo(path: string) {
    const response = NextResponse.redirect(new URL(path, config?.appUrl ?? request.url));
    response.headers.set("Cache-Control", "private, no-store");
    return response;
  }

  if (!config) return redirectTo("/login?error=configuration");

  const code = request.nextUrl.searchParams.get("code");
  if (!code) return redirectTo("/login?error=sign-in");

  const supabase = await createRequestAuthClient(config, true);
  const { error: exchangeError } = await supabase.auth.exchangeCodeForSession(code);
  if (exchangeError) return redirectTo("/login?error=sign-in");

  if (!(await hasGoogleSession(supabase))) {
    await supabase.auth.signOut({ scope: "local" });
    return redirectTo("/login?error=sign-in");
  }

  const { error: profileError } = await supabase.rpc("ensure_profile");
  if (profileError) {
    await supabase.auth.signOut({ scope: "local" });
    return redirectTo("/login?error=profile");
  }

  return redirectTo("/");
}
