# Northstar: specification

Northstar is the calendar and scheduling system of one company, **Solvarden Group AS**, a Nordic
wholesale and distribution group. The build plan is `plans/apps/calendar.md` (sections 1-4
are condensed here); where this file and the plan disagree the plan wins and this file is
corrected. Written in slice N0, 14 Dec 2026. Seed text is English; the interface is English and
Norwegian (Bokmål).

Northstar already exists and has users' databases, so this specification starts from what runs
today and says what each slice adds. Existing routes, databases, the `/calendar-app/` mount
prefix and the frozen browser tests do not change behaviour (section 6).

## 1. Product

Personal and shared calendars, meetings with invitations and replies, recurring series with
exceptions, meeting rooms, a scheduling assistant that finds a time across people, rooms and
time zones, and a work register whose deadlines land in calendars. Extensions after the core:
booking pages for outsiders and a room display. Measured against Google Calendar, Outlook,
Notion Calendar, Calendly and Robin. What Northstar must also do well:

1. Creating and moving is direct: click or drag on the grid, title, Enter; drag to move or resize; undo.
2. Repeating meetings behave: this event, this and following, all events; a moved occurrence stays
   moved; 09:00 stays 09:00 across a clock change.
3. Conflicts are shown before the save: the editor says who is free, busy, out of office or asleep.
4. Invitations are a life cycle: reply with a note, the organiser sees the tally, a time change asks
   everyone again, out-of-office declines by itself, a reminder arrives before the meeting.
5. Finding a time is a tool: every attendee side by side, working hours per zone, ranked suggestions,
   a room that fits.
6. A room is never double-booked, has capacity and features, may need approval.
7. Privacy has levels: full detail, free/busy only, private events inside a shared calendar.
8. The keyboard is first class: `c` create, `d w m a` views, `t` today, `j k` period, `/` search,
   Ctrl+K, `y m n` to answer an invitation.

## 2. Roles and permissions

Five organisation roles (`work_employees.role`): administrator, manager, employee, facilities,
auditor. Seven demo users; the six existing ones keep their addresses and are the only entries of
`config.json` `demo`: Ada Lovelace (administrator, ada@example.com), Bob Hansen and Dana Solberg
(managers), Cleo Berg and Frida Nilsen (employees), Evan Lund (auditor). The seventh, Gro Aasen
(facilities, `employee5000@example.test`), is in the separate field `demoMore`.
Demo sign-in is one click (`POST auth/demo`); the password comes from `CALENDAR_DEMO_PASSWORD`.

| Permission | admin | manager | employee | facilities | auditor |
|---|---|---|---|---|---|
| `calendar.read` | x | x | x | x | x |
| `calendar.write` | x | x | x | x | |
| `directory.read` | x | x | x | x | x |
| `room.read` | x | x | x | x | x |
| `room.book` | x | x | x | x | |
| `room.manage` | x | | | x | |
| `room.decide` | x | | | x | |
| `booking.manage` (E1) | x | x | x | x | |
| `booking.manageAny` (E1) | x | | | | |
| `people.manage` | x | | | | |
| `org.manage` | x | | | | |
| `work.assign` | x | x | | | |
| `work.approve` | x | x | | | |
| `report.read` | x | x | | x | x |
| `audit.read` | x | | | | x |
| `export.csv` | x | x | | x | x |
| `import.run` | x | x | x | x | |

Per-record rules, checked in the handler: the calendar ACL role (owner, writer, reader,
freeBusyReader, none); an attendee may read the event and change only the own reply; a private
event shows time and "Private" below writer; a restricted room is bookable only by its listed
departments; a person edits only the own working hours; nobody changes their own role or
deactivates themselves. A calendar without any role is 404, never 403.

The table is `server/permissions.go`; `GET api/permissions` serves it, and the page Users and roles shows it. The older routes check
the same roles in their own way (`requireRole`, workplace roles, calendar ACL). `server/legacy_guard.go` stands before every older
route that writes and asks for `calendar.write`, `import.run` (import and connected accounts) as well, so an auditor who owns a calendar still changes nothing in it.

## 3. Data model

- Times: Unix seconds UTC in indexed integer columns plus the Google JSON in `record`. New routes
  answer Unix milliseconds (`startMs`, `endMs`) plus `zone`; writes send wall-clock text plus
  `zone`. All-day events are date ranges with an inclusive `to` on new routes; the legacy API keeps
  its exclusive end date. Every timed event has an IANA zone; a series repeats on that wall clock.
- Zones on the client: `GET api/zones` (curated list) and `GET api/zones/<name>` (eras 2015-2040 for
  `Time.customZone`); N0 delivers both.
- One event lives once in the organiser's calendar; people and rooms take part through
  `event_attendees` rows. `occurrences` is the read model for every range question (N6a).
- Events storage (N6a, 15 Dec): events are no longer part of the in-memory aggregate. `loadState`
  reads users, calendars and preferences only (sessions since N6c are SQL lookups); `saveState` never touches `events`.
  `server/events_repo.go` holds every statement on `events`: `putEvent` (record, columns
  `start_utc`..`version`, `event_attendees` rows with an owner row for personal calendars,
  occurrences inside the horizon, `eventHooks`), `deleteEvent`, `deleteCalendarEvents`,
  `eventByID`, `eventByUID`, `eventsInRange`, `eventsForAttendee` (the "attendee sees it in the
  primary calendar" rule), and for Google mirrors `putMirrorRecord` plus `putMirror` (columns and
  occurrences from `googleProjection`). Migrations 4 `event columns`, 5 `attendees`,
  6 `occurrences` backfill from `record`. Horizon: 24 months back, 18 ahead
  (`metadata.occurrence_horizon_start`, `occurrence_horizon`); startup extends it when less than
  12 months remain. `until_utc` is `9e12` for every series for now. Seeds and the legacy JSON
  import stage events in `calendar.Events` and write them with `putStagedEvents`.
- Aggregate storage (N6c, 16 Dec): `server/state.go`. The legacy `state` (users, calendars,
  per-calendar preferences) is still read whole by the legacy handlers but written as a diff:
  `loadState` remembers the canonical JSON of each row, `saveState` upserts only changed rows
  (`INSERT ... (cols) ON CONFLICT DO UPDATE`, so columns added later survive) and deletes only
  removed ones. Migration 7 `aggregate tables`: `calendars` + `kind` (`personal`, `team`,
  `holiday`, `external`; a holiday kind is never overwritten), `owner_email`, `summary`, `zone`,
  `country`; `calendar_acl(calendar_id, scope_type, scope_value, role)` (rewritten with its
  calendar, removed by a trigger when the calendar row goes); `sessions` + `created_utc`;
  `metadata.state_version`, a random value that triggers on `users`, `calendars` and
  `preferences` renew on every row change by any writer or process. `store.cachedState` reuses
  the rows read before while the version is unchanged. Sessions are not in the aggregate:
  `sessionUser`, `insertSession`, `deleteSession` by SQL (`sessions.go`; the table holds the SHA-256 of the token since N22); `--import-json` still reads the old
  `sessions` field (`legacyStore`).
- Limits: length 5 minutes to 31 days, title 300 characters, 500 attendees, `COUNT` at most 730,
  start at most 18 months ahead.
- Migrations: the legacy `CREATE TABLE IF NOT EXISTS` functions are version 1; later migrations
  append to a Go list (N4a) and are never edited. Tables per slice are in plan section 3.
- Seed (N7a, 16 Dec): `--seed-size small|standard|full`, default `standard`. `small`: 60 directory
  people, 400 tasks, 3 sites, 10 rooms, 24 people with calendars; `standard`: 5 006 people,
  30 000 tasks, 6 sites, 20 rooms, 60 people with calendars, 2 400 department meetings; `full`:
  1 200 people with calendars, 80 rooms. Ids come from a PCG (20260101, 7); the same clock gives
  the same seed. Migration 8 `company`: `sites`, `resources` (rooms; a room has no calendar row,
  its bookings are the events it attends), holiday calendars (`kind='holiday'`, hidden from the
  legacy calendar list). Migration 9 `employee columns`: `work_employees` + `site_id`, `zone`,
  `title`, `manager_email`, `team`, `has_calendar`, `active`, `working_hours`, `version`. Gated by
  `company-v1` and `meetings-v1`, so an older database is topped up at start. Series carry holiday
  EXDATEs; rooms are never double-booked (`TestSeedRoomsNeverOverlap`). Company name
  "Solvarden Group AS" in `api/session`; `config.json` `demoMore` holds Gro Aasen
  (`employee5000@example.test`, role `facilities`).
- Seed (N7b, 16 Dec): single meetings, replies (70/8/7/15 for future meetings), edge cases and demo
  fixtures, gated by `meetings-v2`, `edge-v1`, `demo-v1`; see README "Meetings, replies, edge cases
  and demo fixtures". `demoWeek` skips Saturdays, Sundays and thinned weeks (summer weeks 28-30 and
  every week touching 24 Dec-1 Jan). Room requests are attendee rows with `needsAction` on
  `policy='approval'` rooms. The `full` size has 12 000 single meetings (size rule of the plan).
- `GET api/sites` (`room.read`): `{items, total}` of the company's sites (id, name, city, zone,
  country, address, version); the session carries the site zones. `occurrences?holidays=1` adds
  the holiday calendars of the user's country.
- Go tests seed the `small` size by default (`host` in `server_test.go`); only
  `TestStandardSeedKeepsWorkplaceNumbers` seeds `standard` (`hostSized`) and is skipped with
  `-short`. The frozen browser files run on the standard seed.
- Clock: `--clock` (demo only) takes an RFC 3339 instant or a date read as 00:00 Europe/Oslo and
  starts the server clock there (`resolveClock`, N0). `now()` for new code is `application.clock()`.

## 4. Screens

State: every screen is `built`; the text says what it does and which slice made it. The checklist every screen must
satisfy before a slice sets it to `built` (plan section 4 adds screen-specific lines):

- C-a: Remote states seen in a browser: loading, empty (with next step), failed (with retry), loaded.
- C-b: English and Norwegian text through `Copy`, dates and numbers through Klar.
- C-c: keyboard only; focus visible; dialogs return focus to the opener; the address describes the page.
- C-d: light and dark, compact and comfortable; 390 px wide without sideways scroll.
- C-e: actions hidden or disabled by permission; the server decides (403/404).
- C-f: one `h1`, accessible names, no dangling ARIA ids; a browser case in `scripts/`.

| # | Route | Screen | State | Slice |
|---|---|---|---|---|
| 1 | signed out | Sign in (six demo buttons, email and password, register) | built (legacy; rebuilt N2) | N2 |
| 2 | `#/`, `#/day|week|workweek|month/<date>` | Calendar | built: an address with a date follows the calendar to another view or period (26 Dec 2026); `Klar.TimeGrid` for day, work week, week and month (N1, 15 Dec 2026: click or drag on empty slots opens the editor, move and resize of a single writable timed event saves through PATCH, all-day moves in the month by keyboard, details on open with the focus back on the event, zone with its clock changes from `api/zones`); N8a (16 Dec 2026): the page reads one `api/occurrences` request for the grid's range (all shown calendars and `holidays=1`, a ticket drops late answers), the mini month shows `count` marks from `api/occurrences/days` and week numbers, the title ends with "Week n", month span lists the chosen day with "New event on 17 Dec", holidays are locked neutral all-day bars, masked events read "Private" / "Busy" and are locked, "moved" is in the detail, declined invitations are hidden, a stale Google mirror gets an Alert with "Sync now", the first load of a demo opens `demoWeek`, the second zone has a line under the title, and the keys `c t j k n p d x w m a r` work while the page is shown; N10 (17 Dec 2026): recurring events are no longer locked, a move or resize writes through `PATCH api/events` (`Page/Calendar/Move.elm`), and a series or a meeting with guests first asks in one ConfirmDialog ("n guests will be asked to reply again", scope This event / This and following events / All events); a single event or scope "this" offers Undo (PATCH `undoOf`, 60 s), a refusal springs back with the server's message; Delete "Only <date>" of a served series is DELETE `scope=this`; since then: Undo after a create and a delete, "moved from", the scope question in every way to edit, the View menu and the working hours (N19a), a small window (N21) | N1, N8a |
| 3 | `#/agenda/<date>` | Agenda | built: a mode of the calendar page (`Agenda.elm`, `ListItem` rows); reads `api/occurrences` like the grid (N8a); right-click or menu key on a row (Open, Reply, Delete), "Load 30 more days" in pieces of 30 days; day headers of the grid open the day; Undo toast after a move or resize (server side since N10, `undoOf`); own route `#/agenda/<date>`; one `ListItem` list for each day, whose rows have the menu (N23) | N1, N8a |
| 4 | `#/events` | Events list (ServerList, saved views, CSV, bulk cancel) | built: N8b (16 Dec 2026) `ServerList` over `GET api/events` (search, sort of start, title, calendar, organiser, filters reply, calendar, room, repeats, conflict, organiser, period, page, the list in the address), five locked saved views (Unanswered, Without a room, Meetings without a room: own ones with three guests or more at one site in the next 14 days, `hasRoom=needed`, the list behind the dashboard's number; I organise, Conflicts this week) plus the person's own through `api/saved-views/events`, CSV through `api/events/export.csv` offered as a download link for roles with `export.csv`; bulk cancel of own meetings with a note (N13b); a title opens the event (N8c); the organiser is a name, also in the CSV (N23); a free range of dates only through `from` and `to` in the address | N8b |
| 5 | `#/event/<cal>/<id>[?at=<startMs>]` | Event detail | built: N8c (16 Dec 2026) `Page/Event.elm` over `GET api/events/<cal>/<id>`: title as subtitle under a stable h1 "Event", breadcrumbs, when in my zone and where the event is, the rule in words (`Recurrence.describe`, English and Norwegian) or "Repeats by a rule this page cannot show", rooms or "No room" ("No room on this date" for a skipped date, N11a), place, visibility, status, my reply, the description as `Markdown`, the guests with their reply, a note, and their own time of day and zone (a `VirtualList` from 50 guests), the tally, a History tab (`AuditLog` with `Diff` for the changes); a private event is its time and "Private" only; no role or no such event is the Not found page; links from the details dialog ("Open the event page"), the agenda menu ("Open event page") and the title of every row of the events list; Back returns to the same week or list query; the own reply with a note (N15a), a room that waits for approval or was declined says so, with the reason, and so does the history; Edit (N9). An event is deleted where it stands in the calendar (the details dialog, the agenda's menu) or from the list with a note (N13b), not on this page | N8c |
| 6 | `#/event/new`, `.../edit` | Event editor (Form, recurrence, guests, room) | built: N9 (B25, 16 Dec 2026) `Page/EventEdit.elm`, a routed `Klar.Form` over `POST api/events` and `PATCH api/events/<cal>/<id>` (title, start and end as date and time, zone `Select` over `api/zones`, guests as tags with `team:`/`department:` groups and outside addresses, location, visibility, description; the stored rule is kept), the server's 422 on its fields through `Spec.serverKey`, a 409 shows `ConflictResolver` with the stored version and Apply writes the merge into the form, a double Save is one event (`Api.write`), a new event saved with warnings such as `attendeeBusy` opens in its own editor with them in an `Alert`, so the next Save changes it; the end follows the start; reached by "Edit" on the event page (writers, timed events) and "More options" in the quick dialog, which carries everything filled in there (calendar, colour, all day, repetition and guests since 26 Dec); B25 L24 added `LeaveGuard`, the draft kept across a lost session (C13), `RecurrencePicker` and the guest picker over `api/people`; B26 added all-day events (a switch, dates only, Edit on the event page), outside guest addresses (`MultiSelect.creatable`) and the location as free text with the sites as `Autocomplete` suggestions; missing: room field and availability list (N11a, N14a) | N9, N11a, N14a |
| 7 | `#/event/new/find`, `.../edit/find` | Find a time | built (N14b, 24 Dec 2026): `Page/EventEdit/FindTime.elm`, a mode of the editor over the same draft (`Route.draft` keeps the leave guard silent): up to seven people and a room as `TimeGrid` columns with their own working hours, the proposal in every column in red, yellow or green, a drag or a press on a slot moves it for all, fourteen days with the number of times that fit, ten ranked suggestions with a room, public holidays by name; "Must be there" only ranks (it is not stored on the event) | N14b |
| 8 | `#/rooms`, `#/rooms/board/<site>/<date>` | Rooms board | built (N12): `Page/Rooms/Board.elm` over `GET api/rooms/board`, one day with a site's rooms as `TimeGrid` columns, twelve at a time; filters site, floor, date, seats, equipment; a drag books (dialog for the title), an own booking is dragged to another room or time (series and guests ask first), a taken place springs back with the reason; read-only without `calendar.write` and `room.book` | N12 |
| 9 | `#/room-requests` | Room requests (WorkQueue) | built (N12): `Page/Rooms/Requests.elm`, oldest first with the age in working days (a warning after 2), the room's day beside the request, `a` approve, `x` decline with a reason, `m` approve in another free room; No access without `room.decide` | N12 |
| 10 | `#/invitations` | Invitations and notifications | built: share invitations and inbox; N15a (`Page/Inbox.elm`): "Meeting invitations" as a `WorkQueue` over `GET api/invitations` (one row per event with its next occurrence, unanswered first), the person's own day beside the invitation, `y`/`m`/`n`, a note, several answered at once | N15a |
| 11 | `#/search?q=` | Search results | built (N19a): `Page/Search.elm` over `GET api/search`, ten events, people and rooms each with the hit marked, the text in the address; `/` opens it with the focus in the field | N19a |
| 12 | any | Not found; No access | built (N8c): `Page/Status.elm` draws `StatusPage` inside the shell with one h1 and two ways back; Main shows Not found for an address the router does not know (`Route.NotFound`) and No access, naming the permission, for a page whose permission the person lacks (today `calendar.read` for the events list and the event page; no role lacks it, so the page is covered by the compiler and not by a browser case) | N8c |
| 13 | `#/dashboard` | Dashboard | built (N18a): `Page/Dashboard.elm`, one request, failure and retry per tile; everyone: conflicts (the saved view), invitations without a reply, own meetings without a room, focus time left, the next free two hours, the next three meetings, meeting hours per week; with `work.assign` and `report.read` the team's hours; with `room.decide` rooms in use, requests, over capacity and use by site | N18a |
| 14 | `#/people` | People directory | built (N13a): `Page/People/List.elm`, search, sort, filters department, site, role, active, calendar, account, local time now, CSV with `export.csv` | N13a |
| 15 | `#/people/<email>` | Person | built (N13a): `Page/People/Detail.elm` and `Hours.elm`: facts and local time, the week as free and taken time, Meet with, days away (changed in the dialog of N15b), working hours as rows, own only | N13a |
| 16 | `#/audit` | Audit log | built (N13b, 24 Dec 2026): `Page/Audit.elm`, `audit.read`: `ServerList` over `GET api/audit` (search on who and whom, filters record, action and period, sort, page), CSV, a drawer with the change as `Diff`; a row of an event the reader may not open is masked | N13b |
| 17 | `#/admin/users` | Users and roles | built (N13b): `Page/Admin/Users.elm` and `UserDialogs.elm`, `people.manage`: a new person, role and manager (409 path; not the own), deactivation by rule R13 (the counts, then to the manager or cancelled with a note), activation again, and the permission table of the server read-only | N13b |
| 18 | `#/reports/meetings` | Meeting load | built (N18b, 24 Dec 2026): `Page/Reports/Meetings.elm` over `Page/Reports/Shell.elm`, `report.read`: period (up to 366 days) and department in the address, stacked bars per week, a table by department whose sums are the chart's and the API's (J20), CSV | N18b |
| 19 | `#/reports/rooms` | Room utilisation | built (N18b): `Page/Reports/Rooms.elm`, `report.read`: heat map weekday by hour, bars by site, a table by room (booked and bookable hours, used, bookings, average people against seats, declined requests), CSV | N18b |
| 20 | `#/rooms/list` | Rooms | built (N11b, 24 Dec 2026): `Page/Rooms/List.elm`, `room.read`: search, filters (site, policy, seats, equipment, in use), sort and page in the address, CSV; with `room.manage` a new room and "Take out of use" for the chosen rooms or all that match | N11b |
| 21 | `#/rooms/<id>` | Room detail | built (N11b): `Page/Rooms/Detail.elm`: what the room holds, today's bookings masked for the reader, four figures and the heat map of 12 weeks, the history for `room.manage` and `audit.read` | N11b |
| 22 | `#/rooms/new`, `#/rooms/<id>/edit` | Room form | built (N11b): `Page/Rooms/Edit.elm`, `room.manage`: a taken name lands on the name field, the floor is a number from -5 to 200, departments only for a restricted room, leaving asks, a 409 shows both versions | N11b |
| 23 | `#/print/room/<id>?date=` | Door sign (print) | built (N11b): `Page/Rooms/Print.elm`: no shell, light mode, the accepted bookings of `date` in the site's time; the title of a private event is never on the sign | N11b |
| 24 | `#/settings` | Settings | built (N19b, 24 Dec 2026): `Page/Settings.elm`: language, mode and density at once; a form for the zone (or the same as the device), second zone, first day of the week, the view it opens in, length of a new event and reminder; a change in another window (409) keeps what is typed; the own working hours with the form of the person's page | N19b |
| 25 | `#/admin/organization` | Organisation | built (N19b): `Page/Admin/Organization.elm`, `org.manage`: a new site, and the name, address, zone and holiday country of each, in a dialog, speedy meetings and the working hours of people without their own; No access for the other roles | N19b |
| 26 | `#/calendars`, `#/calendars/<id>` | Calendars and sharing | built (N19b): `Page/Calendars.elm`: Mine and Subscribed, on and off the own list; a calendar's page has the form of the dialog (`CalendarSettings.viewPage`) with the zone, sharing, export and delete by name; the dialog stays | N19b |
| 27 | `#/workplace` | Work (tabs Overview, Tasks, Employees, Projects, Audit trail) | built (legacy; in both languages since N20) | N3, N20 |
| 28 | `#/import` | Connections and import | built (legacy; in both languages since N20) | N2, N20 |
| X1 | `#/booking-pages`, `/new`, `/<id>`, `/<id>/edit` | Booking pages | built (E1, 24 Dec 2026): `Page/Booking/List.elm` (search, sort, page, a switch per row that saves at once and shows a refusal beside itself), `Wizard.elm` (four steps: page, times, rules, check; a taken address goes back to the first step), `Detail.elm` (link, switch, figures, bookings, history, delete), `booking.manage` | E1 |
| X2 | `#/book/<slug>` | Public booking | built (E2, 24 Dec 2026): `Page/Book.elm` and `Page/Book/Picker.elm`: no session and no shell; the visitor's own zone, the days and times that are free, name and email, the receipt with the link to the booking; a time that is taken meanwhile keeps what is typed | E2 |
| X3 | `#/book/manage/<token>` | Manage a booking | built (E2): `Page/BookManage.elm`: move and cancel with the link alone | E2 |
| X6 | `#/display/<roomId>` | Room display | built (E3, 24 Dec 2026): `Page/Rooms/Display.elm`, `room.read`: no shell, high contrast; free or busy and until when, the next two bookings, never a private title; "Check in" and "Book 30 min now" with `room.decide` | E3 |
| X9 | `#/calendars/<id>` (own) | Subscribe from other programs | built (E6, 24 Dec 2026): `Page/Calendars/Feeds.elm`; the addresses, when each was last read, a new one shown once, taking one away | E6 |
| X8 | `#/settings` (Delegates), `#/invitations` (Whose invitations) | Delegates | built (E5, 24 Dec 2026): `Page/Settings/Delegates.elm` (name, remove, step down; without `calendar.write` only to read) and a choice on the invitations page for who acts for somebody | E5 |
| X7 | `#/team[/<date>][?people=a,team:B&page=2]`, and "Show a colleague" on the calendar | Team day | built (E4, 24 Dec 2026): `Page/Team.elm`, one day with a column for each person, eight at a time; a colleague's hours over the own week | E4 |

Per-screen detail beyond the checklist (what each shows, which Klar parts) is in plan section 4;
the slice that builds a screen copies its lines here when it sets the state.

## 5. Server

Legacy routes (frozen): `GET healthz`, `GET config.json`, `POST auth/{demo,register,login,logout}`,
`GET auth/me`, `GET api/users`, `POST api/import/google`, `calendar/v3/...` (calendarList, calendars,
acl, events, import), `api/workplace...`, `api/collaboration...`, `api/connections/google...`.
They keep the Google-shaped error body and their own idempotency scope.

Added in N0: `GET api/health` -> `{"status":"ok","app":"northstar","schema":1}`; `GET api/zones`
-> `{items:[{name, city, country, offsetNowMinutes}]}` (about 65 zones); `GET api/zones/<name>`
-> `{name, default, eras:[{start, offset}]}` in minutes, 2015-2040, newest first. Both answer
without a session. The new-route layer (Problem JSON, per-user Idempotency-Key, where only answers that went well are stored, permissions,
list contract) arrived in N4a.

Added in N4b (15 Dec 2026): every answer carries the security headers of COMMON 1.16 (no Origin
check, plan section 6); only `index.html`, `main.js`, `boot.js` and `print.css` are served as
files; `index.html` has no inline script (`boot.js` starts Elm with `{seed, language,
preferences}` and wires the ports `savePreferences` and `printPage`). Sign-in throttle: five
failed passwords per address and minute, or 30 per client address, answer 429 with `Retry-After`
(`throttle.go`, in memory). Legacy calendar writes (`calendar/v3`, `api/import`) write one
`audit_log` row; workplace writes also write `audit_log`. New routes in `session_api.go`:
`GET api/session` (user, role, permissions, preferences, settings with `version`, `zones` with
the eras of the user's zone, second zone and the four site zones, `demoWeek` in demo mode: the
Monday of this week, the next Monday on a weekend), `PUT api/preferences` (locale `en`/`nb`, mode
`light`/`dark`/`system`, density `compact`/`normal`/`comfortable`; unknown token 422),
`PUT api/settings` (merge over defaults, `version` required, 409 `conflict` with `current`,
422 with `fields`), `GET api/permissions`, `GET`/`PUT api/saved-views/<list>` (`{views: [...]}`,
at most 64 KB). The user menu has Language, Mode and Density radio items that save through
the port (localStorage `northstar.preferences`) and `PUT api/preferences`, one save in flight at
a time. Files moved without change: `routes_legacy.go`, `workplace_seed.go`,
`workplace_snapshot.go`, `google_sync.go`; no Go file is over 600 lines.

Added in N10 (B27, 17 Dec 2026), `events_scope.go`: PATCH and DELETE take `scope` (`all`, `this`,
`following`) with `originalStartMs` (the occurrence's start; an occurrence that is already an
exception is addressed by its original start). `this` stores an exception (`recurringEventId`,
`originalStartTime`) and adds an EXDATE to the master, or patches the existing exception;
`this` delete is the EXDATE (an existing exception is cancelled). `following` ends the master
with `UNTIL` = the day before, starts a new series at the occurrence (a COUNT rule that the
body keeps gets COUNT minus the rule dates before), and moves later exceptions and
`occurrence_responses`; `following` delete is the UNTIL step only. `all` with an
`originalStartMs` shifts the series by the dragged occurrence's wall-clock delta; after a rule
change the exceptions the rule no longer produces are deleted and audited. Every write puts a
snapshot (`before`, `exceptionBefore`, `created`, `responses`) in its audit detail;
`PATCH {undoOf: <Idempotency-Key>}` restores it for the same user within 60 seconds (410
`undoExpired` after; 422 for a key with nothing to undo or a `following` write) and deletes
the unread notifications whose `cause` is that key. Undo of a create cancels the event.
A DELETE needs a JSON body (`{}`) like every write of the route table.

N10 rest (B28, 17 Dec 2026): an occurrence of `api/occurrences` (and of the event page) carries
`originalStartMs` when it is an exception whose start differs from its original one (the grid
says "moved from 15 Dec 09:00", the page "Moved from ..."), and `unsupported: true` with the raw
`rule` when the expander does not read the rule (grid locked, no Edit or Delete in the details,
no Edit on the page, which shows the raw rule). `GET api/events/<cal>/<id>` adds `wallStart` and
`wallEnd` (the occurrence in the event's zone) so the page's Edit for one date of a timed series
opens `#/event/<cal>/<id>/edit?at=<ms>&start=<wall>&end=<wall>`: the editor shows that date's
time and asks "This event / This and following events / All events" (`Page/EventEdit/Scope.elm`),
sending `scope` and `originalStartMs`. The delete dialog of an event the person writes goes
through `DELETE api/events` with its own Idempotency-Key and the three scopes; its toast offers
Undo (`undoOf`) except for "following". Quick create offers Undo too: the create goes through
the Google-shaped route, whose audit row names no event, so that Undo is a `DELETE` of the new
event (DEVIATION from "Undo is PATCH undoOf"). Toasts with Undo stay 8 seconds.

Added in N9, server half (B25, 16 Dec 2026), `events_write.go` and `people_api.go`:
`POST api/events` (`calendar.write`, plus `room.book` when `rooms` is not empty; 201
`{event, warnings}`), `PATCH api/events/<cal>/<id>` (scopes since N10; `version` required),
`DELETE api/events/<cal>/<id>[?version=]` (sets `cancelled`, the occurrences stop being busy) and
`GET api/events/<cal>/<id>/edit` (the stored event in the editor's shape, writers only). The body
is the editor's shape: `calendarId` (default the own calendar), `title`, `eventType`
(`default|outOfOffice|focus`), `allDay`, wall clock `start`/`end` (`YYYY-MM-DDTHH:MM`, no offset)
in `zone`, or inclusive dates `from`/`to`, `rrule` (without `RRULE:`), `guests: [{email} or
{group: "team:<name>" | "department:<name>"}, optional]`, `location`, `visibility`,
`reminderMinutes`, `description`; the record stays Google-shaped. Rules: R1 (title 1-300, 5
minutes to 31 days, zone known, rule parses, `COUNT` at most 730, at most 500 guests after
groups expand to active members; 422 with `fields` by body key, `guests.<i>` per bad guest), R5
(warning `attendeeBusy` with the addresses), R6 (a non-writer attendee gets 403 `attendeeOnly`,
anyone else 404), R7 (a change of time, dates or rule resets the other guests' replies and their
`occurrence_responses`, notifies them `event.timeChanged`, and the audit detail keeps the reply
snapshot under `replies`; guests who are new get `event.invited`), R11 (409 `conflict` with
`current` in the editor's shape). An address that is no user is an external guest
(`event_attendees.external`). Migration 10 "notification codes" adds `code`, `entity`,
`entity_id`, `occurrence_start`, `data`, `cause` to `notifications`; `notifyCode` writes them
(the legacy `notify` keeps its name). `GET api/people?q=&groups=1` (`directory.read`): at most
20 people `{email, name, title}` and, with `groups=1`, teams and departments `{kind, name, id,
members}` whose name matches.

Added in N5 (pure functions, no handler calls them yet): `server/rrule.go` and `rrule_parse.go`
(a Go port of `Klar.Recurrence` on day numbers; `tests/RecurrenceParityTest.elm` and
`TestRRuleParityCases` hold the same 24 cases), `occurrence.go` (`expandEvent`: an event record
becomes occurrence rows inside a horizon on the wall clock of its zone, at most 1 500 rows per
series; a gap time moves forward, an overlap time takes the first; the first date of a series is
an occurrence even when the rule would not give it, as in `Occurrence.expand`; an unreadable rule
is one flagged row; all-day end conversion between the exclusive legacy date and the inclusive
new one), `holidays.go` (NO, SE, GB, US with a code per day, no substitute days).

Added in E1 and E2 (24 Dec 2026), `booking.go`, `booking_slots.go`, `booking_public.go`; migration "booking" (`booking_pages`, `bookings`, `booking_replay`):

| Route | Who | What |
|---|---|---|
| `GET`/`POST api/booking-pages` | `booking.manage` | own pages (all with `booking.manageAny`); a new one; 422 on `slug` when it is taken |
| `GET`/`PATCH`/`DELETE api/booking-pages/<id>` | owner or `booking.manageAny`, else 404 | `version` on a change (409); a page with coming bookings is not deleted |
| `GET api/booking-pages/<id>/bookings` | the same | filter `status`, sort `start`, `guest`, `created` |
| `GET api/public/booking/<slug>`, `/slots?from=&to=&zone=` | nobody signs in | the page without the owner's address; the free times as milliseconds |
| `POST api/public/booking/<slug>/book` | nobody signs in | 201 with the token of the booking; 409 `slotTaken`; an `Idempotency-Key` answers a repeat without the token |
| `GET api/public/bookings/<token>`, `/slots` | the token | the booking; the times it can be moved to |
| `POST api/public/bookings/<token>/cancel`, `/move` | the token | the meeting is cancelled or moved, the owner is notified |

A time is free when the owner and the room of the page are free from `bufferBefore` before it to `bufferAfter` after it, inside the weekly windows in the page's zone, after the shortest notice, within the days ahead and under the most in a day. The token is stored as a hash. Public routes answer 429 `rateLimited` with `Retry-After` per client address. A visitor who gives the address of a colleague becomes a guest who has not answered; nobody is accepted on another's behalf. Differences from the plan: `/bookings/<token>/slots` is an extra route, and a move keeps the booking and its link.

Added in E3 (24 Dec 2026), `doors.go`; migration "check-in" (`occurrences` + `checked_in_utc`, `released`):

| Route | Who | What |
|---|---|---|
| `GET api/rooms/<id>/display` | `room.read` | the room, the server's moment and what is left of today's accepted bookings, on the clock of the site |
| `POST api/rooms/<id>/checkin` `{startMs}` | `room.decide` | from 5 minutes before the start to 10 minutes after it, else 409 `checkInClosed`; a second press changes nothing |
| `POST api/rooms/<id>/book-now` | `room.decide` | the next 30 minutes in the caller's calendar, checked in; 409 `roomNotFree`; an approval room says yes at once |

With `--simulate` a single booking (no series) nobody checked in to loses its room ten minutes after its start: the room declines that date with the comment `noShow`, the occurrence is marked `released` and the organiser gets `room.released`. Colleagues check in by themselves in 94 of 100 cases; the demo people do it at the door. Without `--simulate` nothing is released. The room report counts the released ones. A mark stays with its date when the event is written again.

Added in E5 (24 Dec 2026), `delegates.go`; migration "delegates" (`delegates(owner_email, delegate_email, prior_role, created_utc)`):

| Route | Who | What |
|---|---|---|
| `GET api/delegates` | `calendar.read` | `items`, the caller's delegates, and `actsFor`, whom the caller acts for |
| `POST api/delegates` `{email}` | `calendar.write` | one more, at most 10; 422 on `email` for oneself, somebody without an active account, a role without `calendar.write`, or one there already; the delegate is told (`delegate.added`) |
| `DELETE api/delegates/<email>` | `calendar.write` | the owner ends it with the delegate's address (`?side=own`), the delegate steps down with the owner's (`?side=others`); without `side` the own delegate is looked for first; 404 for others |

Naming a delegate gives the writer role on the personal calendar, ending it gives back the role there was before; taking the writer role away in the sharing dialog ends the delegation as well, and so does deactivating either person. `for=<owner>` on `GET api/invitations` and `GET api/occurrences`, and `for` in the body of the two reply routes, act for the owner (403 `notDelegate`); with it `api/occurrences` answers the owner's calendar and what the owner is invited to, never a calendar shared with the owner. An event a delegate makes through `POST api/events` is organised by the owner. The audit detail has `onBehalfOf`, and names are shown as "Cleo Berg for Bob Hansen". Limits: quick create goes through the Google-shaped route, whose audit row names no event, so its history has no line for either name (the creator is on the record); a delegate sees what the owner is invited to on the invitations page, not in the calendar grid.

Added in E6 (24 Dec 2026), `feeds.go`; migration "feeds" (`calendar_feeds`):

| Route | Who | What |
|---|---|---|
| `GET api/calendars/<id>/feeds` | `calendar.read`, the calendar's owner | the addresses the caller made: `id, name, detail, createdMs, readMs`; 403 `ownerOnly` for another role on it, 404 without one or for a Google copy |
| `POST api/calendars/<id>/feeds` `{name, detail: full or busy}` | `calendar.write`, the owner | 201 with `items` and `path`; a repeated key answers with an empty `path`, because the secret is not stored with the answers; at most 10 |
| `DELETE api/calendars/<id>/feeds/<feed>` | `calendar.write`, the owner | what is left |
| `GET api/feed/<token>.ics` | nobody signs in | `text/calendar`: 31 days back to 366 ahead, each date a VEVENT in UTC with a UID that stays when the date is moved |

A personal calendar also has what its owner is invited to and has not declined. A private event is "Private" without place or text in every feed, the owner's own too; `busy` says "Busy" for all and leaves out events that leave their owner free. The words are in the owner's language. `readMs` is written at most once an hour. There is no limit on readings: a token has 192 random bits, and a reading costs what a month view costs.

Changed in N23 (24 Dec 2026): `GET api/suggestions?room=1` offers rooms at the caller's own site first, then where most of the guests
work, then the smallest (it was the smallest of the whole company). An occurrence has `organizerName` beside `organizer`: the person's
name, or the name of the calendar that holds the event; a masked event has none. `GET api/events` sorts by it and the CSV has it.
With `--simulate` the first step after a demo sign-in is an invitation to the person who signed in.

## 6. The frozen contract

See plan section 0.1; `server/contract_test.go` asserts its HTTP items in seconds
(`TestFrozenLaunchContract`, `TestLegacyRoutesStillAnswer`). Launch flags `--addr --assets --db
--prefix --import-json --google-client-id --demo`; stdout `Calendar on http://<addr><prefix>/` then
`Northstar ready at http://<addr>`; every request URL in Elm is relative; the cookie
`calendar_session` has `Path=<prefix>/`, `HttpOnly` and, since N22, `SameSite=Strict`; `config.json` `demo` has exactly six
entries; without `--assets` the server serves the files built into it (E7, `server/public_files.go`), with it only that
directory's; `employee0001@example.test` is a directory row only; `api/workplace` reports 5 006
employees and 30 000 tasks, 25 per page.

Added in N14a (24 Dec 2026): GET `api/freebusy?people&rooms&from&to&zone&allDay&exclude` (`calendar.read`; `people` are addresses and groups such as `team:Platform`, times a wall clock in `zone` or milliseconds, at most 14 days; the first 20 principals are answered and `total` counts all). Each has one `status` for the whole time asked, in this order of weight: `noCalendar`, `outOfOffice`, `busy`, `focus`, `holiday` (their site's), `outsideHours`, `tentative`, `free`; with `localStart`, `localEnd`, `zone`, `workingHours` and the `busy` blocks with their `kind`; a block has a `title` only when the caller may read that calendar or is in the meeting. `allDay=1` asks only for whole days that are taken; `exclude=<calendar>/<event>` leaves out the event being edited. GET `api/suggestions?people&optional&minutes&from&to&zone&room&seats&features&site` (`calendar.read`; the caller is always one of the required; more than 20 people is 422): up to ten times, best first and none overlapping, by the rule of section 5 C, with `cannot` (optional people), `overFocus` (the caller's own focus block is given up), `rooms` (the smallest that fit; only rooms the caller may book), `perDay`, `excluded` (public holidays with site), `withoutCalendar`, and `blocker` (who alone closes most days) when nothing fits. Without registered hours a person works 08:00 to 16:00, Monday to Friday. In the editor the list under the guest field shows the statuses and "2 of 4 free"; for a series it is the first date.

Added in N15b (24 Dec 2026): GET `api/out-of-office?person=` (`calendar.read`; own days without `person`; the days away from today on, at most 50; `note` only in the own list; 404 for an unknown address), POST `{from, to, note}` (`calendar.write`, own calendar only; 422 on `from`, `to` or `note`: a past first day, the wrong order, more than 366 days, an overlap; answers `{item, declined}`), DELETE `api/out-of-office/<id>` (own only, else 404; replies already sent stay). R8 runs when the days are set and at every write of an event, the Google-shaped routes included: a guest who has not answered and is away during the whole meeting declines with the note, in a series date by date; the answer of the write carries the warning `attendeeAway`. GET `api/notifications` (signed in; list contract, newest first; filters `code`, `seen`; answers also `unread`) and POST `api/notifications/read {ids}`. R9: a timer writes `event.reminder` once a minute for the meetings whose reminder time has come, once per person and date (migration "reminders"), and marks it read when the meeting is over.

Added in N15c (24 Dec 2026): GET `api/changes?since=` (signed in; 422 on a `since` that is not a number): `{latest, entities, unread}`, where `entities` are the kinds of records with an audit row after `since` (none without it) and `unread` is the caller's own number; it never says what changed. `--simulate` (only with `--demo`) and `--simulate-interval` (20 s, at least 100 ms) start the ticker of plan section 6: answer 35 %, invitation 20 %, move 15 %, room booking 15 %, approval request 10 %, days away 5 %. Limits: 25 unanswered invitations per demo person, 30 waiting room requests, 40 absences. Once an hour the server extends the occurrence horizon and removes idempotency rows older than 24 hours, with and without `--simulate`. Notifications are read in the bell (list, unread only, open, mark read); a notification without an event leads to the invitations.

Added in N13a (24 Dec 2026): GET `api/people` without `groups` is the directory in the list contract (`directory.read`; sorts `name`, `title`, `department`, `site`, `manager`, `role`; filters `department`, `site`, `role`, `active`, `hasCalendar`, `hasAccount`), with `groups` it is the guest picker as before; `api/people/export.csv` (`export.csv`); `api/people/<email>` (`directory.read`); PATCH `api/people/<email>/working-hours` with `{version, hours: [{weekday 1-7, from, to}]}`: 403 `ownOnly` for everybody but the person, an administrator too, 409 with `current` for an old version, `hours.<row>.<field>` in `fields` for an overlap or an end before the start; an end may be `24:00`, and an empty list means no working hours. Free/busy and the suggestions read the new hours at once.

Added in N18a (24 Dec 2026): GET `api/dashboard/<tile>?zone=`; `team-hours` needs `report.read`, the room tiles `room.read`, the others `calendar.read`. `conflicts` counts what `api/events?conflict=yes&period=week` lists; `unanswered` is the inbox's number; `no-room` are events the caller organises in 14 days with three or more guests at one site (a series once); `focus` is the caller's working time left this week in free stretches of 60 minutes or more, where a tentative meeting takes its time and a focus block does not; `next-free` is the first two free working hours within 14 days, on a quarter; `hours-by-week` is 26 weeks with this week as the 14th, overlapping meetings counted once; `team-hours` are the caller's direct reports (numbers only) and how many are over 25 hours; `sites-today` has booked and bookable minutes of each site's own today (nothing on its weekends and public holidays).

Added in N19a (24 Dec 2026): GET `api/search?q=` (signed in; 422 on `q` under 2 or over 100 characters): `{events, people, rooms}`, at most ten each. Events are searched from 31 days back to 366 days ahead, one row per event with its next occurrence, and matched again on what the caller may see, so a hidden title is never found. The "View" menu of the calendar writes `showWeekends`, `showDeclined`, `workingHoursOnly` and `slotMinutes` with `PUT api/settings`; its menu opens when the stored choices are known.

Added in N14b (24 Dec 2026): a person of `api/freebusy` also has `working` (their working time inside the time asked, as moments, without public holidays) and `holiday`; a room has `capacity` and `features`.

Added in N12 (24 Dec 2026): GET `api/rooms/board?site&floor&date&zone&minSeats&features&page` (`room.read`; 12 rooms per page and only their bookings, waiting requests included with `roomResponse: needsAction`; `room=<id>` gives the day of one room; a booking of a calendar the caller cannot read is "Busy"). GET `api/room-requests` (`room.decide`; list contract, sort `created|start|room`, filters `site`, `room`; each with `people`, `capacity`, `ageDays` in working days, `late`, `clashes`; a private title is "Private") and POST `api/room-requests/<cal>/<id>/decide` (`room.decide`; `decision` of `accept|decline|move`, `room` the room asked for, `reason` required for a no, `roomId` for a move). Approving runs R2 (409 `roomBusy`), declines overlapping requests (a single meeting whole, a series on the clashing dates only) and tells the organisers (`room.accepted`, `room.declined`); a second decision is 409 `requestDecided`. An edit that keeps the time keeps the decision; a new time asks again. `attendeeCount` counts people, not rooms.

Added in N15a (24 Dec 2026): POST `api/events/<cal>/<id>/respond` (`calendar.write`; `response` of `accepted|tentative|declined`, `comment` up to 500, `scope` `all|this`, `originalStartMs` for `this`; only a named guest: 403 `notInvited` for the organiser and other readers, 404 without a role, 409 `eventCancelled`). A reply does not raise the event's version, tells the organiser (`event.replied`), and a reply to the whole series replaces the ones for single dates. GET `api/invitations` (`calendar.read`; list contract, filter `response`, sort `waiting|start|title`, plus `waiting`, the number unanswered) and POST `api/invitations/respond` (`calendar.write`; `items` of 1-100 `{calendarId, eventId, response}` and one `comment`, all or nothing). `GET api/events/<cal>/<id>` also answers `canReply` and my own `comment`.

Added in N11a (B29 L8, 17 Dec 2026): `rooms` and `skipRoomOn` in the body of POST and PATCH `api/events` (a PATCH without `rooms` keeps the room, `rooms: []` removes it); 409 `roomBusy` with `current: {room, clashes: [{date, startMs}], alternatives: [{id, name, capacity, ...}]}`; 403 `roomRestricted`; 422 `tooFarAhead`; warning `roomTooSmall`; `GET api/rooms/free?from&to&seats&features&site` and `GET api/rooms/tree?from&to` (`from` and `to` are Unix milliseconds, or a wall clock with `zone=`). A pending room request (`needsAction` on an `approval` room) does not block.

Added in N19b (24 Dec 2026): GET `api/org` (signed in) and PUT `api/org` `{workingHours, speedyMeetings, version}` (`org.manage`; 409 with `current`, fields `workingHours.<row>.<field>`); POST `api/sites` `{name, city, address, zone, country}` (`org.manage`; 201; a name is used once) and PATCH `api/sites/<id>` with the same fields, each optional, and `version` (`org.manage`; people of the site whose zone was the site's follow it). GET `api/calendars` (`calendar.read`; every calendar the caller has a role on, `listed` or not) and POST or DELETE `api/calendars/<id>/subscribe` (`calendar.write`; 404 without a role, 409 `ownCalendar` for taking the own one off). `api/session` also has `org.speedyMeetings`, `workingHours` and `settings.zoneChosen`; `PUT api/settings` with `zone: ""` follows the device again. A person without hours of their own works the organisation's hours in free/busy, suggestions and the grid. Migration "organisation".

Added in N13b (24 Dec 2026): GET `api/audit` and `api/audit/export.csv` (`audit.read`; the file also `export.csv`; `entity`, `action`, `user`, `from` and `to` as days of `zone`; the summary and the changes of an event are empty and `masked` is true unless the reader could open it, and a search never matches them). POST `api/people` `{name, email, title, department, site, role, manager}`; PATCH `api/people/<email>` `{role?, manager?, active?, version}` (403 `ownRole`, 409 `conflict` with `current`, 409 `holdsMeetings`); GET and POST `api/people/<email>/offboard` `{meetings: transfer|cancel, note, version}` (409 `noManager`, `alreadyInactive`), all `people.manage`. POST `api/events/cancel` `{items: [{calendarId, eventId, originalStartMs?}], note}` (`calendar.write`; up to 100, all or nothing, 403 `notOrganizer`). A held meeting has a guest or a room and has not ended; what somebody planned alone stays in their calendar. Offboarding by cancelling ends a running series from its next date. Somebody inactive is refused at sign-in (403 `accountInactive`). Notification codes `event.transferred` and `meetings.received`.

Added in N18b (24 Dec 2026): GET `api/reports/meetings` (`from`, `to` both counted, at most 366 days, else 422 on `from` or `to`; `department`) and GET `api/reports/rooms` (the same days, of each site's own zone; `site`), both `report.read`, with `.csv` beside each (also `export.csv`); GET `api/rooms/<id>/utilisation?weeks=12` (`room.read`; 1 to 53 weeks, this week the last). A meeting is a timed, busy occurrence with a guest who is no room; it counts once, for its organiser's department, in the ISO week of its local date; `people` are those active with a calendar. **DEVIATION** from plan section 6: the people of a meeting are counted from `event_attendees` for each event, because `attendee_count` counts rooms too; a year of the standard seed takes 0.15 to 0.3 s. Bookable hours follow the organisation's working hours (N19b), in the reports and in the dashboard's "Rooms by site today".

Added in N21 (24 Dec 2026), on the client only: a window under 700 pixels shows three days in place of a week and one under 480 pixels shows one; the view switch offers only the spans there is room for ("3 days" is `week` in the address), and the previous and next buttons move by what is shown. The mini month and the lists of calendars are in a drawer there ("Calendars and dates"), in place of the sidebar. The kept choice of view does not change. Until the first answer of the server the calendar is drawn as loading, not as empty.

Added in N20 (24 Dec 2026): a request is answered in the language the signed-in person has chosen (`preferences.locale`), otherwise in that of the page (cookie `northstar_language`, since 26 Dec 2026), otherwise by `Accept-Language`. The sentences of the older routes stay English in the code; `server/messages_legacy.go` holds the Norwegian for each, and `TestLegacyMessagesAreTranslated` reads the source and fails for a sentence without one. A holiday of `api/occurrences` has `holiday`, its code, and the client writes its name. An item of `api/collaboration` has `code` and `data` as in `api/notifications`.

Added in N11b (24 Dec 2026), in `server/rooms_admin.go`: GET `api/rooms` and `api/rooms/export.csv` (`room.read`; list contract, filters `site`, `policy`, `active`, `minSeats`, `features`), GET `api/rooms/<id>?date=` (the accepted bookings of a day of the site, each with `localStart`, `localEnd` and `private`; `history` only for `room.manage` or `audit.read`), POST `api/rooms`, PATCH `api/rooms/<id>` with `version` and POST `api/rooms/deactivate` with `{ids}` or `{query, except}` (`room.manage`, audited). A name is unique per site without regard to case. A room out of use is not offered in the picker or on the board and keeps its bookings. `api/sites` names the `floors` of each site. Literal paths are matched before paths with a parameter.

Added in E4 (24 Dec 2026): GET `api/team-day?date&zone&people&page` (`calendar.read`): `{date, team, own, items: [{id, name, me, hasCalendar, zone, busy, working, holiday}], total, page, pageSize: 8}`; without `people` the caller first and then their team, or, without a team, who reports to them, their manager and who has the same manager (only people with a calendar); a `busy` block has an `occurrence` only when the caller may read that meeting; 422 on an unknown address or team. GET `api/freebusy?overlay=1` with one person and no rooms may cover up to 42 days.

Added in N22 (24 Dec 2026): the table `sessions` holds only the hash of a token (migration "hashed sessions" hashes the ones that exist, so nobody is signed out), a session is refused 30 days after it began, and the timer deletes the old ones. The cookie is `SameSite=Strict`; Google's answer therefore arrives without it, and `auth/google/callback` first sends a small page that asks for the same address once more from the site itself. Migration "range indexes": a range of the calendar reads only the occurrences that begin at most 32 days before it, and the few longer ones through an index of their own (`occurrences_long`); invitations are found from the person; a search begins with the words. A request reads only the calendars that are shared with the person, that invite them or that the request names.

Added after the second acceptance test (25 Dec 2026): GET `api/workplace` takes `open=<task id>` and answers `opened`, that task or `null`, whatever the filters say, so a task stays open when its own action takes it out of the list. GET `api/events/<cal>/<id>` of one changed date of a series answers `series: {recurrence, start}` for a viewer who may read the series. An item of GET `api/notifications` has `shareId`, empty when it is not about a shared calendar.

Added after the third final test (25 Dec 2026): the row of an account in `work_employees` is written with its session (`server/employees.go`), not by the first `api/workplace`, and says that the account has a calendar and which zone; migration 19 "calendars of accounts" does so for the older rows. A task in `api/workplace` with an event has `event` `{calendar, date, open, gone}` (`server/workplace_event.go`): calendar and date only for a reader who may open the event, `gone` when it was removed, and then `schedule` is allowed again. `start` of a task in progress, `reassign` to the one who has it and an employee saved without a change answer `ok` and write nothing. POST `api/connections/google/dummy` takes `calendars`, the ids that Undo of a disconnection chooses again.
