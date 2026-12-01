# Personal Finance Manager

An Arabic-first, right-to-left Next.js application for personal finances. The workspace uses Google sign-in through Supabase Auth.

## Local development

Use Node.js 22.13 or newer and the pnpm version pinned in [package.json](package.json).

```sh
pnpm install --frozen-lockfile
pnpm dev
```

Open [http://localhost:3000](http://localhost:3000).

## Checks

```sh
pnpm lint
pnpm build
pnpm start
```

The build checks TypeScript. `pnpm start` serves the production build. For an auth smoke check, open the workspace while signed out, sign in with Google, reload a workspace page, then sign out from **المزيد**. Try the workspace URL again after signing out.

## Environment variables

[.env.example](.env.example) lists the required environment variables. Use the Supabase project URL and its publishable key. Set `APP_URL` to the exact origin of the app.

| Environment | Configuration |
| --- | --- |
| Local | Copy `.env.example` to `.env.local`, set the Supabase values, and use the local app origin for `APP_URL`. |
| Vercel Preview | Set the three variables for the preview environment. Register the exact preview callback if using Google sign-in there. |
| Vercel Production | Set the three variables for production, including the deployed HTTPS app origin. |

Next.js exposes variables prefixed with `NEXT_PUBLIC_` to the browser. Keep secret and service-role keys server-side, and keep local credentials out of version control.

## Google sign-in setup

1. In Google Cloud, configure the OAuth consent screen and create a Web application OAuth client. Add the callback URL shown under the Google provider in Supabase as a Google **Authorized redirect URI**. Add any required test users while the consent screen is in testing mode.
2. In Supabase **Authentication → Sign In / Providers**, enable Google and enter its client ID and secret. Leave user sign-ups enabled for Google registration, and disable the other providers and anonymous sign-ins.
3. Under **Authentication → URL Configuration**, set the Site URL to the intended app origin and allow `<APP_URL>/auth/callback` for every environment you use. For local development, add `http://localhost:3000/auth/callback`.

The app uses a server-side PKCE callback. After exchanging the code, it calls `ensure_profile()` with the signed-in session. The function uses `auth.uid()` and the profile primary key, so repeat sign-ins reuse the existing profile. The profiles table is in `finance_private`. Keep that schema out of **Data API → Exposed schemas**. The app uses the public `ensure_profile()` function through its explicit authenticated grant.

The [profile isolation test](supabase/tests/profile_isolation.sql) runs as the migration role in a SQL runner. It simulates authenticated and anonymous database roles and rolls back its fixtures.

See the [Supabase Google setup guide](https://supabase.com/docs/guides/auth/social-sign-in/auth-google) and [redirect URL guide](https://supabase.com/docs/guides/auth/redirect-urls).
