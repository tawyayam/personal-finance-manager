# Personal Finance Manager Design

[PRD.md](PRD.md) defines the product requirements. This document specifies the v1 interface for a private financial workspace. The Tasketeh dashboard is a loose reference for spacing and hierarchy. Use an original layout tailored to Arabic financial workflows.

## Product design principles

- Make the financial position easy to read. Give each financial metric and its breakdown an explicit label so users can distinguish account balances, overall financial position, and funds available to spend.
- Make daily entry fast. Keep adding a transaction within easy reach and show the fields relevant to the selected transaction type.
- Make financial records traceable. Let users move from a summary to its underlying account, transaction, or obligation history where applicable. Show the account and linked record when a movement affects both.
- Preserve context during corrections. State which records a change affects when the effect is known. Keep form values after a failed save and show the outcome after a successful save.

## Visual direction and themes

Use neutral backgrounds, solid surfaces, subtle borders, and one primary accent. Reserve stronger color for primary actions and meaningful states. Use headings, spacing, and dividers to organize related information. Reserve cards for grouped metrics or content with a distinct purpose. Avoid gradients, glow, glass effects, oversized cards, and decorative animation.

Use shared semantic tokens for backgrounds, surfaces, dividers, text, focus, actions, and feedback. Use the same roles in both themes.

| Role | Light theme | Dark theme |
| --- | --- | --- |
| Page and surface | Off-white canvas and white surfaces | Deep slate canvas and lighter slate surfaces |
| Text | Dark slate primary text and muted slate secondary text | Off-white primary text and light slate secondary text |
| Primary action and focus | Deep teal action fill and a distinct, visible focus outline | Light teal accent with dark text on filled actions and a distinct, visible focus outline |
| Feedback | Green for success, amber for warnings, and red for errors or destructive actions | Lighter versions of the same semantic colors with independently checked contrast |

Use solid section backgrounds and borders to show hierarchy in dark mode. Follow the system color preference. Check forms, dialogs, charts, and all interactive states in both themes. Pair feedback colors with an Arabic label, an icon, or both.

Start with a shared 4 px spacing scale. Use about 16 px for mobile page gutters, 24 px between related sections, and 32 px where a wider layout needs more separation. Use modest corner radii and consistent control sizing. Use Lucide React for icons. Draw a custom icon only when Lucide has no suitable icon.

## Arabic typography and RTL

- Use IBM Plex Sans Arabic throughout. Start with 16 px body text and a line height around 1.5–1.6. Use medium weight for labels and semibold for headings and key figures. Let Arabic labels wrap when space is limited.
- Set the document language to Arabic and the base direction to RTL. Use logical alignment and spacing so sections, reading order, and focus order follow the same direction.
- Mirror directional navigation icons such as back arrows. Keep non-directional symbols such as search and add in their conventional orientation.
- Use English numerals (0–9), Gregorian dates, and OMR throughout. Use one shared formatter for amounts, with consistent three-decimal OMR formatting and signs. Keep dates, signed amounts, and Latin account names readable inside Arabic text with bidirectional isolation.
- Align amounts consistently in lists and tables. Keep the sign and digits together and make the currency explicit in the amount or column heading. Use approved values from shared financial calculations.

## Responsive layout and navigation

- Start with a single-column layout sized for Android phones. Use full-width forms and transaction rows that wrap secondary information. Test at 360 and 412 CSS px, at tablet and desktop widths, and with enlarged text. Keep the page free of horizontal overflow.
- Provide four destinations in a persistent bottom navigation bar. In RTL reading order from the right, use the dashboard (الرئيسية), transactions (المعاملات), accounts (الحسابات), and more (المزيد). Keep the transaction creation action prominent on the dashboard and transaction list.
- Under More, group entrusted money (الأمانات), money owed to the user (مبالغ مستحقة لك), money the user owes (مبالغ عليك), budgets (الميزانيات), savings and allocations (الادخار والمخصصات), reports (التقارير), categories (التصنيفات), and data tools (البيانات). Put sign-out in the workspace menu.
- On wider screens, move the same destinations into a right-hand sidebar. Use the available width for grouped summaries, tables, and paired sections. Keep consistent labels and active states across screen sizes.
- Show a clear page title and a predictable return path from details. Preserve the current filters and list position when returning from a transaction detail. Keep fixed navigation and actions clear of focused controls, the last row, and the on-screen keyboard.

## Screen organization

| Screen | Main content and actions |
| --- | --- |
| Sign-in | An Arabic sign-in page with one Google action for registration and returning users. Show actionable sign-in or session-expiry feedback when applicable. |
| Initial setup | Let each user choose a workspace opening date. Group the two default accounts (Bank Nizwa and Bank Muscat), additional accounts, opening balances, existing entrusted money, receivables, debts, and initial allocations. Explain that these establish the starting position as of the chosen date. Keep default categories manageable after setup. |
| Dashboard | Financial position, monthly activity and budget usage, recent transactions, and a primary add-transaction action. Follow the hierarchy below. |
| Accounts | List accounts with type, current balance, and status. Account details show opening balance, creation date, and transaction history. Provide actions to add, edit, deactivate, and transfer between the user's accounts. Keep historical entries visible for inactive accounts. |
| Transactions | Show recent activity with search and filters for date or range, amount, account, type, category, and description where applicable. Open a detail view with the recorded fields, related records, and allowed corrections or deletion. |
| Entrusted money | List arrangements by owner, remaining balance, and status. Details show the associated account, initial amount, receipt date, optional notes, and the full history of additional receipts, withdrawals, and returns. |
| Receivables and payables | Give each direction its own destination. Show the person, original amount and date, repaid and remaining amounts, optional due date and notes, and repayment history. Provide partial and full repayment actions. |
| Budgets | Start with the selected Gregorian month, then show the overall limit and category limits with actual spending, amount remaining, and usage. Provide budget creation and adjustments. |
| Savings and allocations | Show goals, current allocated amount, progress against target, optional target dates, and status. Provide allocation, adjustment, and release actions with clear language about how the funds are reserved. |
| Reports | Use the financial metrics below in the personal financial position report. Also group income and expenses, category spending, monthly comparisons, account balance history, entrusted money, outstanding receivables and debts, and budget performance. Show the relevant reporting date or period and give tabular or textual access to values presented in charts. |
| Categories | List income and expense categories with their type. Provide actions to add, edit, and manage categories. |
| Data tools | Provide separate actions for JSON export and restore. For restore, show the validation result and explain the approved effect on existing records before asking the user to confirm. Report completed restores and failed restores clearly. |

## Dashboard hierarchy

1. **Header and primary action.** Show the dashboard title and an add-transaction action. Label the month wherever monthly figures appear.
2. **Financial position.** Give Available Personal Funds the most prominence and display Net Personal Financial Position separately. Use clearly labeled rows to show how account balances and receivables make up Total Financial Assets and how entrusted money and payables contribute to liabilities. Show reserved amounts in a separate breakdown.
3. **Monthly activity.** Show income, expenses, budget usage, and the remaining amount for the applicable month. When there is no budget, show a setup action in its place.
4. **Recent transactions.** Show a compact chronological list and an action to open the full transaction list. Identify transfers, changes to obligations, and allocations by transaction type.

## Financial metrics

Use these definitions and labels in both the dashboard and the personal financial position report. They give specific names to the PRD's general references to personal funds and financial position. Show the components under their relevant totals so users can see how each amount contributes.

| Metric | Arabic label | Definition |
| --- | --- | --- |
| Total Account Balances | إجمالي أرصدة الحسابات | Sum of balances across the user's financial accounts. |
| Receivables | المبالغ المستحقة لك | Outstanding money others owe the user. Included in Total Financial Assets and excluded from Available Personal Funds. |
| Total Financial Assets | إجمالي الأصول المالية | Total Account Balances plus outstanding Receivables. |
| Net Personal Financial Position | صافي المركز المالي الشخصي | Total Financial Assets minus financial liabilities, including outstanding entrusted money and payables. |
| Available Personal Funds | الأموال الشخصية المتاحة | Liquid personal funds available for use after applying the approved exclusions and allocations. The precise calculation is pending Milestone 2. |

Receiving entrusted money or borrowed proceeds increases account balances and liabilities by equal amounts. Both receipts leave personal income and the net personal financial position unchanged. Allocations and releases leave account balances, total financial assets, and the net personal financial position unchanged. Count each component once in each total.

Milestone 2 must settle the [remaining questions about Available Personal Funds](tasks.md#available-personal-funds) before the metric is implemented.

## Forms, lists, and dialogs

### Forms

- Put the transaction type first. Present shared fields for amount, date, description, and optional notes, with category and account fields as applicable. Transfers show source and destination accounts together. Obligation movements and releases identify their linked financial record.
- Use visible Arabic labels and group fields by task. Use a decimal-friendly keyboard for OMR amounts and an accessible Gregorian date control. Label required and optional fields and place validation beside the affected inputs.
- Let users enter historical transaction dates that meet the approved transaction rules. If a date is outside the permitted range, explain the applicable rule next to the date field.
- Make financial writes explicit with a save action. While saving, show progress and prevent repeat submission. If validation fails, keep user-entered values and focus the first affected field or a linked error summary for multiple errors.

### Lists, tables, and filters

- On mobile, show one row per transaction with the date, description or type, and signed or labeled amount. Show the account or category as supporting text where applicable. Open details for notes and linked movements.
- On wide screens, use semantic tables where column comparisons help. Keep amounts aligned, use meaningful headers, and let long text wrap. Use the same date, amount, type, and status patterns in both layouts.
- Keep search and filters visible or easy to reopen. Show which filters are active and provide a clear reset. Keep search results distinct from the empty state for a workspace with no transactions.

### Dialogs

- Use dedicated screens for detailed entry and multi-step tasks such as setup or restore. Use short dialogs for focused confirmations.
- State the affected record and describe the approved consequences before confirming a financial deletion or restore. Use explicit action labels and a visible cancel option.
- Move focus into the dialog when it opens, contain keyboard focus, support Escape to close when dismissal is safe, and return focus to the trigger.

## Loading, empty, error, and success states

| State | Behavior |
| --- | --- |
| Loading | Keep navigation available. Reserve space for summaries and list rows. Label loading when needed and avoid displaying placeholder balances as real zeros. |
| Empty | Explain what is missing and offer the relevant next action, such as adding a transaction or setting a budget. With active filters, explain that no records match and offer to clear filters. |
| Error | State what failed in Arabic and what the user can do next. Keep entered values and filters when retry is possible. For a failed write, show its status where the action was taken. If the session has expired, give the user a clear path to sign in. |
| Success | Acknowledge the completed action and show the updated record or totals. Keep consequential results, such as a completed restore, visible on the relevant screen. |

## Accessibility and reusable components

- Use at least 44 × 44 CSS px touch targets with space between adjacent controls. Keep visible keyboard focus, logical tab order, and clear accessible names for icon-only actions. Include a heading structure and landmarks.
- Target at least 4.5:1 contrast for normal text and 3:1 for large text and meaningful control indicators. Use text and values alongside status colors, chart series, and progress bars. Check with keyboard, Android TalkBack, zoom, and reduced motion.
- Announce relevant submission and filter-result updates to assistive technology. Make all important actions available without hover or gestures.
- Reuse page headers, navigation, buttons, labeled fields, amount and date controls, transaction rows, tables, filters, confirmations, status messages, and financial amount displays. Share typography, spacing, and interaction states across them.
