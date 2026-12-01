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
pnpm exec tsc --noEmit
pnpm build
pnpm start
```

The build checks TypeScript. `pnpm start` serves the production build. For an auth smoke check, open the workspace while signed out and sign in with Google. A new workspace opens setup. Sign out from the setup header or **المزيد**, then try the workspace URL again.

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

## Opening setup

Apply the Supabase migrations in order. The app reads setup status through `get_workspace_setup()` and saves the opening position through `finalize_workspace_setup()`. Keep `finance_private` out of the Data API exposed schemas. A profile with a saved opening date shows the saved review at `/setup`.

Run the form and calculation tests with `node --test --test-isolation=none tests/opening-setup.test.mjs`. Run the [opening setup SQL test](supabase/tests/opening_setup.sql) as the migration role. It rolls back its fixtures. The [concurrency test](supabase/tests/opening_setup_concurrency.mjs) takes three independent PostgreSQL clients connected to a disposable database with the migrations applied.

## Core accounts and transactions

Open Accounts to see balances derived from the saved opening amounts and effective movements through today in Muscat. The account detail shows its opening balance and dated transaction history. Transactions supports income, expenses, and internal transfers. An inactive account and an archived category still appear in the history that references them.

The app reads these pages through `get_core_workspace()` and uses `save_core_account()`, `save_core_category()`, and `save_core_transaction()` for writes. The RPCs use the caller's Google-authenticated session and RLS. Keep the base tables in the unexposed `finance_private` schema.

Each write locks the workspace and checks its version. A create retry with the same transaction ID and payload returns the saved record. Transaction edits and voids preserve the prior values in `transaction_revisions` and revalidate closing balances through every affected date. An account opening correction changes the baseline and preserves transaction rows. Changing the workspace's opening totals also rechecks the initial savings limit against its opening liabilities. Amounts are returned as baisa strings.

Run the [core transactions SQL test](supabase/tests/core_transactions.sql) as the migration role. It uses two authenticated test workspaces and an anonymous role and rolls back its fixtures. The [concurrent debit test](supabase/tests/core_transactions_concurrency.mjs) uses three independent PostgreSQL connections to a disposable database with the migrations applied.

## Entrusted money

Open **المزيد → الأمانات** to see opening arrangements and new receipts, record linked transfers, confirm payments that settle money owed to the owner, and record partial or full returns. Account and transaction history use the same ledger. The entrusted-money list shows current cash, outstanding entrusted liabilities, and available personal funds as of today in Muscat.

`get_entrusted_workspace()` reads arrangements and their history. `save_entrusted_movement()` records and corrects movements under the same workspace lock as core transactions. An opening arrangement has an explicit opening liability. A posted arrangement starts with one initial receipt created atomically with its record. Only an explicit opening correction changes the opening snapshot. Edits and voids revalidate affected account and liability balances by date and preserve movement revisions. Both RPCs require an authenticated Google session.

Run the [entrusted money SQL test](supabase/tests/entrusted_money.sql) as the migration role. It rolls back its fixtures. The [concurrent receipt and return test](supabase/tests/entrusted_money_concurrency.mjs) uses three independent PostgreSQL connections to a disposable migrated database.
