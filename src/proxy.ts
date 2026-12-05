import { type NextRequest, NextResponse } from "next/server";
import { createAuthClient, getAuthConfig, hasGoogleSession } from "@/lib/supabase/server";

export async function proxy(request: NextRequest) {
  const path = request.nextUrl.pathname;
  const hasFinancialForm = path === "/setup" || path === "/more/categories"
    || /^\/more\/(?:entrusted-money|receivables|payables|budgets|savings)(?:\/|$)/.test(path)
    || /^\/(?:accounts|transactions)(?:\/|$)/.test(path);
  if (hasFinancialForm && request.method === "POST" && request.headers.has("next-action")) {
    // These actions already verify and can refresh the session with a writable client.
    // Let them return an expired-session error in the form so its inputs stay visible.
    const action = NextResponse.next({ request });
    action.headers.set("Cache-Control", "private, no-store");
    return action;
  }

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
