import { type NextRequest, NextResponse } from "next/server";
import { createAuthClient, getAuthConfig, hasGoogleSession } from "@/lib/supabase/server";

export async function proxy(request: NextRequest) {
  const authConfig = getAuthConfig();
  let response = NextResponse.next({ request });

  if (authConfig) {
    const supabase = createAuthClient(authConfig, {
      getAll: () => request.cookies.getAll(),
      setAll(cookiesToSet, cacheHeaders) {
        for (const { name, value } of cookiesToSet) {
          request.cookies.set(name, value);
        }

        response = NextResponse.next({ request });
        for (const { name, value, options } of cookiesToSet) {
          response.cookies.set(name, value, options);
        }
        for (const [name, value] of Object.entries(cacheHeaders)) {
          response.headers.set(name, value);
        }
      },
    });

    if (await hasGoogleSession(supabase)) {
      response.headers.set("Cache-Control", "private, no-store");
      return response;
    }
  }

  const path = request.nextUrl.pathname;
  const hasFinancialForm = path === "/setup" || path === "/more/categories"
    || /^\/more\/(?:entrusted-money|receivables|payables|budgets|savings)(?:\/|$)/.test(path)
    || /^\/(?:accounts|transactions)(?:\/|$)/.test(path);
  // Financial actions verify the session and can tell an expired form to sign in again.
  if (hasFinancialForm && request.method === "POST" && request.headers.has("next-action")) {
    response.headers.set("Cache-Control", "private, no-store");
    return response;
  }

  const login = NextResponse.redirect(new URL("/login", authConfig?.appUrl ?? request.url));
  for (const cookie of response.cookies.getAll()) {
    login.cookies.set(cookie);
  }
  login.headers.set("Cache-Control", "private, no-store");
  return login;
}

export const config = {
  matcher: ["/", "/setup/:path*", "/accounts/:path*", "/transactions/:path*", "/more/:path*"],
};
