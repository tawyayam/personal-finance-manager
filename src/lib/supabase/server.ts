import { createServerClient, type CookieMethodsServer } from "@supabase/ssr";
import { cookies } from "next/headers";

type AuthConfig = {
  supabaseUrl: string;
  publishableKey: string;
  appUrl: string;
};

function readOrigin(value: string | undefined) {
  if (!value?.trim()) return null;

  try {
    const url = new URL(value);
    const isLocal = url.hostname === "localhost" || url.hostname === "127.0.0.1";
    const isSecure = url.protocol === "https:" || (isLocal && url.protocol === "http:");

    if (!isSecure || url.pathname !== "/" || url.search || url.hash || url.username || url.password) {
      return null;
    }

    return url.origin;
  } catch {
    return null;
  }
}

export function getAuthConfig(): AuthConfig | null {
  const supabaseUrl = readOrigin(process.env.NEXT_PUBLIC_SUPABASE_URL);
  const publishableKey = process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY?.trim();
  const appUrl = readOrigin(process.env.APP_URL);

  if (!supabaseUrl || !publishableKey?.startsWith("sb_publishable_") || !appUrl) {
    return null;
  }

  return { supabaseUrl, publishableKey, appUrl };
}

export function createAuthClient(config: AuthConfig, cookieMethods: CookieMethodsServer) {
  return createServerClient(config.supabaseUrl, config.publishableKey, {
    cookies: cookieMethods,
    cookieOptions: {
      httpOnly: true,
      sameSite: "lax",
      secure: config.appUrl.startsWith("https:"),
      path: "/",
    },
  });
}

export async function createRequestAuthClient(config: AuthConfig, writable = false) {
  const cookieStore = await cookies();

  return createAuthClient(config, {
    getAll: () => cookieStore.getAll(),
    setAll(cookiesToSet) {
      // Proxy handles cookie writes before server components render.
      if (!writable) return;

      for (const { name, value, options } of cookiesToSet) {
        cookieStore.set(name, value, options);
      }
    },
  });
}

export async function getGoogleSessionUser(client: ReturnType<typeof createAuthClient>) {
  const { data, error } = await client.auth.getClaims();
  const claims = data?.claims;

  const isGoogleSession = !error
    && typeof claims?.sub === "string"
    && claims.role === "authenticated"
    && claims.is_anonymous === false
    && claims.app_metadata?.provider === "google"
    && claims.amr?.some((entry) => typeof entry === "object" && entry?.method === "oauth") === true;
  return isGoogleSession ? claims.sub : null;
}

export async function hasGoogleSession(client: ReturnType<typeof createAuthClient>) {
  return (await getGoogleSessionUser(client)) !== null;
}
