# Database Architecture and Financial Data Model

**Status** Approved Milestone 2 design. The product-owner review is recorded in [Approved decisions](#approved-decisions).

The [PRD](PRD.md) owns product scope. Use the same [financial metrics](DESIGN.md#financial-metrics) in the dashboard and reports. The [roadmap](tasks.md#2-database-architecture-and-financial-data-modeling) requires approval of this design before migrations.

## 1. Architecture

Use Supabase PostgreSQL with one private workspace per Supabase Auth user. Google sign-in identifies the user. Each financial transaction is one typed record. A transfer contains both accounts. A repayment or entrusted movement connects the cash account and obligation in the same record. Opening positions supply starting values, and later movements explain changes.

Store monetary values as integer baisa in PostgreSQL `bigint`. OMR 1.234 is 1,234 baisa. Use positive amounts for movements and derive their signs from the kind and account role. Use exact arithmetic across the database and application. PostgreSQL widens a `bigint` sum to `numeric`. Return amounts as decimal strings from the API and in JSON exports so large values retain precision. Format OMR to three decimal places. [PostgreSQL aggregate functions](https://www.postgresql.org/docs/current/functions-aggregate.html)

## 2. Financial metrics

| Metric | Arabic label | Definition |
| --- | --- | --- |
| Total Account Balances | إجمالي أرصدة الحسابات | Opening account balances plus incoming amounts minus outgoing amounts. Sum all tracked accounts. |
| Receivables | المبالغ المستحقة لك | Outstanding principal others owe the user. |
| Total Financial Assets | إجمالي الأصول المالية | Total Account Balances plus Receivables. |
| Net Personal Financial Position | صافي المركز المالي الشخصي | Total Financial Assets minus outstanding entrusted money and outstanding payables. |
| Available Personal Funds | الأموال الشخصية المتاحة | Cash available after reserving funds for obligations and savings. See the formula below. |

### Available Personal Funds calculation

**Available Personal Funds = max(0, Total Account Balances − outstanding entrusted money − full outstanding payable principal − active savings allocations).**

Total Account Balances is the money currently held in tracked accounts. Receivables belong in assets, and collecting principal moves it into account balances. Outstanding entrusted money and payables are liabilities. Deduct the full outstanding payable principal even if borrowed proceeds have already been spent. Savings allocations reserve part of the remaining cash without moving it. Each deduction is applied once.

For example, a workspace has OMR 1,000 in accounts, OMR 150 in receivables, OMR 200 held for others, OMR 100 in unpaid borrowing, and OMR 100 allocated to savings. Total assets are OMR 1,150, net position is OMR 850, and available funds are **OMR 600** (`1,000 − 200 − 100 − 100`).

Use one workspace-wide allocation limit. A new allocation cannot exceed available funds and a release cannot exceed that purpose's reserved balance. A later expense can reduce available funds to zero while existing allocations stay recorded. Release the remaining reservation before archiving its goal. The recommended account rule is to deactivate at zero balance while preserving history.

## 3. Movement rules

| Movement | Account effect | Other effect |
| --- | --- | --- |
| Income | Destination increases | Counts as ordinary income. |
| Expense | Source decreases | Counts as ordinary expense and towards the applicable monthly budgets. |
| Internal transfer | Source decreases and destination increases equally | Total cash stays the same. |
| Receive or top up entrusted money | Destination increases | Outstanding entrusted money increases equally. |
| Use entrusted money to settle an amount owed to the owner | Source decreases | Outstanding entrusted money decreases by the amount settled. |
| Return entrusted money | Source decreases | Outstanding entrusted money decreases equally. |
| Lend principal | Source decreases | Receivable increases equally. |
| Collect lent principal | Destination increases | Receivable decreases equally. |
| Borrow principal | Destination increases | Payable increases equally. |
| Repay borrowed principal | Source decreases | Payable decreases equally. |
| Allocate or release savings | Account balances stay the same | Increases or decreases the amount reserved. |
| Set or adjust a budget | Account balances stay the same | Updates the limit used to show remaining budget. |

Transfers, entrusted movements, principal movements, and allocations are excluded from ordinary income and expenses. Only ordinary expenses count toward budget usage. Keep entrusted money, receivables, and payables separate, even when they belong to the same counterparty.

A withdrawal into the user's own tracked cash account is an internal transfer and leaves the entrusted liability intact. It can appear in the entrusted arrangement's history through the same optional arrangement link. A payment reduces the outstanding entrusted balance only to the extent that it settles an amount owed to the owner. Record an ordinary personal expense as an expense while leaving any amount owed to the owner outstanding. These cases use the existing account and arrangement links.

## 4. Proposed tables

Each application table includes a required `user_id uuid`. `profiles.user_id` references `auth.users(id)`, and every other table references the owning profile. Tables with an `id uuid` primary key also have a unique `(user_id, id)` key. Foreign keys between user-owned records include `user_id` on both sides. All amounts ending in `_baisa` are `bigint`. Financial dates use PostgreSQL `date`. Server-generated timestamps may record account creation or when a correction was made.

| Table | Purpose and main fields | Keys and rules |
| --- | --- | --- |
| `profiles` | One workspace per user. `opening_date` is set during initial setup. `data_version bigint` guards against stale writes or restore confirmations. | Primary key `user_id`. Complete setup once in an atomic operation and increment `data_version` with each workspace change. |
| `financial_accounts` | Name, account type, opening date and amount, creation date, and optional `deactivated_on`. | Primary key `id`. Opening amount is nonnegative under the v1 recommendation. Preserve account references after deactivation. |
| `categories` | Name, income or expense kind, and archive status. | Primary key `id`. Keep the kind stable so historical reports retain their classification. A category may be renamed or archived. |
| `obligations` | Separate records for entrusted money, receivables, and payables. Store kind, counterparty name, optional original details for opening records, opening outstanding baisa where applicable, and optional due date and notes. Entrusted arrangements have an associated account. | Primary key `id`. The associated account has a same-owner foreign key. An arrangement begins with an opening balance or one effective origination transaction. Derive its outstanding amount and status. |
| `savings_goals` | Named goal or reserve, optional target baisa and target date, starting allocation, and archive status. | Primary key `id`. Starting allocation is nonnegative and a supplied target is positive. Derive the current allocation from movement history. |
| `financial_transactions` | Kind, positive `amount_baisa`, `effective_on`, description and optional notes, plus the applicable source account, destination account, category, obligation, or goal. A void marker records deleted entries for their history. | Primary key `id`. Use same-owner foreign keys for every link. Require distinct accounts on a transfer and the correct obligation kind for each cash movement. Each posted arrangement has at most one effective origination. |
| `budgets` | Month start and optional overall spending limit in baisa. | Primary key `(user_id, month_start)`. Month starts on day one of the Gregorian month. |
| `budget_category_limits` | Expense category and cap in baisa for a monthly budget. | Primary key `(user_id, month_start, category_id)`. Same-owner foreign keys to budget and category. Caps are nonnegative. |
| `transaction_revisions` | Change history containing `transaction_id`, edit or void action, `changed_at`, and a small JSON snapshot of the previous transaction values. | Primary key `id`. Same-owner foreign key to the transaction. Record the revision and update the transaction together. |

An income or expense has one account and a matching category. A transfer requires both accounts and may link to an entrusted arrangement for its history. A receipt, use, return, or principal movement has one account and the appropriate obligation. An allocation or release has a savings goal and no account movement. Enforce the required and unused references for each kind. Keep one origination event for a posted obligation and require repayments or returns to fit its outstanding balance. Preserve separate IDs for separate obligations.

Index transactions by owner and effective date for history. Index the same-owner foreign keys used for account, obligation, category, and savings history. Use the primary keys for workspace and monthly budget lookups. [PostgreSQL constraints](https://www.postgresql.org/docs/current/ddl-constraints.html)

```mermaid
erDiagram
    AUTH_USERS ||--o| PROFILES : identifies
    PROFILES ||--o{ FINANCIAL_ACCOUNTS : owns
    PROFILES ||--o{ CATEGORIES : owns
    PROFILES ||--o{ OBLIGATIONS : owns
    PROFILES ||--o{ SAVINGS_GOALS : owns
    PROFILES ||--o{ FINANCIAL_TRANSACTIONS : owns
    PROFILES ||--o{ BUDGETS : owns
    FINANCIAL_ACCOUNTS o|--o{ OBLIGATIONS : associated_account
    FINANCIAL_ACCOUNTS o|--o{ FINANCIAL_TRANSACTIONS : source
    FINANCIAL_ACCOUNTS o|--o{ FINANCIAL_TRANSACTIONS : destination
    CATEGORIES o|--o{ FINANCIAL_TRANSACTIONS : classifies
    OBLIGATIONS o|--o{ FINANCIAL_TRANSACTIONS : tracks
    SAVINGS_GOALS o|--o{ FINANCIAL_TRANSACTIONS : reserves
    BUDGETS ||--o{ BUDGET_CATEGORY_LIMITS : contains
    CATEGORIES ||--o{ BUDGET_CATEGORY_LIMITS : limits
    FINANCIAL_TRANSACTIONS ||--o{ TRANSACTION_REVISIONS : changes
```

All limit and revision rows are also workspace-owned.

## 5. Dates, balances, and corrections

- **Opening positions.** Create Bank Nizwa, Bank Muscat, and default categories once per workspace. Record cash, existing obligations, and savings allocations as opening positions. If entrusted or borrowed cash is already included in the account opening amount, enter the obligation separately and count the cash once. Opening records contribute zero to the month's income, expenses, and budget usage. Users may edit finalized opening records. Revalidate all affected balances and obligations through subsequent activity before committing an edit. Reject edits that would leave the history invalid.
- **Date-only accounting.** Use `effective_on` for balances, history, and Gregorian reports. Posting dates must be on or after the workspace opening date and every relevant account opening date. Earlier positions are represented by opening records. On the opening date, add that day's movements to its opening balance. Group same-day movements by date for validation and reporting. Creation and revision timestamps serve as record metadata. Users enter dates, and financial calculations use no time of day or custom sequence.
- **Derived balances.** Sum effective, non-voided movements over the dated opening positions. Derive account balances, outstanding obligations, reservations, and budget usage from these records. Use a consistent snapshot for dashboard figures and exports. Evaluate the overall monthly limit against all ordinary expenses for the month and each category limit against expenses in that category. Evaluate these limits independently. For each limit, remaining budget equals the cap minus the expenses it covers. Record expenses even when they exceed either limit.
- **Balance guards.** Reject a transaction or correction that would leave an affected account negative at the end of any affected date, including the current balance. If a same-day expense depends on a deposit that has yet to be entered, record the deposit first. Check outstanding obligations and reservations through the affected dates, including the arrangement's start date and the limits on repayments, uses, returns, and releases. Validate a restored dataset as a whole by date.
- **Atomic writes and retries.** Run each financial write in one database transaction. Lock the workspace profile before checking the current version and validating the write so concurrent requests cannot each spend the same cash or repay the same principal. Reuse a stable transaction ID on a create retry. An existing ID returns the matching record or a conflict. If the record is absent, require the current workspace version before creating it. This keeps a stale retry from restoring an entry that full replacement removed. [PostgreSQL row locks](https://www.postgresql.org/docs/current/explicit-locking.html#LOCKING-ROWS)
- **Corrections and voids.** Save a small before-image and apply the edit or void together. Recalculate affected dates and reject a change that would leave a linked repayment, return, allocation, or account balance invalid. Require the current workspace version for edits and voids so a stale form cannot overwrite a newer change. Apply a transfer correction to both account effects together. Reports reflect the corrected effective dates. The revision records explain changes without a separate audit system.

For example, correcting a food expense from OMR 70 to OMR 65 restores OMR 5 to cash and reduces both monthly expenses and food budget usage by OMR 5. The revision retains the prior amount and the date of the edit.

## 6. Supabase ownership and runtime validation

Use the standard Supabase `authenticated` role with RLS on every user-owned table. For reads and permitted deletes, scope existing rows to the verified `auth.uid()`. For inserts, check the new owner. For updates, check both old and new ownership and keep `user_id` fixed. Anonymous requests have no access. Derive ownership from the session and enforce same-owner relationships in PostgreSQL even when a caller supplies record IDs. [Supabase Row Level Security](https://supabase.com/docs/guides/database/postgres/row-level-security)

Keep the finance base tables in an unexposed schema. Give the standard role only the grants needed by authenticated, security-invoker read and write functions exposed through the Data API. Financial writes go through those functions so they run the workspace lock and balance rules. Publish only the intended functions and verify direct table writes are unavailable through enabled APIs. Retain row-level checks inside the functions' table access. Use the caller's session for normal operations and reserve service credentials for infrastructure. [Securing the Supabase Data API](https://supabase.com/docs/guides/api/securing-your-api) · [Supabase database functions](https://supabase.com/docs/guides/database/functions)

Use shared Zod schemas for form payloads, server actions, API inputs, and the versioned restore file. Validate amount precision, dates, movement shape, IDs, and backup relationships before writing. The database enforces ownership, foreign keys, and balance limits within the transaction. Validate the same invariants if a caller invokes a database function directly.

## 7. JSON export and restore

Full replacement is the v1 restore mode. A JSON export includes a format version, the workspace opening date, stable record IDs and relationships, opening amounts, transactions, budgets, goals, and transaction revisions. Store baisa as decimal strings in the backup. Exclude authentication data, credentials, and the live workspace version.

1. Validate the file's version, shapes, amounts, dates, unique IDs, relationships, and reconstructed balances. Resolve references within the file. Derive ownership from the authenticated workspace.
2. Show a clear warning that restoring the backup replaces the workspace's existing financial data and change history. Ask for explicit confirmation of the validated file.
3. In one transaction, lock the workspace, verify that its version still matches the preview, and revalidate the import. Replace the owned dataset in dependency order while keeping the user's sign-in and profile identity. Increment the workspace version on success. If confirmation is stale, ask for a new preview. If validation or a write fails, keep the existing records.

Repeating a full replacement writes the same records instead of appending copies. Check the final result through the same calculations used by the dashboard and reports.

## Approved decisions

- **Available Personal Funds.** Deduct the full outstanding payable principal, even if the borrowed proceeds have already been spent.
- **Entrusted use.** Reduce the outstanding entrusted liability only when a payment settles an amount owed to the owner. A withdrawal into the user's own tracked cash account is an internal transfer and leaves the liability intact.
- **Opening dates and records.** Post on or after the workspace opening date and every relevant account opening date. Represent earlier positions with opening records. Allow edits to finalized opening records after revalidating all affected balances and obligations.
- **Budgets.** Evaluate the overall monthly limit and category limits independently. Record expenses even when they exceed either limit.

Implementation checks should cover a transfer, each obligation direction, entrusted use and return, a backdated correction, an opening-record edit, an expense that exceeds a budget limit, concurrent debits, and an export and replacement round trip. Verify owner-only reads and writes with two test users and an unauthenticated request.
