import { createServerClient, type CookieMethodsServer } from "@supabase/ssr";
import { cookies } from "next/headers";
import { cache } from "react";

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

export const getAuthConfig = cache(function getAuthConfig(): AuthConfig | null {
  const supabaseUrl = readOrigin(process.env.NEXT_PUBLIC_SUPABASE_URL);
  const publishableKey = process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY?.trim();
  const appUrl = readOrigin(process.env.APP_URL);

  if (!supabaseUrl || !publishableKey?.startsWith("sb_publishable_") || !appUrl) {
    return null;
  }

  return { supabaseUrl, publishableKey, appUrl };
});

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

async function requestAuthClient(config: AuthConfig, writable: boolean) {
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

// Share read-only session verification between a layout and its page render.
const readRequestAuthClient = cache((config: AuthConfig) => requestAuthClient(config, false));

export async function createRequestAuthClient(config: AuthConfig, writable = false) {
  return writable ? requestAuthClient(config, true) : readRequestAuthClient(config);
}

const getGoogleSessionClaims = cache(async function getGoogleSessionClaims(client: ReturnType<typeof createAuthClient>) {
  const { data, error } = await client.auth.getClaims();
  const claims = data?.claims;

  const isGoogleSession = !error
    && typeof claims?.sub === "string"
    && claims.role === "authenticated"
    && claims.is_anonymous === false
    && claims.app_metadata?.provider === "google"
    && claims.amr?.some((entry) => typeof entry === "object" && entry?.method === "oauth") === true;
  return isGoogleSession ? claims : null;
});

export async function getGoogleSessionUser(client: ReturnType<typeof createAuthClient>) {
  return (await getGoogleSessionClaims(client))?.sub ?? null;
}

export async function hasGoogleSession(client: ReturnType<typeof createAuthClient>) {
  return (await getGoogleSessionUser(client)) !== null;
}

function googleAvatarUrl(value: unknown) {
  if (typeof value !== "string") return null;

  const url = URL.parse(value);
  if (url?.protocol === "https:" && /^lh\d+\.googleusercontent\.com$/.test(url.host)
    && !url.username && !url.password) {
    return url.href;
  }
  return null;
}

export async function getGoogleAccountIdentity(client: ReturnType<typeof createAuthClient>) {
  const claims = await getGoogleSessionClaims(client);
  if (!claims) return null;

  return {
    email: typeof claims.email === "string" ? claims.email.trim() || null : null,
    avatarUrl: googleAvatarUrl(claims.user_metadata?.avatar_url)
      ?? googleAvatarUrl(claims.user_metadata?.picture),
  };
}
