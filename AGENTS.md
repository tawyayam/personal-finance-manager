<!-- BEGIN:nextjs-agent-rules -->

## This is NOT the Next.js you know

This version has breaking changes — APIs, conventions, and file structure may all differ from your training data. Read the relevant guide in `node_modules/next/dist/docs/` (resolved from this file's directory; in monorepos the `next` package may not be visible from the repo root) before writing any code. Heed deprecation notices.

This block is written and re-added by `next dev` — verify at `node_modules/next/dist/server/lib/generate-agent-files.js`. Removing it from a diff only re-creates the uncommitted change; committing it with your work keeps the tree clean.

<!-- END:nextjs-agent-rules -->

# AGENTS.md

## 1. Project Overview

Personal Finance Manager is a multi-user application. Each user has a private financial workspace. Accounts, categories, and financial records belong to that workspace. Users can access only their own data. Data sharing and collaboration are outside the product scope.

Its purpose is to help the user manage personal accounts, income, expenses, transfers, entrusted money, debts, loans, budgets, and savings allocations.

The product must prioritize financial accuracy, simplicity, maintainability, and a clear user experience.

Read `docs/PRD.md` and `docs/DESIGN.md` before implementing features. The PRD is the source of truth for product requirements. The design document defines how those requirements are presented in the interface.

## 2. Core Engineering Principles

- Write clean, readable, maintainable, and well-structured code.
- Prioritize correctness over implementation speed.
- Keep solutions simple. Avoid unnecessary abstractions and overengineering.
- Use clear, descriptive names for variables, functions, components, and files.
- Keep components focused and reasonably small.
- Separate UI components, business logic, data access, and validation.
- Avoid duplicated logic.
- Do not introduce dependencies without a clear reason.
- Do not implement features outside the approved scope without asking first.
- Never silently change established product requirements or financial rules.

## 3. Technology Stack

Use the existing project setup and the following technologies:

- Next.js App Router
- React
- TypeScript
- Zod for runtime validation
- Tailwind CSS
- Supabase PostgreSQL
- Supabase Auth with Google OAuth as the only authentication method in v1
- Vercel for deployment
- Lucide React for icons
- pnpm as the package manager

Do not replace the existing stack or introduce alternative frameworks without explicit approval.

Use the existing import alias `@/*`.

## 4. Code Organization

- Organize application code by feature when appropriate.
- Keep shared UI components separate from feature-specific components.
- Keep business logic outside presentation components.
- Separate database operations from UI code.
- Keep validation schemas reusable.
- Use Zod to validate form inputs, Server Action and API inputs, financial operation payloads, and JSON import and restore data at runtime. Validate incoming data on the server before processing it, even when a form also validates it in the browser.
- Enforce database constraints, authorization checks, and Supabase Row Level Security (RLS) independently of Zod validation.
- Avoid excessively large files.
- Avoid creating folders or abstraction layers that do not provide real organizational value.

Suggested organizational direction:

- `src/app/`: Routes and layouts.
- `src/components/ui/`: Reusable UI primitives.
- `src/components/shared/`: Shared application components.
- `src/features/`: Feature-specific components and logic.
- `src/lib/`: Shared utilities and integrations.
- `src/types/`: Shared TypeScript types.

This is a guideline, not a requirement to create every folder immediately. Introduce structure as the application grows.

## 5. TypeScript Standards

- Use strict TypeScript practices.
- Avoid `any`; use proper types or `unknown` when appropriate.
- Avoid unnecessary type assertions.
- Define reusable types for important domain entities.
- Keep database types consistent with the actual database schema.
- Handle nullable and optional values explicitly.

## 6. Financial Logic — Critical Rules

Financial calculations must be accurate and centralized.

- Never calculate important financial balances independently in multiple UI components.
- Transfers between the user's own accounts are not income or expenses.
- Entrusted money is a liability, not personal income.
- Returning entrusted money is not a personal expense.
- Lending money creates a receivable, not an ordinary expense.
- Loan principal repayments received are not income.
- Borrowing creates a liability, not income.
- Repaying borrowed principal is not an ordinary expense.
- Savings allocations do not reduce actual account balances.
- Releasing a savings allocation does not count as income.
- Money owed to the user is not available cash.
- Keep entrusted money, receivables, and debts independent. Never offset a debt against entrusted money held for the same person.
- Opening balances and opening financial records establish the starting position and do not count as current-period activity.
- Avoid double-counting any financial movement.
- All balances must be traceable to opening balances and recorded financial activity.
- Apply edits, corrections, and permitted deletions atomically across related records so balances, budget totals, and reports reconcile. Keep both sides of an internal transfer linked as one operation.

Implement financial rules in reusable business logic on the server or in the database. Reuse the same calculation definitions across the dashboard and reports.

OMR is the only currency in v1. Use an exact monetary representation throughout storage, validation, calculations, and reporting. The PRD prefers integer baisa. A PostgreSQL numeric type is also suitable if the application preserves exact values when reading, writing, and calculating with them. Define consistent conversion and formatting rules during database design.

## 7. Database and Security

- Use Supabase as the backend.
- Support Google sign-in and registration through Supabase Auth in v1. Protect private routes with secure session management and support sign-out.
- Associate every user-owned database record with exactly one authenticated user. Derive ownership from the authenticated identity and enforce matching ownership across related records.
- Enable Row Level Security (RLS) on every user-owned table, including profiles, default records created per user, and records that support financial operations. Enforce ownership for every allowed operation and deny access by default.
- Prevent anonymous and cross-user access through all paths that read or write private data, including reports, export, and restore. Validate ownership of referenced records even when the caller supplies their identifiers.
- Never expose Supabase service-role credentials in client-side code.
- Validate and authorize all sensitive operations on the server or in the database.
- Do not trust client-submitted account balances or calculated financial totals.
- Use appropriate database constraints and transactions for related financial operations.
- Handle database errors explicitly.
- Do not store secrets in source files or documentation.
- Never disable security policies just to make an operation work.

## 8. UI and Design Standards

- Follow `docs/DESIGN.md`.
- Build mobile-first, responsive interfaces.
- Make the interface Arabic-first and fully RTL. Use English numerals (0–9) and Gregorian dates.
- Use IBM Plex Sans Arabic as the primary font.
- Use Lucide React for icons.
- Do not draw custom icons unless an appropriate Lucide icon does not exist.
- Use reusable design tokens and consistent UI components.
- Avoid unnecessary gradients, glow effects, glassmorphism, excessive animations, and oversized cards.
- Prioritize readability and clear financial information.

## 9. Testing and Quality Assurance

- Write tests for important financial calculations and business rules.
- Test transfers, partial repayments, entrusted money, and opening balances.
- Test transaction editing and correction scenarios.
- Verify isolation using two distinct authenticated users and an unauthenticated session. Cover reads, writes, related record references, reports, and data export and restore as each becomes available.
- Handle invalid input and database failures.
- Run available checks after meaningful changes:
  - `pnpm lint`
  - `pnpm build`
  - Relevant tests
- Fix errors introduced by your changes.
- Never claim that a feature is tested unless the relevant tests were actually executed.

## 10. Development Workflow

Work incrementally, following `docs/tasks.md`.

Review and approve the financial model and database design before writing migrations. Record unresolved product and accounting decisions and get approval before implementing the affected behavior.

For each milestone:

1. Inspect the relevant existing code and documentation.
2. Understand the requirements before making changes.
3. Identify important implementation decisions.
4. Implement only the approved milestone scope.
5. Test the changes.
6. Report completed work, files changed, tests executed, and any remaining issues.

Do not implement the entire application in one step.

Do not rewrite working code unnecessarily.

Do not perform broad refactoring unrelated to the current milestone.

If a requirement is ambiguous or a decision could affect financial correctness, security, or data integrity, stop and ask for clarification rather than guessing.

## 11. Communication and Reporting

At the end of each milestone, provide:

- What was implemented.
- Important architectural or technical decisions.
- Files and database changes made.
- Commands and tests executed, including their results.
- Manual setup or external actions still required from the user.
- Known limitations or unresolved issues.

Keep reports concise, specific, and honest.
