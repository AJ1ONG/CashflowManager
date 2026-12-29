# PROJECT_CONTEXT.md

## 2026-12-29 交接速读

两台设备共用 Git 历史。每次构建前先读本文件、仓库根目录的
`AGENTS.md` 和 `git log -10 --oneline`。接手时用 `git status -sb`
核对本地分支和未提交改动。第 12 节记录功能演进，部分早期规则已更新。

### 从哪里接手

- `lib/main.dart` 打开本机 SQLite。默认路径为
  `~/.local/share/cashflow_manager/cashflow.sqlite`，设置了
  `XDG_DATA_HOME` 时使用该目录下的 `cashflow_manager/cashflow.sqlite`。
  Git 只同步代码和文档。测试使用内存库或临时库，避免在真实库测试初始化。
- `lib/data/database/app_database.dart` 的当前版本为 v9。迁移前备份本机库。
  v9 保存定投自动执行开关和生成起始日期。旧版已确认但未结算的投资需手动核对，
  若余额已手动校准，先核对扣款是否已包含在余额内，避免重复扣款。
- `lib/application/cashflow_service.dart` 管理结算和现金入账。金额按分存储。
  定投确认直接结算，修正已入账金额只补差额。信用卡仍分出账和还款两步。
  修改定投金额时注意生效日当天、此前已结算记录和未来已确认记录的边界。
- `analyze` 会按传入的起始日期结算到期自动定投并写库。模拟未来日期用
  `analyzeRemainingFromBalance`，避免提前扣款。刷新或恢复前台会重读本地日期。
- `lib/domain/engines.dart` 按实际事件日期预测余额，定投预留按 7、14 或 30 天分组。
  `lib/presentation/cashflow_app.dart` 在图表提示中分别汇总当日投入和回流。
  普通现金事件最多展示前三笔和剩余数量，完整明细见时间线。

### 建议优先复核

1. `lib/domain/china_trading_calendar.dart` 仅内置 2025、2026 年休市日。
   2027 年按周一至周五估算，自动定投也使用该日历。建议先核对交易所休市公告，
   补齐日历和跨年测试。
2. 已开启自动执行的计划撤回一笔到期投资后，该笔会回到预计状态。
   建议验证再次进入概览时是否重新扣款，并与用户确认撤回后是否应跳过该期。

交接时 94 项测试全部通过，静态分析和格式检查均通过。
在仓库根目录执行以下检查。新设备首次运行先用 `flutter pub get` 安装依赖。

```sh
dart format --output=none --set-exit-if-changed lib test
flutter test --no-pub
flutter analyze --no-pub
git diff --check
```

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

Investment principal contributions are the deliberate exception: confirming
the actual investment amount and paying it are one action, so they move directly
from Estimated to Settled. Credit cards retain all three stages because a bill
can be confirmed before its later payment date.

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

When a card is first added after its statement date but before (or on) the
corresponding payment date, that already-issued statement is the current cycle:

- The setup form requires the current cycle's actual bill amount.
- The user must explicitly choose whether that bill has already been paid.
- If unpaid, the event is Confirmed on its payment date, affects the future
  forecast, and does not change current cash.
- If paid, the event is Settled and its actual negative amount is posted to
  current cash exactly once.
- Future cycles continue to use the separate default estimated bill amount.

Payment status is never inferred from the calendar. It is always confirmed by
the user.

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

Deleting a recurring income source stops later generation and removes only
Estimated occurrences on or after the deletion date. Past, Confirmed, and
Settled occurrences plus revision history remain available.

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
- Optional recurring-investment frequency and end date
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

An investment can instead be configured as a recurring investment plan:

- The user sets a per-period amount, first investment date, and daily, weekly,
  monthly, or yearly frequency.
- A daily plan can optionally run only on China A-share trading days. Trading
  days are Monday through Friday excluding national statutory holidays and
  exchange-announced closures. Published 2025 and 2026 exchange closure dates
  are bundled for offline use; years without a published exchange calendar use
  weekdays as an explicitly labeled forecast rather than claiming confirmed
  trading-day accuracy.
- An optional end date stops later occurrences; without one, the plan remains
  active.
- Each recurring plan selects a rolling cash-reserve window of one week, two
  weeks, or one month. Two weeks is the default for existing and new plans.
  The selected-date overview keeps enough current cash for every contribution
  inside the first window and groups later contribution liquidity needs by the
  same window instead of producing one return node per daily contribution.
- Each future occurrence starts as an Estimated negative `CashFlowEvent`, so it
  reduces the future forecast without changing current cash.
- Investment contributions do not use a separate Confirmed stage because the
  amount confirmation and payment happen together. One manual “confirm
  investment” action accepts the actual amount, moves the event directly from
  Estimated to Settled, and posts the negative amount to current cash.
- A plan can opt into due-date automatic completion. Contributions on or before
  the real analysis date move directly from Estimated to Settled at the planned
  amount and update current cash; future occurrences stay Estimated. A later
  actual-amount correction posts only the difference.
- Confirmed investment contributions created by an older app version are not
  silently posted during upgrade. They are labeled as legacy data requiring
  review; completing one explicitly settles and posts it, while reverting it
  returns it to Estimated.
- Missing occurrences are materialized idempotently through the requested
  forecast horizon, while confirmed and settled occurrences are preserved.
- A recurring investment plan can be edited with an explicit effective date.
  Estimated occurrences from that date are regenerated. When the amount is
  corrected retroactively, Settled occurrences through today update only their
  actual amount and their posting difference is applied to current cash.
  Legacy Confirmed occurrences through today update their confirmed amount but
  remain unposted until explicitly reviewed. Earlier occurrences and future
  legacy Confirmed or Settled occurrences remain unchanged; append-only
  revision history is retained.
- A recurring plan does not use one shared expected-return amount/date because
  each contribution can have a different holding and return timeline.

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
a settlement reminder until it is settled. Investment contributions use one
action that confirms the actual amount and settles it together. The application
must never settle an event automatically except when the user explicitly
enables due-date automatic completion for a recurring investment plan.

Credit cards use separate actions:

- Card setup stores the recurring statement day and payment day.
- Adding a card automatically schedules the next statement instance.
- Cash-flow analysis materializes every missing monthly statement instance whose
  payment date falls inside the forecast horizon. This keeps the 90-day chart
  complete after an earlier statement is settled and repairs legacy cards that
  only have a saved configuration or historical event.
- Materialization starts with the latest issued statement when its payment date
  has not passed. This repairs a missing current-cycle event such as an August
  22 statement payable on September 10 when analysis begins on August 27.
- The statement date reminds the user to confirm the bill amount.
- The payment date reminds the user to confirm the actual deduction.

Monthly materialization is idempotent. Existing estimated, confirmed, and
settled instances are preserved and never overwritten; only a missing event ID
is created from the card's current default estimate.

The card setup form must not ask for a redundant "current statement date".

Credit card settings can be edited. An edit replaces only upcoming estimated
statement instances whose statement reminder has not become due. Confirmed,
settled, and already-due statement instances are preserved.

Credit card settings can also be deleted. Deletion stops all later monthly
materialization and removes only Estimated instances whose statement date is
still in the future. The current already-issued statement, Confirmed and
Settled events, cash postings, and append-only revision history are preserved.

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
changes at discrete event dates. Its overview follows the point selected by
mouse or touch, so cash, liquidity, and minimum-balance values are recalculated
from that selected projected date and balance. Leaving the chart with a mouse
restores today's overview; a touch selection stays visible until another point
is selected.

The application does not cache “today” for its whole process lifetime. Pressing
the global refresh button and returning to the app from the background both
read the current local calendar date again. All date-sensitive pages, forecast
horizons, due reminders, and due-date automatic investments use that refreshed
date without requiring an application restart.

The overview distinguishes two investment amounts:

- “无需回流可投入资金” is the maximum that can remain deployed through the
  displayed forecast horizon without any planned return to cash.
- “预留后可投入资金” is current cash remaining after the selected date's
  rolling recurring-investment reserve and minimum cash floor. The detail shows
  the reserved amount, usable duration, next grouped deadline, and incremental
  amount that must return by that date.

The dashboard keeps only three top-level metrics: projected cash on the current
or selected date, no-return deployable capital, and temporary deployable capital
before the next node. Minimum projected balance is labeled directly on the
chart instead of repeated as a fourth metric. The metric grid adapts to one,
two, or three columns from the available width.

The chart supports mouse hover, mouse drag, touch, and touch drag. The selected
daily point shows its exact date and projected balance. The horizontal axis
includes intermediate date ticks instead of only start and end dates. It also
shows required-return deadline markers and explains how much invested cash must
return within how many days when the analysis assumes all cash remaining after
the current recurring-investment reserve is deployed. Every unsettled cash
event inside the chart horizon, including an
estimated credit-card payment, contributes to the line. Event dates have
inflow/outflow markers; the legend below the plot lists date, reason, lifecycle
status, and signed amount inside a collapsible “cash change nodes” area. There
is no separate recent-events copy on the dashboard; the full event list remains
on the timeline. Pointer/touch details list the events on the selected date.
Within that detail, investment cash flows are summarized separately: all
negative principal/contribution events become one “investment outflow total”
and all positive investment-return events become one “investment inflow total”.
Ordinary cash events such as salary and credit-card payments remain in a
separate section with their individual names and signed amounts.
Tooltip liquidity is recalculated as a new decision made on the selected
date: it assumes all projected cash available after that date's rolling reserve
is deployed, then uses only later cash events to find the next required return.
It must not reuse
the return schedule for an investment made today, because income received
between today and the selected date may also be redeployed.

The return plan below the chart uses that same current or selected-date
analysis. It displays every remaining liquidity node, highlights the next one,
and avoids repeating the same first-node amount as both incremental and
cumulative. The first node says how much cash must be prepared. Later nodes say
the cash requirement increases to the new total and separately show only that
node's increment. Chart tooltips show only the next actionable return amount.
If only one node exists, the UI states that explicitly.

Recurring-investment events remain daily/weekly/monthly/yearly cash changes in
the forecast and chart. Only liquidity planning is grouped: the first reserve
window is held in cash now, and later contribution requirements are combined at
the start of each plan-specific rolling reserve window. Unrelated events such
as credit-card payments keep their exact dates.

The dashboard action area is named “待处理事项”. It shows only reminders that
are due today or overdue and still point to an unresolved event. Orphaned and
settled reminder rows are discarded during reconciliation. Each visible item
provides an action to confirm the amount or settlement; after processing, its
reminder advances to the correct next date or disappears.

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

## Full data initialization

Settings provides an explicit full data initialization action for starting over
with an empty local database.

- It deletes accounts/current cash, recurring rules and income sources, credit
  cards, investments, events, reminders, cash postings, tax profiles, and all
  event revision history in one transaction.
- It preserves SQLite tables, indexes, migrations, and `user_version`; the app
  can be used immediately without recreating the database file.
- The operation is permanent and has no automatic backup or undo. The user must
  open a warning dialog and type `初始化` before the destructive action becomes
  available.
- Initialization is only user-triggered. Development, migrations, startup, and
  tests must never clear a real local database automatically.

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
7. Do not automatically settle estimated events unless the user explicitly
   enabled automatic completion for that recurring investment plan.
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

## 2026-08-27 — Full local data initialization

Added a safe way to restart with an empty local dataset:

- Settings now includes a clearly separated “Data initialization” action that
  describes the complete deletion scope and states that it cannot be undone.
- The final delete button remains disabled until the user types `初始化` in a
  second confirmation dialog.
- Repository cleanup removes all business rows, cash postings, reminders, and
  append-only event revisions in one transaction while preserving schema and
  database version.
- The screen refreshes immediately after completion and confirms success.
- Regression coverage verifies every business table is empty, schema version is
  retained, and the typed-confirmation guard works in the UI.

No runtime dependency or schema change was added. Implementation and tests do
not initialize the user's actual local database.

## 2026-08-28 — Current credit-card cycle at initial setup

Fixed initial card setup after the statement date so the already-issued bill is
not skipped:

- The domain now identifies the latest statement whose payment date is today or
  later, including cycles that cross a month boundary.
- Adding a card inside that window requires the actual current bill amount and
  an explicit paid/unpaid choice.
- An unpaid bill is stored as Confirmed and reduces the forecast on its payment
  date without changing current cash.
- A paid bill is stored as Settled and immediately posts the actual deduction to
  current cash exactly once.
- Forecast materialization also starts from this current cycle, so an existing
  card configuration missing its September 10 event self-heals on analysis.
- Later cycles remain Estimated using the card's default expected bill.

No runtime dependency or schema change was added. Domain, service, and widget
coverage verifies date boundaries, both payment choices, cash posting, current
cycle forecast repair, and the setup interaction.

## 2026-08-28 — Deletable recurring settings and date-sensitive overview

Completed the recurring-setting cleanup and clarified the dashboard's liquidity
language:

- Settings exposes confirmed deletion for periodic income and credit cards.
- Income deletion removes today's and later Estimated occurrences and stops
  generation while preserving past, Confirmed, Settled, and revision records.
- Credit-card deletion removes only unissued Estimated statements and stops
  generation while preserving the current issued bill, Confirmed, Settled,
  posting, and revision records.
- “可投入资金” is now “无需回流可投入资金”, meaning capital that can stay
  deployed through the forecast horizon without a return plan.
- A separate “下一节点前可投入资金” card shows all temporarily deployable cash,
  how long it may remain deployed, and the amount required back at the next
  deadline.
- Dashboard overview values recalculate from the chart point selected by mouse
  or touch.
- Chart details use the same selected-date deployment assumption as the
  overview. For example, selecting September 18 redeploys the salary already
  received by then, so an October 10 card payment can create a new return
  requirement even when today's original deployment schedule had no new node.

No runtime dependency or schema change was added. Service and widget regression
coverage protects deletion boundaries, selected-date liquidity calculations,
the revised wording, and pointer-driven overview updates. Development and tests
do not alter the user's actual local database.

## 2026-08-31 — Simplified dashboard and actionable reminders

Reduced repeated information and aligned every dashboard section to one date
context:

- The top overview now contains three adaptive metric cards. Minimum balance is
  labeled on the chart instead of repeated as another card.
- The redundant recent-cash-events section was removed. Cash event reasons stay
  available in chart tooltips and a compact expandable change-node list.
- The return-plan section follows the chart's selected date and lists every
  remaining node, with the first node highlighted and one-node plans explained
  explicitly.
- The chart tooltip no longer repeats its next return amount as “cumulative”.
  The first plan node shows required cash once; only later nodes distinguish the
  new total from that node's incremental increase.
- New balance calibration events are stored as “现金余额调整”. Existing
  `Balance adjustment` records are also presented with that Chinese name across
  the timeline, chart details, and editing flow without rewriting their history.
- “到期与逾期提醒” became “待处理事项”. Due items show their overdue age,
  current event status and amount, and provide direct confirmation actions.
- Reminder reconciliation removes orphaned rows and reminders for settled
  events. Confirming an overdue card statement advances its reminder to the
  payment date; settling removes it.
- The overview grid uses available-width breakpoints for one, two, or three
  columns, and narrow reminder actions stack vertically.

No runtime dependency or schema change was added. Service and widget tests cover
reminder reconciliation, direct overdue-card handling, complete return-plan
rendering, selected-date synchronization, collapsed event reasons, and adaptive
layout. The user's local database is never modified by development or tests.

## 2026-08-31 — Recurring investment plans

Added dollar-cost-averaging plans without changing the existing single
investment behavior:

- The investment form now switches between a single investment and a recurring
  plan. A recurring plan captures its per-period amount, first date, weekly,
  monthly, or yearly frequency, and an optional end date.
- Every scheduled contribution is an Estimated negative cash event. It appears
  in the cash forecast and liquidity calculations but does not reduce current
  cash until explicitly settled.
- Forecast analysis fills missing plan occurrences idempotently and preserves
  any existing confirmation, settlement, posting, reminder, and revision data.
- Investment cards identify recurring plans and show their amount, frequency,
  first date, and configured end date.
- SQLite schema v5 stores recurrence frequency and optional end date. Existing
  investments migrate as one-time investments without changing their amounts,
  dates, return plans, events, or current cash.

No runtime dependency was added. Domain, persistence, service, and widget tests
cover month-end scheduling, invalid shared returns, schema migration,
idempotent forecast generation, cash isolation, and form interaction. Neither
development nor tests modify the user's actual local database.

## 2026-08-31 — Daily and China trading-day investments

Extended recurring investments with exchange-aware daily scheduling:

- “Daily” is now available alongside weekly, monthly, and yearly frequencies.
- Daily plans expose a separate “China trading days only” option. It excludes
  weekends and official Shanghai Stock Exchange closure dates bundled for
  2025–2026.
- The UI states that years whose official exchange calendar has not yet been
  published fall back to Monday–Friday estimates. This keeps long-range cash
  forecasts usable without representing unannounced dates as authoritative.
- SQLite schema v6 adds the daily frequency and persisted trading-day flag by
  rebuilding the investment table safely. Existing v5 recurring plans migrate
  with trading-day filtering disabled.

No runtime dependency or network access was added. Domain, persistence,
service, and widget coverage verifies the 2026 Mid-Autumn closure, weekend
filtering, v5 migration, forecast cash isolation, and the scrollable setup
interaction. Development and tests do not modify the user's actual database.

## 2026-09-01 — Editable recurring investment plans

Recurring investment cards now expose a prefilled edit flow for the plan name,
per-period amount, first date, frequency, optional end date, and China
trading-day setting, including the cash-reserve period.

- Edits apply from today and rebuild only Estimated occurrences on or after
  today.
- Past occurrences and future Confirmed or Settled occurrences remain active
  and unchanged, including their cash postings and reminders.
- Replaced Estimated occurrences leave their append-only revisions intact.
- Newly generated occurrences use stable date-based IDs and preserve any
  already Confirmed or Settled occurrence that shares the same date.

No schema or runtime dependency change was required. Service and widget tests
cover amount/frequency changes, future regeneration, revision preservation,
settled cash isolation, confirmed-event preservation, form prefilling, and the
investment-card edit entry point. Tests do not modify the user's actual local
database.

## 2026-09-01 — Stoppable recurring investment plans

Recurring investment plans now have an explicit persisted running state and a
confirmed stop action on each active plan card.

- The optional-end-date copy now states that a plan continues until manually
  stopped when no end date is configured.
- Stopping removes only Estimated contribution events dated today or later.
  Past, Confirmed, and Settled events remain, together with cash postings,
  reminders for retained events, and append-only revision history.
- Stopped plans remain visible with an “已停止” label, while edit and stop
  actions are hidden.
- Forecast materialization ignores stopped plans, so extending or reopening a
  forecast cannot recreate their deleted future estimates.
- SQLite schema v7 persists the active state. Existing investments migrate as
  active, preserving their previous behavior.

No runtime dependency was added. Domain, persistence, service, and widget tests
cover stopped generation, v5-to-v7 migration defaults, round-trip persistence,
event-preservation boundaries, forecast idempotency, and the confirmation UI.
Development and tests do not modify the user's actual local database.

## 2026-09-03 — Chart legend and effective-dated investment corrections

Clarified the forecast chart and made recurring-investment reconciliation safe
when an institution applies a different amount than originally configured:

- The chart now includes an inline legend for the projected-balance line,
  grouped return markers, cash-event dots, and current pointer selection.
  Return markers are dashed and grid lines are quieter.
- Recurring plans originally offered opt-in due-date automatic confirmation;
  the 2026-09-04 investment lifecycle change below supersedes that behavior.
- Plan editing now requires an effective date. Estimated occurrences are
  rebuilt from that date without allowing the new schedule to regenerate into
  the earlier period.
- A backdated amount correction updates Confirmed amounts through today and
  corrects Settled actual amounts through today. Existing cash postings apply
  only the difference, keeping current cash accurate without double-counting.
- Future manually Confirmed/Settled occurrences are preserved.
- SQLite schema v9 persists automatic confirmation and the current plan
  generation boundary. Existing plans migrate with automatic confirmation off.

No runtime dependency was added. Domain, persistence, service, and widget tests
cover generation boundaries, due-date confirmation, future-estimate retention,
backdated Confirmed/Settled correction, cash-posting differences, migration,
form controls, and chart legend rendering. Development and tests do not modify
the user's actual local database.

## 2026-09-04 — One-step investment confirmation and payment

Aligned investment contributions with how fund purchases and recurring
investments actually move cash:

- A new investment contribution no longer stops at Confirmed. The single
  “confirm investment” action accepts the actual amount, settles the event, and
  deducts it from current cash exactly once.
- Opt-in automatic completion now settles every due contribution at its planned
  amount and updates current cash. Future occurrences remain Estimated.
- Correcting a completed investment changes current cash by only the difference.
  Reverting it returns directly to Estimated and reverses the posted amount.
- Credit cards retain separate statement confirmation and payment settlement
  because their statement and cash-deduction dates differ.
- Confirmed investment rows left by previous versions are not posted silently.
  The timeline and due reminders label them as legacy data requiring review;
  explicit completion posts them, while status correction returns them to
  Estimated.

No schema or runtime dependency was added. Service and widget coverage verifies
one-step manual completion, due-date automatic posting, legacy confirmation
safety, actual-amount entry, cash posting, and direct status reversal.

## 2026-09-01 — Recurring-investment cash reserve windows

Daily investing no longer makes the dashboard's next actionable return horizon
collapse to one day:

- Every recurring plan now selects a one-week, two-week, or one-month rolling
  cash-reserve period; two weeks is the default.
- The cash forecast still contains every individual contribution on its real
  date, preserving exact projected balances and chart reasons.
- The overview subtracts the first reserve window from temporary deployable
  cash and labels the result “预留后可投入资金”.
- Later contribution needs are grouped at the start of each following reserve
  window. Credit cards and other non-investment events remain ungrouped.
- Moving the chart pointer recalculates both the reserved amount and rolling
  windows from the selected date.
- SQLite schema v8 persists `reserve_days`; existing plans migrate to the
  two-week default without changing cash, events, status, or history.

No runtime dependency was added. Domain, persistence, service, and widget tests
cover supported windows, reserve aggregation, grouped return dates, exact daily
forecast balances, migration defaults, form persistence, and dashboard output.
Development and tests do not modify the user's actual local database.

## 2026-09-07 — Refresh updates the current date

Fixed the global refresh action so an application left open across midnight no
longer keeps using its startup date:

- The app shell now reads the current local calendar date through a refreshable
  clock instead of receiving one permanently calculated date.
- Pressing refresh updates every page's date context, the 90-day forecast
  horizon, due/overdue reminders, and due-date automatic investments.
- Returning to the app from the background performs the same date refresh.
- Tests use an injected clock to advance across midnight and verify that both
  the forecast end date and newly due reminders update without restarting.

No schema or dependency change was required.

## 2026-09-07 — Aggregated investment chart tooltips

Reduced repetition in the forecast chart's pointer and touch details:

- Investment principal and recurring-contribution outflows on the selected date
  are combined into one signed “投入合计” amount.
- Investment-return inflows on that date are combined separately into one
  signed “回流合计” amount.
- Non-investment cash events remain individually named under a separate
  “现金事件” heading, so salary, card payments, and other reasons stay visible.
- Accessibility semantics use the same grouping rather than reading every
  investment event name independently.

No forecast calculation, schema, or dependency changed. Domain coverage checks
investment event ownership, and widget coverage verifies mixed investment and
ordinary cash events on one date.
