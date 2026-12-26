# Helpdesk: build plan

Plan task TB9. Directory `apps/helpdesk`, port 8802, Go module `klar-helpdesk`, cookie
`helpdesk_session`. Written Mon 14 Dec 2026, revised the same night after two reviews and
the cross-app review (`INDEX.md`), from `elm-klar-auto-b` at `defc261`. `COMMON.md` (called
COMMON below) and `KLAR-CAPABILITIES.md` (called the sheet) hold the shared architecture,
the bar, the slice protocol and the 16 common browser cases C1-C16. This plan states only
what is specific to Helpdesk or differs, and says so where it differs.

Slice numbers: `PLAN.md` line TB9 calls run B3's lane "S3" (ticket detail and forms,
commit `e4c6159`) and says "next S4 my queue ...". Here that commit is recorded as S2b.
From S3 on, the numbers of this file are the only ones. The orchestrator changes the
PLAN.md line to "next: helpdesk.md S3".

## 0. State today

Measured 14 Dec 03:10 local at HEAD `defc261`; `git status` shows no uncommitted change
under `apps/helpdesk`. Two commits: `6899087` (slices S1 + S2, run B1) and `e4c6159`
(S2b, run B3, 02:45: 15 files, +2 353 lines, client and one Go test file; no server
handler, route or schema changed). `PLAN.md` notes for `e4c6159` "full go test not seen
green, run it": the orchestrator does that when it ticks S2b's check (section 10).

| Measure | Committed at `e4c6159` | Of which S2b added |
|---|---|---|
| Go | 3 819 lines in 10 files: `tickets.go` 909, `admin.go` 896, `server_test.go` 655, `seed.go` 398, `http.go` 374, `dashboard.go` 219, `store.go` 136, `screens_test.go` 120, `main.go` 65, `routes.go` 47; 15 test functions | `screens_test.go` with `TestCustomerAndOrganisationScreens`, `TestTicketEditFormAndCsat` |
| Elm | 4 726 lines in 11 modules: `Main.elm` 1 599, `Copy.elm` 840, `Page/TicketEdit.elm` 461, `Api.elm` 438, `Page/Organisations.elm` 348, `Page/NewTicket.elm` 336, `Page/Customers.elm` 310, `Route.elm` 185, `Fmt.elm` 108, `Listing.elm` 61, `Options.elm` 40 | the four `Page/` modules, `Listing.elm` (list address from a `ServerList` request, uses `Rule.valuesOf`), `Options.elm`; `Main.elm` +148, `Copy.elm` +300 |
| Routes in the client | 11 constructors in `Route.elm`, fragment routes (`#/`): sign-in, dashboard (counts, no charts), tickets (ServerList + FilterBar), ticket (thread, reply, quick actions, and below them an edit form and an agent-entered CSAT form from `Page.TicketEdit`), new ticket (a `Form.Spec` form with a `Select.serverSearch` customer picker), customers list and customer page, organisations list and organisation page, settings, not found | new ticket and customers were placeholders before; organisations is new |
| API | 33 `s.handle(` routes in `server/routes.go`: session, tickets, messages, macros (apply), CSAT, customers, organisations, users, queues, tags, SLA, views, dashboard, audit, search | none |
| Schema | 2 migrations as `[]string`, 15 `CREATE TABLE` statements in `store.go`; `users.role` has `CHECK(role IN ('agent','lead','admin'))`; `sessions`, `tickets.assignee_id` and `saved_views.owner_id` reference `users(id)`; foreign keys on; no `_txlock=immediate`; `SetMaxOpenConns(6)` | none |
| Seed | 24 staff, 160 organisations with plans `free`/`team`/`business`/`enterprise`, 2 400 customers, 10 500 tickets, about 25 000 messages; about 4 s; prepared statements in one transaction | none |
| Tests | Go only. No elm-test (`elm.json` has empty test dependencies), no browser file, no `scripts/server.mjs`, no `perf.mjs` (`scripts/` holds `run.mjs` only); `package.json` has `build`, `start`, `test`, `verify` | |
| Over the size limit | `Main.elm` 1 599, `Copy.elm` 840; `tickets.go` 909, `admin.go` 896, `server_test.go` 655 | `Main.elm` grew |
| Leftover | `apps/helpdesk/server.exe` (ignored): the orchestrator deletes it | |

What S2b means for the slices (each slice line in section 10 repeats its part):

- S5 moves the four `Page/` modules as they are and folds `Listing.elm` into
  `Api.listUrl`.
- S13 keeps `Listing`'s use of `Rule.valuesOf`; FINDINGS records that a queue filter in a
  pasted address is dropped by the first request because the choice options are not
  loaded yet: S13 fixes it (the list waits for `/api/queues` before its first request).
- S15 replaces `Page.TicketEdit`: the edit form becomes save-on-change properties, and
  the agent-entered CSAT form and its use of `POST /tickets/{id}/csat` are removed (this
  plan drops agent-entered ratings). `TestTicketEditFormAndCsat` is rewritten then: the
  edit half stays, the CSAT half moves to the demo route's test in S19.
- S17 finishes `Page.NewTicket` (it has the form and the server search; it lacks the SLA
  preview, the "New customer" modal, `LeaveGuard`).
- S21 and S37 finish `Page.Customers` and `Page.Organisations` (lists and read-only
  detail exist; forms, tabs, timeline, tiles and exports do not).

What differs from COMMON today (each fixed in S3 or S4): role ranks instead of permission
names (`opts{min: rank("lead")}`); cookie `hd_session`, `SameSite=Lax`, plain token stored;
list parameter `size` (COMMON: `pageSize`); JSON `revision` (COMMON: `version`); table
`audit` (COMMON: `audit_log` with `summary`, `idempotency_key`); idempotency key alone is
the primary key (COMMON: per user, with body hash); preferences are user columns `language`,
`theme` (COMMON: `preferences` table, `locale`/`mode`/`density`); moments are sent as
RFC 3339 text and read with `Date.posixFromIso` in `Fmt.posix` (the cross-app rule: Unix
milliseconds in fields ending `At`); no `/api/health`; one security header; demo
passwords `agent-demo-1` (COMMON: `helpdesk-<role>-<n>`); `seed(now, cfg)` without a size
flag; `time.Now()` is called in `http.go` (the server constructor) and twice in `main.go`,
and no flag fixes the clock.

In this tree (checked in `elm.json` and `ai/modules`): `Settings.encodePreferences` /
`preferencesDecoder`, `Rule.valuesOf`, `Date.posixFromIso`, `Table.money`, RECIPES recipes
10 and 11, `ai/icons.md`, and the modules `Klar.ShowMore`, `Klar.Indicator`,
`Klar.PinInput` and `Klar.TimeGrid` (the sheet's section 3 still lists the first three as
missing). No fallback for these is planned. `Table.dateTime` is exposed by `Klar.Table` in
this tree (`src/Klar/Table.elm`), but `ai/modules/Klar.Table.md` does not describe it and
FINDINGS records it as missing: tables format moments with `Table.text` and `Fmt.dateTime`
unless the lane finds `dateTime` in that doc when it reads it.

Existing `SPEC.md`: kept: the product idea, the five ticket statuses, the four priorities,
the macro placeholders, the API conventions, journeys 1-5. Changed: three roles become
five with named permissions; one SLA table per priority becomes SLA plans with business
hours, three clocks and a pause on "pending, waiting on customer" (the SPEC said "pausing
is a later decision": this plan decides it); organisation plans become `standard` /
`business` / `enterprise` (`free` and `team` map to `standard`); macros get an ordered
action list and a Norwegian body; saved views store `SavedViews.encode` JSON, not a query
string; 14 screens become 36. Dropped: the agent-entered CSAT route and form (ratings come
from the customer side only); a separate "edit ticket" form (properties are edited on the
ticket page). New: contact reasons (topics), automations, knowledge base, merge and
problem/incident links, the simulated assistant, four reports, notifications, server-side
reply drafts, the ticker and the scheduler.

Reconciled in run B5 (14 Dec): run B4 committed 04798b9 after `defc261`, from the old plan: a "my queue" screen with keyboard triage, saved views, macros, SLA policy screens and an audit log. The SLA slices (S7-S9) replace its SLA arithmetic and policy screen; the saved-view, macro and audit slices port or delete the rest, each saying which.

## 1. Product

Helpdesk is the support desk of **Tindra AS**, a fictional Bergen company that sells a
subscription-billing platform (billing portal, mobile app, API, single sign-on, webhooks,
export tool) to about 600 Nordic businesses. Sixteen support staff in six queues answer
about 75 tickets per working day (about 62 on average over the two seeded years) from
email, web form, chat and phone; an agent solves five to seven tickets a day, which fits
business billing support with long threads (the README says so). The app is measured
against Zendesk, Front, Intercom, Help Scout and Linear's triage. What those do well and
Helpdesk must also do:

1. An inbox worked by keyboard: one key per action, the next ticket selected after each,
   and a clear "the customer replied and waits for me" state.
2. SLA clocks that count business hours, pause while the desk waits on the customer, and
   show one honest "next due" per ticket.
3. Collision safety: who else is viewing or replying, and a warning when the customer
   wrote while the agent typed. A half-written reply is never lost.
4. One conversation per ticket with public replies and internal notes clearly apart,
   macros with placeholders in the customer's language, and a full history of who changed
   what.
5. Rules that do the routine work (routing, reminders, closing) with a log that shows why.
6. Views that are saved, shared and linkable, with bulk actions over "all 1 240 matching"
   that say what they will do before they do it.
7. Contact reasons: what customers write about, whether it grows, and which reasons have
   no help article.
8. Reports where the chart, the table and the ticket list behind a number agree.

Five-minute demo script. It uses seeded fixture tickets with fixed subjects (section 3,
"Demo fixtures"; `TestDemoFixtures` proves each precondition; browser case D1 walks the
steps that are built). Demo users in section 2; run with `npm start`. The step's slice is
in brackets; the README tour lists only the steps whose slices are `[x]`.

1. Sign in as Ada (agent). The dashboard opens on scope "Me": needs reply, at risk,
   solved today, my CSAT and "Due next"; the "Live" mark pulses when the ticker adds a
   ticket. [S23]
2. Press `g i`: the inbox opens on "Needs reply". The top ticket is "Charged twice for the
   November invoice" (Billing, breached). `j`/`k` move, the detail follows. Press `m`,
   type "refund", Enter: the macro fills the reply with the customer's first name.
   `Ctrl+Enter` sends and solves; the next ticket is selected; a toast offers Undo for the
   status change. Press `x`: "Take next" assigns the most urgent unassigned ticket. [S18]
3. Open "Webhook signature check fails after key rotation". In the demo menu choose
   "Simulate Jonas replying here": the banner says "Jonas Moen is replying". Start a
   reply; choose "Simulate customer reply"; Send: the new message appears above the kept
   draft with "Review" and "Send anyway". Reload the page: the draft is still there. [S16]
4. Open "SSO login loop for new employees" (pending). The SLA chip says "Paused: waiting
   on customer". The SLA tab shows plan, targets, paused business minutes and due time.
   Set it back to open: the due time has moved by the paused business minutes. [S9]
5. The Assistant pane proposes queue, priority, contact reason, tags and a reply, each
   with its reason and the similar solved tickets it used (and the article excerpt once
   S33 is built). Approve two, reject one with a reason, apply. [S35]
6. Open "Cannot download the October export": an alert says "Possible duplicate: #n,
   25 min earlier". Compare and merge. Then open the problem "Webhook deliveries delayed"
   and choose "Solve the 23 linked incidents": each customer gets the reply with their own
   name. [S31, S32]
7. Sign in as Leon (lead). Tickets, view "Breached, unassigned"; select all matching;
   bulk "Assign round robin": the preview says how many change, then they are assigned.
   Open Automations, run log: yesterday's runs with what each changed. [S13, S22] Edit
   "Pending 72 hours: remind": the rule builder shows "matches 212 tickets now". [S29]
8. Reports, SLA compliance for the last 30 days: click the Technical bar; the ticket list
   opens with the same filter and the same count. [S25] Switch to Norwegian and dark in
   the user menu; print a ticket transcript. [S24]

## 2. Roles and permissions

Five roles (COMMON 1.6: a role is a set of named permissions). Seven demo users, shown on
the sign-in page with `--demo`; passwords follow `helpdesk-<role>-<n>`.

| Role | Demo user | Email | Password |
|---|---|---|---|
| observer (read-only) | Oda Viken | `observer@helpdesk.test` | `helpdesk-observer-1` |
| agent | Ada Lindqvist | `agent@helpdesk.test` | `helpdesk-agent-1` |
| agent | Jonas Moen | `agent2@helpdesk.test` | `helpdesk-agent-2` |
| editor (knowledge and macros) | Eirin Åsheim | `editor@helpdesk.test` | `helpdesk-editor-1` |
| lead | Leon Berg | `lead@helpdesk.test` | `helpdesk-lead-1` |
| admin | Alma Strand | `admin@helpdesk.test` | `helpdesk-admin-1` |
| (deactivated agent, cannot sign in) | Vidar Wold | `vidar.wold@helpdesk.test` | `helpdesk-agent-9` |

One permission per row group; an `x` is exactly what goes into the Go map.

| Permissions | observer | agent | editor | lead | admin |
|---|---|---|---|---|---|
| `ticket.read`, `customer.read`, `kb.read`, `macro.read`, `report.read` (5) | x | x | x | x | x |
| `ticket.create`, `ticket.reply`, `ticket.note`, `ticket.update`, `ticket.assignSelf`, `macro.use`, `assist.use`, `view.save` (8) | | x | x | x | x |
| `customer.write`, `ticket.export`, `customer.export`, `kb.write`, `automation.read`, `demo.simulate` (6; the demo routes exist only with `--demo`) | | x | x | x | x |
| `kb.publish`, `macro.write`, `tag.manage` (3) | | | x | x | x |
| `ticket.assignAny`, `ticket.bulk`, `ticket.merge`, `view.share`, `customer.block`, `organisation.write`, `automation.write`, `sla.write`, `audit.read`, `customer.import`, `shift.write` (11) | | | | x | x |
| `user.manage`, `queue.manage` (2) | | | | | x |

35 named permissions (5 + 8 + 6 + 3 + 11 + 2). `TestEveryWriteNeedsItsPermission` also
asserts `len(permissions) == 35`, so this number, screen "Roles" and section 11 cannot
drift. The observer cannot export: an export of every ticket or all 9 000 customers is not
a read-only act. An agent's export contains only what the agent may see.

Per-record rules, checked in the handler:

- Queue membership (`queue_members`). A queue marked `restricted` ("Security and privacy")
  is invisible to non-members who are not admin. **Every query that reads tickets, or rows
  keyed by a ticket id, goes through one helper `visibleTickets(c)`** (a SQL condition on
  `tickets.queue_id`): lists, counts, inbox, search, exports, dashboard tiles, reports,
  notifications, the audit list, the automation run log, customer and organisation ticket
  counts, the match count, dry run and run count of an automation, `/changes`, merge target search, the assistant's "similar tickets", print data,
  attachment download, presence and message paging. A direct address answers 404.
  `TestRestrictedQueueNeverLeaks` (S10) seeds one restricted ticket with the subject
  `ZZ-RESTRICTED-7731`, walks every GET route of the route table as a non-member agent and
  as a lead, and fails if the marker or that ticket's id appears in a body. It walks the
  table, so every later route is covered without editing the test.
- Changing a ticket (`ticket.update`, reply, note) needs membership of the ticket's queue,
  or `ticket.assignAny`. A non-member gets 403 `notQueueMember`; the client shows the
  controls disabled with "You are not a member of Billing".
- `ticket.assignSelf` allows only: unassigned to me, me to unassigned. Any other change of
  assignee needs `ticket.assignAny`.
- `blocked` on a customer changes only with `customer.block`; `customer.write` without it
  gets 403 on that field change.
- A closed ticket accepts no change except a follow-up (section 3). An admin cannot
  demote or deactivate themselves (existing rule, kept). Deactivating a user returns their
  active tickets to their queues unassigned, in the same transaction, with a
  `ticket_events` row each and a notification to the queue's leads; the confirmation
  shows the count the server computed.
- A knowledge-base draft is editable by its author and by `kb.publish`.

Enforcement: route table with a permission per route, `TestEveryWriteNeedsItsPermission`
(COMMON 1.6). A forbidden user sees: no navigation entry for the area; a disabled control
with a tooltip naming the permission; on a typed address the No access page
(`StatusPage.forbidden`) naming the permission, inside the shell.

## 3. Domain model

Moments are stored as UTC RFC 3339 text in one fixed-width form,
`2006-01-02T15:04:05Z` (whole seconds, always `Z`; COMMON 1.2), so text comparison in SQL
is correct; "no value" is the empty string, and "no running clock" in `next_due_at` and
`at_risk_at` is the sentinel `9999-12-31T00:00:00Z` (sorts last without an expression).
On the wire a moment is a JSON number, Unix milliseconds, in a field whose name ends in
`At` (`createdAt`, `dueAt`, `draftSavedAt`), in answers and in request bodies
(`snoozedUntilAt`); the empty string and the sentinel are sent as `null`. This is the
format the cross-app review names for all applications; from S4 Helpdesk has no
deviation. One Go pair does it, `millis(text) *int64` and `fromMillis(int64) string` in
`server/timefmt.go`, and one Elm decoder, `Api.moment` (`Time.millisToPosix` over
`Decode.int`) with `Api.maybeMoment`; no other code converts. Calendar days stay text
(`YYYY-MM-DD`: `from`, `to`, `created_day`, holidays), the `since` cursor of
`/api/changes` is a row id, CSV exports write moments as Oslo local time
(`2006-01-02 15:04`), and the `--clock` flag takes RFC 3339 text. The desk has one
display zone, `Europe/Oslo`: `GET /api/session` returns
`zone: { name, defaultOffset, eras: [{ startMinutes, offset }] }` for the years today-2 to
today+1 (the server iterates `time.Time.ZoneBounds()`), and the client builds
`Time.customZone` from it, so SLA times and business hours are the same for every viewer
and correct across daylight-saving changes. `server/main.go` imports `_ "time/tzdata"`.
Money (an organisation's monthly recurring revenue) is integer minor units plus a
currency code.

Day and hour buckets are Oslo time and are stored, not computed in SQL: one Go function
`deriveDays(t)` writes `created_day` (`YYYY-MM-DD`), `created_hour` (0-23),
`created_weekday` (1-7, Monday 1) at insert and `resolved_day` when a ticket is solved.
The list's `from`/`to` filter, every report and every chart group by these columns, so a
chart segment and the list it links to always count the same rows.

Migrations 1-2 exist. Each slice adds its own at the end (never edits one). Columns added
to a table that has rows get a default; values that SQL cannot compute (Oslo days, SLA
due times, plan) are filled by `backfillDerived(db)`, a Go function that runs at startup
after the migrations for rows where `created_day = ''`, and is a no-op otherwise.
Tables after the last slice (+ marks a new column, NEW a new table, with the slice):

| Table | Key columns | Notes and indexes |
|---|---|---|
| `users` | id, email UNIQUE, name, role (old, CHECK of three roles; from S10 written as `'agent'` and never read), password_hash, active; + S4 `version`; + S10 `role_name` (the five roles, validated in Go), `availability` (`online`/`away`/`offline`), `capacity` INT default 25, `signature`, `last_assigned_at`; + S20 `single_key_shortcuts` INT default 1; + S27 `notification_kinds_off` (JSON array) | **Not rebuilt.** Foreign keys are on and three tables reference `users(id)`, so drop-and-rename fails. Migration: `ALTER TABLE users ADD COLUMN role_name TEXT NOT NULL DEFAULT ''; UPDATE users SET role_name = role;` |
| `sessions` | `token_hash` PK, user_id, created_at, expires_at | S4 recreates it (sessions may be dropped) |
| `preferences` NEW S4 | user_id PK, json | COMMON 1.14 |
| `queues` | id, name UNIQUE, description; + S10 `restricted` INT, `version` | six: Billing, Technical, Accounts and access, Integrations, Onboarding, Security and privacy (restricted) |
| `queue_members` NEW S10 | (queue_id, user_id) PK | index (user_id) |
| `tags` | id, name UNIQUE, color; + S30 `archived`, `version` | |
| `topics` NEW S11 | id, parent_id NULL, name, name_nb, queue_id (default queue), position | two levels: 6 product areas, 24 contact reasons; read-only in the app |
| `organisations` | id, name UNIQUE, plan (`standard`/`business`/`enterprise`; S7 maps `free`, `team` to `standard`), domain; + S11 `mrr_minor`, `currency`, `notes`, `account_manager_id`, `version` | index (plan) |
| `customers` | id, org_id, name, email UNIQUE, phone, language, created_at; + S11 `notes`, `blocked` INT, `version` | indexes (org_id), (name, id), (created_at, id) |
| `calendars` NEW S7 | id, name, zone, version | business hours |
| `calendar_hours` NEW S7 | (calendar_id, weekday 1-7, open_minute, close_minute) | several rows per weekday allowed |
| `holidays` NEW S7 | (calendar_id, date) PK, name | |
| `sla_plans` NEW S7 | id, name, position, calendar_id, match_plan (org plan or ''), match_queue_id NULL, active, version | first active plan by position that matches wins; the last plan matches everything |
| `sla_targets` NEW S7 | (plan_id, priority) PK, first_response_minutes, next_response_minutes, resolution_minutes | minutes of the plan's calendar; the old `sla_policies` table stays unread |
| `tickets` | id, subject, status, priority, queue_id, assignee_id NULL, customer_id, channel, created_at, updated_at, first_response_due, resolution_due, first_responded_at, resolved_at, csat, csat_comment; S4: `revision` renamed `version`; + S7 (one migration; S8 starts using the state columns): `org_id`, `sla_plan_id`, `next_response_due`, `next_due_at`, `at_risk_at`, `at_risk_seen_due` (the `next_due_at` for which the at-risk event was written), `sla_paused_at`, `sla_paused_minutes` INT, `first_response_breached_at`, `resolution_breached_at`, `type` (`question`/`incident`/`problem`/`task`), `waiting_on` (''/`customer`/`vendor`), `status_since`, `last_customer_message_at`, `last_agent_message_at`, `closed_at`, `reopen_count`, `csat_requested_at`, `csat_at`, `created_day`, `created_hour`, `created_weekday`, `resolved_day`; + S11 `topic_id` NULL; + S18 `snoozed_until`; + S31 `merged_into_id` NULL; + S32 `problem_id` NULL, `follow_up_of` NULL | indexes: (status, next_due_at, id), (status, at_risk_at), (status, status_since), (assignee_id, status, next_due_at), (queue_id, status, next_due_at), (customer_id, created_at), (org_id, created_at), (updated_at, id), (created_at, id), (created_day, id), (resolved_day), (topic_id, created_day), later (problem_id), (merged_into_id) |
| `ticket_tags` | (ticket_id, tag_id) PK | + index (tag_id, ticket_id) |
| `ticket_followers` NEW S15 | (ticket_id, user_id) PK | |
| `messages` | id, ticket_id, author_kind, author_id, author_name, internal, body, created_at; + S14 `via` (`email`/`web`/`chat`/`phone`/`macro`/`automation`/`assistant`), `macro_id` NULL; + S31 `original_ticket_id` NULL (merge) | index (ticket_id, id) exists; the largest table |
| `messages_fts` NEW S20 | FTS5, external content on `messages`, column `body` | kept by insert/update/delete triggers; filled once at the end of the seed with `INSERT INTO messages_fts(messages_fts) VALUES('rebuild')` |
| `drafts` NEW S14 | (user_id, ticket_id) PK, body, internal, updated_at | one reply draft per person per ticket; deleted when the reply is sent |
| `ticket_events` NEW S10 | id, ticket_id, at, actor_id NULL, actor_name, kind, from_value, to_value, cause (''/`macro:<id>`/`automation:<id>`/`merge`/`assistant`) | kinds: `created`, `status`, `priority`, `queue`, `assignee`, `type`, `topic`, `tag.add`, `tag.remove`, `sla.atRisk`, `sla.breached`, `sla.paused`, `sla.resumed`, `sla.met`, `merged`, `linked`, `snoozed`, `csat`; indexes (ticket_id, id), (kind, at) |
| `macros` | id, name UNIQUE, body (English), internal, updated_at; + S28 `description`, `queue_id` NULL (visible to all when NULL), `active`, `usage_count`, `version`; the old `set_status`, `set_priority`, `add_tag_id`, `assign_to_me` columns are read until S28 copies them into `macro_actions` | |
| `macro_bodies` NEW S28 | (macro_id, locale) PK, body | `en` is required, `nb` optional |
| `macro_actions` NEW S28 | (macro_id, position) PK, kind, value | kinds as automation actions below, without `sendReply` and `notify` |
| `saved_views` | id, owner_id, name, shared, created_at; + S13 `key` UNIQUE, `json` (`SavedViews.encode` of one view), `params` (the list parameters `Api.listUrl` made, for the inbox, S40), `pinned` INT, `system` INT, `position`, `version`; `query` no longer read | index (owner_id) |
| `notifications` NEW S19 | id, user_id, kind, ticket_id NULL, title, body, at, read_at, dismissed_at | index (user_id, id) |
| `automations` NEW S22 | id, name, description, kind (`trigger`/`time`), event, combinator (`all`/`any`), conditions JSON (wire format, 6), rule_json (what `Rule.encode` gave, kept only so the builder reopens exactly), position, active, run_count, last_run_at, version | |
| `automation_actions` NEW S22 | (automation_id, position) PK, kind, value | |
| `automation_runs` NEW S22 | id, automation_id, ticket_id, at, outcome (`applied`/`skipped`/`failed`), detail, changes JSON (`[{field, from, to}]`), period_key | UNIQUE (automation_id, ticket_id, period_key); indexes (automation_id, id), (ticket_id) |
| `kb_categories` NEW S33 | id, parent_id NULL, name, position, version | |
| `kb_articles` NEW S33 | id, category_id, topic_id NULL, title, slug UNIQUE, body, keywords, status (`draft`/`review`/`published`/`archived`), locale (`en`/`nb`), author_id, reviewer_id NULL, review_comment, published_at, updated_at, version | indexes (category_id, status), (status, updated_at), (reviewer_id, status) |
| `kb_revisions` NEW S33 | id, article_id, version, title, body, author_name, at, note | index (article_id, version) |
| `ticket_articles` NEW S34 | (ticket_id, article_id) PK, at | which article was linked in a reply |
| `suggestions` NEW S35 | id, ticket_id, revision, kind (`queue`/`priority`/`topic`/`tags`/`reply`), before, after, rationale, sources JSON, created_at, decided_by NULL, approved NULL, reason | index (ticket_id) |
| `assist_messages` NEW S39 | id, ticket_id, user_id, role (`user`/`assistant`), body, chunks JSON, created_at | index (ticket_id, user_id, id) |
| `attachments` NEW S41 | id, ticket_id, message_id NULL, name, mime, size, bytes BLOB, uploaded_by, created_at | at most 2 MiB each, 10 per message; index (ticket_id) |
| `seed_areas` NEW S11 | name PK, version, at | which seed areas this database has (see Seed) |
| `audit_log` (renamed from `audit`, S4), `idempotency` (recreated, S4), `schema_migrations` | COMMON 1.8, 1.9 | |

Collision presence is not a table: an in-memory map on the `Server`
(`ticket id -> user id -> { mode, at, until }`), entries past `until` ignored (30 s for a
poll, longer when a demo route or the ticker sets it).

### State machine of a ticket

`new` -> `open` | `pending` | `solved`; `open` <-> `pending`; `open` | `pending` -> `solved`;
`solved` -> `open` (reopen: an agent, or a customer message within the reopen window);
`solved` -> `closed` (only the automation "Solved 4 days: close");
`closed` is final. Rules, all in the write transaction:

- `pending` needs `waiting_on` (`customer` or `vendor`); leaving `pending` clears it.
- `pending` with `waiting_on = customer` needs a public agent message on the ticket or in
  the same request; otherwise 422 `replyFirst` on field `status`. So no response clock
  runs while a ticket is paused.
- `solved` needs an assignee (the request may set "me" in the same save) and, from S11, a
  contact reason (`topic_id`; 422 on field `topic`; the inbox opens the reason picker and
  keeps the reply), and for type `incident` linked to an unsolved problem a confirmation
  flag `solveAnyway` (S32).
- The first change by an agent to a `new` ticket (assign, reply, property) makes it `open`
  unless the same request sets another status.
- A customer message on `pending` or `solved` sets `open` and increments `reopen_count`
  when it was `solved`. A customer message on `closed` creates a new ticket with
  `follow_up_of` set and a system message that links back (S32; before S32 it is refused
  with 409 `closed`).
- A merged ticket is `closed` with `merged_into_id` set and refuses every write (409
  `merged` with the target id).
- Derived, in SQL: `awaiting = 'agent'` when `status = 'new'` or
  `last_customer_message_at > last_agent_message_at`, else `'customer'`.

### SLA rules (the numbers a practitioner will check)

- Plan choice at creation and when the organisation's plan or the queue changes: the first
  active `sla_plans` row by `position` whose `match_plan` and `match_queue_id` are empty
  or equal. Seeded: "Enterprise 24/7" (calendar "Always", match_plan `enterprise`),
  "Business" (calendar "Extended": Mon-Fri 07:00-20:00, Sat 10:00-15:00, match_plan
  `business`), "Standard" (calendar "Oslo office": Mon-Fri 08:00-17:00, Norwegian public
  holidays; matches the rest).
- Norwegian public holidays, seeded for the years today-2 to today+1 on "Oslo office" and
  "Extended": 1 Jan, Maundy Thursday, Good Friday, Easter Monday, 1 May, 17 May, Ascension
  Day (Easter + 39 days), Whit Monday (Easter + 50 days), 25 Dec, 26 Dec. Easter Sunday by
  the anonymous Gregorian algorithm, in `calendar.go` with a table test (2026: 5 April;
  2027: 28 March).
- Targets in business minutes of the plan's calendar (first response / next response /
  resolution): Standard: urgent 60/120/480, high 120/240/960, normal 480/960/2700, low
  960/1620/5400. Business: 30/60/240, 60/120/480, 240/480/1440, 480/960/2880. Enterprise:
  15/30/240, 30/60/480, 120/240/1440, 240/480/2880.
- Arithmetic: `addMinutes` and `minutesBetween` step by calendar day segment, never by
  minute (the seed calls them for 30 000 tickets).
- Three clocks. First response: from `created_at`, stopped by the first public agent
  message (an internal note does not stop it; an automation's auto-reply does not either).
  A ticket created by staff with channel `phone` or `chat` has its first response met at
  creation (`first_responded_at = created_at`, event `sla.met`): the customer was answered
  live. Next response: started by every customer message after the first response, stopped
  by the next public agent message. Resolution: from `created_at` until `solved`; a reopen
  restarts it with the time spent solved counted as paused.
- Pause: while status is `pending` and `waiting_on = customer`, the resolution clock is
  paused (`sla_paused_at` set). On leaving, the business minutes between pause and resume
  are added to `sla_paused_minutes` and
  `resolution_due = addMinutes(calendar, created_at, target + sla_paused_minutes)`.
  `waiting_on = vendor` does not pause (the customer is still waiting).
- `next_due_at` = the earliest due time of the clocks that are running; the sentinel when
  none runs. `at_risk_at` belongs to the same clock:
  `addMinutes(calendar, clockStart, target + paused - max(15, target / 5))`; the sentinel
  when none runs. Both are written by `applySLA`, never at read time.
- Display state is one SQL condition per state, built by one Go function
  `slaWhere(state, now)` that the ticket list, inbox, counts, dashboard, reports,
  automation conditions and match-count all use. For active tickets (`new`, `open`,
  `pending`), in this order of precedence: `breached` = `next_due_at <= now` or
  `resolution_breached_at <> ''`; `atRisk` = `at_risk_at <= now`; `paused` =
  `status = 'pending' AND waiting_on = 'customer'`; `ok` = the rest. For solved and closed
  tickets: `missed` when a breach timestamp is set, else `met`. `remaining <= max(15,
  target / 5)` business minutes is therefore the at-risk rule, with a table test.
- Breach stamps: `applySLA` stamps `first_response_breached_at` or
  `resolution_breached_at` and writes the `sla.breached` event when it stops a clock after
  its due time. The scheduler (below) stamps running clocks that pass their due time and
  writes `sla.atRisk` once per due time (`at_risk_seen_due`). Reports compute compliance
  from these stamps, so they are right whether or not the scheduler ran in between.
- A priority change recomputes the three due times from `created_at` with the new targets.
  Editing a plan changes tickets created or re-prioritised afterwards; the lead's explicit
  action "Recalculate active tickets" (confirmation shows the count) recomputes the rest.
- JSON on every ticket: `sla: { state, clock, dueAt, remainingMinutes, running, planName }`.
  `remainingMinutes` are business minutes at the moment of the answer; the client counts
  down only while `running` is true (pure function, elm-tested).
- CSAT is the share of ratings that are 4 or 5 among all ratings, always shown with the
  response rate (ratings / requests). One Go function `csatOf(where)` feeds the dashboard
  tile, the CSAT report, the organisation page and the Agents report (a Go test proves
  they agree). Ratings come from the customer side only: the ticker and the demo route.

Expected values for `sla_test.go` (Standard plan, calendar "Oslo office", Oslo local time):

| Case | Expected |
|---|---|
| Fri 2026-12-11 16:30 + 60 | Mon 2026-12-14 08:30 |
| Fri 2027-05-14 16:30 + 60 | Tue 2027-05-18 08:30 (Mon 17 May 2027 is a holiday) |
| minutesBetween Fri 2026-03-27 16:00 and Mon 2026-03-30 09:00 | 120 (clock change on 29 March) |
| calendar "Always": Sat 2026-03-28 12:00 to Sun 2026-03-29 12:00 | 1 380 |
| pause Fri 2026-12-11 16:00, resume Mon 2026-12-14 10:00 | 180 paused minutes |
| at risk, target 60 | at 45 elapsed business minutes (15 left) |
| at risk, target 480 | at 384 elapsed business minutes (96 left) |

### The scheduler (not the ticker)

`scheduler.go`: one goroutine that always runs, with or without `--simulate`. Every 60 s
it calls `runScheduled(db, now)` in its own write transaction: (1) SLA sweep: stamp
breaches, write `sla.atRisk` / `sla.breached` events, fire their automations and
notifications; (2) when the clock hour changed since the last pass: time-based automations
(from S22); (3) snoozes that ended (from S18). No read route writes. Go tests call
`runScheduled` directly with a fixed clock. The ticker (section 6) only makes customer and
colleague activity.

### Seed

Deviations from COMMON 1.4, stated: (a) each seed area has its own stream,
`rand.New(rand.NewPCG(20260101, <area number>))`, and its own row in `seed_areas`: at
startup with `--demo` every area missing from `seed_areas` is seeded, so a slice that adds
an area (articles, automations, attachments) also fills an existing demo database. If the
`tickets` area in the database is older than the code's version, the server prints one
line, "Demo data is from an older seed: delete data/helpdesk.sqlite to get the current
company", and continues. (b) `seedSize` has a third value `midSeed` (one tenth of the
full seed, same code path), used only by Go tests; the flag accepts `small` and `full`.
(c) Seed text is English plus Norwegian customer text for customers with language `nb`;
the README says so.

| Table | Full seed | Mid (tests) | Small seed |
|---|---|---|---|
| users | 16 staff (the 7 demo users, 6 more agents, 1 more lead, 1 more admin, 1 more deactivated agent) + the "System" user | 16 | 12 |
| organisations / customers | 600 / 9 000 | 60 / 900 | 20 / 60 |
| tickets | 30 000 | 3 000 | 150 |
| messages | 102 000 (largest; mean 3.4 per ticket) | 10 000 | 590 (one ticket with 210) |
| ticket_events | 45 000 (only for tickets created in the last 12 months) | 4 500 | 500 |
| ticket_tags | 40 000 | 4 000 | 200 |
| audit_log | 6 000 (last 30 days) | 600 | 80 |
| topics / macros / tags / queues | 30 / 32 / 24 / 6 | same | same |
| notifications (S19) | 300 | 30 | 20 |
| automations / automation_runs (S22) | 11 / 4 000 (last 60 days) | 11 / 400 | 11 / 60 |
| kb_articles / kb_revisions (S33) | 56 / 150 | same | 14 / 30 |
| attachments (S41) | 400 on recent tickets | 40 | 6 |

About 235 000 rows. Budget: 15 s and 80 MB (COMMON 2.2); **25 s is accepted if the README
states the measured number** (stated deviation: the seed has twelve indexes on tickets
and business-hours arithmetic per ticket; no lane spends a run tuning it). The seed uses
prepared statements with multi-row `VALUES` in batches of 200 inside one transaction and
caches plan and calendar per (organisation plan, queue). Only the orchestrator runs the
full seed (COMMON 3.6); a lane proves the shape on `midSeed`.

Staffing: each agent is a member of 2-3 queues; "Security and privacy" has 3 members
(Leon, Alma, one agent; not Ada, not Jonas). Ada: Billing, Accounts and access. Jonas:
Technical, Integrations.

Distributions (tables at the top of `seed_tickets.go`): arrivals follow a weekday-by-hour
intensity (peak Monday 09-11 Oslo time, 6 % at weekends, almost none 23-06), 2 % growth
per month over 24 months, a December peak (+35 %) and a July dip (-40 %); the top 5 % of
organisations create 40 % of tickets; channels email 55, web 20, chat 15, phone 10;
priorities low 15, normal 60, high 20, urgent 5; types question 62, incident 28, task 8,
problem 2; 15 % of tickets sit in a queue that does not fit their topic and 10 % of active
tickets have no topic yet (so the assistant has something to propose); resolution time is
log-normal by priority; 6 % of first responses and 9 % of resolutions were breached, more
in December; 7 % reopened; CSAT asked on solve, answered by 28 %, 86 % of ratings are 4
or 5, lower on breached tickets; customers 45 % `nb`, 55 % `en`. Tickets arrive up to the
instant passed to `seedDemo`. At that instant: about 150 `new` (100 unassigned), 580
`open`, 430 `pending`, 330 `solved` not yet closed; 15-60 tickets are breached and
unassigned; Ada has 18 active tickets (6 awaiting her, 2 at risk, 1 breached); Jonas 14.
Names mix Norwegian and international ones (`Bjørn Ødegård-Sæther`, `Siobhán O'Connor`).

Content (`topics.go` and `topics_<area>.go`; data tables, not counted as code). Six
product areas with four contact reasons each (24 topics): Invoices and payments (charged
twice, refund request, invoice missing VAT number, payment failed); Subscriptions (plan
change, cancellation, proration question, trial extension); Accounts and access (SSO login
loop, password reset not arriving, user seats, two-factor lockout); API and webhooks
(webhook deliveries delayed, signature check fails, rate limit reached, API key rotation);
Exports and reports (export download fails, wrong totals in export, scheduled export
missing, CSV encoding); Mobile app (app crashes on login, push notifications missing,
receipt scan fails, app shows old data). Each topic carries: name in both languages,
default queue, default priority, keywords in English and Norwegian, tag names, article
slugs, macro name; at least 8 subject patterns with slots (invoice number, amount, plan,
error code, month); 3 customer opening lines in English and 2 in Norwegian; 2 resolution
lines in English and 1 in Norwegian. Five conversation arcs are shared by all topics
(answered at once; question and answer; vendor wait with an internal note; solved then
reopened; escalated with two internal notes), each arc line with at least 4 English and 3
Norwegian phrasings and slots for the topic's own lines. About 10 % of messages are
internal notes. System and automation lines come from `ticket_events`, not messages.
`TestSeedContentVaried`: among the 50 newest tickets of each queue no subject occurs more
than twice, and no ticket has two identical consecutive messages. The seed, the seeded
automations' keyword rules and the simulated assistant all read the same topic list.

Demo fixtures (`seed_demo.go`, written by hand, part of every seed size, subjects listed
in the README; `TestDemoFixtures` asserts each line at the seed instant):

| Fixture subject | State the test asserts |
|---|---|
| "Charged twice for the November invoice" | Billing, assigned to Ada, high, created 14:00 on the last business day before the seed day, no agent reply, contact reason "Charged twice" already set: breached and first in Ada's "Needs reply"; the macro "Refund issued" matches "refund" and sets a tag and status solved |
| "Payment failed after card renewal" | Billing, unassigned, urgent: the ticket "Take next" gives Ada |
| "Webhook signature check fails after key rotation" | Technical, assigned to Jonas, open, 4 messages: used for collision. Its first message is a customer email of 40 or more lines (a pasted log excerpt and the quoted earlier mail): used for `ShowMore` |
| "SSO login loop for new employees" | Accounts and access, assigned to Ada, pending, waiting on customer, with one public agent reply: state `paused` |
| "Cannot download the October export" (two tickets, email and web form, 25 minutes apart, same customer, same topic) | both active: the duplicate pair; 40 more such pairs are generated among active tickets |
| "Webhook deliveries delayed" (type problem) and 23 incidents "Webhooks arrive late: <organisation>" from 23 organisations | 23 active incidents, 3 of them breached; linked to the problem by S32's seed area |
| "Kassesystem: recurring sync failure" | 210 messages |
| "Refund for cancelled plan (Norwegian customer)" | customer language `nb`, Norwegian messages |

Edge cases (COMMON 1.4), each named in the README: customer with a 120-character name;
the 210-message ticket; ticket with every optional field empty; organisation with MRR 0;
ticket whose subject starts with `=SUM(`; deactivated user Vidar Wold with history; the
breached fixture; the restricted-queue marker ticket exists only in tests.

## 4. Screens

36 screens with their own route and content, plus not found and no access. Path routes
(COMMON 1.15). Every screen: `PageHeader` h1 outside the remote body, `settings` on every
component, all Remote states through the component's own remote API or `RemoteView`, retry
regions with stable ids. "T" is the tier (section 10); the last column is the slice that
builds the screen.

| # | Route | Name | Klar modules | T | Slice |
|---|---|---|---|---|---|
| 1 | `/sign-in` | Sign in | Overlay, Settings, Card, Form.Layout, Form.Submission, TextInput, PasswordInput, Alert, ListItem | 1 | S6 |
| 2 | `/` | Dashboard | Layout, Stat, Chart (combo, bar, donut, gauge), Card, Alert.stale, ListItem, SegmentedControl, Avatar | 1 | S23 |
| 3 | `/inbox`, `/inbox/:view` (`?t=<id>`) | Inbox (triage) | WorkQueue, Tabs, Shortcut, MarkdownEditor, SplitButton, Select, Toast, Badge, Avatar, Kbd | 1 | S18 |
| 4 | `/tickets` | Tickets | ServerList (Table, FilterBar, SavedViews), Rule, Menu, Modal, ConfirmDialog, MultiSelect, Link | 1 | S13 |
| 5 | `/tickets/new` | New ticket | Form, Form.Spec, Form.Layout, Select (serverSearch), Cascader, MultiSelect, LeaveGuard, DescriptionList | 1 | S17 |
| 6 | `/tickets/:id` (`/tickets/:id/assist` opens the same page with the Assistant pane) | Ticket | PageHeader, Tabs, Card, Markdown, MarkdownEditor, SplitButton, Avatar, Tag, Badge, Progress, DescriptionList, InlineEdit, Cascader, AuditLog, StateMachine, Popover, DateTimePicker, Alert, Tooltip; tier 2: AiReview, AiChat, UploadQueue | 1 | S14, S15, S16 |
| 7 | `/tickets/:id/merge` | Merge tickets | Select (serverSearch), Compare, ConfirmDialog, Alert | 2 | S31 |
| 8 | `/customers` | Customers | ServerList, FilterBar, Avatar | 1 | S21 |
| 9 | `/customers/:id` | Customer | PageHeader, Tabs, DescriptionList, Table, Timeline, Stat, InlineEdit | 1 | S21 |
| 10 | `/customers/new`, `/customers/:id/edit` | Customer form | Form, Validate, Select (serverSearch), ConflictResolver, LeaveGuard | 1 | S17 |
| 11 | `/organisations` | Organisations | ServerList, Table.money, Badge | 1 | S21 |
| 12 | `/organisations/:id`, `/organisations/:id/edit` | Organisation | PageHeader, Tabs, DescriptionList, Stat, Chart.sparkline, Table, Form, MoneyInput, ConflictResolver | 2 | S37 |
| 13 | `/kb`, `/kb/category/:id` | Knowledge base | Splitter, Tree, ListItem, Pagination, SearchInput, Badge | 2 | S33 |
| 14 | `/kb/:id` | Article | Markdown (headings as contents), Breadcrumbs, ApprovalFlow, Badge, Card | 2 | S33, S34 |
| 15 | `/kb/new`, `/kb/:id/edit` | Article editor | Form (markdownEditor side by side), TreeSelect, TagInput, LeaveGuard, ConflictResolver | 2 | S34 |
| 16 | `/kb/:id/history` | Article history | Table, Diff, Select | 2 | S34 |
| 17 | `/macros` | Macros | Table (client mode, groupBy queue), Switch, Search, EmptyState | 2 | S28 |
| 18 | `/macros/new`, `/macros/:id` | Macro editor | Form (Spec.rows), MarkdownEditor (insertTool), Markdown, SegmentedControl, Card | 2 | S28 |
| 19 | `/automations` | Automations | Sortable, Switch, Badge, Tabs, Rule.describe | 2 | S29 |
| 20 | `/automations/new`, `/automations/:id` | Automation wizard | Form (Spec.step, Form.stepper), RuleBuilder (matchCount), Spec.rows, Radio | 2 | S29 |
| 21 | `/automations/runs` | Automation run log | ServerList, Drawer, DescriptionList, Diff | 1 | S22 |
| 22 | `/sla`, `/sla/:id` | SLA plans and business hours | Accordion, DataGrid, TimePicker, Calendar, Sortable, InlineEdit, ConfirmDialog | 2 | S36 |
| 23 | `/reports/sla` | Report: SLA compliance | DateRangePicker, Chart, Table, Stat, Tabs | 2 | S25 |
| 24 | `/reports/volume` | Report: volume and contact reasons | DateRangePicker, Chart (combo, bar horizontal, heatmap), Table | 2 | S25 |
| 25 | `/reports/csat` | Report: CSAT | DateRangePicker, Chart (donut, line), Table, Stat | 2 | S38 |
| 26 | `/reports/agents` | Report: agents | DateRangePicker, Table, ToggleGroup | 2 | S38 |
| 27 | `/admin/users` | Users | ServerList, Form, Modal, Avatar | 2 | S26 |
| 28 | `/admin/users/:id` | User | PageHeader, Form, Select, MultiSelect, ConfirmDialog | 2 | S26 |
| 29 | `/admin/roles` | Roles | PermissionMatrix | 2 | S26 |
| 30 | `/admin/queues` | Queues | Table, Transfer, Switch, Drawer | 2 | S30 |
| 31 | `/admin/tags` | Tags | Table, InlineEdit, Select (withColor), Tag, Color | 2 | S30 |
| 32 | `/audit` | Audit log | ServerList, Drawer, Diff, AuditLog | 1 | S24 |
| 33 | `/settings` | Settings | Tabs, SegmentedControl, Select, Switch, Form | 1 | S24 (exists; finished) |
| 34 | `/notifications` | Notifications | NotificationCenter | 2 | S27 |
| 35 | `/search` | Search results | SearchInput, Pagination, Search.highlight, ListItem | 1 | S20 |
| 36 | `/print/ticket/:id` | Print transcript | Text, DescriptionList, Markdown | 1 | S24 |
| - | not found, no access | StatusPage | StatusPage | 1 | S5, S10 |

Tier 1 builds 16 screens (1-6, 8-11, 21, 32, 33, 35, 36 and the status pages count as
one): that is under COMMON's 24, so S25-S30 are must-build too (27 numbered screens, plus
the status pages; section 10). Only
built screens are routes and navigation entries: a slice adds its routes to `Route.elm`.

Per screen (layout; states; keys; what makes a practitioner nod):

1. **Sign in.** One card, 420 px. Demo users as a `ListItem` list under the form when
   `GET /api/demo-users` answers; a click fills both fields. Wrong password: message on the
   form, email kept. Throttle 429 shows the wait. Already in the person's language and
   mode from `localStorage`.
2. **Dashboard.** A scope `SegmentedControl` Me / My queues / All (default Me for agent
   and editor, My queues for lead and admin, All for observer), sent to every tile
   endpoint and carried by every drill-down link. Tiles, each its own `Remote` and retry:
   needs reply, at risk, breached, unassigned (not in scope Me), solved today,
   first-response compliance for 7 days as `Chart.gauge` with `thresholds` at the 90 %
   target, CSAT (30 days, with the response rate). Charts: created and solved per day with
   the backlog as a second line (`Chart.comboRemote`, 30/90 days), open tickets by queue
   stacked by priority (`barRemote`), SLA state of active tickets (`donutRemote`), backlog
   by age (stacked `barRemote` per queue: under 1 day, 1-3, 3-7, over 7 days). Lists: "Due
   next" (8 tickets by `next_due_at`), "Recent bad ratings". Scopes My queues and All add
   agent load (`Avatar` with `online`/`away`, active tickets against capacity) and, with
   `organisation.write`, the `Stat.money` tile "MRR of organisations with a breached
   ticket", linking to the organisations list with `breached=yes`. Every tile and chart
   segment links to the ticket list with that filter (`Stat.onClick`, `Chart.onSelect`),
   and the count matches. Empty database: tiles show 0 and the lists say "Nothing is due.
   New tickets appear here."
3. **Inbox.** Tabs as routes, each with a count: Needs reply (mine, `awaiting = agent`;
   the default), Mine, Unassigned in my queues, Breaching soon, Snoozed; pinned saved
   views follow as extra tabs (S40). The selected ticket is in the address (`?t=35990`),
   so reload and links keep it. `WorkQueue` list left: title `#48213 Subject`; the summary
   is a plain string in a fixed order, state word first: `Breached 3 h · Customer replied
   12 min ago · Ingrid Solheim · Nordlys AS · High` (or `You replied 2 h ago`, and `Draft`
   when the person has one). Detail right: header with badges, the last three messages
   (older ones behind "Show earlier"), the reply box, the action row; in Unassigned the
   header shows one line from the assistant when S35 is built. Keys in section 7. After an
   action the next ticket is selected (`WorkQueue.setSelected`, then focus on the queue
   region); a toast names what happened and offers Undo for status, assignee and priority
   changes. "Take next" assigns the most urgent unassigned ticket of my queues. Load more
   pages the list by 30. Empty: "Inbox zero. Take next" with the button. A ticket that
   left the tab after a refresh is reported by the queue, not silently replaced.
4. **Tickets.** `ServerList`: columns id, subject (with the customer underneath), status
   badge, priority, SLA chip (custom cell, sorts by due), awaiting, queue, assignee,
   updated; hidden by default: created, organisation, type, contact reason, channel, tags.
   Filters: status, priority, type, queue, assignee (me, nobody, a person), SLA state,
   awaiting, contact reason, tag, organisation plan, channel, created (date range), "has
   bad rating". Quick pills: Mine, Unassigned, Breached, Pending over 3 days. Saved views
   (personal, shared, locked system views) with the column layout. Bulk: assign, set
   status, set priority, add tag, apply macro, export (and round robin from S22, merge of
   exactly two from S31); "all N matching" goes to the server. Every bulk action is
   previewed by the server first: when it would send replies to customers or change more
   than 100 tickets, a `ConfirmDialog` lists the counts per effect (`consequences`) and
   asks the person to type the count (`typeToConfirm`); otherwise it applies and a toast
   offers Undo for assign, status, priority and tag (30 s). A result dialog lists skipped
   tickets with the reason. Row menu: open, open in inbox, assign to me. Query in the
   address. The count above the table is the server's total.
5. **New ticket.** Requester (`Select.serverSearch` over customers, capped at 25, with a
   "New customer" link that opens the customer form in a modal), channel, subject,
   description (Markdown), queue, contact reason (`Cascader`: area, then reason), type,
   priority, tags, assignee (attachments from S41). The right column shows the requester's
   organisation, plan, the SLA plan that will apply and the first response due time,
   recomputed by `GET /api/sla/preview` when requester, queue, channel or priority change
   (for phone and chat it says "First response: met at creation"). "Create" and "Create
   and open another". `LeaveGuard` on a dirty form.
6. **Ticket.** Header: `#id` as the h1, subject as `InlineEdit`, badges (status, priority,
   type, SLA chip), actions (Assign to me, Merge, Print, more). Under the header, in this
   order when present: collision banner ("Jonas Moen is replying", "Jonas has a draft from
   10:42", avatars), duplicate hint (S31: "Possible duplicate: #n, 25 min earlier -
   Compare and merge"), closed or merged alert. Two columns. Left: tabs Conversation /
   History / SLA / Related. Conversation: messages oldest first as cards (customer, agent
   public, internal note in the warning tone with an "Internal" badge, system and
   automation lines as compact rows), day dividers, "Show 160 earlier messages" on long
   threads (the server pages by 50 from the end). A customer message longer than 12 lines
   (a forwarded email with its quoted history) is cut by `ShowMore.lines 12` with "Show
   more" / "Show less"; the newest customer message and every agent message are shown
   whole. Composer: header line "Customer writes
   Norwegian" when so; toggle Public reply / Internal note; `MarkdownEditor`; macro picker;
   `SplitButton` "Send" with "Send and set pending (waiting on customer)", "Send and
   solve", "Send and keep open"; `Ctrl+Enter` sends with the default; Escape moves focus
   out of the editor. The text is saved as a server draft 2 s after typing stops, shown as
   "Draft saved 10:42". History: `AuditLog` from `ticket_events` and the audit trail with
   diffs. SLA: plan, calendar, the three clocks with start, target, paused minutes, due,
   met or breached, as a `DescriptionList` and a `Progress` per clock. Related: other
   tickets of the customer and the organisation, and from tier 2 linked problem or
   incidents, merged tickets, linked articles. Right column: tabs Details / Assistant
   (S35). Details: properties (status with a small `StateMachine` showing allowed next
   states, queue, assignee, priority, type, contact reason as `Cascader`, tags, followers,
   snooze), each saved on change with an Undo toast; a property 409 shows an inline
   `Alert` ("Leon set priority to High 1 min ago") with "Keep theirs" and "Apply mine";
   customer card, organisation card (plan, MRR, account manager), the customer's rating
   read-only with comment (`ShowMore.lines 3`) and time. Assistant: `AiReview` on top, `AiChat` below (S39),
   under a banner "Simulated assistant: rule-based, runs on this server, calls no outside
   service." Closed or merged: composer replaced by an alert that says why and links
   onward. Non-member: Reply disabled with "You are not a member of Billing".
7. **Merge.** Pick the target (server search within the same customer first, then all);
   `Compare` of source and target (subject, customer, status, priority, queue, assignee,
   tags, message count, created, SLA state) with "only differences"; an alert lists the
   consequences; `ConfirmDialog` with `typeToConfirm` of the target id.
8. **Customers.** `ServerList`: name with avatar, email, organisation, language, open
   tickets, last contact, created. Filters: organisation plan, language, blocked, has
   open tickets. Server CSV export.
9. **Customer.** Facts, tabs Tickets (client `Table`, this customer's tickets, at most
   200 then a link to the filtered list), Activity (`Timeline` of tickets and ratings by
   day), Notes (`InlineEdit` multiline). Stats: tickets, open, CSAT, reopen rate.
10. **Customer form.** Name, email (server rule: unique, the message lands on the field),
    phone, organisation (server search), language, notes; `blocked` only with
    `customer.block`. Version; a 409 opens the `ConflictResolver` (base, yours, theirs);
    `LeaveGuard`. This form is the app's C5, C6 and C13 form.
11. **Organisations.** `ServerList`: name, plan, MRR (`Table.money`), customers, open
    tickets, breached (30 days), CSAT (90 days), account manager. Filters: plan,
    `breached` (has an active breached ticket), account manager.
12. **Organisation.** Facts and the SLA plan that applies; tiles; a 12-month ticket
    sparkline; contacts; open tickets; edit form (plan, MRR with `MoneyInput`, account
    manager, notes) with version and 409. Changing the plan says how many active tickets
    will get another SLA plan.
13. **Knowledge base.** `Splitter`: category `Tree` with counts (filter box) and the
    article list of the selected category (title, status badge, updated, "linked in N
    tickets"); a strip "Waiting for your review" for the reviewer; search over title,
    keywords and body on the server. Observers and agents see published articles; authors
    also their drafts.
14. **Article.** Rendered Markdown, a contents list from `Markdown.headings`, status badge,
    "Content language: English", "Linked in N tickets, M solved without a reopen" (from
    `ticket_articles`), the tickets that linked it, buttons Edit, History, Submit for
    review / Archive by permission. In review: `ApprovalFlow` with one step and the named
    reviewer; the reviewer approves (publishes) or rejects with a comment.
15. **Article editor.** Title, category (`TreeSelect`), contact reason, locale, keywords
    (`TagInput`), body (`Form.markdownEditor`, side by side), revision note. Save creates
    a `kb_revisions` row. Version and 409 with the resolver.
16. **Article history.** Revisions table; pick two; `Diff.lines`; "Restore this revision"
    (creates a new revision) for `kb.publish`.
17. **Macros.** Client `Table` grouped by queue: name, description, languages, actions
    summary, used (count), active switch. Search. Empty state explains placeholders.
18. **Macro editor.** Name, description, visibility (all or one queue), public or
    internal, a language `SegmentedControl` (English required, Norwegian optional) over
    the body, placeholders as toolbar buttons (`MarkdownEditor.insertTool`), ordered
    actions (`Spec.rows`: kind + value), and a live preview in the chosen language from
    `POST /api/macros/preview` against a sample ticket. Placeholders:
    `{{customer.name}}`, `{{customer.firstName}}`, `{{agent.name}}`, `{{agent.signature}}`,
    `{{ticket.id}}`, `{{ticket.subject}}`, `{{organisation.name}}`. An unknown placeholder
    is a 422 on `body`.
19. **Automations.** Tabs Triggers / Time-based. Ordered list (`Sortable`, order is
    execution order), each row: name, a sentence from `Rule.describe`, actions summary,
    runs in 7 days, last run, active switch. Reorder saves at once with Undo.
20. **Automation wizard.** Steps: 1 When (kind, event), 2 Conditions (`RuleBuilder`, one
    level, `matchCount` from the server: "matches 212 active tickets now"; time fields are
    labelled "hours, calendar time"), 3 Actions (rows), 4 Review (the rule as a sentence,
    the actions, a dry-run table of the first 10 matching tickets with what would change).
    Server errors land on their step.
21. **Run log.** `ServerList` over `automation_runs`: time, automation, ticket, outcome,
    detail; filters automation, outcome, date. A row opens a drawer with the changes
    (field, from, to) from the run's `changes`. Before S29 the page header also lists the
    seeded automations read-only with their active state.
22. **SLA plans and business hours.** Plans in order (`Sortable`), each an accordion
    section: match rule, calendar, targets as a `DataGrid` (rows = four priorities,
    columns = three clocks in minutes, whole numbers 1-100 000, with a read-only column
    that shows the duration in words), Save bar. Calendars: weekly hours with `TimePicker`
    pairs per weekday. Holidays: a `Calendar` with `setMonths 3` and one `Calendar.dot`
    marker per holiday; picking a day (read `Calendar.value` after `update`, then
    `Calendar.clear`) toggles that date in the draft; beside it a client `Table` of the
    shown year's holidays (date, name as `InlineEdit`, remove). "Recalculate active
    tickets" with a count in the confirmation.
23. **Report: SLA.** Common report frame: `DateRangePicker` with presets (at most 731
    days; buckets are days up to 120 days, months above), queue filter, a chart, a table,
    CSV of the table (`Table.exportCsv`); chart and table come from one endpoint. Content:
    compliance per queue and priority, first response and resolution, breaches list.
24. **Report: volume.** Created, solved, backlog; by channel; heat map weekday by hour;
    "Top contact reasons" (horizontal `Chart.bar`, change against the previous period,
    each bar links to the list); from S34 a table "Reasons with many tickets and no linked
    article".
25. **Report: CSAT.** Score distribution (donut), CSAT trend, response rate, comments with
    a link to the ticket.
26. **Report: agents.** Per agent: solved, median first response (business minutes),
    one-touch share, reopen share, CSAT, assistant proposals accepted (when S35 is built).
27. **Users.** `ServerList`; create in a modal.
28. **User.** Role, availability, capacity, queues; deactivate (`ConfirmDialog` with the
    server's consequence "14 active tickets return to their queues unassigned"; sessions
    end at once).
29. **Roles.** `PermissionMatrix`, read-only: five roles, 35 permissions in groups, with a
    note that roles are fixed in this version.
30. **Queues.** Queue list; a drawer with members in a `Transfer` and the restricted switch.
31. **Tags.** Colour (`Select.withColor`), rename, archive, usage count.
32. **Audit log.** `ServerList` over `audit_log` (filters entity, action, user, date,
    text), a row opens a `Drawer` with the `Diff` of the change; server CSV export.
33. **Settings.** Tabs Profile (name, signature, availability), Appearance (language,
    mode, density, and from S20 the switch "Single-key shortcuts"), Notifications (a
    switch per kind, S27).
34. **Notifications.** The full `NotificationCenter` list.
35. **Search results.** Tickets, customers, organisations (and articles from S33) in
    sections with `Search.highlight`, paging per section.
36. **Print transcript.** Ticket facts and public messages (internal notes only with
    `?notes=1` and `ticket.assignAny`), light mode, no shell.

## 5. Signature features

**F1 SLA clocks on business hours with pause.** Behaviour, data and rules: section 3.
Server: `calendar.go` (`addMinutes`, `minutesBetween`, Easter), `sla.go` (`applySLA(t,
plan, now)` called by every handler that changes status, priority, queue or adds a
message; `slaWhere`), `scheduler.go`. UI: one chip everywhere (`Ui.slaChip`: tone and text
from `Sla.view : Posix -> Sla -> { tone, text }`: "42 min left", "Breached 3 h ago",
"Paused: waiting on customer", "Resumes Mon 08:00", "Met"); the SLA tab;
`/api/sla/preview` on the new-ticket form. Feasible: the arithmetic is Go and one pure Elm
function; display is `Badge`, `Progress`, `DescriptionList`, `Format.duration`; the minute
tick is `Settings.withNow` every 60 s.

**F2 Keyboard triage with pull assignment, undo and drafts.** `WorkQueue` gives the list,
j/k inside the list and the keyed detail; the app adds `Shortcut`s for actions and calls
`setSelected` for "next". "Take next" is `POST /api/inbox/next`: one statement
`UPDATE tickets SET assignee_id = ? ... WHERE id = (SELECT id ... assignee_id IS NULL AND
queue_id IN (my queues) AND status IN ('new','open') ORDER BY next_due_at, id LIMIT 1)
AND assignee_id IS NULL` inside the write transaction (`_txlock=immediate`), so two agents
never get the same ticket (Go test with two goroutines). Undo: the toast's action sends
the inverse `PUT` with the new version; a sent reply is not undoable and the UI does not
pretend it is. Snooze hides a ticket from Needs reply and Mine until a time or the next
customer message; the UI says snoozing does not pause the SLA. Drafts are on the server
(`drafts`), saved 2 s after typing stops, returned with the ticket, so a reload, a second
tab or a signed-out session loses nothing; the composer therefore has no `LeaveGuard`.

**F3 Collision detection.** While a ticket is open the client calls
`GET /api/tickets/{id}/presence?mode=viewing|replying` every 10 s (and at once when the
composer gets text); the answer lists the others and their draft time when they have a
draft. The reply request carries `lastMessageId`; if a newer non-system message exists the
server answers 409 `newActivity` with the new messages and stores nothing; the client
shows them above the kept draft with "Review" (default) and "Send anyway" (resends with
`force: true` and a new key). Property edits use `version` and the inline alert of screen
6. One person can show it: the demo menu (section 7) sets presence for Jonas through
`POST /api/demo/presence`, and the ticker's colleague step leaves 60 s of `viewing`
presence on the ticket it touches. Feasible: polling, `Alert.polite`, `Avatar.group`, and
the 409 path of COMMON 1.10.

**F4 Macros and automations.** Macros: body with placeholders plus ordered actions,
applied in one transaction with the reply; the picker is a `Select` with keywords inside a
`Popover` (key `m`). Applying a macro picks the body in the customer's language and falls
back to English with a visible note in the composer ("No Norwegian version: English
inserted"). Automations: `trigger` rules run inside the write transaction of the event
(`ticket.created`, `ticket.updated`, `message.customer`, `message.agent`, `sla.atRisk`,
`sla.breached`, `csat.received`); `time` rules run from the scheduler once per hour.
Conditions are data (wire format in section 6) edited with `RuleBuilder`; actions:
`setStatus`, `setPriority`, `setQueue`, `setType`, `setTopic`, `setWaitingOn`, `assignTo`,
`assignRoundRobin`, `unassign`, `addTag`, `removeTag`, `addFollower`, `addNote`,
`sendReply` (a macro, sent as "Tindra Support"), `notify` (assignee, leads of the queue,
or a user). Rules:

- An automation's own changes never trigger another automation.
- Run log key, for every kind: `period_key` of a trigger run is `<event>:<id of the
  ticket_events or messages row that caused it>`; of a time run `<status>:<status_since>`.
  UNIQUE (automation_id, ticket_id, period_key) makes a trigger fire once per causing row
  and a time rule once per status period. A time rule that does not match writes no row;
  `applied`, `failed` and round robin's "nobody eligible" (`skipped`) are logged, each
  with `changes`.
- Isolation: `SAVEPOINT auto_<id>` before an automation's actions; on an error
  `ROLLBACK TO auto_<id>`, `RELEASE`, then the `failed` row. The event's own write stands.
- Time conditions are wall-clock hours (`hoursInStatus`, `hoursSinceCustomerReply`), which
  SQL can evaluate: `status_since <= now - N hours` on index (status, status_since). The
  wizard labels them "hours, calendar time".
- Round robin: among active members of the queue with availability `online` and fewer
  active tickets than `capacity`: fewest active first, then oldest `last_assigned_at`.

Eleven seeded automations: urgent words raise priority and notify leads; billing words
route to Billing; enterprise organisations get tag `vip`; auto-reply outside business
hours (in the customer's language); round robin on new tickets in Technical; "Pending 72
hours: remind"; "Pending 7 days: solve" with a note; "Solved 4 days: close"; a rating of 2
or less notifies leads and tags `follow-up`; SLA at risk notifies the assignee; Norwegian
customers get tag `norsk`.

**F5 Merge, duplicates, problems and incidents, follow-ups.** Merge: the source's messages
move to the target (`ticket_id` changed, `original_ticket_id` kept; attachments follow
when S41 is built), ordered by time; tags and followers are united; the source becomes
`closed` with `merged_into_id` and a system message on both sides; the target's SLA is
untouched. Refused (409 with a code and a sentence): same ticket, source already merged,
target closed or merged, different customers without `confirmDifferentCustomer`. Not
undoable, so the confirmation types the target id. Duplicate hint: the ticket answer
carries `possibleDuplicate` when the customer has another active ticket with the same
topic created within 2 hours. Problem and incidents: an incident may link to a problem;
solving the problem offers "Solve the 23 linked incidents with this reply" (one
transaction, one public message per incident with the customer's own name through the
placeholders and in the customer's language when the macro has it). Follow-up: a customer
message on a closed ticket creates a linked new ticket.

**F6 Simulated assistant.** `assist.go`, deterministic, no network. Triage proposals for a
ticket: match the subject and the last customer message against the topic keywords
(English and Norwegian); propose queue, priority (urgent words, enterprise plan), contact
reason, tags and a reply built from the topic's macro; each proposal has a rationale
("Matched 'refund', 'charged twice': Billing. 3 similar tickets were solved with macro
'Refund issued'.") and sources: the three most recent solved tickets of the same contact
reason with their links, and the macro. S35 needs nothing from the knowledge base; when
S33 is built after it, S33 adds the best published article of the contact reason as one
more source (excerpt and address) and a link line in the proposed reply. The agent approves or rejects each in `AiReview` (a rejection
needs a reason); approved ones are applied in one transaction with the ticket's version;
decisions are stored and counted in the Agents report. It sits beside the conversation (a
tab of the ticket's right column), not on a page of its own; `Shift+.` approves all
proposals of the ticket in one request. Chat (S39): `AiChat` with intents by keyword:
summarise, find similar tickets (answer embeds a list through `AiChat.content`), draft a
reply ("Use as reply" puts it in the composer), explain the SLA, and a help answer for
anything else. "Streaming": the server cuts the answer into 3-8 chunks; the client polls
`GET /api/assist/runs/{id}?after=n` every 400 ms and appends to the same message; Stop
cancels. Every surface carries the "Simulated" label.

## 6. Server

Routes (all under `/api`; "key" = needs an Idempotency-Key; every write validates the body
fields named and answers the changed record; the last column is the slice that adds or
finishes the route). Read routes need a session. No read route writes to the database.

| Method and path | Permission | Key | Validates / does | Slice |
|---|---|---|---|---|
| `GET /health` | none | | COMMON 1.7 | S3 |
| `POST /session`, `DELETE /session`, `GET /session`, `PUT /preferences`, `GET /demo-users` | none / session | no / yes | COMMON 1.5; `GET /session` adds `permissions`, `preferences`, `queues` (mine), `zone` (S8), `profile` (signature, availability, `singleKeyShortcuts`, `notificationsOff`) | S4 |
| `PUT /me` | session | yes | name 1-80, signature up to 500, availability, `singleKeyShortcuts`; from S27 `notificationsOff`: known kinds only | S20 |
| `GET /roles` | `ticket.read` | | the permission table | S10 |
| `GET /counts` | session | | counts for the inbox tabs and the navigation, through `visibleTickets` | S10, S18 |
| `GET /changes?since=` | session | | COMMON 1.17; entities `ticket`, `notification`, `article` | S19 |
| `GET /tickets`, `GET /tickets/export.csv` | `ticket.read`, `ticket.export` | | list contract below | S13 |
| `POST /tickets` | `ticket.create` | yes | customer exists and not blocked, subject 3-200, description 1-20 000, queue, topic (a reason, optional), type, priority, tags exist and not archived, assignee active and member of the queue; attachment ids mine (S41) | S17 |
| `GET /tickets/{id}` | `ticket.read` | | ticket with `sla`, `awaiting`, last 50 messages, counts, followers, `allowed` (actions this user may take, with the reason when not), my `draft`, trail; later `possibleDuplicate`, links | S14 |
| `GET /tickets/{id}/messages?before=` | `ticket.read` | | 50 older messages | S14 |
| `PUT /tickets/{id}` | `ticket.update` | yes | `version`; state machine; assignment rule; membership; 409 `conflict` with `current` | S8, S15 |
| `POST /tickets/{id}/messages` | `ticket.reply` or `ticket.note` | yes | body 1-20 000, `internal`, `status` after sending (optional), `waitingOn`, `macroId`; from S16 `lastMessageId`, `force`, 409 `newActivity`; from S34 `articleIds`; deletes my draft | S14, S16 |
| `PUT /tickets/{id}/draft` | `ticket.reply` | yes | body up to 20 000, `internal`; an empty body deletes the draft | S14 |
| `GET /tickets/{id}/presence?mode=` | `ticket.read` | | records presence in memory, lists others (memory only; not audited; stated deviation) | S16 |
| `POST /tickets/{id}/macros/{macro}` | `macro.use` | yes | renders in the customer's language and applies; `preview: true` returns the rendered body, the language used and the changes without writing | S14 (exists) |
| `POST /tickets/{id}/followers` | `ticket.update` | yes | user ids, active | S15 |
| `POST /tickets/{id}/snooze` | `ticket.update` | yes | `snoozedUntilAt` (milliseconds) in the future, at most 30 days; null clears | S18 |
| `GET /inbox?view=needsReply|mine|unassigned|breaching|snoozed|<view key>` | `ticket.read` | | 30 per page by `next_due_at, id`, with the last customer message as preview, `awaiting`, `hasDraft`; a view key applies the saved `params` through the list builder (S40) | S18 |
| `POST /inbox/next` | `ticket.assignSelf` | yes | F2; 200 with the ticket or 200 `{ "ticket": null }` | S18 |
| `POST /tickets/bulk` | `ticket.bulk` | yes | target `{ ids }` or `{ filter, except }` (same parameters as the list); action one of `assign`, `status`, `priority`, `addTag`, `macro` (+ `roundRobin` from S22); `preview: true` answers `{ wouldChange, wouldSendReplies, skipped }` and writes nothing; at most 5 000 tickets; answers `{ changed: [ids], skipped: [{ id, reason }] }` | S13 |
| `GET /views` | `view.save` | | own + shared by others (as locked) + system views (locked) | S13 |
| `POST /views`, `PUT /views/{key}`, `DELETE /views/{key}` | `view.save` (shared needs `view.share`) | yes | driven by `SavedViews.changes`; name 1-60, unique per owner; `json`, `params`, `pinned` (at most 5 per user); 403 on a view that is not mine or is a system view | S13 |
| `GET /sla/plans`, `GET /calendars`, `GET /sla/preview?customer=&queue=&priority=&channel=` | `ticket.read` | | plan, calendar and due times that would apply | S7, S8 |
| `PUT /sla/plans/{id}`, `PUT /sla/plans/order`, `POST /sla/recalculate`, `PUT /calendars/{id}` | `sla.write` | yes | targets whole 1-100 000, first response <= resolution; hours do not overlap within a day, open < close; holidays unique; version | S36 |
| `GET /search?q=&kind=&page=` | `ticket.read` | | 10 per kind for the palette, paged per kind for the page; messages through FTS5 with the text passed as one quoted string | S20 |
| `GET /customers`, `GET /customers/export.csv`, `GET /customers/{id}` | `customer.read` / `customer.export` | | list contract; ticket counts through `visibleTickets` | S21 |
| `POST /customers`, `PUT /customers/{id}` | `customer.write` (`blocked` needs `customer.block`) | yes | name 1-120, email format and unique, organisation exists, language `en`/`nb`, version | S17 |
| `GET /organisations`, `GET /organisations/{id}` | `customer.read` | | list contract; filter `breached` | S21, S37 |
| `PUT /organisations/{id}` | `organisation.write` | yes | plan, MRR 0 or more in its currency, account manager active, version; answers `slaPlanChanges: n` and re-plans active tickets | S37 |
| `GET /topics` | `ticket.read` | | the two-level list | S11 |
| `GET /macros` | `macro.read` | | active macros visible to the user's queues | exists |
| `POST /macros`, `PUT /macros/{id}`, `DELETE /macros/{id}`, `POST /macros/preview` | `macro.write` | yes | name unique, placeholders known in every body, actions valid; delete refused while an automation uses it (409 `inUse`) | S28 |
| `GET /automations`, `GET /automations/{id}`, `GET /automation-runs` | `automation.read` | | run log is a paged list (automation, outcome, date) | S22 |
| `POST /automations`, `PUT /automations/{id}`, `DELETE /automations/{id}`, `PUT /automations/order`, `POST /automations/match-count`, `POST /automations/dry-run` | `automation.write` | yes | event fits kind; conditions use known fields and operators; 1-10 actions; a `time` rule needs an `hoursInStatus` or `hoursSinceCustomerReply` condition | S22 (create, update, active switch), S29 (order, match-count, dry-run) |
| `GET /dashboard/{tile}?scope=&days=` (tiles: `counts`, `compliance`, `csat`, `flow`, `byQueue`, `slaStates`, `backlogAge`, `dueNext`, `badRatings`, `agentLoad`, `mrrAtRisk`) | `ticket.read` (`mrrAtRisk`: `organisation.write`) | | scope `me`/`queues`/`all`; `days` 7/30/90 | S23 |
| `GET /reports/sla`, `/reports/volume` | `report.read` | | `from`, `to` (at most 731 days; monthly buckets above 120), `queue` | S25 |
| `GET /reports/csat`, `/reports/agents` | `report.read` | | same | S38 |
| `GET /audit`, `GET /audit/export.csv` | `audit.read` | | COMMON 1.9; rows about a ticket through `visibleTickets`, about a queue through `visibleQueues` | S24 |
| `GET /print/ticket/{id}` | `ticket.read` | | the print page's data | S24 |
| `GET /users` | `ticket.read` (id, name, role, availability only) / `user.manage` (paged list with email, queues) | | | exists, S26 |
| `GET /users/{id}`, `POST /users`, `PUT /users/{id}` | `user.manage` | yes | email unique, role, self-demotion refused; deactivation unassigns in the same transaction and answers `unassigned: n`; `GET /users/{id}` carries `activeTickets` | S26 |
| `GET /queues`, `GET /tags` | `ticket.read` | | | exists |
| `PUT /queues/{id}`, `PUT /queues/{id}/members`, `POST /tags`, `PUT /tags/{id}` | `queue.manage` / `tag.manage` | yes | | S30 |
| `GET /notifications`, `POST /notifications/read`, `POST /notifications/dismiss` | session | yes | own rows only | S19 (list), S27 |
| `POST /tickets/{id}/merge` | `ticket.merge` | yes | F5 | S31 |
| `POST /tickets/{id}/link` | `ticket.update` | yes | `problemId` (a ticket of type problem, not closed) or null | S32 |
| `POST /tickets/{id}/solve-incidents` | `ticket.bulk` | yes | body of the public reply; solves linked active incidents | S32 |
| `GET /kb/categories`, `GET /kb/articles`, `GET /kb/articles/{id}` | `kb.read` | | drafts only for the author and `kb.publish` | S33 |
| `POST /kb/categories`, `PUT /kb/categories/{id}` | `kb.publish` | yes | name, parent not a descendant | S34 |
| `POST /kb/articles`, `PUT /kb/articles/{id}` | `kb.write` | yes | title 3-160, body 1-50 000, category, locale, version; author or `kb.publish` | S34 |
| `POST /kb/articles/{id}/status` | `kb.write` (to review, with `reviewerId` of a user with `kb.publish`) / `kb.publish` (approve, reject with a comment, archive) | yes | allowed transition; only the named reviewer or a lead/admin decides | S34 |
| `GET /kb/articles/{id}/revisions`, `POST /kb/articles/{id}/restore` | `kb.read` / `kb.publish` | yes | | S34 |
| `GET /tickets/{id}/suggestions`, `POST /tickets/{id}/suggestions` (generate), `POST /tickets/{id}/suggestions/decisions` | `assist.use` | yes | decisions `[{ id, revision, approved, reason }]` (one request may approve all); stale revision is 409 | S35 |
| `GET /tickets/{id}/assist`, `POST /tickets/{id}/assist` (ask), `GET /assist/runs/{id}?after=`, `DELETE /assist/runs/{id}` | `assist.use` | yes | question 1-2 000 | S39 |
| `POST /attachments`, `GET /attachments/{id}` | `ticket.reply` / `ticket.read` | yes | `s.upload` of COMMON 1.8: this one write is `multipart/form-data`, capped at 2 MiB by `MaxBytesReader`; the idempotency body hash is SHA-256 of the parts (field name, file name, bytes), not of the raw body; name, mime from a whitelist; download checks ticket visibility and sends `Content-Disposition` (inline only for PNG and JPEG) | S41 |
| `POST /demo/customer-reply`, `POST /demo/new-ticket`, `POST /demo/presence` (`{ ticketId, userId, mode, seconds }`), `POST /demo/csat` | `demo.simulate`, registered only with `--demo` | yes | use the same functions as the ticker; presence writes the in-memory map | S16 (customer-reply, presence), S19 (new-ticket, csat) |

List contract: COMMON 1.12. Ticket list sort keys: `id`, `subject`, `status`, `priority`
(rank), `due` (`next_due_at, id`: the sentinel puts tickets without a running clock last
on the index), `created`, `updated`, `customer`, `assignee`, `queue`; default
`updated desc`. Filters: `status`, `priority`, `type`, `queue`, `assignee` (ids, `me`,
`none`), `sla` (`breached`, `atRisk`, `paused`, `ok`, through `slaWhere`), `awaiting`
(`agent`, `customer`), `topic` (a reason id, or an area id for all its reasons), `tag`,
`plan`, `channel`, `customer`, `organisation`, `problem`, `rating` (`bad`), `from`/`to` on
`created_day`. `q` searches subject and `#id`. Every ticket query starts from
`visibleTickets(c)`. Client mapping: `Api.listUrl` turns a `ServerList.Request` into
these; filter-bar fields are `Rule.bareField` choice fields restricted with
`Rule.withOperators [ Is, IsAnyOf ]`, read with `Rule.valuesOf` (S2b's `Listing.url`
does this already; S5 moves it into `Api.listUrl`).

Automation condition wire format (app-owned; Go never parses Klar's rule JSON):
`{ "combinator": "all"|"any", "conditions": [ { "field", "op", "values": [..] } ] }`.
Fields: `status`, `priority`, `type`, `queue`, `topic`, `channel`, `assignee`
(`none`/id), `tag`, `orgPlan`, `customerLanguage`, `slaState`, `subject`,
`lastCustomerMessage`, `csatScore`, `hoursInStatus`, `hoursSinceCustomerReply` (both
wall-clock hours), `businessHours` (`inside`/`outside` the ticket's SLA calendar at the
moment of the event). Operators: `is`, `isNot`, `isAnyOf`, `isNoneOf`, `contains`,
`notContains`, `lessThan`, `greaterThan`, `isEmpty`, `isNotEmpty`. The client builds the
`RuleBuilder` fields with `withOperators` limited to these and `maxDepth 1`, converts its
`Rule` to the wire format in `Api/Automations.elm` (elm-tested both ways) and also sends
`ruleJson`. `match-count` compiles every field except `lastCustomerMessage` and
`businessHours` to SQL over active tickets (`slaState` through `slaWhere`) and evaluates
those two in Go on the SQL result (cap 5 000 tickets).

Validation errors: COMMON 1.11; rows are `actions.0.value`. Concurrency: `version` on
tickets, customers, organisations, articles, macros, automations, plans, calendars, users,
queues, tags, views; `ConflictResolver` is shown on the customer form (case C6), the
organisation form and the article editor; a ticket property conflict is the inline alert
of screen 6. Transactions: every rule of sections 3 and 5 runs inside the write wrapper's
transaction; automations of an event run in the same transaction, each inside its own
savepoint.

Clock: `--clock <RFC 3339>`, the flag name the cross-app review gives all ten
applications. It is honoured only together with `--demo`: without `--demo` the server
refuses to start with one line that says so (`TestClockNeedsDemo` runs the flag parser),
so a real desk can never run on a false clock. With it `c.now()` is the given instant
plus the time since start; the seed's `today` and the ticker follow it. `scripts/server.mjs`
starts the browser server with `--clock 2026-12-09T10:30:00+01:00` (a Wednesday inside
business hours), so SLA states in browser cases are the same on every run and at every
hour. Go tests set `srv.now` directly.

Ticker (`--simulate`, COMMON 1.17). One step picks by weight, scaled by the arrival
intensity of the current Oslo hour with a floor of 0.3 (so something happens every few
steps at any hour): a new ticket from a seeded customer (30); a customer reply on a
pending or solved ticket (20); a seeded colleague takes (10), replies to (10) or solves
(18) a ticket not assigned to a demo user, leaving 60 s of `viewing` presence; a CSAT
answer on a solved ticket (12). It never touches a ticket a signed-in person changed in
the last 10 minutes except with a customer reply. `TestSimulateKeepsInvariants` runs 300
steps and checks: every active ticket has `next_due_at` and `at_risk_at` consistent with
its clocks, no closed ticket changed, no ticket assigned to a deactivated user, the
`automation_runs` unique key held, and the number of active tickets changed by less than
10 %. Catch-up (stated deviation: it adds rows to an existing `--db` at startup): with
`--demo --simulate`, when the newest ticket is older than 2 hours, `demoCatchUp(store,
now)` replays `simulateStep` and `runScheduled` on a stepped clock from that instant to
now, at most 14 days and 4 000 steps, before listening; beyond the cap it prints one line
telling the person to delete `data/helpdesk.sqlite`. Go test: after a 5-day gap fewer
than 15 % of active tickets are breached and yesterday has arrivals. The client polls
`/api/changes` every 10 s.

Export: tickets, customers and audit as server CSV (COMMON 1.18); report tables and the
macro list through `Table.exportCsv`. Print: the ticket transcript. No import in the
numbered slices (stretch X1).

Budgets: COMMON 2.6 (server start 2 s on an existing database, not counting a catch-up),
plus: `GET /inbox` 100 ms, `GET /tickets/{id}` 80 ms on the 210-message ticket,
`POST /tickets/{id}/messages` with three automations 150 ms, any dashboard tile 200 ms, a
report over 731 days 300 ms, `/search` 250 ms. `TestListBudgets` and
`TestDefaultListsUseIndexes` (full seed, orchestrator) cover tickets, inbox, customers,
organisations, audit, automation runs.

## 7. Cross-cutting

- Languages: COMMON 1.13. `Copy.elm` exists as functions; it is split into `Copy/<Area>`.
  Status, priority, type, channel, event kinds, audit actions, automation fields and
  actions are codes translated in `Copy`. Topics carry both names. Seeded content
  (articles) stays in its own language; the UI says "Content language: English" on an
  article. Macro bodies and the auto-reply exist in both languages for the 12 most used
  macros.
- Theme `Theme.plum`; mode and density from preferences (COMMON 1.14) with
  `Settings.encodePreferences` / `preferencesDecoder`. The preferences JSON holds only
  the nine tokens; `singleKeyShortcuts` and `notificationsOff` are profile fields
  (`PUT /me`).
- Shortcuts (`Shortcut`, one list in `src/Keys.elm`, shown by `ShortcutHelp` on `?`).
  Global: `Mod+K` palette, `/` focus the list's search, `g d` dashboard, `g i` inbox,
  `g t` tickets, `g c` customers, `g k` knowledge base, `g r` reports, `c` new ticket. In
  the inbox and on a ticket: `j`/`k` next/previous, `a` assign to me, `u` unassign, `r`
  reply, `n` note, `m` macro, `l` tags, `p` set pending, `s` solve, `z` snooze, `x` take
  next; later `i` article (S34), `.` assistant, `Shift+.` approve all (S35); `Mod+Enter`
  send. Rules from `ai/modules/Klar.Shortcut.md`:
  - `Mod+Enter` is a key of the reply box (`MarkdownEditor.onCtrlEnter`, since R1), not a shortcut of the
    page: a page-level one sent a stored draft that was not on the screen.
  - `g` starts sequences, so `g` is never a single-key shortcut.
  - `WorkQueue` handles `j`/`k` itself while focus is in its list and prevents the
    default, which makes the app's shortcut ignore that press. The app-level `j`/`k` (for
    the detail pane and the ticket page) compute the neighbour in the loaded list and
    call `WorkQueue.setSelected`; J1 asserts that one `j` moves one row. After an action:
    `setSelected`, then focus the queue region.
  - Escape in the composer moves focus to the selected queue row (or the ticket header).
  - elm-test `ShortcutTest`: `Shortcut.conflicts Keys.all == []`; every slice that adds a
    key keeps it green.
  - The profile switch "Single-key shortcuts" (WCAG 2.1.4): when off, only `Mod`
    combinations, sequences are off too, the palette remains, and `ShortcutHelp` says so.
- Command palette: navigation, actions ("New ticket", "Take next", "Switch to Norwegian",
  "Dark mode"), command words with an argument (`assign <name>`, `macro <name>`,
  `status <name>`, later `merge <id>`; active on a ticket), and a remote section per kind
  from `/api/search` (tickets by id or subject, customers, organisations, articles),
  ticketed.
- Demo menu: a `Menu` in `AppShell.actions`, shown only when `/api/demo-users` answered
  (so only with `--demo`) and the user has `demo.simulate`: "Simulate new ticket",
  and on a ticket "Simulate customer reply", "Simulate Jonas replying here", "Simulate a
  customer rating". Each calls its `/api/demo/...` route.
- Saved views: tickets list (rule, query, layout); system views are locked; a view also
  stores its server parameters and may be pinned to the inbox (S40).
- Notifications: bell in `AppShell.actions`: a `Button.iconOnly` wrapped in
  `Indicator.count` (unread count, `Indicator.max 99`, tone Danger, `Indicator.ariaLabel`
  "3 unread notifications" in both languages; always drawn, also at zero, so the button
  keeps focus when the count changes), `NotificationCenter` in a `Popover`, full page.
  `Badge.count` stays where a count stands in a row of text (inbox tabs, `SideNav`).
  Kinds: assigned to you, customer replied, SLA at risk, SLA
  breached, bad rating, review requested, tickets returned to the queue, automation failed
  (leads). Before S27 the bell shows the count and links to nothing more than a popover
  list; the full centre arrives with S27.
- Audit: every write; the ticket's History tab; the audit page.
- Unsaved changes: `LeaveGuard` on the forms (5, 10, 12, 15, 18, 20). The composer has
  none: its text is a server draft.
- Accessibility: COMMON 2.8. Internal notes are marked by text and badge, not by colour
  alone; the SLA chip always carries text; collision notices are a polite live region
  (`Alert.polite`); single-key shortcuts can be turned off.
- Responsive floor 390 px: the inbox shows the list, and the detail on selection; the
  ticket's right column moves under the conversation; tables scroll in their container.
- Errors: 401 to sign-in keeping route and drafts; 403 No access or a toast for an
  action; 404 `StatusPage.pageNotFound` inside the shell; 409 by code (`conflict`:
  resolver on forms, inline alert on ticket properties; `newActivity`: review;
  `merged`/`closed`/`inUse`: an alert with a link or a toast); 422 on fields
  (`replyFirst` on status, `topic` on solve); 500 and offline as retryable failures with
  the draft kept; an offline banner (`Alert.banner`) after two failed polls.

## 8. Klar coverage

| Module | Where |
|---|---|
| Klar, Settings, Locale, Theme, Layout, Card, Text, Icon, Remote, RemoteView, Format, Ids | everywhere |
| AppShell, SideNav (with counts), PageHeader, Breadcrumbs, Tabs, Link, Menu | frame, all pages |
| CommandPalette, Shortcut, ShortcutHelp, Kbd, Toast, Tooltip, Popover | section 7 |
| WorkQueue | inbox (best showcase) |
| ServerList, Table, FilterBar, SavedViews, Rule | tickets (best showcase of saved views with layout and per-view saves), customers, organisations, audit, runs, users |
| RuleBuilder | automation wizard (best showcase with a server match count) |
| Form, Form.Spec, Form.Layout, Form.Submission, Form.Check, Validate, LeaveGuard | forms 5, 10, 12, 15, 18, 20 |
| ConflictResolver | customer form, organisation form, article editor |
| MarkdownEditor, Markdown | composer, macros (insertTool for placeholders), articles (best showcase) |
| ShowMore | long customer messages in the conversation (S14); the rating comment on the ticket |
| TextInput, TextArea, PasswordInput, NumberInput, SearchInput, TagInput, InlineEdit, Checkbox, Switch, Radio, SegmentedControl, ToggleGroup | forms, settings, reports |
| Select, MultiSelect, TreeSelect, Cascader, Transfer | pickers, contact reason (area then reason), article category, queue members |
| Date, DatePicker, DateRangePicker, TimePicker, DateTimePicker, Calendar | reports, business hours, snooze, holidays |
| DataGrid | SLA targets |
| Tree, Splitter, Pagination, ListItem, Accordion, Sortable, DescriptionList | knowledge base, automations, SLA |
| Stat (with money), Chart (line, bar, combo, donut, gauge, heatmap, sparkline), Progress | dashboard, reports, SLA tab |
| Badge, Tag, Color, Avatar, Alert, Skeleton, EmptyState, ErrorState, StatusPage | everywhere |
| Timeline, AuditLog, Diff, Compare, StateMachine | customer, ticket history, audit, article history, merge, ticket status |
| ApprovalFlow | article review |
| Modal, Drawer, ConfirmDialog, Overlay | dialogs; bulk confirmation with consequences |
| NotificationCenter, Indicator | bell (`Indicator.count` on the icon button) and page |
| PermissionMatrix | roles |
| AiReview, AiChat | assistant pane: `AiReview` in S35, the first slice after the required ones; `AiChat` in S39. No other application plans `AiChat`, and only Harbor's tail has `AiReview` |
| Money, MoneyInput | organisation MRR, "MRR with breached tickets" tile |
| SplitButton, Button | composer |
| FileDrop, UploadQueue | attachments (S41) |

About 100 modules when tier 2 is complete; tier 1 alone uses about 60 (`ShowMore` and
`Indicator` among them). Not used, on
purpose: `Kanban` (a status board is not how a support desk works; Tracker and Fleet show
it), `CommentThread` (no public/internal distinction), `TimeGrid` (the agent rota is
workforce management, shown by Fleet, Campus, Pulse and Northstar; stretch X3),
`Workflow*`, `Budget`, `Recurrence`.

Library gaps (request to `HANDOFF-B.md`; fallback so no slice is blocked):

| Need | Request | Fallback in the app |
|---|---|---|
| Inbox rows with an SLA chip, avatar and priority mark | `WorkQueue` rows with leading and meta parts, or a tone per row (`title` and `summary` are plain strings today). This is the consolidated request of INDEX section 6, first entry (seven applications ask for it; it adds keys on the selected item, `onKey`). **The S3 lane still puts it in its report under LIBRARY**, worded as there and naming that entry, so track A can answer before S18 | plain strings in the fixed order of screen 3, state word first; badges in the detail header; page-level `Shortcut`s on `WorkQueue.selected` (section 7); S18 greps `ai/modules/Klar.WorkQueue.md` for a new attribute first |
| Insert a macro or article link at the cursor of the composer | `MarkdownEditor` insert of text chosen at run time (`insertTool` inserts a fixed text only) | append to the end with a blank line; replace when the editor is empty |
| A conversation view (public and internal messages, system lines) | a thread component with message kinds | `Card` per message + `Markdown` + `Avatar`, compact rows for system lines |
| Images of the app's own origin in `Markdown` | `imagesFrom` accepting a same-origin path (`imageHost` takes a host name) | S41 checks the doc; if not possible, a download link with name, type and size |
| Copy ticket link | clipboard | read-only `TextInput` in a `Popover` |
| Mentions in notes | mention autocomplete | followers `MultiSelect` |

## 9. Tests

Go (tier 1: 60+ functions; all tiers: 95+; files per area, none over 600 lines; the slice
that adds each group is in brackets):

- Common [S3, S4]: `TestHealth`, `TestSecurityHeaders`, `TestMigrations` (fresh; reopen;
  a database made by the committed code at migration 2 with one user, one session and one
  ticket migrates to the last version with the rows intact: kept green by every slice),
  `TestEveryWriteNeedsItsPermission` (also the count 33 from S10), `TestEveryRouteHasATest`,
  idempotency (4), sessions (deactivated user, throttle, expiry), `TestListInjection`
  (also an FTS query with quotes and operators from S20), `TestNorwegianMessages`,
  `TestEveryWriteIsAudited`, `TestSeedDeterministic`, `TestClockNeedsDemo` [S3],
  `TestMomentsAreMillis` [S4] (walks the JSON of every GET route of the route table: a
  key ending in `At` holds a number or null, and no string value anywhere matches
  `^\d{4}-\d\d-\d\dT`; kept green by every slice, so a later route cannot send text).
- `sla_test.go` [S7]: `TestAddMinutesSkipsNightsAndWeekends`, `TestAddMinutesSkipsHoliday`,
  `TestMinutesBetweenAcrossDaylightSaving`, `TestAlwaysCalendarIsWallClock`,
  `TestEasterAndHolidays`, `TestPlanChoiceByOrganisationAndQueue`, `TestAtRiskAt` (the
  values of the table in section 3). [S8]: `TestFirstResponseStopsOnPublicReplyOnly`,
  `TestAgentCreatedPhoneTicketHasFirstResponseMet`,
  `TestNextResponseClockRestartsOnCustomerMessage`, `TestPendingOnCustomerPausesResolution`
  (180 minutes), `TestPendingOnCustomerNeedsReplyFirst`, `TestWaitingOnVendorDoesNotPause`,
  `TestReopenResumesResolution`, `TestPriorityChangeRecomputes`, `TestSlaWhereStates`
  (precedence; list total per state equals the count of tickets whose JSON state is that
  state), `TestStopAfterDueStampsBreach`, `TestSchedulerStampsBreachOnce`, `TestSlaPreview`,
  `TestTicketStateMachine` (table of allowed and refused moves), `TestSolveNeedsAssignee`,
  `TestCustomerReplyReopens`, `TestDeriveDaysOslo` (a ticket at 23:30 UTC lands on the
  next Oslo day). [S36]: `TestRecalculateActive`, `TestHolidayMovesDueAfterRecalculate`.
- Roles [S10]: `TestRestrictedQueueNeverLeaks`, `TestNonMemberCannotChange`,
  `TestAssignSelfOnly`, `TestTicketEventsWritten`, `TestCounts`. [S26]:
  `TestDeactivateUnassigns`, `TestSelfDemotionRefused`, `TestBlockNeedsPermission` [S17].
- Seed [S11, S12]: `TestMidSeedShape` (distributions within tolerance, under 5 s, runs in
  `-short`), `TestSeedEdgeCases`, `TestSeedAreasAreAdditive`, `TestSeedContentVaried`,
  `TestDemoFixtures`, `TestFullSeedNumbers` (not short; orchestrator).
- Tickets [S13]: `TestTicketListContract`, `TestTicketExportCsv`, `TestExportRespectsQueues`,
  `TestBulkByFilter`, `TestBulkPreviewWritesNothingAndEqualsResult`,
  `TestBulkSkipsAndReports`, `TestViewsPerViewWrites`, `TestViewNotMine403`.
- Messages [S14-S16]: `TestMessagePaging`, `TestInternalNoteIsNotPublic`,
  `TestSendWithStatus`, `TestDraftSaveLoadDeleteOnSend`, `TestMacroPlaceholders`,
  `TestFollowers`, `TestTicketVersionConflict`, `TestReplyNewActivity409`, `TestReplyForce`,
  `TestPresenceExpires`, `TestDemoPresence`.
- Forms [S17]: `TestCreateTicketValidation`, `TestCustomerDuplicateEmail`,
  `TestCustomerVersionConflict`.
- Inbox [S18]: `TestTakeNextIsAtomic` (two goroutines, 50 rounds), `TestInboxOrder`,
  `TestInboxNeedsReply`, `TestSnooze`.
- Live [S19]: `TestSimulateKeepsInvariants`, `TestDemoCatchUp`, `TestChangesSince`,
  `TestNotificationWriters`.
- Search [S20]: `TestSearchKinds`, `TestSearchFtsFollowsNewMessages`.
- Lists [S21]: `TestCustomerListContract`, `TestOrganisationListContract`,
  `TestCustomerExportCsv`.
- Automations [S22]: `TestConditionOperators` (table), `TestTriggerRunsInTransaction`,
  `TestTriggerFiresPerCausingRow` (two customer messages give two runs),
  `TestAutomationDoesNotTriggerAutomation`, `TestTimeRuleFiresOncePerPeriod`,
  `TestRoundRobinFairness`, `TestRoundRobinRespectsCapacity`,
  `TestFailedActionRollsBackOnlyThatAutomation`. [S29]: `TestMatchCountEqualsDryRun`,
  `TestOrderSave`.
- Dashboard and reports [S23]: `TestDashboardTilesAgreeWithList`, `TestDashboardScopes`.
  [S25]: `TestSlaReportAgreesWithList`, `TestVolumeBacklogIdentity` (backlog today =
  created - solved), `TestTopReasons`, `TestMonthlyBuckets`. [S38]: `TestCsatDefinition`
  (tile, report, organisation and agents agree), `TestAgentReport`.
- Audit and print [S24]: `TestAuditFilters`, `TestAuditExportCsv`, `TestPrintHidesNotes`.
- Tier 2: `TestMacroBodyByLanguage`, `TestUnknownPlaceholder422`,
  `TestMacroActionsApplyInOrder`, `TestMacroDeleteInUse` [S28]; `TestMergeMovesMessages`,
  `TestMergeRefusals`, `TestMergedTicketRefusesWrites`, `TestPossibleDuplicate` [S31];
  `TestSolveIncidents`, `TestClosedTicketCreatesFollowUp` [S32];
  `TestDraftVisibleToAuthorOnly`, `TestArticleSearch` [S33]; `TestArticleStatusTransitions`,
  `TestOnlyReviewerDecides`, `TestRevisionOnSave`, `TestRestoreRevision` [S34];
  `TestSuggestionsAreDeterministic`, `TestDecisionsApplyApprovedOnly`,
  `TestStaleSuggestion409` [S35]; `TestAssistIntents`, `TestAssistChunks` [S39];
  `TestInboxViewEqualsListTotal` [S40]; `TestAttachmentLimits`,
  `TestAttachmentDownloadVisibility` [S41]; `TestListBudgets`,
  `TestDefaultListsUseIndexes` [S43, orchestrator].

Elm (`tests/`, tier 1: 25+ cases, all tiers 35+): `RouteTest` (round trip of every route),
`ListUrlTest`, `SubmissionTest` (`Api.toSubmission`) [S5]; `SlaTest` (chip text and tone
for ok, at risk, breached, paused, resumes, met, missed; countdown only while running),
`ZoneTest` (custom zone from eras across both clock changes) [S9]; `ShortcutTest`
(`Shortcut.conflicts Keys.all == []`) [S18]; `FormCheckTest` (`Form.Check.roundTrip` for
each form, grown by the form's slice) [S17]; `QueueSummaryTest` (the inbox summary string)
[S18]; `AutomationWireTest` (rule to wire and back) [S29]; `PlaceholderTest` [S28];
`CopyTest` (every `Copy` function gives different text for `nb` and `en` except an
allow-list) [S42].

Browser (`scripts/browser.test.mjs`, split by area past 600 lines; C1-C16 of COMMON 4.3
plus these; each ends in an assertion on server state through `api`; the server runs with
the fixed clock of section 6). The slice that adds a case is in brackets; a later slice
extends a case only where this list says so.

- C1, T0 "ticket list shows rows" [S3]; C2, C3, C9, C10 [S6]. From S6 on, **C3 sweeps
  every navigation entry twice: English light and Norwegian dark**, so every later screen
  is checked in both without a new case. C8 [S10]; C4, C12, the CSV half of C15 [S13];
  C7 [S14]; C5, C6, C13 [S17]; C14 [S18]; C16 [S19]; C11 [S20]; the print half of C15 [S24].
- J1 Triage by keys [S18]: inbox, `j` (one row), on a case-made ticket with a contact
  reason `r`, type, `Mod+Enter` with "solve": the ticket is solved in the API; the next ticket is selected; no single key fired while
  typing.
- J2 Take next [S18]: two sessions press Take next; they get different tickets.
- J3 Macro [S14]: `m`, pick "Refund issued": the reply holds the customer's first name;
  after send the ticket has the tag and status the macro sets. Same case, first step
  (read only, on the fixture "Webhook signature check fails after key rotation"): the
  first message is cut with a "Show more" button; pressing it shows the message's last
  line and the button reads "Show less".
- J4 Pause [S9]: on a ticket with an agent reply, set pending (customer): chip says
  paused; `dueAt` in the API is null; back to open: chip shows a time again.
- J5 Collision notice [S16]: `POST /demo/presence` for Jonas; the banner names him.
- J6 New activity [S16]: a customer reply through the demo route while a draft is open;
  Send shows the review state and the draft text is still there; Send anyway stores it.
- J7 Internal note [S14; print half S24]: a note is shown as internal and is absent from
  the print transcript.
- J8 Saved view [S13]: filter, save as "J8 view", reload, apply: same rows and hidden
  columns; a shared view is visible to the second user and locked for them.
- J9 Bulk with preview [S13]: select all matching a filter of case-made tickets, add a
  tag: the preview count equals the on-screen total and the API count after.
- J10 Merge [S31]: the duplicate hint on a case-made pair; merge: source closed and
  linked, target has both messages.
- J11 Automation [S22]: create a trigger through `api` "subject contains J11 -> priority
  urgent"; create a ticket with that subject in the browser; it is urgent; the run log
  screen has one row with the change.
- J12 Wizard [S29]: build the same rule in the wizard; its count equals
  `POST /automations/match-count`; a server 422 on an action lands on step 3.
- J13 Assistant [S35]: generate, approve one proposal, reject one with a reason, apply:
  the ticket has the approved change only.
- J14 Article [S34]: write, submit for review to Eirin as agent; approve as Eirin; insert
  into a reply; the ticket's Related tab lists it.
- J15 SLA admin [S36]: change a target in the grid, save; the preview on New ticket shows
  the new due time.
- J16 Linked incidents [S32]: solve a case-made problem with 3 linked incidents: three
  public messages, each with its own customer's name.
- J17 Report drill-down [S25]: the SLA report's Technical number equals the total of the
  list it links to.
- J18 Attachment [S41]: upload a small text file in a reply; it downloads with the same
  bytes; a seeded image is drawn.
- J19 Non-member [S15]: Ada opens a Technical ticket: Reply is disabled with the reason;
  the API answers 403.
- J20 Draft [S14]: type a reply, wait for "Draft saved", reload: the text is there; the
  inbox row says Draft (inbox half S18).
- J21 Organisation plan [S37]: change an organisation to enterprise: its active tickets
  show the Enterprise plan.
- J22 Assistant chat [S39]: "summarise" answers in chunks; "Use as reply" fills the
  composer.
- J23 Dashboard drill-down [S23]: three tiles' numbers equal the totals of the lists
  they open, in scope Me and in scope All.
- D1 Demo walk [S18, extended by S23, S24, S22, S25, S35, S31, S32 with their step]: the
  steps of section 1 that are built, on the fixtures, in order.
- K1 [S20] = C11 extended to the whole of J1 with keys only, plus: with single-key
  shortcuts off `s` does nothing and `Mod+K` works; Escape in the composer returns focus
  to the queue row. N1 [S18, S42] = J1 and J4 in Norwegian and dark (labels by their
  Norwegian names), extended to D1 in S42.

Tier 1 holds C1-C16, T0, thirteen journeys (J1-J9, J11, J19, J20, J23), D1, K1 and N1:
33 cases. The 31 must-build slices add J17 (S25) and J12 (S29): 35 cases. All tiers: 16 + T0 + 23 journeys + D1, K1, N1 = 43. C4b (S21) repeats C4 on
the customers list and is not counted.

## 10. Slices

Shared by every slice.

- Verify: the commands of COMMON 3.6 for `apps/helpdesk`, and from S5 on also
  `(cd $APP && npm run test:elm 2>&1 | tail -30)`. While working: one Go test with
  `-run '<Name>'`, one browser case with
  `node --test --test-concurrency=1 --test-name-pattern "J4" scripts/browser.test.mjs`.
  Each slice names its own tests under "Check".
- Must not touch: anything outside `apps/helpdesk/` (COMMON 3.8), a committed migration,
  another slice's browser cases except to keep them green.
- Every slice writes both languages for what it adds, adds its routes to the route table
  with permissions and to `Route.elm`, reads tickets only through `visibleTickets(c)`
  (from S10), keeps `TestRestrictedQueueNeverLeaks`, `TestMigrations` and `ShortcutTest`
  green, keeps files under the size limits, updates SPEC, README and FINDINGS, and adds
  the browser cases section 9 gives it.
- A lane never runs the full seed. "Orchestrator runs" marks a check the lane leaves.
- "Needs" names slices that must be `[x]` or `[~]`. Sizes: each slice is one lane-run,
  800-1 500 net lines, at most 3 screens.

Tiers and the clock:

- **Must-build: 31 lane-runs** = tier 1 (S3-S24, 22) + the required part of tier 2
  (S25-S30, 6) + closing (S42-S44, 3). This is the number `INDEX.md` schedules for
  Helpdesk (section 5.1 there), against 25-35 lane-runs available. It is over COMMON's
  guidance of 24 and has no repair run inside it; the buffer is the depth slices that are
  not started, and the cut order of section 12.
- **Tier 1** (S3-S24, 22 lane-runs) is the product without which nothing else matters.
  Target: all `[x]` by Fri 18 Dec 22:00.
- **Tier 2, required** (S25-S30, 6 lane-runs) starts only when every tier-1 slice is
  `[x]` or `[~]`. These six complete COMMON's required screen kinds (two reports, users
  and roles, notifications) and bring the count from 16 screens to 27.
- **Tier 2, depth** (11 lane-runs, optional, most valuable first, in exactly this order:
  **S35, S31, S32, S33, S34, S36, S37, S38, S39, S40, S41**). The numbers are kept from
  the first version of this plan; the order is the one written here and the one the
  slices are listed in below. S35 (assistant proposals on `AiReview`) is first because no
  other application builds an assistant pane for real work. Expect 2 to 5 of the eleven
  to be built.
- **Closing** (S42-S44, 3 lane-runs). **If the local time is after Sat 19 Dec 2026 14:00,
  a lane takes the first open closing slice before any tier-2 slice** (the orchestrator
  owns this clock: `INDEX.md` 5.4).
- What is not built is not a route, not a navigation entry and not in the README tour
  (S44 checks).

Done:

- [x] S1 6899087: SPEC, schema, seed, server API (33 routes), 13 Go tests.
- [x] S2 6899087: shell, sign-in, dashboard counts, ticket list, ticket detail, settings.
- [x] S2b e4c6159 (run B3; "S3 detail + forms" in PLAN.md's numbering): new-ticket form
  with a server-searched customer, a ticket edit form and an agent-entered CSAT form on
  the ticket page, customers and organisations lists with read-only detail pages,
  `Listing.elm`, two Go tests in `screens_test.go`. Section 0 is measured after this
  commit. Open check, owner the orchestrator, before the first S3 lane starts: run
  `go test ./server` once in full (PLAN.md says it was not seen green) and write the
  result after this line. If it is red, S3's first work item is to make it green without
  changing behaviour, and S3's report says what was wrong.
- [x] S2c 04798b9 (run B4, old plan): my queue with keyboard triage, saved views, macros, SLA policies and audit log screens. Not a slice to take; S7-S9 (SLA), S10 and the saved-view, macro and audit slices absorb or replace it. B5 orchestrator: the open check above is answered: B4 ran `go test ./server` in full after 04798b9 and it was green (LOG-B.md, run B4).

### Tier 1

- [x] S3 d182055, fb316d1 (B9 orchestrator: go test -short 4.9 s (lane, alone); browser file C1+T0 green alone at 14:26Z after rebuilding a stale public/main.js; in apps.json browserTests) (B6 orchestrator, machine at 100 % CPU with five lanes: go test -short hit its 300 s -timeout and the browser file failed C1 on a 61 s wait, so neither says anything about the code; both still owed on a quiet machine) (orchestrator: build, format, gofmt ok; go test -short ok 71.5 s under load; browser file not rerun by the orchestrator yet; left: re-time -short alone against the 30 s target and run the browser file alone, then tick): split + health + headers + clock + migrations, Go -short green, C1 and T0 green; left: orchestrator's full verify and commit (go test -short took 42 s on a loaded machine, target 30 s). Server split and a first browser net. Tier 1. Model: sonnet. Needs: S2b's check.
  ("S2b's check" never blocks a lane: S2b is `[x]`. If no result is written under the S2b
  line, the lane starts anyway, runs `go test ./server -short` first and makes it green
  before the split.)
  Goal: the server is laid out per COMMON 1.2 with no change of behaviour or JSON, and
  two browser cases guard every later refactor.
  Server: split `tickets.go` (909 lines), `admin.go` (896), `server_test.go` (655) and
  `screens_test.go` (120) into `tickets.go`, `messages.go`, `macros.go`,
  `customers.go`, `organisations.go`, `users.go`, `views.go`, `sla.go`, `search.go`, `auth.go`, `audit.go`, `list.go`,
  `export.go`, `harness_test.go` and one `<area>_test.go` per area; `c.now()` everywhere
  (`grep -n "time.Now()" server/*.go` shows only `main.go` and the server constructor);
  the flags of COMMON 1.2 plus `--clock <RFC 3339>` (section 6: honoured only with
  `--demo`, refused at startup without it; `--simulate` is accepted and does nothing
  yet); `GET /api/health`; the six headers; the store opened per COMMON 1.2
  (`_txlock=immediate`, 4 connections); migrations as `[]migration{version, name, sql}`
  with the two existing SQL texts unchanged, and a database made by the committed code is
  recognised as version 2.
  Client: none.
  Scripts: `scripts/server.mjs` (the helper functions of COMMON 4.1 at its top until
  `apps/testkit` exists; starts the server with the fixed `--clock`),
  `scripts/browser.test.mjs` with C1 and T0 (sign in as the lead, open the ticket list on
  the existing fragment route, rows are drawn, the count equals the API total);
  `package.json` gets `test:browser` and `verify` runs it (COMMON 1.20; `test:elm` joins
  `verify` in S5, not before: there is no `tests/` yet).
  Done when: no Go file over 600 lines; `TestHealth`, `TestSecurityHeaders`,
  `TestMigrations` (three parts), `TestClockNeedsDemo` pass; every one of the 15 earlier
  tests passes unchanged in meaning; `go test ./server -short` under 30 s; C1 and T0
  pass; `npm run build` passes; the report has, under LIBRARY, the `WorkQueue` request of
  section 8 in the words of INDEX section 6, first entry ("`WorkQueue` rows are plain
  strings - a trailing slot or badge/tone per row and keys on the selected item
  (`onKey`)"), marked as Helpdesk's part of that consolidated request, with what Helpdesk
  would put in the slot (SLA chip, priority mark, assignee avatar, "Draft"); and, under
  SHARED, the `apps.json` line for the browser file.
  Check: `-run 'TestHealth|TestSecurityHeaders|TestMigrations|TestClockNeedsDemo'`; pattern `C1|T0`.
  Must not: change a route's JSON, a status code, the schema or the client.

- [x] S4 c7fa187 (B12 L5: migration 3, route table + 17 permissions, idempotency per user, sessions by hash, Problem en/nb, list contract, millis, demo-session + user-menu switch; orchestrator: go test -short ok, browser C1 T0 D0 3/3; Accept-Language from Settings.locale on the client moves to S5 Context) Contract conformance. Tier 1. Model: sonnet. Needs: S3.
  Goal: the wire contract of COMMON 1.5-1.14, on server and client together.
  Server: migration 3: `revision` -> `version` (`ALTER TABLE ... RENAME COLUMN`),
  `audit` -> `audit_log` (+ `summary`, `idempotency_key`), `idempotency` recreated per
  user with body hash, `sessions` recreated with `token_hash`, `preferences`,
  `users.version`; cookie `helpdesk_session`, Strict; `pbkdf2$...` hashes and
  `pbkdf2Rounds` (1 000 in tests); demo passwords `helpdesk-<role>-<n>`; route table with
  `s.read(permission, ...)` / `s.write(permission, ...)` and permission names (three roles
  for now, the names of section 2 that exist); `pageSize`; 422 on an unknown sort, filter
  value or date; `DisallowUnknownFields`; `c.say(en, nb)` for every message;
  `/api/demo-users`, `/api/preferences`; moments stored in the fixed text form of
  section 3 and sent as Unix milliseconds in fields ending `At` through
  `server/timefmt.go` (`millis`, `fromMillis`; every answer struct that held a time
  string changes its field to `*int64` and its JSON name to end in `At`, e.g.
  `firstResponseDue` becomes `firstResponseDueAt`; `createdAt` keeps its name and
  changes type);
  `seedDemo(store, today, size)` with `smallSeed` (150 tickets) and today's numbers as
  `fullSeed`.
  Client: decoders in `Api.elm` and the four `Page/` modules (`version`, `pageSize`);
  one moment decoder `Api.moment` / `Api.maybeMoment` (`Time.millisToPosix`) used by
  every time field, so records hold `Time.Posix` and not text; `Fmt.posix` is deleted
  and `Fmt.dateTime` / `Fmt.due` take a `Time.Posix`; `Accept-Language`; preferences read
  from the session answer.
  Done when: `TestEveryWriteNeedsItsPermission`, `TestEveryRouteHasATest`,
  `TestListInjection`, the four idempotency tests, the three session tests,
  `TestNorwegianMessages`, `TestEveryWriteIsAudited`, `TestSeedDeterministic`,
  `TestMomentsAreMillis` pass (27+ test functions in all); `grep -rn "posixFromIso" src`
  prints nothing; `TestMigrations` still passes from a version-2 database; the small
  seed has 600 or fewer rows in its largest table and runs under 1 s; C1 and T0 still
  pass and T0 also asserts that the first row's "Updated" cell shows a date, not a
  number and not "Invalid"; README lists the demo users.
  Check: `-run 'TestEveryWrite|TestIdempot|TestSession|TestListInjection|TestNorwegian|TestMoments'`.
  Must not: add features; split client modules (S5).

- [x] S5 33f6f02, d4839b3 (orchestrator: browser 6/6, elm-test 17, go test -short ok. B13 L3: left done - Main 590 lines, Page.SignIn/Tickets/Ticket own state+update with Context in and Context.Out back, Detail.elm gone, Accept-Language from Settings.locale on every request, Api/Tickets + Api/Session, Copy/Session + Copy/Customers, browser R1 N1 K1; lane: elm-test 17, browser 6/6, go test -short ok; orchestrator: verify and tick) (B12 L13: path routes, Types/View/Detail/Context + six Page view modules, Api Failure/toSubmission/listUrl, Listing.elm gone, 17 elm-test, TestPathRoutesServeIndex; orchestrator: go test -short ok, elm-test 17, browser C1 T0 D0; left: Main 778 lines (plan: under 600) - page-owned state and update for sign-in, list and ticket into Page.* with Context/Out; Accept-Language from Settings.locale; Api/Tickets + Api/Session split; Copy/<Area> split; browser cases for reload of /tickets?... and Not found) Client split, path routes, elm-test. Tier 1. Model: sonnet. Needs: S4.
  Goal: the client has the module layout of COMMON 1.15 and pure-logic tests.
  Client: `Main.elm` under 600 lines; `Context.elm` (with `Out`), `Route.elm` (path
  routes per RECIPES recipe 10; only built screens are routes), `Api.elm` (`Failure`,
  `toProblem`, `toSubmission`, `listUrl`) + `Api/Tickets.elm`, `Api/Session.elm`; one
  `Page/<Screen>.elm` per screen that exists (sign-in, dashboard, tickets, ticket,
  settings, not found cut out of `Main.elm`; S2b's `Page/NewTicket.elm`,
  `Page/TicketEdit.elm`, `Page/Customers.elm` and `Page/Organisations.elm` kept as they
  are, only rewired to `Context`); `Listing.elm` becomes `Api.listUrl`; `Options.elm` stays; `Ui.elm`; `Copy/<Area>.elm`. `elm.json`: copy the
  `test-dependencies` block from `apps/calendar/elm.json` by hand (no `elm install`);
  `package.json` gets `test:elm` and `verify` runs it; `tests/RouteTest.elm`, `ListUrlTest.elm`,
  `SubmissionTest.elm`.
  Server: `index.html` for every path that is neither `/api/` nor a file.
  Done when: no Elm module over 800 lines; klar-lint prints no finding for the app;
  `npm run test:elm` passes with 12+ cases; C1 and T0 pass on path routes; reload on
  `/tickets?...` keeps the filters; an unknown address shows Not found inside the shell.
  Check: `npm run test:elm`; pattern `C1|T0`.
  Must not: change behaviour of a screen while moving it.

- [x] S6 Preferences, session end, browser base. e4ec9ed (B13 L13: port module + savePreferences, density, single withExpiry exit, demo-users buttons (GET /api/demo-users carries password, --demo only), C2 C2b C3 C9 C10; browser 11/11, elm-test 17, Main 599) Tier 1. Model: sonnet. Needs: S5.
  Goal: language, mode and density persist per user, a lost session is handled, and the
  browser file has the common base in both languages.
  Client: preferences per COMMON 1.14 (`Settings.encodePreferences`, `boot.js`, the
  `savePreferences` port, `localStorage`), `Theme.plum`; 401 handling before
  `ServerList.got`, return to the asked route after sign-in; document title per route;
  demo users on the sign-in page from `/api/demo-users`; sign-in page per screen 1.
  Server: nothing new beyond fixes the cases find.
  Scripts: `checkPage`, C2, C3 (sweep in English light and again in Norwegian dark), C9,
  C10.
  Done when: C1, C2, C3, C9, C10 and T0 pass alone in under 2 minutes; a preference
  survives reload and a new sign-in (asserted through `api`); FINDINGS lists what the
  first full browser run showed and what was fixed.
  Check: pattern `C2|C3|C9|C10`.

- [x] S7 SLA arithmetic and plans. 9fda019 (B13 L20: migration 4, calendar.go addMinutes/minutesBetween/atRiskAt + Easter, sla_plans.go, sla_seed.go, GET /api/sla/plans + /api/calendars, org plans standard/business/enterprise; go ok, browser 11/11) Tier 1. Model: sonnet. Needs: S4.
  Goal: business-hours arithmetic and plan choice as pure, tested Go functions.
  Server: `calendar.go` (`addMinutes`, `minutesBetween` by day segment, Easter, the
  holiday rule), `sla.go` (plan choice, targets, `atRiskAt`); `import _ "time/tzdata"`;
  migration 4: `calendars`, `calendar_hours`, `holidays`, `sla_plans`, `sla_targets`,
  every `tickets` column marked "+ S7" in section 3 with its indexes,
  `UPDATE organisations SET plan = 'standard' WHERE plan IN ('free','team')`; seed area
  `sla`: three calendars, holidays for four years, three plans with the targets of
  section 3; `GET /sla/plans`, `GET /calendars`.
  Client: none.
  Done when: the seven S7 tests of `sla_test.go` pass with exactly the values of the
  table in section 3; `TestMigrations` passes; `GET /sla/plans` lists three plans with
  twelve targets each as four rows of three numbers; the existing ticket tests still
  pass (the new columns are not yet used by handlers).
  Check: `-run 'TestAddMinutes|TestMinutesBetween|TestAlwaysCalendar|TestEaster|TestPlanChoice|TestAtRiskAt'`.
  Must not: wire SLA into handlers (S8).

- [x] S8 3e67f83 (orchestrator: go -short ok, elm-test 17, browser 11/11) B14 L6 lane: done, all Go -short green (16 new S8 tests + TestSessionZone), build, lint, elm-test 17; browser 10/11 once (C3 timed out under load), C3 alone green. Left: none for S8 (decoder only on client; ticket_events audit rows move in S10). SLA on tickets, the state machine, the scheduler. Tier 1. Model: sonnet. Needs: S7.
  Goal: F1 on the server: every ticket carries honest due times and states.
  Server: `applySLA` in create, update and message; the state machine of section 3 with
  `waiting_on`, `replyFirst`, the phone/chat rule; `deriveDays`; `backfillDerived` at
  startup; `slaWhere`; the `sla` object and `awaiting` on every ticket; list filter
  `sla` and sort `due`; breach stamps on stop; `scheduler.go` with `runScheduled` (sweep
  only for now); `GET /sla/preview`; `zone` in the session answer; the seed sets plan and
  due times through the same functions.
  Client: only decoders for the new fields, so the build stays green.
  Done when: the fourteen S8 tests of section 9 pass; a pending (customer) ticket answers
  `sla.state = "paused"` and `dueAt: null`; for each of the four states the list total
  with `sla=<state>` equals the number of tickets whose JSON state is that state
  (`TestSlaWhereStates`); `sort=due` puts breached first and tickets without a running
  clock last; C1 and T0 still pass.
  Check: `-run 'TestFirstResponse|TestAgentCreated|TestNextResponse|TestPending|TestWaitingOn|TestReopen|TestPriorityChange|TestSlaWhere|TestStopAfterDue|TestScheduler|TestSlaPreview|TestTicketStateMachine|TestSolveNeeds|TestCustomerReply|TestDeriveDays'`.

- [x] S9 B15 (orchestrator) 77f61db + 55f2d7d: verify green (go full 42 s, browser 12/12); "Resumes Mon 08:00" moved to S36 (needs a resume moment from the calendar). B15 L1 lane: done, live minute countdown (`sla.asOf` + `Sla.elapsedSince`), calendar name on the SLA card, server `waitingOn` default dropped (My queue, edit form, macros explicit; 2 new Go tests), SPEC/FINDINGS; go -short, build, lint, elm-test 34, browser 12/12 green; left: "Resumes Mon 08:00" text (server sends no resume moment), S10 not started. Earlier: 77f61db (orchestrator: build, elm-test 33, browser 11/12 (J4 20 s timeout under load) then 12/12; left: live countdown, waitingOn from My queue/macros/edit form then drop the server fallback, calendar name, SPEC/FINDINGS) B14 L13 lane: done, Sla.elm/Zone.elm/Ui.elm, SLA card, pending asks whom, SlaTest 10 + ZoneTest 6, J4; elm-test 33, browser 12/12 (C9 flaked once on a 401 probe under load); left: live minute countdown between refreshes (chip uses remaining as answered), calendar name on the SLA card, "Resumes Mon 08:00" text, server default-customer fallback kept (MyQueue s key, macros and the edit form still send pending without waitingOn). SLA in the client. Tier 1. Model: sonnet. Needs: S8, S6.
  Goal: the chip, the SLA tab and the pause are visible and correct across clock changes.
  Client: `Sla.elm` (pure), `Ui.slaChip`, the chip in the ticket list and the ticket
  header, the SLA tab on the ticket (plan, calendar, three clocks with `Progress`), the
  custom zone in `Settings` from the session's `zone`, a minute tick with
  `Settings.withNow`; "Set pending" asks waiting on whom and shows the server's
  `replyFirst` message on the control; `tests/SlaTest.elm`, `ZoneTest.elm`.
  Server: fixes only.
  Done when: `SlaTest` (8+ cases) and `ZoneTest` (both clock changes of 2026) pass; J4
  passes; the chip text is Norwegian in C3's second sweep; no chip is colour only
  (`checkPage` clean).
  Check: `npm run test:elm`; pattern `J4`.

- [x] S10 03c3647 (B16 orchestrator: build, elm-test 35, go -short ok, browser 13/13 alone; L10 lane: migration 5, 5 roles x 33 permissions, queues.go visibility on every read incl. search/dashboard/audit, membership for writes, assignSelf, ticket events for every change, /api/roles, /api/counts, Oda observer + Eirin editor, restricted Security queue, NoAccess page, C8 as Oda; demo-session already existed; left: 6 missing-settings warnings on SegmentedControl (library now has SegmentedControl.settings, 703777f), GET /views stays ticket.read until S13, no seeded ticket in the restricted queue until S11) Roles, queue membership, ticket events. Tier 1. Model: sonnet. Needs: S8, S6.
  Goal: five roles with the per-record rules of section 2.
  Server: migration (`role_name` per section 3, `availability`, `capacity`, `signature`,
  `last_assigned_at`, `queues.restricted`, `queues.version`, `queue_members`,
  `ticket_events`); the 33-permission table; `visibleTickets(c)` used by every ticket
  read that exists; membership and assignment rules; `ticket_events` written by every
  ticket change (also by `applySLA`); seven demo users and six queues with members in the
  seed; `GET /roles`, `GET /counts`.
  Client: `Context.can`; controls hidden or disabled with the reason; the No access page;
  navigation by permission.
  Done when: `TestRestrictedQueueNeverLeaks`, `TestNonMemberCannotChange`,
  `TestAssignSelfOnly`, `TestTicketEventsWritten`, `TestCounts` pass;
  `TestEveryWriteNeedsItsPermission` asserts 33; `TestMigrations` passes with the
  version-2 database (user row intact, `role_name` filled); C8 passes as Oda.
  Check: `-run 'TestRestricted|TestNonMember|TestAssignSelf|TestTicketEvents|TestCounts|TestEveryWrite|TestMigrations'`; pattern `C8`.

- [x] S11 bca54e21 (B17 orchestrator: go -short ok 35 s, elm-test 35, browser 13/13 alone; L3 lane: full seed 57.0 -> 15.9 s (lane-measured, 25 s bound), topic required to solve; left to S12: seed split into per-area files and streams, ~1 s to the 15 s target in backfillDerived) d0b1a3fc (B16 orchestrator: build, lint 0 warnings (SegmentedControl.settings added), elm-test 35, go -short ok, browser 13/13 on the second full run (J4 red once under load, green alone and in the rerun); L17 lane: migration 6 (topics, topic_id, org MRR/notes/version, customer notes/blocked/version, seed_areas), topics.go 6 areas + 24 reasons en/nb + GET /api/topics, seed_tickets.go arrival sampler, mid seed 3000 and full 30000 tickets, ~7 % in the restricted Security queue, edge cases, Vidar Wold, TestMidSeedShape/EdgeCases/AreasAdditive/TopicsEndpoint; full seed measured once: 47.9 s, 52.7 MB (bar 25 s); B17 L3: full seed 47.9 s to 15.9 s (stmtCache, batches of 200, deferred indexes), contact reason on ticket/list filter/hidden column, solve rule on topic (TestSolveNeedsTopic), dead vars gone, SPEC/FINDINGS/README; left: split seed into per-area files and streams, full-seed 15 s not quite met, S12 text) The seed at scale. Tier 1. Model: sonnet. Needs: S10.
  Goal: Tindra AS as section 3 describes it: people, organisations, tickets, history.
  Server: migration (`topics`, `tickets.topic_id`, organisation and customer columns,
  `seed_areas`); `topics.go` with the 24 topics (names in both languages, queue,
  priority, keywords, tags, 3 subject patterns, 1 opening and 1 resolution line each; S12
  deepens the text); `seed_people.go`, `seed_tickets.go`, `seed_history.go` with the
  distributions and edge cases of section 3, per-area streams, `seed_areas`, batched
  inserts, cached plan and calendar; `midSeed`; `GET /topics`; the solve rule for
  `topic_id`.
  Client: contact reason shown on the ticket and as a list filter and hidden column.
  Done when: `TestMidSeedShape` passes in `-short` in under 5 s and checks channel,
  priority, type and status shares within 3 points, the weekday-by-hour peak, 15-60
  breached unassigned tickets scaled to the size, Ada's and Jonas's counts;
  `TestSeedDeterministic`, `TestSeedEdgeCases`, `TestSeedAreasAreAdditive` pass; the
  small seed has 600 or fewer rows in its largest table and runs under 1 s; README lists
  the edge-case records. Orchestrator runs: `TestFullSeedNumbers` (30 000 tickets,
  100 000+ messages) and the seed time (15 s target, 25 s accepted and written in the
  README).
  Check: `-run 'TestMidSeed|TestSeed'`.
  Must not: write conversation text beyond the minimum (S12); run the full seed.

- [x] K1 02270be8 (B19 orchestrator: gofmt, vet, go -short 28 s, build, elm-test 35, browser 19/19 with lanes running; J4 cause: asLead waited for a name the sign-in page itself shows). B19 L14 lane: done (server onto klar-go: 7 805 -> 6 979 non-test lines, migration 8 klar_tables, go -short green; browser 19/19 green, J4 fixed (asLead waited on "Leon Berg", which the sign-in page itself lists)) K1: server onto klar-go (BRIEF klar-go 3; one slice, no new feature; the orchestrator gives it when the next slice is a server slice anyway, never with the closing slice)
- [x] S12 f0989382 (B18 orchestrator: gofmt, vet, go -short 21 s, browser 13/13; full seed not re-timed) B18 L10 lane: done, topics_<area>.go x6 (8 subject patterns, 3+2 openings, 2+1 resolutions per reason), seed_content.go (5 arcs, 4 en / 3 nb phrasings per line, per-ticket stream, main stream untouched), seed_demo.go (8 fixtures, scaled duplicate pairs 40/4/2, incidents 23/23/6, in-place overwrite so Ada 18 / Jonas 14 / shares hold), 210-thread varied, tickets seed version 3, TestSeedContentVaried/Pools + TestDemoFixtures (small, mid), README/FINDINGS; go -short ok 21.8 s, vet, gofmt, check-text clean, browser 12/13 (J4 load flake, green alone); full seed not run; left: "first in Ada's Needs reply" (S18 order), browser read of conversations, problem_id link (S32). Seed content and demo fixtures. Tier 1. Model: sonnet. Needs: S11.
  Goal: what a buyer reads is varied and believable, and the demo script has its tickets.
  Server: `topics_<area>.go` (six files) with the content rules of section 3: 8+ subject
  patterns with slots per topic, openings and resolutions in both languages, the five
  shared arcs with 4 English and 3 Norwegian phrasings per line, about 10 % internal
  notes; `seed_demo.go` with the fixtures of section 3 and the 40 duplicate pairs; the
  seed version of area `tickets` raised.
  Client: none, except a fix a fixture shows to be needed.
  Done when: `TestSeedContentVaried` and `TestDemoFixtures` pass on the small and the mid
  seed; the 210-message ticket has no two identical consecutive messages; README lists
  the fixture subjects and says the seed text is English with Norwegian customer text;
  three seeded conversations, read in the browser by the lane, are quoted in the report.
  Check: `-run 'TestSeedContent|TestDemoFixtures|TestMidSeed'`.
  Must not: change distributions asserted by `TestMidSeedShape`.

- [x] S13 25940e85 + 7da719ee (B19 orchestrator: gofmt, vet, go -short 24 s, build, elm-test 35; browser 17/19 under six lanes (C9, J4 20 s timeouts), C9 green alone, J4 alone 3 of 4 (once a checkPage/problems deepEqual at 0.4 s): J4 handed to the K1 lane; lane 19/19 five runs in a row). B18 orchestrator: 25940e85 (gofmt, vet, go -short, elm-test, lint, browser 17/17 alone; the lane saw J4 fail 3 of 4 full runs, green for me: watch asLead); LEFT: Undo toast (30 s), bulk result dialog, a clicked bulk-UI browser case, saved view restoring hidden columns in the browser, Page/Tickets.elm 1092 lines > 800 (split first). B18 L16 lane: done, migration 7 (saved_views key/json/params/system), views per key, POST /tickets/bulk with savepoint preview, export.csv, 7 new filters, 8 Go tests, Page/Tickets rebuilt (SavedViews, wait-for-options, bulk menu + typed-count ConfirmDialog, export link, column chooser, row menu), 4 browser cases (C4/C12, C15 csv, J8, J9 at API level); left: Undo toast, result dialog (alert now), bulk UI not clicked in the browser, pins drawn, J4/C3 flaked once each under load. The ticket list, done completely. B19 L3 lane: done: Page/Tickets.elm split to 767 lines (+ Tickets/Fields, Saved, Bulk, Controls), result Modal replaces the alert, Undo toast 30 s (server bulk answers `previous`, new action removeTag, TestBulkUndoPreviousAndRemoveTag), browser J9b (clicks the bulk UI to the typed-count dialog, result dialog, Undo) and J8b (saved view hides a column); build, lint, gofmt, vet, go -short, elm-test 35, browser 19/19 x4 green; left: status Undo only for tickets that were open, macro has no Undo, pins drawn (S40); J4 not reproduced, hardened (wait for enabled button). Tier 1. Model: sonnet. Needs: S12.
  Goal: the list every later list copies: filters, saved views, bulk, export, address.
  Server: all filters and sorts of section 6; migration for `saved_views`; `GET /views`
  and the three per-view writes with shared and locked system views (seeded: Breached,
  Unassigned, Breached and unassigned, Pending over 3 days, My solved this week), storing
  `json` and `params`; `POST /tickets/bulk` with `preview`; `GET /tickets/export.csv`.
  Client: `Page/Tickets.elm` on `ServerList` with `viewSavedViews` (rule, query, layout)
  saved through `SavedViews.changes`, quick pills, column chooser, bulk actions through
  `ServerList.target` with preview, the `ConfirmDialog` rule of screen 4, the result
  dialog, Undo, export link, row menu, empty and failed states; the list waits for
  `/api/queues` and `/api/users` before its first request, so a queue or assignee filter
  in a pasted address is honoured (S2b's FINDINGS says the first request drops it).
  Done when: the eight S13 tests pass; C4, C12, the CSV half of C15, J8 and J9 pass; C12
  also opens a pasted address with `queue=` and asserts the first drawn total; a
  saved view restores the hidden columns; the on-screen count equals the API total for
  three filters; a bulk macro over 3 tickets asks for the typed count.
  Check: `-run 'TestTicketList|TestTicketExport|TestExportRespects|TestBulk|TestView'`; pattern `C4|C12|C15|J8|J9`.

- [x] S14 B20 2ce21515 (orchestrator: gofmt, vet, go -short 30 s, build, elm-test 41, browser 24/24 alone (one case failed once under four lanes, then green); migration 9 drafts). Conversation and composer. B20 lane: done: migration 9 (messages.via, macro_id, drafts), GET /tickets/{id}/messages?before=, PUT /tickets/{id}/draft, allowed/earlier/draft in the ticket answer, send with status/waitingOn/macroId, macro preview with {{customer.firstName}}; Page/Ticket.elm 684 + Ticket/Conversation 346 + Ticket/Composer 597; 5 Go tests, browser C7 J3 J7 J20 K2 (24/24), elm-test 41; left: S2b edit/CSAT forms still under the conversation (S15), app-wide Layout.gap px misuse outside the ticket page. Tier 1. Model: opus (layout judgement). Needs: S12 (its fixtures).
  Goal: reading and answering a ticket as a support agent expects, with a draft that
  cannot be lost.
  Server: message paging; send with `status` and `waitingOn`; `messages.via`,
  `macro_id`; `allowed` in the ticket answer; `drafts` migration and `PUT .../draft`; the
  existing macro apply renders `{{customer.firstName}}` and accepts `preview`.
  Client: `Page/Ticket.elm` + `Page/Ticket/Conversation.elm` + `Page/Ticket/Composer.elm`
  (the thread and reply box of `Page/Ticket.elm` move here; S2b's edit and CSAT forms
  stay untouched under the conversation until S15): tabs, message cards by kind, day
  dividers, earlier-messages paging, long customer messages cut with `ShowMore` (one
  `ShowMore.State` per cut message in a `Dict` by message id, `ShowMore.lines 12`,
  `moreLabel` / `lessLabel` from `Copy`, `ShowMore.measure` for all of them on
  `Browser.Events.onResize` and after earlier messages load; the newest customer
  message and agent messages are never cut), composer with the public/internal toggle, `SplitButton`,
  `Mod+Enter`, macro picker with server preview, draft autosave with "Draft saved",
  closed state.
  Done when: `TestMessagePaging`, `TestInternalNoteIsNotPublic`, `TestSendWithStatus`,
  `TestDraftSaveLoadDeleteOnSend`, `TestMacroPlaceholders` pass; C7 (two fast sends store
  one message), J3 (with its "Show more" step), J7 (screen half) and J20 (ticket half)
  pass; the 210-message ticket opens with 50 messages and loads earlier ones; a message
  of 5 lines has no "Show more" button; no module over 800 lines.
  Check: `-run 'TestMessage|TestInternalNote|TestSendWith|TestDraft|TestMacroPlace'`; pattern `C7|J3|J7|J20`.
  Must not: build properties, History or Related (S15) or collision (S16).

- [x] S15 6d748706 (B21 orchestrator: SPEC screen state and README API list; subject edit dropped, History audit only, both noted in SPEC). B20 orchestrator: abb2a9be (gofmt, vet, go -short 32 s, build, elm-test 42, browser 29/30 under three browser runs then 30/30 alone; Ticket.elm 839 -> 756); LEFT: SPEC (screen state) and README (API list: add followers, remove the CSAT route). B20 lane: done: Ticket.elm split (839 -> 756; Ticket/Properties 772, Ticket/Facts 129), TicketEdit deleted, csat route and form removed, migration 10 ticket_followers + POST followers, orgRelated, save-on-change properties with Undo and conflict alert, History/Related tabs, read-only rating; TestFollowers TestTicketVersionConflict TestTicketUpdate, browser J19 P1 P2 (30/30); left: SPEC/README screen state not updated, subject edit dropped, History shows audit only. Tier 1. Model: sonnet. Needs: S14.
  Goal: the right column and the other tabs of screen 6.
  Server: `ticket_followers` and its route; `PUT /tickets/{id}` 409 with `current`; the
  ticket answer's trail from `ticket_events` and `audit_log`; related tickets of the
  customer and organisation.
  Client: `Page/Ticket/Properties.elm`: status with `StateMachine`, queue, assignee,
  priority, type, contact reason (`Cascader`), tags, followers, each saved on change with
  an Undo toast; the inline conflict alert; customer and organisation cards; the rating
  read-only with its comment in `ShowMore.lines 3`; History tab (`AuditLog`); Related
  tab; the non-member state. `Page/TicketEdit.elm` is deleted: its edit form is replaced
  by the properties, and its CSAT form goes (no agent-entered rating; the route
  `POST /tickets/{id}/csat` leaves the route table, `TestTicketEditFormAndCsat` keeps its
  edit half as `TestTicketUpdate`).
  Done when: `TestFollowers`, `TestTicketVersionConflict`, `TestTicketUpdate` pass;
  `Page/TicketEdit.elm` does not exist and the ticket page has no rating form; J19
  passes; changing
  priority in the browser moves the SLA chip's due time; Undo restores the old value in
  the API; a conflict made through `api` shows the alert with both choices.
  Check: `-run 'TestFollowers|TestTicketVersion'`; pattern `J19`.

- [x] S16 B20 087d1959 (orchestrator: gofmt, vet, go -short 44 s, build, elm-test 42, browser 27/27 alone). Left: Page/Ticket.elm 839 lines > 800 (split in S15). B20 lane: done (4 Go tests, J5 J6 J6b, 1 elm-test). Collision. Tier 1. Model: sonnet. Needs: S14.
  Goal: F3, showable by one person.
  Server: presence map and route; `lastMessageId` / 409 `newActivity` / `force`;
  `POST /demo/customer-reply`, `POST /demo/presence`; presence answers include a
  colleague's draft time.
  Client: presence polling while a ticket is open; the collision banner (`Alert.polite`,
  `Avatar.group`); the review state above the kept draft with "Review" and "Send anyway";
  the demo menu of section 7 with its two ticket entries.
  Done when: `TestReplyNewActivity409`, `TestReplyForce`, `TestPresenceExpires`,
  `TestDemoPresence` pass; J5 and J6 pass; without `--demo` the `/api/demo/...` routes
  and `/api/demo-users` answer 404 (Go test), so the demo menu is not drawn.
  Check: `-run 'TestReply|TestPresence|TestDemoPresence'`; pattern `J5|J6`.

- [x] S17  (B21 L14: customer_write.go POST/PUT customers with unique email, version 409 current, customer.block; TicketNew with SLA preview, New customer dialog, CustomerForm with ConflictResolver, LeaveGuard, draft kept through sign-in; FormCheckTest; browser 34/34 alone; Main.elm 805 > 800: split first next slice; not built: contact-reason Cascader and attachments, both S41) New ticket form and customer form. Tier 1. Model: sonnet. Needs: S9, S15.
  Goal: two full forms as routes with every form rule of COMMON 2.3 item 5.
  Server: `POST /tickets` validation of section 6; customer create and update with the
  unique email rule, `version`, 409 `current`, `customer.block`.
  Client: `Page/TicketNew.elm` (screen 5 with the SLA preview column; S2b's
  `Page/NewTicket.elm` is renamed and finished, not rebuilt), `Page/CustomerForm.elm` (screen 10) with `ConflictResolver`,
  `LeaveGuard` on both, the "New customer" modal on the ticket form;
  `tests/FormCheckTest.elm` with `Form.Check.roundTrip` for both forms.
  Done when: `TestCreateTicketValidation`, `TestCustomerDuplicateEmail`,
  `TestCustomerVersionConflict`, `TestBlockNeedsPermission` pass; C5 (customer form; the
  server-only rule is the duplicate email), C6 (customer form), C13 (a dirty customer
  form survives sign-in again) pass; leaving a dirty form asks first; choosing phone as
  the channel shows "First response: met at creation".
  Check: `-run 'TestCreateTicket|TestCustomer|TestBlock'`; pattern `C5|C6|C13`.

- [x] S18 455b14c0 + 541eebe9 (B22 L20: Inbox/Row.elm split 781 -> 716, l key, ticket-page triage keys; build, lint, elm-test 51 for me; browser-inbox 7/7 per lane) (B22 L11 opus: migration 12 snooze, /api/inbox five views, inbox/next atomic, snooze route, Page/Inbox WorkQueue, Keys.elm; go -short 66 s, elm-test 51, lint, build for me; browser-inbox 6/6, live 5/5, browser 33/34 (C9 green alone) per lane; apps.json browser-inbox); LEFT: bind `l` (tags) in the inbox, triage keys on the ticket page, split Page/Inbox.elm 781 (Row.elm) before it grows. Inbox triage. Tier 1. Model: opus. Needs: S15, S16.
  Goal: F2: screen 3 with all keys, needs reply, take next, undo, snooze.
  Server: `GET /inbox` with the five views, `awaiting`, `hasDraft`; `POST /inbox/next`;
  snooze (migration, route, expiry in `runScheduled`); counts per tab in `/counts`; list
  filter `awaiting`.
  Client: `Page/Inbox.elm` reusing the composer and properties in the detail pane;
  `src/Keys.elm` with every shortcut of section 7 (`Shortcut.listen` and `subscription`,
  the four rules); next-after-action with focus; Undo toasts; `?t=` in the address;
  `SideNav.withCount`; narrow layout; `tests/ShortcutTest.elm`, `QueueSummaryTest.elm`.
  First grep `ai/modules/Klar.WorkQueue.md` for a row attribute beyond `title` and
  `summary` and use it if present; else the string order of screen 3.
  Done when: `TestTakeNextIsAtomic`, `TestInboxOrder`, `TestInboxNeedsReply`, `TestSnooze`
  pass; J1, J2, C14, the inbox half of J20, N1 and D1 (steps 2-4) pass; `ShortcutTest`
  passes; every listed key works and none fires while typing in the composer (asserted in
  J1); FINDINGS records the `WorkQueue` row limit, the fallback and a screenshot path.
  Check: `-run 'TestTakeNext|TestInbox|TestSnooze'`; `npm run test:elm`; pattern `J1|J2|C14|N1|D1`.

- [x] S19 602645e1 + c4c36469 (B22 L4: Live.elm poll, Live mark, bell Popover, offline banner, demo entries, refresh without losing focus/drafts, ticker dedupe; Main 608 -> 471; go -short 76 s, elm-test 44, browser-live 5/5 alone for me; browser 34/34 alone per lane; apps.json browser-live) (B21 L23: Main.elm 805 -> 608 (Answer.elm); server: migration 11 notifications, ticker.go simulateStep + governor + demoCatchUp, /api/changes?since=, /api/notifications, demo new-ticket and csat, four notification writers; 6 Go tests on midSeed; go -short 43 s, elm-test 44 for me; browser 34/34 per lane); LEFT: the client half (poll /api/changes every 10 s, Live mark with pause, bell with Popover, offline banner after two failed polls, two demo menu entries), C16 with --simulate-interval 300ms, docs; dedupe ticker's ticket/rating code with the handlers. Ticker, live updates, notification writers. Tier 1. Model: sonnet. Needs: S14.
  Goal: the desk moves by itself, also after days without running.
  Server: `ticker.go` with the weighted steps and the floor of section 6;
  `demoCatchUp`; `/api/changes`; `POST /demo/new-ticket`, `POST /demo/csat`;
  `notifications` migration, `notify(...)` called on assignment, customer reply, sweep,
  bad rating; `GET /notifications`; seed area `notifications`.
  Client: polling in `Main` with visibility; the "Live" mark with pause; refresh of the
  page whose entity changed without losing focus or drafts; a bell (`Button.iconOnly`
  inside `Indicator.count`, section 7) and a `Popover` list of the newest ten; offline banner after two failed polls; the two
  remaining demo menu entries.
  Done when: `TestSimulateKeepsInvariants` (300 steps, with the 10 % rule),
  `TestDemoCatchUp`, `TestChangesSince`, `TestNotificationWriters` pass; C16 passes (its
  own server, any hour of the day); a customer reply through the demo route raises the
  bell's `Indicator` count within one poll and the bell keeps keyboard focus while it
  changes (asserted); `POST /demo/csat` has a Go test that takes over the rating half of
  S2b's test; the composer's text survives a live refresh (asserted).
  Check: `-run 'TestSimulate|TestDemoCatchUp|TestChanges|TestNotification'`; pattern `C16`.

- [x] 1c36fb60 S20 Palette, search, shortcut help, keyboard pass. Tier 1. Model: sonnet. Needs: S18.
  Goal: everything reachable by keys, and one search over the desk.
  Server: migration `messages_fts` with triggers and the seed's `rebuild`; `/api/search`
  over tickets (id, subject by `LIKE`), messages (FTS5, the text passed as one quoted
  string with `"` doubled), customers, organisations, each through `visibleTickets`;
  `users.single_key_shortcuts`; `PUT /me` (name, signature, availability,
  `singleKeyShortcuts`) and `profile` in the session answer.
  Client: `CommandPalette` with sections, command words with arguments, recent items;
  `Page/Search.elm`; `ShortcutHelp`; `g` sequences; focus after every route change; the
  Settings switch "Single-key shortcuts".
  Done when: `TestSearchKinds`, `TestSearchFtsFollowsNewMessages`, the FTS part of
  `TestListInjection` pass; C11 and K1 pass; `/search?q=refund` lists three sections with
  highlights; the palette opens a ticket by `#id`; search answers under 250 ms on the mid
  seed (Go test) and the full-seed number is "orchestrator runs".
  Check: `-run 'TestSearch|TestListInjection'`; pattern `C11|K1`.

- [x] 2fabab2f S21 Customers and organisations: lists and the customer page. Tier 1. Model: sonnet. Needs: S13, S17.
  Goal: screens 8, 9 and 11, copying the list pattern of S13.
  Server: both lists with filters, sorts and counts through joins that stay on indexes
  and through `visibleTickets`; customer detail with tickets, activity and stats;
  customers CSV export.
  Client: `Page/Customers.elm` (S2b's module: its list is rebuilt on the S13 pattern,
  its detail half becomes `Page/Customer.elm`), `Page/Organisations.elm` (S2b's list on
  the same pattern; its read-only detail stays until S37); `Table.money` for MRR
  (decoded with `Money.minorDecoder`); customer `Timeline`; notes as `InlineEdit`.
  Done when: `TestCustomerListContract`, `TestOrganisationListContract`,
  `TestCustomerExportCsv` pass; C4's steps pass on the customers list (a second case
  "C4b"); the customer page of the 120-character name does not scroll sideways at
  390 px; the second server CSV export works.
  Check: `-run 'TestCustomerList|TestOrganisationList|TestCustomerExport'`; pattern `C4b`.

- [x] 8675b837 S22 (B23; POST /automations pulled forward from S29) Automation engine and run log. Tier 1. Model: sonnet. Needs: S19, S12.
  Goal: F4's rules run and explain themselves; editing them comes in S29.
  Server: migrations; `automations.go` (condition evaluator for the wire format, the 15
  action kinds, savepoint isolation, loop guard, `period_key` for both kinds, round
  robin), hooks in ticket create, update, message, rating and in `runScheduled` (time
  rules when the hour changed); `GET /automations`, `GET /automations/{id}`,
  `PUT /automations/{id}` (active only, for now), `GET /automation-runs`; bulk action
  `roundRobin` added to `/tickets/bulk`; seed area `automations`: the eleven rules and
  60 days of runs.
  Client: `Page/AutomationRuns.elm` (screen 21) with the read-only list of rules and an
  active `Switch` for `automation.write`; "Assign round robin" in the ticket list's bulk
  menu.
  Done when: the eight S22 tests pass; J11 passes; a message with three matching
  automations answers under 150 ms on the mid seed (Go test, wide limit 500 ms under
  load); the run log drawer shows field, from and to.
  Check: `-run 'TestCondition|TestTrigger|TestAutomation|TestTimeRule|TestRoundRobin|TestFailedAction'`; pattern `J11`.

- [x] c60afa59 (B25 L8: 11 tiles each its own Remote, scope by role, tiles open the list with the same rule; gofmt, vet, go -short 30 s, browser 34/34 + audit 3/3 for me; dashboard 2/2, elm-test 51 per lane) S23 Dashboard. Tier 1. Model: sonnet. Needs: S13, S19.
  Goal: screen 2 with scopes and numbers that agree with the lists.
  Server: `dashboard.go`: the eleven tiles of section 6 with `scope` and `days`, every
  count through `slaWhere` and `visibleTickets`, drill-down parameters equal to list
  filters; organisations list filter `breached`; a test hook `?fail=1` in demo mode only.
  Client: `Page/Dashboard.elm` per screen 2: one `Remote` per tile, the scope control,
  gauge, combo, bar, donut, backlog by age, the two lists, agent load, the MRR tile;
  chart and tile selection navigates to the list.
  Done when: `TestDashboardTilesAgreeWithList` (every count tile against the list total
  with the same parameters, for three scopes) and `TestDashboardScopes` pass; J23
  passes; failing one tile leaves the others drawn;
  D1 step 1 passes.
  Check: `-run 'TestDashboard'`; pattern `J23|D1`.

- [x] d4bcfebb (B26 L4: audit actor + period filters, CSV keeps them) + c60afa59 + 8b0228ee (B25 L8, L17: audit CSV export, drawer with Diff, print page; Settings Tabs (Profile, Appearance), audit FilterBar entity+action, D1 last step; browser 34/34, audit 5/5, keys 2/2, go -short per lane; LEFT: audit user and date filters in the bar (server filters already)) S24 Audit log, settings, print. Tier 1. Model: sonnet. Needs: S15.
  Goal: screens 32, 33 and 36.
  Server: audit list filters and CSV export through `visibleTickets`; print data.
  Client: `Page/Audit.elm` with `Drawer` + `Diff`; settings tabs Profile and Appearance
  finished (name, signature, availability; language, mode, density); `Page/Print.elm`,
  `print.css`, the `printPage` port; the Print action on the ticket.
  Done when: `TestAuditFilters`, `TestAuditExportCsv`, `TestPrintHidesNotes` pass; the
  print half of C15 and of J7 pass; D1's last step (Norwegian, dark, print) passes; every
  route in `Route.elm` is a built screen.
  Check: `-run 'TestAudit|TestPrint'`; pattern `C15|J7|D1`.

### Tier 2, required (only when S3-S24 are `[x]` or `[~]`; S25 to S30 in this order)

- [x] ca288ef9 (B25 L28: GET reports/sla and reports/volume (731-day cap), two screens with period+queue in the address, drill-down to the list with a Created filter; go -short 26 s, dashboard + reports 3/3 for me, lists 3/3 alone (O1 money amount once not drawn under load); browser 34/34, elm-test 52 per lane) S25 Reports: frame, SLA, volume. Tier 2. Model: sonnet. Needs: S23.
  Goal: screens 23 and 24.
  Server: `reports.go`: one query set per report on `created_day` / `resolved_day`;
  compliance from breach stamps; daily buckets up to 120 days, monthly above; top contact
  reasons with the change against the previous period.
  Client: `Page/Reports/Frame.elm` (range with presets, queue, chart, table,
  `Table.exportCsv`), `Sla.elm`, `Volume.elm`; chart selection opens the list.
  Done when: `TestSlaReportAgreesWithList`, `TestVolumeBacklogIdentity`, `TestTopReasons`,
  `TestMonthlyBuckets` pass; J17 passes; a 731-day range draws monthly bars; D1 step 8
  passes.
  Check: `-run 'TestSlaReport|TestVolume|TestTopReasons|TestMonthly'`; pattern `J17|D1`.

- [x] d4bcfebb (B26 L4: users list/edit/deactivate unassigns open tickets and tells queue leads, read-only role matrix; go -short 48 s, five browser files 48/48 for me) S26 Users and roles administration. Tier 2. Model: sonnet. Needs: S10.
  Goal: screens 27-29.
  Server: users as a paged list for `user.manage`; create, update, deactivate with
  unassignment and `unassigned: n`; `activeTickets` in the user answer.
  Client: `Page/Admin/Users.elm` (list, create modal), `User.elm` (form, queues,
  deactivate with the consequence), `Roles.elm` (`PermissionMatrix` from `/api/roles`).
  Done when: `TestDeactivateUnassigns`, `TestSelfDemotionRefused` and the session test
  for a deactivated user pass; in the browser, deactivating a case-made user with two
  tickets shows "2 active tickets return" and the API shows them unassigned; the matrix
  shows 33 rows.
  Check: `-run 'TestDeactivate|TestSelfDemotion|TestSession'`.

- [x] b763d7ba (B26 L14: NotificationCenter bell + /notifications, kind switches; go -short 49 s, four files 48/48 for me) S27 Notifications. Tier 2. Model: sonnet. Needs: S19.
  Goal: screen 34 and the full centre behind the bell.
  Server: read and dismiss routes; `notification_kinds_off` honoured by `notify`;
  the kinds of section 7 that have a writer.
  Client: `NotificationCenter` in the bell's `Popover` and on `/notifications`; Settings
  tab Notifications with a switch per kind.
  Done when: Go tests for read, dismiss, own rows only and a switched-off kind pass; in
  the browser a demo customer reply appears in the centre, marking it read lowers the
  bell's `Indicator` count, and it stays read after reload.
  Check: `-run 'TestNotification'`.

- [x] 49bb18bd (B26 L18: migration 16, bodies per language, ordered actions, preview, 409 inUse; go -short 57 s, all files 70/71 under load, lists O1 3/3 alone) S28 Macros: list and editor. Tier 2. Model: sonnet. Needs: S14.
  Goal: screens 17 and 18, macros in the customer's language.
  Server: migration (`macro_bodies`, `macro_actions`, macro columns; the old action
  columns copied); create, update, delete with `inUse`, preview; apply picks the body by
  customer language and reports the fallback; seed area `macros_nb`: Norwegian bodies for
  the 12 most used macros and the auto-reply.
  Client: `Page/Macros.elm`, `Page/Macro.elm` per screens 17-18; the composer's fallback
  note and "Customer writes Norwegian" line; `tests/PlaceholderTest.elm`.
  Done when: `TestMacroBodyByLanguage`, `TestUnknownPlaceholder422`,
  `TestMacroActionsApplyInOrder`, `TestMacroDeleteInUse` pass; a macro with three actions
  applied from the ticket page changes all three (browser); an unknown placeholder shows
  on the body field; on the Norwegian fixture ticket the macro inserts Norwegian text.
  Check: `-run 'TestMacro|TestUnknownPlaceholder'`.

- [x] 0f0325bd (B27 L2: J12 race fixed (count sequence moved on every Form message), note serverKey, Form.finish on last step, RuleBuilder.noNegation; go -short 41 s, automations 3/3 alone for me, 12 files green per lane) S29 Automations: list and wizard. Tier 2. Model: sonnet. Needs: S22.
  Goal: screens 19 and 20: rules are edited with `RuleBuilder`.
  Server: create, update, delete, order, match-count, dry-run.
  Client: `Page/Automations.elm` (`Sortable`, switches, `Rule.describe`),
  `Page/Automation.elm` (four `Spec.step` steps, `RuleBuilder` with `matchCount`, action
  rows, review with the dry run), `Api/Automations.elm` wire conversion,
  `tests/AutomationWireTest.elm`.
  Done when: `TestMatchCountEqualsDryRun`, `TestOrderSave` pass; `AutomationWireTest`
  round-trips every field and operator of section 6; J12 passes; reordering persists
  after reload; D1 step 7's last part passes.
  Check: `-run 'TestMatchCount|TestOrderSave'`; `npm run test:elm`; pattern `J12`.

- [x] 66954ec5 (B27 L9: migration 17, /admin/queues + /admin/tags, archived tags refused on tickets; go -short 59 s, queues 2/2 + browser 34/34 alone for me; queues Transfer case flaky under load once, fixed by waiting for the mark) S30 Queues and tags. Tier 2. Model: sonnet. Needs: S26.
  Goal: screens 30 and 31.
  Server: queue update and members; tag create, rename, archive with usage counts;
  migration for `tags`.
  Client: `Page/Admin/Queues.elm` (drawer with `Transfer`, restricted switch),
  `Page/Admin/Tags.elm`.
  Done when: Go tests for members, the restricted switch and tag archive pass; removing
  Ada from Billing through the browser disables her controls on a Billing ticket (second
  session through `api` gets 403); an archived tag is not offered on the new-ticket form.
  Check: `-run 'TestQueue|TestTag'`.

### Tier 2, depth (optional; in the order listed: S35, S31, S32, S33, S34, S36-S41)

- [x] 70235eaf (B27 L17: migration 18 suggestions, assist.go keyword classifier, decisions in one transaction, Assistant tab with AiReview, /tickets/:id/assist, . and >; go -short 63 s, assistant 3/3 + browser 34/34 alone for me) S35 Assistant proposals. Tier 2. Model: sonnet. Needs: S15, S18.
  Goal: F6's triage proposals beside the conversation, on `AiReview`; the first depth
  slice, built before merge and the knowledge base.
  Server: migration (`suggestions`); `assist.go`: a deterministic classifier over the
  topic keywords of S11/S12 (English and Norwegian), five proposal kinds (queue,
  priority, contact reason, tags, reply from the topic's macro), a rationale per
  proposal, sources = the three most recent solved tickets of the same contact reason
  (through `visibleTickets`) and the macro; no knowledge-base table is read; decisions
  applied in one transaction with the ticket's version, a rejection needs a reason, a
  stale revision is 409; `ticket_events.cause = 'assistant'`.
  Client: `Page/Ticket/Assistant.elm`: the Assistant tab of the ticket's right column
  with `AiReview` under the "Simulated assistant" banner; the deep link
  `/tickets/:id/assist`; the one-line suggestion in the inbox's Unassigned detail; `.`
  and `Shift+.` in `Keys.elm`; README section "The assistant is simulated".
  Done when: `TestSuggestionsAreDeterministic`, `TestDecisionsApplyApprovedOnly`,
  `TestRejectionNeedsReason`, `TestStaleSuggestion409` pass; J13 passes; a stale
  proposal after another user's change offers to regenerate; every source link opens a
  ticket the signed-in user may read (checked as Ada against the restricted queue in
  `TestRestrictedQueueNeverLeaks`); `ShortcutTest` still passes; D1 step 5 passes.
  Check: `-run 'TestSuggestions|TestDecisions|TestRejection|TestStaleSuggestion|TestRestricted'`; `npm run test:elm`; pattern `J13|D1`.
  Must not: read or create `kb_` tables (S33 adds the article source); build the chat
  (S39).

- [x] a93bf5d4 (B28 L9: migration 19, POST merge with 409 refusals, merged tickets refuse writes, possibleDuplicate, screen 7 /tickets/:id/merge, bulk and palette entries; go -short 34 s, merge 1/1 alone for me; Page/Tickets.elm at 798 lines: S32 moves code out first) S31 Merge and the duplicate hint. Tier 2. Model: sonnet. Needs: S15.
  Goal: F5's merge, started from a hint.
  Server: migration (`merged_into_id`, `messages.original_ticket_id`); merge with its
  refusals; `possibleDuplicate` in the ticket answer.
  Client: `Page/Merge.elm` (screen 7) with `Compare` and the typed confirmation; the
  duplicate alert on the ticket; the merged state; bulk "Merge" for exactly two selected
  rows; `merge <id>` in the palette.
  Done when: `TestMergeMovesMessages`, `TestMergeRefusals`,
  `TestMergedTicketRefusesWrites`, `TestPossibleDuplicate` pass; J10 passes; the fixture
  pair shows the hint; a merged ticket's page shows where it went and has no composer.
  Check: `-run 'TestMerge|TestPossibleDuplicate'`; pattern `J10`.

- [x] f0f69f82 (B29 L5: migration 20, link/unlink problem, solve-incidents, solveAnyway, follow-up tickets on closed tickets, Related tab; go -short 74 s, problems 2/2 alone for me; open: filter bar only linked/none) S32 Problems, incidents, follow-ups. Tier 2. Model: sonnet. Needs: S31.
  Goal: the rest of F5.
  Server: migration (`problem_id`, `follow_up_of`); link, solve-incidents, follow-up on a
  closed ticket, `solveAnyway`; seed area `problems`: the fixture problem linked to its
  23 incidents.
  Client: Related tab links; "Link to problem" (`Select.serverSearch`); the "Solve linked
  incidents" dialog with the count; list filter `problem`.
  Done when: `TestSolveIncidents` (5 incidents give 5 public messages, each with its own
  customer's name), `TestClosedTicketCreatesFollowUp` pass; J16 passes; D1 step 6 passes.
  Check: `-run 'TestSolveIncidents|TestClosedTicket'`; pattern `J16|D1`.

- [x] b72b2f7b + 7731f6ab (B30 L2: article as an assistant source, 8th nb article present, three articles read in the seed source; ticket_articles writer moves to S34) (B29 L13: migration 21 kb tables, kb routes with draft visibility, article search kind, seed 55 articles, Page/Kb + Page/Article, g k; go -short 28 s, kb 1/1, keys 2/2, browser 34/34 alone for me; LEFT: 8th Norwegian article, readability check of three articles, ticket_articles has no writer ("linked in N tickets" and the review strip go to S34)) S33 Knowledge base: browse and read. Tier 2. Model: sonnet. Needs: S12.
  Goal: screens 13 and 14 with articles worth reading.
  Server: migrations; categories and article reads with the draft rule; article search
  and articles in `/api/search`; seed area `kb` (`seed_kb_<area>.go`): 48 hand-written
  English articles, two per topic (one how-to, one troubleshooting, 150-250 words,
  numbered steps), 8 of them also in Norwegian (56 rows), 150 revisions made by small
  real edits; the small seed has 14.
  Client: `Page/Kb.elm` (`Splitter`, `Tree`, list, search), `Page/Article.elm`
  (`Markdown`, contents from `Markdown.headings`, status, language line).
  If S35 is `[x]`: `assist.go` adds the best published article of the ticket's contact
  reason as one more source (excerpt and address) and a link line in the proposed reply
  (`TestSuggestionSourcesIncludeArticle`); if S35 is not built, skip this item.
  Done when: `TestDraftVisibleToAuthorOnly`, `TestArticleSearch` pass; the contents list
  scrolls to headings; the palette finds an article; three articles, read by the lane in
  the browser, are named in the report with one sentence each on whether a customer could
  follow them.
  Check: `-run 'TestDraftVisible|TestArticleSearch'`.

- [x] S34 (eb7ce067) Knowledge base: editor, review, history, article picker. Tier 2. Model: sonnet. Needs: S33, S14.
  Goal: screens 15 and 16, review by a named person, articles in replies.
  Server: category writes; article create, update with version; status with reviewer and
  comment, notification "review requested"; revisions, restore; `ticket_articles` on
  send (`articleIds`); "linked in N tickets, M solved without a reopen"; the Volume
  report's table of reasons without a linked article.
  Client: `Page/ArticleEdit.elm` (`Form.markdownEditor`, `TreeSelect`, `TagInput`,
  resolver, `LeaveGuard`), `Page/ArticleHistory.elm` (`Diff`), `ApprovalFlow` on the
  article, "Waiting for your review" on `/kb`, the composer's article picker (key `i`).
  Done when: `TestArticleStatusTransitions`, `TestOnlyReviewerDecides`,
  `TestRevisionOnSave`, `TestRestoreRevision` pass; J14 passes; two revisions show a
  `Diff`; an agent cannot publish (403 and no button); `ShortcutTest` still passes.
  Check: `-run 'TestArticle|TestOnlyReviewer|TestRevision|TestRestore'`; pattern `J14`.

- [x] S36 (3a286ad6) SLA plans and business hours. Tier 2. Model: sonnet. Needs: S9.
  Goal: screen 22.
  Server: plan and calendar updates with versions, order, recalculate.
  Client: `Page/Sla.elm`: plans with `Sortable`, `DataGrid` targets with a save bar,
  hours with `TimePicker`, holidays with the three-month `Calendar` and the table,
  recalculation confirmation with the count.
  Done when: `TestRecalculateActive`, `TestHolidayMovesDueAfterRecalculate` and the
  validation tests pass; J15 passes; picking 17 May in the calendar removes it from the
  draft and the table.
  Check: `-run 'TestRecalculate|TestHoliday'`; pattern `J15`.

- [x] S37 (a88b0578) Organisation page and form. Tier 2. Model: sonnet. Needs: S21.
  Goal: screen 12.
  Server: organisation detail (tiles, 12-month counts, contacts, open tickets); update
  with `slaPlanChanges` and the re-plan of active tickets.
  Client: `Page/Organisation.elm`, `Page/OrganisationForm.elm` (`MoneyInput`,
  `ConflictResolver`, `LeaveGuard`).
  Done when: Go tests for the plan change, MRR validation and the version conflict pass;
  J21 passes; the form's round trip is in `FormCheckTest`.
  Check: `-run 'TestOrganisation'`; pattern `J21`.

- [x] S38 (80d43909) Reports: CSAT and agents. Tier 2. Model: sonnet. Needs: S25.
  Goal: screens 25 and 26.
  Server: `csatOf` used by the tile, the report, the organisation answer and the agents
  report; medians in Go.
  Client: `Page/Reports/Csat.elm`, `Agents.elm` on the frame of S25.
  Done when: `TestCsatDefinition`, `TestAgentReport` pass; the CSAT number on the
  dashboard equals the report's for the same 30 days (browser).
  Check: `-run 'TestCsat|TestAgentReport'`.

- [x] S39 (1fda072a) Assistant chat. Tier 2. Model: sonnet. Needs: S35.
  Goal: `AiChat` under the proposals. If it is not built, no application shows `AiChat`;
  the README then says so under "Not built".
  Server: migration; intents; chunked runs with cancel.
  Client: `AiChat` in the Assistant tab with polling, Stop, "Use as reply".
  Done when: `TestAssistIntents`, `TestAssistChunks` pass; J22 passes.
  Check: `-run 'TestAssist'`; pattern `J22`.

- [x] S40 (1116b3b8) Pinned views as queues. Tier 2. Model: sonnet. Needs: S18, S13.
  Goal: a saved view can be worked by keyboard in the inbox.
  Server: `GET /inbox?view=<key>` through the list builder with the stored `params`;
  counts for pinned views in `/counts`.
  Client: a "Pin to inbox" switch on a saved view (at most 5); pinned views as inbox tabs
  and `SideNav` entries with counts.
  Done when: `TestInboxViewEqualsListTotal` passes; in the browser a view pinned by Leon
  appears as a tab with the same count as the list.
  Check: `-run 'TestInboxView'`.

- [x] S41 (2760a041) Attachments. Tier 2. Model: sonnet. Needs: S14, S17.
  Goal: files on replies and new tickets.
  Server: migration; the two routes, the upload through `s.upload` (COMMON 1.8); download
  visibility; merge moves attachments; seed area `attachments`: 400 on recent tickets
  (small PNGs made with `image/png`, `.txt` log excerpts, `.csv` exports built from the
  topic), database still under 80 MB.
  Client: `UploadQueue` in the composer (RECIPES recipe 9), `FileDrop` on the new-ticket
  form; images inline through `Markdown.images` with `imagesFrom` if the doc allows the
  app's own origin, else download links (FINDINGS).
  Done when: `TestAttachmentLimits`, `TestAttachmentDownloadVisibility` pass; J18 passes.
  Check: `-run 'TestAttachment'`; pattern `J18`.

### Closing (first open one is taken after Sat 19 Dec 14:00, whatever tier 2 holds)

- [x] S42 (a09195a5) Language, dark, density, narrow: fix pass. Model: sonnet. Needs: S24.
  Goal: every built screen is right in both languages, both modes, three densities and
  390 px. A fix-only slice: C3's double sweep, C9, C10 and C14 have run since S6 and S18.
  Work: `tests/CopyTest.elm`; `TestNorwegianMessages` extended to one request per area;
  N1 extended to D1; C14 on every built list and form; fix what they find.
  Done when: those pass; the README lists known English-only content (articles, seed
  text); FINDINGS lists library friction found in dark mode or at 390 px.
  Check: `npm run test:elm`; pattern `C3|C9|C10|C14|N1`.

- [x] S43 (a9ee5e6a) Performance and hardening. Model: sonnet. Needs: S24.
  Goal: the budgets of section 6 hold at the full seed; one binary runs the app.
  Work: `scripts/perf.mjs`; `TestListBudgets`, `TestDefaultListsUseIndexes`; fix queries
  and indexes (new migration); `public/embed.go`; `Origin` check; body caps; idempotency
  cleanup; `main.js` size.
  Done when: the lane's part passes on the mid seed; orchestrator runs: the two tests at
  the full seed, `perf.mjs` printing every budget line, the seed time; README has the
  numbers with the date; Go coverage is reported.
  Check: `-run 'TestListBudgets|TestDefaultLists'` (skipped in `-short`; the lane runs
  their mid-seed variants).

- [x] S44 (c265a97a) Measure against the bar and close gaps. Model: opus. Needs: S42, S43.
  Goal: section 11 is true, measured.
  Work: fill the README table "Against the bar" from commands; walk D1 and the README
  tour in a browser; remove routes, navigation entries, palette entries, shortcuts and
  tour steps of slices that are not `[x]`; fix what breaks; split oversized files; write
  the guided tour from the built steps of section 1.
  Done when: every line of section 11 has a measured value against the floor or the
  target; nothing in the app points at an unbuilt screen; the "Discovered" list names
  what is left.

Stretch, only when S44 is `[x]` and runs remain: X1 customer CSV import (stage with
`UploadQueue`, server-parsed preview with per-row problems, confirm); X2 a customer
satisfaction survey page (a public route by token); X3 agent rota: `shifts` table,
`TimeGrid` with the `day` span and the queue's agents as resources (a week of resources
scrolls sideways and the month span ignores resources), previous/next day and a mini
`Calendar`, a client `Table` "This week" above it (agents by days) whose cell calls
`TimeGrid.showDate`, `GET /shifts/coverage?date=&queue=`, and round robin reading shifts.

- [x] X1 (41be456e) Customer CSV import: `customer.import` for leads, migration 27, check and confirm, TestImport*, browser-import 3 cases. `FileDrop` instead of `UploadQueue`: one file at a time.
- [x] X2 (fc87439e) Customer survey: link on the rating card, `/survey/<token>` without an account, migration 26, TestSurvey*, browser-survey 3 cases.
- [x] X3 (4c5f6d59) Agent shift plan: `shift.write` for leads, migration 28, week, coverage, round robin puts those on shift first, TestShift*, TestRoundRobinReadsShifts, browser-shifts 3 cases.
- [x] X4 (0b9d8a02) A desk without demo data (not in the plan; found in round 4): `--create-admin`, `POST /api/queues`, `POST /api/organisations`, "New queue", `/organisations/new`; TestRealDeskFromNothing, TestCreateAdminRefusals, TestCreateOrganisation, TestCreateQueue, browser-desk 3 cases.
- [x] X5 (3f959342) Passwords (not in the plan): `PUT /api/me/password` and the Password tab in Settings, `PUT /api/users/{id}/password` and the card on the user page; TestChangeOwnPassword, TestResetPassword, browser-desk 1 case.
- [x] X6 (76d8015e) Contact reasons in the app (not in the plan): `/admin/reasons`, `POST|PUT /api/topics`, migration 29, the assistant reads the desk's own reasons; TestTopicWrites, TestAssistantReadsTheDesksOwnReasons, browser-topics 2 cases.
- [x] R1 The improved library, and lost text in the reply box (not in the plan): the workarounds are gone, see FINDINGS.md; browser-drafts 4 cases, browser-twice 4 cases.
- [x] R2 What two testers found in all roles (not in the plan): 30 findings, see FINDINGS.md; who can have a ticket (`server/assignees.go`), public articles at `/help/<token>` (migration 30), changes named in History, the focus after a save; `assignees_test.go`, `help_test.go`, browser-qa 12 cases.
- [x] R3 What a fresh tester found in the inbox (not in the plan): `helpdesk-f2-1` to `f2-6`, see FINDINGS.md; the open ticket is held while others change it, `snoozedUntilAt` on the ticket, system lines in both languages (migration 31); `HeldTest.elm`, `merge_test.go`, `problems_test.go`, `inbox_test.go`, browser-qa 7 cases. `f2-3` waits for the library.
- [x] R4 What a third fresh tester found (not in the plan): `helpdesk-f3-1` and `f3-2`, see FINDINGS.md; a rule without conditions is "Every ticket" in every place, a tag has the colour the list names; `TestMatchCountWithoutConditions`, `AutomationWireTest.elm`, browser-qa 2 cases. `f3-3` and `f2-3` wait for the library.

Discovered:

- The full seed takes 11.3 s with other builds running (15 s target), since ba02eacb.
- `main.js` is 7.2 MB against the 3.5 MB of COMMON; all ten applications are over, so it is a matter for the library.
- `go test -short` has not been timed on a machine at rest (target 20 s); 33 to 36 s with other builds running since ba02eacb, 117 to 168 s before.

## 11. Definition of done

Two levels: the floor is what the 31 must-build slices (tier 1, S25-S30, closing) must
reach; the target is with the eleven depth slices.

| Measure | Floor (the 31 must-build slices) | Target (all tiers) |
|---|---|---|
| Routed screens | 27 numbered screens and the status pages, none dead (16 after tier 1; COMMON's 24 is passed at S29) | 36 |
| Application code without seed text | 18 000+ lines: Elm 8 000+, Go 6 000+, Go tests 2 000+ (COMMON 2.2) | 26 000+: Elm 13 000+, Go 9 000+, Go tests 3 500+ |
| File sizes | no Elm module over 800, no Go file over 600 | same |
| Seed | 30 000 tickets, 102 000 messages, about 235 000 rows; 15 s target, 25 s accepted and stated; 80 MB; small seed under 1 s, 600 rows or fewer in its largest table | same, plus articles, attachments |
| Wire format | moments as Unix milliseconds in `...At` fields on every route (`TestMomentsAreMillis`); no deviation from COMMON's contract (the multipart upload of S41 is COMMON 1.8's `s.upload`) | same |
| Roles | 5 roles, 35 permissions, 7 demo users, queue membership and the restricted queue enforced by `TestRestrictedQueueNeverLeaks` over every GET route | same |
| Go tests | 75+ functions (60+ after tier 1), every route hit, coverage 70 %+, `-short` under 20 s idle | 95+ |
| elm-test | 28+ cases (25+ after tier 1) | 35+ |
| Browser | C1-C16, T0, 15 journeys, D1, K1, N1 = 35 cases (33 after tier 1); each file under 4 minutes alone, all files together under 6 (COMMON 4.2) | 43 cases |
| Demo script | steps 1-4, 7 and 8 walk in D1 | all 8 steps (step 5 with S35, the first depth slice; step 6 with S31, S32) |
| Performance | COMMON 2.6 and the extra budgets of section 6, measured by `perf.mjs`, in the README with the date | same |
| Lint and format | klar-lint: 0 errors, 0 warnings without a `verified` reason; elm-format, gofmt, go vet, check-text clean | same |
| Documents | README: run, test, deploy, demo users, fixture and edge-case records, the tour of the built steps, staffing and seed notes, "Against the bar"; SPEC matches the code; FINDINGS with every gap of section 8 and what each cost | plus "The assistant is simulated" |

## 12. Risks and cut lines

Most likely to go wrong for an unattended lane:

1. Run B3's commit `e4c6159` built things this plan drops or builds differently (an edit
   form, an agent-entered CSAT form, list pages outside the S13 pattern), and its full
   Go test run was not seen green. Guard: section 0 is measured after it; S2b's open
   check; S5, S14, S15, S17 and S21 each name the S2b module they move, finish or delete.
2. S3-S5 are refactors with little test cover. Guard: S3 changes no behaviour and brings
   two browser cases; S4 changes the contract with those cases green before and after; S5
   moves modules only. A lane that cannot finish cuts at "compiles, C1 and T0 pass".
3. Business-hours arithmetic and daylight saving. Guard: S7 is arithmetic only, with the
   expected values written in section 3; `time/tzdata` is imported.
4. A state that only exists at read time. Guard: `at_risk_at`, the sentinel, `slaWhere`
   and `TestSlaWhereStates`; no tile or filter computes SLA state another way.
5. Product rules that silently depend on the demo ticker. Guard: the scheduler always
   runs; tests call `runScheduled`; the ticker only makes activity.
6. Seed time and seed text. Guard: counts cut in the plan, day-segment arithmetic, the
   25 s allowance, `midSeed` for lanes, text split from scale (S11, S12), six topic files.
7. The restricted queue leaking through a later route. Guard: the walking test.
8. The ticket page grows past 800 lines. Guard: four modules across S14 and S15.
9. `WorkQueue` shortcuts colliding with typing, double moves on `j`, and focus after
   "next". Guard: the four rules of section 7, J1's assertions, `ShortcutTest`.
10. Automations re-entering themselves, failing halfway or logging twice. Guard: the loop
    rule, savepoints, `period_key` for both kinds, each with a named test.
11. `RuleBuilder` to wire conversion meeting a rule shape it cannot express. Guard:
    `maxDepth 1`, operators limited per field, and a 422 that names the condition.
12. Browser cases that depend on the hour or the weekday. Guard: `--clock` (with
    `--demo` only); C16's floor.
13. A demo database that ages into "everything breached". Guard: catch-up at startup,
    balanced ticker weights, the seed-version line.
14. A lane promising drag and drop, clipboard, a rich-text editor or a 12-month calendar.
    Guard: section 8 names the fallbacks; the sheet's section 3 lists what does not exist.
15. A time field sent as text by a later slice, or milliseconds shown raw in a table.
    Guard: `TestMomentsAreMillis` walks every GET route; the client has one decoder
    (`Api.moment`); T0 asserts a formatted date.
16. `ShowMore` states for 50 messages measured at the wrong time (before the Markdown is
    in the page, or not after a resize). Guard: S14 measures on resize and after each
    page of messages; J3 asserts the button on a long message and its absence is a Done
    line for a short one. If measuring proves unreliable the lane keeps `ShowMore` on
    the rating comment only, cuts long messages by a server-side `long` flag with a
    `Button.link` "Show more", and writes the finding.

Cut lines. The tier order is the cut order: the depth slices are built in their listed
order (S35 first) and stop where time stops. If Saturday 14:00 arrives before S30 is
done, the required tier-2 slices not yet started are dropped from the end (S30 first)
and the README's "Against the bar" states the screen count that was reached. S44
removes every trace of what was not built. Inside a slice that cannot finish, cut in this order and say so in the report: the Norwegian body of seeded content
before the feature; dry-run before match-count; article history before review; assistant
chat before proposals; inline images before attachments. If tier 1 is not complete by
Fri 18 Dec 22:00, the slices still open are taken in this order: S18, S19, S22, S24, S20,
S23, S21 (the inbox first, lists of customers last), and the closing rule still applies
on Saturday 14:00.

Never cut: the SLA engine with business hours and pause; the inbox with keys, needs
reply and take next; public reply against internal note; server drafts; collision
`newActivity`; saved views and previewed bulk on the ticket list; macros in replies;
trigger automations with the run log; the five roles with the restricted queue; both
languages; the browser cases C1-C16; the audit trail; the "simulated" label wherever the
assistant appears.


## 13. Library shortfalls (owner, 14 Dec)

Where a Klar component does not reach what this plan asks for (a missing feature, a bug, an
awkward API, a doc that misleads), the library is to be improved; the fallback named in this
plan is a way to keep the slice moving, not the end state. Follow COMMON.md 3.3 "Library
shortfalls": mark the workaround `-- KLAR GAP: <what>`, write it in FINDINGS.md and the report,
and replace it when the library change arrives. This holds for gaps this plan did not foresee
too. The closing slice lists every `KLAR GAP` still in the app and why.

## The recheck (25 Dec 2026)

Ten findings, `helpdesk-1-9` and `helpdesk-r-1` to `r-9`; browser cases at the end of `browser-qa.test.mjs`, server cases in `history_test.go`, `assist_test.go`, `users_test.go` and `queues_admin_test.go`. What to keep in mind:

- The end of a session throws every page state away except what somebody is writing. The reply box is on that list now (`Page/Ticket/Kept.elm`): a text the server does not have waits in the page and is saved after signing in again. `Model.draftsOf` says whose it is: when another person signs in, all kept texts are let go (the forms showed them to whoever came next). A reload of the sign-in page still loses the text; it is not written to `localStorage`, where it would outlive the session.
- A message about a change that was not saved takes the focus, which also scrolls it into view (`Page/Ticket/Refused.elm`). The question "keep mine or theirs" is shown when the newest ticket is here: an answer before that was refused for the same version again.
- A ticket event without a cause is not in the History tab, because the audit row says it. Whoever writes an event without an audit row on the ticket gives it a cause (`returned`).
- The proposals a decision leaves open move along to the version the decision makes; a change by somebody else still makes them stale.
- The notice about a ticket that goes back to the queue says what is true of every cause: the person can no longer work on it.
- The demo's history is made from the tickets (`seed_history.go`): each line says what changed, inside the life of the ticket. An existing demo database keeps its old lines; the server says at start-up that it is from an older seed.
- Found on the way: a queue with a deactivated member could not be saved, since the form does not show that person and the server refused the list.
