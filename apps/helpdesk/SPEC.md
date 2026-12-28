# Helpdesk: specification

A customer support desk: tickets arrive in queues, agents work them against SLA timers, and
team leads steer the work. The application is a Klar consumer (Elm client on the public
modules only), a Go `net/http` server and SQLite. All data is synthetic.

## Users and roles

Five roles, 35 named permissions (S10, 15 Dec 2026; `server/permissions.go`, `GET /api/roles`
answers the table). A route names the permission it needs; a route with none needs only a
session. `users.role_name` holds the role; the old `users.role` column is written as `agent`
and never read.

| Role | May |
| --- | --- |
| observer (Oda Viken) | Read tickets, customers, macros and reports (5 permissions). Cannot export, write or sign anything off. |
| agent (Ada Lindqvist, Jonas Moen) | Everything an observer may, plus create tickets, reply, add internal notes, apply macros, change a ticket of a queue they belong to, take an unassigned ticket or release their own (`ticket.assignSelf`), keep personal saved views, export, edit customers (19). |
| editor (Eirin Åsheim) | Everything an agent may, plus publish articles, write macros, manage tags and contact reasons (22). |
| lead (team lead, Leon Berg) | Everything an editor may, plus reassign any ticket, bulk actions, merge, share views, block customers, edit organisations and SLA plans, import customers, change the shift plan, read the audit log (33). Changes any open queue's ticket without membership. |
| admin (Alma Strand) | Everything a lead may, plus manage staff and queues (35). Sees every queue. Cannot demote or deactivate themselves. |

Per-record rules (`server/queues.go`): a queue marked `restricted` ("Security and privacy") is
invisible to everyone who is not a member of it, except an administrator: every query that
reads tickets starts from `visibleTickets` (a direct address answers 404). Changing a ticket
(edit, reply, note, macro, rating) needs membership of its queue (`queue_members`) or
`ticket.assignAny`: a non-member gets 403 `notQueueMember`. `ticket.assignSelf` allows only
unassigned to me and me to unassigned. Every ticket change writes `ticket_events` rows.

Customers do not sign in; the one page they see is the survey behind a link (X2, below). A customer's messages are recorded by staff (mail, chat, phone
intake). Customer satisfaction (CSAT) is shown read-only on the ticket; agents do not enter it (S15 removed that form).

## Screens

The numbers are those of the first plan; later slices added screens with a letter or in the sections below.

1. **Sign in**: email and password, one button per demo user (from `/api/demo-users`, demo mode only), server errors per field; in the language and mode kept in the browser. After a lost session or a deep link the person returns to the address asked for. (built, S6)
2. **Dashboard**: open, breached, at-risk and unassigned counts, first-response and
   resolution compliance, CSAT, backlog and created/solved per day, load per queue and
   per agent. (built, S23, 16 Dec 2026: scope control Me / My queues / All, default by role; eleven tiles from `GET /api/dashboard/{tile}?scope=&days=`, each its own Remote; gauge, combo, stacked bars, donut, due-next and bad-rating lists, agent load, MRR tile for `organisation.write`; every tile and chart segment opens the ticket list with the tile's own filter as a `rule` in the address)
3. **Ticket list**: server paging, sorting, filtering by status, priority, SLA, queue,
   assignee, tag and text; the filters live in the address. (built)
4. **Ticket detail**: conversation (Markdown), internal notes, reply form, quick actions,
   macros, customer card, related tickets, history. (built)
   S14 (16 Dec 2026): partial: tabs Conversation and SLA; messages as cards by kind (customer, agent reply, internal note with its badge, system line), day dividers, the last 50 messages with "Show N earlier messages" paging by 50, a customer message over 12 lines cut with Show more (never the newest customer message, never an agent message); the reply box: Public reply / Internal note, Markdown editor, macro picker (`m`) with the server's preview in the customer's first name, split Send (and set pending on the customer, and solve, and keep open), `Ctrl+Enter` sends, `Escape` leaves the box, a server draft saved 2 s after typing stops ("Draft saved 10:42") that comes back after a reload and is deleted when the reply is sent; a closed ticket or a role or queue that may not write shows why (the ticket answer's `allowed`). S15 (16 Dec 2026): built: the properties column (status, priority, type, queue, assignee, tags, followers), each saved on change with `version`, Undo in a toast, and on 409 an inline choice between keeping mine and taking the current value; customer and organisation cards (`Page/Ticket/Facts.elm`); History (the audit trail of the ticket) and Related (same customer; the organisation's other customers, newest five) tabs; the rating read-only. The separate edit form is gone. Not built: editing the subject (dropped), History showing ticket events beside the audit rows.
   S16 (16 Dec 2026): built: collision. While a ticket is open the client calls `GET /api/tickets/{id}/presence?mode=viewing|replying` every 10 s (and at once when the reply box gets or loses text); a banner (`Alert.polite`, `Avatar.group`) says "Jonas Moen is replying" or "is viewing" and "has a draft from 10:42". A reply carries `lastMessageId`; a newer message from someone else (customer, colleague, note; not system lines, not my own) is 409 `newActivity` with the messages in `current`, nothing stored; the box shows them above the kept draft with Review (updates the thread, the next Send goes through) and Send anyway (`force: true`, a new key). The demo menu (only with `--demo`, on a ticket) has Simulate customer reply and Simulate Jonas replying here. Presence is memory only (30 s per poll, not audited: a stated deviation).
5. **New ticket** (`Page/TicketNew.elm`): create form with server field errors and an Idempotency-Key, SLA preview column (`GET /api/sla/preview`), "New customer" dialog, "Create and open another", LeaveGuard. Files go with the customer's message (S41). Not built: contact reason Cascader (the reason is chosen on the ticket). (built, 24 Dec)
10. **Customer form** (`/customers/new`, `/customers/:id/edit`, `Page/CustomerForm.elm`): unique email on its field, `version` and 409 with ConflictResolver, `blocked` only with `customer.block`, LeaveGuard, draft kept across sign-in. (built, 16 Dec)
6. **Inbox** (`/inbox`, `/inbox/:view`, `?t=<id>`; `Page/Inbox.elm`; S18, 16 Dec 2026: built; replaces My queue, `/queue` opens it). Tabs with counts: Needs reply (mine, the customer waits; the default), Mine, Unassigned in my queues, Breaching soon, Snoozed. `WorkQueue` left (30 per page by next due, Load more, the priority as a toned `meta` fact, the summary "SLA · whose turn · customer · organisation · priority · Draft"); the selected ticket right (`Page.Ticket.pane`: badges, conversation, the reply box with its draft, the properties). Keys (`src/Keys.elm`): j/k, a assign to me, u unassign, r reply, n note, m macro, p pending on the customer, s solve, z snooze one day, x take next, Ctrl+Enter send (only while the box has text), Escape back to the queue; g d / g i / g t / g c, c new ticket. After a change (a key, or the pane: status, assignee, a sent reply) the ticket that left the view leaves the list, the next is selected, focus goes to the queue, and a toast names it with Undo (status, assignee, snooze; a sent reply has no Undo). What another person does moves neither the selection nor the focus and gives no toast: the open ticket keeps its row and its reply box, with a notice over the box ("Ada Lindqvist has this ticket now"), until the reader chooses another ticket. Nor does the reader's own change move on while a reply is being written. Empty: "Inbox zero" with Take next. Not built: a snooze time picker (z snoozes 24 h). Pinned views (S40, 24 Dec 2026): the owner of a saved view pins it with the switch on `/views` (at most 5, and only a filter the list accepts); it is then a tab here, an entry in the navigation with its count, and `/inbox/<key>`. `GET /api/inbox?view=<key>` runs the stored parameters through the filter of the ticket list, so both always hold the same tickets; the order is the inbox's own (next due first). A shared view opens by address for everyone who reads tickets; another person's own view is answered as unknown. The assistant line (S35): an unassigned ticket's detail shows what the assistant would propose, with a link to the assistant; `.` and `Shift+.` work here too.
7. **Saved views**: stored filters, personal and shared, in the tickets list's Saved views button (16 Dec 2026, S13: built; the Views screen stays as a plain list of names and filters). Five locked system views; a lead shares a view with the toggle in the list (`SavedViews.shareable`); a view can be pinned to the inbox (S40).
   **Tickets list** (S13, 16 Dec 2026): built: all filters (status, priority, type, queue, assignee, SLA, awaiting, reason, tag, plan, channel, rating, period), saved views, column chooser, bulk assign/status/priority/tag/macro with server preview and a typed-count confirmation, server CSV export. Result dialog lists the skipped tickets; a 30 s Undo toast follows assign, priority, tag and (for tickets that were open) status changes. Missing: row menu items that need S18.
8. **Customers**: paged list with ticket counts. (built)
9. **Customer detail** with its tickets. (built)
10. **Organisations**: list and detail with plan and customers. (built; read-only, the API has no customer or organisation writes)
11. **Macros** (`/macros`, `/macros/new`, `/macros/:id`; `Page/Macros.elm`, `Page/Macro.elm`; S28, 17 Dec 2026: built). List: a client `Table` grouped by queue (name as link, description, languages, actions summary, used, active switch, delete with confirm). Editor: a `Form.Spec` form with name, description, visibility (all queues or one), internal note, active, a language `SegmentedControl` over the reply text (English required, Norwegian optional, `MarkdownEditor` with the placeholders as `insertTool` buttons), ordered actions as `Spec.rows` (set status, set priority, add tag, remove tag, assign), a live preview from `POST /api/macros/preview`; an unknown placeholder is a 422 on `body` / `bodyNb`. Applying a macro picks the body in the customer's language, falls back to English and says so in the composer. Deviation from the plan: "public or internal" is a switch, not a `SegmentedControl`; no leave guard on the editor.
12. **SLA plans and business hours** (`/sla`, `/sla/plan/:id`, `/sla/calendar/:id`; `Page/Sla.elm`, `Page/Sla/Plan.elm`, `Page/Sla/Calendar.elm`; `sla.write`; S36, 24 Dec 2026: built). The plans in the order they are tried (`Sortable`; a move saves at once, with Undo; the last plan catches every ticket and stays last), the calendars, and "Recalculate active tickets", whose confirmation names the count. Plan editor: name, organisation plan, queue, calendar, active, and the twelve targets in a `DataGrid` with the durations in words; the server's problems land on their cell. Calendar editor: opening periods per weekday, holidays picked in a three-month `Calendar` (a picked day is added or taken away) and named in the table of the year in view. A save is 409 on an old version: a plan can be saved on top of the other version, a calendar takes the other version. A change applies to new clocks; active tickets keep theirs until they are recalculated. Deviations from the plan: sub-pages instead of an `Accordion` (each editor has its own address, save button and leave guard), and a text field instead of `InlineEdit` for a holiday's name (it is part of the draft, not saved alone).
13. **Audit log**: who did what, when, filterable (lead); a row opens a Drawer with a Diff of the fields it changed; CSV export `GET /api/audit/export.csv`, with the changes in the last column. Rows about a ticket, a queue or a macro the person may not see are left out. (built, S24, 17 Dec 2026)
14. **Print ticket** `/print/ticket/:id`: the conversation without internal notes, no shell, light mode; the Print button calls the `printPage` port; the ticket page has a Print link that opens it in a new tab. `GET /api/print/ticket/{id}`. (built, S24 part, 17 Dec 2026). 
13b. **Automation run log** (`/automations/runs`, screen 21, S22; `automation.read`): the runs (rule, ticket, outcome) with a drawer that shows field, from and to; the rules moved to screen 19 in S29. (built)
13c. **Automations** (`/automations`, screen 19, S29; `automation.read`, writes need `automation.write`): two tabs, Triggers and Time-based, each an ordered `Sortable` list (the order is the order the rules run in; a move saves at once with Undo), per rule the `Rule.describe` sentence, the actions summary, run count and last run, an active Switch and Edit. Tabs are a `SegmentedControl`. Deviation: runs in 7 days is the total run count (the list route has no per-week count). (built, 17 Dec 2026)
13d. **Automation wizard** (`/automations/new`, `/automations/:id`, screen 20, S29; `automation.write`): four `Spec.step` steps: When (name, kind, event, active), Conditions (`Spec.conditions` drawn with `Form.ruleBuilder`, `maxDepth 1`, the server's `match-count` as the builder's `matchCount`), Actions (`Spec.rows`: kind, value or note, one to ten), Review (rule as a sentence and a dry run of the first ten tickets). A server 422 on `actions.<n>.value` lands on that row of step 3. Not built: delete from the UI (the route exists), a negated group (the wire format has no negation; the builder's Not box is ignored). (built, 17 Dec 2026)
13b. **Users, User, Roles** (admin, `user.manage`; S26, 17 Dec 2026, built): `/admin/users` (ServerList with search and role/status filter, "New user" in a Modal with name, email, role and password), `/admin/users/:id` (name, role, availability, capacity and queues in a Form saved with `version`; Deactivate in a ConfirmDialog that names the count the server computed, "2 active tickets return to their queues unassigned"; Reactivate; the own page offers neither a role change nor deactivation), `/admin/roles` (read-only `PermissionMatrix`, 33 permissions in groups, roles locked). Server: `GET /api/users?page=` (paged, `user.manage`; without `page` the flat list of id, name, role for the pickers), `GET /api/users/{id}` (`activeTickets`, `queues`), `POST`/`PUT` with `availability`, `capacity`, `queues`; deactivation ends the sessions, returns open tickets unassigned with a ticket event each, notifies the leads of the queues (kind `unassigned`) and answers `unassigned: n`.
14. **Staff** (admin) and **Settings** (Tabs: Profile with name, signature and availability saved by `PUT /api/me`; Appearance with language, light/dark/system, density compact/normal/comfortable and single-key shortcuts, kept per user on the server and in the browser; built, S6, S24). **Audit log** has a FilterBar (entity, action) beside the search; the CSV export carries the same filters (S24). The bar also has an Actor filter (a person, from `GET /api/users`) and a Period filter (between two days, sent as `user`, `from`, `to`); the export keeps them (S24 finished, 17 Dec 2026).

Also: a search and command palette (`Ctrl+K`, API `/api/search`; built, S20), and the Norwegian and
English copy for every text.

### Search, palette and keys (S20, 16 Dec 2026: built)

35. **Search results** (`/search?q=`, `Page/Search.elm`): four sections (tickets by subject or `#id`, messages through FTS5, customers, organisations), each paged by 20 with its own total (`GET /api/search?q=&kind=&page=`); the matching words are marked with `ListItem.highlight`. The text is kept in the address. Articles join as a fifth kind (S33, built): a title, keyword or body match, drafts and articles in review only for their author and for `kb.publish`. A text under two characters finds nothing; the FTS text is passed as one quoted string with `"` doubled, so operators are only words. Every kind goes through `visibleTickets` where it reaches a ticket (customers and organisations are not ticket-scoped, as before).
- **Palette** (`Palette.elm`, `Mod+K` or the top-bar search field): Go to, Actions (new ticket, take next, language, dark/light, keyboard shortcuts), "This ticket" on a ticket (assign to me, set status), command words with an argument (`ticket 120` or `sak 120` opens ticket 120), "Search everywhere for ...", a section per kind from `/api/search` (up to ten each), and the last five picked hits as recent. It never imports `Types`: an item is a `Palette.Command` that Main carries out, so the same code path runs as for keys and menus.
- **Shortcut help** (`?`, or User menu, Keyboard shortcuts): `ShortcutHelp` over the one list in `Keys.elm`.
- Keys added: `g o` organisations, `g s` search, `/` search, `?` help, `Mod+K` palette. `g k` and `g r` wait for their screens (S33, S25).
- **Single-key shortcuts** (`users.single_key_shortcuts`, `PUT /api/me` with name, signature, availability, `singleKeyShortcuts`; `profile` in the session answer; switch on Settings): off leaves only `Mod+K` and Escape (`Ctrl+Enter` is a key of the reply box's editor and always works there); letters and `g` sequences go, the palette stays, and the help says so in its title.
- After a route change by key or palette the focus goes to the content (`AppShell.goToContent`).

### Live updates (S19, 16 Dec 2026: built)

- Poll: `GET /api/changes?since=<audit id>` every 10 s while the tab is visible and Live is not paused; the first answer only sets the position. Entity `ticket` refreshes the dashboard, the inbox (list and selected ticket, `Page.Inbox.refresh`, never `open`), the ticket list and the open ticket; `notification` refreshes the bell. A page with a form or dialog (customers, macros, SLA, views) is not refreshed.
- Live mark (`#live-mark`): pauses and resumes the polls. Bell (`#bell-trigger`, unread count in `#bell-unread`, list `#bell-list`, newest ten, kinds assigned, customerReply, slaBreached, badRating). Offline banner (`#offline-banner`) after two failed polls; Try again polls at once.
- Demo menu (only with `--demo`, permission `demo.simulate`): Simulate new ticket (anywhere), and on a ticket Simulate a customer reply, Simulate a customer rating (cycles 5, 4, 2, 3, 1; only a solved ticket takes it) and Simulate Jonas replying here.
- Notifications (S27, 17 Dec 2026, built): the bell's popover and `/notifications` (screen 34) are one `NotificationCenter` (unread-only switch, Mark as read, Dismiss, Mark loaded as read, unread count from the server). `POST /api/notifications/read` and `/dismiss` take `ids` (read also `all: true`) and change only the caller's own rows; when that fails the item is as it was, and a toast says that the notifications were not changed; opening an item marks it read and goes to its ticket. Settings has a Notifications tab with a switch per kind (assigned, customerReply, slaBreached, badRating, unassigned, automation); `PUT /api/me` `notificationsOff` (known kinds only, else 422) is stored in `users.notification_kinds_off` (migration 15) and `notify` writes nothing for a kind that is off. `GET /api/notifications?limit=` 1 to 100 (default 30; the client asks for 100).

## Data model (SQLite)

- S18: `tickets.snoozed_until` (migration 12; '' when not snoozed). `POST /api/tickets/{id}/snooze` (`snoozedUntilAt` ms, future, at most 30 days; null clears; event `snoozed`); a customer message clears it, and `runScheduled` clears the ended ones. `GET /api/inbox?view=needsReply|mine|unassigned|breaching|snoozed` (by `next_due_at, id`; rows add `awaiting`, `preview`, `hasDraft`, `snoozedUntilAt`). `POST /api/inbox/next` (`ticket.assignSelf`): one `UPDATE ... WHERE id=(SELECT ... LIMIT 1) AND assignee_id IS NULL RETURNING id` in the write transaction; 200 `{ "ticket": null }` when none. `GET /api/counts` adds `inbox.<view>`.

- `users` (role, role_name, hash, active, availability, capacity, signature, last_assigned_at), `klar_sessions` (token hash, expiry; kept by klar-go)
- `queues` (restricted, version), `queue_members`, `ticket_events` (ticket, at, actor, kind, from, to, cause)
- `tags`, `organisations`, `customers`
- `tickets`: subject, status (`new open pending solved closed`), priority
  (`low normal high urgent`), queue, assignee (nullable), customer, channel, created and
  updated times, `first_response_due`, `resolution_due`, `first_responded_at`,
  `resolved_at`, `version` (optimistic locking), `csat` and its comment
- `ticket_tags`, `messages` (author kind customer/agent/system, `internal`, Markdown body; migration 9: `via` email/web/chat/phone/macro/automation/assistant, empty on older rows and read as the ticket's channel for a customer and web for staff, and `macro_id`)
- `drafts` (user, ticket, body, internal, updated_at; migration 9): one reply draft per person per ticket, deleted when the reply is sent
- `macros` (reply body with `{{customer.name}}`, `{{customer.firstName}}` (S14), `{{agent.name}}`, `{{ticket.id}}` and
  S28 (migration 16): `macros` + `description`, `queue_id`, `active`, `usage_count`, `version`; `macro_bodies(macro_id, locale en|nb, body)` (the English body is also kept in `macros.body`, which automations read); `macro_actions(macro_id, position, kind, value)` with kinds `setStatus`, `setPriority`, `addTag`, `removeTag`, `assignTo` (`me` or a user id). The older `set_status`, `set_priority`, `add_tag_id`, `assign_to_me` columns were copied once and are not read. Placeholders: `customer.name`, `customer.firstName`, `agent.name`, `agent.signature`, `ticket.id`, `ticket.subject`, `organisation.name`. `DELETE` is 409 `inUse` while an automation's `sendReply` names the macro. Seed area `macros_nb`: Norwegian bodies for the six first macros and six new macros with both languages (twelve); the auto-reply rules already hold both languages.
  actions: status, priority, tag, assign to me, internal)
- `saved_views` (owner or none for a system view, name, `key`, `json` from `SavedViews.encode`, `params` (the list's filters), shared, pinned, system, position, version; migration 7)
- `sla_policies` (per priority: minutes to first response, minutes to resolution)
- `klar_audit` (kept by klar-go: at, user, action, entity, summary, detail JSON, idempotency key), `klar_idempotency` (kept by klar-go; per user: key, method, path, body hash, reply), `klar_preferences` (kept by klar-go: one JSON object per user; copied from `preferences` by migration 32)
- `schema_migrations` (versioned, applied in order at start by klar-go). Migration 8 `klar_tables` copies every `audit_log` row into `klar_audit` (same id) and drops `sessions`, `idempotency`, `audit_log`; sessions end once. Server Go (non-test): 7 805 lines before K1, 6 979 after.

The seed is deterministic for a given time and size: 24 staff, 160 organisations, 2 400
customers, 10 500 tickets and about 25 000 messages.

### Attachments (S41, 24 Dec 2026: built)

Table `attachments` (migration 24): `ticket_id`, `message_id`, `name`, `mime`, `size`, `bytes`, `uploaded_by`, `created_at`. A file is uploaded alone (`POST /api/attachments`, multipart `file` and `ticketId`; `ticket.reply` and membership of the queue; at most 2 MiB; PNG, JPEG, GIF, WebP, PDF or text, decided by the first bytes) and is then *unsent*: `message_id` is NULL, only its owner sees it (`unsent` in the ticket answer, so it survives a reload like the draft), and at most 10 wait on one ticket. A reply, a note (`POST /api/tickets/{id}/messages`) or a new ticket (`POST /api/tickets`) takes files over with `attachmentIds`; an id that is not my unsent file for that ticket refuses the whole write (422). `GET /api/attachments/{id}` (`ticket.read`) answers 404 when the ticket is not visible to the person or the file is someone else's unsent one. `DELETE /api/attachments/{id}` removes my own unsent file; a sent one is 409 `attachmentSent`. A merge moves the sent files with their messages. The scheduler deletes an unsent file after 1 day (no ticket) or 30 days (on a ticket). The printed ticket names the files.

Migration 25 (S43) adds indexes only: the two name lists, one covering index for the reports, commented ratings, agents' public replies, articles by date, and the ticket list in its two time orders with the queue in the index.

`GET /api/session`, sign-in and the demo switch carry `servedAt`, the server's own time in milliseconds (S44). The client counts every "left" and "late" from the server's clock, not from the clock of the person's machine.

In the client `Attach.elm` holds the queue (`UploadQueue`, one request and one key per file, progress, Retry, Cancel, Remove) for both the reply box and the new-ticket form; a send waits until no file is on its way or failed. Pictures are drawn in the conversation, every file has a download link with its size (`Page/Ticket/Files.elm`). Deviation: a klar-go file answer is always a download, so a picture opened from its link is saved, not shown in a tab.

## SLA rules

Since slice S8 (15 Dec 2026) a ticket carries three clocks in business minutes of its plan's
calendar (details in `sla.go`, `ticket_state.go`, `scheduler.go`). **First response**: from
creation to the first public agent message (an internal note does not stop it); a phone or
chat ticket made by staff has it met at creation. **Next response**: from each customer
message after the first response to the next public agent message. **Resolution**: from
creation to solved; while the ticket is `pending` and `waiting_on = customer` it is paused
(business minutes of the pause are added to the due time; `waiting_on = vendor` does not
pause); a reopen counts the time spent solved as paused. `next_due_at` is the earliest running
due time (sentinel `9999-12-31T00:00:00Z` when none runs) and `at_risk_at` belongs to the same
clock; both are written by `applySLA`, never at read time. Display state, one SQL condition
each in `slaWhere` and mirrored in `slaStateOf`: **breached** (`next_due_at <= now` or a
resolution breach stamp), **atRisk** (`at_risk_at <= now`), **paused**, **ok** for active
tickets; **met** or **missed** (a breach stamp) once solved. Every ticket answers
`sla: { state, clock, dueAt, remainingMinutes, running, planName, calendarName, asOf }` and `awaiting`
(`agent`/`customer`). `sort=due` orders by `next_due_at`. The plan is chosen at creation and
when the queue changes; a priority change recomputes the due times from `created_at`.
`GET /api/sla/preview?customer=&queue=&priority=&channel=` answers the plan and due times a
new ticket would get. `GET /api/session` carries `zone` (name, `defaultOffset`, `eras` newest
first as `{startMinutes, offset}`) for the years today-2 to today+1. The scheduler goroutine
(`runScheduled`, every 60 s) stamps running clocks past their due time once and writes
`ticket.slaAtRisk` / `ticket.slaBreached` audit rows by "System" (they move to ticket events
in S10).

State machine (`checkMove`): nothing moves back to `new`; `solved` goes to `open` or
`closed` only; pending needs `waitingOn` (no server default since S9, 15 Dec 2026: a missing one is 422 on
`waitingOn`; a save that leaves the ticket pending keeps it; a macro that sets pending
means `customer`; the inbox key `p` and the edit form send `customer` explicitly, the ticket page asks) and, for
`customer`, a public agent message on the ticket or in the same request (422 code
`replyFirst` on `status`); solved needs an assignee (a reply that solves takes the ticket for
its author). A customer message on `pending` or `solved` opens it (`reopen_count` counts a
solved one); on `closed` it is refused (S32 adds follow-ups). Deviation from the plan, kept
until S22: an agent may close a solved ticket and a lead may reopen a closed one.

### SLA arithmetic and plans (slice S7, built in `calendar.go`, `sla_plans.go`, `sla_seed.go`)

Business-hours calendars (`calendars`, `calendar_hours`, `holidays`, zone
Europe/Oslo) give `addMinutes`, `minutesBetween` and `atRiskAt`, stepping by day segment.
Three seeded calendars: Always (24/7), Extended (Mon-Fri 07:00-20:00, Sat 10:00-15:00) and
Oslo office (Mon-Fri 08:00-17:00); Norwegian public holidays for today-2 to today+1 on the
last two (Easter by the anonymous Gregorian algorithm; two holidays on one date share a row).
Three plans (`sla_plans`, first active by position that matches the organisation plan and
queue; the last matches all) with 4 priorities x 3 targets each: Enterprise 24/7, Business,
Standard. Organisation plans are `standard`, `business`, `enterprise` (decided 15 Dec 2026:
`free` and `team` became `standard`). At risk = target + paused minutes - max(15, target/5)
business minutes. `GET /api/sla/plans` and `GET /api/calendars` (permission `ticket.read`).
S36: `PUT /api/sla/plans/{id}`, `PUT /api/sla/plans/order`, `GET` and `POST /api/sla/recalculate`, `PUT /api/calendars/{id}` (all `sla.write`). The old `/api/sla` is gone and nothing reads the `sla_policies` table;
tickets no longer read them. Migration 4 adds the ticket state columns (`next_due_at`,
`at_risk_at`, `waiting_on`, `created_day`, ...); `backfillDerived` (startup and seed) fills
them for old rows.

### Contact reasons (slice S11, 16 Dec 2026)

`topics` holds 6 product areas and 24 contact reasons in the demo (`GET /api/topics`; changed in the app since X6, see "Contact reasons").
A ticket has an optional `topic_id`; the ticket JSON carries `topicId`, `topic` and
`topicNb`. `GET /api/tickets` filters with `topic=<ids>` (an area id matches its reasons)
and sorts by `topic`. A ticket is solved only with a reason: `topicId` on `PUT
/api/tickets/{id}` or `POST /api/tickets/{id}/messages`, else 422 on field `topic`.
Client: a "Contact reason" choice in the edit form, a badge in the ticket header, a filter
and a hidden column in the ticket list.

### Customer survey (X2, 24 Dec 2026: built)

`/survey/<token>` (`Page/Survey.elm`) is the only page for someone without an account: no shell, in the customer's language with a switch to the other. It shows the customer's first name and the ticket's number and subject, takes a rating of 1 to 5 and an optional comment (1 000 characters), and then thanks. It says so when the ticket is already rated, open again or merged, or was first solved more than 30 days ago.

Table `surveys` (migration 26): `ticket_id` (primary key: one link per ticket), `token` (128 random bits), `created_by`, `created_at`. `POST /api/tickets/{id}/survey` (`ticket.reply` and membership of the queue) answers `{url}`, the same one every time; 409 `notSolved`, `alreadyRated` or `surveyExpired`. `GET /api/surveys/{token}` is public; `POST /api/surveys/{token}` (`{score, comment}`) is the only change anyone may make without a session. A rating goes the same way as one from the demo menu: it tells the assignee when it is 1 or 2, starts the automations on `csat.received` and is audited as `ticket.rated`, with no user when nobody was signed in ("Customer" on the screen). The token is not written to the audit trail or to the stored answers (`NoReplay`).

The rating card of a solved ticket has "Make a survey link", then the link with Copy. The desk sends no mail: the agent pastes the link into the reply.

### Import of customers (X1, 24 Dec 2026: built)

`/customers/import` (`Page/CustomerImport.elm`, `customer.import`: team lead and admin), from "Import (CSV)" on the customer list or the command palette. Three steps: choose a file; see every row, those with problems first, each problem in words; press "Import n customers", which makes the customers of the rows without problems.

The file is CSV in UTF-8 with commas, semicolons or tabs, English or Norwegian headings, at most 1 MB and 2 000 rows. Name, email and organisation are required columns; phone, language (blank is English) and notes are optional; other columns are ignored, so an edited export can be read back. The organisation is found by its name and must exist. A row is refused for what the customer form refuses, for an address that a customer has, and for an address earlier in the same file.

`POST /api/customer-imports` (multipart, `file`) answers 201 `{id, fileName, ready, rows: [{line, name, email, phone, org, language, notes, problems: [{field, message}]}]}`, or 422 on `file` when nothing can be read. `POST /api/customer-imports/{id}/confirm` is for the person who uploaded the file (404 for others), checks the rows again and answers `{created, skipped}`; 409 `alreadyImported` or `nothingToImport`. Table `customer_imports` (migration 27) holds the draft; its rows are emptied when the customers are made, and a draft nobody confirms is deleted after a day. Each customer has its own `customer.create` in the audit trail beside one `customer.import`.

### Shift plan (X3, 24 Dec 2026: built)

`/shifts?queue=&date=` (`Page/Shifts.elm`; everyone reads, `shift.write` changes: team lead and admin). On top the week of the queue, people by days with their hours; a cell goes to its day. Below, a month calendar, previous, next and today, and the day as a `TimeGrid` with a column for each person who works that week. A line says how many work and which opening hours nobody covers. A lead makes a shift with "New shift" or in the grid, drags it or moves it with the keyboard, and opens it to change or delete it. The dialog reads an end before the start as the next day.

Table `shifts` (migration 28): `queue_id`, `agent_id`, `starts_at`, `ends_at`, `version`. Rules: an active member of the queue who is not an observer, 15 minutes to 12 hours, and never two shifts at once for one person, whatever the queue. `GET /api/shifts?queue=&date=` answers the week (Monday to Sunday, Oslo time) of the date: `{queueId, from, to, agents, shifts}`; `GET /api/shifts/coverage?queue=&date=` answers `{date, agents, open, gaps}`, with the opening hours of the queue's SLA plan or else the last plan. Without parameters both take the person's first queue and today. `POST /api/shifts`, `PUT /api/shifts/{id}` (with `version`, 409 `conflict`) and `DELETE /api/shifts/{id}`. A restricted queue's plan is a 404 for those who may not see the queue.

Round robin (automations and the bulk action) picks somebody on shift in the queue now before anybody else; among them, and when nobody is on shift, the old order holds (fewest active tickets, longest since the last one). A ticket never waits because a plan was not made.

### A desk without demo data (X4, 24 Dec 2026: built)

`helpdesk --db <file> --create-admin <email> [--admin-name <name>]` makes the first administrator and stops (`server/desk_start.go`). It asks for the password on standard input (10 characters or more). Into an empty database it also writes what a ticket cannot do without: the queue "Support", the three calendars and SLA plans of the seed, and eight contact reasons in four areas, in both languages. It refuses when an active administrator exists, in a demo database, and together with `--demo`; and `--demo` refuses a desk that was started this way, so the synthetic company never lands in real data. It is a command and not a page because whoever can run it already owns the database, while a page for a stranger would be a race for the first visitor.

Passwords (X5): everybody changes their own under Settings, tab Password (`PUT /api/me/password`, `current` and `password`), and stays signed in while every other session ends. An administrator gives somebody else a new one on the user's page (`PUT /api/users/{id}/password`, `user.manage`), which ends all of that person's sessions; their own needs the old one. The passwords of the demo users cannot be changed, because the sign-in page shows them. Audit `user.password` and `user.passwordReset`; code `server/passwords.go`, `Page/Password.elm`.

The rest is done in the app: `POST /api/queues` (`queue.manage`; the button "New queue", the same drawer as Edit), `POST /api/organisations` (`organisation.write`; `/organisations/new`, the same form as the edit, which now also has the name and the domain), users and customers as before. Contact reasons are changed under `/admin/reasons` (X6). A share of nothing is a dash and not 0 %: the dashboard's gauge and the SLA report.

## API conventions

- JSON under `/api`; session cookie `helpdesk_session` (HttpOnly, SameSite=Strict).
- Lists answer `{ items, total, page, size }` with `page`, `size`, `sort`, `dir` and
  per-list filters; an unknown sort or filter value is a 422 with a field message.
- Every POST, PUT and DELETE carries an `Idempotency-Key`; sign-in is the one exception. A
  repeat answers the first reply (`Idempotent-Replay: true`) and writes nothing; the same key
  for another user or path is a 422; a failed request stores nothing. A write with a new key that asks for
  what is so already changes nothing: no audit row, no line in the history, no new version.
- Errors are `{ code, message, fields }`; `fields` is keyed by the JSON field name. A stale
  `version` is a 409 `conflict` with the current ticket.
- Every write writes its audit row in the same transaction as the change.
- `GET /api/health` (no session) answers `{ status, app, schema }`. Every answer carries six
  security headers (S3, 14 Dec 2026). `--clock <RFC 3339>` is accepted only with `--demo`.

## Main journeys

1. **Triage**: sign in as an agent, open the unassigned `new` tickets sorted by due time,
   take one, reply, mark it pending or solved.
2. **Breach hunting** (lead): open the "Breached SLA" view, reassign tickets to agents with
   a light load, check the dashboard.
3. **Macro**: apply "Refund issued" to a ticket: the reply is rendered with the customer's
   name, the ticket is solved and tagged.
4. **Conflict**: two agents edit one ticket; the second gets a 409 and sees the current
   version.
5. **Administer**: an admin adds an agent, a lead changes an SLA target, the audit log shows
   both.

## Automations (S22, 16 Dec 2026)

Tables `automations`, `automation_actions`, `automation_runs`, `automation_pass` (migration 14). A trigger rule runs inside the write transaction of the event (`ticket.created`, `ticket.updated`, `message.customer`, `message.agent`, `sla.atRisk`, `sla.breached`, `csat.received`); hooks are in `insertTicket`, `updateTicket`, `customerMessage`, `addMessage`, `recordRating` and `sweepSLA`. Time rules run from `runScheduled` when the clock hour changed. Actions use direct SQL and call no hook, so an automation never triggers another. Each rule runs in `SAVEPOINT auto_<id>`; an error rolls back that rule only and logs a `failed` run. `period_key` is `<event>:<causing row id>` for a trigger (message id for message events, last ticket_events id for the others, ticket version for a rating) and `<status>:<status_since>` for a time rule. Values of conditions: ids for queue, topic, assignee and tag; plain words for the rest. `sendReply` takes a macro id or a literal text, `English||Norsk` for two languages, sent as "Tindra Support"; `notify` takes `assignee`, `leads` or `user:<id>`. Deviation: `rule_json` is empty for the seeded rules (S29 fills it when the wizard saves). Round robin: online members of the queue under capacity, fewest active first, then oldest `last_assigned_at`; the bulk action `roundRobin` uses the same pick per ticket. The observer role has no `automation.read` (it is in the staff set).

## Automation writes (S29, 17 Dec 2026)

`POST /api/automations` and `PUT /api/automations/{id}` share `validateAutomation`: name 2 or more, kind and event consistent, known fields and operators, a time rule needs hours, 1 to 10 actions whose values are checked per kind (ids exist, enumerations, a note is not empty, `sendReply` names an existing macro, `notify` is `assignee`, `leads` or `user:<id>`); errors are `actions.<n>.value`. A body with a name is the full rule (replaces actions, bumps `version`, 409 on a stale one); a body without is the active switch. `DELETE` removes the rule and its runs. `PUT /api/automations/order` takes `{ids}`: those rules take each other's places by position (a tab's rules reorder without touching the other tab); unknown or repeated ids are 422. `POST /api/automations/match-count` (a read: no key, no transaction) answers `{count, capped}`; `POST /api/automations/dry-run` (a write route, because it needs the transaction) answers `{total, capped, items}` where each of the first ten matches ran its actions in a savepoint that is rolled back. Both use `matchingTickets`: the tickets the person may see (`visibleTickets`) that are not closed, and closed ones too when a condition asks for the status Closed, pre-selected in SQL (`candidateWhere`, shared with the time rules of the engine; an "all" rule also by its hours in status; cap 5000 candidates), then the engine's own evaluator, so count and dry run agree by construction. Deviation from the plan: the evaluator also runs for the fields SQL could compile (no SQL compiler), which is slower on a rule with no status condition. `rule_json` is what `Rule.encode` gave and is kept so the builder reopens the rule; the wizard reopens from the wire conditions.

## Contact reasons (X6)

`/admin/reasons` (`tag.manage`, editors and above): the reasons grouped by product area (usual queue, words, tickets, status, Edit and Archive or Restore) and a table of the areas. "New area", "New contact reason" and Edit share one `Modal` with two forms. Code `Page/Admin/Topics.elm`, `server/topics_admin.go`.

- Migration 29: `topics` has `archived`, `version`, `words` (one a line) and `code`. `words` NULL means the words of the seeded reason that `code` names (`topicDefs`); the first edit writes the reason's own.
- `GET /api/topics` lists every area followed by its reasons, archived ones too, since lists and filters name them; `offered` says which may be chosen. `?all=1` with `tag.manage` adds `uses`.
- `POST /api/topics` and `PUT /api/topics/{id}` `{ parentId, name, nameNb, queueId, words, archived, version }`; `parentId` null is an area. Names 2 to 60 characters and unique in their area in each language; at most 30 words of 3 to 40 characters. An area and a reason cannot become each other. 409 with the current row on a stale version. Audit `topic.create|update|archive|restore`.
- An archived reason, or a reason in an archived area, cannot be given to a ticket or an article (422), but those that have it keep it, and a rule that sets it goes on. The last reason on offer cannot be archived, since a ticket needs one to be solved.
- The assistant reads the reasons, words and queues of this table. Until X6 it used the numbers of the demo's rows, so on a desk without demo data it proposed reasons and queues that were not there. Usual priority, tags and macro are still known for the seeded reasons only.
- Not built: the order of areas and reasons (a new one goes last).

## Queues and tags (S30, 17 Dec 2026)

Screens 30 and 31, built. `/admin/queues` (`queue.manage`, admin): a client `Table` of the queues (name, description, Open or Restricted badge, member count, open tickets) with Edit per row and "New queue" (`POST /api/queues`, audit `queue.create`). Both open a `Drawer` with a `Form.Spec` form: name, description, the restricted `Switch` and the members in a `Transfer` over the active staff. Save is two requests, one after the other: `PUT /api/queues/{id}` (name, description, restricted, `version`; answers the queue with its new version), then `PUT /api/queues/{id}/members` (`userIds`, `version`) only when the members changed. Both answer the whole queue with `members`, 409 `conflict` on a stale version, 422 on a taken name or an unknown or deactivated person, and write audit rows `queue.update` and `queue.members` with what was changed. `GET /api/queues` sends `restricted`, `version` and `members` (ids) and the member ids only to a person with `queue.manage`. Membership is read live by `requireMember`, so the person removed gets 403 `notQueueMember` on the next write and the ticket page shows the reason.

`/admin/tags` (`tag.manage`, editors and above): a client `Table` (tag chip, colour, used on tickets, Active or Archived, Edit and Archive or Restore). "New tag" and Edit share one `Modal` form (name, colour `Select` with `withColor` dots). `POST /api/tags`, `PUT /api/tags/{id}` (name, color, `archived`, `version`) answer the tag with `uses` (tickets carrying it); audit `tag.create`, `tag.update`, `tag.archive`, `tag.restore`. `GET /api/tags` lists only tags that are not archived; `?all=1` (with `tag.manage`) adds the archived. Creating a ticket, or adding a tag to one, with an archived tag is a 422 on `tags`; a ticket that already carries the tag keeps it and may be edited. Deviation from the plan: rename is in the dialog, not an `InlineEdit` in the row. Migration 17 adds `tags.archived` and `tags.version`.

## Assistant proposals (S35, 17 Dec 2026)

Built. The assistant is simulated: `server/assist.go` is a deterministic classifier, rule-based, running on the server and calling no outside service. It reads the ticket's subject and last customer message and matches them, in lower case, against the English and Norwegian keywords of the 24 contact reasons (`topics.go`); the reason with most matches wins (a tie goes to the longer matched text, then the lower index; no match falls back to the ticket's own reason, and none at all gives no proposals). From the reason it proposes, each only when it differs from the ticket: **queue** (the reason's usual queue, only one the person may see), **priority** (the reason's usual one; an urgent word in English or Norwegian gives urgent, an enterprise plan lifts low and normal to high), **contact reason**, **tags** (the reason's tags that the ticket lacks and that are not archived) and a **reply** (the reason's macro, filled in for this ticket in the customer's language; `topicMacro` maps reasons to the seeded macros, the rest get "Acknowledge"; not for a solved or closed ticket). Each proposal has a rationale ("Matched 'charged twice': Charged twice. 3 similar tickets were solved. ...") and sources: the three newest solved or closed tickets of the same reason and the macro. The knowledge base is not read (S33 adds the article source).

- Table `suggestions` (migration 18): `id`, `ticket_id`, `revision` (the ticket's `version` when made), `kind` (queue, priority, topic, tags, reply), `before`, `after`, `value` (what applying writes), `rationale`, `sources` (JSON), `created_at`, `decided_by`, `approved`, `reason`, `decided_at`.
- `GET /api/tickets/{id}/suggestions` (`assist.use`): `{ revision, items, hint }`: the newest 30 rows oldest first, the ticket's version now, and a one-line hint for the inbox. Ticket sources the reader may not see are dropped on every read, whoever made the proposals (`visibleTickets`).
- `POST /api/tickets/{id}/suggestions` (201): replaces the undecided rows with new ones made at the ticket's version now; the same ticket at the same version gives the same proposals.
- `POST /api/tickets/{id}/suggestions/decisions`: `{ decisions: [{ id, revision, approved, reason }] }`. A rejection needs a reason (422 on `reason`). A proposal that is already decided, or whose revision is not the ticket's version now, makes the whole request 409 `stale`, nothing written. The approved ones are applied in the request's transaction: queue (needs membership of the new queue), priority (the SLA clocks are planned again), reason, tags added to the ticket's own, and the reply as a public agent message with `via = 'assistant'` (approving it sends it). Events carry `cause = 'assistant'`; one audit row `ticket.assist` says how many were approved and rejected. Counting decisions in the Agents report is left for the reports slice. The proposals a decision leaves open follow the ticket to the version it makes, so they can be approved one by one; one whose own field an automation changed meanwhile, and all of them after a change by somebody, are stale.
- Screen: the Assistant tab of the ticket's right column (`Page/Ticket/Assistant.elm`), beside Details, with `AiReview` under the banner "Simulated assistant: rule-based, runs on this server, calls no outside service." The deep link `/tickets/:id/assist` opens the same page with the tab in front. `AiReview` needs every proposal decided before it saves; "Approve all" (`Shift+.`, the character `>` on a US keyboard) approves each in one request without the review. Similar tickets are real links under each proposal (`AiReview` shows a path as text). A proposal made before another change shows "The ticket changed after these proposals were made" and a "Propose again" button instead of the review; a 409 on save says nothing was saved and loads the ticket. In the inbox an unassigned ticket's detail shows the hint and a link to the assistant. Keys: `.` opens the assistant (on the ticket page and from the inbox), `Shift+.` approves all.

### Knowledge base (S33, S34: built)

13. **Knowledge base** (`/kb`, `/kb/category/:id`, `Page/Kb.elm`): built. `Splitter` with the category `Tree` (counts, filter box) and the article list with search and paging; API `GET /api/kb/categories`, `GET /api/kb/articles?q=&category=&topic=&status=&locale=`. `reviewer=me` lists what waits for me, shown as "Waiting for your review" above the list for those with `kb.publish`. A row says "Linked in N tickets" when a reply linked it. New article for `kb.write`; New category and Edit category (a dialog, two levels) for `kb.publish`: `POST /api/kb/categories`, `PUT /api/kb/categories/{id}`.
14. **Article** (`/kb/:id`, `Page/Article.elm`): built: Markdown, contents list from `Markdown.headings`, status, language, author, and "Use" (linked in N tickets, M solved without a reopen, the newest ten the reader may see). `GET /api/kb/articles/{id}` answers `allowed` (`edit`, `submit`, `decide`, `archive`, `reopen`, `restore`), and the page shows only those actions. Review: `POST /api/kb/articles/{id}/status` `{status, reviewerId, comment, version}` with draft > review (a named editor who is not the author), review > published or > draft (comment required) by the named reviewer, a lead or an administrator but never the author, published > archived > draft; any other move is 409 `badTransition`. Notifications: `reviewRequested`, `articlePublished`, `articleReturned` (they open the article). Tables: `kb_categories` (6 areas, 24 reasons below them), `kb_articles`, `kb_revisions`, `ticket_articles` (migration 21). Seed area `kb`: 48 English and 7 Norwegian articles, one a draft and one in review, both by the agent, 171 revisions (small seed: 14 articles, 30 revisions).
15. **Article form** (`/kb/new`, `/kb/:id/edit`, `Page/ArticleEdit.elm`, `kb.write`): title (3 to 160), category (`TreeSelect`), contact reason, content language, keywords (at most 20), Markdown beside its preview (at most 50 000), and a note for the history. `POST /api/kb/articles` makes a draft; `PUT /api/kb/articles/{id}` saves with `version`. An author edits an own draft; `kb.publish` edits anything that is not archived. A 409 opens the `ConflictResolver`. A dirty form asks before it is left, and a lost session keeps the draft.
16. **Article history** (`/kb/:id/history`, `Page/ArticleHistory.elm`): every save is a version; pick two and see the `Diff`; Restore (`kb.publish`, `POST /api/kb/articles/{id}/restore`) makes a new version with the old title and text.

Articles in replies: the reply box has "Article" (key `i`), which searches published articles and inserts `[Title](https://<site>/help/<token>)`, the public address. The server reads the articles from the addresses in the text (`/help/<token>`, and `/kb/ID` of older drafts), and the client still sends `articleIds` for the latter; an article that is not published is 422. The Related tab lists the linked articles, and the Volume report has "Reasons with no linked article".

### Reports: CSAT and agents (S38, screens 25 and 26: built)

One definition (`csatOf`, `server/reports_csat.go`): customer satisfaction is the share of ratings that are 4 or 5, shown with the response rate (ratings / customers asked; solving a ticket asks). The dashboard tile, the CSAT report, the agents report and the organisation list use it. A report counts tickets created in its period.

17. **CSAT report** (`/reports/csat?from=&to=&queue=`, `Page/Reports/Csat.elm`, `report.read`): good share, response rate and bad ratings (opens the list of those tickets); distribution (donut), number of ratings and good share over time, and the newest 100 comments with a link to the ticket.
18. **Agents report** (`/reports/agents`, `Page/Reports/Agents.elm`, `report.read`): per assignee the tickets, solved, median first response in business minutes, share solved with one reply, share reopened, good ratings, and the assistant proposals accepted. A row opens that agent's tickets of the period.

The dashboard's CSAT tile links to the report of the same 30 days in scope All.

### Organisation page and form (S37, screen 12: built)

19. **Organisation** (`/organisations/:id`, `Page/Organisation.elm`, `customer.read`): plan, the SLA plans its tickets get (over the queues the reader sees), account manager, domain, notes; tiles for tickets in 12 months (with a sparkline), breached in 30 days, good ratings in 90 days and MRR; the ten open tickets that are due first; its customers.
21. **Assistant chat** (S39, 24 Dec 2026: built; `Page/Ticket/Chat.elm`, `server/assist_chat.go`, `assist.use`): `AiChat` under the proposals in the Assistant tab. The question is matched against keywords in English and Norwegian: summarise, similar tickets (up to three links), explain the SLA, draft a reply (the macro of the contact reason, filled in); anything else gets what it can do. `GET` and `POST /api/tickets/{id}/assist` (question 1 to 2 000 characters), `GET /api/assist/runs/{id}?after=n` hands out the next of 3 to 8 pieces, `DELETE` stops and keeps the pieces read. The conversation (table `assist_messages`, migration 23) belongs to one person on one ticket and changes nothing on it; "Use as reply" puts the draft in the reply box and shows only for those who may reply.
20. **Organisation form** (`/organisations/new` and `/organisations/:id/edit`, `Page/OrganisationForm.elm`, `organisation.write`): name (2 to 120 characters, unique whatever the case), domain (optional), plan, MRR in the organisation's currency (0 or more), account manager (an active user) and notes (at most 2 000). Choosing another plan shows how many active tickets will get another SLA plan. The save chooses their SLA plan again and derives their clocks; solved and closed tickets keep theirs. A save on an old version is 409 and is resolved field by field.
