# Index of the ten build plans

Written Mon 14 Dec 2026 about 03:00 local, from the ten plans in this folder, `COMMON.md`,
`KLAR-CAPABILITIES.md` ("the sheet"), `elm.json` and `ai/modules/` of `elm-klar-auto-b` at
`e2d7892`, and `LOG-B.md`. For the track B orchestrator. The per-app plans were not edited;
what each must change is listed in section 4 and under "Plan fixes" in section 8.

Three facts that are newer than the plans:

- Run B3 committed the old plan's "S3 detail + forms" for five apps while the plans were
  written: Ledger `f3bc9d6`, Helpdesk `e4c6159`, Fleet `9a40ae7`, People `559306d`,
  Tracker `e2d7892`. The plans call that work "S2b" (Fleet: "S3 (old plan)") and measured the
  apps before it landed. Elm grew to 4 670-6 077 lines per app (LOG-B), so every "State
  today" section of those five is out of date. Pulse's B3 lane is still uncommitted
  (`apps/pulse` is untracked and now also has `src/Main.elm` and `server/server_test.go`).
- The tree has 141 exposed non-icon modules, not the sheet's 138: `Klar.PinInput`,
  `Klar.Indicator` and `Klar.ShowMore` exist (`ai/modules/Klar.<Name>.md`). Section 3 of the
  sheet still says they do not.
- B3's lanes took 65-85 minutes and their Go test runs took 134-529 seconds with six lanes
  building. COMMON 2.2 plans for 20-60 seconds. Until each app's first slices (small seed
  built once per process, 1 000 hash rounds) land, a run is closer to 2 h 15 than 2 h.

Contents: 1 the ten apps; 2 coverage matrix; 3 sameness; 4 convention conflicts; 5 schedule;
6 library requests; 7 risks; 8 plan fixes per app.

---

## 1. The ten applications

**Ledger** (`ledger.md`, port 8801, Fjordvik Handel AS, theme slate). Accounting and
invoicing for one company. Signature: a reconciliation workbench where bank lines are
matched by KID in a batch and by one or two keys otherwise; voucher entry in a `DataGrid`
with paste and multi-currency amounts; the VAT return computed from journal lines; period
close with a second approver; statements that drill down to the voucher. Differs from the
other nine: the only app whose core invariant is arithmetic (every entry balances, every
report shows its check figure) and the only one with exact multi-currency `Money` work.

**Helpdesk** (`helpdesk.md`, 8802, Tindra AS, plum). Support desk. Signature: a keyboard
inbox on `WorkQueue`; SLA clocks in business hours that pause on "waiting on customer";
collision notices and server-side reply drafts; automations with a run log; saved views
with layout; in tier 2 a knowledge base and the simulated assistant (`AiReview`, `AiChat`).
Differs: the only conversation product (public replies and internal notes), the only app
with a per-record clock, and the only planned user of the two AI modules.

**Fleet** (`fleet.md`, 8803, Nordfrakt AS, teal). Dispatch and fleet. Signature: a stop
sequence editor (`Sortable` + `History`) that recomputes arrival, slack and load at once,
with an "optimise" proposal shown as a comparison; an exception queue with deadlines; a
phone-width run sheet with proof of delivery (`UploadQueue`); a shift schedule on `TimeGrid`
that refuses by the rest rule; a dispatch board whose limit is loading bays. Differs: the
only app with a planning engine and physical constraints, and the only one designed for a
phone-width role (the driver).

**People** (`people.md`, 8804, Nordvik Group AS, violet). HR system of record. Signature:
effective-dated job and pay records readable "as of" any date; leave as a ledger in
centidays with policies per country; approval chains with deputies; field-level access with
a preview of what each role sees; in tier 2 review cycles with calibration and a pay round.
Differs: the only app where time-travel over records and per-field visibility are the
product.

**Tracker** (`tracker.md`, 8805, Northwind Labs, plum in the plan). Projects and issues.
Signature: every action on a key and in the palette; per-project workflows with allowed
transitions; a board with WIP limits and an audited override; sprints with frozen
commitment and a report that does not change after close; per-field merge and undo.
Differs: the keyboard-first app; the only one with user-defined state machines and with
optimistic, mergeable edits.

**Pulse** (`pulse.md`, 8806, Brygga Commerce AS, graphite). Operations monitoring.
Signature: one time range in the address that every chart obeys; a log explorer over
1 000 000 rows (`ServerList.initScrolling`); alert rules evaluated in Go with a "would have
fired" preview; incidents whose timeline writes itself; on-call layers with escalation; a
public status page; a simulator with named fault scenarios. Differs: the only app whose
data is machine-generated telemetry and whose server simulates a system, and the densest
chart user.

**Campus** (`campus.md`, 8807, Fjordvik International School, plum in the plan). School
office. Signature: attendance registers and a weighted gradebook in `DataGrid` (keyboard
entry, paste a column); a timetable on `TimeGrid` by room, teacher and group that refuses
clashes and proposes free slots; enrolment with capacity, prerequisites and a waiting list;
term grades with approval and frozen report cards; a guardian portal. Differs: the only app
with an outside read-mostly role (guardian) and with spreadsheet-like entry as daily work.

**Console** (`console.md`, 8808, Fjordbase AS, indigo in the plan). SaaS admin console.
Signature: two sign-in scopes (staff and tenant members) with impersonation; custom roles
in a `PermissionMatrix` that the server enforces; flag targeting with `RuleBuilder`, sticky
percentage rollout and an explained evaluation; API keys that authenticate a real `/v1`
API with a request log; webhook deliveries with attempts and resend; subscription billing
with proration. Differs: the only multi-tenant app and the only developer-facing one
(`JsonViewer`, `CodeBlock`, secrets shown once).

**Northstar** (`calendar.md`, existing, port 8080, Fjordvik Handel AS in the plan, indigo in
the plan). Calendar and scheduling. Signature: `Klar.TimeGrid` in every span with drag,
resize and undo; recurring series with "this / this and following / all" and Go-Elm parity;
invitations as a life cycle; find-a-time across people, rooms and zones; a rooms board that
never double-books. Differs: the only app whose main screen is a time grid, the only one
with an existing frozen test contract, and the main showcase of `TimeGrid` and `Recurrence`.

**Harbor** (`harbor.md`, existing, port 8084, Harbor Supply AS, ocean). Order-to-cash and
supply for a distributor. Signature: document workspaces with a line grid (price list,
discount, VAT, margin, availability per line); a document chain from request to credit
note; stock as a ledger with batches; replenishment into purchases; receiving and picking
by line; three-way match; approval steps by rule. Differs: the only app on a command
protocol (lost-acknowledgement recovery, server drafts), the only one with two
organisations to prove isolation, and the widest document chain.

Names: three apps use "Fjordvik" (Ledger and Northstar the same company name with
different facts, Campus a school). Rename Northstar's seeded company (its seed is rewritten
in N7a, so the change is free) and keep Ledger's. Themes: section 4.1.

---

## 2. Coverage matrix

All 141 exposed non-icon modules of `elm.json` against the ten plans. Read from each plan's
section 8 table. `x` = used in a slice the plan must build; `o` = used only in an optional
slice (tail, tier 2 beyond the required ones, extension, stretch, depth); `M` = the main
showcase among the ten; `Mo` = the main showcase, but in an optional slice; `.` = not used.
The first twelve base modules are marked for all apps. Columns: led(ger), hel(pdesk),
fle(et), peo(ple), tra(cker), pul(se), cam(pus), con(sole), cal(endar), har(bor).

| Module | led | hel | fle | peo | tra | pul | cam | con | cal | har | Main showcase |
|---|---|---|---|---|---|---|---|---|---|---|---|
| Klar | x | x | x | x | x | x | x | x | x | x | all |
| Theme | x | x | x | x | x | x | x | M | x | x | console |
| Color | . | x | . | . | x | x | . | . | x | . | - |
| Settings | x | x | x | x | x | x | x | x | x | x | all |
| Locale | x | x | x | x | x | x | x | x | x | x | all |
| Layout | x | x | x | x | x | x | x | x | x | x | all |
| Card | x | x | x | x | x | x | x | x | x | x | all |
| Text | x | x | x | x | x | x | x | x | x | x | all |
| Icon | x | x | x | x | x | x | x | x | x | x | all |
| Button | x | x | x | x | x | x | x | x | x | x | all |
| Menu | x | x | x | x | x | x | x | x | x | x | - |
| Menubar | . | . | . | . | M | . | . | . | . | x | tracker |
| ButtonGroup | . | . | . | . | . | x | x | . | x | . | - |
| ToggleGroup | . | x | o | . | x | x | . | o | . | . | - |
| SplitButton | x | x | x | . | o | x | o | x | x | x | - |
| Link | x | x | x | x | x | x | x | x | x | x | - |
| Kbd | x | x | x | x | M | x | x | x | x | x | tracker |
| Badge | x | x | x | x | x | x | x | x | x | x | - |
| Tag | x | x | x | x | x | x | x | x | x | x | - |
| Alert | x | x | x | x | x | x | x | x | x | x | - |
| Spinner | . | . | . | . | x | . | x | . | x | x | - |
| Skeleton | x | x | x | . | x | x | x | x | x | x | - |
| Progress | x | x | M | x | x | x | x | x | x | x | fleet |
| EmptyState | x | x | x | x | x | x | x | x | x | x | - |
| ErrorState | x | x | x | . | x | x | x | x | x | x | - |
| NotificationCenter | x | x | x | x | x | x | x | x | x | x | - |
| Form | x | x | x | x | x | x | x | M | x | x | console |
| Form.Spec | x | x | x | x | x | x | x | M | x | x | console |
| Form.Layout | x | x | x | x | x | x | x | x | x | x | - |
| Form.Submission | x | x | x | x | x | x | x | x | x | x | - |
| Form.Check | x | x | x | x | x | x | x | x | x | x | - |
| Field | . | . | . | . | . | . | . | x | . | M | harbor |
| Validate | x | x | x | x | x | x | x | x | x | . | - |
| TextInput | x | x | x | x | x | x | x | x | x | x | - |
| TextArea | x | x | x | x | . | x | x | o | x | x | - |
| NumberInput | x | x | x | x | x | x | x | x | x | x | - |
| PasswordInput | x | x | x | x | x | x | x | x | x | x | - |
| SearchInput | . | x | . | x | x | x | x | . | x | x | - |
| TagInput | . | x | . | . | . | x | . | x | x | x | - |
| FileDrop | . | o | . | o | o | . | o | . | x | o | - |
| InlineEdit | x | x | . | o | M | x | x | . | . | . | tracker |
| Checkbox | x | x | x | x | . | x | x | x | x | x | - |
| CheckboxGroup | . | . | o | . | . | . | . | . | x | . | - |
| Radio | x | x | x | x | x | x | x | x | x | x | - |
| Switch | x | x | x | x | x | x | x | x | x | x | - |
| Slider | . | . | . | . | . | . | . | M | x | . | console |
| SegmentedControl | x | x | x | x | x | x | x | x | x | x | - |
| MaskedInput | M | . | x | x | . | . | x | x | . | x | ledger |
| Money | M | x | x | x | . | . | o | x | . | x | ledger |
| MoneyInput | M | x | x | x | . | . | o | x | . | x | ledger |
| QuantityInput | . | . | . | . | . | . | . | . | . | M | harbor |
| PinInput | . | . | . | . | . | . | . | Mo | . | . | console |
| Select | x | x | x | x | x | x | x | x | x | x | - |
| Ids | x | x | x | x | x | x | x | x | x | x | all |
| MultiSelect | x | x | x | . | x | x | . | x | x | x | - |
| Autocomplete | . | . | . | . | . | . | o | . | M | x | calendar |
| VirtualList | . | . | . | . | . | . | . | . | M | . | calendar |
| Picking | x | . | . | x | . | . | o | . | M | . | calendar |
| TreeSelect | x | o | . | x | . | . | o | . | M | x | calendar |
| Cascader | . | M | . | . | . | . | . | . | . | . | helpdesk |
| Transfer | . | x | x | . | x | o | M | . | . | x | campus |
| Date | x | x | x | x | x | x | x | x | x | x | - |
| DatePicker | x | x | x | x | x | o | x | x | x | x | - |
| DateRangePicker | x | x | x | x | x | o | x | x | x | x | - |
| TimePicker | . | o | x | . | . | o | . | . | M | . | calendar |
| DateTimePicker | . | x | . | . | . | x | o | . | M | x | calendar |
| Calendar | . | o | x | x | . | x | M | . | x | o | campus |
| TimeGrid | . | . | x | x | o | x | x | . | M | o | calendar |
| Recurrence | . | . | x | . | . | o | . | . | M | . | calendar |
| RecurrencePicker | . | . | x | . | . | o | . | . | M | . | calendar |
| Table | x | x | x | x | M | x | x | x | x | x | tracker |
| DataGrid | x | o | x | o | o | . | M | . | . | x | campus |
| Budget | . | . | . | . | . | . | . | . | . | . | - |
| Pagination | x | x | x | . | x | . | . | . | x | . | - |
| ListItem | M | x | x | x | x | x | x | x | x | x | ledger |
| Tree | x | o | . | M | . | x | . | x | . | x | people |
| CardList | . | . | . | x | x | x | x | x | . | x | - |
| WorkQueue | o | M | x | x | o | x | x | o | x | x | helpdesk |
| Overlay | x | x | x | x | x | x | x | x | x | x | - |
| Modal | x | x | x | x | x | x | x | x | x | x | - |
| ConfirmDialog | x | x | x | x | x | x | x | x | x | x | - |
| Drawer | x | x | x | x | x | x | x | x | x | x | - |
| Toast | x | x | x | x | x | x | x | x | x | x | - |
| Popover | x | x | x | x | x | x | x | . | x | x | - |
| Tooltip | x | x | x | x | x | x | x | x | x | x | - |
| ContextMenu | . | . | M | . | . | . | o | . | x | x | fleet |
| CommandPalette | x | x | x | x | M | x | x | x | x | x | tracker |
| ShortcutHelp | x | x | x | x | M | x | x | x | x | x | tracker |
| AppShell | x | x | x | x | x | x | x | x | x | x | - |
| SideNav | x | x | x | x | x | x | x | x | x | x | - |
| PageHeader | x | x | x | x | x | x | x | x | x | x | - |
| Breadcrumbs | x | x | x | x | x | x | x | x | x | x | - |
| Tabs | x | x | x | x | x | x | x | x | x | x | - |
| Stepper | x | . | x | x | o | x | x | o | o | M | harbor |
| Accordion | x | x | . | x | o | x | x | x | x | . | - |
| Toolbar | x | . | x | . | x | x | x | . | x | x | - |
| DescriptionList | x | x | x | x | x | x | x | x | x | x | - |
| Sortable | o | x | M | . | x | o | x | x | . | o | fleet |
| Splitter | M | x | x | x | x | x | x | x | . | x | ledger |
| Kanban | . | . | x | . | M | o | o | o | . | x | tracker |
| StatusPage | x | x | x | x | x | x | x | x | x | x | - |
| BulkBar | . | . | . | . | . | x | . | x | x | M | harbor |
| LeaveGuard | x | x | x | x | x | x | x | x | x | x | - |
| History | . | . | M | . | x | o | . | x | . | x | fleet |
| Markdown | . | M | . | o | x | x | o | o | x | x | helpdesk |
| MarkdownEditor | . | M | . | o | x | x | o | o | x | . | helpdesk |
| Diff | x | x | x | M | x | x | x | x | x | x | people |
| Compare | o | o | x | M | . | o | . | x | . | x | people |
| AuditLog | x | x | x | x | x | x | x | M | x | x | console |
| ConflictResolver | x | x | x | x | M | x | x | x | x | x | tracker |
| CodeBlock | . | . | . | . | . | o | . | M | . | . | console |
| CommentThread | . | . | o | x | M | o | . | o | . | o | tracker |
| PermissionMatrix | x | x | x | x | x | o | x | M | x | x | console |
| ApprovalFlow | x | o | . | x | . | o | . | . | x | M | harbor |
| Stat | x | x | x | x | x | x | x | x | x | x | - |
| Chart | x | x | x | x | x | M | x | x | x | x | pulse |
| Timeline | x | x | x | x | x | M | x | x | o | x | pulse |
| Avatar | x | x | x | x | x | x | x | x | x | x | - |
| Indicator | . | . | . | . | . | . | . | M | . | . | console |
| ShowMore | . | . | . | . | . | . | . | . | . | . | - |
| JsonViewer | . | . | . | x | x | x | . | M | . | x | console |
| Rule | x | x | x | x | x | M | x | x | x | x | pulse |
| RuleBuilder | o | x | . | o | . | x | . | M | . | o | console |
| FilterBar | x | x | x | x | M | x | x | x | x | x | tracker |
| SavedViews | x | M | x | x | x | x | x | x | x | x | helpdesk |
| ServerList | x | x | x | x | x | M | x | x | x | x | pulse |
| Remote | x | x | x | x | x | x | x | x | x | x | all |
| RemoteView | x | x | x | x | x | x | x | x | x | x | all |
| Search | x | . | x | x | x | x | x | x | x | . | - |
| Format | x | x | x | x | x | x | x | x | x | x | all |
| Shortcut | x | x | x | x | M | x | x | x | x | x | tracker |
| AiReview | . | Mo | . | . | . | . | . | . | . | o | helpdesk |
| AiChat | . | Mo | . | . | . | . | . | . | . | . | helpdesk |
| UploadQueue | x | o | M | o | o | . | . | . | . | x | fleet |
| Workflow | . | . | . | o | . | . | . | . | . | M | harbor |
| Workflow.Engine | . | . | . | Mo | . | . | . | . | . | . | people |
| Workflow.Codec | . | . | . | . | . | . | . | . | . | M | harbor |
| WorkflowNode | . | . | . | Mo | . | . | . | . | . | . | people |
| WorkflowBuilder | . | . | . | o | . | . | . | . | . | M | harbor |
| WorkflowRun | . | . | . | Mo | . | . | . | . | . | . | people |
| StateMachine | x | x | x | x | M | x | x | x | . | x | tracker |
| **Modules in must-do slices** | 93 | 95 | 99 | 92 | 93 | 96 | 92 | 94 | 103 | 108 | |
| **Only in optional slices** | 4 | 11 | 3 | 12 | 8 | 14 | 12 | 9 | 2 | 7 | |

Icon library modules (`Klar.Icon.*`, 16) are not in the matrix: every app looks names up in
`ai/icons.md`.

### 2.1 Modules no plan uses

| Module | What it is | Where it fits | Fallback |
|---|---|---|---|
| `Klar.Budget` | an editable budget sheet with calculated lines and an exact total | **Ledger, new tail slice "Budget per account"** placed first in the tail (before S25): one sheet per year, rows are income and cost accounts, and S19's profit and loss gains an "against budget" column. One lane-run. Second choice: People S22 (pay round sheet per department). | none: if neither is built, say in Ledger's README that `Budget` is not shown by any app |
| `Klar.ShowMore` | long content cut to a few lines with "Show more" | **Helpdesk S14** (long customer emails in the conversation) and **Tracker S13** (long comments). A few lines each, no new slice. Also Harbor order notes (H12). | `Text.truncated` |

### 2.2 Modules only an optional slice uses (they vanish if the slice is not reached)

| Module | Only in | Proposal |
|---|---|---|
| `AiReview`, `AiChat` | Helpdesk S35 and S39 (tier 2, places 11 and 15 of 17); `AiReview` also Harbor tail | Move S35 to directly after S30 in Helpdesk's tier 2 order, so it is the first depth slice. `AiChat` (S39) stays optional; if it is not built no app shows it, and INDEX says so. |
| `Workflow.Engine`, `WorkflowRun`, `WorkflowNode` | People S17 (tier 2; the first two "only if the spike passes") | Keep. Harbor's existing process editor already carries `Workflow`, `Workflow.Codec`, `WorkflowBuilder`. If S17 is not reached, `WorkflowRun` and `Workflow.Engine` are shown by no app: it does not belong in any other of the ten. |
| `PinInput` | Console E2 (optional) | Also a natural core use: **Fleet F13**, a four-digit delivery code the recipient reads to the driver on orders that require it (`PinInput` on the run sheet, checked by the server). Small. Fallback: stays in Console E2. |

### 2.3 Modules with one user

`QuantityInput` (Harbor), `VirtualList` (Northstar attendee lists), `Cascader` (Helpdesk
contact reason), `Indicator` (Console bell), `Workflow.Codec` (Harbor). `Indicator` should
be on every app's bell instead of `Badge.count` (the plans were written from the sheet,
which did not know the module): one line per app, in the slice that builds the bell.

### 2.4 Main-showcase claims that collide, and the ruling

| Module | Plans that say "best showcase" | Ruling |
|---|---|---|
| `DataGrid` | Ledger, Campus, Harbor | Campus is the main showcase (three grids used all day). Ledger says "voucher entry with money columns and a balance check"; Harbor says "document lines with server availability and totals". Each plan rewords its section 8 line to its own aspect. |
| `TimeGrid` | Northstar, Fleet, Campus | Northstar. Fleet: "resources with labour rules that refuse a drop". Campus: "resources with clash reasons and suggested slots, series scope". |
| `Kanban` | Tracker, Fleet | Tracker (WIP limits with an audited override). Fleet's board keeps its bay limit; it is a board of routes, not of work items. |
| `WorkQueue` | Helpdesk, Northstar, People, Harbor, Fleet | Helpdesk. See 3.1 for how the others differ. |
| `RuleBuilder` | Helpdesk, Pulse, Console | Console (targeting editor in the core, with match counts). Pulse is the main showcase of `Rule` evaluated on the server. Helpdesk's wizard is required slice S29 and stays. |
| `StateMachine`, `Timeline` | Tracker, Pulse; People, Pulse | `StateMachine`: Tracker (user-defined workflows). `Timeline`: Pulse (incident timeline). People keeps the employee history as a second use. |
| `PermissionMatrix` | People, Console | Console (custom roles per tenant, enforced, with the affected-member count). People's matrix is over field groups with a `Compare` preview: say "field access", not "the showcase of an editable matrix" (people.md line 214). |
| `ApprovalFlow` | People, Harbor | Harbor (steps derived from amount, discount and margin rules on an exact revision). People: a person chain with deputies and escalation. |
| `Calendar` | Campus, People | Campus. |

---

## 3. Sameness check

Ten apps share the frame COMMON demands (sign-in, dashboard, five lists, five details, four
forms, audit, users and roles, settings, search, print). That part is meant to be the same.
What follows is where two or more plans also plan the same *feature* in the same way.

### 3.1 A triage queue on `WorkQueue`: nine plans

Ledger (approval inbox, S27 tail), Helpdesk (inbox, S18), Fleet (exceptions, F14), People
(inbox, S11a), Tracker (triage, E2), Pulse (alert inbox, X5), Campus (approvals, S18),
Console (attention queue, E6), Northstar (invitations, room requests), Harbor (My work, H26).

- Rich: **Helpdesk** (the product is the queue: next-ticket selection, macros, take next,
  undo). It files the "rows with badge and tone" request (section 6, R1) in its first slice.
- Each of the others must have one thing the queue cannot do without that domain, and
  says it in its screen note: Fleet a deadline clock and a fixed set of resolutions per
  exception kind; People decide with undo and "ask a question"; Campus the mark distribution
  beside last term's; Northstar the invitee's day drawn beside the invitation; Harbor mixed
  kinds with "approve selected under my limit".
- Lighter or dropped: Ledger S27's inbox becomes the saved view "Awaiting my approval" on
  the bills list (Ledger's own gap 8 says `WorkQueue` rows cannot show an amount); Console
  E6 keeps the event log and drops the queue (the dashboard's attention list from S22 is the
  same content); Tracker E2 and Pulse X5 stay optional and last.

### 3.2 Sales invoices, credit notes, reminders: four plans

Ledger (S12, S13, S29, S30), Console (S19-S21: invoices, credit notes, dunning, bill run),
Campus (S30-S31 extension: invoices, payments, billing run, reminders, credit notes),
Harbor (H20, H31: supplier invoices with three-way match, customer invoices, credit notes).

- Rich: **Ledger** for the sales invoice life cycle (issue, KID, payment, credit note,
  reminder, VAT by code, print in the customer's language).
- Console keeps what only a subscription has: proration to the day, tiered usage, trials,
  scheduled downgrades, dunning as a state of the subscription. Its invoice is a result,
  not an editor: no invoice form.
- Harbor keeps the purchase side (three-way match) and creates customer invoices by one
  action from fulfilled orders; no invoice editor either.
- Campus S30-S31 is the weakest duplicate: move both to the end of Campus's extension order
  (after S32-S34) and cut S31 first. A school office product does not need fees to be whole.

### 3.3 CSV import as upload, preview, correct, commit: five plans

Ledger S14 (bank statement), Fleet F30 (orders), Campus S33 (applicants), Tracker E6
(issues), Harbor H42 (prices).

- Rich: **Fleet F30** (correct the rejected rows in a `DataGrid`, commit, per-row result).
- Ledger S14 is a different thing (a statement becomes lines for matching; no grid) and
  stays.
- Campus S33, Tracker E6 and Harbor H42 are optional already: take at most one of the
  three, and only after every other optional slice of that app.

### 3.4 Boards on `Kanban`: six plans

Tracker S18 and Fleet F17 and Harbor H19 in required slices; Campus S28 (admissions),
Console E4 (rollouts), Pulse X7 (action items) optional. Rich: Tracker. Fleet and Harbor
differ by what refuses a move (bays and shift confirmation; pick state). Pulse X7 drops the
board and keeps the list with tiles (an action-item board adds nothing a filtered list does
not). Console E4 and Campus S28 stay optional.

### 3.5 A resource schedule on `TimeGrid`: six plans

Northstar (rooms board, find a time), Fleet F24 (drivers), Campus S8-S11 (rooms, teachers,
groups), Pulse S20 (on-call layers), Harbor H29 (installations), People (absence, screen
15), Tracker E1/E9 (read-only month). Rich: Northstar. The others are different enough by
rule set (rest time, clash with student groups, layers and overrides, site access hours).
The shared risk is not sameness but the limit of about ten resource columns: Fleet, Campus
and Northstar each page resources with `Pagination`; keep that one pattern in all three.

### 3.6 Rule editors on `RuleBuilder`: six plans

Console S14 (flag targeting), Pulse S13-S14 (alert rules), Helpdesk S29 (automations),
Ledger S28 (bank rules, tail), Harbor H32 (approval policy, extension), People S19 (review
forms, tier 2). Rich: Console (editor) and Pulse (server evaluation and history preview).
Helpdesk differs by an ordered action list and a run log. Ledger S28 and Harbor H32 are both
"conditions, then an outcome, in priority order" with `Sortable`: keep both optional; build
Ledger S28 only if S25-S27 are skipped (Ledger's own rule already says so).

### 3.7 A customers list, page and form as "the pattern": five plans

Ledger S7, Helpdesk S21/S17, Fleet F21, Harbor H10, Console S2-S4 (tenants). The list,
detail and form will look alike; that is acceptable because each is the app's pattern slice.
Each customer page must carry one panel no other has: Ledger aged balance and statement;
Helpdesk the timeline of conversations and the organisation's SLA plan; Fleet addresses
with time windows and delivery instructions; Harbor price list, credit limit and hold;
Console the tenant life cycle. The plans already say this; the closing slices check it.

### 3.8 Things that look alike and are fine

Dashboards (each has a different lead tile: cash forecast, "needs reply", routes at risk,
my approvals, burndown, health matrix, my day, MRR, agenda, intake against shipments);
roles pages (COMMON requires them; only Console and People make them editable); Markdown
documents with review (Helpdesk articles, Pulse postmortems: different sources); simulated
activity (COMMON 1.17; Pulse's simulator with scenarios is the rich one).

---

## 4. Convention conflicts with COMMON.md

### 4.1 Gaps in COMMON that several plans filled differently (settle once, in COMMON)

| Topic | What the plans do | Ruling to write into COMMON |
|---|---|---|
| A flag that fixes the server clock | `--clock` (Helpdesk, Pulse, Campus), `--now` (Fleet), `--today` (People, Northstar); Ledger, Tracker, Console, Harbor have none | One name for all ten: `--clock <RFC 3339>`, honoured only with `--demo`; the ticker advances from it. Fleet renames `--now`; People and Northstar rename `--today` and accept a date as midnight local. COMMON 1.2 lists it. The test kit passes it. |
| A POST that only reads (preview, match count) | `s.query(permission, h)` in Pulse (D5), Console (section 2), Campus (6.1): no key, no audit, a test proves it writes nothing | Add `s.query` to COMMON 1.6 and 1.8 with that test. Other apps that need a preview use it too (Helpdesk rule match count, Harbor availability). |
| Multipart upload | Fleet `s.upload` with a file hash; Helpdesk and Ledger each state a deviation from 1.8 | Add `s.upload` to COMMON 1.8: `multipart/form-data`, its own size cap, idempotency body hash = SHA-256 of the raw body. |
| Moments in JSON | Unix milliseconds in fields ending `At` (Ledger, Fleet, Tracker, Pulse, Campus, Console); RFC 3339 text read with `Date.posixFromIso` (Helpdesk, Harbor); Northstar keeps its Google-shaped API | COMMON 1.11 says: Unix milliseconds in `...At` fields for new apps. Helpdesk switches in S4 (one decoder). Harbor and Northstar keep text as a stated deviation. People states which it uses (its plan does not). |
| Switching demo user without typing | "Switch demo user" + `POST /api/demo-session` in People, Console, Northstar, Harbor; the other six only fill the sign-in form | Add to COMMON 1.5 for all ten (registered only with `--demo`): it makes the demo, C8 and every multi-role journey faster to drive. |
| Scrolling lists | Pulse (logs) and Harbor (movements: `offset`, `limit`, `sum`) each define the request of `ServerList.initScrolling` | COMMON 1.12 adds one mapping for scrolling lists (`offset`, `limit`, same answer shape with `total`). |
| Theme per app | plum is named by Helpdesk, Tracker and Campus (Campus believes Tracker has indigo; Tracker believes three plans name indigo); indigo by Console and Northstar; `klar`, `sand`, `contrast` by none | Ledger slate, Helpdesk plum, Fleet teal, People violet, **Tracker indigo**, Pulse graphite, **Campus sand**, **Console klar**, **Northstar contrast** (its event colours carry the page; the theme doc calls contrast right for a wall display, which suits the room display E3), Harbor ocean. Write the table into COMMON section 6. |
| Browser files | COMMON 4.1: one file, split past 600 lines. Pulse plans five files from the start, Campus and Harbor three, Fleet, People, Tracker and Northstar two, Ledger and Console add a tour file | Allowed, but the 4-minute budget must hold per app, not per file: about 25 files at up to 4 minutes cannot run at the end of every run. COMMON 4.2: all browser files of one app together take 6 minutes or less alone. |
| When closing starts | Ledger Sat 12:00, People Sat 12:00, Pulse gate Sat 12:00, Helpdesk Sat 14:00, Harbor Sat 18:00, Console Sat 20:00 (S23 "no later than Sun 08:00"), Northstar "five runs left", Fleet "four or fewer runs left", Tracker and Campus none | The orchestrator owns the clock: section 5.4 gives one table. Console's Sun 08:00 is too late and becomes Sat 20:00. |
| "Opus" slices | 31 slices are marked opus (Helpdesk 3, Fleet 4, Tracker 4, Pulse 5, Console 3, Northstar 6, Harbor 3, People 2, Campus 1). COMMON says a lane is Sonnet | Section 5.5. |

### 4.2 Per app

Paging contract = COMMON 1.12; error shape = 1.11; i18n = 1.13; seed flag = 1.2 and 1.4;
slice protocol and numbering = 3.5.

| App | Paging | Error shape | i18n | Seed and flags | Slice protocol and numbering |
|---|---|---|---|---|---|
| Ledger | follows; server totals in a `Stat` row | follows; `revision` becomes `version` | `name`/`nameNb` from the server for accounts, VAT codes, products (fine); print follows the customer's language (fine) | adds `--seed-size empty` (stated); small seed 900 journal lines (stated) | S3-S35 plus RA, RB; the line "S2b" must get `f3bc9d6`; 27 required slices, over the 16-24 guidance (stated) |
| Helpdesk | follows after S4 (`size` becomes `pageSize`) | follows after S4; state codes `newActivity`, `merged` | follows; articles stay in their own language (stated) | `--clock`; full seed 25 s accepted (stated, over 15 s); per-area random streams (stated) | S3-S44; "S2b" gets `e4c6159`; the plan's own count of must-do is 31 (22 + S25-S30 + 3), over the guidance |
| Fleet | follows, plus "lists over 50 000 rows answer 90 days unless a date filter is given" (stated): the answer must say so (`windowDays`) or C4's count check fails | today `{"error":{...}}`, flat Problem after F1 | follows | `--now` (rename to `--clock`); `preferences.ui` second column (stated) | F1-F34 and D1-D6 instead of S numbers: allowed, but the report line of COMMON 3.7 then reads `SLICE fleet F7`; "S3 (old plan)" gets `9a40ae7`; 34 required slices, 10 over the guidance |
| People | follows after S3a (unknown sort becomes 422) | follows | follows; job titles and departments stay English (stated) | `--today` (rename); keeps table `migrations(version, at)` instead of `schema_migrations` (stated, sound) | numbers are out of order (S9a before S8a, S25 in tier 2, closing is S15, S24, S26): harmless because the list order rules, but the orchestrator must never sort by number; "S2b" gets `559306d`; roles editable at run time differs from COMMON 1.6 (stated) |
| Tracker | follows after S4 (drops `limit`/`offset`); totals from `/api/issues/summary` | snake_case becomes camelCase in S4 | follows; statuses are data, templates carry both languages | small seed up to 2 000 activity rows (stated); no clock flag: add `--clock` | S3-S28, BUF1-3, E1-E9; `e2d7892` is not on the board (the plan says "step 0 of S3 reads git log"): add a line; `/api/v1` becomes `/api` |
| Pulse | filters as one `rule=` parameter (D4) instead of named parameters: `Api.listUrl` differs from the other nine, so the test kit's C4 helper must not assume `status=` | follows | follows; public status page takes the browser language | `--clock`; seed 75 s and 300 MB (allowed by COMMON 2.2); small seed 11 000 metric points (D3) | S1 is B3's uncommitted lane; gate line `G` is not a slice; X1 (administration, audit) and X10 (the report) are stretch although COMMON 2.3 items 7-9 require them |
| Campus | follows | follows | follows; fixed vocabulary table (good: copy the idea) | `--clock`; the 200-child-row edge case only at the full seed (stated) | S1-S34; S1 and S2 planned at 3 800 and 3 100 lines; later slices average 1 550 lines, above COMMON 2.1 (stated, with a 30-run estimate) |
| Console | follows; two routes per shared list (platform and tenant) | follows; 404 for another tenant's record (sound) | follows | adds `--fault <path>` for tests: must be refused without `--demo`; preferences carry `theme` and `zone` beside the three common keys (stated) | S1-S24, E1-E7; bearer header on `/v1` only (stated); the two report screens are E1, a stated deviation from COMMON 2.3 item 7 |
| Northstar | new `api/` lists follow; the legacy `calendar/v3` API keeps Google's shape (stated) | new routes follow; legacy keeps `{error:{code,message,errors}}` (stated) | follows; frozen English texts stay letter for letter | three seed sizes with `standard` as default (stated); `--today` (rename); scrypt, one connection, no Origin check, `/auth/*` (all stated) | N0-N23, E1-E7, taken in list order not number order; 35 slices before extensions; no wizard and four detail pages (stated deviations from 2.3) |
| Harbor | `P/{kind}` lists follow from H9; `movements` adds `offset`, `limit`, `sum` | follows from H2 (codes to camelCase); 401 `sessionChanged` | catalogue entries hold both languages from H11, the 88 old ones in H33 | follows from H3 (`--host`, `--port`, `--seed-size`); a new database file `data/harbor-v2.sqlite` (owner must be told, stated) | H1-H42; command id instead of the Idempotency-Key header, `revision`, `/api/v1/scope/...`, fragment routes (all allowed by COMMON 7) |

Two plans (Console, Harbor) cite "COMMON asks for 45" modules. COMMON has no such number;
drop the reference or point to where the number comes from.

---

## 5. Build schedule, Mon 14 Dec to Sun 20 Dec 22:00

### 5.1 Does it fit

Slices each plan must build to meet COMMON 2.3 (its core, the tier-2 or stretch slices that
hold required screens, and closing), and what it holds beyond that:

| App | Must build | Of which repair or buffer runs | Optional beyond | Slice size the plan states |
|---|---|---|---|---|
| Ledger | 27 (S3-S24, RA, RB, S33-S35) | 2 | 8 | 800-1 500 |
| Helpdesk | 31 (S3-S24, S25-S30, S42-S44) | 0 | 11 | 800-1 500 |
| Fleet | 34 (F1-F34) | 2 (F18, F33) | 6 | 1 200-2 500 |
| People | 25 (tier 1: 18; S18a wizard, S13b reports, S8b bulk and views, S25; closing 3) | 0 | 11 | 800-1 800 |
| Tracker | 29 (S3-S28 with BUF1-3) | 3 | 9 | 800-1 500 |
| Pulse | 26 (S2-S23, X1, X10, Z1, Z2) | 0 | 13 | 1 000-2 500 |
| Campus | 24 (S1-S24) | 0 | 10 | 900-1 950 |
| Console | 25 (S1-S24, E1) | 0 | 6 | 1 300-2 200 |
| Northstar | 35 (N0-N19b, N20-N23) | 0 | 7 | 800-1 500 |
| Harbor | 29 (H1-H25, H33-H36) | 0 | 13 (H26-H32, H37-H42) | 1 000-1 900 |
| **Sum** | **285** | 7 | 94 | |

Second runs: B3 shows a Sonnet lane lands 65-85 minutes of work; the plans whose slices
are above 1 500 lines (Fleet, Pulse, Console, Campus, Harbor) will need a second run for
about one slice in four, the others for about one in eight. That is about 50 more
lane-runs: **about 335 lane-runs to build what must be built.**

Capacity: 75 run starts at most. Counting B4's quiet start for TB1, the two QA runs and the
two perf runs with fewer lanes, and the last run without lanes (5.3): **about 400
lane-runs at six lanes, about 335 at five.**

Plainly: it fits only with six lanes in nearly every run. Then the buffer is about 65
lane-runs (16 %), which is one lost day or one lane-run in six going red. With five lanes
there is no buffer. Of the 94 optional slices expect 10 to 20 to be built in all; they are
not a promise. A lost half day (B2 hung for 3.5 hours on 13 Dec) costs about 30 lane-runs.

If the buffer is gone by Thu 17 Dec 22:00 (rule in 5.4), the cut is by app, in this order,
each from the plan's own section 12: Fleet F23-F27 down to what one run each can carry;
Northstar N13b, N18b, N11b; Helpdesk S28, S30; Harbor H23, H24 merged into one run;
Console E1 reduced to the usage report.

### 5.2 Lane rule for every run

1. The orchestrator starts with TB1 and the checks of the last run on a machine with no
   lanes. Lanes start after that (B4: after the three calendar files are green alone, or
   after 20 minutes, whichever is first; later runs: after `test-browser` of the apps that
   changed in the last run).
2. **Checkpoint rule: an app whose latest slice is red gets its lane before any new slice
   elsewhere.** Red means: the orchestrator's `verify` failed, a browser file of the app
   fails alone, or the slice line is `[~]` with "left". That lane finishes or repairs the
   slice; it takes no new one. Two red runs in a row on one slice: the next lane for that
   app is Opus, with the failing output in its task.
3. Then six lanes, one app each, by need: the apps with the largest (must-build slices
   left) / (runs left) first. Mon and Tue: among the eight new apps first (Ledger,
   Helpdesk, Fleet, People, Tracker, Pulse, Campus, Console take five of the six lanes),
   and the sixth lane alternates Northstar, Harbor. From Wed: Northstar gets a lane in two
   runs of three, Harbor in every second run.
4. No app gets two lanes in one run (one lane owns the directory).
5. At most two Opus lanes per run (5.5).

### 5.3 Expected slice reached, per day

Lane-runs per app per day in brackets; "reached" assumes one second run per four to eight
slices as in 5.1. Runs per day: Mon 10 (B4 onward), Tue-Sat 11, Sun 10.

| App | Mon 14 | Tue 15 | Wed 16 | Thu 17 | Fri 18 | Sat 19 | Sun 20 |
|---|---|---|---|---|---|---|---|
| Ledger | S3-S7 (6) | S8-S12 (6) | S13, RA, S14-S16 (6) | S17-S20 (6) | S21, RB, S22-S24 (5) | S33, S34, one tail slice (4) | S35 (3) |
| Helpdesk | S3-S7 (6) | S8-S12 (6) | S13-S17 (6) | S18-S22 (6) | S23-S27 (6) | S28-S30, S42 (6) | S43, S44 (4) |
| Fleet | F1-F5 (6) | F6-F11 (7) | F12-F17 (7) | F18-F23 (7) | F24-F29 (7) | F30-F32, F33 (6) | F33, F34 (4) |
| People | S3a, S3b, S4a, S5, S4b (6) | S6, S7, S9a, S9b (5) | S10, S11a, S14a, S8a, S13a (5) | S11b, S14b, S9c (4) | S16, S18a, S13b (4) | S8b, S25, S15, S24 (5) | S26 (3) |
| Tracker | S3-S8 (6) | S9-S11, BUF1, S12, S13 (6) | S14-S19 (6) | BUF2, S20-S23 (5) | S24, S25, BUF3, S26 (5) | S27, S28, E1 or E2 (5) | reserve (3) |
| Pulse | S2-S6 (6) | S7-S11 (6) | S12-S15 (5) | S16-S19 (5) | S20-S23 (5) | X1, X10, Z1 (5) | Z2 (4) |
| Campus | S1-S5 (6) | S6-S9 (5) | S10-S13 (5) | S14-S17 (5) | S18-S21 (5) | S22, S23, one extension (5) | S24 (3) |
| Console | S1-S5 (6) | S6-S10 (6) | S11-S14 (5) | S15-S18 (5) | S19-S22 (5) | E1, S23 (5) | S24 (3) |
| Northstar | N0, N4a, N5, N1 (5) | N4b, N6a, N2, N6b, N3, N6c (7) | N7a, N7b, N8a, N8b, N8c, N9 (7) | N10, N11a, N15a, N12, N14a, N14b (7) | N15b, N15c, N19a, N18a, N13a, N13b (7) | N18b, N11b, N19b, N20, N21 (7) | N22, N23 (4) |
| Harbor | H1-H4 (5) | H5-H9 (6) | H10-H14 (6) | H15-H19 (6) | H20-H24 (6) | H25, one of H26-H27, H33, H34 (5) | H35, H36 (4) |
| Lane-runs | 58 | 60 | 58 | 56 | 55 | 53 | 35 |

That is 375 of about 400; the other 25 are what the checkpoint rule spends.

Day checkpoints (the orchestrator writes the result into STATUS.md):

- **Mon 22:00**: TB1 green alone; every one of the eight new apps has a browser file with C1
  and C3 passing, in `apps.json`; `apps/testkit/app.mjs` exists; Northstar N1 (TB2) done or
  running; the B3 hashes are on the five boards.
- **Tue 22:00**: every app's server follows COMMON section 1 (route table, permissions,
  Problem, list contract, `--seed-size`); Go `-short` under 60 s per app with lanes
  working. An app that misses this gets a lane in every run until it does.
- **Wed 22:00**: every app has its pattern list, detail and form with C4-C7; Console S12
  (its own checkpoint says Wed 12:00: read it as Wed 22:00, the plan's date assumes no
  second run).
- **Thu 22:00**: every app has at least two of its signature screens in a browser case;
  buffer count: if more than 150 must-build slices are open, apply the cuts of 5.1.
- **Fri 22:00**: Helpdesk tier 1, Tracker S25, Ledger S24, Pulse S23, Fleet F29, Harbor H24,
  Campus S21, Console S22, People tier 1, Northstar N13b. Each plan's own "not ticked by"
  rule fires here if it has not already.
- **Sat**: closing by the table in 5.4. **Sun 18:00**: last lanes start. **Sun 20:00**: no
  lanes; full verify of all ten, `test-browser`, STATUS.md, each README's "Against the bar".

Passes that need the orchestrator and a quiet machine:

| Pass | When | What |
|---|---|---|
| TB1 | start of B4, then the start of every run | the three calendar files alone, before lanes |
| First real browser run of each app | Mon, inside each app's harness slice (Ledger S3, Helpdesk S3, Fleet F5, People S4a, Tracker S4, Pulse S4, Campus S2, Console S2, Northstar N0, Harbor H7) | the sheet's 4.4: none of the five apps had been driven in a browser at S2 |
| Full seed timing | at the start of the run after each seed slice lands (Tracker S8, Helpdesk S11, Fleet F4, Campus S5-S8, Console S1, Pulse S9, People S9c, Harbor H8, Northstar N7b, Ledger S17) | seed seconds and file size into the README; Pulse alone (75 s, 300 MB) |
| Browser QA 1: screenshots in light and dark, English and Norwegian, 1280 and 390 px | first run of Wed, four lanes only | the five apps that started in B1 |
| Browser QA 2: the same | first run of Fri, four lanes only | Pulse, Campus, Console, Northstar, Harbor |
| Keyboard, screen reader, zoom (TB5) | Thu evening for the B1 five, Sat evening for the other five; each app's own closing slice follows | findings go to the app's closing slice as a list |
| Performance (`perf.mjs`, full-seed Go tests) | Sat 22:00 run and Sun 08:00 run, no lanes for the first 40 minutes | five apps each; numbers handed to the S34/S43/F33/Z1/N22/H35 lanes |
| Final | Sun 20:00 | no lanes |

### 5.4 Closing start per app (replaces the dates in the plans)

| App | Closing slices | Start no later than |
|---|---|---|
| Northstar | N20-N23 | Sat 10:00 (four slices, two of them need a quiet machine) |
| Harbor | H33-H36 | Sat 14:00 |
| Fleet | F33, F34 (F31, F32 before them) | F31 by Sat 06:00 |
| Helpdesk | S42-S44 | Sat 14:00 |
| Ledger | S33-S35 | Sat 12:00 |
| People | S15, S24, S26 (S25 before them) | Sat 12:00 |
| Tracker | S26-S28 | Sat 08:00 |
| Pulse | Z1, Z2 (X1, X10 before them) | Sat 16:00 |
| Campus | S23, S24 | Sat 16:00 |
| Console | S23, S24 | Sat 20:00 |

### 5.5 Opus slices

31 slices ask for Opus. Rule: an "opus" slice is given to an Opus lane when the run has
fewer than two Opus lanes already; otherwise it waits one run; after one wait it goes to a
Sonnet lane with the plan's "Done when" list. The orchestrator does not build slices
itself except the last one of an app ("measure against the bar"), and at most two of those
per run on Sunday. Northstar's N1, N6a and N6c must not be downgraded: they are the two
places where an existing product can break.

---

## 6. Library requests, consolidated

Owner, 14 Dec: the library is to be improved where its components do not reach; these are
work for the library, not things the apps live without (BRIEF section 0, step 6; COMMON 3.3).
The list is what the plans foresaw at `defc261`; some are answered since (HANDOFF-B.md), and
building will find more. Ready to paste into `HANDOFF-B.md`. Each has the app-side fallback,
so no slice waits, but the fallback is replaced when the library change arrives.
Already answered and not repeated here: `Rule.valuesOf`, `Settings.encodePreferences`,
`Date.posixFromIso`, `Table.money`, recipe 10. Already open from B3 and not repeated:
locale-aware `Form` labels, server-searched `Form.select`, 409 help in `Form`, row-keyed
422 errors, a link column in `Table`.

```
- [ ] 2026-12-14 03:00 helpdesk, fleet, people, ledger, pulse, harbor, northstar: `WorkQueue` rows are plain strings - a trailing slot or badge/tone per row (SLA chip, severity, amount, age) and keys on the selected item (`onKey`). Fallback: state word first in the title, badges in the detail pane, page-level `Shortcut`s on `WorkQueue.selected`.
- [ ] 2026-12-14 03:00 ledger, harbor, campus, tracker: `DataGrid` cannot show a problem the server found on a cell (`lines.2.debit`) - an attribute that marks cells with a message. Fallback: an error summary above the grid whose entries focus the cell.
- [ ] 2026-12-14 03:00 campus, harbor: `DataGrid` cannot set cell values from the application ("All present", "adjust by 4 %", "use the suggestion"). Fallback: replace the rows and keep a page `dirty` flag; or the server applies the change and the grid reloads.
- [ ] 2026-12-14 03:00 harbor, ledger: `DataGrid` has no footer totals over current values and no column that searches on the server. Fallback: a `Stat` row computed from `changes`; an "Add product" `Select.serverSearch` above the grid.
- [ ] 2026-12-14 03:00 campus: `DataGrid` read-only is per column (a register wants Minutes editable only when the status is late), a read-only column does not follow unsaved cells, and there is no pinned first column. Fallback: server 422, a preview in the status line, a category filter that keeps the grid under 8 columns.
- [ ] 2026-12-14 03:00 ledger: `DataGrid.choice` matches only a whole label ("1920" should select "1920 Operating bank account"). Fallback: a text column with the code and a read-only name column.
- [ ] 2026-12-14 03:00 ledger, fleet, tracker: `StateMachine` draws every transition as a button with no way to disable one with a reason or to draw it read-only. Fallback: no `onTransition` (diagram only), or a machine that holds only the permitted moves, plus an `Alert`.
- [ ] 2026-12-14 03:00 tracker, pulse, console: no reference or threshold line on `Chart.line`/`Chart.bar` (ideal burndown, alert threshold, "included in plan"). Fallback: a constant dashed series.
- [ ] 2026-12-14 03:00 pulse: `Chart` time axis is days only - `Chart.times : List Time.Posix` for minute and hour buckets; and a time format with seconds and milliseconds in `Format`. Fallback: `Chart.categories` with formatted labels; an app `Ui.clock`.
- [ ] 2026-12-14 03:00 pulse: no range selection on a chart, no annotations (deploy markers), no state palette on `Chart.heatmap`. Fallback: `onSelect` narrows around the point; a combo chart with deploys as bars; darker = worse with the state in words.
- [ ] 2026-12-14 03:00 fleet: `Chart.scatter` cannot join a point series in order (a route through its stops) and draws no point labels. Fallback: a dotted trail and the ordered list beside it.
- [ ] 2026-12-14 03:00 northstar, pulse, console, ledger, campus: `Klar.Form` has no field kind for `RecurrencePicker`, `Autocomplete`, `TreeSelect`, `Transfer`, `Tree`, `Slider`, `DataGrid`, `PermissionMatrix`. Fallback: state beside the form and `Form.outside` for its problems.
- [ ] 2026-12-14 03:00 northstar: `TimeGrid`: an event colour from a `Color` (24 calendar colours; today a tone or 8 categories), a "declined" look, background ranges per resource (busy time, suggestions), a menu on an event, an anchor id for a slot just drawn, and a day-open event or a new all-day `Change` in the month span. Fallbacks: `category (colorId mod 8)`, `cancelled`, locked neutral events titled "Busy", actions in the details dialog, a small `Modal`, the mini month as day chooser.
- [ ] 2026-12-14 03:00 campus, fleet, northstar: `TimeGrid` slots are uniform (a bell schedule has breaks) and about ten resource columns is the limit; `ai/modules/Klar.TimeGrid.md` does not name the Space/Enter/Escape keys of a keyboard move (only `website/TIMEGRID.md` does). Fallback: 15-minute slots with a server snap; pages of 8-12 resources with `Pagination`.
- [ ] 2026-12-14 03:00 tracker, campus: `Kanban`: let the application allow a move into a full column for some users (a lead's override) and limit which columns a card may move to. Fallback: no component limit for leads plus the server's 409 and a `Modal`; the server's 409 `invalidTransition`.
- [ ] 2026-12-14 03:00 helpdesk, pulse, tracker: `MarkdownEditor` cannot insert text chosen at run time at the cursor (a macro, an article link, a mention); `insertTool` inserts fixed text. Fallback: append with a blank line; the server resolves `@first.last`.
- [ ] 2026-12-14 03:00 tracker, helpdesk: `CommentThread` has no edit mode, no message kinds (public, internal, system) and no menu per comment. Fallback: `actions` buttons and a `Modal`; for a conversation, a `Card` per message with `Markdown` and `Avatar`.
- [ ] 2026-12-14 03:00 tracker: `InlineEdit` for a choice, a number and a date; `Table`: the keyboard-current row id (or `onRowKey`), row reorder, and a group order function for `groupBy`. Fallback: `Select`/`DatePicker` that save on change; keys act on the selection; "Move to top/bottom" row actions.
- [ ] 2026-12-14 03:00 ledger, tracker, harbor: `Table.groupBy` is one level without subtotal rows and server-mode footers cover one page; `ServerList` has no totals slot. Fallback: one level with `Stat` subtotals; totals from a summary endpoint drawn above the table.
- [ ] 2026-12-14 03:00 pulse: `ServerList.initScrolling`: a documented way to restart at the top when an outside parameter (the time range) changes, and to prepend rows (live tail). Fallback: `ServerList.setRule` with the range as a rule term; live tail as its own route on a client table.
- [ ] 2026-12-14 03:00 people, harbor, ledger: `ApprovalFlow`: an approver that is a role pool, an "acting for" note on an approver, and "returned for changes". Fallback: the server resolves seats with quorum `any`; the deputy in the decision comment; reject returns the document to draft.
- [ ] 2026-12-14 03:00 console: `PermissionMatrix`: mark one cell as refused with a message. `AuditLog`: a second actor line ("Ingrid Solberg as Ola Hansen"). `JsonViewer`: find in a long payload. `Transfer`: a remote source with search. A control for n named shares that sum to 100, with a bar of several named parts. Fallbacks: an `Alert` above the matrix; actor text; a "Raw" view in `CodeBlock`; a list and a drawer; one `NumberInput` and one `Progress` per share.
- [ ] 2026-12-14 03:00 people, fleet: a `Link` or `Button` target for a server file that does not go through `onUrlRequest` (downloads); `UploadQueue` has no image preview. Fallback: `Browser.Navigation.load` on `/api/` paths; a plain `Html.img` marked `-- KLAR GAP`.
- [ ] 2026-12-14 03:00 ledger, people: `ConflictResolver` values are text (money, dates and choices are formatted and parsed back by the app); `Tree` has no trailing slot per node (a right-aligned balance beside an account). Fallback: format and parse in the page; the amount in the description string.
- [ ] 2026-12-14 03:00 harbor, people: `Stepper` steps as links with a count (a document chain); a documented way to draw a workflow run from the server's per-node status without replaying `Workflow.Engine`. Fallback: `nonLinear` + `onSelect` with the count in the description; `WorkflowNode.view` per stage.
- [ ] 2026-12-14 03:00 ledger: `Shortcut` cannot tell "a grid cell has focus" from "nothing has focus", so single-key shortcuts fire while a `DataGrid` cell is focused. Fallback: only `mod`/`alt` shortcuts on pages with a grid.
- [ ] 2026-12-14 03:00 helpdesk: `Markdown.imagesFrom` accepting a same-origin path (attachments). Fallback: a download link with name, type and size.
- [ ] 2026-12-14 03:00 fleet, harbor (test library, track A's `scripts/lib/browser.mjs`): helpers to give a file to a file input, to go offline, to emulate print media and to paste. Fallback: `page.send` with `DOM.setFileInputFiles`, `Network.emulateNetworkConditions`, `Emulation.setEmulatedMedia`, a dispatched `paste` event, kept in `apps/testkit/app.mjs`.
- [ ] 2026-12-14 03:00 all ten (docs): `KLAR-CAPABILITIES.md` section 3 lists `PinInput`, `Indicator` and `ShowMore` as missing; they are exposed in this tree. And: every app prints a document with no help from Klar - a note on which parts print badly, or a recipe.
```

Not requests (decided non-goals the plans work around, listed so no lane files them again):
`Kanban` drag and swimlanes; a map; a Gantt or horizontal timeline; clipboard; an org-chart
or dependency-graph drawing; a second time zone in the `TimeGrid` gutter; a second action
in `ConfirmDialog`; a waterfall chart.

---

## 7. Risks across the apps

1. **Capacity** (5.1). 285 must-build slices plus about 50 second runs against 335-400
   lane-runs. The optional tiers of all ten plans together (94 slices) describe a product
   that will mostly not be built; the plans handle this correctly only where "what is not
   built is not in the navigation" is enforced by the closing slice. Check that line in
   every closing slice (Campus S24 does not say it; Tracker S28 does).
2. **Five plans were written against a tree that B3 then changed.** Ledger, Helpdesk,
   Fleet, People and Tracker each gained 2 100-4 400 lines of Elm on the old schema and old
   conventions. Fleet is the sharp case: F3 replaces migration 1's tables, and the plan
   keeps B3's client "only where it still compiles", written when that client was 610
   lines of `Api.elm`; it is now 5 578 lines of Elm. A lane will either spend F5 repairing
   pages for tables that no longer exist or delete them silently. Each first slice must
   start by measuring and deciding, per page: keep, port or delete (section 8).
3. **Machine load.** Six lanes compiling Go with SQLite made `go test` take up to 529 s.
   Until every app has the small seed built once per process, a run does not fit in two
   hours and the orchestrator's serial verify of six apps takes 40 minutes. The first two
   slices of every plan must land this (Tue checkpoint). Browser files: about 25 planned
   across the apps; the end-of-run `test-browser` must run only the apps that changed.
4. **Northstar's storage rewrite** (N6a, N6c) under a frozen test contract, with TB1 still
   not proven green alone. If N6a is not done by Tue night, Northstar stays at "today plus
   TimeGrid" and cannot reach the seed of 200 000 occurrences; the plan says so. It is also
   the longest must-build list (35) with no repair run in it.
5. **Harbor and Pulse replace their data** (a new database file; B3's schema dropped).
   Both are stated. The orchestrator must commit or remove B3's Pulse work before S2 and
   tell the owner about `harbor-v2.sqlite`.
6. **Slices above COMMON's size.** Fleet (to 2 500 lines), Pulse (server slices 1 500-2 500),
   Console (1 300-2 200) and Campus S1-S2 (3 800, 3 100) are sized on B1's first-run
   numbers, which were new code in an empty directory. Expect `[~]` on these; the
   checkpoint rule turns each into a second run before anything new.
7. **Disk.** 12 GB free at B3. Full databases: eight at 80 MB, Northstar up to 130 MB, Pulse
   300 MB, plus a temp database per Go test process and per browser file, Go build caches
   for ten modules, and track A beside it. The full seed is the orchestrator's alone; a
   lane that runs it (Pulse says `PULSE_FULL=1` is forbidden to lanes, good) can fill the
   disk. Check free space at every run start; under 5 GB, no full-seed runs.
8. **Bilingual forms.** B3 found that `Form.Spec` labels are fixed strings, so a form must
   be built per locale and rebuilt when the language changes. C9 switches language in
   settings; a form open at that moment keeps its old labels. Every plan's pattern-form
   slice must build the spec as a function of the locale and re-create the state from the
   current values on a locale change. None of the ten plans says this.
9. **One shared kit that does not exist.** All ten plans say "until `apps/testkit` exists
   the helpers sit in `scripts/server.mjs`". Ten copies will drift (Fleet's file-input
   helper, Harbor's paste helper, Northstar's zone helper, Console's `--fault`). The
   orchestrator writes `apps/testkit/app.mjs` before B4's lanes start, or the first
   harness slices each write their own and nobody merges them.
10. **Stale sheet.** `KLAR-CAPABILITIES.md` was written at `ccb5eed`; its sections 3 and 4.1
    are wrong for this tree (three modules exist; the track A functions are merged). A
    lane that trusts it writes substitutes for things that exist. Fix the sheet once.
11. **Sameness in the closing week.** When time is short every lane builds the COMMON
    frame first, and the signature screens are what gets cut. The Thu checkpoint (two
    signature screens per app in a browser case) exists to catch that while it can still
    be corrected. An app that reaches Fri with the frame and no signature screen has
    failed the owner's request even if it meets every number of the bar.
12. **Demo data quality is checked nowhere but by eye.** Every plan has a
    `TestDemoFixtures`-style test for existence; none can test "reads like a company". The
    two browser QA passes (Wed, Fri) are the only place this is looked at: the
    orchestrator opens five lists per app at the full seed and reads them.

---

## 8. Plan fixes per app (for whoever edits the plans)

Only what must change; the reason is in the section named.

- **ledger.md**: board line S2b: write `f3bc9d6` and re-measure section 0 (Elm is 6 077
  lines, not 1 621). Section 8: reword the `DataGrid` line (2.4); add `Indicator` on the
  bell; `Budget` tail slice (2.1). S27: the inbox becomes a saved view (3.1). Section 3 or
  6: add `--clock` (4.1). Section 1: the company name is shared with Northstar (keep here).
- **helpdesk.md**: S2b: `e4c6159`, re-measure section 0. Section 10: state must-build as 31
  everywhere (the header says 25); move S35 to follow S30 (2.2). S4: moments as Unix
  milliseconds, or state the deviation (4.1). S14: `ShowMore` (2.1). Section 7: theme stays
  plum; no change.
- **fleet.md**: the "S3 (old plan)" line: `9a40ae7`; section 0 and F1's first step: the
  B3 client is 5 578 lines of Elm, say per page whether F5 keeps, ports or deletes it
  (risk 2). Section 7 and 3: `--now` becomes `--clock`. F13: `PinInput` delivery code (2.2).
  Section 7 deviation 4: the 90-day window must be in the list answer. Section 10: 34
  required slices against 25-35 runs leaves no room; name which of F23-F27 merge if Thu's
  count is behind (5.1). Section 8: reword the `TimeGrid` line (2.4).
- **people.md**: S2b: `559306d`, re-measure. Line 214 and section 8: "field access", not
  the showcase of an editable matrix (2.4). `--today` becomes `--clock`. Section 3: say
  how moments travel in JSON. Section 10: list S18a, S13b, S8b and S25 as required by
  COMMON 2.3 (wizard, two reports, saved views and bulk, speed), so tier 1 alone is not
  read as "done".
- **tracker.md**: add a board line for `e2d7892`. Header, section 7 and the orchestrator
  table: theme indigo, and delete "no other app plan names it". S13: `ShowMore`. Add
  `--clock` to S5.
- **pulse.md**: section 0: B3's lane now also has `src/Main.elm`, `server_test.go`,
  `oncall.go`, `status.go`. Section 10: move X1 (administration, audit) and X10 (the
  report) into the core before gate G, or state the deviation from COMMON 2.3 items 7-9
  in section 11. X7: no board (3.4). Section 6.9 D4: note that `rule=` makes Pulse's
  `Api.listUrl` differ, for the test kit.
- **campus.md**: header: theme sand; delete the sentence about tracker and indigo. Section
  10: order the extensions S25-S29, S32-S34, then S30, S31 (3.2). Section 8: `Indicator`
  on the bell. S24: say that unbuilt extensions leave no navigation entry, permission or
  seed rows (it is said at the top; repeat it in the slice's Done-when).
- **console.md**: header: theme klar. Section 10 clock: S23 no later than Sat 20:00, and
  the S12 checkpoint Wed 22:00 (5.3). E1: either move one report screen into S22 or keep
  the stated deviation and count E1 as required (INDEX counts it). E6: drop the queue,
  keep the event log (3.1). `--fault` refused without `--demo`. Section 8: drop "COMMON
  asks for 45".
- **calendar.md**: section 1: another company name than Ledger's. Section 7: theme
  contrast. `--today` becomes `--clock`. Section 10: the "Completion" slices hold the
  dashboard, audit, users, reports and settings that COMMON 2.3 requires, so "the first to
  be dropped" contradicts the bar: say which are dropped first (N11b, N18b, N13b) and
  which never (N18a, N19b). Closing start Sat 10:00 (5.4).
- **harbor.md**: section 7: theme ocean confirmed (remove "the orchestrator changes it").
  Section 8: reword the `DataGrid` and `WorkQueue` showcase lines (2.4); drop "the floor is
  45 (COMMON)". Section 10: closing start Sat 14:00, not 18:00 (four slices, one needs a
  quiet machine). H42 last among the tail (3.3).
- **COMMON.md** (not a per-app plan, but ten plans lean on it): the rulings of 4.1;
  section 6's table with the B3 hashes, the theme per app and Pulse's port 8806 (B3's
  code says 8813).
- **KLAR-CAPABILITIES.md**: section 3 (three modules exist), 4.1 (merged), counts (141).
