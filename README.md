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

Run the [core transactions SQL test](supabase/tests/core_transactions.sql) as the migration role. It uses two authenticated test workspaces and an anonymous role and rolls back its fixtures. The [concurrency test](supabase/tests/core_transactions_concurrency.mjs) checks simultaneous debits and Dashboard snapshot consistency with three independent PostgreSQL connections to a disposable migrated database.

## Entrusted money

Open **المزيد → الأمانات** to see opening arrangements and new receipts, record linked transfers, confirm payments that settle money owed to the owner, and record partial or full returns. Account and transaction history use the same ledger. The entrusted-money list shows current cash, outstanding entrusted liabilities, and available personal funds as of today in Muscat.

`get_entrusted_workspace()` reads arrangements and their history. `save_entrusted_movement()` records and corrects movements under the same workspace lock as core transactions. An opening arrangement has an explicit opening liability. A posted arrangement starts with one initial receipt created atomically with its record. Only an explicit opening correction changes the opening snapshot. Edits and voids revalidate affected account and liability balances by date and preserve movement revisions. Both RPCs require an authenticated Google session.

Run the [entrusted money SQL test](supabase/tests/entrusted_money.sql) as the migration role. It rolls back its fixtures. The [concurrent receipt and return test](supabase/tests/entrusted_money_concurrency.mjs) uses three independent PostgreSQL connections to a disposable migrated database.

### Receivables and payables

Open **المزيد → مبالغ مستحقة لك** to record lending and collections, or **المزيد → مبالغ عليك** to record borrowing and repayments. Each obligation keeps its own history. Opening obligations start from the saved outstanding principal. New obligations start with one origination recorded atomically with the obligation. Opening corrections change the baseline and preserve cash and transaction history.

`get_principal_workspace()` reads balances and movement history. `save_principal_movement()` saves originations, repayments, and corrections with the workspace lock and version checks. Edits and voids retain their prior values and revalidate every affected date. Both RPCs use the caller’s Google session and owner-scoped RLS on private finance tables.

Receivables increase financial assets, and collecting principal adds cash to the selected account. The full outstanding payable principal reduces Available Personal Funds. Principal movements are excluded from ordinary income, expenses, and budget usage.

Run [receivables and payables acceptance checks](supabase/tests/receivables_and_payables.sql) as the migration role. The test rolls back its fixtures. Run the [concurrency checks](supabase/tests/principal_concurrency.mjs) with three independent PostgreSQL connections to a disposable migrated database.

### Budgets and savings goals

Open **المزيد → الميزانيات** to set independent overall and expense-category limits for a Gregorian month. The budgets screen shows posted ordinary expenses, remaining amounts or overages, and links to the transactions behind each total. Clearing a limit leaves spending history intact. Budget limits never block an expense.

Open **المزيد → الادخار والمخصصات** to create goals, allocate or release funds, correct opening reservations, and review movement history. A goal from initial setup has `started_on IS NULL` and inherits the workspace opening date. A later goal has an explicit start date and a zero baseline, including when its start date matches the workspace opening date. Allocation and release movements change the reserved amount and Available Personal Funds. Account balances, total assets, and net financial position stay the same. An archived goal retains its history and must have zero current reserves and no scheduled movements.

`get_budget_workspace()` and `save_budget_limit()` read and adjust budgets. `get_savings_workspace()`, `save_savings_goal()`, and `save_savings_movement()` manage goals and ledger movements. These RPCs use the caller’s Google session and owner-scoped RLS. Savings writes use the workspace lock and check affected dates. Corrections that reduce eligible cash revalidate later allocations, while new expenses can reduce availability to zero with reserves intact.

Run the [budget and savings SQL suite](supabase/tests/budgets_and_savings.sql) as the migration role. It rolls back its fixtures. Run [concurrency checks](supabase/tests/budget_savings_concurrency.mjs) with three independent connections to a disposable migrated PostgreSQL database.

## Dashboard and financial reports

Open **الرئيسية** for the five financial metrics, month-to-date income and expenses, budget usage, and five recent effective transactions. Open **المزيد → التقارير** for the dated financial position and its account, obligation, and savings balances, ordinary income and expense breakdowns, monthly comparisons, account history, and budget performance.

`get_dashboard()` and `get_financial_report()` are read-only RPCs that use the caller's Google session and owner-scoped RLS. The dashboard reads the Accounts balances once and returns its financial summary and active account rows in the same snapshot. The dashboard and reports share the existing closing balances, financial position, and monthly budget calculations. Reports use inclusive Gregorian dates and end-of-day balances through today in Muscat. Opening positions affect balances from their applicable start date. Only effective, non-voided ordinary income and expenses contribute to period activity. The budget report uses the currently saved limits for each selected month. Reporting amounts are exact baisa strings.

Run the [reporting SQL suite](supabase/tests/dashboard_and_reports.sql) as the migration role against a migrated database. It exercises the worked example, historical corrections, budget parity, range boundaries, and user isolation, and rolls back its fixtures.

## Transaction search and revision history

Open **المعاملات** to combine description, Gregorian date or date range, exact OMR amount, account, movement type, and category filters. Returning from transaction details keeps the filters and page and restores focus to the row or results heading. Corrected transactions appear once with their latest values. Voided transactions remain searchable and read-only.

On a transaction detail, **سجل التعديلات** displays the values saved before each edit or void. Linked names are identified as current labels. `search_transactions()` and `get_transaction_history()` are read-only Google-session RPCs. They use the current ledger and existing revision snapshots under owner-scoped RLS and carry baisa as decimal strings.

Run the [transaction search and revision-history SQL suite](supabase/tests/transaction_search_and_revision_history.sql) as the migration role. It rolls back its fixtures and covers filter combinations, exact amounts, pagination, revision integrity, financial reconciliation, and user isolation.

## Data export and restore

Open **المزيد → البيانات** to download the workspace as JSON or validate and preview a replacement. **إعداد مساحة العمل → استعادة نسخة احتياطية** also supports recovery before setup is finalized. The preview compares the old and incoming opening dates and record counts. Confirming replaces the current financial data and revision history in one transaction. Keep downloaded backups private.

### JSON format v1

The root contains `format_version: 1`, `opening_date`, and these eight required collections. Empty collections are represented by arrays.

| Collection | Identity and retained data |
| --- | --- |
| `financial_accounts` | Stable UUID, name and type, opening date and balance, creation time, and deactivation date |
| `categories` | Stable UUID, name, income or expense kind, and archive status |
| `obligations` | Stable UUID, kind, counterparty, opening and original terms, dates, notes, and entrusted account link |
| `savings_goals` | Stable UUID, goal details, opening reservation, nullable start date, and archive status |
| `budgets` | Month key and nullable overall limit |
| `budget_category_limits` | Month and category keys and the category limit |
| `financial_transactions` | Stable UUID, kind, exact amount, effective date, linked records, text, and void timestamp |
| `transaction_revisions` | Stable UUID and transaction link, action, change timestamp, and the saved before-image |

Baisa fields are decimal integer strings, calendar dates are Gregorian `YYYY-MM-DD`, and timestamps carry an offset. The file excludes owner IDs, credentials, workspace version, and derived totals. A null savings start date preserves an opening reservation. The importer rejects unknown versions. Future format support requires an explicit converter and a round-trip test for each supported version.

### Transport and permissions

Export and restore share a **16 MiB** limit (16,777,216 UTF-8 bytes). Export checks the complete JSON before starting the download stream. Above the limit, the data screen explains why export is unavailable and produces no file. The browser uploads a restore file directly to a signed path in the private Supabase Storage bucket `workspace-restore`, so the file body avoids the Vercel request limit. Each user has one staging slot. The application removes it on cancellation, after a confirmed success, or when initiating another upload. A closed tab can leave one private staged file until the next upload. Preview and confirmation verify the uploaded bytes before calling the database. The preview and restore RPCs have a 45-second statement budget for large backups.

`export_workspace_backup()`, `preview_workspace_backup()`, and `restore_workspace_backup()` use the caller’s Google session. The private restore worker runs as `finance_restore_writer`, a non-login role subject to owner RLS. It has the extra deletes and inserts needed for replacement. The finance tables stay outside the Data API. The worker locks the same profile row used by ordinary writes, revalidates the file, and commits replacement and version together. If the complete backup already matches the workspace, the original confirmation can be retried without another write. Other stale confirmations require a fresh preview.

Run `node --test tests/workspace-backup-size.test.mjs` to verify the byte limit through the export, preview, and confirmation handlers. Run the [backup acceptance SQL suite](supabase/tests/data_export_and_restore.sql) as the migration role against a disposable migrated database. It rolls back the fixtures and the injected failure trigger. The [backup concurrency suite](supabase/tests/data_export_and_restore_concurrency.mjs) takes three independent PostgreSQL connections to the disposable database.
