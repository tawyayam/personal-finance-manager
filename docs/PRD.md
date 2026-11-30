# Personal Finance Manager
## Product Requirements Document (PRD)

**Version:** 1.0  
**Status:** Approved Product Requirements — Pending Technical Planning  
**Project Type:** Personal Finance Management Web Application  
**Initial Currency:** Omani Rial (OMR)  
**Workspace Opening Date:** Configurable per workspace during initial setup

---

## 1. Product Overview

Personal Finance Manager is a private financial management application designed to help individuals organize and monitor their personal finances.

The application provides tools to manage financial accounts, income, expenses, internal transfers, entrusted money, loans, debts, budgets, savings goals, and financial allocations.

Its primary purpose is to give each user a clear and accurate understanding of their financial position and spending.

The application should be simple enough for consistent daily use while maintaining reliable financial calculations and well-organized records.

It is not intended to be a commercial accounting system, banking platform, or collaborative financial management tool.

## 2. Product Goals

The application aims to:

1. Provide a clear overview of the user's financial position.
2. Track money across multiple financial accounts.
3. Record and categorize income and expenses.
4. Distinguish personal money from entrusted money and financial obligations.
5. Track money lent to others and money borrowed from others.
6. Manage monthly budgets and savings allocations.
7. Provide useful financial reports and transaction history.
8. Maintain accurate and traceable financial records.
9. Allow users to export and restore their financial data.

## 3. Target Users and Access Model

### 3.1 Multi-user Support

The application supports multiple independent users.

Each user has a separate private financial workspace.

- Users can sign up using Google.
- Users can access only their own financial records.
- Users cannot view, modify, or access another user's data.
- There is no data sharing or collaboration between users.
- Each user's accounts, categories, budgets, transactions, and financial records are independent.

Strict data isolation is a core product and security requirement.

### 3.2 Authentication

Google OAuth is the only supported authentication method in v1.

The application must support:

- Google sign-in.
- New user registration through Google.
- Secure session management.
- Sign-out.

Email/password authentication and other authentication methods are outside the initial scope.

## 4. Platform and General Settings

| Requirement | Decision |
|---|---|
| Application type | Responsive web application |
| Development approach | Mobile-first |
| Primary interface language | Arabic |
| Layout direction | RTL |
| Numerals | English numerals (0–9) |
| Calendar | Gregorian |
| Currency | Omani Rial (OMR) only |
| Authentication | Google OAuth |
| Backend | Supabase |
| Offline support | Not required in v1 |

The application must work comfortably on Android phones and desktop browsers.

## 5. Initial Setup and Opening Balances

Each new user should go through a simple initial setup process.

### 5.1 Preconfigured Financial Accounts

Provide the following default accounts:

- Bank Nizwa.
- Bank Muscat.

These accounts should be created for each user independently.

The user enters the opening balance of each account manually.

Users can also create additional accounts, such as:

- Cash.
- Other bank accounts.
- E-wallets.
- Other financial accounts.

Account names and types must be manageable by the user.

### 5.2 Opening Financial Records

The application must support manually entering existing financial positions without requiring historical transaction imports.

The initial setup should support:

- Opening balances for financial accounts.
- Existing entrusted money.
- Existing money owed to the user.
- Existing debts owed by the user.
- Initial savings allocations and reserved amounts.

These records establish the starting financial position. They must not be treated as new income, expenses, loans, or other current-period transactions.

The application must not require users to recreate historical financial activity.

### 5.3 Default Categories

Provide useful default income and expense categories.

Users must be able to add, edit, and manage their categories.

Default categories should be created independently for each user.

## 6. Core Features

### 6.1 Dashboard

The dashboard provides a concise overview of the user's financial position.

It should display:

- Total balances across financial accounts.
- Personal funds.
- Available personal funds.
- Money owed to the user.
- Money owed by the user.
- Total entrusted money.
- Monthly income.
- Monthly expenses.
- Monthly budget usage and remaining amount.
- Recent transactions.
- A quick action to add a transaction.

Financial figures must be clearly distinguished.

In particular, total account balances must not be presented as equivalent to personally available money.

The financial calculation rules must distinguish between:

- Cash and account balances.
- Receivables.
- Liabilities.
- Entrusted money.
- Savings allocations.
- Unallocated personal funds.

The exact formulas must be consistent across the dashboard and reports.

### 6.2 Financial Accounts

Users can:

- View all financial accounts.
- Add new accounts.
- Edit account details.
- Deactivate accounts.
- View current balances.
- View account transaction history.
- Enter opening balances.
- Transfer money between their own accounts.

Each account should contain:

- Account name.
- Account type.
- Opening balance.
- Current balance.
- Creation date.
- Active or inactive status.

Account balances must be calculated consistently from opening balances and recorded financial activity.

Deactivating an account must not delete its historical financial records.

### 6.3 Transactions

The application must support the following transaction types:

**Regular transactions**
- Income.
- Expense.
- Internal account transfer.

**Financial obligations and receivables**
- Receiving entrusted money.
- Returning entrusted money.
- Lending money.
- Receiving loan repayments.
- Borrowing money.
- Repaying borrowed money.

**Financial allocations**
- Allocating money to a purpose.
- Releasing a previous allocation.

Relevant transaction fields include:

- Amount.
- Date.
- Transaction type.
- Account or accounts involved.
- Category, when applicable.
- Description.
- Optional notes.

Users must be able to:

- Create transactions.
- View transaction details.
- Edit transactions.
- Correct mistakes.
- Delete transactions when appropriate.

Any edit or deletion must update all affected balances, records, and reports consistently.

### 6.4 Entrusted Money

The application must provide a dedicated section for managing money entrusted to the user by other people.

Each entrusted-money record should include:

- Owner's name.
- Initial amount.
- Date received.
- Associated financial account.
- Additional amounts received.
- Withdrawals or amounts returned.
- Remaining balance.
- Status.
- Optional notes.
- Complete movement history.

The user must be able to manage partial withdrawals and returns.

Entrusted money is not personal income. It represents an obligation to another person.

### 6.5 Loans and Debts

Provide two separate sections.

#### A. Money Owed to the User

Each record should include:

- Borrower's name.
- Original amount.
- Date lent.
- Amount repaid.
- Remaining amount.
- Optional expected repayment date.
- Optional notes.
- Repayment history.

Support partial and full repayments.

#### B. Money the User Owes

Each record should include:

- Creditor's name.
- Original amount.
- Date borrowed.
- Amount repaid.
- Remaining amount.
- Optional expected repayment date.
- Optional notes.
- Repayment history.

Support partial and full repayments.

The application must keep entrusted money and loans as separate financial records.

It must never automatically offset a person's debt against their entrusted money, even when both records belong to the same person.

### 6.6 Monthly Budgets

Users can create and manage monthly budgets.

The budgeting system should support:

- An overall monthly spending limit.
- Individual category spending limits.
- Actual spending per category.
- Remaining budget.
- Budget usage indicators.
- Budget adjustments.

The application should distinguish between budget limits and actual financial transactions.

Creating or changing a budget must not create financial transactions.

### 6.7 Savings Goals and Financial Allocations

Users can organize their money around savings goals and specific purposes.

Examples include:

- Emergency savings.
- Education fees.
- Personal savings goals.
- Other reserved amounts.

Savings goals may include:

- Goal name.
- Target amount.
- Current allocated or saved amount.
- Optional target date.
- Progress indicator.
- Status.

The application must distinguish between savings allocations and actual expenses.

Allocating money does not remove it from the user's bank or cash account.

Releasing an allocation must not be recorded as income.

The system must avoid counting the same money twice when calculating personal funds and allocations.

### 6.8 Reports

Provide useful, understandable financial reports, including:

- Income and expense summaries.
- Spending by category.
- Monthly comparisons.
- Account balance history.
- Entrusted-money balances.
- Outstanding receivables.
- Outstanding debts.
- Personal financial position.
- Budget performance.

Reports must use the same underlying financial calculations as the dashboard.

### 6.9 Transaction Search and Filtering

Users must be able to search and filter transactions by:

- Date or date range.
- Amount.
- Account.
- Transaction type.
- Category.
- Description, where applicable.

The interface should make it easy to locate previous transactions.

## 7. Essential Financial Rules

Financial correctness is a critical product requirement.

The following rules must be respected throughout the application.

### 7.1 Internal Transfers

Transfers between accounts owned by the same user:

- Decrease the source account balance.
- Increase the destination account balance.
- Do not count as income.
- Do not count as expenses.

Both sides of a transfer must remain linked as one financial operation.

### 7.2 Entrusted Money

Receiving entrusted money:

- Increases the associated account balance.
- Creates or increases an equal liability.
- Does not count as personal income.

Returning entrusted money:

- Decreases the associated account balance.
- Reduces the corresponding liability.
- Does not count as a personal expense.

### 7.3 Lending and Receivables

Lending money:

- Decreases the associated account balance.
- Creates a receivable.
- Does not count as an ordinary expense.

Receiving repayment of loan principal:

- Increases the associated account balance.
- Reduces the receivable.
- Does not count as income.

### 7.4 Borrowing and Debts

Borrowing money:

- Increases the associated account balance.
- Creates a liability.
- Does not count as income.

Repaying borrowed principal:

- Decreases the associated account balance.
- Reduces the liability.
- Does not count as an ordinary expense.

### 7.5 Savings Allocations

Allocating money:

- Does not change the actual account balance.
- Does not count as an expense.
- Changes how the user's personal funds are classified.

Releasing an allocation:

- Does not change the actual account balance.
- Does not count as income.

### 7.6 Financial Calculations

The application must distinguish clearly between:

- Total account balances.
- Personal financial assets.
- Outstanding receivables.
- Financial liabilities.
- Entrusted money.
- Allocated funds.
- Available personal funds.

Money owed to the user must not be treated as available cash.

The same financial amount must never be counted more than once.

All important financial calculations must be centralized and consistently reused.

## 8. Financial Data Accuracy and Integrity

- Every financial balance must be traceable to its opening balance and recorded financial activity.
- Financial operations involving multiple related records must remain consistent.
- Editing or deleting a transaction must correctly update all related records.
- Partial repayments must update outstanding balances accurately.
- Invalid financial operations must be rejected.
- The application must prevent negative or inconsistent balances where the relevant business rules prohibit them.
- Monetary calculations must avoid floating-point precision errors.
- Use an exact monetary representation, preferably integer baisa for OMR, with consistent conversion and formatting rules.

The implementation must prioritize data integrity over convenience.

## 9. Data Management and Security

### 9.1 Data Isolation

Every user's financial records must be private and isolated.

All user-owned database records must be associated with the authenticated user.

Supabase Row Level Security must enforce access restrictions.

A user must never be able to access another user's records by manipulating client requests or identifiers.

### 9.2 Data Storage

Financial records must be stored in the database.

Do not hardcode opening balances, account balances, or financial records in application code.

The frontend must not be the source of truth for financial calculations.

Sensitive operations and financial validations must be performed securely on the server or through appropriate database operations.

### 9.3 Export and Restoration

The application must provide:

**Data Export**
- Allow users to export their financial data.
- Use a structured JSON format.
- Include all relevant records needed to reconstruct the user's financial position.
- Ensure exported data is understandable and complete.

**Data Restoration**
- Allow users to restore previously exported data.
- Validate the imported file before applying changes.
- Prevent incomplete or invalid data from corrupting existing records.
- Clearly warn users before replacing or modifying existing data.
- Prevent accidental duplicate imports.

Manual export and restoration are sufficient for v1.

A dedicated automated backup system is not required in the initial release.

## 10. Core Data Requirements

This section defines the main data entities and their responsibilities at the product level. It does not prescribe the final database schema or implementation details.

The technical database design will be documented separately in `docs/DATABASE_DESIGN.md`.

### 10.1 User Profiles
- Each authenticated user has an independent profile.
- Each user's financial data belongs exclusively to that user.
- User records must be isolated from all other users.

### 10.2 Financial Accounts
- Store each user's financial accounts.
- Support predefined accounts such as Bank Nizwa and Bank Muscat.
- Support user-created accounts.
- Store account names, types, opening balances, and status.
- Maintain a traceable account balance history through financial records.

### 10.3 Categories
- Store income and expense categories.
- Support default categories and user-created categories.
- Allow users to manage their own categories independently.

### 10.4 Financial Transactions
- Store all financial movements and their relevant details.
- Support income, expenses, internal transfers, entrusted-money movements, loan movements, debt repayments, and allocation-related movements where applicable.
- Preserve transaction dates, amounts, descriptions, and account references.
- Maintain relationships between related financial movements, especially internal transfers and repayments.
- Support corrections and edits without compromising financial consistency.

### 10.5 Entrusted Money Records
- Store each entrusted-money arrangement separately.
- Maintain the owner's information, original amount, remaining amount, and status.
- Track additional deposits, withdrawals, and returns.
- Preserve the history of movements associated with each arrangement.

### 10.6 Receivables and Payables
- Store money owed to the user separately from money the user owes.
- Maintain the original amount, outstanding amount, relevant person, dates, and repayment history.
- Support partial and full repayments.
- Keep these records independent from entrusted-money records.

### 10.7 Budgets
- Store monthly overall budgets and category-level limits.
- Associate budgets with their relevant user and period.
- Track actual spending against budget limits.

### 10.8 Savings Goals and Allocations
- Store savings goals and their target amounts.
- Track amounts allocated to specific purposes.
- Preserve the distinction between actual account balances and allocated personal funds.
- Allow allocations to be created, adjusted, and released without recording ordinary income or expenses.

### 10.9 Data Ownership and Relationships
- Every user-owned financial record must belong to exactly one authenticated user.
- Related records must maintain consistent ownership.
- A user must not be able to reference or modify another user's financial records.
- Financial movements must remain linked to their relevant accounts and financial arrangements.
- Deleting or modifying a record must not silently break related financial records or historical balances.

### 10.10 Data Integrity Requirements
- Opening balances must be distinguishable from subsequent financial transactions.
- Financial records must preserve the history required to explain account balances and outstanding obligations.
- Related financial operations must be handled consistently.
- Monetary values must use an exact representation suitable for OMR.
- The database must enforce appropriate constraints to prevent invalid financial records.
- The final database design must support reliable calculations, reporting, and data restoration.

The final tables, columns, relationships, indexes, constraints, and Row Level Security policies will be defined in the separate database design document.

## 11. Design and User Experience

The interface must be:

- Modern and clean.
- Arabic-first and fully RTL.
- Mobile-first and responsive.
- Easy to navigate.
- Clear when presenting financial figures.
- Consistent across all application sections.

The design direction should use the provided Tasketeh dashboard image as visual inspiration only.

It should emphasize:

- Spacious layouts.
- Clear navigation.
- Balanced use of light and dark surfaces.
- Restrained accent colors.
- Well-organized financial information.
- Reusable UI components.

Typography:
- IBM Plex Sans Arabic.

Icons:
- Lucide React.
- Custom icons should only be created when no suitable Lucide icon exists.

Avoid unnecessary visual effects, excessive cards, decorative complexity, and animations that do not improve usability.

Detailed visual specifications will be maintained separately in `docs/DESIGN.md`.

## 12. MVP Scope

### 12.1 Core MVP — Required

The first release must include:

1. Google authentication.
2. Independent user workspaces and strict data isolation.
3. Initial setup and opening balances.
4. Preconfigured financial accounts.
5. Editable default categories.
6. Dashboard.
7. Account management.
8. Income and expense transactions.
9. Internal account transfers.
10. Entrusted-money management.
11. Loans and debts management.
12. Monthly budgets.
13. Savings goals and allocations.
14. Basic financial reports.
15. Transaction search and filtering.
16. Transaction editing and correction.
17. Data export and restoration.

### 12.2 Later Enhancements — Not Required for v1

- Multiple currencies.
- Offline functionality and synchronization.
- Direct bank integrations.
- Shared accounts or collaborative workspaces.
- Native Android or iOS applications.
- Advanced financial forecasting.
- Automated reminders and notifications.
- Advanced analytics.

## 13. Out of Scope

The application is not intended to provide:

- Banking services.
- Direct bank account connectivity.
- Investment management.
- Complex commercial accounting.
- Tax management.
- Multi-currency accounting in v1.
- Financial services for multiple people within one shared workspace.

## 14. Success Criteria

The initial release is successful when users can:

1. Sign in using Google.
2. Create and manage their own private financial workspace.
3. Enter opening balances without importing historical transactions.
4. Manage multiple financial accounts.
5. Record income, expenses, and internal transfers correctly.
6. Track entrusted money independently.
7. Track money lent and borrowed, including partial repayments.
8. Manage monthly budgets and savings allocations.
9. Understand the difference between account balances and available personal funds.
10. Review accurate financial reports.
11. Correct transactions without corrupting financial records.
12. Export and restore their financial data.
13. Use the application comfortably on mobile and desktop devices.

---

## 15. Product Guiding Principle

The application must remain simple enough for regular personal use while maintaining strong financial accuracy, data integrity, security, and maintainability.

**The goal is not to build the largest financial management system. The goal is to build the simplest reliable system that solves the user's actual financial management needs.**