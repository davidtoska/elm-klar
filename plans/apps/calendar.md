# Northstar (calendar): build plan

Plan task TB16 + TB2. Directory `apps/calendar`. First written Mon 14 Dec 2026 01:20 local;
revised the same night after two reviews, against `elm-klar-auto-b` at `0da9e0c` (branch
`autobuild-b`, the merge of track A is in: `Settings.encodePreferences`,
`preferencesDecoder`, `Date.posixFromIso`, `Rule.valuesOf` are in the docs). Read `COMMON.md`
and `KLAR-CAPABILITIES.md` first: this plan follows them and states only what is specific or
different. Every deviation from COMMON is marked **DEVIATION** with its reason; most come
from one fact: Northstar already exists, has users' databases, a mount prefix and frozen
tests that must stay green unchanged.

## 0. State today

Measured with `wc -l` at `0da9e0c`. `apps/calendar` has no uncommitted change; its last
commit is `2975e79`. The unattended job is working in other app directories (uncommitted
changes in fleet, helpdesk, ledger, people, tracker), not here.

| | |
|---|---|
| Go | 4 530 lines in `server/` (1 021 of them tests), 21 `func Test`. Files: `http.go` 688, `workplace.go` 775, `google.go` 678, `model.go` 545, `store.go` 310, `connections.go` 225, `main.go` 114, `time.go` 99, `idempotency.go` 75 |
| Elm | 7 751 lines in `src/`: `Main.elm` 3 401, `Workplace.elm` 926, `Ics.elm` 781, `Grid.elm` 777, `Gcal.elm` 555, `Api.elm` 525, `Connections.elm` 395, `Occurrence.elm` 318, `WriteKey.elm` 73. `tests/CalendarTest.elm` 267 lines, 11 cases |
| Screens | One `Browser.application` with four fragment pages: `#/` calendar (day, week, month, agenda as modes of one page; editor, details, calendar settings and sharing as modals), `#/workplace` (tabs Overview, Tasks, Employees, Projects, Audit trail), `#/invitations`, `#/import`. Sign-in is the signed-out view |
| Tests | `scripts/calendar-browser.test.mjs`, `scripts/workplace-browser.test.mjs`, `scripts/connections-browser.test.mjs` (repository root, one long test each, listed in `apps/apps.json`), `scripts/calendar-integration.test.mjs` (HTTP, mounted and standalone) |
| Docs | `README.md` 152, `FINDINGS.md` 179, `GOOGLE-CALENDAR.md` 144, `AGENTS.md` 15. No `SPEC.md`, no `package.json`, no app-level scripts |
| Seed | 6 demo personas, 3 personal calendars + "Warehouse team" with about 12 events, 8 department calendars with 2 400 meetings, 5 006 directory employees, 30 000 tasks. The seed uses `newID()`, `etag()`, random scrypt salts and `time.Now()`: it is not deterministic today |

How it works today, because every slice must respect it:

- **Calendar data is one in-memory aggregate.** Every `/calendar/v3`, `/auth` request runs
  `loadState` (reads all users, calendars, events, preferences, sessions from JSON `record`
  columns) and, on a change, `saveState` (`DELETE FROM` each of those five tables, then
  re-insert every row). Fine for 2 400 events, impossible for 150 000, and it means a
  column added to one of those tables is lost on the next legacy write and a foreign key to
  them fails. Slices N6a-N6c change this.
- The store opens with `SetMaxOpenConns(1)`: one connection, everything serial.
- The workplace (`/api/workplace`) and connections (`/api/connections`, `/api/collaboration`)
  query indexed SQL tables directly; their tables are created by their own
  `CREATE TABLE IF NOT EXISTS` functions, gated by `metadata` keys (`workplace-v1`).
- Raw SQL writes to `events` outside `saveState` (line numbers at `0da9e0c`; find by text):
  `google.go` 233, 612, 624, 628, 635; `workplace.go` 696, 773. Positional inserts
  (`INSERT INTO t VALUES(...)` without a column list): `google.go` 297 (`calendars`), 628
  (`events`); `workplace.go` 121, 135, 270 (`work_employees`), 696 (`events`).
- The API is Google-Calendar-shaped (`/calendar/v3/...`, `{error:{code,message,errors}}`,
  etags, exclusive all-day end dates). Recurring series are stored as RRULE lines and
  expanded in Elm by `Occurrence.expand` with `Klar.Recurrence`. For the user's primary
  calendar the legacy list also returns events of other calendars where the user is an
  attendee (`http.go` 552-560); Google mirror calendars are shown through
  `googleProjection`.
- Roles: organisation roles admin, manager, employee, auditor in `work_employees.role`;
  calendar ACL roles owner, writer, reader, freeBusyReader per calendar.
- Passwords are scrypt (`golang.org/x/crypto`), kept because legacy JSON stores are imported.
- `index.html` starts Elm with an inline script; the website proxy
  (`scripts/serve-website.mjs`) rewrites `Host` and forwards the page's `Origin`.

Kept: all existing routes and data, the Google-shaped API as a compatibility API, ICS and
Google-file import, the Google connection with its simulator, the sharing consent flow, the
workplace. Changed: `Grid.elm` is deleted for `Klar.TimeGrid` (N1); `Main.elm` is split
(N2, N3); events leave the aggregate (N6a) and the aggregate stops rewriting its tables
(N6c). Dropped: `Occurrence.layoutDay` and its tests (TimeGrid lays out overlaps), inline
styles, hard-coded English.

### 0.1 The frozen contract

The three root browser files and the integration test belong to the orchestrator; a lane
cannot edit them. What they rely on must not change. A lane that needs a change there writes
it under SHARED in its report. `TestFrozenLaunchContract` (N0) asserts every HTTP item of
this list in seconds, so a lane does not need the browser files to learn it broke one.

- Launch: flags `--addr --assets --db --prefix --import-json --google-client-id --demo`;
  stdout line `Calendar on http://<addr><prefix>/`; `index.html` and `main.js` in the
  `--assets` directory (the app root, not `public/`); the app works under `/calendar-app/`,
  so every request URL in Elm is relative (no leading slash), new routes included.
- The server restarts cleanly on a database that is already migrated and seeded, and a
  session made before the restart is still valid after it.
- Cookie: `Set-Cookie` holds `Path=<prefix>/` (standalone: `Path=/;`) and `HttpOnly`;
  sign-out sends `Path=<prefix>/; Max-Age=0` with exactly that order of attributes.
- `config.json` field `demo` has exactly six entries. `employee0001@example.test` stays a
  directory row only: `POST auth/demo` for it is 404, registering it is 400.
- Default `--demo` seed: exactly six sign-in buttons whose text contains `@example.com`, text
  `Name (email)`; `GET api/workplace` gives `stats.employees = 5006`, `stats.tasks = 30000`,
  25 tasks per page; the department "Engineering" has more than 500 employees.
- Element ids: `create-event`, `event-title`, `work-data`, `work-search`, `work-tasks`,
  `work-title`, `work-project`, `work-assignee`, `work-assignee-search`, `work-due`,
  `work-calendar`, `work-people-search`, `work-employees`, `work-check-<task>-<i>`,
  `approval-<task>`, `share-with`, `share-with-search`. DOM shapes: `#work-tasks tbody tr`
  (the task table is a real table inside that id) and `#work-data [role=tab]`.
- English texts (browser language en-US): `Save` (editor dialog), `Sign out`, `Refresh data`,
  `Open task`, `Create task`, `Saved.`, `Schedule deadline & invite assignee`,
  `Deadline scheduled; assignee invited`, tabs `Overview`, `Tasks`, `Employees`,
  `Request approval`, `Review queue`, `Approve`, `Share`, `Accept calendar`,
  `Saved. Server data refreshed.`, `accepted`, `Refresh notifications`,
  `Mark notifications read`, `Notifications · 0 unread`, `Connect demo Google account`,
  `Connected provider: dummy`, `Choose Google calendars`, `Synchronize Demo Google calendar`,
  `Waiting for first sync` / `Last successful sync:`, `Sync now`, `Change remote event`,
  `Delete remote event`, `Rate limit (429)`, `HTTP 429`, `Disconnect and remove mirrors`;
  aria-label `Settings and sharing for <calendar name>` on a button visible on `#/`; a link
  `a[href="#/workplace"]` on every signed-in page.
- Behaviour: `#create-event` opens a dialog with focus in `#event-title`; Save stores an
  event that `calendar/v3/calendars/primary/events?q=` returns; Escape closes and focus is
  back on `#create-event`; `#/invitations` shows share invitations and the notification
  inbox without a further click; no console error except the 401 of `auth/me` (so a
  Content-Security-Policy must not block anything the page loads); every ARIA id reference
  resolves.
- HTTP shapes those tests and `calendar-integration.test.mjs` read: `calendar/v3/*`,
  `api/workplace` (`stats`, `tasks`, `total`, `employees`, `employeeTotal`,
  `tasks[].checklist[].done`, `status`), `api/collaboration` (`shares[].status`),
  `api/connections/google` (`streams[].lastSync`, `localId`, `failures`, `nextSync`).

## 1. Product

Northstar is the calendar and scheduling system of one company: personal and shared
calendars, meetings with invitations and replies, recurring series with exceptions, meeting
rooms, a scheduling assistant that finds a time across people, rooms and time zones, and a
work register whose deadlines land in calendars; as extensions, booking pages that outsiders
use to book a slot and a room display. The seed holds **Solvarden Group AS** (a name no
other example application uses; N7a writes it), a Nordic wholesale and distribution group: 5 006 people in eight departments at six sites (Oslo head
office, Bergen, Trondheim, Stockholm, London, New York), 80 rooms, and 42 months of
meetings. Measured against Google Calendar, Outlook, Notion Calendar (Cron), Calendly and
room systems such as Robin. What those do well and Northstar must also do:

1. Creating and moving is direct: click or drag on the grid, title, Enter; drag to move or
   resize; undo.
2. Repeating meetings behave: "this event", "this and following", "all events"; a moved
   occurrence stays moved; 09:00 stays 09:00 across a clock change.
3. Conflicts are shown before the save, not after: the editor says who is free, busy, out
   of office or asleep in another zone while guests are added; an invitation is shown
   inside the day it would land in.
4. Invitations are a life cycle: reply with a note, the organiser sees the tally, a time
   change asks everyone again (after asking the organiser), out-of-office declines by
   itself, a reminder arrives before the meeting.
5. Finding a time is a tool, not a guess: every attendee side by side, working hours per
   time zone, the proposal drawn across all columns in red where it clashes, ranked
   suggestions, a room that fits.
6. A room is never double-booked, has capacity and features, may need approval; a weekly
   booking that clashes on three dates can still be booked on the others.
7. Privacy has levels: full detail, free/busy only, private events inside a shared calendar.
8. The keyboard is first class: `c` create, `d w m a` views, `t` today, `j k` period, `/`
   search, Ctrl+K, `y m n` to answer an invitation.

Demo script (5 minutes, `--demo --seed-size full --simulate`). Persona changes are one click
("Switch demo user" in the user menu, N19a). Every named thing is a seed fixture pinned to
the demo week (section 3) and asserted by `TestDemoScriptFixtures`. N23 runs this script as
browser case DEMO.

1. Sign in as Bob Hansen (manager). The week shows his meetings, a now line, the weekday
   stand-up, a public holiday bar when the week has one; the header says "Live"; within a
   minute the bell shows a new invitation from the ticker.
2. Press `c`, type "Supplier review", Enter. Drag it to Thursday 13:00; a toast offers Undo;
   press Undo, then drag again.
3. Drag Tuesday's stand-up to 09:30: the dialog says "9 guests will be asked to reply
   again" and asks the scope; choose "This event". Next week's stand-up is unmoved.
4. Open "Supplier review", More options, add Cleo, Frida and Maya Okafor (New York): under
   the guest field Maya reads "Outside working hours (07:00 in New York)". Open Find a time:
   the proposal is red in Maya's column; pick the first suggestion (Wed 15:00-15:45): green
   in all columns; the room column proposes "Galdhøpiggen" (8 seats, video). Save.
5. Open Rooms, site Oslo: twelve rooms as columns for today. Drag the meeting's block onto
   the slot in "Galdhøpiggen" that visibly holds another booking: it springs back with
   "Galdhøpiggen is booked 10:00-11:00".
6. Switch to Cleo: the invitation is first in the inbox, with her day beside it and the
   clash with her existing meeting visible; press `m`, type a note. Switch to Bob: the event
   shows 1 maybe, 2 waiting, with the note.
7. Switch to Gro Aasen (facilities): the request queue has twelve requests, three older
   than two days; approve the board-room request with `a`; an overlapping request is
   declined with the reason.
8. Ctrl+K, "room utilisation": the report for last quarter (if N18b was dropped: Ctrl+K,
   "dashboard", and the tile "Conflicts this week" opens the events list with the same
   count). Ctrl+K, "norsk", then "dark".
9. (When E1-E2 have landed.) Bob opens Booking pages, "30 min intro"; open its link in a
   second window, pick a slot shown in London time, book as a guest. The event is in Bob's
   week.

## 2. Roles and permissions

Five organisation roles (stored in `work_employees.role`), seven demo users. The six
existing personas keep their addresses and stay the only entries of `config.json` `demo`.
The facilities persona is the existing directory row `employee5000@example.test`, renamed
Gro Aasen, given a `users` row and the role `facilities` (N7a; no test names that row:
checked with grep at `0da9e0c`; `employee0001` is pinned by `workplace_test.go` and stays
untouched). She is added to `demoWorkRoles` behind a guard so that `config.json` returns her
in a new field `demoMore` (not in `demo`), `POST auth/demo` accepts her, and the sign-in
page draws her button after the six. Her button text holds `@example.test`, so "six buttons
with `@example.com`" and the 5 006 employees hold. The workplace treats `facilities` as
`employee`. Demo sign-in stays one click (`POST auth/demo`); the password comes from
`CALENDAR_DEMO_PASSWORD` as today (**DEVIATION** from COMMON 1.5 demo passwords and
`GET /api/demo-users`: existing behaviour and tests).

| Role | Demo user | In short |
|---|---|---|
| administrator | Ada Lovelace | everything |
| manager | Bob Hansen, Dana Solberg | calendars, rooms, assign and approve work, reports |
| employee | Cleo Berg, Frida Nilsen | calendars, rooms, own tasks |
| facilities | Gro Aasen | rooms, room requests, room reports |
| auditor | Evan Lund | reads everything the organisation shows, writes nothing |

17 named permissions:

| Permission | admin | manager | employee | facilities | auditor |
|---|---|---|---|---|---|
| `calendar.read` (own calendars, events one has a role on, free/busy of all) | x | x | x | x | x |
| `calendar.write` (create and change events and calendars one may write, reply) | x | x | x | x | |
| `directory.read` | x | x | x | x | x |
| `room.read` | x | x | x | x | x |
| `room.book` (required by an event write whose body names a room) | x | x | x | x | |
| `room.manage` (rooms, their policies) | x | | | x | |
| `room.decide` (approve, decline, move a request) | x | | | x | |
| `booking.manage` (own booking pages; E1) | x | x | x | x | |
| `booking.manageAny` (E1) | x | | | | |
| `people.manage` (create a person, role, active) | x | | | | |
| `org.manage` (site zone and holiday country, defaults) | x | | | | |
| `work.assign` | x | x | | | |
| `work.approve` | x | x | | | |
| `report.read` | x | x | | x | x |
| `audit.read` | x | | | | x |
| `export.csv` | x | x | | x | x |
| `import.run` (ICS, Google file, connections) | x | x | x | x | |

`work.assign`, `work.approve` and `import.run` name what the legacy workplace and import
routes already check with their own code; they are in `permissions.go` so the client can
hide controls, and their enforcement keeps its existing tests. `TestEveryWriteNeedsItsPermission`
covers the table of `routes.go` (the new routes) only.

Per-record rules, checked in the handler: the calendar ACL role (owner, writer, reader,
freeBusyReader, none); an attendee may read the event and change only the own reply; an
event with `visibility = private` shows time and "Private" to everyone below writer; a
restricted room may be booked only by its listed departments; a person edits only the own
working hours; nobody changes their own organisation role or deactivates themselves.

Enforcement: new routes exist only in the route table of `routes.go` with a permission
(COMMON 1.6, 1.7). Legacy routes keep their own checks (`requireRole`, the workplace role
checks). An event leaves the server only through `viewEvent` / `viewOccurrence` (rule R10,
N6b), and `TestNoRouteLeaksPrivateTitle` walks the route table as Cleo. A forbidden user
sees: no navigation entry; a disabled button with the permission named in its tooltip; on a
direct address the No access page (`StatusPage.forbidden`) naming the permission; a calendar
without any role is 404, never 403; a free/busy calendar draws grey "Busy" blocks.

## 3. Domain model

**Times.** Stored as Unix seconds UTC in indexed integer columns and as the Google JSON in
`record` (**DEVIATION** from COMMON 1.2 RFC 3339 text: range queries on 150 000+ rows and
the existing `google_streams` columns are integers). Answers of new routes carry Unix
**milliseconds** (`startMs`, `endMs`) plus `zone`; all-day events carry `{from,to}` dates
with `to` inclusive (as `TimeGrid.AllDay`); the legacy API keeps its exclusive end date; one
Go function converts, with a test. Writes of new routes send wall-clock text
(`start`, `end` as `YYYY-MM-DDTHH:MM`) plus `zone`, and Go converts: a time inside a
spring-forward gap moves forward by the gap, a time inside an autumn overlap takes the first
of the two. So the client never needs a zone's rules to save. Every timed event has an IANA
zone (the organiser's at creation). A series repeats on the wall clock of that zone. An
all-day event is a date range, the same dates everywhere; its row stores midnight UTC of the
first date in `start_utc`, `all_day = 1` and `local_date`. For a timed occurrence
`local_date` is its date in the event's zone (used by reports only). Range questions take
`from` and `to` as dates plus the viewer's zone name; SQL selects `start_utc` and `end_utc`
widened by 14 hours each way, Go filters to the exact local range; per-day counts are
computed in Go from the fetched rows.

**Zones on the client.** `GET api/session` returns the eras of the user's zone and of every
site zone. The client keeps `Dict String Time.Zone` (`Zone.elm`, built with
`Time.customZone`) and fetches `api/zones/<name>` before it shows a time in any other zone
(an attendee, a chosen event zone). `Klar.Format.time` and `DateTimePicker.toPosix` get the
zone from that dictionary, never `Time.here`.

**Limits.** Minimum length 5 minutes, maximum 31 days, title 300 characters, 500 attendees
after group expansion, `COUNT` at most 730 (R1), start at most 18 months ahead (R1
`tooFarAhead`). Expansion is cut at the horizon and at 1 500 stored rows per series (a
weekday series over the full horizon is about 910); cutting is silent and correct because
the horizon moves. Week starts Monday unless the user's setting says Sunday. No money.

**Migrations** (COMMON 1.3, with two additions decided here). (1) The legacy
`CREATE TABLE IF NOT EXISTS` functions (`store.go`, `initializeConnections`, the workplace)
run first and count as version 1; the list runs after them. (2) A migration is
`{name, sql, after func(tx *sql.Tx) error}`; `after` is optional and holds a Go backfill in
the same transaction. **The version is the position in the list at commit time**: a slice
appends at the end, whatever number this table shows, and never edits a committed entry.
Every added column has a `DEFAULT`, and from N6a on no statement inserts without a column
list (the positional inserts of section 0 are rewritten in the slice that adds columns to
their table, before the `ALTER`). Until N6c is committed: no foreign key to `users`,
`calendars`, `preferences` or `sessions`, and no added column on those four tables.

| Migration (slice; expected version) | Table: key columns | Indexes that matter |
|---|---|---|
| foundation (N4a; 2) | `audit_log`, `api_idempotency(user, key, method, path, body_hash, status, body, at)`, `saved_views(owner_email, list, json)` as COMMON 1.8, 1.9. `work_audit` and the old `idempotency` table stay for the legacy routes | COMMON |
| user settings (N4a; 3) | `user_settings`: `email` PK, `json` (`zone`, `weekStart`, `defaultMinutes`, `defaultView`, `secondZone`, `reminderMinutes`, `slotMinutes`, `showWeekends`, `showDeclined`, `workingHoursOnly`, `team`), `preferences` (the object of COMMON 1.14), `version`. Named so because `preferences` already is the per-calendar table | |
| event columns (N6a; 4, `after` = backfill from `record`) | `events` + `start_utc`, `end_utc`, `all_day`, `zone`, `rrule` (text without `RRULE:`, `''` for single), `until_utc` (series end; = `end_utc` for a single event; 9e12 when endless), `series_id`, `original_start_utc` (for an exception), `status`, `visibility`, `transparent`, `event_type` (`default`, `outOfOffice`, `focus`), `summary`, `location`, `organizer`, `attendee_count`, `ical_uid`, `updated_utc`, `version` | `(calendar_id, start_utc)`, `(calendar_id, until_utc)`, `(calendar_id, ical_uid)`, `(calendar_id, series_id)`, `(organizer, start_utc)`, `(updated_utc, id)` |
| attendees (N6a; 5) | `event_attendees`: `calendar_id`, `event_id`, `email` (a person's address or a room id), `response` (`needsAction`, `accepted`, `tentative`, `declined`), `is_resource`, `is_organizer`, `optional`, `external`, `comment`; PK of the first three. The owner of a personal calendar always has a row for the events in it, so "who is busy" is one table | `(email, calendar_id, event_id)`, `(email, response)` |
| occurrences (N6a; 6) | `occurrences`: `calendar_id`, `event_id`, `start_utc`, `end_utc`, `all_day`, `local_date`, `busy` (0 when the event is cancelled or transparent; nothing per person). `occurrence_responses`: `calendar_id`, `event_id`, `original_start_utc`, `email`, `response`, `comment` (a reply of one person or room to one occurrence of a series) | unique `(calendar_id, event_id, start_utc)`, `(calendar_id, start_utc)`, `(start_utc)`, `(calendar_id, end_utc)`; PK of the first four |
| aggregate tables (N6c; 7, `after` = backfill) | `calendars` + `kind` (`personal`, `team`, `holiday`, `external`), `owner_email`, `summary`, `zone`, `country` (holiday calendars); `calendar_acl(calendar_id, scope_type, scope_value, role)`; `sessions` + `created_utc`; `metadata` key `state_version` | `calendar_acl (scope_value, calendar_id)`, `calendars (kind)` |
| company (N7a; 8) | `sites`: `id`, `name`, `city`, `zone`, `country`, `address`, `version`. `resources`: `id` (the room's principal id, used as `event_attendees.email`), `name`, `site_id`, `floor`, `capacity`, `features` (comma list of `video`, `screen`, `whiteboard`, `phone`, `accessible`), `policy` (`open`, `approval`, `restricted`), `departments` (for restricted), `max_minutes`, `min_notice_minutes`, `active`, `version`. A room has no calendar row: its bookings are the events it attends | `resources (site_id, floor, name)` unique, `(capacity)` |
| employee columns (N7a; 9) | `work_employees` + `site_id`, `zone`, `title`, `manager_email`, `team`, `has_calendar`, `active`, `working_hours` (JSON: per weekday `[fromMin,toMin]` pairs), `version` | `(site_id, name)`, `(manager_email)`, `(team)` |
| notification codes (N9; 10) | `notifications` + `code`, `entity`, `entity_id`, `occurrence_start`, `data` (JSON), `cause` (the Idempotency-Key of the write that made it). New rows set `share_id = ''` and an English `message` as fallback | existing `(recipient, created)`; `(cause)` |
| reminders (N15b; 11) | unique index on `notifications(recipient, code, entity_id, occurrence_start)` where `code = 'event.reminder'` | |
| hashed sessions (N22; 12, `after` hashes existing tokens) | `sessions` + `token_hash`, `expires_utc` | `(token_hash)` |
| booking (E1) | `booking_pages`, `bookings`, `booking_replay(slug, key, booking_id)` (section 5 F) | `(owner_email)`, `(token_hash)`, `(page_id, created_utc)` |
| check-in (E3) | `occurrences` + `checked_in_utc`, `released` | |

**One event, many principals.** An event lives once, in the organiser's calendar (a team
event: in the team calendar). People and rooms take part through `event_attendees` rows.
A principal P (an address or a room id) is **busy** at an occurrence when all hold: P has an
`event_attendees` row for the event with a response other than `declined` (a room: exactly
`accepted`); there is no `occurrence_responses` row of P declining that start; the
occurrence has `busy = 1`. One Go function `busyOf(db, principals, fromUtc, toUtc)` answers
this for free/busy, suggestions, the rooms board, `api/rooms/free` and rule R2. A pending
room request (`needsAction` under policy `approval`) does not block.

**The occurrence table** is the read model for every range question. `putEvent` is the only
writer of `events`, `event_attendees` and `occurrences` from N6a on; it rewrites one
event's occurrence rows in the same transaction as the write (delete, expand, insert).
A Google mirror (external) calendar keeps its raw records and is expanded as a whole from
`googleProjection(c)` by `putMirror(tx, calendarID)` after each sync batch. Horizon: `small`
seed 6 months back and 7 ahead (always holds one clock change each way); `standard` and
`full` 24 back and 18 ahead; `metadata.occurrence_horizon` records the end; startup and the
ticker extend it when it is less than 12 months ahead. Extension runs R2 for each added
occurrence that has a room; on a clash the later-created event gets an
`occurrence_responses` row declining the room for that start, and its organiser a
notification `room.lost`.

Invariants (each has a Go test):

- For every non-external event, `occurrences` equal the expansion of its `record` inside the
  horizon (after any write and after 300 ticker steps).
- No room is busy twice at one moment (`TestNoRoomDoubleBooked`), also after a horizon
  extension and whatever route wrote the event.
- An exception (`series_id` set) has no `rrule`, and its master excludes its original date.
- A reply row exists only for an attendee of that event; a room's reply is set only by the
  server or `room.decide`.

State machines:

- Event `status`: `confirmed` <-> `tentative`; either -> `cancelled`. DELETE through the new
  API sets `cancelled` (as the legacy API does, with `showDeleted`). `cancelled` ->
  `confirmed` only through Undo by the same user within 60 seconds; after that it is
  terminal. A cancelled master keeps its row and its audit rows.
- Attendee reply: `needsAction` -> `accepted` | `tentative` | `declined`, and between those,
  by the attendee only. The organiser changing start, end or the rule sets every other
  person's reply back to `needsAction` (title, text and location changes do not).
- Room reply: policy `open`: `accepted` at once if free, else the write is refused or the
  date is skipped (section 5 D); `approval`: `needsAction` until `room.decide` ->
  `accepted` | `declined`; approving one request declines every overlapping pending request
  of that room in the same transaction.
- Share invitation (exists): `pending` -> `accepted` | `declined` | `cancelled`.

**Recurrence in Go.** `Klar.Recurrence` is the authority; Go must equal it. The lane writes
the Elm parity test first (`Recurrence.fromRRule` and `between`), copies the dates elm-test
prints into the Go table, and makes `rrule.go` equal them. `rrule.go` reads exactly what
`fromRRule` reads:

- `FREQ` `DAILY`, `WEEKLY`, `MONTHLY`, `YEARLY`; `INTERVAL`; `COUNT`; `UNTIL`;
- `BYDAY` plain weekdays (weekly), with a number 1-4 or -1 (monthly, yearly);
- `BYMONTHDAY` one positive day or `-1`, and the two `BYSETPOS=-1` forms `toRRule` writes
  for "the 29th / 30th, or the last day of a shorter month" (for example
  `BYMONTHDAY=28,29,30;BYSETPOS=-1`); a plain `BYMONTHDAY=31` skips short months (that is
  what `skippingMissingDays` writes); `BYMONTH`;
- `FREQ=DAILY;BYDAY=MO,TU,...` read as weekly on those days; `BYMONTH=n;BYMONTHDAY=-1` read
  as the last day of that month every year;
- `EXDATE` lines.

Four meanings that differ from other calendars and must be copied: (1) a start that does
not fit the rule is not an occurrence, and `COUNT` starts at the first date that fits;
(2) a skipped (`EXDATE`) date still counts towards `COUNT`; (3) `UNTIL` is the last local
date in the event's zone, inclusive, and the time part of an imported `UNTIL` is dropped
(as `apps/calendar/src/Occurrence.elm` line 58 does); (4) weeks count from Monday, and with
`INTERVAL` above 1 from the week that holds the start. Anything else (`BYWEEKNO`,
`FREQ=HOURLY`, `BYSETPOS=2`, a fifth weekday, several month days without `BYSETPOS=-1`)
makes the series "unsupported": one occurrence at its start, flagged, shown read-only with
the raw rule. The 24 parity cases are listed in section 9.

**Seed** (`seed.go`, `seed_company.go`, `seed_meetings.go`, `seed_demo.go`; COMMON 1.4
rules). `seedDemo(store, today, size)` takes `today` and a PCG (20260101, 7); ids and etags
of seeded rows come from the PCG, never `newID()`. Each part is gated by its own `metadata`
key (`company-v1`, `meetings-v1`, `demo-v1`, later `booking-v1`) as the workplace does, so
the owner's existing `data/calendar.sqlite` and `data/showcase.sqlite` are topped up at
start instead of staying empty. A hidden flag `--clock` (INDEX 4.1's name for all ten
applications; honoured only with `--demo`) fixes the server clock. It takes an RFC 3339
instant (`2026-12-14T10:00:00+01:00`) or a plain date `YYYY-MM-DD`, which is read as 00:00
of that day in Europe/Oslo. `c.now()` starts at that instant and advances with real time,
so the ticker and the reminder timer move from it; `today`, the seed anchor, is the date of
`c.now()` in Europe/Oslo. Tests and `server.mjs` pass `--clock 2026-12-14`. The determinism checksum covers `events(calendar_id, id,
start_utc)`, `occurrences` and `event_attendees`, not `users` (scrypt salts are random).
**DEVIATION**: three sizes, because the frozen tests start the server without a size flag
and assert the workplace numbers.

| | `small` (new Go and browser tests) | `standard` (default; frozen tests) | `full` (the demo, `perf.mjs`) |
|---|---|---|---|
| directory people / tasks | 60 / 400 | 5 006 / 30 000 (as today) | 5 006 / 30 000 |
| people with a calendar (a `users` row with an empty hash and a `calendars` row with id = email, written by SQL with column lists) | 24 | 60 | 1 200 |
| sites / rooms | 3 / 10 | 6 / 20 | 6 / 80 |
| horizon back / ahead (months) | 6 / 7 | 24 / 18 | 24 / 18 |
| series / single meetings / exceptions | 40 / 120 / 12 | 80 / 2 900 (2 400 are today's) / 30 | 2 100 / 24 000 / 600 |
| occurrences | about 3 500 (test asserts under 5 000) | about 15 000 | 200 000+ (test asserts 150 000+) |
| attendee rows | about 600 | about 9 000 | 90 000+ |
| holiday events (4 calendars) | 60 | 180 | 180 |
| audit rows | 200 | 1 000 | 20 000 |
| time budget | under 1.5 s | today's time + 2 s | 20 s |

**DEVIATIONS** in the seed, each with its reason: the small seed's largest table passes
COMMON's 600 rows, because it must hold a weekday series across both clock changes, a
monthly-31st and a 29-February series, which alone are over 600 occurrences; the full seed
takes up to 20 s (COMMON: 15 s) because the existing task register is part of it; the full
database may reach 130 MB (COMMON: 80 MB; the task register is the larger half). N7b
measures the file: over 130 MB, the single meetings are cut to 12 000; between 80 and
130 MB the report asks the orchestrator to accept it and the README states the number.

Realism rules (N7a series, N7b the rest): 100 teams of 6-14 with a weekday stand-up
(15 min), a weekly team meeting, a sprint review every second week and a monthly department
meeting; 600 weekly or fortnightly one-to-ones with the manager; 24 000 single meetings with
titles from word lists per department; lengths 15, 25, 30, 50, 60 minutes; starts cluster at
09:00, 10:00 and 13:00 local, nothing 11:00-11:30 (lunch), light Friday afternoons; no
meetings on the site's public holidays (`holidays.go`: fixed dates and Easter for NO, SE,
GB, US); weeks 28-30 and Christmas week thin, with out-of-office days; Oslo and New York
meet 14:00-17:00 Oslo time; replies 70 % accepted, 8 % declined, 7 % maybe, 15 % unanswered
for future meetings; 3 % of series have a moved and a cancelled occurrence; rooms are named
after mountains and islands ("Galdhøpiggen", "Blåmann", "Lofoten", "Preikestolen"). The
generator keeps its own interval list per room so no seeded room is double-booked; N11a adds
the invariant test on the seed. Four read-only holiday calendars (kind `holiday`, one per
country, ACL everyone = reader) hold all-day events for the horizon, each with a `code`
(`no.constitutionDay`) the client translates.

**Demo fixtures** (`seed_demo.go`, N7b). The demo week is the week of `today`; when `today`
is a Saturday, a Sunday, or in a holiday-thinned week, it is the next normal working week,
and `api/session` returns `demoWeek` so the calendar opens there on first load. The
personas' teams are exempt from holiday thinning in the demo week and the week after. Pinned
there, for each of the seven personas: 18-25 events including the stand-up series (Bob's on
weekdays 09:00, 9 guests), 2 double bookings, 3 unanswered invitations (Cleo: one starting
today), 1 moved occurrence, 1 colleague out of office. Also: Maya Okafor in New York with a
calendar and working hours 09:00-17:00 local; "Galdhøpiggen" (Oslo, 8 seats, video) free Wed
15:00-15:45 and booked Wed 10:00-11:00 by a visible meeting; 12 pending room requests for
approval rooms (3 older than 2 working days, 2 overlapping each other on the board room) and
6 declined ones. (The stale Google calendar of screen 2 is not seeded; the simulator's
fault switch produces it.)
`TestDemoScriptFixtures` runs for `today` = a Wednesday, a Sunday and 2026-12-23 and asserts
each named item. The ticker never touches a fixture event or its room slot.

Edge cases, each named in the README: a 120-character title; the room "Blåmann";
"O'Brien's onboarding"; an event with every optional field empty; a title starting with
`=`; a deactivated employee who still organises future meetings (blocked until transferred,
N13b); an all-hands with 240 attendees; a stand-up series that crosses both clock changes;
an event 23:30-00:30; a three-day all-day event; a monthly series on the 31st (last-day
form); a yearly one on 29 February; an imported series with `BYWEEKNO` (unsupported rule);
an invitation starting today and unanswered.

## 4. Screens

Fragment routes (`#/...`, kept: mount prefix and tests). 28 core screens and 7 extension
screens. S = existing and kept, N = new, R = rebuilt. "Slice" is where the screen is built.

| # | Route | Name | Slice | Built from |
|---|---|---|---|---|
| 1 | signed out, any route | Sign in (S) | N2 | `Overlay.host`, `Settings.scope`, `Card`, `Form.Layout`, `Form.Submission`, `TextInput`, `PasswordInput`, `Button`, `Alert` |
| 2 | `#/`, `#/day/<date>`, `#/week/<date>`, `#/workweek/<date>`, `#/month/<date>` | Calendar (R) | N1, N8a | `TimeGrid`, `Calendar` (mini month), `SegmentedControl`, `Toolbar`, `Menu` (`checkItem`, `radioItem`), `Checkbox`, `Tag`, `Modal`, `Toast`, `ConfirmDialog`, `Radio`, `Alert`, `ListItem` |
| 3 | `#/agenda/<date>` | Agenda (R) | N1, N8a | `ListItem`, `Badge`, `EmptyState`, `Button`, `ContextMenu` |
| 4 | `#/events` | Events list (N) | N8b | `ServerList`, `FilterBar`, `SavedViews`, `Table`, `BulkBar`, `PageHeader`, `Link.download` |
| 5 | `#/event/<cal>/<id>` | Event detail (N) | N8c | `PageHeader`, `Breadcrumbs`, `RemoteView`, `DescriptionList`, `Avatar`, `VirtualList`, `Badge`, `Markdown`, `Tabs`, `AuditLog`, `Menu`, `SplitButton` |
| 6 | `#/event/new`, `#/event/<cal>/<id>/edit` | Event editor (N) | N9, N11a, N14a | `Form`, `Form.Spec`, `Form.Layout`, `Form.Submission`, `RecurrencePicker`, `MultiSelect`, `Select`, `Radio`, `Autocomplete`, `TreeSelect` + `Picking`, `MarkdownEditor`, `Switch`, `LeaveGuard`, `ConflictResolver`, `ListItem`, `Badge` |
| 7 | `#/event/new/find`, `#/event/<cal>/<id>/edit/find` | Find a time (N) | N14b | `TimeGrid` with `resources` and `resourceWorkingHours`, `Calendar` with `count` markers, `Slider`, `ListItem`, `Card`, `Alert` |
| 8 | `#/rooms`, `#/rooms/board/<site>/<date>` | Rooms board (N) | N12 | `TimeGrid` with `resources`, `Select`, `DatePicker`, `NumberInput`, `CheckboxGroup`, `Pagination` |
| 9 | `#/room-requests` | Room requests (N) | N12 | `WorkQueue`, `DescriptionList`, `TimeGrid.day` (read-only), `Button`, `Select`, `ConfirmDialog`, `TextArea` |
| 10 | `#/invitations` | Invitations and notifications (S, extended) | N15a | `WorkQueue`, `TimeGrid.day` (read-only), `BulkBar`, `Card`, `ListItem`, `RemoteView`, `Badge`, `TextArea` |
| 11 | `#/search?q=` | Search results (N) | N19a | `SearchInput`, `ListItem`, `Search.highlight`, `EmptyState` |
| 12 | any unknown route; any route without the permission | Not found; No access (N) | N8c | `StatusPage` |
| 13 | `#/dashboard` | Dashboard (N) | N18a | `Layout.grid`, `Stat`, `Chart.lineRemote`, `Chart.barRemote`, `Alert.stale`, `ListItem` |
| 14 | `#/people` | People directory (N) | N13a | `ServerList`, `Table`, `FilterBar`, `Avatar` |
| 15 | `#/people/<email>` | Person (N) | N13a, N15b | `PageHeader`, `DescriptionList`, `TimeGrid` (read-only week), `Form` with `Spec.rows` (working hours), `TimePicker`, `Table` |
| 16 | `#/audit` | Audit log (N) | N13b | `ServerList`, `Drawer`, `Diff` |
| 17 | `#/admin/users` | Users and roles (N) | N13b | `ServerList`, `Table`, `PermissionMatrix` (read-only, `locked`), `Modal`, `Form`, `ConfirmDialog` with `body`, `Radio` |
| 18 | `#/reports/meetings` | Meeting load (N) | N18b | `DateRangePicker`, `Select`, `Chart.barRemote` (`stacked`), `Table` with `footerSum`, `exportCsv` |
| 19 | `#/reports/rooms` | Room utilisation (N) | N18b | `DateRangePicker`, `Chart.heatmapRemote`, `Chart.barRemote`, `Table`, `Progress` |
| 20 | `#/rooms/list` | Rooms (N) | N11b | `ServerList`, `Table`, `FilterBar`, `BulkBar` |
| 21 | `#/rooms/<id>` | Room detail (N) | N11b | `PageHeader`, `DescriptionList`, `Stat`, `Chart.heatmapRemote`, `Table`, `AuditLog` |
| 22 | `#/rooms/new`, `#/rooms/<id>/edit` | Room form (N) | N11b | `Form`, `Form.select`, `Form.multiSelect`, `Form.numberInput`, `Form.radio`, `LeaveGuard`, `ConflictResolver` |
| 23 | `#/print/room/<id>?date=` | Door sign (print document, N) | N11b | `Text`, `Table`, `DescriptionList` |
| 24 | `#/settings` | Settings (N) | N19b | `Tabs`, `SegmentedControl`, `Select`, `Form` with `Spec.rows`, `TimePicker`, `LeaveGuard` |
| 25 | `#/admin/organization` | Organisation (N) | N19b | `Table`, `Modal`, `Form`, `Select`, `Accordion`, `Switch` |
| 26 | `#/calendars`, `#/calendars/<id>` | Calendars and sharing (N page; the modal stays) | N19b | `Tabs`, `Table`, `Form`, `SegmentedControl`, `ConfirmDialog` with `typeToConfirm` |
| 27 | `#/workplace` | Work (S) | N3, N20 | as today: `Tabs`, `Table` (server), `Select`, `DatePicker`, `ApprovalFlow`, `Checkbox` |
| 28 | `#/import` | Connections and import (S) | N2, N20 | as today: `FileDrop`, `Select`, `RemoteView`, `Form.Submission` |
| X1 | `#/booking-pages` | Booking pages | E1 | `ServerList`, `Table`, `Switch`, `EmptyState` |
| X2 | `#/booking-pages/new`, `.../<id>/edit` | Booking page wizard | E1 | `Form` with `Spec.step`, `Form.stepper`, `Form.stepBody`, `Form.advance`, `Spec.rows`, `TimePicker` |
| X3 | `#/booking-pages/<id>` | Booking page detail | E1 | `PageHeader`, `TextInput` read-only (the link), `Stat`, `Table`, `Timeline` |
| X4 | `#/book/<slug>` | Public booking (no session) | E2 | `Overlay.host`, `Settings.scope`, `Calendar` with `markers`, `ListItem`, `Form`, `Select`, `Stepper` |
| X5 | `#/book/manage/<token>` | Manage a booking (no session) | E2 | `Card`, `DescriptionList`, `ConfirmDialog`, `StatusPage.success` |
| X6 | `#/display/<roomId>` | Room display (no shell) | E3 | `Overlay.host`, `Text.figure`, `ListItem`, `Button` |
| X7 | `#/team/<date>` | Team day | E4 | `TimeGrid` with `resources` and `resourceWorkingHours`, `MultiSelect`, `Pagination` |

`SPEC.md` (N0) carries, per screen, a checklist of the lines below; a slice may set a screen
to `built` only when every line of its checklist is true, so nothing named here is left to
the last slice.

Per screen (states follow COMMON 2.4 unless said):

1. **Sign in.** Six demo buttons `Name (email)` from `config.json` `demo`, then the
   `demoMore` button (Gro), email and password, register link. Wrong password: message on
   the form, email kept. Throttled: the 429 text with seconds.
2. **Calendar.** Left: mini month (`Calendar` with `count` markers per day from
   `GET api/occurrences/days`) and the calendar list with colour and checkbox, plus "Show a
   colleague" (E4). The mini month is the day chooser in every span: choosing a day sets the
   grid's date; in month span it also lists that day's events under the mini month
   (`ListItem`) with a "New event on 17 Dec" button, and `c` uses the chosen day (the month
   span of `TimeGrid` is read-only and reports no day; library request in section 8). Top:
   Today, previous, next, period title with the week number, span control, a "View" `Menu`
   (N19a: `checkItem`s Weekends, Declined events, Working hours only through
   `TimeGrid.hours`; `radioItem`s 15 / 30 / 60-minute slots; stored in `user_settings.json`),
   "Create" (`#create-event`). Under the title, when the user set a second zone, one text
   line ("Oslo 14:00 = New York 08:00"). The grid is `TimeGrid` with `maxHeight`, `reveal`
   at 07:00, `workingHours` from the user's settings. Events I declined are hidden unless
   "Declined events" is on (then drawn `cancelled`); tentative replies draw `tentative`;
   a moved occurrence has "moved" in its `detail`; holidays are all-day `locked` events
   with `tone Neutral`; free/busy calendars draw locked neutral "Busy" events. Only timed
   events move by pointer (all-day bars and continued pieces are keyboard-only in
   `TimeGrid`). Loading and failed are the grid's own. Partial: `api/occurrences` answers
   `stale: [{calendarId, lastSync, failure}]` for Google mirror calendars whose stream has
   failures; the page shows an `Alert` "Demo Google calendar: last synchronised 14:02, rate
   limited" with the action "Sync now" while everything else stays drawn. Below 700 px the
   span is `TimeGrid.days 3`, below 480 px `TimeGrid.day`, and the calendar list is in a
   `Drawer` (N21). Keys: section 7.
3. **Agenda.** Days as headings, occurrences as rows with time, calendar colour, room and my
   reply; "Load 30 more days"; empty: "Nothing planned until <date>" with Create. Right-click
   or the menu key on a row: Open, Reply, Delete.
4. **Events list.** Every occurrence the user may read, default "next 30 days, my
   calendars". Columns: start, end, title, calendar, organiser, room, attendees, my reply,
   repeats. Filters: calendar, reply, has room, repeats, organiser, date range; search over
   title and location. Saved views ("Unanswered", "Without a room", "I organise",
   "Conflicts this week"). Server CSV. The count equals the API total. Bulk (N13b, through
   `ServerList.target`): "Cancel" for events the user organises, with a note.
5. **Event detail.** Title (stable h1 "Event", the title as subtitle), when in my zone and,
   where they differ, the organiser's zone; the rule in words (`Recurrence.describe`);
   room with capacity, or "No room on this date"; attendees grouped by reply with counts
   and notes, each with local time (`VirtualList` above 50), external guests with a Neutral
   badge; my reply as a `SplitButton` (Yes / Maybe / No, with note; N15a); description as
   `Markdown`; tabs Details, History (`AuditLog` with `withDiff`). Private: only time and
   "Private". Not found and no role: the Not found page.
6. **Event editor.** One `Klar.Form`: title, type (`Form.radio`: Meeting / Focus time / Out
   of office), all-day, start, end, zone (`Form.select` over `GET api/zones`, options with
   `withDescription` "UTC+1, 14:05 now" and `withKeywords`), repeat (`RecurrencePicker`
   beside the form, problems through `Form.outside`), calendar, guests
   (`MultiSelect.serverSearch` over `api/people?q=`, 25 hits; teams and departments appear
   with `withGroup` and a member count and stay one chip "Logistics team (12)";
   `MultiSelect.creatable` accepts a valid external address), optional guests, room (N11a:
   `TreeSelect.single` with `Picking.fromFlat` over Site > Floor > Room, description seats
   and features, rooms busy at the chosen time `Picking.disabled` with "Booked until
   11:00", the user's site expanded first; drawn as an own control with `Form.edit`,
   `Form.left`, `Form.problemText`), location (`Spec.text` drawn with `Autocomplete` over
   sites and rooms through the same three functions), visibility, reminder, description
   (`Form.markdownEditor`). Default length follows the organisation's "speedy meetings"
   setting (25 / 50). Under the guest field (N14a) one `ListItem` per guest with a `Badge`:
   Free / Busy / Out of office / Outside working hours (with their local time) / No
   calendar, refreshed when guests or time change, and a line "2 of 4 free" beside the
   "Find a time" button. Server field errors land on fields (`rooms.0` on the room). 409
   `conflict` opens `ConflictResolver`; 409 `roomBusy` opens the dialog of section 5 D.
   Dirty draft: `LeaveGuard`. Ctrl+Enter saves.
7. **Find a time.** A mode of the editor page: the same `Page/EventEdit` model, sub-module
   `Event/FindTime.elm`; Main does not re-initialise the page when only the `/find` part of
   the route changes, so the draft survives. Section 5 C. Empty: "Add people to compare
   their time". Partial: a person without a calendar or an external guest is listed as "No
   calendar: time unknown" and has no column. A click on an empty slot in any column moves
   the proposal there (a `Change` with `changeEvent = Nothing`).
8. **Rooms board.** One day, rooms of one site and floor as columns (12 per page,
   `Pagination` for more), filters capacity (`NumberInput`) and features (`CheckboxGroup`);
   drag on a column books that room (quick dialog with title), drag an own timed booking to
   another room or time. Refusal springs back with the reason. The server sends only events
   of the 12 drawn rooms (an event whose resource is not drawn would make the grid show its
   warning); a meeting in two rooms is one grid event per room, id `(calendar, event,
   start, room)`. Requests waiting for approval draw `tentative`.
9. **Room requests.** `WorkQueue`: left the requests, oldest first, with age (a Warning
   badge after 2 working days); right the request (who, when, attendees against capacity)
   and the room's day as a read-only `TimeGrid.day` with the request drawn `pending`.
   `a` approve, `x` decline with a reason, `m` approve in another room (`Select` of rooms
   free then with enough seats); after a decision the next one is selected
   (`WorkQueue.setSelected`).
10. **Invitations and notifications.** The frozen share-invitation and notification sections
    stay as they are. Above them "Meeting invitations" as a `WorkQueue`: left the
    invitations by start, unanswered first; right the organiser, when in my zone, room, note
    and a read-only `TimeGrid.day` of that date with my events and the invitation drawn
    `pending`, so a clash is visible. `y` / `m` / `n` reply (with an optional note) and
    select the next; several can be selected and answered together (`BulkBar`). Empty:
    "Nothing waits for your reply". What this queue has that a queue in another domain
    does not: the invitee's own day drawn beside the invitation.
11. **Search.** Groups Events, People, Rooms, ten each, matched words marked; each row opens
    its page.
12. **Not found; No access.** Inside the shell, one `h1`, the permission named.
13. **Dashboard.** Answers "what needs me", by role. Everyone: tiles Conflicts this week
    (opens `#/events` with the saved view), Waiting for my reply, Meetings of mine without a
    room that have 3+ guests at one site, Focus time left this week; next free 2-hour block
    as text; next three meetings as a list; chart meeting hours per week for 26 weeks (line,
    date axis). Manager adds: team meeting hours per person this week (bar; `onSelect` opens
    the person), people over 25 meeting hours. Facilities and administrator add: rooms in
    use now, requests waiting and the oldest age, bookings over capacity today, utilisation
    by site today (bar; `onSelect` opens the rooms board). Each tile and chart has its own
    `Remote` and retry.
14. **People directory.** 5 006 rows by SQL: name, title, department, site, local time now,
    manager, has calendar. Filters department, site, role, active. Row opens 15.
15. **Person.** Facts, local time and offset to me, this week's free/busy as a read-only
    `TimeGrid` (titles only where I have the role), "Meet with" (opens the editor with the
    person as guest), working hours (rows per weekday; own only), out of office (list, add,
    remove; own only; N15b).
16. **Audit log.** COMMON 1.9; a row opens a drawer with the change as `Diff`.
17. **Users and roles.** Accounts with role and active (`ServerList` over `api/people` with
    `hasAccount`); create a directory person with a role; change role (not one's own, 409
    path); deactivate through the dialog of section 6 rule R13 (counts of what the person
    organises, then transfer to the manager or cancel with a note); the role and permission
    table as a read-only `PermissionMatrix`.
18. **Meeting load.** Range and department; stacked bars of meeting hours per week by
    organising department; table per department: people, meetings, hours, hours per person
    and week, share repeating, average attendees; footer sums equal the chart and the API.
19. **Room utilisation.** Range and site; heat map weekday by hour; bars per site; table per
    room: booked hours, bookable hours, utilisation as `Progress`, bookings, average
    attendees against capacity, declined requests.
20. **Rooms.** List with site, floor, capacity, features, policy, bookings next 7 days,
    active. Bulk deactivate for `room.manage`. Server CSV.
21. **Room detail.** Facts, policy, today's bookings, four tiles (booked hours this week,
    utilisation, average attendees against capacity, declined requests), 12-week heat map,
    history. Print door sign.
22. **Room form.** Name, site (`Form.select`), floor (a number from -5 to 200; since 26 Dec 2026,
    calendar-g1-1), capacity, features (`Form.multiSelect`), policy (`Form.radio`),
    departments (shown when restricted), longest booking, shortest notice. Duplicate name on
    a site is a server field error.
23. **Door sign.** Large name, capacity, the day's bookings; COMMON 1.19.
24. **Settings.** Language, mode, density; zone, week start, default length, default view,
    second zone, reminder, working hours (rows per weekday).
25. **Organisation.** Sites are seeded in the demo; an administrator adds one and changes its name,
    address, zone and holiday country (since 25 Dec 2026, calendar-f3-3); default
    working hours; "speedy meetings" (25 and 50).
26. **Calendars and sharing.** Tabs Mine, Subscribed. A calendar's page: name, description,
    colour, zone; sharing (people and level, pending invitations); export ICS; delete with
    the name typed.
27. **Work.** Unchanged in behaviour; split into modules (N3), translated (N20).
28. **Connections and import.** Unchanged; simulator only.

Extension screens: X1-X5 as section 5 F. X6 **Room display**: Free until 14:00 / Busy until
11:00 as `Text.figure`, the next two bookings, "Book 30 min now" and "Check in" (enabled
from 5 minutes before to 10 minutes after a start), refreshed from `api/changes`. X7 **Team
day**: my team (people with the same `manager_email`, or a picked list kept in
`user_settings.json` `team`) as up to 8 resource columns with their working hours; a drag in
a column opens the editor with that person as guest.

## 5. Signature features

**A. Direct manipulation with server rules.** Behaviour: click an empty slot or drag to
create; drag a timed event to move it, also to another day or past the shown days (the grid
pages and reports one `Change`); drag the edge to resize; the same with the keyboard: focus
the event, Space grabs, Up/Down move by a slot, Left/Right by a column, Shift+Up/Shift+Down
change the end, Enter or Space drops, Escape cancels (`website/TIMEGRID.md`, "Keyboard").
The app draws the change as a `TimeGrid.pending` draft, saves, and on refusal drops the
draft so the event springs back, with a toast that names the reason. When the event has
other guests, the move, resize or delete first opens one `ConfirmDialog` ("3 guests will be
asked to reply again"), which also holds the scope `Radio` for a series. Undo: a success
toast with Undo for 8 seconds after a move or resize of a single event or of scope "this",
after a delete, and after a quick create. Undo is a PATCH with `undoOf: <the Idempotency-Key
of the write>`, accepted for 60 seconds from the same user: it restores the time, the
status and the reply rows from the snapshot in that write's audit detail, and deletes the
unread notifications whose `cause` is that key, so an accidental drag of the 240-person
all-hands leaves no trace. Scopes "following" and "all" show a plain success toast.
Data: `TimeGrid.change`, `changeEvent`, `changeWhen`, `changeResource`. Server rule: PATCH in
one transaction: version check, calendar role, then R1-R8. Feasible: the documented flow of
`Klar.TimeGrid`; refusal handling and undo are the app's.

**B. Series with exceptions.** Behaviour: changing, moving, deleting or answering one
occurrence of a series asks "This event / This and following / All events". Rules, one Go
test per row:

| Scope | What the server does |
|---|---|
| this, no exception yet | adds the occurrence's date to the master's EXDATE and stores an exception event (`series_id`, `original_start_utc`) with the change |
| this, already an exception | patches the exception |
| this, delete | EXDATE only (an existing exception is cancelled) |
| following | the master gets `UNTIL` = the local date before the occurrence (in the event's zone); a new series starts at the occurrence with the change; a `COUNT` rule gets `COUNT` = old count minus the number of rule dates before the occurrence, skipped ones included; exceptions and `occurrence_responses` dated on or after the split move to the new `series_id`, earlier ones stay |
| following, delete | only the `UNTIL` step |
| all | start and end shift by the same wall-clock delta as the edited occurrence; the date parts of the rule change only when the user changed the rule; exceptions whose original date is no longer produced are deleted and audited |

09:00 in the event's zone stays 09:00 after a clock change. Data: RRULE text
(`Recurrence.toRRule` / `fromRRule`), `occurrences`. The three scopes are one endpoint in
one transaction; occurrence rows are rebuilt for the touched events. UI: the rule in words,
a moved occurrence marked "moved from Tue 09:00", the unsupported-rule read-only state.
Feasible: `RecurrencePicker` builds the rule, Elm no longer expands (the server sends
occurrences), the Go expander is covered by the parity cases.

**C. Availability before the save, and Find a time.** In the editor every guest has a status
line (screen 6) from one `GET api/freebusy` call per change of guests or time (answers are
matched by a request counter). Find a time: required and optional people, "needs a room"
(seats, features, site), a length (`Slider`), a day. The grid shows up to 7 people as
`TimeGrid` resource columns for one day, plus the best-fitting room as a last column when a
room is needed; their busy time as locked neutral events ("Busy", or the title where the
viewer has the role); their working hours converted to the viewer's zone through
`resourceWorkingHours`. The proposal is drawn in every column as its own `pending` event
(ids `proposal-<principal>`), `tone Danger` where that principal is busy or outside working
hours and `tone Success` where free; dragging or resizing any of them moves all (one
`Change`; the app rewrites all drafts and asks the server again). Above the grid a 14-day
strip: `Calendar` with `count` markers = the number of full-fit suggestions per day. Beside
it a ranked list of up to ten suggestions: time, who cannot, which rooms fit; and `Alert`
lines for excluded days ("Mon 17 May: public holiday in Norway"). Picking one fills the
editor. Data: `GET api/freebusy`, `GET api/suggestions`. Server rule (pure functions in
`schedule.go`): candidates every 15 minutes; hard constraints: inside every required
person's working hours in their own zone, not on their site's holiday (reported in
`excluded: [{date, reason, site}]`), all required people free, a fitting room free when
asked; a focus block counts as busy unless the organiser owns it; score = 100 - 20 per busy
optional person - 15 per overridden focus block of the organiser - 10 per tentative clash -
5 per person outside 09:00-15:00 local - 3 per person with a meeting ending or starting
within 5 minutes - 1 per day from the range start. When nothing passes, the answer is empty
and says which person blocks most days (no "partial" mode). Feasible: resource columns,
per-resource working hours, `pending`, `tone` and `locked` are in the `TimeGrid` doc; 8
columns x 48 half-hour slots is far under the cell limit.

**D. Rooms that cannot be double-booked.** Behaviour: a room is an attendee with
`is_resource`. Policy `open` accepts when free; `approval` waits for facilities in the
request queue; `restricted` refuses other departments. Capacity below the head count is a
warning, not a refusal. The board books by drag. Server rule R2, inside `putEvent` for every
writer (new API, legacy `calendar/v3`, imports, the workplace deadline event), once per new
occurrence that has a room, in the write transaction (one connection, `_txlock=immediate`):

```sql
SELECT o.start_utc, o.end_utc FROM event_attendees a
JOIN occurrences o ON o.calendar_id = a.calendar_id AND o.event_id = a.event_id
WHERE a.email = :room AND a.is_resource = 1 AND a.response = 'accepted' AND o.busy = 1
  AND o.start_utc < :end AND o.end_utc > :start
  AND NOT (a.calendar_id = :cal AND a.event_id = :event)
  AND NOT EXISTS (SELECT 1 FROM occurrence_responses r WHERE r.calendar_id = a.calendar_id
      AND r.event_id = a.event_id AND r.original_start_utc = o.start_utc
      AND r.email = :room AND r.response = 'declined')
LIMIT 1
```

A clash through the new API is 409 `roomBusy` on the field `rooms.<i>` with `clashes` (all
clashing dates, at most 50) and `alternatives` (rooms free on every date, from the
`api/rooms/free` logic). The editor shows a dialog with three choices: "Book the room on the
N free dates" (resend with `skipRoomOn: [dates]`; each skipped date gets an
`occurrence_responses` row declining the room, reads "No room on this date" on detail and
is in the saved view "Without a room"), "Use <alternative> for the whole series", "Cancel".
A legacy route answers 409 in its own error shape; an import stores the room attendee as
`declined` with a warning. A room booking that starts after the horizon end is 422
`tooFarAhead` (R1), and horizon extension handles later clashes (section 3). Approving a
request re-runs R2. Feasible: plain SQL on the occurrence index; the board is
`TimeGrid.resources`; the picker is `TreeSelect` with `Picking.disabled`.

**E. The invitation life cycle and privacy.** Behaviour: reply Yes / Maybe / No with a note,
for one occurrence or the series; the inbox shows each invitation inside the day it lands in
(screen 10); the organiser sees the tally and each note; changing the time asks everyone
again and tells them (notification with old and new time); a person who is out of office for
the whole meeting is declined automatically with their note; a reminder notification
arrives `reminderMinutes` before a meeting one has accepted or answered Maybe, once (a
sticky `Toast` with Open and Dismiss, and in the bell); a private event inside a shared
calendar shows as "Private"; a free/busy share shows "Busy". Data: `event_attendees`,
`occurrence_responses`, `notifications`. Server rules R6-R10. UI: inbox (10), detail (5),
`NotificationCenter` in a `Popover` behind the bell, whose count is `Indicator.count`. Feasible: all app
logic over existing tables; the inbox and polling exist.

**F. Booking pages (extension E1, E2).** Slots = the page's weekly windows in the owner's
zone, minus the owner's busy time widened by the buffers, minus the page room's busy time
when the page has a room, minus days at the daily cap, from `now + notice` to `today + days
ahead`, stepped; shown in the visitor's zone (from the browser; when the browser gives only
an offset, the first zone of `api/zones` with that offset is preselected and the `Select`
stays changeable). Booking re-computes the slot inside the write transaction (409
`slotTaken` when gone), creates the event with the guest as an accepted external attendee
and the page's room (R2 applies), and returns a random manage token once; only its hash is
stored. Public routes have no session: the replay store is `booking_replay(slug, key,
booking_id)` and a replay rebuilds the answer without the token; the throttle is 10 writes
per minute per slug and remote address, with a ceiling of 60 per minute per slug. One pure
slot function serves the slots route and the booking write.

## 6. Server

Legacy routes (frozen, served as today, kept in `routes_legacy.go`): `GET healthz`,
`GET config.json`, `POST auth/{demo,register,login,logout}`, `GET auth/me`,
`GET api/users`, `POST api/import/google`, `calendar/v3/users/me/calendarList[/<id>]`,
`calendar/v3/calendars[/<id>]`, `.../acl[/<rule>]`, `.../events[/<id>]`, `.../events/import`,
`api/workplace[/people|/employees|/tasks...]`, `api/collaboration[/read|/share|/shares/<id>]`,
`api/connections/google[...]`. They keep their error shape and their own idempotency scope.
From N6a their event writes go through `putEvent`, so R2 holds for them too.

New routes follow COMMON 1.7-1.12 (Problem JSON, per-user Idempotency-Key on every write,
`version` and 409, list contract). I = needs Idempotency-Key. The last column is the slice.

| Method and path | Permission | I | Validates / does | Slice |
|---|---|---|---|---|
| GET `api/health` | none | | `SELECT 1`, schema version | N0 |
| GET `api/zones`; GET `api/zones/<name>` | none | | about 60 curated zones `{name, city, country, offsetNowMinutes}`; `{name, eras:[{start,offset}]}` in minutes, 2015-2040, newest first, for `Time.customZone` | N0 |
| GET `api/session` | signed in | | user, role, permissions, preferences, settings, `zones` (eras of the user's zone and each site zone), `demoWeek` | N4b |
| PUT `api/preferences`, PUT `api/settings` | signed in | I | the nine tokens; zone is IANA, weekStart, lengths 5-480, `version` | N4b |
| GET `api/permissions` | signed in | | the role and permission table | N4b |
| GET, PUT `api/saved-views/<list>` | signed in | I | the JSON of `SavedViews.encode`, at most 64 KB | N4b |
| GET `api/occurrences?from&to&zone&calendars=&holidays=1` | `calendar.read` | | `from`, `to` dates, at most 62 days and 5 000 rows (422 `rangeTooLarge`); only calendars with a role; when `calendars` holds the user's primary id, also the occurrences of events in non-external calendars where the user has an `event_attendees` row (index `(email, calendar_id, event_id)`), marked `invited: true`, role `attendee`, with the user's own reply; `holidays=1` adds the holiday calendar of the user's site; masked by R10; answers `{items, truncated, stale}` | N6b |
| GET `api/occurrences/days?from&to&zone&calendars=` | `calendar.read` | | count per local date in the viewer's zone, same inclusion rule | N6b |
| GET `api/events`, GET `api/events/export.csv` | `calendar.read`, `export.csv` | | list contract over occurrences; sorts `start`, `title`, `calendar`, `organizer`; filters `calendar`, `response`, `hasRoom`, `repeats`, `organizer`, `conflict`; same inclusion rule | N8b |
| GET `api/events/<cal>/<id>[?at=<startMs>]` | `calendar.read` | | role or attendee, else 404; the trail; the tally | N8c |
| GET `api/people?q=&groups=1` (and the list contract) | `directory.read` | | people; with `groups=1` also teams and departments as `{kind, name, members}` | N9 (picker), N13a (list) |
| POST `api/events` | `calendar.write` (+ `room.book` when `rooms` is not empty) | I | body: `calendarId`, `title`, `eventType`, `allDay`, `start`, `end` (wall clock) or `from`, `to` (dates), `zone`, `rrule`, `guests: [{email or group, optional}]`, `rooms`, `skipRoomOn`, `location`, `visibility`, `reminderMinutes`, `description`; groups expand to members on the server (cap 500); R1-R8; answers `{event, warnings}` | N9; rooms N11a |
| PATCH `api/events/<cal>/<id>` | same | I | body adds `version`, `scope` (`all`, `this`, `following`), `originalStartMs`, optional `undoOf`; R1-R8, R11 | N9 (`all`), N10 |
| DELETE `api/events/<cal>/<id>?scope&originalStartMs&version` | `calendar.write` | I | writer: sets `cancelled` (scope rules of 5 B); attendee: declines | N9, N10 |
| POST `api/events/cancel` | `calendar.write` | I | up to 100 `{cal, id, originalStartMs?}` the user organises, with a note; all or nothing | N13b |
| GET `api/rooms/free?from&to&seats&features&site`; GET `api/rooms/tree?from&to` | `room.read` | | rooms free for that time; all active rooms as Site > Floor > Room with `busyUntil` | N11a |
| POST `api/events/<cal>/<id>/respond` | `calendar.write` | I | attendee only; `response`, `comment` (500), `scope`, `originalStartMs` (required for scope `this`) | N15a |
| GET `api/invitations` | `calendar.read` | | list contract over my attendee rows of future occurrences; filter `response`; each with the data the inbox pane needs | N15a |
| POST `api/invitations/respond` | `calendar.write` | I | up to 100 `{cal, id, response}`; all or nothing | N15a |
| GET `api/rooms/board?site&floor&date&minSeats&features&page` | `room.read` | | rooms (12 per page) with the occurrences of that day for those rooms only | N12 |
| GET `api/room-requests`; POST `api/room-requests/<cal>/<id>/decide` | `room.decide` | I | list contract, oldest first, with age; `accept`, `decline` with reason, or `move` with `roomId`; accept re-checks R2 and declines overlapping pending requests | N12 |
| GET `api/freebusy?people=&rooms=&from&to&zone` | `calendar.read` | | at most 20 principals, 14 days; per principal busy blocks with kind (busy, tentative, outOfOffice, focus), working hours, zone, `hasCalendar`; titles only with the role | N14a |
| GET `api/suggestions?people=&optional=&minutes=&from&to&room=&seats=&features=&site=` | `calendar.read` | | section 5 C; at most 10, plus `perDay` counts and `excluded` | N14a |
| GET `api/out-of-office?person=`; POST, DELETE `api/out-of-office[/<id>]` | `calendar.read`; `calendar.write` (own) | I | dates, note; creates the all-day `outOfOffice` event and applies R8 to existing invitations | N15b |
| GET `api/notifications`, POST `api/notifications/read` | signed in | I | paged, with `code`, `entity`, `data`; marks read | N15c |
| GET `api/changes?since=` | signed in | | COMMON 1.17 | N15c |
| GET `api/search?q=` | signed in | | at least 2 characters; ten per group (events, people, rooms); only what the user may read, through `viewEvent` | N19a |
| GET `api/dashboard/<tile>` (`conflicts`, `unanswered`, `no-room`, `focus`, `next-free`, `next`, `hours-by-week`, `team-hours`, `rooms-now`, `requests`, `over-capacity`, `sites-today`) | `calendar.read`; `team-hours`: `report.read`; the room ones: `room.read` | | one small query each | N18a |
| GET `api/people/<email>`, `api/people/export.csv` | `directory.read`, `export.csv` | | list filters `department`, `site`, `role`, `active`, `hasCalendar`, `hasAccount` | N13a |
| PATCH `api/people/<email>/working-hours` | signed in, own only | I | pairs inside 00:00-24:00, not overlapping; `version` | N13a |
| POST `api/people`; PATCH `api/people/<email>`; GET, POST `api/people/<email>/offboard` | `people.manage` | I | create a directory person (name, email unique, department, site, role); role is one of five and not one's own; `version`; offboard: R13 | N13b |
| GET `api/audit`, `api/audit/export.csv` | `audit.read` | | COMMON 1.9 | N13b |
| GET `api/reports/meetings[.csv]`, `api/reports/rooms[.csv]` | `report.read` (+ `export.csv`) | | `from`, `to` at most 366 days; `department`, `site` | N18b |
| GET `api/rooms/<id>/utilisation?weeks=12` | `room.read` | | heat map grid weekday by hour and the four tiles | N18b |
| GET `api/rooms`, `api/rooms/export.csv`, `api/rooms/<id>[?date=]` | `room.read` | | list contract; filters `site`, `policy`, `active`, `minSeats`, `features`; the detail holds the bookings of `date` (default today) for the page and the door sign | N11b |
| POST, PATCH `api/rooms[/<id>]`, POST `api/rooms/deactivate` | `room.manage` | I | name unique per site; capacity 1-500; bulk by ids or by the list's matching query; `version` | N11b |
| GET, POST `api/sites`; PATCH `api/sites/<id>`; GET, PUT `api/org` | `room.read`; `org.manage` | I | zone IANA, holiday country one of four; defaults | N19b (GET `api/sites`: N7a) |
| GET `api/calendars`; POST, DELETE `api/calendars/<id>/subscribe` | `calendar.read`; `calendar.write` | I | mine and subscribed with role, kind, colour | N19b |
| booking: GET, POST, PATCH, DELETE `api/booking-pages[/<id>]`; GET `.../<id>/bookings`; GET `api/public/booking/<slug>`, `.../slots?from&to`; POST `.../book`; GET `api/public/bookings/<token>`; POST `.../cancel`, `.../move` | `booking.manage` (own) or `booking.manageAny`; public: none | I | slug `[a-z0-9-]{3,40}` unique; windows do not overlap; length 5-480; active page only (else 404); at most 62 days; 409 `slotTaken`; move = cancel + book in one transaction | E1, E2 |
| POST `api/rooms/<id>/checkin`, POST `api/rooms/<id>/book-now` | `room.decide` | I | check-in window; 30 minutes from now if free | E3 |

Write rules, all inside the write transaction:

- R1 shape: end after start, lengths and counts of section 3, zone known, rule parses,
  `COUNT` at most 730, start not after the horizon end (`tooFarAhead`).
- R2 room free (section 5 D), enforced in `putEvent` for every writer. R3 room policy,
  longest booking and shortest notice (422 on the room field; 403 `roomRestricted`).
  R4 capacity: warning `roomTooSmall`.
- R5 a busy attendee is a warning `attendeeBusy` with the addresses, never a refusal.
- R6 only a writer of the calendar changes the event; an attendee changes only the own reply.
- R7 a change of time or rule resets the other people's replies and notifies them through
  `notify(tx, recipient, code, entity, id, data, cause)`; the reply snapshot goes into the
  audit detail for Undo.
- R8 out of office covering the whole meeting declines for that person with their note.
- R9 a reminder is written once per person and occurrence (unique index), by a 60-second
  server timer that runs with or without `--simulate`.
- R10 private and free/busy masking: an event leaves the server only through
  `viewEvent(ev, role, viewer)` / `viewOccurrence`.
- R11 `version` mismatch is 409 `conflict` with `current`.
- R13 offboarding: `GET .../offboard` returns counts (future meetings and series the person
  organises, room bookings among them); `POST` takes `{meetings: "transfer" | "cancel",
  note}`; transfer makes `manager_email` the organiser (replies kept, attendees notified),
  cancel sets `cancelled` with the note and frees the rooms; then `active = 0` and the
  person's sessions end; one transaction, one audit row with the counts. Deactivating
  through `PATCH` while such meetings exist is 409 `holdsMeetings`.

**Connections** (**DEVIATION** from COMMON 1.2): the pool stays at one connection, as today,
because the legacy handlers hold one transaction from load to save. Rule: the `read` and
`write` wrappers both hand the handler a transaction; no code path takes `s.db` while a
transaction is open. `TestReadDuringOpenWriteDoesNotHang` runs a read during an open write
with a 2-second deadline.

**No Origin check** (**DEVIATION** from COMMON 1.16): the app is mounted behind the website
proxy, which rewrites `Host` and forwards the page's `Origin`; the check would refuse every
write of the showcase. `SameSite` cookies and the Idempotency-Key requirement remain.

Lists map as COMMON 1.12: `ServerList.Request` -> `Api.listUrl` -> `listSpec`. The events
list reads `occurrences` joined to `events`; "calendars I may read" is resolved once per
request into an `IN` list (at most 200 ids; more is 422 asking for a filter).

Validation errors reach `Klar.Form` through `Api.toSubmission` (COMMON 1.11); 409 state
codes used here: `conflict`, `roomBusy`, `holdsMeetings`, `notOrganizer`, `undoExpired`;
with E1-E2 `slotTaken`.

Report definitions, so no lane invents them: bookable hours of a room in a range = the
site's default working hours on its working days without that site's holidays; booked hours
= busy time of the room inside those hours; utilisation = booked / bookable. Focus time left
this week = the user's remaining working minutes this week minus busy minutes, counting only
free stretches of 60 minutes or more. A conflict = two busy occurrences of the user that
overlap. The meeting-load report groups by the organiser's department and reads
`occurrences` joined to `events` (`attendee_count`, `rrule`) and `work_employees`; it does
not join `event_attendees`.

Simulated activity (COMMON 1.17; `--simulate`). `ticker.go` arrives in N15c with the steps
that exist then: a colleague answers a future meeting of a demo persona; an invitation
arrives for a persona from a directory colleague (through the same create function, so
every rule holds); a non-fixture meeting is moved by 30 minutes (replies reset); someone
sets out of office; a room is booked for today or tomorrow; a room request arrives for an
approval room. E2 adds "a visitor books a slot" and E3 the no-show release; each addition
extends `TestSimulate300StepsKeepsInvariants`. Actor "System". The ticker also
extends the horizon and deletes old idempotency rows. The client asks `api/changes` every 10
seconds while visible; the calendar, inbox, rooms board and dashboard refresh with
`Remote.refresh`; a drag in progress or an open dialog is never interrupted (the answer is
applied after the gesture).

Export: server CSV for events, people, rooms, audit, both reports. ICS export and ICS and
Google-file import exist and stay. Print: the door sign.

Budgets at the full seed (COMMON 2.6 plus): `api/occurrences` for 40 calendars and one week
100 ms, for a month 200 ms; `api/freebusy` for 8 people and 14 days 150 ms;
`api/suggestions` 300 ms; `api/rooms/board` 100 ms; a legacy `calendar/v3/.../events` range
query 150 ms and a legacy write 150 ms (the aggregate is cached by `state_version` after
N6c); an event write including its occurrence rebuild 150 ms (a weekday series is about 910
rows); `api/reports/meetings` for 366 days 500 ms (**DEVIATION** from 300 ms: it scans one
year of occurrences); first screen after sign-in 1 s.

**DEVIATIONS** from COMMON in the server, all for the frozen contract: scrypt passwords;
cookie `calendar_session` with `Path=<prefix>/`; flags `--addr`, `--assets`, `--prefix` (new
flags `--seed-size`, `--simulate`, `--simulate-interval`, `--clock` are added; `--port 0`
already works); files served from the app root (`index.html`, `main.js`, `boot.js`,
`print.css`: an explicit list); a second ready line `Northstar ready at
http://127.0.0.1:<port>` printed after the legacy line; `/auth/*` instead of `/api/session`
for signing in and out; the three root browser files stay in `scripts/` until the
orchestrator moves them.

## 7. Cross-cutting

- Languages: `Copy.elm` and `Copy/<Area>.elm` as COMMON 1.13. English stays the default for
  an English browser and the frozen texts stay letter for letter. New server messages use
  `c.say`; legacy server messages get Norwegian in N20 through the same function.
  Notifications carry a `code` and `data`; the client builds the sentence.
- Preferences: mode, density, locale per COMMON 1.14 through `Settings.encodePreferences`
  and `preferencesDecoder`, in `user_settings.preferences` and `localStorage` key
  `northstar.preferences`. `boot.js` in the app root (N4b, the same slice as the
  Content-Security-Policy, because `script-src 'self'` forbids the inline start script)
  passes flags `{seed, language, preferences}` and subscribes the two ports
  `savePreferences` and `printPage`. Theme `Theme.contrast` (assigned by INDEX 4.1; indigo is Tracker's): black on white or
  white on black with strong borders, so the colours of the events carry the page, and
  `Klar.Theme` names it as a good choice for a wall display (the room display, E3).
  From N4b the user menu has Language, Mode and Density items (`Menu.radioItem`), so both
  languages and dark mode can be reached and tested before the Settings page (N19b).
- Zone: section 3. `Settings.withZone` gets the user's zone from the dictionary;
  `Settings.withNow` every minute.
- Keyboard. Always: `/` search, `?` help, Ctrl/Cmd+K palette, `g` then `c` calendar, `g`
  then `r` rooms, `g` then `i` invitations, `g` then `d` dashboard (`Shortcut.sequence`).
  Only while the route is the calendar or agenda: `c` create, `t` today (the app's handler
  is `showDate today`, idempotent, so the grid's own `t` on a focused slot does no harm),
  `j` / `n` next, `k` / `p` previous, `d` day, `x` work week, `w` week, `m` month, `a`
  agenda, `r` refresh. Only on `#/room-requests`: `a` approve, `x` decline, `m` move
  (application shortcuts that act on `WorkQueue.selected` and then call `setSelected`).
  Only on `#/invitations` and in the event details dialog: `y` / `m` / `n` reply; in the
  dialog also `e` edit and Delete. While a dialog is open the page's keys are off. Inside
  the grid the keys are `TimeGrid`'s (section 5 A). `ShortcutHelp` shows the keys grouped
  by page.
- Command palette (N19a): navigation to every screen, "Create event", "Set out of office",
  "Go to date" and "Go to week" (command words `date` and `week` with an argument), view
  switches, language, mode and density, "Switch demo user" (demo mode), and server search
  (`CommandPalette.remote` over `api/search`).
- Saved views on the events list (stored through `api/saved-views/events`).
- Notifications: the bell is an icon button in `AppShell.actions` wrapped in
  `Indicator.count` (unread count; `Indicator.settings` for the language, `Indicator.id`
  with `aria-describedby` on the button so a keyboard user hears "3 new"; drawn also at
  zero, so the button keeps its focus when the count changes), `NotificationCenter` in a
  `Popover`; reminders also as sticky toasts; the full inbox is screen 10.
- Audit: every new write through `c.audit`; legacy calendar writes get an audit row in the
  wrapper (N4b); the workplace keeps `work_audit` and also writes `audit_log`.
- Unsaved changes: `LeaveGuard` on the editor (also across its Find a time mode), room form,
  person, settings.
- Errors: COMMON 1.11. 401 anywhere returns to sign-in and back to the address. Offline: the
  grid keeps its events with the stale notice; a drag made offline springs back with
  "No connection".
- Accessibility: COMMON 2.8; the grid's own keyboard model is the path for moving events
  without a pointer. Floor width 390 px (screen 2).

## 8. Klar coverage

| Module | Where |
|---|---|
| `TimeGrid` | calendar (day, 3 days, work week, week, month), find a time and rooms board (resources), invitation and room-request context days, person week (read-only). **This app is its main showcase** |
| `Recurrence`, `RecurrencePicker` | editor, rule in words on detail, parity tests. **Main showcase** |
| `Calendar` | mini month with counts and as day chooser; find-a-time strip |
| `WorkQueue` | invitations inbox: an invitation with the invitee's day drawn beside it; room requests with the room's day beside the request (Helpdesk is the module's main showcase) |
| `Indicator` | the unread count on the bell (N15c) |
| `TreeSelect`, `Picking` | room picker Site > Floor > Room with disabled busy rooms |
| `DatePicker`, `DateRangePicker`, `TimePicker`, `DateTimePicker`, `Date`, `Format`, `Locale`, `Settings`, `Theme`, `Color` | editor, reports, working hours, settings |
| `AppShell`, `SideNav`, `PageHeader`, `Breadcrumbs`, `Tabs`, `Toolbar`, `Menu`, `SplitButton`, `Link`, `Button`, `ButtonGroup`, `Kbd`, `Tooltip` | frame and every page |
| `ServerList`, `Table`, `FilterBar`, `SavedViews`, `Rule`, `Pagination`, `BulkBar` | events, people, rooms, users, audit; inbox and events bulk |
| `Form`, `Form.Spec`, `Form.Layout`, `Form.Submission`, `Form.Check`, `Validate`, `LeaveGuard`, `ConflictResolver` | editor, room form, person, settings, create person |
| `TextInput`, `TextArea`, `PasswordInput`, `SearchInput`, `NumberInput`, `Slider`, `Select`, `MultiSelect`, `Autocomplete`, `TagInput`, `Checkbox`, `CheckboxGroup`, `Radio`, `Switch`, `SegmentedControl`, `FileDrop`, `MarkdownEditor`, `Markdown` | forms, filters, import, descriptions |
| `Modal`, `Drawer`, `ConfirmDialog`, `Toast`, `Popover`, `ContextMenu`, `CommandPalette`, `ShortcutHelp`, `Shortcut`, `Overlay` | quick create, scope question, undo, reminders, bell, agenda rows, palette |
| `ApprovalFlow`, `PermissionMatrix`, `AuditLog`, `Diff` | work approvals, roles table, history |
| `Stat`, `Chart` (line, bar stacked, heat map), `Progress`, `Avatar`, `Badge`, `Tag`, `DescriptionList`, `ListItem`, `VirtualList`, `Card`, `Accordion` | dashboard, reports, detail pages, attendee lists |
| `Remote`, `RemoteView`, `Alert`, `EmptyState`, `ErrorState`, `StatusPage`, `Skeleton`, `Spinner`, `NotificationCenter`, `Search`, `Ids`, `Icon`, `Text`, `Layout`, `Klar` | everywhere |
| with extensions: `Stepper`, `Timeline` | booking wizard and detail |

About 96 modules; each must be found in `elm.json` `exposed-modules` and
`ai/modules/Klar.<Module>.md` by the lane before use. Library gaps (request for
HANDOFF-B.md, and the fallback so no slice waits):

| Need | Request | Fallback in the app |
|---|---|---|
| Create an event on a day in the month span, or learn which day was clicked | month `onDayOpen`, or a `Change` for a new all-day event (first item of N1's report: track A is still running) | the mini month is the day chooser and lists the day (screen 2) |
| Calendar colours are 24 Google hex values; a `TimeGrid` event takes a tone or one of 8 categories | `TimeGrid.color : Color -> EventAttribute` | `category (colorId mod 8)`; the sidebar swatch uses the same slot |
| A look for "declined by me" | `TimeGrid.declined` | hidden by default; drawn `cancelled` when shown |
| Busy time and suggestions as background bands, not events | background ranges per resource | locked neutral events titled "Busy"; the proposal as `pending` events with a tone |
| A second time zone in the hour gutter | (a stated non-goal) | one text line under the period title and both times in dialogs |
| A menu on a grid event (right-click) | `TimeGrid.eventMenu` | actions and keys live in the details dialog; agenda rows have a `ContextMenu` |
| A popover anchored to the slot just drawn (quick create) | an anchor id for the new slot | a small `Modal` with focus in the title |
| `RecurrencePicker`, `Autocomplete`, `TreeSelect` inside `Klar.Form` | `Form.recurrencePicker` and field functions for the two | own controls through `Form.edit`, `Form.left`, `Form.problemText`; the picker's problems through `Form.outside` |
| Pointer moves of all-day bars | (v1 is keyboard only) | all-day events move by keyboard or through the editor; browser cases drag timed events only |
| Keys on a `WorkQueue` item | `WorkQueue.onKey` | page-scoped `Shortcut`s acting on `WorkQueue.selected` |
| Free text of an unsupported imported rule | `Recurrence.fromRRule` problem that says which part | show the raw rule read-only when `fromRRule` fails |
| More than 12 room columns | virtualised resources (stated non-goal) | 12 rooms per page with `Pagination` and filters |
| Copy the booking link (E1) | none (no clipboard without a port) | a read-only `TextInput` |

## 9. Tests

Go (21 exist; target 90+). New, by file and slice:

- `contract_test.go` (N0): `TestFrozenLaunchContract` (flags, both ready lines, cookie path
  and attribute order mounted and standalone, `config.json` `demo` has 6 entries,
  `employee0001@example.test` is directory-only, 5 006 / 30 000 / "Engineering" over 500, a
  session survives a restart on the same database), `TestLegacyRoutesStillAnswer` (one
  request per legacy route family, expected status), `TestHealth`, `TestZoneEras`,
  `TestZoneList`.
- `api_test.go` (N4a, N4b): `TestMigrationsFromLegacyDatabase` (a fixture built from the
  version 1 SQL), `TestMigrationsAreIdempotent`, `TestEveryWriteNeedsItsPermission`,
  `TestIdempotentReplayAndReuse`, `TestReadDuringOpenWriteDoesNotHang`,
  `TestListContractRejectsUnknownSort`, `TestListInjectionAttempts`, `TestSecurityHeaders`,
  `TestBootJsServedUnderPrefix`, `TestSignInThrottle`, `TestSessionAndPreferences`,
  `TestNorwegianServerMessages` (N20).
- `rrule_test.go` (N5): `TestRRuleParityCases` (the 24 below), `TestRRuleKeepsWallClockAcrossDST`,
  `TestRRuleGapAndOverlap` (28 March 02:30 moves to 03:30; 25 October 02:30 takes the
  first), `TestRRuleCountCountsSkippedDates`, `TestRRuleUnsupportedPartIsFlagged`
  (`BYWEEKNO`, `FREQ=HOURLY`, `BYSETPOS=2`), `TestRRuleMonthlyOn31UsesLastDayUnlessSkipping`.
- `occurrence_test.go` (N5, N6a): `TestExpandCutsAtHorizonAndCap`, `TestAllDayEndConversion`,
  `TestOccurrencesFollowEveryEventWrite`, `TestBackfillFromLegacyRecords`,
  `TestMirrorCalendarUsesProjection`, `TestHorizonIsExtended`,
  `TestLegacyRequestDoesNotLoadEvents`.
- `events_view_test.go` (N6b): `TestOccurrenceRangeAndZoneWidening`,
  `TestInvitedEventShowsInAttendeesPrimary`, `TestPrivateEventIsMasked`,
  `TestFreeBusyReaderSeesBusyOnly`, `TestNoRouteLeaksPrivateTitle` (walks `routes.go` as
  Cleo; extended by every slice that adds a route), `TestLegacyAndNewApiSeeTheSameEvent`.
- `state_test.go` (N6c): `TestLegacyWriteTouchesOnlyChangedRows`,
  `TestAddedColumnsSurviveLegacyWrite`, `TestStateCacheSeesOtherProcessWrite`,
  `TestSessionLookupBySql`.
- `seed_test.go` (N7a, N7b): `TestSeedIsDeterministic`, `TestSeedTopsUpExistingDatabase`,
  `TestStandardSeedKeepsWorkplaceNumbers`, `TestSmallSeedBudget`, `TestSeedEdgeCasesExist`,
  `TestDemoScriptFixtures`, `TestSeedRoomsNeverOverlap`, `TestFullSeedBudget` (skipped with
  `-short`).
- `events_test.go` (N9, N10): `TestCreateEventValidation`, `TestWallClockToUtcInEventZone`,
  `TestPatchConflictReturnsCurrent`, `TestTimeChangeResetsRepliesAndNotifies`,
  `TestAttendeeMayOnlyReply`, `TestTeamGuestExpandsToMembers`, `TestExternalGuest`,
  `TestDeleteCancelsAndUndoRestores`, `TestScopeThisAddsExdateAndException`,
  `TestScopeThisOnExistingException`, `TestScopeFollowingSplitsSeries`,
  `TestScopeFollowingKeepsCount`, `TestScopeAllShiftsAndDropsOrphans`,
  `TestUndoRestoresRepliesAndRemovesNotifications`, `TestUndoExpires`.
- `rooms_test.go` (N11a, N11b, N12): `TestNoRoomDoubleBooked` (new API, legacy POST, ICS
  import, workplace deadline), `TestRoomBusyListsClashesAndAlternatives`,
  `TestRecurringBookingSkipsListedDates`, `TestRoomBeyondHorizonRefused`,
  `TestHorizonExtensionKeepsNoDoubleBooking`, `TestRoomPolicyApprovalAndRestricted`,
  `TestRoomCapacityIsAWarning`, `TestPendingRequestDoesNotBlock`,
  `TestApproveDeclinesOverlappingPending`, `TestDecideMoveToAnotherRoom`,
  `TestRoomNameUniquePerSite`, `TestBoardReturnsOnlyDrawnRooms`.
- `schedule_test.go` (N14a): `TestBusyUnionAndGaps`, `TestFreeBusyKindsAndMasking`,
  `TestSuggestionsRespectWorkingHoursPerZone`, `TestSuggestionsRankOptionalClashesLower`,
  `TestSuggestionsExcludeHolidaysWithReason`, `TestFocusBlockIsBusyForOthers`.
- `replies_test.go` (N15a, N15b): `TestRespondSeriesAndOneOccurrence`,
  `TestBulkRespondAllOrNothing`, `TestOutOfOfficeAutoDeclines`, `TestReminderFiresOnce`.
- `ticker_test.go` (N15c): `TestSimulate300StepsKeepsInvariants`, `TestTickerSparesFixtures`,
  `TestChangesSince`.
- `people_test.go` (N13a, N13b): `TestWorkingHoursOnlySelf`, `TestCannotChangeOwnRole`,
  `TestCreatePerson`, `TestDeactivateRefusedWhileHoldingMeetings`,
  `TestOffboardTransfersSeries`, `TestOffboardCancelsAndReleasesRooms`,
  `TestDeactivatedUserSessionsEnd`, `TestBulkCancelOnlyOwn`, `TestAuditListAndDiff`.
- `reports_test.go` (N18a, N18b): `TestDashboardTilesByRole`, `TestFocusTimeDefinition`,
  `TestMeetingReportTotalsEqualDirectCount`, `TestRoomUtilisationDefinition`,
  `TestReportCsvRows`.
- `perf_test.go` (N22, skipped with `-short`): `TestListBudgets`,
  `TestDefaultListsUseIndexes`, `TestOccurrenceRangeBudget`, `TestLegacyWriteBudget`.

The 24 parity cases (rule, start, range), identical in `rrule_test.go` and
`tests/RecurrenceParityTest.elm`; the range is one year from the start unless said:

1. `FREQ=DAILY`. 2. `FREQ=DAILY;INTERVAL=3`. 3. `FREQ=WEEKLY;BYDAY=WE`.
4. `FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR`. 5. `FREQ=WEEKLY;INTERVAL=2;BYDAY=MO`, start in
December, range across the year end. 6. `FREQ=WEEKLY;BYDAY=MO` with a start on a Tuesday
(first occurrence the next Monday). 7. `FREQ=MONTHLY;BYMONTHDAY=15`. 8. monthly on the 31st,
last-day form (`BYMONTHDAY=-1`). 9. monthly on the 30th, the `BYSETPOS=-1` form `toRRule`
writes. 10. `FREQ=MONTHLY;BYMONTHDAY=31` (skips short months). 11. `FREQ=MONTHLY;BYDAY=1MO`.
12. `FREQ=MONTHLY;BYDAY=-1FR`. 13. `FREQ=MONTHLY;INTERVAL=3;BYMONTHDAY=10`.
14. `FREQ=YEARLY` on 20 October, four years. 15. yearly on 29 February, default (28 February
in other years), eight years. 16. yearly on 29 February, skipping, eight years.
17. `FREQ=YEARLY;BYMONTH=10;BYDAY=-1SU`, four years. 18. `FREQ=DAILY;COUNT=10`.
19. `FREQ=DAILY;COUNT=10` with two EXDATEs inside (8 dates). 20. `FREQ=WEEKLY;BYDAY=TH;UNTIL=`
a Thursday (inclusive). 21. `UNTIL` before the start (empty). 22. `FREQ=DAILY;BYDAY=MO,TU`
(read as weekly). 23. `FREQ=YEARLY;BYMONTH=3;BYMONTHDAY=-1`, four years. 24. `FREQ=DAILY`
with a range of 62 days that starts in the middle of the series.

Elm (`tests/`, 11 cases exist; target 45+): `RecurrenceParityTest` (24), `ZoneTest` (eras to
`Time.customZone`: Oslo 28 March and 31 October 2027, New York 14 March 2027; wall clock to
text), `RouteTest` (round trip of every route, the `/find` flag included), `OccurrenceKeyTest`
(grid ids with room), `ApiTest` (`listUrl`, `toSubmission`), `FormTest` (`Check.roundTrip`
for editor, room form, working hours, settings), `ProposalTest` (one `Change` rewrites all
proposal drafts). The `layoutDay` cases leave with the function; the ICS, Google JSON and
recurrence cases stay.

Browser. The three root files stay as they are. New: `apps/calendar/scripts/server.mjs` and
`browser.test.mjs` (split by area past 600 lines: `browser-rooms.test.mjs`,
`browser-people.test.mjs`), small seed, own temp database, started with the frozen flags
plus `--seed-size small --clock 2026-12-14`. `server.mjs` adds two helpers on
`scripts/lib/browser.mjs` (which has click, key and text but no drag):
`drag(page, fromExpr, toExpr)` sends `Input.dispatchMouseEvent` `mousePressed`, three
`mouseMoved` steps and `mouseReleased` between the centres of two elements found by role and
accessible name (an event button by its title, a slot by its gridcell name such as "Tuesday
15 December, 10:00"); `zone(page, id)` sends `Emulation.setTimezoneOverride`. The 16 common
cases C1-C16 of COMMON 4.3, and:

- J1 Quick create: `c`, title, Enter; the event is in the API and on the grid.
- J2 Drag move: drag a timed event two slots down; the API has the new time; Undo restores it.
- J3 Resize by keyboard: focus the event, Space, Shift+Down, Enter; the API has the new end.
- J4 Month and day chooser: month span, choose 17 Dec in the mini month, the day's list
  shows its events, "New event on 17 Dec" creates one on that date.
- J5 Series, this event: move one stand-up; the next week's is unmoved; the master has an EXDATE.
- J6 Series, following: change the time from a date on; two series exist in the API.
- J7 Series, delete one: the occurrence is gone, the others stay.
- J8 Clock change: the stand-up shows 09:00 in the week before and the week after 28 March 2027.
- J9 Invite and reply: Bob invites Cleo; her inbox shows the invitation with her clashing
  meeting in the day grid; she presses `m` and types a note; Bob sees the tally and the note.
- J10 Time change asks again: Bob moves the meeting and confirms "1 guest will be asked";
  Cleo's reply is "waiting" and she has a notification; Undo within the window removes it.
- J11 Out of office: Frida sets it; Bob's invitation for that day is declined with her note.
- J12 Find a time: adding the New York person at 09:00 Oslo shows "Outside working hours"
  before Save; in Find a time the proposal's tone in her column flips after a drag to 15:00;
  picking the first suggestion fills the editor and the typed title is still there.
- J13 Room clash: booking a taken room shows the dialog with the clashing date; Cancel stores nothing.
- J13b Recurring room: a weekly series with one clashing date; "Book the room on the free
  dates"; the API has the series, and that date reads "No room on this date".
- J14 Rooms board: drag on a room column books it; a second user's drag onto it springs back.
- J15 Room approval: an employee requests the board room; Gro approves with `a`; the reply is
  accepted and the overlapping seeded request is declined with the reason.
- J16 Privacy: a private event of Ada in a shared calendar reads "Private" for Cleo, in the grid and through the API.
- J17 Free/busy share: Ada sees Bob's week as "Busy" blocks without titles.
- J18 Offboarding: the administrator deactivates the seeded person who organises meetings;
  the dialog shows the counts; transfer; the manager is the organiser in the API.
- J19 Stale mirror: with the simulator's 429 fault the calendar shows the Alert naming the
  Google calendar while other events stay drawn; "Sync now" clears it.
- J20 Report agrees: the meeting report's table footer equals the chart's data table and the API.
- K1 Keys only: sign in, `c`, create, open with Enter, `e`, save, `/` search, `g` `r`.
- K2 Norwegian and dark together: J1, J9 and J13 again with Norwegian texts and a dark page.
- DEMO (N23, full seed): steps 1-8 of the demo script.

Core: 16 + 21 + K1 + K2 + DEMO = 40 cases. Extension cases: X1 booking wizard with a taken
slug, X2 public booking in another zone (uses `zone`), X3 manage booking, X4 room display
check-in, X5 team day drag.

## 10. Slices

Marks and ticking as COMMON 3.5. One slice per lane-run; each is sized for 800-1 500 net
lines and at most three screens. The list is in the order the slices are taken; a lane takes
the first open one whose "needs" are done.

- **Spine** (25 slices, N0 to N19a): what the demo script shows. Never dropped.
- **Required completion** (3 slices, in the order taken: N18a dashboard; N13a people
  directory and person page; N19b settings, organisation and calendars). COMMON 2.3 requires
  these screens. Never dropped.
- **Droppable completion** (3 slices, in the order taken: N13b audit, users and offboarding;
  N18b reports; N11b room administration and door sign). These are the only slices of the
  core that may be left out, and they are dropped from the end: N11b first, then N18b, then
  N13b. A dropped slice takes its screens with it and nothing else: N23 removes their
  navigation entries and palette commands, and the README says what the app then lacks
  against COMMON 2.3 (reports; audit screen and user administration).
- **Closing** (N20-N23): four slices, never dropped. N20 starts no later than Saturday
  19 December 10:00 (INDEX 5.4), N21 no later than Saturday 22:00, N22 no later than Sunday
  04:00, so that the orchestrator's Sunday 08:00 performance run measures N22's indexes and
  N23 has the numbers. N22 (full-seed tests and `perf.mjs`, run by the orchestrator while
  no lane builds) and N23 (DEMO at the full seed) need a quiet machine.
- **Extensions** (E1-E7): only after everything above.

That is 35 slices before extensions. INDEX 5.3 schedules all 35 plus second runs: the lane
that alternates with Harbor on Monday and Tuesday, then a lane in two runs of three from
Wednesday. The commitment is 32 slices (spine 25, required completion 3, closing 4).

From Saturday 10:00 the lane takes, in this order: N20; every spine and required completion
slice that is still open, in list order; N21; N22; N23, with the latest starts above
overriding the order (an open required slice then follows N21 and gets its dark, density and
keyboard checks in its own run). A droppable slice that has not started by Saturday 10:00
is started only when N20 and every required slice are ticked and at least four lane-runs
remain after it (N21, N22, N23 and one repair); otherwise it is dropped. If INDEX 5.1's rule
applies earlier (the buffer is gone by Thursday 17 December 22:00), the orchestrator drops
N11b, then N18b, then N13b, as many as needed.

Model: a slice marked "opus" follows INDEX 5.5 (it waits one run for an Opus lane, then goes
to a Sonnet lane with its "Done when" list). N1, N6a and N6c are the exception: they are
the places where the existing product can break, so they wait for an Opus lane however long
that takes and are never given to a Sonnet lane.

"V" means the commands of COMMON 3.6 with these Northstar additions: build is
`(cd $APP && npm run build)` (writes `main.js` in the app root);
`(cd $APP && npm run test:elm 2>&1 | tail -30)` is allowed here (parity matters). The two
cheap frozen files (`workplace-browser`, `connections-browser`) are run by the lane only in
slices marked **F**, once each, alone:
`(cd $ROOT && timeout 420 node --test scripts/workplace-browser.test.mjs 2>&1 | tail -40)`.
In all other slices the orchestrator runs them, and always the showcase file
`calendar-browser.test.mjs`. If a frozen file fails twice alone in a slice that did not
change its area, the lane reports it under SHARED and continues. While TB1 is still open (the
frozen files not yet proven green alone), F slices rely on `TestFrozenLaunchContract` and
the app's own browser file and report "frozen files not run".

Every slice: leaves section 0.1 intact; touches `google.go` only where its slice says
(storage calls, never sync logic); does not touch `GOOGLE-CALENDAR.md`, the root `scripts/`,
or anything outside `apps/calendar/`; needs no Google credentials (simulator only); lets an
event leave the server only through `viewEvent` / `viewOccurrence` (from N6b); appends
migrations at the end; uses no insert without a column list.

### Spine

- [x] **N0 Baseline and harness** (sonnet) c06d456 (B12 L6 opus: async Go build, new-document wait, aria-hidden skip, C3 workplace check; orchestrator: go test ./server 27/27 in 464 s, browser file 4/4 alone 133 s; in apps.json) B7 (opus lane): red for load only, no edit; latest in stash autobuild-b-B7-calendar-partial-1004Z (55a3b85, same content as f94b9df); gofmt clean; go vet did not finish in 74 min; SHARED: add browserTests apps/calendar/scripts/browser.test.mjs to apps/apps.json. B6: work (B5 + B6) in stash autobuild-b-B6-calendar-partial-0726Z (f94b9df; replaces the B5 stash), Go tests never compiled after the clock edit; server, SPEC, scripts, README reviewed; go vet ./server passed (before one small edit); --clock without --demo now ignored (as Done-when says). Left: run go test -run TestFrozen|TestLegacyRoutes|TestZone|TestHealth|TestClock and the 21 old tests (never ran, machine load: vet alone took 19 min), run apps/calendar/scripts/browser.test.mjs once, SHARED ask for browserTests in apps/apps.json. Red for INDEX 5.2.
  Goal: the app gets its SPEC, its own scripts, the contract tests and a first browser file, with no change in behaviour.
  Server: `health.go` (`GET api/health`); `zones.go` (`GET api/zones`, `GET api/zones/<name>`); the second ready line; flag `--clock` (demo only; an RFC 3339 instant, or a date read as 00:00 Europe/Oslo; sets the start of the clock used by new code and, from N7a, the seed anchor); `contract_test.go`.
  Client: nothing.
  Files: `SPEC.md` (sections 1-4 of this plan; per screen a state `built`/`planned` and its checklist), `package.json` (COMMON 1.20 with output `main.js`), `scripts/run.mjs`, `scripts/server.mjs` (start helper, `drag`, `zone`), `scripts/browser.test.mjs`, `server/contract_test.go`, `server/health.go`, `server/zones.go`, `AGENTS.md` (points here and at COMMON, keeps "preserve databases and routes"), README status table "Against the bar".
  Done when: `api/health` answers `{"status":"ok","app":"northstar",...}`; `api/zones` lists at least 50 zones and `api/zones/Europe/Oslo` has the 2027 changes; `TestFrozenLaunchContract`, `TestLegacyRoutesStillAnswer`, `TestHealth`, `TestZoneEras`, `TestZoneList` pass and the 21 old tests pass; `TestClockFlag` passes (`--clock 2026-12-14` gives 2026-12-13T23:00:00Z, an RFC 3339 value is taken as given, and without `--demo` the flag changes nothing); the browser file has C1 (wrong password, then demo sign-in), a sweep of the four existing pages with `checkPage`, and J1 in its current form (click `#create-event`); README lists the seven personas and the frozen contract; the report asks under SHARED for `apps/calendar/scripts/browser.test.mjs` in the calendar entry's `browserTests` in `apps/apps.json` (the orchestrator's file).
  Verify: V; `-run 'TestFrozen|TestLegacyRoutes|TestZone|TestHealth|TestClock'`.
  Must not: change any existing handler.

- [x] **N4a Server foundation: migrations, wrappers, permissions** (sonnet; needs N0) ace4ce0 (B12 L12: migrations.go (v1 legacy, foundation, user settings), http_api.go Problem/Ctx/wrappers/idempotency, routes.go, 17 permissions x 5 roles, audit, nb messages, list.go; 7 tests + full package ok 321 s (lane); orchestrator: targeted + frozen/legacy tests ok 144 s, browser 4/4; no upload wrapper yet; SPEC/README not updated)
  Goal: the COMMON server layer exists beside the legacy routes.
  Server: `migrations.go` (the list with `after`, run after the legacy `CREATE` functions; migrations "foundation" and "user settings"); `http_api.go` (`Problem`, `Ctx`, `read` / `write` wrappers that hand out a transaction, `c.now()`, `c.say`, `c.audit`, per-user Idempotency-Key in `api_idempotency`); `routes.go` (the table; `api/health` and the zone routes move into it); `permissions.go` (section 2; `facilities` accepted as a role); `audit.go`; `list.go` (`listSpec`, `paged`); `messages.go`; the one-connection rule.
  Client: nothing.
  Files: those and `server/api_test.go`.
  Done when: `TestMigrationsFromLegacyDatabase`, `TestMigrationsAreIdempotent`, `TestEveryWriteNeedsItsPermission` (with one test-only write route), `TestIdempotentReplayAndReuse`, `TestReadDuringOpenWriteDoesNotHang`, `TestListContractRejectsUnknownSort`, `TestListInjectionAttempts` pass; all old tests and the contract tests pass; `gofmt -l` is empty; no new file is over 600 lines.
  Verify: V; `-run 'TestMigrations|TestEveryWrite|TestIdempotent|TestReadDuring|TestList'`.
  Must not: change a legacy route's JSON or the pool size.

- [x] **N5 Recurrence and occurrences in Go** c1b027b (B13 L8: rrule.go + rrule_parse.go port, occurrence.go expandEvent with 1 500 cap and DST rules, holidays NO/SE/GB/US, 24-case Elm-Go parity; orchestrator: targeted go tests ok, elm-test 35, lane go test -short ok twice; expandEvent includes the series start like Occurrence.expand - N6a may want the strict meaning) (sonnet; needs N0)
  Goal: the pure functions every later slice calls, equal to `Klar.Recurrence`, not yet wired.
  Client: `tests/RecurrenceParityTest.elm` first, with the 24 cases of section 9; record the dates it produces.
  Server: `rrule.go` (parse and expand the subset and the four meanings of section 3 on the wall clock of a zone; gap and overlap; `EXDATE`; unsupported flag), `occurrence.go` (event record -> occurrences inside a horizon with the 1 500 cap; all-day conversion both ways), `holidays.go` (NO, SE, GB, US: fixed dates and Easter, with a code per day).
  Done when: the Elm parity test passes with 24 cases; `TestRRuleParityCases` holds the same 24 with the same dates and passes; the other five `rrule_test.go` tests, `TestExpandCutsAtHorizonAndCap` and `TestAllDayEndConversion` pass; a holiday test names 17 May, Midsummer Eve (SE), the Easter Monday of 2027 and Thanksgiving; no function calls `time.Now()`.
  Verify: V; `-run 'TestRRule|TestExpand|TestAllDay|TestHoliday'`.
  Must not: touch a handler.

- [x] **N1 TimeGrid replaces Grid.elm (TB2)** bd2c041 (B14 end: frozen calendar-browser 1/1 at 5 % CPU with N1+N6a; earlier note: build, lint, elm-test 41, apps/calendar browser 8/8; left: the frozen scripts/calendar-browser.test.mjs green on a quiet machine, it timed out on page load under 91 % CPU before N1 too) B14 L5 (opus): done; Grid.elm deleted, day/work week/week/month on TimeGrid, Agenda.elm, Zone.elm (eras from api/zones), layoutDay removed; elm-test 41, app browser 8/8 (J2, J3, J8 new), workplace + connections frozen files green alone; calendar-browser not run (orchestrator); LIBRARY: TimeGrid.onDayOpen (opus, never given to a Sonnet lane: it waits until an Opus lane is free; needs N0) **F**
  Goal: day, work week, week and month are `Klar.TimeGrid`; `Grid.elm` is deleted.
  Client: in `Main.elm`: a `TimeGrid.State`, `GridMsg`; `Zone.elm` builds `Time.customZone` from `api/zones/<user zone>` and gives it to `Settings`; occurrences (still from `Occurrence.expand` and the legacy API) mapped to `TimeGrid.event` with `category`, `tentative`, `cancelled`, `locked` (recurring events, calendars below writer, free/busy), `detail` = location; a click or drag on empty slots opens the existing editor with that time (`changeEvent = Nothing`); move and resize of a single writable timed event saves through the existing PATCH with a `pending` draft and springs back on failure; `onOpen` opens the details modal and focus returns with `TimeGrid.focusEvent`; mode control gains Work week; agenda moves to `Agenda.elm` (`ListItem`); `Occurrence.layoutDay` and its cases are removed; `ZoneTest` and a mapping test are added.
  Files: `src/Main.elm`, `src/Agenda.elm`, `src/Zone.elm`, `src/Occurrence.elm`, `tests/*`, delete `src/Grid.elm`; FINDINGS (mark the grid gap fixed; add the gaps of section 8 that were hit; the month `onDayOpen` request first in the report).
  Done when: `Grid.elm` is gone and no `Attr.style` remains in the calendar view; J1 passes unchanged; new cases J2 without Undo (drag move with the `drag` helper), J3 (keyboard resize) and J8 (press Next until the title holds the week of 29 March 2027; the stand-up reads 09:00 before and after) pass; elm-test count is at least 14; klar-lint reports no new finding and the three existing `verified` markers stay.
  Verify: V.
  Must not: change the editor's ids or the `Save` text; add recurrence scopes (N10); switch to `api/occurrences` (N8a).

- [x] **N4b Headers, boot.js, session API, file splits** 4057c5e (B13 L17: headers, static allow-list, throttle.go, session_api.go, boot.js/print.css, port module with preferences in the user menu, Go files split under 600; orchestrator: go -short ok 185 s, elm-test 35, app browser 5/5, legacy calendar/workplace/connections green alone - the calendar showcase file failed three times under track A's parallel run and also at HEAD without N4b, then passed) (sonnet; needs N4a) **F**
  Goal: the page starts from `boot.js` under a Content-Security-Policy, the client knows permissions and preferences, and no Go file is over 600 lines.
  Server: the header set of COMMON 1.16 on every answer (no Origin check, section 6); static list `index.html`, `main.js`, `boot.js`, `print.css` served under the prefix; sign-in throttle; `session_api.go` (`GET api/session`, `PUT api/preferences`, `PUT api/settings`, `GET api/permissions`, `GET`/`PUT api/saved-views/<list>`); legacy calendar writes get an audit row; `http.go`, `workplace.go`, `google.go` split by moving functions only (`routes_legacy.go`, `workplace_seed.go`, `google_sync.go`); tests over 10 s get `testing.Short()` skips.
  Client: `boot.js` (flags `seed`, `language`, `preferences`; ports `savePreferences`, `printPage`), `index.html` loads `main.js` then `boot.js` with no inline script; `Api.elm` gets `Failure`, `toProblem`, `toSubmission`, `listUrl` for new routes (legacy calls unchanged); Main reads `api/session` after `auth/me` and applies preferences with `Settings.preferencesDecoder`; the user menu gets Language, Mode and Density items that save through `PUT api/preferences` and the `savePreferences` port.
  Done when: `TestSecurityHeaders`, `TestBootJsServedUnderPrefix`, `TestSignInThrottle`, `TestSessionAndPreferences` pass; the app's browser file passes with the policy on and reports no console error; choosing Norwegian and dark in the user menu survives a reload and a new sign-in (first parts of C9 and C10); no Go file is over 600 lines; the report asks the orchestrator to run the showcase file because `index.html` changed.
  Verify: V; `-run 'TestSecurity|TestBootJs|TestSignIn|TestSession'`.
  Must not: change a legacy route's JSON, a cookie attribute or the launch line.

- [x] **N6a Events leave the aggregate** 96a368b (B14 end: frozen calendar-browser 1/1 quiet; earlier note: go -short ok 234 s, browser 8/8; lane: workplace 1/1, connections 1/1; left: frozen calendar-browser on a quiet machine, as N1) B14 L10 (opus): done; events_repo.go (putEvent, deleteEvent, deleteCalendarEvents, eventByID/ByUID, eventsInRange, eventsForAttendee, putMirrorRecord/putMirror, reindexCalendar, horizon), migrations 4-6 with backfills, loadState/saveState without events, legacy routes + workplace + Google sync on the repo; migrations now run before the seed; 5 new Go tests, go -short ok 128 s twice, app browser 8/8, workplace + connections frozen files green alone; two test edits (migration count 3->6, a positional test insert in connections_test.go given its column list) (opus, never given to a Sonnet lane: it waits until an Opus lane is free; needs N4a, N5) **F**
  Goal: events are read and written row by row with an occurrence index; `loadState` no longer reads events and `saveState` no longer touches `events`.
  Server: migrations "event columns" (`after` = backfill from `record`), "attendees", "occurrences"; `events_repo.go`: `eventByID`, `eventsInRange`, `eventByUID`, `eventsForAttendee`, `putEvent` (columns, attendee rows, occurrences, a hook list for rules that N11a fills), `deleteEvent`, `deleteCalendarEvents`, `putMirror` (occurrences of an external calendar from `googleProjection`); replace the raw statements `google.go` 233, 612, 624, 628, 635 and `workplace.go` 696, 773 with these calls (storage only); the legacy handlers in `http.go`, `model.go` (`locate`, `upsert`, `importGoogle`), `workplace.go` (`seedWorkCalendars`, `reassignWorkEvent`) and `connections.go` use the repo instead of `c.Events`, keeping the "attendee sees it in the primary calendar" rule through `eventsForAttendee`.
  Client: none.
  Done when: all old tests and the contract tests pass unchanged; `TestOccurrencesFollowEveryEventWrite`, `TestBackfillFromLegacyRecords`, `TestMirrorCalendarUsesProjection`, `TestHorizonIsExtended` pass; `TestLegacyRequestDoesNotLoadEvents` proves, with a wrapped `DB` that counts queries on a database of 20 000 events, that a calendar-list request reads no row of `events`; `grep -n "INTO events\|FROM events" server/*.go` finds matches only in `events_repo.go`, `migrations.go` and tests.
  Verify: V; `-run 'TestOccurrences|TestBackfill|TestMirror|TestHorizon|TestLegacyRequest'`.
  Must not: change the legacy JSON; change Google sync logic; touch users, calendars, preferences or sessions storage (N6c).

- [x] **N2 Split Main.elm, part 1** f6f614e (B16 orchestrator: build, elm-test 55, browser 8/8 alone; lane: workplace 1/1, connections 1/1; Main.elm 3895 -> 2281, Route/Context/Copy/Ui/Page.SignIn/Page.Import/Page.Invitations/CalendarSettings/Editor/EventDetails, RouteTest, J8 opens #/week/2027-03-22; left for N3: nothing writes the dated address on navigation yet, missing-settings lint warnings x24; frozen calendar-browser.test.mjs red at its FIRST step (the website component page, website/main.js in this tree is from 14 Dec 03:08 and track B does not rebuild the website), not the app) (sonnet; needs N1) **F**
  Goal: the peripheral parts leave `Main.elm` with no change in behaviour.
  Client: create `Context.elm`, `Route.elm` (the fragment routes of section 4 that exist, plus the dated calendar routes; `parse`, `href`, `title`), `Copy.elm` (functions; English and Norwegian for what moves), `Ui.elm`; move sign-in to `Page/SignIn.elm` (draws `demoMore` when present), import to `Page/Import.elm`, invitations to `Page/Invitations.elm`, the calendar dialog and sharing to `CalendarSettings.elm`, each with `Model`, `Msg`, `update`, `view` and the `Out` type of COMMON 1.15.
  Files: those, `src/Main.elm`, `tests/RouteTest.elm`.
  Done when: `Main.elm` is under 2 300 lines; every moved module is under 800; `RouteTest` round-trips every route; the browser file passes and J8 now opens `#/week/2027-03-22` directly; no user-visible string literal remains in the moved modules.
  Verify: V.
  Must not: change ids, texts or requests.

- [x] **N6b Occurrence API, masking, invited events** d4073858 (B16 orchestrator: build, elm-test 63, go vet, targeted Go tests ok (lane: full -short ok in 408 s under load, give it -timeout 550s), browser 8/8 alone; L13 lane: GET api/occurrences + /days (62-day cap, 422 per field), invited rule with reply override, events_view.go viewOccurrence/maskLevelOf, busy.go busyOf, 7 Go tests incl. TestNoRouteLeaksPrivateTitle, Api/Occurrences.elm (not wired yet, for N8a), OccurrenceKeyTest, TimeGrid.category 0 -> 1; left: SPEC/README/FINDINGS not updated, legacy calendar/v3 routes still unmasked by design, an invited attendee reads a private event in full (lane's reading, check against the plan)) (sonnet; needs N6a)
  Goal: the read API the new client uses, with privacy decided in one place.
  Server: `events_view.go`: `viewEvent(ev, role, viewer)`, `viewOccurrence`; `occurrences_api.go`: `GET api/occurrences` (dates plus zone, 14-hour widening, the invited rule, `holidays=1` accepted and empty until N7a, `stale` from `google_streams` failures, `truncated`), `GET api/occurrences/days`; `busy.go`: `busyOf` (section 3) with a test, unused by routes until N11a.
  Client: `Api/Occurrences.elm` (types, decoders, request), not yet used by the page; `OccurrenceKeyTest`.
  Done when: `TestOccurrenceRangeAndZoneWidening` (an event 23:30-00:30 belongs to the right local days for Oslo and New York viewers), `TestInvitedEventShowsInAttendeesPrimary`, `TestPrivateEventIsMasked`, `TestFreeBusyReaderSeesBusyOnly`, `TestNoRouteLeaksPrivateTitle`, `TestLegacyAndNewApiSeeTheSameEvent` pass; a range of 63 days is 422 `rangeTooLarge`; the decoder test in elm-test reads a recorded answer.
  Verify: V; `-run 'TestOccurrenceRange|TestInvited|TestPrivate|TestFreeBusy|TestNoRoute|TestLegacyAndNew'`.

- [!] K1 WAITS for klar-go (tried again 25 Dec 2026, see below: five of the seven named blockers have fallen, a sixth for a named origin, the cookie path stands, and the twelve-hour session is a new one. As it stood 24 Dec 2026: step a is done, steps b-g stand still: `klar.Open` owns the database, the cookie path is always "/", sessions only under `/api/`, no request in `ErrorBody`, SQL-only migrations, no way to leave a secret out of a stored answer, the Origin check against the website's proxy; read from the code, not tried; the list is in FINDINGS "K1"). 12f4e1dc step a (TB1 3/3 alone after it): server onto klar-go (BRIEF klar-go 3; one slice, no new feature; the orchestrator gives it when the next slice is a server slice anyway, never with the closing slice) [B22 L10: step a only (go.mod wiring, klar.HashPassword/CheckPassword with the scrypt fallback for legacy JSON stores, Problem = klar.Problem). Steps b-g WAIT for N6a-N6c: users are keyed by e-mail in one in-memory aggregate (klar keys users by int64), saveState deletes and rewrites the sessions table on every write, google.go/workplace.go/connections.go write raw SQL on one connection, /calendar/v3 and /auth answer Google-shaped errors, migrations are gated by metadata keys. After N6c: numeric user ids, then sessions, router, idempotency, audit, lists, migrations as Harbor did (B22).]
  **Tried against klar-go at 5e839d76 (25 Dec 2026).** A program of its own opened `klar.Open` with the calendar's routes, prefix and
  error shape, and a second one opened a database that the calendar's own server had made and seeded. Each named blocker:
  1. `klar.Open` owns the database: **fallen**. `sqlite.MustRegisterDeterministicScalarFunction` before `Open` gives every connection
     `fold` (an index on `fold(email)` was used), and `sqlite.RegisterConnectionHook` the 64 MB cache (`PRAGMA cache_size` answered -65536).
  2. The cookie path is always "/": **stands in klar-go**, and its docs say so. `Set-Cookie` was `calendar_session=...; Path=/; Max-Age=43200`
     under `/calendar-app`, where `TestFrozenLaunchContract` and `calendar-integration.test.mjs` want `Path=/calendar-app/`. A
     `Config.Wrap` that rewrites the header of the answer gave the right path at sign-in and `Path=/calendar-app/; Max-Age=0` at
     sign-out, but that is the app editing the package's cookie, not something klar-go offers.
  3. Routes and sessions only under `/api/`: **fallen**. `Wrap` maps `/auth/*` and `/calendar/v3/*`; both answered with the session.
  4. No request in `ErrorBody`: **fallen**. 401, 404, 400 and 413 of `/calendar/v3/*` came in Google's shape, `/api/*` in klar-go's.
  5. SQL-only migrations: **fallen**. `Migration.After` filled a table; the real database with its 18 migrations was taken over as it was,
     none ran again, and number 19 gave its 31 users the int64 ids klar-go wants, with no table of the app changed.
  6. No way to leave a secret out of a stored answer: **fallen**. `Ctx.NoReplay` stored nothing of it. The repeat is a 409 `alreadyDone`
     where `TestFeedAddressIsASecretThatEnds` reads the list without the address.
  7. The Origin check against the website's proxy: **fallen for a named origin**. `Wrap` let `http://localhost:8000` through and another
     port was still a 403. The website's port is free to choose and the proxy replaces Host, so the app must be told the origin.

  Found on the way, in no list before:
  - A session ends after twelve hours and `SessionPolicy` can only shorten it: 200 after 11 hours, 401 after 13. Northstar's last thirty
    days (SPEC, N22; `TestSessionsAreHashedStrictAndExpire`). **Stands**, and the app cannot get around it.
  - klar-go cannot take over a session: after the take-over `klar_sessions` was empty and the app's own session row was left behind, so an
    upgrade signs everybody out (`TestHashingKeepsPeopleSignedIn`, and `--import-json` with sessions). **Stands.**
  - A change with the cookie and no Idempotency-Key is a 400; the frozen `calendar-integration.test.mjs` sends none to `/calendar/v3/*`. With
    `Config.SessionHeader` and a `Wrap` that moves the cookie to the Authorization header it was a 200.
  - A JSON body over 1 MiB is a 413; `POST /api/import/google` takes 50 MB. It would have to become an `App.Upload`, with another client.

  So steps b-g still wait and the server is as it was. What is needed first: a longest session age and a cookie path in
  `klar.Config`, and a way to hand over sessions, or the owner's word that twelve hours and one sign-out are fine.
- [x] **N3 Split Main.elm, part 2** (sonnet; needs N2) **F** 995ba6c3 (B17 orchestrator: build, elm-test 63, browser 8/8 alone; L13 lane: Main 2281 -> 599, Page.Calendar(+View), Event.Quick, Event.Details, DeleteConfirm, Dialogs, Clock, Preferences, Work, Navigation, Workplace.View; largest Ics.elm 781; left: Api/Calendar.elm (Api.elm 740, under the limit))
  Goal: `Main.elm` is the shell only.
  Client: `Page/Calendar.elm` (grid, navigation, mini month, calendar list), `Event/Quick.elm` (the editor modal: keeps `#event-title` and `Save`), `Event/Details.elm`, `Api/Calendar.elm` (requests and types from `Api.elm`); `Workplace.elm` split into `Workplace.elm` and `Workplace/View.elm`; overlays of pages reach `AppShell.overlays` through Main.
  Done when: `Main.elm` is under 600 lines and no Elm module is over 800; the browser file passes; klar-lint 0 errors.
  Verify: V.
  Must not: change ids, texts or requests.

- [x] 74f9ac60 (B18 orchestrator: gofmt, vet, go -short ok but 451 s under load, browser 8/8; frozen workplace 1/1, connections 1/1 by lane) **N6c The aggregate stops rewriting its tables** B18 L2 (opus): done; server/state.go: saveState is a row diff (upserts with column lists, deletes only removed rows), migration 7 "aggregate tables" (calendars kind/owner_email/summary/zone/country, calendar_acl, sessions.created_utc, metadata.state_version renewed by triggers on users/calendars/preferences), store.cachedState reuses the rows while the version is unchanged, sessions by SQL (sessionUser/insertSession/deleteSession; --import-json still reads the sessions field via legacyStore), google.go calendar insert through putCalendarRow; 4 new tests in state_test.go; test edits: api_test migration count 6->7, server_test legacy JSON via legacyStoreOf; go -short ok 348 s, vet/gofmt clean, app browser 8/8, workplace 1/1 and connections 1/1 frozen files alone; calendar-browser not run (orchestrator) (opus, never given to a Sonnet lane: it waits until an Opus lane is free; needs N6a) **F**
  Goal: a legacy write changes only the rows it changed; sessions are looked up by SQL; calendars have queryable columns.
  Server: `saveState` becomes a diff against what `loadState` read: upsert changed rows (`INSERT ... (cols) ... ON CONFLICT DO UPDATE SET record = excluded.record` plus the derived columns), delete removed ones; migration "aggregate tables" with its backfill; the diff writer maintains `calendars.kind`, `owner_email`, `summary`, `zone` and `calendar_acl`; sessions leave the aggregate (`sessionUser(tx, token)`, insert and delete by SQL; `server_test.go` 334 sets its legacy session through a helper); `metadata.state_version` is bumped by every diff save, and `loadState` reuses a process-wide copy when the version is unchanged (a second process sharing the database sees the bump); `google.go` 297 gets a column list.
  Done when: all old tests and the contract tests pass; `TestLegacyWriteTouchesOnlyChangedRows` (a wrapped `DB` sees one upsert, no `DELETE FROM users`), `TestAddedColumnsSurviveLegacyWrite`, `TestStateCacheSeesOtherProcessWrite` (two stores on one file), `TestSessionLookupBySql` pass; the session of the integration flow survives a restart (contract test).
  Verify: V; `-run 'TestLegacyWrite|TestAddedColumns|TestStateCache|TestSessionLookup|TestFrozen'`.
  Must not: change the legacy JSON or the cookie; delete the `state` type (extension E7).

- [x] B19 73743763 + 0a978763 (orchestrator: gofmt, vet, go -short 51 s under 6 lanes, standard-seed tests pass 14 s; full size left to the perf pass). B18 orchestrator: 73743763 (gofmt, vet, go -short ok 262 s, browser 8/8 by lane); LEFT: standard/full seed not measured, TestStandardSeedKeepsWorkplaceNumbers/TestSmallSeedBudget as named, SPEC/FINDINGS; and the slow suite: old tests seed the standard size through host(..., demo=true), give them a small default. **N7a Seed: sizes, company, series** B18 L15: done in Go: `--seed-size`, migrations 8 "company" and 9 "employee columns", seed.go (PCG, size table, deterministic old seed too), seed_company.go, seed_meetings.go (holiday calendars, series with EXDATE, rooms interval list), GET api/sites, session `company`+`sites`, `holidays=1`, `demoMore`; 6 new tests in seed_test.go; left: no standard/full-size test run (TestStandardSeedKeepsWorkplaceNumbers is the existing workplace test), full size unmeasured, grep fjordvik clean (sonnet; needs N6c) **F** B19 L6 lane: done: host() seeds small by default (hostSized for standard), go -short about 45 s, TestStandardSeedKeepsWorkplaceNumbers (skipped in -short; standard seed 3.8 s) and TestSmallSeedBudget pass, SPEC/README/FINDINGS written; left: full size unmeasured, grep fjordvik not rerun, browser/elm/lint not rerun
  Goal: `--seed-size small|standard|full`, deterministic, with sites, rooms, people with calendars, teams, holiday calendars and the repeating meetings.
  Server: rewrite the positional `work_employees` inserts (`workplace.go` 121, 135, 270) with column lists, then migrations "company" and "employee columns"; `seed.go` (`seedDemo(store, today, size)`, PCG ids and etags, metadata gates `company-v1`, `meetings-v1`), `seed_company.go` (sites, rooms, employee columns for all 5 006, people with calendars as SQL rows, managers, teams, working hours per site zone, Maya Okafor in New York, Gro Aasen as `employee5000@example.test` with `demoMore`; the company name "Solvarden Group AS" in `metadata` key `company-name`, returned as `company` by `api/session`), `seed_meetings.go` part 1 (holiday calendars; the series of the realism rules through `putEvent` in one transaction with prepared statements; the per-room interval list); `GET api/sites`; `api/occurrences` `holidays=1` now returns the site's holidays; `api/session` returns the site zones.
  Done when: `TestSeedIsDeterministic` (two runs, same checksum), `TestSeedTopsUpExistingDatabase` (a database made by the old seed gets sites and rooms and keeps its events), `TestStandardSeedKeepsWorkplaceNumbers` (5 006, 30 000, six entries in `demo`, Gro in `demoMore`), `TestSmallSeedBudget` (under 1.5 s, under 5 000 occurrences), `TestSeedRoomsNeverOverlap` pass; the small seed has a weekday series whose occurrences read 09:00 local on both sides of 25 October 2026 and 28 March 2027; `api/session` answers `"company":"Solvarden Group AS"` and `grep -rni fjordvik apps/calendar` finds nothing.
  Verify: V; `-run 'TestSeed|TestStandardSeed|TestSmallSeed|TestFrozen'`.
  Must not: change the workplace seed's numbers or the six personas.

- [x] **N7b B20 f862eaac (orchestrator: gofmt, vet, go -short 35 s, build, browser 8/8 + TB1 three files 1/1 each; full seed 18.7 s / 139.1 MB with the 12 000-singles cut: 139 MB accepted, DECISIONS 16 Dec B20). B19 orchestrator: eef9eb58 (gofmt, vet, go -short 75 s with lanes running (bar 60), browser 7/8 then 8/8 (J3 resize flaked once)); LEFT: full seed 75.6 s / 154.7 MB against 20 s / 130 MB (occurrence rows are the bulk: prepared statements in writeOccurrences, leaner rows), go -short back under 60 s (N7b adds ~0.4 s per host). B20 lane: full seed 18.7 s / 139.1 MB (was 88.2 s / 154.6 MB, GOMAXPROCS=3 under load; bulk-seed pragmas, prepared statements, 64-row occurrence INSERTs, deferred indexes, VACUUM to 16 KB pages; every page 96-100 % full, so 130 MB needs fewer rows: orchestrator to decide), go -short 36-37 s (small seed copied per host), browser 8/8.  Seed: meetings, replies, edge cases, demo fixtures** (sonnet; needs N7a) **F**
  B19 L13 lane: done in Go: seed_singles.go (singles, out-of-office, moved/cancelled occurrences, audit rows, gates meetings-v2/edge-v1/demo-v1), seed_edge.go, seed_demo.go, demoWeek skips thinned weeks, TestSeedEdgeCasesExist, TestDemoScriptFixtures (3 days), README/SPEC/FINDINGS; full measured once (75 s, 215 000 occurrences, 155 MB at 12 000 singles: orchestrator to accept or cut), go -short pass, browser 8/8; left: full seed over 20 s and 130 MB, elm/lint not run (no Elm change)
  Goal: the company has a history and the demo script's named things exist on any day.
  Server: `seed_meetings.go` part 2 (single meetings, reply shares, exceptions, out-of-office days, audit rows), `seed_edge.go` (the edge cases of section 3), `seed_demo.go` (demo week rule, persona fixtures, room requests as attendee rows with `needsAction`, `demoWeek` in `api/session`; gate `demo-v1`); README seed table with edge-case names.
  Done when: `TestSeedEdgeCasesExist`, `TestDemoScriptFixtures` (today = Wed 2026-12-16, Sun 2026-12-20 and 2026-12-23: Bob's stand-up with 9 guests, Cleo's three unanswered invitations with one today, "Galdhøpiggen" free Wed 15:00 and booked 10:00-11:00 in the demo week, 12 pending requests with 3 older than two working days) pass; `TestSeedIsDeterministic` still passes; the report gives the measured time, occurrence count and file size of `full` (run once by hand into a temp database, then deleted) and applies the size rule of section 3.
  Verify: V; `-run 'TestSeed|TestDemoScript'`.

- [x] **N8a 73de22eb (B21 L10: Page/Calendar/Load.elm, TimeGrid.onOpenDay on day headers, agenda ContextMenu (Open, Reply, Delete), Load 30 more days in 30-day pieces, client Undo toast after move/resize (server undoOf in N10); browser 16/16 alone, elm-test 68; View menu and working hours stay N19a, unreadable-invitation dialog N8c). Earlier B21 L1: 194ce90c (browser file steady: a lost page poll during navigation is asked again, 13/13 x6 alone; Page/Calendar.elm 930 -> 780 (Range, Draft), Occurrence.between gone); LEFT: move loadEvents/loadDays/miniRange into Page/Calendar/Load.elm first (780 is near 800), TimeGrid.onOpenDay on day headers, agenda ContextMenu, Load 30 more days (server caps 62 days), Undo. B20 orchestrator: d1f0d0c3 (gofmt, vet, go -short 28 s, build, elm-test 68, TB1 three files green alone on a quiet machine); RED FIRST: apps/calendar/scripts/browser.test.mjs is flaky alone on a quiet machine (12/13, 11/13, 13/13: "Timed out waiting for the calendar", "Timed out waiting for button Sign out"; find which cases and why, likely a wait on text/elements the page already shows or state left by an earlier case); LEFT: View menu and working hours (N19a), Undo, TimeGrid.onOpenDay on day headers, agenda ContextMenu and Load 30 more days, split Page/Calendar.elm 930, drop unused Occurrence.between, details dialog for an unreadable invitation (N8c). Calendar on occurrences** B20 lane: done except Undo-free items below: page on api/occurrences (holidays, masks, stale Alert + Sync now, demoWeek, second zone, week number, c/t/j/k/n/p/d/x/w/m/a/r keys), J1 via c, J4, J16, J17, J19, holiday + Week 53, C3 dated routes; app browser 13/13, elm-test 68, go -short ok; frozen workplace + connections green, frozen calendar-browser red at its first step (website page, as since N2); left: onOpenDay wiring, ContextMenu on agenda rows, Load 30 more days (sonnet; needs N3, N6b, N7b)
  Goal: the calendar and agenda read `api/occurrences`; the items of screen 2's checklist that need no later slice are true.
  Client: `Page/Calendar.elm` fetches for `TimeGrid.visibleRange` (one request for all checked calendars with `holidays=1`, a generation counter so a late answer is dropped); mini month with `count` markers from `api/occurrences/days` and as day chooser with the day's list in month span; week number in the title; second-zone line; holidays as locked neutral all-day events; "moved" in `detail`; declined hidden; the stale `Alert` with "Sync now"; first load opens `demoWeek`; the calendar-route shortcuts of section 7 (`c`, `t`, `j` / `k`, `n` / `p`, `d`, `x`, `w`, `m`, `a`, `r`) through `Klar.Shortcut`; `Occurrence.expand` stays only for import previews.
  Done when: J1 now starts with the `c` key; J4 passes; J16 and J17 pass (a private event reads "Private" and a free/busy calendar draws "Busy" blocks, in the grid and through the API); J19 passes (simulator 429, the Alert names the calendar, other events stay); a browser check finds the holiday bar on 1 January 2027 and the text "Week 53"; J1, J2, J3, J8 still pass; C3 covers the dated routes.
  Verify: V.
  Must not: add writes through the new API (N9).

- [x] **N8b Events list** 0f94bf59 (B21 L17: GET api/events + export.csv over masked occurrences, filters/sorts, ServerList + FilterBar + SavedViews page, README pattern section; go -short 35 s, elm-test 73 for me; browser 19/19 alone per lane; C15 is two clicks and C12 uses the library's Try again: both library gaps in HANDOFF) (sonnet; needs N8a) - the pattern slice for lists
  Goal: the first `ServerList` page, written so later lists copy it.
  Server: `events_api.go`: `GET api/events` (list contract over occurrences, the `conflict` filter), `GET api/events/export.csv`; `export.go`.
  Client: `Page/Events.elm` (`ServerList`, `FilterBar`, `SavedViews` stored through `api/saved-views/events`, query in the address, server CSV link), `Api/Events.elm`, `ApiTest`.
  Done when: C4 passes on `#/events` (search, sort, filter, page 2, reload, count equals `total`); C12 passes on the same list (no hits: the empty state with its clear action; offline: the failure with retry and the old rows kept); C15's CSV part passes for events and the title starting with `=` comes out guarded; the four saved views exist and "Conflicts this week" shows the seeded double bookings; `TestNoRouteLeaksPrivateTitle` covers the two routes; README has a paragraph "How a list page is built" naming the functions to copy.
  Verify: V.

- [x] dfcfba56 (B23 L1 lane: gofmt, vet, go -short, lint, elm-test 80, browser 22/22; B25: TB1 + Northstar browser 25/25 alone) **N8c Event detail** (sonnet; needs N8b) - the pattern slice for detail pages
  Goal: the first detail page.
  Server: `GET api/events/<cal>/<id>[?at=]` with the tally, the attendees with zone, the trail.
  Client: `Page/Status.elm` (Not found and No access inside the shell, used by Main for an unknown route and for a route whose permission the user lacks); `Page/Event.elm` (screen 5 without the reply button), links from the grid's details dialog, the agenda and the list; Back returns to the same week or list query.
  Done when: C2 passes with an event address (deep link through sign-in); opening the 240-person all-hands draws through `VirtualList` and `checkPage` is clean; a private event as Cleo shows only time and "Private"; an event without a role and an unknown address both show the Not found page with one `h1`; the rule of a series is shown in words in both languages.
  Verify: V.

- [x] 8c768533 (B26 L6 opus: location free text with site suggestions (Form.autocomplete recipe, KLAR GAP gone), all-day Edit, MultiSelect.creatable guests, EventEdit.giveUp keeps write keys counting; TB1 + app file 29/29 alone for me) + 2571e7a5 + 96ad12f0 + e48beeb9 (B25 L24: LeaveGuard + C13, guest picker over api/people (MultiSelect.serverSearch), RecurrencePicker via Form.outside; TB1 + app file 28/28 per lane; LEFT: location Autocomplete (KLAR GAP: Form.autocomplete refuses free text), all-day Edit, a browser case for a recurring save) (B25 L6 opus, client: Page/EventEdit.elm routed form, 422 on fields, 409 ConflictResolver, idempotent Save, More options; C5, C6/C7, J9 invite half; app file + TB1 27/27 alone for me with C6/C7 unskipped; elm-test 84. LEFT: LeaveGuard + C13, RecurrencePicker, people picker over api/people, location Autocomplete, all-day Edit) (server half: POST/PATCH/DELETE events, GET edit shape, GET people with groups, R1 R5 R6 R7 R11, migration 10 notification codes; Main 776 -> 484 (App.elm, AppView.elm); go -short 16 s for me, elm-test 80, browser 22/22, TB1 25/25 per lane. LEFT: Page/EventEdit.elm, routes, More options, FormTest, browser C5 C6 C7 C13 J9 invite half: lane continued) **N9 Event editor as a form** (opus; needs N8c) - the pattern slice for forms
  Goal: create and edit an event on a routed `Klar.Form` page with server errors, the 409 path and the leave guard.
  Server: migration "notification codes" and `notify(tx, recipient, code, entity, id, data, cause)`; `events_write.go`: `POST api/events`, `PATCH` (scope `all` only), `DELETE` (cancel); wall clock plus zone to UTC; group expansion; external guests; rules R1, R5, R6, R7, R11; answers `{event, warnings}`; `GET api/people?q=&groups=1` for the picker.
  Client: `Page/EventEdit.elm` (screen 6 without the room field and the availability list), `Form.Spec` with `serverKey`s, type, zone `Select` over `api/zones`, `RecurrencePicker` through `Form.outside`, guests with groups and external addresses, location with `Autocomplete` as an own control, `LeaveGuard`, `ConflictResolver`; "More options" in the quick dialog goes here with the typed values; `FormTest` with `Check.roundTrip`.
  Done when: C5 (empty form, a server-only rule on its field, success in list and API), C6 (409 with both versions, resolve, saved), C7 (two fast saves, one event), C13 (the cookie cleared with a draft open: sign-in, then the same page with the draft) and J9's invite half pass; `TestCreateEventValidation`, `TestWallClockToUtcInEventZone`, `TestPatchConflictReturnsCurrent`, `TestTimeChangeResetsRepliesAndNotifies`, `TestAttendeeMayOnlyReply`, `TestTeamGuestExpandsToMembers`, `TestExternalGuest` pass; the quick dialog still satisfies section 0.1.
  Verify: V.
  Cut inside the slice if short of time: the location `Autocomplete` (plain text field), then external guests.

- [x] 9037744f (B28 L3 opus: client Undo after quick create (a DELETE) and delete, moved-from text, read-only unsupported rule, scope question in the routed editor and delete dialog, refused-drag case; go -short 20 s, elm-test 87, browser 34/34 alone for me. Open for N11a or later: quick editor from the details dialog still edits the whole series; all-day series Edit has no `at`; a scoped PATCH 'all' rewrites recurrence to the RRULE line and loses EXDATEs (seen in code)) 7ae51e83 (B27 L4 opus: server scopes this/following/all, undoOf 60 s, 8 Go tests; grid move via API with scope + guest dialog, Undo server-side; delete-one bug fixed; J5 J6 J7 J10; go -short 24 s, app file 30/30 alone for me, TB1 3/3 per lane; LEFT: client Undo after quick create and delete, 'moved from' text, read-only for an unsupported rule, scope question in editor and event page, refused-drag browser case) **N10 Series scopes, drag rules, undo** (opus; needs N9)
  Goal: section 5 A and B complete.
  Server: scopes `this` and `following` in PATCH and DELETE per the table of 5 B; `undoOf`; the reply snapshot in the audit detail.
  Client: recurring events are no longer `locked`; a drag, an edit or a delete of an occurrence opens one dialog (guest count and scope); the grid writes through the new API; Undo toast after move, resize, delete and quick create; "moved from" mark; the unsupported-rule read-only state.
  Done when: J2 (with Undo), J5, J6, J7, J10 pass; `TestDeleteCancelsAndUndoRestores`, `TestScopeThisAddsExdateAndException`, `TestScopeThisOnExistingException`, `TestScopeFollowingSplitsSeries`, `TestScopeFollowingKeepsCount`, `TestScopeAllShiftsAndDropsOrphans`, `TestUndoRestoresRepliesAndRemovesNotifications`, `TestUndoExpires` pass; a drag refused by the server springs back and the toast shows the server's message (a browser case with a calendar below writer).
  Verify: V.
  Cut inside the slice if short of time: Undo after quick create, then Undo after delete.

- [x] 69a2aba1 (B29 L8: rooms_rule.go R1-R4 in putEvent, roomBusy 409 with clashes/alternatives in current, /api/rooms/free + tree, TreeSelect room picker; go -short 18 s, rooms 2/2, browser 34/34 alone for me; deviations: inline roomBusy panel not a dialog, warnings in the Alert) **N11a Rooms in meetings: the rule and the picker** (sonnet; needs N10) B29 L8 lane: done, R2 hook for all writers, R1 R3 R4, free and tree routes, 8 Go tests, editor room field with TreeSelect, J13 and J13b; clash choices are an inline panel, not a modal; left: none of the list, J10 failed once in the full file (passes alone)
  Goal: a room can be added to a meeting, and no writer can double-book one.
  Server: `rooms_rule.go`: R2 as a `putEvent` hook for every writer (legacy routes answer 409 in their own shape; imports store the room as declined with a warning), R3, R4, R1 `tooFarAhead`, horizon extension with R2, `skipRoomOn`, `clashes` and `alternatives`; `GET api/rooms/free`, `GET api/rooms/tree`; `room.book`.
  Client: the room field in the editor (`TreeSelect.single` + `Picking`, own control), the `roomBusy` dialog with its three choices, warnings as toasts, "No room on this date" on detail.
  Done when: J13 and J13b pass; `TestNoRoomDoubleBooked` (four writers), `TestRoomBusyListsClashesAndAlternatives`, `TestRecurringBookingSkipsListedDates`, `TestRoomBeyondHorizonRefused`, `TestHorizonExtensionKeepsNoDoubleBooking`, `TestRoomPolicyApprovalAndRestricted`, `TestRoomCapacityIsAWarning`, `TestPendingRequestDoesNotBlock` pass; `TestSeedRoomsNeverOverlap` now uses `busyOf`; the frozen workplace path "Schedule deadline & invite assignee" still passes its Go test.
  Verify: V.

- [x] ef79eaeb (24 Dec 2026: replies.go, Page/Inbox.elm, Page/Event/Reply.elm, browser-inbox.test.mjs 4/4, frozen files green; the details dialog keeps its frozen "Going?" control instead of a SplitButton, the note is in the inbox and on the event page) **N15a Replies, inbox, tally** (sonnet; needs N10) **F**
  Goal: the reply half of section 5 E, with the invitation shown inside its day.
  Server: `replies.go`: `respond` with comment and scope (`occurrence_responses`), `GET api/invitations`, `POST api/invitations/respond`.
  Client: the "Meeting invitations" `WorkQueue` section on `#/invitations` above the frozen sections (context `TimeGrid.day`, keys `y` / `m` / `n`, `BulkBar`); reply `SplitButton` with note on detail and in the details dialog; tally and notes on detail.
  Done when: J9 passes with the keys and asserts the clashing seeded meeting is in the context grid; a bulk accept of three invitations is one request and three accepted rows in the API; `TestRespondSeriesAndOneOccurrence`, `TestBulkRespondAllOrNothing` pass; section 0.1's invitations behaviour holds (share invitations and the notification inbox visible without a click).
  Verify: V.
  Cut inside the slice if short of time: reply to one occurrence (keep series replies).

- [x] 93cb0717 (24 Dec 2026: rooms_board.go, room_requests.go, Page/Rooms/Board.elm and Requests.elm, browser-board.test.mjs 4/4; a clash the board can see is refused before the dialog, others by R2) **N12 Rooms board and request queue** (sonnet; needs N11a)
  Goal: the facilities workflow of the demo script.
  Server: `rooms_board.go`: `GET api/rooms/board`; `room_requests.go`: `GET api/room-requests`, `decide` (accept, decline, move; overlapping pending declined; notifications `room.accepted`, `room.declined`).
  Client: `Page/Rooms/Board.elm` (`TimeGrid.resources`, 12 per page, drag to book with the quick dialog, drag own booking to another room or time, spring-back with the reason), `Page/Rooms/Requests.elm` (`WorkQueue`, context day grid, keys `a` / `x` / `m`, age badge).
  Done when: J14 and J15 pass; `TestApproveDeclinesOverlappingPending`, `TestDecideMoveToAnotherRoom`, `TestBoardReturnsOnlyDrawnRooms` pass; the board never draws more than 12 room columns and shows no resource warning on the small seed; C8 has the facilities checks (an employee sees no queue entry and gets No access on `#/room-requests`).
  Verify: V.
  Cut inside the slice if short of time: "approve in another room".

- [x] 899216e3 (24 Dec 2026: schedule.go, freebusy_api.go, Page/EventEdit/Availability.elm, browser-availability.test.mjs 3/3; suggestions are served and tested, their screen is N14b) **N14a Free/busy, suggestions, availability in the editor** (sonnet; needs N11a)
  Goal: conflicts are visible before the save.
  Server: `schedule.go` (busy union, gaps, the ranking and exclusions of section 5 C; pure functions), `freebusy_api.go`: `GET api/freebusy`, `GET api/suggestions` on `busyOf`.
  Client: the availability list under the guest field with the "n of m free" line; `Api/Schedule.elm`.
  Done when: the first half of J12 passes (the New York person reads "Outside working hours" with her local time before Save); `TestBusyUnionAndGaps`, `TestFreeBusyKindsAndMasking`, `TestSuggestionsRespectWorkingHoursPerZone` (through HTTP with Maya), `TestSuggestionsRankOptionalClashesLower`, `TestSuggestionsExcludeHolidaysWithReason`, `TestFocusBlockIsBusyForOthers` pass; an external guest and a person without a calendar read "No calendar".
  Verify: V.

- [x] 3ad0f50f (24 Dec 2026: Page/EventEdit/FindTime.elm, Event/Proposal.elm, browser-find.test.mjs 4/4; optional people only rank the suggestions, the editor has no optional guests yet; the proposal is not `TimeGrid.pending`, which says "saving") **N14b Find a time** (sonnet; needs N14a)
  Goal: section 5 C's grid.
  Client: `Event/FindTime.elm` as a mode of `Page/EventEdit` (routes `.../find`; Main keeps the page model), columns for up to 7 people and a room, proposal drafts with tone in every column, one `Change` moves all, a click on an empty slot moves the proposal, the 14-day `Calendar` strip with counts, the suggestion list, the excluded-day `Alert` lines; `ProposalTest`.
  Done when: J12 passes in full (tone flips after a drag, picking fills the editor, the typed title is still there); the screen draws at most 8 columns; a person without a calendar is listed and has no column; `LeaveGuard` does not fire when switching between the editor and its Find a time mode.
  Verify: V.

- [x] 0820a0f7 (24 Dec 2026) **N15b Out of office and reminders** (sonnet; needs N15a)
  Goal: the rest of the life cycle that needs no ticker.
  Server: `GET`, `POST`, `DELETE api/out-of-office` (the all-day event, R8 on existing and later invitations); migration "reminders"; the 60-second reminder timer (R9) on `c.now()`.
  Client: out-of-office list and dialog as a user-menu item now (on the person page with N13a, as a palette command with N19a); the reminder as a sticky `Toast` with Open and Dismiss (read from `api/notifications` on a one-minute poll until N15c).
  Done when: J11 passes; `TestOutOfOfficeAutoDeclines`, `TestReminderFiresOnce` (with the injected clock) pass; out-of-office time shows as its kind in `api/freebusy` and as "Out of office" in the editor's availability list.
  Verify: V.
  Cut inside the slice if short of time: if reminders cannot be finished, remove the reminder field from the editor and the setting in the same slice (no control without an effect).

- [x] bf90fd19 (24 Dec 2026: ticker.go, changes_api.go, Notices.elm, browser-live.test.mjs 3/3; Go tests green) **N15c Ticker, changes, bell, Live** (sonnet; needs N15b)
  Goal: the demo moves by itself.
  Server: `ticker.go` (`simulateStep` with the steps of section 6 that exist, sparing fixtures and anything a person changed in the last 10 minutes; horizon extension; idempotency cleanup), `GET api/changes`, `GET api/notifications`, `POST api/notifications/read`.
  Client: polling every 10 s while visible; refresh of calendar, inbox, board; bell as an icon button inside `Indicator.count` (with `Indicator.id` and `aria-describedby` on the button) opening `NotificationCenter` in a `Popover`; "Live" mark with pause; notification sentences built from `code` and `data` in both languages.
  Done when: C16 passes (a server with `--simulate --simulate-interval 300ms`: the bell count changes without reload while focus stays in a search field holding text; the bell button's accessible description then holds the count); `TestSimulate300StepsKeepsInvariants`, `TestTickerSparesFixtures`, `TestChangesSince` pass; a drag in progress is not interrupted by a refresh (browser check: hold a keyboard grab across two polls, then drop; the event lands where dropped).
  Verify: V.

- [x] 87828c7f (24 Dec 2026: api/search, Palette/Keys/Search page/View menu, browser-keys.test.mjs 6/6; Go tests green) **N19a Palette, search, shortcuts, view menu** (sonnet; needs N8c)
  Goal: the keyboard and navigation layer of section 7.
  Server: `GET api/search`.
  Client: `CommandPalette` with `remote`, `Page/Search.elm`, the page-scoped shortcut list with `ShortcutHelp` and the `g` sequences, the "View" `Menu`, the "Switch demo user" in the user menu (demo mode; `POST auth/demo`, the route is kept), palette commands including "Go to week".
  Done when: C11 passes in full (keys only, Ctrl+K, `?`); K1 passes; "Go to week 51" lands on the week of 14 December 2026; the view choices survive a reload (stored in `user_settings.json`); switching the demo user keeps the route; `TestNoRouteLeaksPrivateTitle` covers `api/search`.
  Verify: V.
  Cut inside the slice if short of time: the "View" menu, then the Rooms group of the search page.

### Required completion (never dropped)

- [x] c151c744 (24 Dec 2026: dashboard.go, Page/Dashboard.elm, browser-dashboard.test.mjs 4/4; Go tests green) **N18a Dashboard** (sonnet; needs N12, N15a)
  Goal: screen 13.
  Server: `dashboard.go`: the tile routes with the definitions of section 6.
  Client: `Page/Dashboard.elm` (one `Remote` per tile, `Alert.stale` once, tiles by role).
  Done when: `TestDashboardTilesByRole`, `TestFocusTimeDefinition` pass; a browser case blocks one tile endpoint (`Network.setBlockedURLs`) and that tile alone shows failure and retries; "Conflicts this week" opens `#/events` with the saved view and the same count; Gro sees the room tiles and Cleo does not.
  Verify: V.

- [x] 2142f346 (24 Dec 2026: people_list.go, Page/People/*, browser-people.test.mjs 5/5; Go tests green) **N13a People directory and person page** (sonnet; needs N14a)
  Goal: screens 14 and 15.
  Server: `people.go`: `api/people` list contract, export, detail, `PATCH .../working-hours`.
  Client: `Page/People/List.elm` (copy of the list pattern), `Page/People/Detail.elm` (facts, local time, read-only week from `api/freebusy`, "Meet with", working-hours rows as `Form` with `Spec.rows`, out-of-office list).
  Done when: the people list passes the C4 checks at the small seed; `TestWorkingHoursOnlySelf` passes; changing one's own working hours changes what `api/freebusy` returns; the week shows "Busy" without titles for a person whose calendar the viewer cannot read.
  Verify: V.

- [x] 9dbcfde7 (24 Dec 2026: org_api.go, calendars_api.go, Page/Settings.elm, Page/Admin/Organization.elm, Page/Calendars.elm, browser-settings.test.mjs 7/7; Go tests, frozen files green) **N19b Settings, organisation, calendars page** (sonnet; needs N19a) **F**
  Goal: screens 24-26.
  Server: `PATCH api/sites/<id>`, `GET`/`PUT api/org`; `GET api/calendars`, `subscribe`.
  Client: `Page/Settings.elm` (preferences to server and `localStorage`; calendar settings; working hours), `Page/Admin/Organization.elm`, `Page/Calendars.elm` and a calendar's page (the modal stays).
  Done when: C9 and C10 pass in full, with the switches made on the Settings page; a preference survives sign-out and a reload; changing a site's holiday country changes what `api/suggestions` excludes; "speedy meetings" makes a new event 25 minutes long.
  Verify: V.
  Cut inside the slice if short of time: the calendars page (the sidebar and the modal remain).

### Droppable completion (dropped from the end: N11b, then N18b, then N13b)

- [x] 23732b1f (24 Dec 2026: audit_api.go, people_admin.go, offboard.go, events_cancel.go, Page/Audit.elm, Page/Admin/Users.elm, browser-admin.test.mjs 5/5; Go tests green) **N13b Audit, users, offboarding** (sonnet; needs N13a)
  Goal: screens 16 and 17, and the deactivation flow.
  Server: `GET api/audit`, export; `POST api/people`, `PATCH api/people/<email>`, `GET`/`POST .../offboard` (R13); `POST api/events/cancel`.
  Client: `Page/Audit.elm` (`ServerList` + `Drawer` + `Diff`), `Page/Admin/Users.elm` (accounts, create, role with the 409 path, the offboarding dialog, `PermissionMatrix` read-only); the "Cancel" bulk action on `#/events`.
  Done when: C8 is complete (auditor: no write control, No access on `#/admin/users` for a manager, 403 on a direct write); J18 passes; `TestCannotChangeOwnRole`, `TestCreatePerson`, `TestDeactivateRefusedWhileHoldingMeetings`, `TestOffboardTransfersSeries`, `TestOffboardCancelsAndReleasesRooms`, `TestDeactivatedUserSessionsEnd`, `TestBulkCancelOnlyOwn`, `TestAuditListAndDiff` pass; a role change shows in the audit screen with its diff.
  Verify: V.
  Cut inside the slice if short of time: the bulk cancel on `#/events`.

- [x] 1a588f65 (24 Dec 2026: reports.go, Page/Reports/*, browser-reports.test.mjs 4/4 with J20; Go tests green) **N18b Reports** (sonnet; needs N18a)
  Goal: screens 18 and 19 and the room heat map.
  Server: `reports.go`: both reports and their CSV, `GET api/rooms/<id>/utilisation`.
  Client: `Page/Reports/Meetings.elm`, `Page/Reports/Rooms.elm`.
  Done when: J20 passes; `TestMeetingReportTotalsEqualDirectCount`, `TestRoomUtilisationDefinition`, `TestReportCsvRows` pass; C15's CSV part passes for a report; a range of 367 days is a field error on the range.
  Verify: V.

- [x] 531324eb (24 Dec 2026: rooms_admin.go, Page/Rooms/List, Detail, Edit, Print, browser-roomadmin.test.mjs 6/6; Go tests green) **N11b Room administration and door sign** (sonnet; needs N12)
  Goal: screens 20-23.
  Server: `rooms.go`: list contract, export, detail, `POST`, `PATCH`, bulk deactivate.
  Client: `Page/Rooms/List.elm`, `Page/Rooms/Detail.elm` (the heat map and tiles from `api/rooms/<id>/utilisation` when N18b has landed; without it the page leaves them out), `Page/Rooms/Edit.elm`, `Page/Print.elm` with the door sign, `print.css` in the app root linked with `media="print"`.
  Done when: the rooms list passes the C4 checks; a duplicate name on a site lands on the name field; C6 passes on the room form; C15's print part passes for the door sign; `TestRoomNameUniquePerSite` passes; a deactivated room disappears from the picker and the board and keeps its past bookings.
  Verify: V.

### Closing (N20 no later than Saturday 19 December 10:00)

- [x] 08dc763a (24 Dec 2026: Copy/Work, Connections, Calendar, Pages, messages_legacy.go, browser-norsk.test.mjs 5/5; lint 0/0) **N20 Norwegian for the legacy screens and server messages** (sonnet; needs N3) **F**
  Goal: no English-only screen is left.
  Server: `c.say` (or its legacy twin) for every message a person reads in the legacy routes; `TestNorwegianServerMessages`.
  Client: `Copy/Work.elm`, `Copy/Connections.elm`, `Copy/Calendar.elm`: every literal of `Workplace*.elm`, `Connections.elm`, `Ics.elm` messages and the remaining calendar modules; `X.settings` on every Klar view; holiday names by code.
  Done when: C9 passes including a workplace and a connections text; with an English browser every frozen text is unchanged; `grep` finds no string literal of two or more words outside `Copy*` in `src/` except test ids and URLs (the report shows the command and its output).
  Verify: V.

- [x] 0d992af6 (24 Dec 2026: Page/Calendar/Narrow and State, browser-fit.test.mjs 4/4 with C10, C14 and K2; C11 and K1 green in browser-keys; lint 0/0) **N21 Dark, density, keyboard, accessibility, narrow** (sonnet; needs N20)
  Goal: COMMON 2.4 and 2.8 on every screen that exists.
  Client: fixes only; `TimeGrid.days 3` below 700 px, `TimeGrid.day` below 480 px, the calendar list in a `Drawer`.
  Done when: C10, C14, K1 and K2 pass and C11 still passes; `checkPage` is clean on every route in the sweep; klar-lint reports 0 errors and 0 warnings (or verified markers with reasons).
  Verify: V.

- [x] 9b637c1b **N22 Performance and hardening** (sonnet; needs N21) **F**
  Goal: the budgets of section 6 are measured and held.
  Server: `perf_test.go`; missing indexes as new migrations; migration "hashed sessions" (existing tokens are hashed in `after`, so sessions stay valid across the change and a restart); expiry checked per request; the cookie keeps `Path=<prefix>/`, `HttpOnly` and the sign-out attribute order, and gains `SameSite=Strict`; body limits per COMMON 1.7 for new routes; `scripts/perf.mjs`.
  Done when: `TestDefaultListsUseIndexes`, `TestListBudgets`, `TestOccurrenceRangeBudget`, `TestLegacyWriteBudget` pass at the full seed (run by the orchestrator); the README has the measured table with the date; `go test -short` is under 60 s on a loaded machine; `TestFrozenLaunchContract` passes with the new cookie.
  Verify: V; the orchestrator runs the full-seed tests and `perf.mjs`.

- [x] 53c941c6 (24 Dec 2026: DEMO 3/3 at the full seed, all 23 browser files and the four root files green alone, the longest DEMO at 138 s; coverage 84.6 %; README with tour, bar and deviations; SPEC all built; e0d6068d and 0592cfe4 have what it found. The two reports that were over budget under load are within it, 104 and 142 ms, after a faster meeting report and on a calm machine) **N23 Measure against the bar and close gaps** (opus; needs N22)
  Begun 24 Dec 2026: the table "Against the bar" in the README is counted again. No module is over its line limit (`Copy/Views.elm`, `events_index.go` and `seed_audit.go` were split out). Everything else of the slice is open.
  Goal: section 11 is true and written down.
  Work: count screens, lines, tests, cases, permissions against section 11; remove navigation entries, palette commands and controls of anything not built (a dropped N11b, N18b or N13b); browser case DEMO at the full seed (step 8 in the form that fits what is built); README with the guided tour of section 1, demo users, seed numbers, edge-case names, "Against the bar", deviations from COMMON, deploy paragraph; FINDINGS brought up to date (fixed entries marked with hashes, the gaps of section 8 with their workarounds); SPEC states per screen `built` or `not built`; a list for HANDOFF-B.md in the report.
  Done when: every row of section 11 has a number and a command in the README; no placeholder, dead button or `Debug` remains (`grep`); DEMO passes; all browser files pass alone in under 4 minutes each.

### Extensions (in this order, only after the above)

- [x] e74b289d **E1 Booking pages, owner side** (sonnet; needs N14a): migration "booking"; `booking.go` CRUD, bookings list, slug rule; the slot function in `schedule.go` (owner's and room's busy time, buffers, notice, cap) wired to the public read routes; `Page/Booking/List.elm`, `Wizard.elm` (recipe 5: `Spec.step`, `Form.advance`, `Form.rejected` on 422), `Detail.elm`; seed part `booking-v1` (Bob's "30 min intro" with 8 upcoming bookings). Done when: X1 passes; `TestSlugUnique`, `TestBookingSlotsBuffersNoticeAndCap`, `TestSlotsSubtractRoomBusy` pass; the active switch saves at once and shows failure without losing its position.
- [x] e74b289d **E2 Public booking flow** (sonnet; needs E1): `book`, `bookings/<token>`, `cancel`, `move`, the throttle and `booking_replay` of section 5 F; Main routes `#/book/...` before the session check and draws them without the shell; `Page/Book.elm`, `Page/BookManage.elm`; `SlotTest`; ticker step "a visitor books a slot". Done when: X2 and X3 pass; `TestPublicSlotsNeedNoSession`, `TestBookTwiceSecondIsSlotTaken`, `TestManageTokenCancelAndMove`, `TestPublicThrottlePerAddress`, `TestReplayHasNoToken` pass; an unknown slug shows the plain message with one `h1`.
- [x] 5ea5aab6 **E3 Room display, check-in, no-show release** (sonnet; needs N12, N15c): migration "check-in"; `checkin`, `book-now`; the ticker releases a single booking 10 minutes after start without check-in and notifies the organiser; `Page/Display.elm`; the room report gains "Released (no-show)" and the seed marks 6 % of past bookings. Done when: X4 passes; `TestNoShowReleasesRoom`, `TestCheckInWindow` pass.
- [x] 6c536133 **E4 Team day and "Show a colleague"** (sonnet; needs N14b): `Page/Team.elm` on the Find-a-time grid without a proposal; the sidebar people search that overlays one colleague's calendar; `g` then `t`. Done when: X5 passes; the page draws at most 8 columns.
- [x] 7aaa081d **E5 Delegates** (needs E1-E4 `[x]`; written out by the lane that built it, 24 Dec 2026): an assistant manages a manager's calendar and replies on their behalf, shown as "Cleo Berg for Bob Hansen". Server: `delegates.go`, migration "delegates", `for` on the invitations, the replies and `api/occurrences`. Client: "Delegates" in Settings, "Whose invitations" on the invitations page. Done when: `TestDelegatesByRole`, `TestDelegateEndsAsItWasShared`, `TestDelegatePlansInTheOwnersName`, `TestDelegateRepliesOnBehalf`, `TestDelegateReadsOnlyTheOwnersOwnDay` and browser-delegates 2/2 pass.
- [x] 7c7e163b **E6 Calendar feed** (needs E5; written out by the lane that built it, 24 Dec 2026): an `.ics` address with a token for subscribing from other programs. Server: `feeds.go`, migration "feeds", three routes for the calendar's owner and the public `GET api/feed/<token>.ics`. Client: "Subscribe from other programs" on the page of an own calendar. Done when: `TestFeedsByRole`, `TestFeedTellsWhatItMay`, `TestFeedAddressIsASecretThatEnds`, `TestFeedGoesWithItsCalendar`, `TestIcsLinesAreFolded` and browser-feeds 2/2 pass.
- [!] fe37c3bf (first half done; the second WAITS for a decision: keep the cache and the type, or change `TestLegacyWriteTouchesOnlyChangedRows` and `state_test.go`) **E7 The `state` type deleted; embedded files** (embedded files done 24 Dec 2026: `public.go`, `server/public_files.go`, `TestEmbeddedFilesAndAssetsDirectory`, one manual run of the built file from another directory. Left: deleting `state`. It needs a decision first: `state_test.go` names the type, and `TestLegacyWriteTouchesOnlyChangedRows` asserts that an unchanged read runs no statement on users, calendars or preferences, so "by SQL" and "all old tests unchanged" cannot both hold.) (opus; needs N6c, N22): legacy handlers read users, calendars and ACL by SQL; COMMON 1.16 one-file build with `--assets` still winning when given. Done when: all old tests and the contract tests (`TestFrozenLaunchContract`, `TestLegacyRoutesStillAnswer`) pass unchanged; `grep -n "^type state " server/*.go` finds nothing; the server built into a temp directory serves `index.html`, `main.js`, `boot.js` and `print.css` from another working directory without `--assets`, and with `--assets <dir>` serves that directory's files (a Go test for the second, one manual run for the first, in the report); the F rule applies (the two cheap frozen files, once each, alone). Verify: V; `-run 'TestFrozen|TestLegacyRoutes'`.

## 11. Definition of done

Two columns: the commitment (spine, required completion and closing: 32 slices) and the
full core (with the droppable slices N13b, N18b and N11b). Extension numbers are stated apart
and never needed for "done".

| | Commitment | Full core |
|---|---|---|
| Screens routed (section 4), both languages, all states | 20 (screens 1-15 and 24-28) | 28 (adds 16-23); with E1-E4: 35 |
| Code | Elm 13 500+ lines, Go 9 200+ with tests 2 700+ | Elm 15 000+, Go 10 000+ with tests 3 000+; no Elm module over 800, no Go file over 600 |
| Seed (`full`) | 150 000+ occurrences (about 200 000 expected), 90 000+ attendee rows, 26 000+ events, 30 000 tasks, 5 006 people, 1 200 calendars, 80 rooms; 20 s; the measured file size in the README | the same |
| Roles | 5 roles, 7 demo users (6 in `demo`, 1 in `demoMore`), 17 named permissions, per-record rules of section 2 | the same |
| Go tests | 90+ functions | 100+ functions, every route of `routes.go` hit, coverage of `server` 70 %+, `-short` under 20 s idle |
| elm-test | 45+ cases, including the 24 parity cases | the same |
| Browser | the three frozen files unchanged and green; C1-C16 (C9 and C10 in full on the Settings page; C8 with the facilities checks and without the auditor and user-administration checks; C15 with the events CSV and without a report CSV and the print part), J1-J17 with J13b, J19, K1, K2, DEMO (38 cases) | 40 cases (adds J18, J20); with extensions 45; each file under 4 minutes alone |
| Performance | section 6 budgets measured by `perf.mjs` at the full seed, in the README with the date | the same |
| Lint and format | klar-lint 0 errors, 0 unverified findings; elm-format and gofmt clean; check-text clean | the same |
| Documents | `SPEC.md`, `README.md` (run, test, deploy, demo users, guided tour, seed, edge cases, frozen contract, deviations from COMMON), `FINDINGS.md`, `GOOGLE-CALENDAR.md` unchanged in claims | the same |
| No Google credentials | every test uses the simulator; real OAuth stays documented as untested | the same |

Against COMMON 2.2 and 2.3. The commitment column holds 20 screens, below COMMON's 24: the
runs go to depth in the calendar itself, and the full core passes 24. The commitment has the
dashboard, the people directory and person page, and settings; what it lacks against COMMON
2.3 when all three droppable slices are dropped is the two reports, the audit screen (audit
rows are still written and shown in an event's trail), user administration, room
administration and the print document. At the full core: five
`ServerList` screens (events, people, users, audit, rooms), saved views on events, bulk on
events, rooms and the inbox, server CSV on events, people, rooms, audit and both reports;
four detail pages (event, person, room, a calendar's page; **DEVIATION** from five: the
invitation and room-request details are `WorkQueue` panes, not routes); four forms (event,
room, working hours with repeating rows, settings); the multi-step form arrives only with E1
(**DEVIATION**: the core has no natural wizard); two reports; one print document.

## 12. Risks and cut lines

Most likely to go wrong for an unattended lane:

1. **N6a and N6c** touch every legacy handler. Guard: the statements to replace are listed
   by file and line, the 21 old tests and `TestFrozenLaunchContract` are the acceptance
   test, both are Opus slices, and N6c keeps the `state` type (a diff writer and a cache,
   not a rewrite of the handlers). If either ends `[~]`, the next run finishes it before
   anything that needs it. Until N6a is done the app stays as it is today plus TimeGrid:
   still a coherent product at small scale.
2. **Frozen contract breaks silently** (an id renamed in a split, a text reworded in
   translation, a cookie attribute, a seventh `demo` entry, a blocked inline script).
   Guard: section 0.1 is complete against the four test files, `TestFrozenLaunchContract`
   runs in every `go test`, F slices run the two cheap frozen files.
3. **Frozen browser files hang under load** (TB1 is open). Guard: only F slices run them,
   once, alone, with `timeout 420`; the rest is the orchestrator's; a second failure
   without a change in the area is reported, not chased.
4. **N1** in a 3 400-line module. Guard: Opus; the swap is confined to the calendar view,
   the grid messages and the zone; the splits come after.
5. **Go and Elm recurrence drift.** Guard: `Klar.Recurrence` is the authority, the Elm test
   is written first, the 24 cases are listed; an unsupported rule is read-only, not guessed.
6. **Time zones.** Guard: wall clock plus zone on writes (Go converts), zone eras from Go,
   `ZoneTest`, J8 at a fixed `--clock`, the New York person in the small seed; never
   `Time.here`.
7. **Seed time, size and staleness.** Guard: prepared statements in one transaction,
   metadata gates per part, the measured numbers in N7b's report, the demo-week rule and
   `TestDemoScriptFixtures` on a Sunday and in Christmas week; cut single meetings first
   (24 000 -> 12 000).
8. **One connection.** Guard: the wrapper rule and `TestReadDuringOpenWriteDoesNotHang`; a
   report endpoint over its budget blocks polling, so budgets are tested in N22.
9. **Migration order.** Guard: "position at commit time", `DEFAULT` on every column, no
   positional insert, `TestMigrationsFromLegacyDatabase` in every `go test`.

Cut order when time runs out (first cut first; what remains is a whole product at each
step): extensions E7 to E1; the calendars page (N19b's inner cut); N11b's bulk deactivate
and the room detail heat map; the meeting-load report's table columns beyond people,
meetings and hours; saved views beyond the four built-in ones; the search page's Rooms
group; N11b (rooms stay seeded data with picker, board and queue); N18b (demo step 8 then
ends on the dashboard); N13b's bulk cancel, then N13b. The cut stops there: N18a, N13a and
N19b are never cut as slices (N19b may lose its calendars page, N13a nothing). Inside the
spine, if a spine slice runs short: the "View"
menu, reminders (with the field removed), reply to a single occurrence, "approve in another
room", Undo after quick create, the 14-day strip of Find a time.

Never cut: the frozen contract; the TimeGrid swap; events in SQL with the occurrence index;
the no-double-booking rule for every writer; series scopes; availability before the save;
the inbox `WorkQueue` with the day context; the rooms board drag; server-side permission
checks and the single masking function; the dashboard (N18a); the people directory and
person page (N13a); settings and organisation (N19b); both languages (N20); the demo
fixtures; the browser file growing with every slice; the final measured README (N23).

## Discovered

(Lanes add proposed slices and gaps here.)

- 26 Dec 2026, second closing test: "More options" carries everything of the quick dialog (`Event/Carried.elm`), the event editor has
  calendar and colour, an event's own colour is drawn on the grid, and the guests of the dialog are found and shown by name.


## 13. Library shortfalls (owner, 14 Dec)

Where a Klar component does not reach what this plan asks for (a missing feature, a bug, an
awkward API, a doc that misleads), the library is to be improved; the fallback named in this
plan is a way to keep the slice moving, not the end state. Follow COMMON.md 3.3 "Library
shortfalls": mark the workaround `-- KLAR GAP: <what>`, write it in FINDINGS.md and the report,
and replace it when the library change arrives. This holds for gaps this plan did not foresee
too. The closing slice lists every `KLAR GAP` still in the app and why.
