# PROJECT_CONTEXT.md

## 1. Project Overview

## Project Name

Personal Cashflow Manager

## Product Positioning

This project is a lightweight personal cash flow management application.

The product is **not** a budgeting application and **not** a traditional expense tracking application.

The core purpose is:

> Help users understand future cash availability, determine how much money can currently be deployed into investments, and understand when invested or reserved funds must become liquid again.

The application manages future cash events instead of recording every historical transaction.

---

# 2. Core Product Philosophy

## 2.1 Future-oriented cash management

The primary question the application answers:

- How much cash will I have on every future date?
- What money is truly available for investment?
- What future dates require liquidity?
- If I invest money today, when and how much cash must return?

The main object of analysis is:

```
Current Cash
+
Future Cash Flow Events
=
Future Cash Forecast
```

---

## 2.2 Not a budgeting application

The application does NOT focus on:

- Monthly spending limits
- Category budgets
- Expense classification
- Consumption analysis

The user does not need to record:

- Coffee
- Transportation
- Meals
- Small daily expenses

Small missing cash expenses can be handled through balance adjustment.

---

## 2.3 Not a bookkeeping application

The user mainly inputs:

- Expected salary
- Credit card payment amount
- Fixed payments
- Investment deployment
- Investment return dates
- Other income events

The system focuses on planning and forecasting.

---

# 3. Frozen Requirements

The following requirements are considered fixed for v1.

---

# 3.1 Cash Flow Event Model

Everything that changes cash balance must eventually become a:

```
CashFlowEvent
```

Examples:

- Salary
- Credit card repayment
- Housing fund withdrawal
- Bonus
- Investment return
- Fixed payment

---

## Event lifecycle

Every uncertain event follows:

```
Estimated
    ↓
Confirmed
    ↓
Settled
```

Meaning:

### Estimated

Future prediction.

Example:

```
September salary
Expected:
+25,000
```

---

### Confirmed

Amount is known but cash has not moved yet.

Example:

```
Credit card statement generated:

Payment:
-8,732
```

---

### Settled

Actual cash movement happened.

Example:

```
Salary actually received:

+24,532
```

Settled does not mean deleted. A settled event is historical evidence that the
cash movement occurred. It remains searchable in the timeline, can be edited
to correct its name, date, or actual amount, and keeps every previous snapshot
in revision history.

Settling an event posts its actual amount to the `cash` account exactly once:

- Positive actual amounts increase current cash.
- Negative actual amounts, including credit card repayments, decrease current
  cash.
- Editing a settled actual amount posts only the difference.
- Reverting Settled to Confirmed reverses the posted amount; settling again
  posts the new actual amount.

Posting metadata is persisted separately from event revisions so the behavior
remains idempotent across app restarts. A pre-v4 settled event without posting
metadata is not applied automatically because the user may already have
reconciled the cash balance manually. The timeline exposes an explicit
one-time "Apply to current cash" action for such events.

Editing an event changes the amount at its current lifecycle layer only:

- Estimated edits change the expected amount.
- Confirmed edits change the confirmed amount and preserve the estimate.
- Settled edits change the actual amount and preserve both estimate and
  confirmation.

---

## Amount priority

The effective amount of an event:

```
actual_amount
    >
confirmed_amount
    >
expected_amount
```

The system must preserve all values.

Do not overwrite historical estimates.

---

# 3.2 Credit Card Management

Credit cards have two important dates:

```
Statement Date
Payment Date
```

They represent different concepts.

Example:

```
Statement Date:
2026-08-18

Payment Date:
2026-09-05
```

Before statement:

```
09-05
Credit Card Payment
-8000
Estimated
```

On statement date:

User confirms:

```
Actual bill:
8732.62
```

Update:

```
09-05
Credit Card Payment
-8732.62
Confirmed
```

On payment date:

User confirms actual deduction.

---

# 3.3 Income Management

The system supports multiple income sources.

Examples:

- Salary
- Housing fund withdrawal
- Annual bonus
- Project bonus
- Other recurring income
- One-time income

Each income source supports:

- Expected amount
- Date
- Recurrence
- Optional tax calculation
- Optional insurance deduction

Recurring income sources can be edited. An edit takes effect from the chosen
effective date (the UI uses today):

- Past events are preserved.
- Confirmed and settled events are preserved even if they occur later.
- Only estimated events on or after the effective date are regenerated.
- Replaced event snapshots remain available in revision history.

---

# 3.4 Salary Calculation

Salary supports two modes.

## Net Mode

User directly enters expected received amount.

Example:

```
Expected salary received:

25000
```

No tax calculation.

---

## Gross Mode

User enters pre-tax income.

Example:

```
Gross salary:

30000
```

System calculates:

```
Gross Income
    ↓
Social Insurance
    ↓
Housing Fund
    ↓
Tax
    ↓
Expected Net Income
```

The result is still only Estimated.

Actual salary must be confirmed when received.

---

# 3.5 Tax and Social Insurance

Tax calculation is separated from cash flow calculation.

Architecture:

```
Income Engine

    ↓

Tax Engine

    ↓

Net Income

    ↓

CashFlowEvent
```

The CashFlow Engine should not know tax rules.

---

## Tax rules

Tax rules must be:

- Versioned
- Region specific
- Year specific

Example:

```
China Individual Income Tax
2026 Version
```

Historical events must keep the original calculation context.

---

## Social Insurance

Five insurance and housing fund are configured separately.

They require:

- Contribution base
- Employee contribution rate

Important:

```
Salary != Insurance Base
```

The system must not assume insurance base equals salary.

---

# 3.6 Investment Management

Investment is not treated as normal spending.

Investment has:

- Principal
- Investment date
- Optional expected return amount
- Optional expected return date

The expected return amount and date must either both be present or both be
absent.

An investment without a return plan represents a long-term holding. It:

- Generates only the settled principal outflow
- Does not generate a fictional future inflow
- Does not create a return reminder
- Does not contribute an assumed return to the cash forecast

The user can add a return plan later. The application does not track market
value because it is a cash planning tool rather than an investment portfolio
tracker.

Example:

```
Investment:

Principal:
30000

Date:
2026-08-17

Expected return:
30600

Expected return date:
2026-10-15
```

Generated events:

```
2026-08-17
-30000
Settled


2026-10-15
+30600
Estimated
```

---

## Investment return handling

The system must NOT automatically assume return happened.

When expected return date arrives:

User chooses:

- Fully received
- Partially received
- Delayed
- Updated amount/date

Example:

Expected:

```
30600
```

Actual:

```
20000
```

Result:

```
10/15
+20000
Settled


10/30
+10600
Estimated
```

---

# 3.7 Reminder System

Reminder and CashFlowEvent are separate concepts.

Example:

Credit card:

```
Reminder:
2026-08-18
Confirm statement amount


CashFlowEvent:
2026-09-05
Payment
```

Reminder means:

"User needs to take action."

CashFlowEvent means:

"Cash changes."

For an ordinary estimated event, the effective date creates an action reminder
to confirm whether it occurred, settle it, or delay it. A confirmed event keeps
a settlement reminder until it is settled. The application must never confirm
or settle an event automatically.

Credit cards use separate actions:

- Card setup stores the recurring statement day and payment day.
- Adding a card automatically schedules the next statement instance.
- Cash-flow analysis materializes every missing monthly statement instance whose
  payment date falls inside the forecast horizon. This keeps the 90-day chart
  complete after an earlier statement is settled and repairs legacy cards that
  only have a saved configuration or historical event.
- The statement date reminds the user to confirm the bill amount.
- The payment date reminds the user to confirm the actual deduction.

Monthly materialization is idempotent. Existing estimated, confirmed, and
settled instances are preserved and never overwritten; only a missing event ID
is created from the card's current default estimate.

The card setup form must not ask for a redundant "current statement date".

Credit card settings can be edited. An edit replaces only upcoming estimated
statement instances whose statement reminder has not become due. Confirmed,
settled, and already-due statement instances are preserved.

The credit-card settings UI distinguishes two operations:

- Editing card settings changes the recurring dates and default estimate for
  future statements only.
- Correcting the latest settled statement changes that instance's actual
  deducted amount and immediately posts only the difference to current cash.
  The correction form accepts a positive bill amount and stores it as a
  negative cash-flow amount.

---

# 4. Core Engines

---

# 4.1 CashFlow Engine

Input:

```
Current cash balance

+

Future CashFlowEvents
```

Output:

- Future cash timeline
- Daily balance
- Minimum future balance
- Minimum balance date

The engine should be deterministic.

The dashboard visualizes the forecast as a step chart because cash balance
changes at discrete event dates. It retains the current cash, deployable capital,
and minimum balance summary values.

The chart supports mouse hover, mouse drag, touch, and touch drag. The selected
daily point shows its exact date and projected balance. The horizontal axis
includes intermediate date ticks instead of only start and end dates. It also
shows required-return deadline markers and explains how much invested cash must
return within how many days when the analysis assumes all current cash is
deployed. Every unsettled cash event inside the chart horizon, including an
estimated credit-card payment, contributes to the line. Event dates have
inflow/outflow markers; the legend below the plot lists date, reason, lifecycle
status, and signed amount. Pointer/touch details list the events on the selected
date.

---

# 4.2 Recurrence Engine

Responsible for generating events from rules.

Examples:

```
Monthly salary

↓

Events:

2026-09-15
2026-10-15
2026-11-15
```

v1 supports:

- Once
- Monthly
- Yearly

---

# 4.3 Liquidity Engine

This is the core differentiating feature.

The engine answers:

> How much money can I deploy now, and when must it return?

Outputs:

- Deployable capital
- Liquidity deadlines
- Required return schedule

Example:

```
Investment today:

50000


Required liquidity:

Sep 25:
8000

Oct 05:
15000
```

---

# 5. Technical Architecture

## Technology Stack

Fixed:

```
Frontend:
Flutter

Language:
Dart

Database:
SQLite

Architecture:
Local-first
```

Target platforms:

```
Ubuntu
Android
iOS
```

---

# 5.1 Architecture Rules

The project follows:

```
Presentation
      ↓
Application
      ↓
Domain
      ↓
Data
```

---

## Domain Layer

Domain must NOT depend on:

- Flutter
- SQLite
- Platform APIs

Domain contains:

- CashFlowEngine
- LiquidityEngine
- RecurrenceEngine
- Income calculation
- Tax calculation models

---

# 5.2 Recommended Structure

```
lib/

 app/
    router.dart
    app.dart

 domain/
    models/
    engines/

 application/
    services/
    use_cases/

 data/
    database/
    repositories/

 presentation/
    dashboard/
    timeline/
    investments/
    settings/

 platform/
    notifications/

 test/
```

---

# 6. Database Principles

Use SQLite.

Do not store calculated results as primary data.

Store:

- Accounts
- Cash postings that connect settled events to account balance changes
- Rules
- Events
- Investments
- Tax Profiles
- Reminders

Generate:

- Forecast
- Liquidity analysis

dynamically.

---

# 7. Money Representation

Never use floating point numbers for money.

Wrong:

```
double amount = 123.45
```

Correct:

```
integer minor units

12345
=
123.45
```

---

# 8. Dependency Policy

Runtime dependencies must:

- Be free to obtain
- Be open source
- Allow commercial usage
- Allow closed-source paid applications

Preferred licenses:

- MIT
- BSD-2-Clause
- BSD-3-Clause
- Apache-2.0
- ISC
- Public Domain

Avoid runtime dependencies with:

- GPL
- AGPL
- SSPL
- Commercial-only license
- Non-commercial restriction
- Unknown license

Development tools are not restricted by this rule.

Every runtime dependency must be documented.

Maintain:

```
THIRD_PARTY_LICENSES.md
```

---

# 9. Development Rules for Codex

Codex must:

1. Keep the product small and focused.
2. Do not introduce budgeting features.
3. Do not introduce bookkeeping features.
4. Do not add unnecessary dependencies.
5. Do not put business logic inside Flutter widgets.
6. Do not use floating point for currency.
7. Do not automatically settle estimated events.
8. Do not automatically assume investment returns happened.
9. Preserve historical values.
10. Add tests for business logic changes.
11. Prefer simple architecture over premature abstraction.

Event status corrections move back exactly one lifecycle step:

```
Settled -> Confirmed -> Estimated
```

Corrections clear the current higher-priority amount while appending a new
revision. Previous confirmed and actual values remain available in event
history.

The cash event timeline defaults to one calendar month. It offers one month,
three months, six months, one year, and all-event ranges. Overdue unsettled
events remain visible regardless of the selected range. A finite range covers
the same period before and after today so recently settled events remain visible.
The timeline also has all, pending, and settled status filters.

In user-facing language:

- Confirmed means the amount is known but money has not moved yet.
- Settled means money has actually arrived or been deducted.
- A liquidity return means moving deployed/invested funds back into available
  cash before future obligations create a cash shortfall. It is a planning
  requirement, not an automatically recorded income event.

---

# 10. Current Development Priority

Order:

## Phase 1

Implement domain models:

- Money
- CashFlowEvent
- CashFlowRule
- CreditCard
- Income
- Investment
- Reminder

---

## Phase 2

Implement engines:

- CashFlow Engine
- Recurrence Engine
- Liquidity Engine

---

## Phase 3

Implement SQLite persistence.

---

## Phase 4

Implement Flutter UI:

Main screens:

```
Dashboard

Timeline

Investments

Settings
```

---

## Phase 5

Implement:

- Local notifications
- Tax calculation
- Five insurance calculation
- Platform testing

---

# 11. Product Definition

The final product is:

> A lightweight personal cash flow management application that allows users to record future income, credit card obligations, investments, and other important cash events. The system continuously forecasts future cash availability, calculates deployable capital, and informs users when invested money must become liquid again.

The application should remain a focused cash flow planning tool, not evolve into a general finance management platform.

---

# 12. Development History

## 2026-08-19 — Usability feedback implementation

Implemented the first hands-on testing feedback recorded in `test_node.md`:

- Investment return plans became optional; long-term holdings no longer create
  assumed return events.
- SQLite schema upgraded from v2 to v3. Existing investment return values are
  preserved while the return amount/date columns now support paired nulls.
- Event status correction was added with append-only revision history and
  restored action reminders.
- Manual and recurring cash events now maintain confirmation/settlement
  reminders. Credit card reminders transition from statement confirmation to
  payment settlement and are cleared when settled.
- Credit card setup no longer asks for a separate current statement date. The
  next statement instance is calculated from the recurring statement day.
- The timeline now defaults to one calendar month and offers broader range
  filters while keeping overdue unsettled events visible.
- The dashboard now includes a dependency-free cash-balance step chart and
  surfaces due or overdue reminders.
- The income form now labels net income as the expected take-home amount.

Verification coverage added for domain status correction, long-term
investments, SQLite migration/round-trip behavior, reminder transitions,
automatic next-statement scheduling, timeline filtering, correction UI, and
long-term investment entry.

## 2026-08-27 — Editable recurring settings and interactive forecast

Implemented the second hands-on testing feedback recorded in `test_node.md`:

- Periodic income and credit card settings now expose edit actions with
  prefilled forms.
- Editing periodic income rebuilds only future estimated occurrences from the
  edit date. Past, confirmed, and settled occurrences remain unchanged.
- Editing a credit card replaces only upcoming estimated statement instances
  that have not reached their statement reminder date.
- Replaced current event rows are removed from the active timeline while their
  append-only revision snapshots remain available for audit/history.
- The cash-balance chart now provides exact date and balance tooltips for mouse
  hover/drag and touch tap/drag.
- The chart now renders intermediate horizontal-axis date ticks and compact
  vertical-axis money labels for improved readability.

No new runtime dependency was added. Coverage includes service-level recurring
event rebuild rules plus widget interaction tests for both edit forms and both
pointer/touch chart selection.

## 2026-08-27 — Settled event corrections and visible return deadlines

Implemented the third hands-on testing feedback recorded in `test_node.md`:

- The timeline now explains the difference between confirmation and settlement.
- Finite timeline ranges cover dates before and after today, while overdue
  pending events still remain visible. A separate status filter supports all,
  pending, and settled views.
- Settled events remain visible and expose the same edit action as other events.
  Editing updates only the current lifecycle amount and appends a revision;
  earlier expected and confirmed amounts remain intact.
- The dashboard explains that a required return means moving deployed funds
  back to available cash, not recording an automatic income.
- The cash-balance chart shows required-return markers and a persistent summary
  of the next incremental amount, cumulative amount, deadline, and days
  remaining under the all-current-cash-deployed scenario. Its interactive
  tooltip also includes the next return requirement from the selected date.

No runtime dependency was added. Domain, service, and widget coverage verifies
settled-event correction history, recent settled-event visibility and editing,
status filtering, and return deadline presentation.

## 2026-08-27 — Settlement posts actual cash movement

Fixed settlement so event lifecycle state and current cash cannot diverge:

- SQLite schema upgraded from v3 to v4 with `cash_postings`, which records the
  amount from each settled event already applied to an account.
- Settling ordinary income/outflow and credit-card payment events now adds the
  signed actual amount to current cash exactly once.
- Investment principal deployment and received investment returns use the same
  posting mechanism.
- Editing a settled event applies only the actual-amount difference. Reverting
  it to Confirmed reverses the posting, and re-settling posts it again.
- Balance adjustment events are recorded as already posted so they are never
  double-counted. The v4 migration backfills these markers without changing the
  stored balance.
- Legacy settled events that were not automatically reflected by earlier
  versions show an explicit one-time "Apply to current cash" action in the
  timeline; this avoids unsafe automatic changes when a user may already have
  calibrated the balance manually.

No runtime dependency was added. Persistence, service, and widget tests cover
credit-card deductions, idempotency, legacy settlement repair, correction
differences, status reversal, investment movements, and migration behavior.

## 2026-08-27 — Credit-card corrections and chart event reasons

Clarified and completed two related cash-flow interactions:

- Exact regression coverage confirms that editing a posted settled event from
  the timeline already applies the actual-amount difference to current cash.
- Credit-card settings now label the default expected bill as future-only and
  provide a separate "Correct latest settled statement" action. A correction
  takes a positive deducted amount, stores the signed negative event amount,
  appends revision history, and synchronizes the cash difference.
- The forecast chart now receives the same unsettled events used by analysis.
  It draws a visible marker on every event date and renders a reason legend with
  the event date, name, lifecycle status, and signed amount.
- The interactive chart tooltip lists cash events on the selected date.
- Credit-card event names are localized as “<卡名> 还款”.

No runtime dependency was added. Service and widget tests prove that a future
estimated card payment reduces the forecast on its payment date, appears in the
chart reason legend, and that correcting a settled card payment changes current
cash by only the difference.

## 2026-08-27 — Monthly credit-card forecast materialization

Fixed a real local-data case where a card had a settled September 10 payment but
no October 10 estimate, so the forecast could not deduct the expected bill:

- The analysis service now expands each credit-card configuration month by
  month through the requested forecast horizon.
- Only missing estimated instances are created. Historical settled payments and
  any existing estimated or confirmed instances remain unchanged.
- Materialization is idempotent across refreshes, so it does not duplicate
  events or revision history.
- Existing databases self-heal when the dashboard next analyzes the future;
  no manual card recreation is required.
- Regression coverage reproduces a card with statement day 22, payment day 10,
  a settled September 10 event, and a ¥12,000 default estimate. It verifies that
  October 10 and November 10 estimates are created, October 10 reduces the
  forecast by ¥12,000, and the chart reason legend displays that event.

No runtime dependency or schema change was added.
