# Personal Finance Manager Implementation Roadmap

Use the [PRD](PRD.md) for product scope and the [design specification](DESIGN.md) for interface behavior. Deliver one approved milestone at a time. Milestone 2 is a design and review stage. Its approved output is required before migrations begin in milestone 3. Revisit the approval decisions below before the affected work starts.

## Decisions requiring approval

| Decision | What needs to be confirmed | Needed before |
| --- | --- | --- |
| Available Personal Funds | Approve the exact calculation after resolving the questions below. | Milestone 2 sign-off |
| Historical entries and reporting periods | Specify which historical dates are valid, how entries dated on or before the workspace opening date reconcile with opening records when permitted, how opening entries appear in history, and which time zone defines the Gregorian reporting month. | Milestone 2 sign-off |
| Balance and movement limits | Confirm when negative account balances are allowed, which limits apply to repayments, returns, allocations, and releases, and whether inactive accounts may be used for new movements. For entrusted money, clarify how a withdrawal differs from a return and how each affects the liability and associated account. | Milestone 2 sign-off |
| Corrections and change history | Confirm which posted records can be edited or deleted, how to handle changes with dependent records such as repayments, and when a correction would instead require a reversal or be rejected. The PRD requires traceability and movement histories. Confirm whether v1 also needs a user-visible edit and deletion history, what it would show, and how long it is retained. | Milestone 2 sign-off for the data model, then milestone 5 for the correction workflow and milestone 10 for any approved history UI |
| Restore behavior | Confirm whether restoration replaces a workspace, merges records, or offers both. Define conflicts, duplicates, repeated imports, and any applicable history retention. Assess the effect on schema and relationships in milestone 2 and approve the product behavior before building restore. | Milestone 2 sign-off for any storage requirements, then milestone 11 for the restore workflow |

### Available Personal Funds

Receivables are part of financial assets and are excluded from available funds. Resolve these calculation questions in Milestone 2.

- Which account balances qualify as liquid and available, including balances in inactive accounts? If negative account balances are permitted, how do they affect the metric, and can the result itself be negative?
- How should the calculation identify and exclude entrusted cash when it shares an account with personal funds or moves between accounts?
- How should unspent borrowed proceeds be identified and treated after transfers, spending, or principal repayments? Should any separate reserve for outstanding payables reduce availability, and how would it avoid counting the same amount twice?
- How should active allocations reduce availability when they overlap with amounts already excluded or exceed eligible liquid personal funds?

## 1. Project foundation and configuration

**Objective**  
Prepare the existing Next.js application as a predictable development base.

**Dependencies**  
Approved repository guidance, PRD, and design specification.

**Main tasks**

- Verify the pnpm workflow, installed Next.js guidance, and existing lint and build scripts.
- Configure the Arabic RTL document shell, IBM Plex Sans Arabic, shared layout, theme tokens, and route placeholders needed by the approved milestones.
- Document required environment variables and the planned local, preview, and production configuration. Keep credentials outside the repository and set up the initial test workflow.

**Completion criteria**  
The existing project starts with pnpm and passes lint and build. The Arabic RTL shell renders on narrow and wide screens. A fresh setup can identify required configuration without seeing credentials.

## 2. Database architecture and financial data modeling

**Objective**  
Agree on a financial model and database design before writing migrations.

**Dependencies**  
Milestone 1 and the approvals above that affect the model.

**Main tasks**

- Map each PRD entity, its lifecycle, and its relationships, including per-user profiles, accounts, categories, financial movements, obligations, budgets, and allocations.
- Model outstanding receivables as financial assets alongside account balances. Model outstanding entrusted money and payables as liabilities deducted from total assets to obtain Net Personal Financial Position. Count each component once. Keep account balances, total financial assets, and the net position unchanged by allocation and release.
- Evaluate how to represent opening positions, linked transfers, and other movements. Specify where balances are derived or maintained and how to trace them to their source records. Choose an exact monetary representation, such as the PRD-preferred integer baisa, and document range, parsing, and formatting decisions.
- Write worked examples with expected results for all five financial metrics and test them against the model before design approval. For example, OMR 1,000 in accounts plus OMR 150 in receivables gives OMR 1,150 in total assets. OMR 200 in entrusted money and OMR 100 in payables bring the net position to OMR 850. Record expected Available Personal Funds values once its calculation is approved.
- Check how each opening record and movement affects accounts, liabilities, receivables, allocations, and period totals. Verify that entrusted receipts and borrowing increase assets and liabilities by equal amounts, leaving personal income and the net position unchanged. Verify that principal repayment received moves value from receivables to accounts while preserving total assets. Cover transfers, allocations and releases, partial repayments, corrections, deletions, concurrent writes, and retries.
- Design ownership and RLS for every user-owned table. Define same-owner relationships, authorization of derived data and operations, transactional write boundaries, constraints, and indexing needs. Check that export and restore can reconstruct the full financial position.
- In this future milestone, document the reviewed model in `docs/DATABASE_DESIGN.md` with the proposed schema, policies, and rules. Record approved decisions and examples before authoring any migrations.

**Completion criteria**  
The database design is approved before migration implementation begins. Worked examples for all five metrics reconcile with their opening records and movements, including cases that would expose double-counting. Ownership is enforced by design for every record and relationship, and the decisions needed for the first migration are resolved.

## 3. Supabase authentication and user isolation

**Objective**  
Enable Google-only access to private workspaces and establish the ownership safeguards that later milestones will extend.

**Dependencies**  
Milestone 2 approval.

**Main tasks**

- Configure Google OAuth through Supabase Auth for sign-up, sign-in, secure sessions, and sign-out. Verify approved callback destinations and route protection.
- Write the first approved migrations for profiles and workspace ownership. Add RLS policies for every user-owned table as it is introduced and validate same-owner relationships.
- Provision each user's profile independently and safely on repeat sign-in. Validate the authenticated identity for private reads and writes.
- Test access as two authenticated users and an unauthenticated session, including direct data access and attempts to reference another user's records.

**Completion criteria**  
Two Google users can sign in independently, retain sessions, and sign out. Anonymous and cross-user reads and writes are denied. Repeat sign-in leaves one profile per user. Isolation tests pass for all data paths introduced in this milestone.

## 4. Initial setup and opening balances

**Status** Implemented. Supabase migrations are applied, and the opening position, isolation, and retry checks have passed.

**Objective**  
Capture a complete starting position as of the workspace opening date chosen during setup.

**Dependencies**  
Milestones 2 and 3, including the approved rules for reconciling historical entries with the opening position.

**Main tasks**

- Create Bank Nizwa, Bank Muscat, and default income and expense categories independently for each user. Allow manual opening balances and additional financial accounts.
- Let each user choose and save their own workspace opening date during setup. Show the chosen date while reviewing the opening records.
- Add setup for existing entrusted money, receivables, debts, and initial savings allocations or reserved amounts. Include a review of the entered opening records.
- Implement the approved opening baselines and link opening records without duplicating amounts already captured in account balances. Make repeated setup submission safe.

**Completion criteria**  
Two users can choose different opening dates and review all opening record types without importing historical transactions. Each workspace's starting balances and obligations match a worked example as of its chosen date. Opening records leave current-period income, expenses, and loan activity unchanged. Retrying setup creates no duplicate defaults or opening records.

## 5. Core accounts and transactions

**Status** Implemented. The Supabase migration is applied. End-of-day balances, opening-balance corrections, concurrent debits, and workspace isolation passed verification.

**Objective**  
Support daily recordkeeping and reliable correction of the resulting financial records.

**Dependencies**  
Milestones 2–4 and the approved historical transaction, correction, and deletion rules.

**Main tasks**

- Build account list and detail, management of names and types, opening balance entry, deactivation, current balances, and account history. Keep deactivated accounts' financial history accessible.
- Build management of income and expense categories and entry and detail screens for income, expenses, and internal transfers.
- Accept valid historical transaction dates. Apply the approved date rules in server-side validation and reconcile dated entries with opening positions and affected periods.
- Record transfers as one linked operation across source and destination. Validate amounts and ownership on the server or in the database and use the shared balance logic.
- Implement permitted edits, corrections, and deletions atomically. Verify that changed amounts, dates, categories, or accounts propagate to affected totals and related records.

**Completion criteria**  
Users can manage accounts and categories and create or correct core transactions, including those with valid historical dates. A transfer changes both balances without affecting income or expense totals. Tests cover permitted and rejected dates, traceability from opening balances, rejected writes leaving all affected records intact, and corrections reconciling linked records and totals.

## 6. Entrusted money

**Status** Implemented. The Supabase migration is applied. Verification covered opening arrangements, new receipts, linked transfers, settlements and returns, backdated corrections, concurrent writes, and workspace isolation.

**Objective**  
Track each entrusted arrangement and account movement accurately.

**Dependencies**  
Milestones 4 and 5 and the approved withdrawal and return rules.

**Main tasks**

- Build arrangement lists and details with the owner, associated account, initial and remaining amounts, dates, notes, status, and full movement history.
- Support initial receipts, additional receipts, and partial withdrawals and returns using the approved movement rules.
- Apply receipts, returns, and permitted corrections to the account and liability together. Carry existing opening arrangements into the same history and balance logic.

**Completion criteria**  
A user can trace an entrusted balance from opening position or receipt through subsequent movements. Tests verify that receipts increase the account balance and liability by equal amounts and returns reduce both by equal amounts. Both leave personal income and expenses unchanged. Approved corrections reconcile the account, liability, and movement history.

## 7. Receivables and payables

**Status** Implemented. The Supabase migration is applied. Verification covered both origination and repayment directions, opening corrections, backdated changes, concurrent writes, workspace isolation, and preservation of existing hosted data.

**Objective**  
Track money lent and borrowed in two distinct sections, with accurate outstanding amounts.

**Dependencies**  
Milestones 4 and 5. The entrusted-money model from milestone 6 supplies cases for verifying record independence.

**Main tasks**

- Build lists and details for receivables and payables. Show the person, original principal, dates, repaid amount, remaining amount, optional expected repayment date and notes, and repayment history.
- Record lending and borrowing and their partial and full principal repayments. Carry forward existing opening obligations from setup.
- Apply principal movements and allowed corrections to related accounts and obligation balances atomically. Keep each arrangement independent, including when the same person also has entrusted money.

**Completion criteria**  
Partial and full repayments reconcile both account and outstanding principal balances in each direction. Tests verify that lending and repayment of borrowed principal are excluded from expenses, borrowing and repayment of lent principal are excluded from income, and obligations for the same person remain independent.

## 8. Budgets, savings goals, and allocations

**Status** Implemented. The Supabase migration is applied. Verification covered independent budget limits, expense corrections across reporting months, opening reservations, dated savings movements, concurrent writes, and workspace isolation.

**Objective**  
Provide spending limits and earmarks while preserving the actual cash balances.

**Dependencies**  
Milestones 4 and 5 and the approved budget usage and allocation rules.

**Main tasks**

- Build monthly overall budgets and category limits, actual spending, amount remaining, usage indicators, and budget adjustments.
- Build goals with target amount, current allocation, optional target date, progress, and status. Support allocation, adjustment, and release, including existing opening allocations.
- Use shared transaction classification and reporting periods for budget usage and shared financial definitions for how allocations affect available personal funds.

**Completion criteria**  
Users can manage budgets and goals and trace actual spending to relevant expenses. Tests confirm that budget changes create no financial transactions, allocations and releases leave account balances, total financial assets, and the net position unchanged, and releases do not count as income.

## 9. Dashboard and financial reports

**Status** Implemented. Reports use dated closing balances and the same financial position and budget calculations as the dashboard. See the README for verification commands.

**Objective**  
Present one consistent view of the user's financial position, activity, and budget performance.

**Dependencies**  
Milestones 5–8 and approved financial definitions and reporting periods.

**Main tasks**

- Display Total Account Balances, Receivables, Total Financial Assets, Net Personal Financial Position, and Available Personal Funds as distinct metrics on the dashboard and in the personal financial position report. Show entrusted money, outstanding payables, and reserved amounts as labeled components where applicable.
- Show monthly income and expenses, budget usage and remaining amount, recent transactions, and an add-transaction action on the dashboard. Build reports for income and expenses, category spending, monthly comparisons, account balance history, entrusted balances, outstanding receivables and debts, and budget performance.
- Reuse the same calculations, labels, and formatting for the dashboard and reports. Verify the Milestone 2 worked examples in both views, including before and after a correction.

**Completion criteria**  
All five metrics are separately labeled and agree for the same workspace and reporting date. Tests confirm that receivables contribute to assets and are excluded from available funds, entrusted money and payables reduce total assets to the net position, and allocations affect only the approved measures of availability. Opening records and internal transfers reconcile with the shared calculations.

## 10. Transaction search, filtering, and change history

**Objective**  
Make transactions easy to find and ensure users can trace corrections through the approved history.

**Dependencies**  
Milestone 5 for transaction data and milestones 6–8 for linked movements. Any separate change history depends on its approval in milestone 2.

**Main tasks**

- Implement search and combinable filters for date or date range, amount, account, transaction type, category, and description where applicable.
- Show active filters, clear results and no-results feedback, and preserve filter state when returning from details.
- Verify that account, obligation, and repayment histories reflect permitted corrections. If a separate edit or deletion history is approved for v1, implement the approved view using the agreed fields and retention rules.

**Completion criteria**  
Each PRD filter works alone and in combination, with results limited to the signed-in user. Opening and correcting a record produces consistent transaction and related movement histories. Any separately approved history can be reconciled to the affected records.

## 11. Data export and restore

**Objective**  
Let users take a complete JSON export and restore valid financial data safely.

**Dependencies**  
Milestones 3–10 and approval of restore behavior.

**Main tasks**

- Define the structured JSON format, including version information, the workspace opening date, opening positions, and record relationships needed to reconstruct the workspace.
- Export only the signed-in user's records. Use Zod to validate the incoming JSON structure and values. Verify relationships and ownership against the authenticated workspace and follow the approved restore behavior before writing.
- Show the user what the restore will do before confirmation. Apply the restore atomically and guard against duplicate or repeated imports.
- Test a complete export-and-restore round trip, malformed and incomplete files, conflicting records, interrupted writes, and retry behavior.

**Completion criteria**  
A round trip restores the expected balances, open obligations, and reports. Invalid or unauthorized input and failed restores leave existing data intact. Repeating an import never creates accidental duplicates.

## 12. UI refinement, testing, security review, and deployment

**Objective**  
Verify the complete v1 workflow and release it on Vercel.

**Dependencies**  
Milestones 1–11 and access to the approved Supabase, Google OAuth, and Vercel configurations.

**Main tasks**

- Check Arabic RTL, English numerals, Gregorian dates, OMR formatting, accessibility, both themes, and all feedback states on Android-sized, tablet, and desktop screens.
- Run lint, build, and the financial, integration, and isolation tests. Reconcile opening balances, transfers, entrusted movements, repayment, allocations, edits, deletions, budgets, reports, and restore using worked examples.
- Review RLS and ownership across tables and relationships, privileged operations, reporting queries, export, and restore. Verify environment settings and production OAuth redirects. Apply approved migrations to the intended environment.
- Deploy to Vercel and verify the deployed Google sign-in, setup, transaction, report, and export workflows with test data.

**Completion criteria**  
Lint, build, and the agreed tests pass. The production smoke test passes and no unresolved issue blocks financial integrity, data isolation, or a required v1 workflow. Report the checks run and any remaining limitations.
