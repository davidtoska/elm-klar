# Northstar: company workspace and calendar

An Elm calendar with a Go HTTP server and SQLite persistence. It supports day,
week, month and agenda views, shared calendars, invitations, recurrence and
ICS/Google-calendar import. The app uses public Klar modules; calendar-specific
behavior stays here, outside the library.

Sending: `src/Transport.elm` is the only module that knows `elm/http` (and the prefix the app is mounted under);
`Klar.Api` makes the requests and reads every answer to a `Remote.Problem`. `src/Api.elm` has what is the calendar's own:
the requests of the Google-shaped routes, whose errors `fromGoogle` turns into the usual form, and three ways to
write. `Api.write` is for what adds something or carries a version: pressed again after a lost answer it has the same
`Idempotency-Key`. `Api.writeAnew` is for a press that says how things shall be (preferences, saved views, read, an
answer to an invitation, a calendar on or off the list): it has a new key each time, and the handler looks first, so the
second one is not logged (`Ctx.unchanged`). `Klar.Api.newKeys` gives a dialog keys of its own each time it opens.
Every answer to a write is a `KlarApi.Reply`; `KlarApi.settle` gives the result and the keys to keep.

Who an answer is for: `Main.update` marks every command with the sign-in it was sent in (`App.Mark`). An answer that
another person asked for is dropped, a late 401 does not end the session that began after it, and `Session.forget`
empties the pages, also when another person signs in after a session that ended. The same person finds the page and the
draft as they were.

The **Company workspace** at `#/workplace` extends the calendar into a large
dummy company: 5,006 employees, 30,000 tasks, twelve projects and eight departments,
with SQL search, filters, sorting, pages, project counts, role editing, comments,
checklists, assignment and reassignment, two-stage approvals and an audit trail.
Managers can schedule a task deadline and invite its assignee using the existing
calendar/RSVP flow. Eight department calendars contain 2,400 additional meetings.
Reassigning scheduled work moves its invitation to the new assignee, atomically,
when the manager has calendar write access. [FINDINGS.md](FINDINGS.md) records
the experience of building against Klar's public documentation, proposed
improvements and measured limits.

## Run

Install the repository's npm tools and Go 1.26+ on PATH. `KLAR_GO` can instead
point to a Go executable. From the repository root:

```sh
npm install
npm run calendar -- --demo
```

Open `http://localhost:8080`. Without `--demo`, register the first account: it is the administrator from the start. A new company has no sites, and rooms and new people
need one, so open Organisation and press New site first.
Demo mode offers seven one-click sign-ins. The demo password is read from `CALENDAR_DEMO_PASSWORD`; when it is unset the local-demo-only fallback `calendar123` is used (never logged). Set the variable before the first `--demo` start, because the accounts are seeded once:

| Persona | Organization permission | Useful scenario |
| --- | --- | --- |
| Ada Lovelace | Administrator | Assign work, manage roles, final approval |
| Bob Hansen | Operations manager | Assign, schedule and first-stage approval |
| Cleo Berg | Employee | Complete assigned checklists, comment, submit, RSVP |
| Dana Solberg | Second manager | Independent approval of another manager's work |
| Evan Lund | Auditor | Read the company register and audit trail. No writes: no answers, calendars, imports or connections either; only the own settings and notifications |
| Frida Nilsen | Second employee | Assignment, reassignment and invitation isolation; keeps Dana's calendar as her delegate |
| Gro Aasen | Facilities | Approve and decline room requests, change rooms, sign in a display at a door |

Organization permissions are independent of calendar owner/writer/reader roles.
The other 4,999 employees are searchable directory records, not sign-in accounts.
On the first workplace migration, demo mode adds its three extra personas and
seeds the work tables once. Existing calendar data is preserved. Restarting never
replaces or duplicates work data. Without `--demo`, the work tables start empty;
the first company account becomes administrator and later accounts are employees.

To try the whole flow: sign in as Ada, open Company workspace, assign a task to
Cleo, then schedule its deadline into a writable calendar. Sign out and use Cleo
to complete both checklist items, add a comment, request approval and reply to the
invitation. Bob approves operations; Ada approves leadership. Rejection needs a
comment and the assignee can reopen and resubmit. Use Employees to edit roles,
Projects for aggregated workloads and Audit trail for the latest fifty changes.

For the library website, `npm start` builds both app clients and starts their Go
servers. Calendar is available behind `/calendar-app/`. Open it from Applications
or the Calendar component's **Open full calendar** link.
Node handles repository tooling and the showcase proxy only, not the calendar API.

The standalone app also runs without Node once Elm is compiled:

```sh
cd apps/calendar
go run ./server --demo
```

To deploy, run `npm run build` and then `go build -o northstar.exe ./server`: the page is built into the server
(`public.go`), so that one file and a database (`--db`) are the whole app, from any directory. After a new
Elm build, build the server again, or give `--assets .` while developing.

| Setting | Default |
| --- | --- |
| `--port` / `PORT` | `8080`, on loopback |
| `--addr` | Overrides host/port; `127.0.0.1:0` chooses a free port |
| `--db` / `CALENDAR_DB` | `data/calendar.sqlite` |
| Showcase database | `data/showcase.sqlite`, independent of standalone data |
| `--assets` | Serve `index.html`, `main.js`, `boot.js` and `print.css` from this directory. Without it the server serves the files built into it, so one file is the whole app |
| `--prefix` | Empty; the showcase uses `/calendar-app` and scoped cookies |
| `--google-client-id` / `GOOGLE_CLIENT_ID` | Empty; Google OAuth client identifier (private server) |
| `--import-json` / `CALENDAR_DATA` | Legacy JSON to import into an uninitialized database |
| `--clock` | Demo and tests only (ignored without `--demo`): start the server clock at an RFC 3339 instant or a date (`2026-12-14` is 00:00 in Europe/Oslo). Use a fresh `--db`: a database seeded under one clock is not adjusted when opened under an earlier one |
| `--seed-size` | Demo seed size `small`, `standard` (default; the frozen tests) or `full`. `small`: 60 directory people, 400 tasks, 3 sites, 10 rooms, 24 people with calendars, horizon 6 months back and 7 ahead, about 1 500 occurrences. Company part (N7a): sites, rooms named after mountains and islands, columns of every directory person (site, zone, title, manager, team, working hours), 100 teams at `full`, four holiday calendars (`holidays-no/-se/-gb/-us`, kind `holiday`), weekday stand-ups, team meetings, sprint reviews, department meetings and one-to-ones as series with holiday EXDATEs, rooms never double-booked. Name "Solvarden Group AS" in `metadata.company-name`; Gro Aasen (`employee5000@example.test`, facilities) is in `config.json` `demoMore`. Ids come from a PCG (20260101, 7): the same clock gives the same events. Gated by `company-v1` and `meetings-v1`, so an older database is topped up at start |

Two lines are printed when the server is ready: `Calendar on http://<addr><prefix>/`
and `Northstar ready at http://<addr>`. `GET api/health` answers `{"status":"ok","app":"northstar","schema":1}`;
`GET api/zones` and `GET api/zones/<name>` serve the time-zone list and the offset eras
(2015-2040) the client builds `Time.customZone` from.

## Guided tour

Five minutes, at the full size and with the simulated colleagues:

```sh
npm run build
go run ./server --demo --seed-size full --simulate --db tour.sqlite
```

The first start seeds the company, which takes from 20 seconds to over a minute; the next one takes under a second. On a Saturday, a
Sunday or in a holiday week the named meetings stand in the next normal week. "Switch demo user" is in the
account menu. `scripts/browser-demo.test.mjs` walks steps 1 to 8 with a real browser at this size.

1. Sign in as Bob Hansen. The week has his meetings, the red line of the clock and the stand-up at 09:00; the
   header says "Live", and within a minute the bell counts a new invitation. Where five meetings
   overlap, the other teams' go behind "+2" and his own stay in sight.
2. Press `c`, type "Supplier review", Enter. Drag it to Thursday 13:00; the message offers Undo. Undo, and drag it again.
3. Drag Tuesday's stand-up to 09:30. The dialog says that 9 guests will be asked to reply again and asks which
   events: choose "This event". Next week's stand-up has not moved.
4. Click "Supplier review", "Open the event page", Edit. Add Cleo, Frida and Maya Okafor as guests: Maya reads
   "Outside working hours", with her time in New York. "Find a time" shows everybody side by side; turn on
   "Needs a room", choose a suggestion (a room at Bob's own site comes first), Done, Save.
5. Open Rooms on the day of the meeting. Drag it onto a time and room that is taken: it goes back, and the
   message says which room is booked and when.
6. Switch to Cleo, open Invitations and "Supplier review": her own day is beside it. Write a note and press `m`
   (outside the field). Switch to Bob: the page of the meeting has the note and one "maybe".
7. Switch to Gro Aasen, open Room requests and choose one of the two for Tjøme on Monday afternoon. Press `a`: the other one,
   which overlaps, is declined and its organiser is told.
8. Switch to Bob. Ctrl+K, "room utilisation", Enter; Ctrl+K, "norsk"; Ctrl+K, "mørk".
9. As Bob, open Booking pages and "30 min intro", and open its link in another window: pick a time as a guest. It is in Bob's week.

## How the server keeps data

From `apps/calendar`: `npm run build`, `npm test` (Go, short mode), `npm run test:elm`, `npm run test:browser`, `npm start` (demo on port 8080).
What the app is to do is in [SPEC.md](SPEC.md).

`index.html` loads `main.js` and then `boot.js` (no inline script) under a Content-Security-Policy. The language, the mode and the
density are kept on the server and in `localStorage` (`northstar.preferences`). `boot.js` also writes the language of the page to the cookie
`northstar_language`: somebody who has not chosen a language, and a visitor, reads the page in the last one used in that browser, and the
server answers in the same (`langOf`: the person's own choice, the page, the browser). The sign-in is throttled: 429 after five wrong
passwords a minute.

Events are rows: every route reads and writes them through `server/events_repo.go`, and a request for the list of calendars reads no
row of `events` (`TestLegacyRequestDoesNotLoadEvents`). `event_attendees`, `occurrences` and `occurrence_responses` stand beside
them; the dates of a series are kept from 24 months back to 18 ahead. Migrations run before the seed, which writes through `putEvent`.

The older routes still read users, calendars and preferences as one aggregate (`server/state.go`). A write changes only the rows it
touched. `metadata.state_version` changes with every row change (triggers), so a process reuses its copy until some process writes.
Sessions are rows looked up by the hash of their token.

### The frozen contract

The three browser files `scripts/calendar-browser.test.mjs`, `workplace-browser.test.mjs` and
`connections-browser.test.mjs` and `scripts/calendar-integration.test.mjs` (repository root) rely on
the items below, so no slice changes them; `TestFrozenLaunchContract` and
`TestLegacyRoutesStillAnswer` assert the HTTP ones in seconds.

- Launch flags `--addr --assets --db --prefix --import-json --google-client-id --demo`; stdout
  `Calendar on http://<addr><prefix>/`; `index.html` and `main.js` in the `--assets` directory;
  every request URL in Elm is relative (the app also runs under `/calendar-app/`).
- A restart on a migrated database keeps sessions valid.
- Cookie `calendar_session`: `Path=<prefix>/` (standalone `Path=/`), `HttpOnly`; sign-out sends
  `Path=<prefix>/; Max-Age=0`.
- `config.json` `demo` has exactly six entries; `employee0001@example.test` cannot sign in or
  register.
- Default `--demo` seed: six sign-in buttons `Name (email)`; `api/workplace` gives 5 006 employees,
  30 000 tasks, 25 per page; "Engineering" has more than 500 employees.
- Element ids and English texts the browser files click (plan section 0.1), the focus and Escape
  behaviour of `#create-event`, and no console error except the 401 of `auth/me`.

### Seed sizes and tests (N7a)

`--seed-size small|standard|full` (see the flag table). Migrations 8 `company` (sites, resources) and
9 `employee columns` run before the seed; `GET api/sites` lists the sites. Go tests use the `small`
seed (`host`); the small demo database is seeded once per test binary and copied into each new
host file (`copySmallSeed`), so `go test ./server -short` takes about 37 s (N7b: 65-75 s before the copy). The
standard size is seeded once, by `TestStandardSeedKeepsWorkplaceNumbers` (skipped with `-short`):
first start 3.8 s, 5 006 people, 30 000 tasks, six entries in `demo`, Gro Aasen in `demoMore`.
`TestSmallSeedBudget`: company and series of the small seed in 35 ms, 1 521 occurrences.

### Meetings, replies, edge cases and demo fixtures (N7b)

Steps `meetings-v2` (single meetings, out-of-office days, moved and cancelled occurrences, audit
rows), `edge-v1` and `demo-v1` run after the series, each gated by its `metadata` key, in `seed_singles.go`,
`seed_edge.go` and `seed_demo.go`. Single meetings (small 120, standard 2 900, full 12 000) have titles per
department, lengths 15/25/30/50/60, starts clustered at 09:00, 10:00 and 13:00, nothing 11:00-11:30,
light Friday afternoons, no meetings on the organiser's public holidays, thin weeks 28-30 and the Christmas
weeks. Future meetings carry the reply shares 70 % accepted, 8 % declined, 7 % maybe, 15 % unanswered.
Per size: exceptions (a moved and a cancelled occurrence for half as many series), out-of-office days,
audit rows (200 / 1 000 / 20 000).

Edge cases (tag `seedTag` = `edge:<name>` in the event's private extended properties): `longTitle` (120
characters), `blaamann` (the room "Blåmann" booked), `apostrophe` ("O'Brien's onboarding"), `formula` (a title
starting with `=`), `bare` (every optional field empty), `deactivated` (an inactive employee organising a
future meeting), `allHands` (240 attendees), `midnight` (23:30-00:30), `offsite` (three-day all-day event),
`byweekno` (imported series with the unsupported `BYWEEKNO` rule). From N7a: a stand-up across both clock
changes, "Month-end close" (monthly on the 31st) and "Leap-day review" (yearly on 29 February). The
unanswered invitation starting today is Cleo's (below).

Demo week: the week of today; on a Saturday, a Sunday or in a thinned week the next normal week
(`demoWeek` in `api/session`; 19 Dec 2026 gives 4 Jan 2027). Each of the seven personas (the six
sign-ins and Maya Okafor, New York, working hours 09:00-17:00 local) has 18-25 events that week, 2 double
bookings, 3 unanswered invitations (Cleo's first starts today), a moved occurrence of the weekly sync and a
colleague out of office (tags `demo:*:<email>`). Bob has an "Operations stand-up" on weekdays 09:00 (60 occurrences, see FINDINGS J8) with
9 guests. "Galdhøpiggen" is booked Wednesday 10:00-11:00 and free 15:00-15:45; 12 pending room requests
(an attendee row with `needsAction` on an approval room; 3 older than two working days, 2 overlapping
on the first approval room) and 6 declined ones. Tests: `TestSeedEdgeCasesExist`, `TestDemoScriptFixtures`
(Wed 16 Dec, Sun 20 Dec, Wed 23 Dec 2026), `TestSeedReplySharesAndLunch`; `KLAR_SEED_FULL=1 go test
./server -run TestSeedFullOnce -v` measures `full` once and lists the largest tables and indexes.

Seed speed (N7b): a new demo database is seeded with a 256 MB page cache, the journal in memory and no fsync
(`startBulkSeed`; WAL and the old settings come back at the end, so a seed that stops half way leaves a
database to delete). `putEvent` writes the record and its columns in one statement and reuses the prepared
statements of its transaction (`txStmt`); occurrences go in 64 rows per INSERT; zones are loaded once.
The indexes `occurrences_calendar_start`, `occurrences_start`, `occurrences_calendar_end` and
`event_attendees_response` are dropped before a fresh seed and built after it (startup recreates a missing
one). At `full` a last `VACUUM` moves the file to 16 KB pages. Measured with `GOMAXPROCS=3`, other lanes
running, 16 Dec 2026: before 88.2 s and 154.6 MB; after 18.7 s and 139.1 MB (214 165 occurrences, 19 064
events, 70 778 attendee rows, 20 000 audit rows). Every table and index is 96-100 % full, so the rest is
data: events 24.2 MB, tasks 21.3 MB, occurrences with their four indexes 50.8 MB, attendees with their
three 22.2 MB. Reaching the plan's 130 MB takes fewer rows, not tighter packing.

### How a list page is built (N8b, the pattern for lists)

`#/events` is the first `ServerList` page; copy it for people, rooms, users and the audit trail. Server: `events_api.go` answers `GET api/events` in the list contract (`items`, `total`, `page`, `pageSize`; `q`, `sort` of `start|title|calendar|organizer`, `dir`, the filters `response`, `calendar`, `hasRoom`, `repeats`, `organizer` (`me` or an address), `conflict` and `period` of `upcoming|today|week|month|past`, or `from` and `to`; a bad value is a 422 that names the parameter). The rows are the masked occurrences of `occurrencesFor`, so the inclusion rule and R10 are the calendar's own and a search never finds a private title; `GET api/events/export.csv` runs the same filters on all matching rows, needs `export.csv` and guards a cell that starts with `=`, `+`, `-`, `@`. Client: `Page/Events.elm` holds the whole list in one `ServerList.State String Row`. The functions to copy: `follow` (the one place that turns a `ServerList.Step` into the request, the address and the stored views), `enter` and `addressChanged` (the page opened, or its address changed; only `enter` may ask again, or the list loops through its own `replaceUrl`), `fieldsOf` (the filters: the same fields draw the filter bar and `Api.Events.parameters` reads the rule back with `Rule.valuesOf`), `builtinViews` (four locked saved views; the person's own are stored whole through `api/saved-views/events`; nothing is sent before they are read, and a refused save is read back) and `tableAttributes` (aria label, search, the sortable columns, empty and no-match states, `Table.onRetry`). `Api/Events.elm` is the one place that maps the list's request to an address (`Api.listUrl`) and the answer to rows. The CSV is fetched when the person asks and offered as a `Link.download`.

### How a detail page is built (N8c, the pattern for detail pages)

`#/event/<calendar>/<event>?at=<startMs>` is the first detail page; copy it for rooms, people and bookings. Server: `event_detail.go` answers `GET api/events/<cal>/<id>[?at=]` with `{occurrence, description, recurrence, seriesStart, series, visibility, version, when, tally, attendees, rooms, trail}`. The occurrence is `viewOccurrence`, so a private event is its time and "Private" with empty lists; a calendar the person has no role on, an event that is not there and an `at` that is no occurrence of it are the same 404; an attendee reads an event of a calendar they have no role on (`role: attendee`). Each guest has the reply of that occurrence (a row of `occurrence_responses` wins over the series reply), the note, the zone of the person and `local`: the times of day at their own place and how many days that is from the event's date. One changed date of a series has no rule of its own: `series` is `{recurrence, start}` of its series, for a viewer who may read that series, and the page says "One changed date of a series" with the rule in words. Client: `Page/Event.elm` has one `Remote Detail`, the `Tabs` and `VirtualList` states and a `Target`. The functions to copy: `enter` (the page opened on an address; the answer of an earlier address is dropped by comparing the `Target`), `view` (a `Failed` with the kind `notFound` is `Page.Status.notFound`, anything else keeps the page header and lets `RemoteView` show the failure with its retry; the header, with the one `h1`, is outside `RemoteView`), `body` (a masked occurrence draws no tabs), `guestsView` (the plain list below 50 guests and `VirtualList` from there, the same row for both) and `historyPanel` (`AuditLog` with a `Diff.fields` for each change). `Route.EventDetail` writes and reads the address (`Url.percentEncode`, `?at=`), `Route.navPage` says which entry of the navigation stays marked, and `Main.enterRoute` / `missingPermission` are where a page that asks the server for its own data is started and gated. A link to the page is made with `Occurrence.pageAddress` (from an occurrence) or `Route.href (Route.EventDetail ...)`; a link in a modal or a menu goes through `Out`'s `Go`, so the modal closes first.

### How a queue page is built (N15a, the pattern for inboxes)

`#/invitations` is the first `WorkQueue` page; copy it for room requests. Server: `replies.go` (one row per thing to decide, with everything its pane shows, and one write that takes many, all or nothing). Client: `Page/Inbox.elm` (`follow` loads the context when another row is open, `send` allows one write at a time, `replied` marks the row and opens the next unanswered, `shortcuts` gives the page's keys to the shell through `App.pageShortcuts`). `Page/Event/Reply.elm` is the same reply on the event page, with the question "this event or all" for a series.

### Rooms and the facilities role (N12)

Gro Aasen (`employee5000@example.test`, facilities) is the seventh demo sign-in (`demoMore` in `config.json`). She sees "Room requests" in the navigation; the seed gives her twelve, three of them older than two working days, and two for the same room on Monday overlap (Tjøme at the full size). Everybody has "Rooms". `scripts/browser-board.test.mjs` covers J14, J15 and the facilities part of C8.

### Availability in the editor (N14a)

`Page/EventEdit/Availability.elm` follows the guest field: the editor calls `sync` after every message, and a changed question (people, time, zone) is asked once; an answer to an older question is dropped. It only informs, so a save is never refused because somebody is busy. The ranking is pure Go in `server/schedule.go`. Try it as Ada: a new event at 10:00 with Maya Okafor (New York) reads "Outside working hours, 04:00 – 05:00 in New York"; at 15:00 she is free. `scripts/browser-availability.test.mjs`.

### Out of office and reminders (N15b)

"Out of office…" in the account menu opens `src/Away.elm`: the days already set and a form for new ones. `server/out_of_office.go` stores them as an all-day event of the kind `outOfOffice` in the own calendar, declines the invitations they cover (`declineCovered`) and answers later ones (`declineAway`, called by `guestWarnings` in every write of an event). Days run on the person's own clock. A guest who says yes in spite of the days away stays with yes.

`server/reminders.go` runs once a minute beside the web server, with and without demo data, on the server clock. The time is the event's own `reminderMinutes`, else the person's setting, else ten minutes. `src/Notices.elm` asks for unread reminders with every reading of the clock and shows each as a toast that stays; Open goes to the meeting and marks it read.

### Live: the ticker, the changes and the bell (N15c)

With `--simulate` (`npm start` passes it; `--simulate=false` stops it) one thing happens every 20 seconds (`--simulate-interval`): somebody answers, invites a demo person, moves a meeting, books a room, asks for an approval room or sets days away. `server/ticker.go` runs the handlers a person uses, in one transaction, so every rule holds; the audit log names System. The meetings of the demo script and anything a person changed in the last ten minutes are left alone.

`src/Notices.elm` asks `api/changes` every ten seconds while the tab is shown. When events changed, `Main.followChanges` lets the calendar, the rooms board or the room requests read again without dimming, and the invitations with their number; a move in progress is not touched. "Live" in the top bar pauses it. A notification of a shared calendar (`shareId`) opens the invitations page with the focus on that calendar (`Connections.showShare`), and an answer keeps the focus there. The bell shows the notifications in the reader's language, from their code and data (`Copy/Notice.elm`). `scripts/browser-live.test.mjs` holds C16.

### People and working hours (N13a)

`server/people_list.go` has the directory, its CSV, one person and the change of the own working hours. In the client `Page/People/List.elm` follows `Page/Events.elm`, and `Page/People/Detail.elm` holds the page with `Hours.elm` for the form. The keys of that form are English words in both languages; the labels come from `Spec.label`. `Api/Csv.elm` is the CSV of any list. A file says what the page says, not the codes behind it: `server/file_words.go` has the words of rooms, replies and the audit log in both languages, and its test compares them with `src/Copy`.

### The dashboard (N18a)

`server/dashboard.go` has one small read per tile and `src/Page/Dashboard.elm` one `Remote` per tile, so a tile that fails is alone in it. To add one: a handler in the table at the top of the Go file, a decoder in `Api/Dashboard.elm`, a `Tile`, and its place in `ownTiles`, `teamTiles` or `roomTiles`. `scripts/browser-dashboard.test.mjs` holds the roles, the failure and the links.

### Keys, palette and search (N19a)

Ctrl+K opens the palette (`src/Palette.elm`: pages, actions, "Go to date", "Go to week 51", the calendar's views, language, mode, density, demo users, and hits from the server), `/` the search page, `?` the list of keys. `src/Keys.elm` is the one list of shortcuts: those for every page, those of the page, and those of the event dialog (`e`, Delete, `y` `m` `n`). `g` and a letter go to a page; the letters stand beside the pages in `src/Navigation.elm`. Another demo user is chosen in the user menu and keeps the page. `scripts/browser-keys.test.mjs` holds C11 and K1.

### Find a time (N14b)

"Find a time" under the guest field opens `#/event/new/find` or `#/event/<cal>/<id>/edit/find`. The form keeps the time; `Page/EventEdit/FindTime.elm` reads it as a `Need` and answers with a `Choice`, and `Event/Proposal.elm` has the arithmetic (`tests/ProposalTest.elm`). Try it as Ada: invite Maya Okafor to a meeting at 10:00 (red in her column), drag it to 15:00 (green), turn on "Needs a room" and press a suggestion. `scripts/browser-find.test.mjs` holds J12.

### Team day and "Show a colleague" (E4)

`#/team` (`g` then `t`) is one day with a column for each person, eight at a time. Without people in the address it is the reader's own team; a person without a team gets the people nearest to them (who reports to them, their manager, who has the same manager; those who use the calendar themselves first). `server/team_api.go` answers `GET api/team-day` and masks as `api/freebusy` does: an hour carries its meeting only when the reader may read it. `src/Page/Team.elm` moves a meeting through the same `Move` as the calendar (the questions about a series and its guests, the undo); a meeting is not dragged to another person's column, because who is in a meeting is changed in its editor. A press on a free hour opens the editor with that person invited. "Show a colleague" in the calendar's sidebar is `src/Page/Calendar/Colleague.elm`: the hours of one person from `api/freebusy?overlay=1`, drawn locked, read again whenever the period or the events are. Try it as Ada: `#/team/2026-12-16`, drag "Dock schedule". `scripts/browser-team.test.mjs` holds X5.

### Booking pages (E1, E2)

`#/booking-pages` (`g` then `x`) has the pages where people without an account book a time. `server/booking_slots.go` is the one place that says which times are free; the public read, the booking and the move all ask it, the last two inside their transaction, so two visitors never get the same time. `src/Page/Book.elm` and `src/Page/BookManage.elm` are drawn before the session is looked at (`AppView.elm`) and share `Page/Book/Picker.elm`; `src/Slots.elm` puts the times on the visitor's clock (`tests/SlotTest.elm`). The ticker lets a visitor book now and then. Try it: `#/book/bob-intro` in a private window, then Bob's `#/booking-pages`. Bob's "Supplier review" is closed and has a room; Dana has office hours. No mail is sent: the receipt shows the link that a mail would carry. `scripts/browser-booking.test.mjs` holds X1, X2 and X3.

### The display at the door (E3)

`#/display/<room>` ("Door display" on a room's page) is for a screen beside the door. `src/Door.elm` says what it shows at a moment (`tests/DoorTest.elm`), `src/Page/Rooms/Display.elm` draws it; it reads again when others changed an event and every minute. The buttons need `room.decide`: sign the screen in as Ada or Gro. `server/doors.go` has the routes, the release after ten minutes (`watchDoors`, called by the ticker) and the seed (one in seventeen past single bookings was released). `scripts/browser-door.test.mjs` holds X4.

### Delegates (E5)

Settings has "Delegates": a person names a colleague who keeps their calendar. The delegate gets the ordinary writer role on it, sees private events too, and on the invitations page chooses whose invitations to answer. `server/delegates.go` holds the routes and the one question everything asks (`ownerActedFor`); `Ctx.person` is whom a request is about and `Ctx.by` how others hear who did it: "Cleo Berg for Bob Hansen" in notifications, in an event's history and in the audit log. Two people may keep each other's calendar, so ending it names the side (`?side=own|others`), and the page asks first. Try it: Frida keeps Dana's calendar in the demo. `scripts/browser-delegates.test.mjs` has the cases.

### The calendar as an address (E6)

The page of an own calendar has "Subscribe from other programs": an address for each program, with titles or with busy times only. `server/feeds.go` holds it. The address is shown once and stored as a hash, a private event is only "Private" in it, and it answers 404 when it is taken away, when its maker no longer owns the calendar or is deactivated. Dates come from the stored occurrences, each its own event in UTC, so no program has to work out a rule. Try it: make one, then open it with `curl`. An outside service cannot reach `localhost`; Outlook or Google needs the app on a public host. `scripts/browser-feeds.test.mjs` has the cases.

### Settings, organisation and calendars (N19b)

`src/Page/Settings.elm` keeps the choices of a person on the server; `Main` reads them with the session (`Api/Settings.elm`) and gives the zone, the first day, the length of a new event and the working hours to the pages through `Context` and `Page.Calendar.adopt`. `server/org_api.go` has the organisation, `server/sites_write.go` a new site and a change of one, `server/calendars_api.go` the list of calendars. Try it as Ada: turn on speedy meetings under Organisation, and a new event of anybody is 25 minutes. `scripts/browser-settings.test.mjs` holds C9 and C10 in full.

### Audit log, users and roles (N13b)

`server/audit_api.go` reads the log, `server/people_admin.go` and `server/offboard.go` change the directory, `server/events_cancel.go` cancels with a note. Try it as Ada: open Users and roles, search for Bob Hansen, choose Deactivate, and give his meetings to his manager; the audit log then has one row with the counts, and Bob is not let in. Evan (auditor) reads the same log and has no button that changes anything. `scripts/browser-admin.test.mjs` holds C8 and J18.

### Reports (N18b)

`server/reports.go` holds both reports, their files and the use of one room. `Page/Reports/Shell.elm` is what a report page shares (the period and one choice in the address, one request, the file); a new report gives it a name, a decoder and a body. `scripts/browser-reports.test.mjs` holds J20.

### Room administration and the door sign (N11b)

`server/rooms_admin.go` serves the rooms as records; `Page/Rooms/List.elm`, `Detail.elm`, `Edit.elm` and `Print.elm` are screens 20 to 23. Sign in as `employee5000@example.test` (facilities) to change rooms. The door sign is drawn without the shell; `print.css` hides its button on paper. `scripts/browser-roomadmin.test.mjs` holds C4, C6 and the print part of C15.

### How a form page is built (N9, the pattern for forms)

`#/event/new` and `#/event/<calendar>/<event>/edit` are the first form page; copy it for rooms, sites, people and booking pages. `Page/EventEdit.elm` holds one `Form.State ()`, the stored record as `base` (the common ancestor of a merge), `latest` (the server's version after a 409), a `ConflictResolver.State` and the `KlarApi.Keys` of its writes. The functions to copy: `form` (the `Spec` with a `serverKey` per server field name), `fill` (a stored record into a clean form), `toBody` (the form's values and the version it was loaded at), `update`'s `Save` (ignored while a save is in flight; `Api.write` gives the same key to the same request until it is answered, so a repeated one replays) and `Saved` (`Form.finish` with `KlarApi.submissionError`, so a 422 lands on its fields; a 409 fetches the stored version through `GET .../edit`, an alert above the form says so once and takes the focus, and `ConflictResolver` shows both; `Page/EventEdit/Merge.elm` has one list with every value a save sends, `Merged` takes theirs where it was chosen and makes the stored version the new base), and `editor` (the `h1` in `PageHeader` outside `RemoteView`, `Form.summary`, the fields, `Submission.view` with retry). `Api/EventEdit.elm` is the one place that knows the editor's JSON. `tests/EventEditTest.elm` runs `Check.roundTrip` over the form.

"More options" in the quick dialog opens this page with everything the dialog holds: `Event/Carried.elm` writes the query of `#/event/new` (`title`, `allDay`, `start`, `end`, `rrule`, `calendar`, `color`, one `guest` for each, `location`, `description`), and `Fields.prefill` and `enter` read it. A field added to the dialog is added in both; `tests/CarriedTest.elm` compares what the editor would save. What cannot be carried over (an end before its start, a guest who is no address) is told in the dialog, which stays open. `scripts/browser-quick.test.mjs` holds the same in a browser.

The editor also copies these: `LeaveGuard` in `Main` (`LinkClicked`, `GuardMsg`, `withEditor` sets the dirty flag after every editor message, the Back button goes through `LeaveGuard.onUrlChange` in the `ShellMsg` branch), a lost session (`Out.SessionLost`, the draft stays and the sign-in returns to the same address), the guest picker (`Form.multiSelect` with `MultiSelect.serverSearch`, `searchGuests`) and `RecurrencePicker` with `Form.outside` (`synced`).

### The event editor's API (N9)

`events_write.go` answers `POST api/events`, `PATCH` and `DELETE api/events/<cal>/<id>` and `GET api/events/<cal>/<id>/edit` in the editor's own shape (wall clock plus zone, inclusive all-day dates, guests with `team:`/`department:` groups); the record it stores stays Google-shaped, so the legacy routes and the quick dialog read the same events. Field errors are 422 with `fields` keyed by the body's names (the `serverKey`s the `Form.Spec` will use), a stale `version` is 409 `conflict` with `current` in the same shape the edit read gives (what `ConflictResolver` needs), and every write is idempotent through the route table. `people_api.go` answers `GET api/people?q=&groups=1` for the guest picker. Go tests: `events_test.go` (seven tests of the plan).

### Speed at the full size (N22)

`node scripts/perf.mjs` seeds the full company in a temporary folder, starts the server on it and asks each address seven times over HTTP; `--small` tries the script and `--no-fail` always ends with 0. Measured late on 24 December 2026, all within budget, on a development machine with little else to do (26 to 69 % of the processor in use, seeding included):

| Request | Median (slowest), ms | Budget, ms |
| --- | --- | --- |
| server start on an existing database (first start with seeding: 45.7 s) | 121 | 2000 |
| sign-in request | 107 | 1000 |
| events, page 1 (1131 rows) | 29 (33) | 100 |
| events, last page | 27 (33) | 250 |
| events, with q=plan | 25 (28) | 250 |
| people, page 1 (5006 rows) | 2 (2) | 100 |
| people, last page | 4 (5) | 250 |
| people, with q=an | 6 (6) | 250 |
| rooms, page 1 (80 rows) | 6 (6) | 100 |
| rooms, last page | 6 (7) | 250 |
| rooms, with q=oslo | 1 (2) | 250 |
| invitations, page 1 (6 rows) | 4 (5) | 100 |
| invitations, last page | 4 (5) | 250 |
| invitations, with q=plan | 3 (5) | 250 |
| room requests, page 1 (12 rows) | 7 (7) | 100 |
| room requests, last page | 7 (8) | 250 |
| room requests, with q=plan | 2 (3) | 250 |
| notifications, page 1 (0 rows) | 1 (1) | 100 |
| notifications, last page | 1 (1) | 250 |
| notifications, with q=plan | 1 (1) | 250 |
| audit log, page 1 (20000 rows) | 6 (9) | 100 |
| audit log, last page | 7 (7) | 250 |
| audit log, with q=ada | 25 (28) | 250 |
| calendar, a week of 40 calendars (11 of them listed) | 7 (9) | 100 |
| calendar, a month of them | 26 (42) | 200 |
| team day | 8 (10) | 150 |
| free/busy, 8 people for 14 days | 7 (8) | 150 |
| suggested times for 8 people | 4 (4) | 300 |
| rooms board, one day | 6 (6) | 100 |
| Google-shaped range, one week | 6 (14) | 150 |
| search "plan" | 26 (27) | 250 |
| meeting report, 366 days | 104 (113) | 500 |
| room report, 12 weeks | 142 (148) | 300 |
| workplace | 36 (48) | 300 |
| changes poll | 5 (6) | 100 |
| Google-shaped write | 30 (38) | 150 |
| write of a weekday series | 57 (191) | 150 |

The report on 366 days joins every meeting of a year. Run on the same database, its query varied by a factor of three with what else the machine did, so measure it on an idle machine before you judge it.

`server/perf_test.go` holds wider limits at the same size (`go test ./server -run 'TestListBudgets|TestOccurrenceRangeBudget|TestLegacyWriteBudget|TestDefaultListsUseIndexes'`, about a minute; skipped with `-short`). `TestDefaultListsUseIndexes` asks SQLite for the plan of the first page of every list and refuses one that reads a table of more than 1 000 rows without an index. Set `CALENDAR_PERF_DB=<file>` to seed once and use the file again while you work on a query.

Earlier that day, under load, the meeting report took 581 to 998 ms (budget 500) and the room report up to 422 ms (budget 300). The meeting
report counted the guests of every meeting the company has; it now counts only those of meetings that reach into the range, which
took that step from 158 to 45 ms (best of 15). The rest of the difference to the table is the machine. The room report
is unchanged: it is within budget on a calm machine and can go over it on a busy one.

### Against the bar

Numbers of COMMON 2.2, counted 24 December 2026 (N23):

| | Bar | Now | Counted with |
| --- | --- | --- | --- |
| Routed screens | 24+ | 28 core screens and 5 of the extensions (booking pages, public booking, manage a booking, room display, team day), in both languages | SPEC, section 4 |
| Application code, Elm + Go | 18 000+ | 45 500 Elm and 21 550 Go, and 7 600 lines of Go tests | `wc -l` over `src` and `server` |
| Seed | 50 000+ in the largest table | 214 165 dates of events, 70 778 attendees, 19 064 events, 30 000 tasks, 5 006 people, 80 rooms at the full size (16 Dec) | `KLAR_SEED_FULL=1 go test ./server -run TestSeedFullOnce -v` |
| Roles / permissions | 4+ / 12+ | 5 organisation roles, 17 permissions, each checked for allowed and refused roles | `server/permissions.go` |
| Demo users | 6+ | 7 (Gro is `demoMore` in `config.json`) | `config.json` |
| Go tests | 60+, coverage 70 % | 233 (26 Dec); coverage 84.6 % (24 Dec, all of them, without `-short`, 194 s) | `go test ./server -cover` |
| elm-test cases | 15+ | 181 | `npm run test:elm` |
| Browser cases | 22+ | 155 in 24 files, DEMO at the full size among them | `grep -h '^test(' scripts/browser*.test.mjs` |
| Performance | the budgets of the plan | all within budget in the table above, on a calm machine | `node scripts/perf.mjs` |
| Largest Elm module / Go file | 800 / 600 | `Page/Rooms/Board.elm` 794 / `events_scope.go` 597 | `wc -l` |
| klar-lint | 0 and 0 | 0 and 0, three markers verified by hand | `node scripts/klar-lint.mjs apps/calendar/src` |

Two numbers of the plan are not reached: 26 000 events (19 064, because series are one row each) and 90 000 attendee rows (70 778).

### Where it differs from the other apps

The frozen contract keeps these: passwords are scrypt, the cookie is `calendar_session` with `Path=<prefix>/`, signing in and out is
`/auth/*`, the page's files lie in the app's root, there are two ready lines, and the flags `--addr`, `--assets` and `--prefix` exist.
One password for all demo users comes from `CALENDAR_DEMO_PASSWORD`. And by choice:

- Times are Unix seconds in the database and milliseconds in the answers, not RFC 3339 text: a range over 200 000 dates is an integer range.
- One database connection; every route holds one transaction, also to read.
- No check of the `Origin` header: the website's proxy changes `Host` and forwards the page's `Origin`. `SameSite` cookies and the key every write needs remain.
- Three seed sizes; the full one takes longer (20 s on an idle machine) and is larger (139 MB) than the other apps' because of the task register.
- The meeting report over a whole year may take 500 ms, not 300.
- Undo writes the old values back (`undoOf`); an invitation and a room request are a pane of a queue, not a page of their own.
- Own sessions, permissions and migrations instead of klar-go: see FINDINGS, "K1".

## Existing data

On first start, the server imports an existing legacy JSON store when provided,
or looks for `server/data.json`, preferring the old root backup if it still exists.
The showcase similarly supplies its legacy `showcase-data.json`. Users, scrypt
password hashes, sessions, calendar and
event ids, sharing rules and preferences are retained. The JSON file is not
modified, and initialization is recorded transactionally so it is not reapplied
over newer SQLite changes. Invalid JSON stops startup instead of seeding over it.

The migration retains the original ignored JSON backups under the old
`calendar/server/` directory as well. Stop/restart any old showcase instances
before using the new app: already running Node servers still use their old JSON
store. To migrate a later backup, give its path with `--import-json` and choose a
new `--db` path. Do not delete an existing SQLite database to force an import.

SQLite has separate users, sessions, calendars, events and preferences tables.
The company register adds indexed `work_employees`, `work_tasks` and `work_audit`
tables. It queries these directly rather than loading the complete calendar store.
Event resources retain their JSON fields for import/export compatibility.
Each request reads and writes within one transaction; a failed commit returns an
error and leaves the previous persisted state intact. Data and build output are
ignored by Git.

## HTTP and calendar behavior

The existing Elm client uses ordinary HTTP calls. The server retains the app's
Google-Calendar-shaped `/calendar/v3` resource paths and JSON errors, plus `/auth`
for accounts and sessions, `/api/users`, `/config.json` and `/api/import/google`.
The implementation is a subset: series are returned without expansion/pagination;
Elm expands recurrence with Klar.Recurrence. Guest updates change only their own
RSVP, guest deletion declines an invitation, and free/busy access omits event text.

ICS imports update matching iCalUIDs instead of duplicating events. Whole-calendar
Google import converts changed/cancelled instances into exclusions on the series;
changed instances also become standalone events. Sharing uses owner, writer,
reader and freeBusyReader roles. Time zones use Go's bundled IANA database and
recognize common Windows zone names from calendar files.

**Connections and import** now supports ongoing server-side Google synchronization,
with a deterministic simulator, incremental cursors, polling, token refresh, deletion,
backoff and private read-only mirrors. Real OAuth access is enabled only in a private
instance without demo sign-ins. See [GOOGLE-CALENDAR.md](GOOGLE-CALENDAR.md) for the
simulator walkthrough, private launcher, tested behavior and pending real-account
acceptance checklist. Google consent has not yet been tested with a real account.

Sharing through calendar settings now creates a pending invitation. The recipient
accepts or declines under **Invitations**; acceptance grants access and notifies the
sender. Inbox updates are polled while the tab is visible. The Google-shaped ACL API
remains an immediate permission-management endpoint; the product's sharing workflow
uses the separate consent API.

Not included: email delivery, attachments, conferencing,
editing one occurrence independently. The day, work week, week and month are
`Klar.TimeGrid` (N1): click or drag on empty slots to create, drag or use the keyboard
(Space, arrows, Shift+arrows, Enter) to move or resize a single event you may write;
recurring events, guests' events and read-only calendars are locked.

## Verify

From the repository root:

```sh
npm run test:calendar-server
npm run calendar:test -- --workers 2
npm run test:workplace
npm run test:connections
npm run build:website
npm run build:apps
```

Go tests exercise accounts, permissions, guest replies, query/update/import
contracts, timezone transitions, SQLite rollback/reopening, concurrent writes and
legacy migration. The HTTP integration check launches real Go processes with
fresh temporary databases, mounted and standalone. Elm tests cover ICS, Google
JSON, recurrence, the zone eras and the mapping of occurrences to grid events. `npm run check` includes these
checks; production Google authorization is not exercised by the local test suite.

### Two languages (N20)

Every text of the client is a function of the locale in `src/Copy/`, and every message of the server is in `server/messages.go` or, for the older routes, `server/messages_legacy.go`. What is left outside `Copy` as text is not read by a person: the names of `Spec` fields (their label is `Spec.label`), the English keys of the Google colours (shown through `Copy.Calendars.colorName`), the English problems of `Ics.parse` (shown through `Copy.Calendar.fileProblem`), HTTP header names, decoder errors and search words of the palette. The event editor (`Page/EventEdit/Fields.elm`, `Rooms.elm`, `Scope.elm`, `EventEdit.elm`) keeps some texts as pairs of both languages beside the field. `scripts/browser-norsk.test.mjs` walks every page of the navigation in Norwegian and uses the workplace, the connections and the event dialogs.

### Small windows, dark pages and keys (N21)

`Page/Calendar/Narrow.elm` measures the window and holds the drawer; `Page/Calendar/State.elm` is what the calendar page holds. `scripts/browser-fit.test.mjs` opens 33 addresses dark and compact, checks the contrast of their texts, and runs `checkPage` at 1280, 640 (200 % zoom) and 390 pixels; then the calendar on a phone (C14), and J1, J9 and J13 in Norwegian on a dark page (K2). C11 and K1 are in `browser-keys.test.mjs`.
