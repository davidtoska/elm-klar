# Tracker

A project and issue tracker for a fictional software company, built with Elm, Klar, Go
and SQLite. It is the large demo application of the repository: workspaces with projects,
issues (type, workflow status, priority, estimate, assignee, labels, parent epic), sprints,
a Kanban board, a roadmap, comments, an activity history, saved views and an audit log.

It was built in slices. See [SPEC.md](SPEC.md) for the target and
[FINDINGS.md](FINDINGS.md) for the friction met while using Klar.

## What exists now

- **Go server** (`server/`): sign-in with sessions and five roles, migrations, a
  deterministic seed of 30 000 issues relative to today, JSON API with server-side paging, sorting and
  filtering, bulk update, comments, history, sprints (start and close), projects,
  workflow, labels, saved views, dashboard numbers, board, roadmap, search, audit log.
  Every write needs an `Idempotency-Key` and writes an audit row. Go handler tests cover it.
- **Elm client** (`src/`, pages in `src/Page/`): sign-in, application shell with navigation,
  all issues (S11: `Klar.ServerList` with filter bar, quick pills, totals line, search, sort
  (Updated, newest first, by default), paging, the query in the address, row actions, bulk edit
  of ticked rows or all matching with preview, Undo, label fields and bulk delete),
  issue detail (S12: every field saves at once through `PATCH` with merge and Undo: title, due date,
  status (machine and control), priority, assignee, estimate, sprint, epic and labels, each with the
  inline "not saved" and Retry and disabled with the permission named; description editor with the
  conflict view and diff, history on `Timeline`, watch, keys `s a p e w m u [ ] Ctrl+Z`, breadcrumbs;
  an edited description asks "Leave without saving?" through `LeaveGuard` wired in `Main`; Markdown
  comments are still S2b's box until S13), create and edit issue (declared
  Klar form, server errors on the fields, version conflict, Idempotency-Key), projects (list,
  detail, create, edit), sprints (list, plan with add and remove of issues, start, close,
  create, edit), settings (language, light/dark/system, density, kept with
  `Settings.encodePreferences`), English and Norwegian.

- **Second round of the closing test (26 Dec 2026)**: a form that comes back after a lost session keeps what it was opened on. The issue form carries its version and its first values (`IssueForm/Spec.elm`, `Base`), so a save over somebody else's change opens the conflict view; the profile carries its version. The project settings send `base`: a field only the other person changed stays as they left it, and a field both changed is a choice before anything is written (`server/project_merge.go`). Members are sent as `add` and `remove`. A release form that comes second takes over the fields one has not touched and names those both have changed. After a write that did not go through the keyboard is in the comment, on the triage button or on the card's move button. The label list of an issue stays open while a label is saved, and what is chosen meanwhile is sent after it. The cases carry the ids `tracker-g2-1` to `g2-5` (`scripts/browser-closing.test.mjs`).
- **Closing test (26 Dec 2026)**: the workflow editor of an archived project can only be read, and a project archived while it is open says so and keeps the typed text in view. When the session ends, what the person has typed is kept in memory for the same person on the same address (`Types.Model.draft`, `Driver.endSession`): the comment, a changed comment and the description of an issue (`Page/Issue/Draft.elm`), the issue form, a new project, the project settings, the workflow and the account pages. The sprint and release forms, quick create, the reason fields of the triage, corrections in an import, the bulk dialog, and a title or a due date being edited in place on the issue page (`Klar.InlineEdit` does not show the app what is typed) are not kept. A sign-out forgets it, and so does a page load. A success takes away the red toast of the refusal before it. The client's own sentences about a failed request are in both languages (`Copy/Failure.elm`). A version conflict in the issue list puts the newer issue in its row, so the keyboard stays there. The cases carry the ids `tracker-g1-1` to `g1-5`.
- **Third final test (25 Dec 2026)**: nothing in an archived project changes. One rule (`requireWritable`, `requireIssueWritable` in `server/project_overview.go`) answers 409 `projectArchived` for every write to its issues, comments, files, relations, triage, sprints, releases, labels and members; `TestArchivedProjectIsReadOnly` calls them all. Rows of issues, sprints, releases and the trash have `archived`, and the client offers no Edit, no form and no row action for them. A refusal is a red toast in view (`Context.Refused`, and the list's own toasts), not the green line at the top of the page. The audit log is stored in English and read, searched and exported in the reader's language (`server/audit_text.go`; a test that leaves a sentence without Norwegian fails). New user, Profile, the import and the dialogs that ask for a reason move the keyboard to the first fault or to a summary. The cases carry the ids `tracker-f3-1` to `f3-4`.
- **Second final test (25 Dec 2026)**: quick create, "Open the full form" and "Leave" open the next page at its top with the focus at its start, also when the page before has a control with the same id. The report of a sprint that has not started says "Planned" and not "Committed", on the page and on paper, and days left are shown for the running sprint only. The audit log names the issue of a restore and of an edited or deleted comment. The cases carry the ids `tracker-f2-1` to `f2-3`.
- **Final test (25 Dec 2026)**: removing a relation names the issue it is removed from (`DELETE /api/issues/{id}/links/{link}`) and answers that issue, whichever end it was. The backlog has its own project field, and the choice becomes the current project. When a button goes away with what it did (a row, a label, a member, a view, an inbox item), the keyboard goes to the row beside it (`Ui.beside`) or to the list. Deleted issues are not selected any more. `a` and `l` in a narrow triage queue open the control and leave the focus in it (`WorkQueue.showDetail`). A change of rank and a bulk edit that changed nothing no longer leave `request.write` in the audit log: the Go tests fail when any request does (`server/harness_test.go`). The cases carry the ids `tracker-f1-1` to `f1-6`.
- **Role test (25 Dec 2026)**: two testers drove the app as all roles. One gate (`Navigation.refused`) answers an address a role may not have with the No access page before anything is asked for, and an unknown or hidden record is the page "This page does not exist". A guest reads neither the project pages nor the team's numbers, and gets no notification of an issue they may not see (`server/guest_view.go`). No estimate is told from 0. A comment, the new project and the dialogs ask before typed text is dropped (`Discard.elm`). The cases carry the testers' ids (`tracker-1-8`); what is left to the library is in FINDINGS.md, "The role test".
- **Recheck of the role test (25 Dec 2026)**: Refresh in the "Someone changed things" notice keeps a comment and a description being written; the description is still saved from the version it was opened on, so a change by someone else is a conflict. A form and a changed comment ask first ("Refresh without saving?"). The sprint page, its plan and its report have an Idempotency-Key prefix each. The keys and the palette hold only what the person may use (`Shortcuts.all` takes `ctx.can`). The Live mark says "Not updated" while the poll gets no answer. The audit log names statuses and has no row for the remembered project (seed version 7: `node scripts/run.mjs --reset-demo`). The cases carry the ids `tracker-r-1` to `r-7`.
- **Library update (25 Dec 2026)**: the app uses what Klar and klar-go gained after it was built, and its own copies are gone (`serve.go`, `connections.go`, `prepared.go`, most of `klar_gaps.go`). The flow report is a stacked area chart, the import grid has column widths, and `a` and `l` in the triage queue also work on a narrow screen. What Klar still lacks is in FINDINGS.md, "The library after three rounds".
- **S28 (24 Dec 2026)**: the demo script as a browser case (`scripts/browser-demo.test.mjs`, J17, on the full seed). `s`, `a` and `p` on an issue scroll the field into sight before its list opens; the keys of the issue page are in both languages; `/` also works in the backlog and the users.
- **S27 (24 Dec 2026)**: speed, embedded client, clean-up. Lists read a page in two steps (`server/paging.go`), migration 15 has the measured indexes, the seed builds its indexes at the end, `cleanup.go` runs every hour, `public/embed.go`.
- **E6 (24 Dec 2026)**: import of issues from CSV (`/import`, `g m`; `server/import.go`, `import_parse.go`, `Page/Import.elm`, `Page/Import/Grid.elm`), for leads and administrators. `scripts/browser-import.test.mjs` corrects a cell in the grid and imports (JE4). The file from "Download CSV" of the issue list can be imported into another project.
- **E2 (24 Dec 2026)**: the triage queue `/triage` (`server/triage.go`, `Page/Triage.elm` on `WorkQueue`, `g t`, the count on the navigation entry from `/api/changes`), with possible duplicates ranked by the rare words two titles share. `scripts/browser-triage.test.mjs` works through issues with keys only (JE2).
- **E7 (24 Dec 2026)**: full-text search (`server/fulltext.go`, migration 13). The probe passed: the SQLite of `modernc.org/sqlite` v1.61 has FTS5 with prefixes and `snippet()` (`TestFtsProbe`). `issue_fts` and `comment_fts` read from `issues` and `comments` and are kept in step by triggers. `/api/search` matches the start of words in title and description (all words must be there), and a key or number as far as it is typed; `q` of the issue list also finds a text inside a title, and the search page has a Comments tab. On the full seed (29 168 issues, 44 979 comments, 24 Dec 2026, one request each on a warm server): comments with "customer" 41 ms, "restart log" 4 ms, "the" (26 299 hits) 237 ms, issues with "checkout" 20 ms (`TestFullSeedSize` logs them).
- **E8 (24 Dec 2026)**: lanes by assignee on the board (`server/board_lanes.go`, `Page/Board.elm`): an `Accordion` section per person with its own `Kanban`, the person's own lane first and open; case JE6 in `scripts/browser-board.test.mjs`.
- **E9 (24 Dec 2026)**: the calendar over the projects (`server/calendar.go`, `Page/Calendar.elm`, `g k`): sprints, epics, releases and the issues with a due date that wait for the person. The month itself is `Page/Month.elm`, shared with a project's schedule; `scripts/browser-calendar.test.mjs`.
- **E5 (24 Dec 2026)**: attachments on an issue (`server/attachments.go`, `Page/Issue/Files.elm`): a queue with progress, cancel and retry with the same key, download links, delete by the author or a lead; the seed (version 5) has 300 small files; `scripts/browser-files.test.mjs`. After a pull, `node scripts/run.mjs --reset-demo` seeds the new version.
- **E4 (24 Dec 2026)**: the flow report (`server/report_flow.go`, `Page/ReportFlow.elm`: issues by state day by day, the cycle time of each finished issue and of each week, aging work in progress) and the trash (`server/trash_list.go`, `Page/Trash.elm`: search, restore, delete for good); both sit in `Page/Workspace.elm`, the page of the screens that belong to no project; `scripts/browser-flow.test.mjs`.
- **E3 (24 Dec 2026)**: releases (`server/releases.go`, `Page/Releases.elm`, `Page/Release.elm`, `scripts/browser-releases.test.mjs`). The release field is on the issue page and on the create and edit form.
- **E1 (24 Dec 2026)**: the roadmap of a project (`server/roadmap.go`, `Page/Roadmap.elm`, `Page/Schedule.elm`, `scripts/browser-roadmap.test.mjs`). Horizontal bars over quarters are a Klar gap: the roadmap is a grouped table, and the schedule draws the spans in a month (`TimeGrid.month`).
- **S26 (24 Dec 2026)**: the quality pass is finished: failed loads and offline writes on every form (`scripts/browser-offline.test.mjs`), a suggested next sprint, the navigation in groups (Tracker, the current project, Administration, Views).
- **S24 (17 Dec 2026)**: the live parts. `--simulate` (the demo of `npm start` gives it) and `--simulate-interval` make the company move; `GET /api/changes` is polled every 10 s with a Live mark that pauses it; the bell, `/inbox` (one item for each issue), Settings tabs Profile, Notifications and Shortcuts; `scripts/browser-live.test.mjs` (J13, C16).
- **S25 (17 Dec 2026)**: Administration at `/admin/users`, `/admin/roles` and `/admin/audit` (the old `/audit` address is gone): users with create, role change and deactivation with an offer to unassign open issues (never the last administrator or yourself), the roles matrix, and the audit log with a drawer of field changes (`detail.changes`) and a CSV; `scripts/browser-admin.test.mjs` (C8b, A1-A3), Go tests `TestLastAdminCannotBeDemoted`, `TestDeactivateOffersUnassign`, `TestAuditListFilters`, `TestAuditDetailHasChanges`, `TestRolesAnswer`.
- **S23 (17 Dec 2026)**: Home is the landing page at `/` for everyone but a guest (`/dashboard` still parses to it): four count tiles with their own retry, Assigned to me, the current project's burn-down, created against closed, a donut of open issues by status category that opens the list, a lead's My projects; the velocity report at `/reports/velocity` with a project and a period, bar and line charts, a table and a server CSV; `scripts/browser-home.test.mjs` (J14).
- **S18 (16 Dec 2026)**: the board is rebuilt on `POST /board/move` (see SPEC 6): WIP limits with the member path (the component refuses) and the lead path (a reason dialog, audited), the scope switch, the assignee filter, the issue drawer with `ShowMore`, `scripts/browser-board.test.mjs` (J7 as Mia and Ivar, the issue page's override, the filters).
- **Slice 4** (the first board, now replaced by S18 above): the board (`/board`, Klar.Kanban by workflow status for one project, sprint
  filter; moving a card is `PUT /issues/{id}` with the card's version and an Idempotency-Key, shown
  as saving, saved or not saved with retry, taken back when the server refuses; viewers cannot move),
  the dashboard (`/dashboard`, counts, charts by status, type and priority, created against closed
  per week, workload, and the sprint burn-down from `GET /sprints/{id}/burndown`), the workspace
  activity feed (`/activity`) and the audit log (`/audit`, administrators, server paged, sorted,
  filtered by record and searched).

Slice S10 (15 Dec 2026) restructured the client with no change in what it does: `Route.elm`
(path routes, `title`, `href`), `Context.elm`, `Navigation.elm`, `Ui.elm`, `Api/Issues.elm`,
`Page/SignIn`, `Page/Issues` (the backlog), `Page/Issue`, `Page/Settings`, `Page/NotFound`,
`Copy/Project.elm` and `Copy/Sprint.elm`; `Main.elm` is 598 lines (was 1 859). The page title
is `<page> - Tracker`, the zone comes from the session, the preferences are kept in
`localStorage` (`tracker.preferences`, port `savePreferences`) and by klar-go in `klar_preferences`, and a 401
shows sign-in on the same address so signing in returns there, with what was typed (see the closing test above).

The requests go through `Klar.Api`: `Transport.elm` sends every one of them, `Api.elm` has `get`, `query`, `write`,
`writeAnew` and `settle`, and a page keeps a `Klar.Api.Keys` in its model. `write` keeps the key of a write whose answer was lost;
`writeAnew` is for a press that sets a state (watch, archive, the order of the views). Another person in the same tab starts from
an empty model, and what was asked for in another session is dropped (`Main.update`, `Driver.endSession`;
`scripts/browser-persons.test.mjs`).

### Against the bar (S28, 24 Dec 2026; counts of 25 Dec)

Every line of plan section 11, with the command that measured it.

| | Bar | Measured | By |
|---|---|---|---|
| Elm lines (`src`) | 10 000+ | 39 500 | `wc -l` |
| Go lines without tests; tests | 7 500+; 3 500+ | 15 300; 7 500 | `wc -l` |
| Largest Elm module; Go file | 800; 600 | `Page/WorkflowEdit.elm` 800; `projects.go` 589 | `wc -l` |
| Seed | 30 000 issues, 180 000 activity rows, 15 s, 80 MB | 30 060, 190 000, 11.5 s, 75 MB | `TestFullSeedSize`, `scripts/perf.mjs` |
| Roles | 5 roles, 8 demo users | 5, 8; allowed and refused for every write | `TestEveryWriteNeedsItsPermission` |
| Go tests | 125+ functions, 70 %, `-short` in 20 s idle | 181, 85.6 %, 34 s on a loaded machine (not measured idle); 191 functions after the second final test, 196 now | `go test -cover`, `go test -short` |
| elm-test | 25+ | 242 | `npm run test:elm` |
| Browser | 16 common and J1-J17, under 6 minutes idle | 156 cases in 22 files; the time was not measured idle, and with 22 files it is longer | `npm run test:browser` |
| Speed | COMMON 2.6 and section 6 | all within, see Speed below | `node scripts/perf.mjs` |
| klar-lint | 0 errors, 0 unverified warnings | 0, 0 (one finding verified by hand) | `klar-lint` |
| **`main.js`** (`--optimize`) | **3.5 MB** | **6.8 MB: not met.** 1.1 MB over the wire with gzip | `ls`, `gzip` |
| Languages, modes | English, Norwegian, light, dark, densities | C9, C10, J15, C3 in Norwegian, dark and compact | `browser.test.mjs` |
| Signature features | J3-J11, J13, J17 | pass | `browser-*.test.mjs` |

`main.js`: every large app of this repository is between 6.7 and 7.4 MB, and the kitchen sink of the library alone is
6.2 MB. Tracker uses about ninety Klar modules; leaving out a page saves little. It needs a smaller library or a minifier.

### Guided tour

Start with `npm start` (full seed) and take these ten steps, about five minutes. `scripts/browser-demo.test.mjs` takes the same ones.

1. Sign in as Mia. Home has her issues, the burn-down of WEB's sprint and two unread on the bell; "Live" ticks.
2. Press `g` `i`: all 30 000 issues. Open the view "My open WEB bugs" (six), add the filter "Label is customer" (three), remove it, sort by priority. The address follows.
3. Tick them all, Edit selected, Sprint: the active one. The preview says 3 will change, 3 already have it. Apply, then Ctrl+Z.
4. Enter on `WEB-311`. Edit the title in place, press `s` and pick In progress. Comment "Looks like WEB-12": it becomes a link. Add "Blocked by" `API-87`: the alert appears.
5. In another browser, sign in as Ola and change the priority: Mia's next title edit merges. Change the description in both: Mia gets the difference and keeps hers.
6. Press `g` `b`. In review holds 5 of 5 and takes no more.
7. As Ivar the same move asks for a reason, which the audit log keeps. In API, open the sprint that closed last, print it, then plan the next one: one person is over capacity, two issues lack an estimate. Start it.
8. WEB, Workflow: add a status QA after review with two transitions; undo, redo, save. Every WEB issue shows it.
9. Ctrl+K, `WEB-12`, Enter. Ctrl+K, `assign ola`, Enter.
10. As Vera everything can be read and nothing changed; each control names the permission. Choose Norwegian and dark, reload. As Gus: his own five requests, nothing else.

### Discovered, not built

- A pointer drag on the board, horizontal bars in the roadmap, a menu for each notification: they need the library (FINDINGS, S28).
- Attachments and full-text search work inside one SQLite file; there is no mail, no webhook and no import from another tracker's API.
- Every slice of the core and of the extension tier E1-E9 is built.

## Run

**Before the first start on a database from before 27 December 2026, stop the server and copy the file** (`data/tracker.sqlite`, and the
`-wal` and `-shm` files beside it when they are there). Migration 16 moves what klar-go keeps now into its tables and drops the
application's own; an older build cannot open the file afterwards.

From `apps/tracker`, with the repository's tools installed (`npm install` in the root):

```sh
npm start        # builds the Elm client and starts the server with demo data
```

Open **http://127.0.0.1:8805**. The database is `data/tracker.sqlite`; it is created and
seeded on first start and never reset afterwards. The server flags are:

| Flag | Default | Meaning |
| --- | --- | --- |
| `--port` | `8805` | Port; `0` picks a free port and prints it |
| `--host` | `127.0.0.1` | Loopback address only |
| `--db` | `data/tracker.sqlite` | SQLite file |
| `--public` | the files in the program | Folder with the built client. `npm start` gives `public`, so a new build of the client shows after a reload |
| `--demo` | off | Seed an empty database; lists demo users at `/api/demo-users` and offers `POST /api/demo-session` (switch user without a password) |
| `--clock` | real time | RFC 3339 instant the server's clock starts at, for example `2026-12-16T10:00:00+01:00`. Demo only: refused without `--demo` or with a value that is not RFC 3339. It is for demos and tests, not for operation; use a fresh `--db` with it, because a database seeded under one clock is not adjusted when opened under an earlier one |
| `--seed-size` | `full` | `small` (330 issues, 20 people, 4 projects, for tests) or `full` (30 000 issues, 90 people, 12 projects) |

Passwords are stored as `pbkdf2$<rounds>$<salt hex>$<key hex>` (klar-go, 600 000 rounds). Server messages come in English and Norwegian by `Accept-Language` (without the header, the signed-in person's stored locale). `GET /api/session` also answers `today`, the Oslo date of the server clock, and `zone` (`{name, offsetMinutes, changes: [{at, offsetMinutes}]}`, the summer-time changes from one year back to two years ahead). Every moment in JSON (`createdAt`, `updatedAt`, `at`) is Unix milliseconds; dates (`dueDate`, `startDate`) stay `YYYY-MM-DD`.

Go is found as in the other apps (`KLAR_GO`, the bundled toolchain or `go` on `PATH`).
To run the server by hand: `go run ./server --demo --port 0 --db /tmp/tracker.sqlite`.

### Deploy

One file is the whole application; the client is compiled into it:

```sh
npm run build                          # public/main.js first: it is embedded
go build -o tracker.exe ./server
./tracker.exe --port 8805 --db /srv/tracker/tracker.sqlite
```

The server binds to loopback only, so put a reverse proxy with TLS in front of it. Without `--demo` the
database starts empty and the demo routes answer 404. Migrations run at start; back up by copying the file
while the server is stopped. A request body is at most 1 MiB, an attached file 2 MB. Once an hour the server
deletes for good what has been in the trash for 30 days (one audit row each), and forgets import files that
were never imported and idempotency keys after 24 hours.

### Speed (S27, 24 Dec 2026)

`node scripts/perf.mjs` measures against the budgets of COMMON 2.6 and plan section 6 at the full seed (30 060
issues, 190 000 activity rows), on the program with the embedded client. Median of seven, on a developer
machine where other builds were running. All within budget:

| What | ms | Budget |
| --- | --- | --- |
| First start with seeding; the database is 75 MB (budget 80) | 11 516 | 15 000 |
| Start on an existing database | 341 | 2 000 |
| All issues, first / last page | 3 / 2 | 100 / 250 |
| All issues, `q=checkout` | 53 | 250 |
| Activity, first / last page | 17 / 31 | 100 / 250 |
| Issue detail; board; backlog of WEB | 14; 109; 98 | 60; 150; 200 |
| Search in issues / comments | 8 / 20 | 150 |
| Slowest Home tile (by status); slowest report (calendar, a month) | 108; 154 | 300 |
| Bulk change of 4 314 issues, dry run / applied | 159 / 1 829 | 1 000 / 2 000 |
| Workflow saved with 432 issues remapped (no open status of the seed holds the 3 000 of the plan) | 696 | 2 000 |
| Sign in to Home drawn | 342 | 1 500 |
| All issues from the navigation, rows drawn | 324 | 500 |

## Test and verify

```sh
npm test               # go test ./server, with the full seed (TestListBudgets, TestDefaultListsUseIndexes, TestFullSeedSize); -short leaves it out
node scripts/perf.mjs  # speed against the budgets, see above; needs npm run build first
npm run test:elm       # elm-test --offline: 242 cases (tests/RouteTest.elm, ApiTest.elm, RuleParamsTest.elm, WorkflowTest.elm, ListContextTest.elm, IssueFormTest.elm, UiTest.elm and others)
npm run test:browser   # browser.test.mjs, browser-journeys.test.mjs and browser-board.test.mjs (J7); browser.test.mjs has 14 cases: C1, C2, C3, C4, C4b, C4c, C4d, C5, C6, C7, C9, C10, C12, C13 (scripts/browser.test.mjs)
node --test --test-concurrency=1 scripts/browser-journeys.test.mjs   # 32 cases, among them J2, J3, J4, J10, J12 (guest), quick create, title states, sprint and label edits with the leave question, list context, C8, comment reply/edit/delete, the thread at scale (WEB-8, WEB-9)
npm run verify         # elm make (optimized), go test, elm-test and the browser file
```

## Demo users

Only these users can sign in. They are synthetic; the password hashes are PBKDF2-SHA256.

| Email | Name | Role | Password |
| --- | --- | --- | --- |
| ada@northwind.test | Ada Nilsen | admin | `tracker-admin-1` |
| ivar@northwind.test | Ivar Berg | lead (WEB, API) | `tracker-lead-1` |
| tora@northwind.test | Tora Lund | lead (MOB) | `tracker-lead-2` |
| mia@northwind.test | Mia Dahl | member | `tracker-member-1` |
| ola@northwind.test | Ola Haugen | member | `tracker-member-2` |
| vera@northwind.test | Vera Moen | viewer | `tracker-viewer-1` |
| gus@fjordbank.test | Gus Fjeld | guest | `tracker-guest-1` |
| hanne@nordkraft.test | Hanne Vik | guest | `tracker-guest-2` |

Liam Aasen (guest, bergenmedia.test) is a seeded reporter without a password. The other
seeded users own issues but have no password. The sign-in page lists the eight people when
the server runs with `--demo`; the sign-in is a demo facility. A guest sees only their own requests
(S6) and writes a request through a short form (S14).

## API in brief

JSON under `/api`, cookie session `tracker_session`. Writes need `Idempotency-Key: <unique per
write>`, a JSON body, and an `Origin` (when sent) that is this server. A repeat of the same key
and body returns the first response (`Idempotent-Replay: true`). A write with a new key that asks for what is so already (watch, capacity, label, project,
order of the views) changes nothing: no audit row and no new version. Each route names one of 24
permissions (`GET /api/session` lists the caller's, and `leadOf`); a lead holds the project
permissions only in projects they lead. `GET /api/health` answers `{status, app, schema}`; an
unknown `/api/...` path is a JSON 404. Lists answer `{items, total, page, pageSize}` and take
`page`, `pageSize` (1 to 200), `sort`, `dir`, `from`, `to`, `q` and the filters of that list; an
unknown sort key, parameter or filter value is 422 with the name in `fields`. Errors are
`{code, message, fields}` with camelCase codes (`badCredentials`, `notFound`, `conflict`,
`idempotencyKeyRequired`, `sprintState` ...).

| Path | Notes |
| --- | --- |
| `POST/GET/DELETE /session`, `PUT /preferences` | Sign in and out; the preferences are served by klar-go (`App.ServePreferences`): one JSON object `{locale, mode, density}` as `Settings.encodePreferences` writes them. The session answers them as `preferences` |
| `GET /issues`, `GET /issues/summary` | Filters (comma lists): `project` (keys), `status` and `statusNot` (need exactly one project), `category` (`todo`, `doing`, `done`, `open`), `type`, `priority`, `assignee`, `reporter` (ids, `me`, `none` where it fits), `sprint` (ids, `active`, `none`), `label`, `parent` (key, `none`), `blocked`, `overdue`, `triaged`, `watching`, `archived` (the issue's project is archived), `from`/`to` (updated), `dueFrom`/`dueTo`, `createdFrom`/`createdTo`, the negations `typeNot`, `priorityNot`, `assigneeNot`, `labelNot`, `sprintNot`, and `q` (title `LIKE`, exact key, or number). Sort keys: `key`, `title`, `status`, `priority`, `estimate`, `assignee`, `sprint`, `due`, `created`, `updated`, `rank`. An issue has `estimate` and `estimated`: `estimate` 0 with `estimated` false is no estimate, and a write takes `null` for none. The summary answers `{total, points, unestimated, open, overdue}` for the same filters. `open=1` is gone (422): use `category=open` |
| `GET /issues/{id}`, `GET /issue-keys/WEB-12` | Detail with children, workflow, `workflowMode`, `transitions`, `watchers`, `blocked`, `resolution`, `descriptionLinked` (a plain copy until S13) |
| `PATCH /issues/{id}` | `{version, set:{field:value}}` or `{version, undo: activityId}` (S12). An older version is merged when the fields others changed since are not among the fields set (answer carries `merged`); else 409 `conflict` with `current` and `changedFields`. Strict workflows answer 409 `transitionNotAllowed`; `issue.editOwn` may set only `title` and `description` of an issue one reported. Undo: own change, under 60 s, still the newest (else 409 `undoExpired`); it skips the transition check |
| `PUT/DELETE /issues/{id}/watch` | Watch or stop watching, for oneself only |
| `POST /issues`, `PUT /issues/{id}` (with `version`), `DELETE` (soft, 409 `hasChildren`), `POST /issues/{id}/restore`, `POST /issues/bulk` (`{target,set,dryRun}`, skipped issues reported), `POST /issues/bulk/preview`, `POST /bulk/{id}/undo`, `GET /issues/export.csv` | 422 per field, 409 `conflict` |
| `GET/POST /issues/{id}/comments`, `GET /issues/{id}/activity`, `GET /activity` | A row of a status change has `oldName` and `newName`, the names of the statuses in the project. `GET /activity` needs `report.read`. A mention or a change notifies only those who may see the issue; a move in `GET /notifications` has the name of the status in `to` |
| `GET/POST/PUT /sprints`, `POST /sprints/{id}/start`, `/close` | `sprint.manage` (a lead: own projects) |
| `GET/POST/PUT /projects`, `PUT /projects/{id}/workflow`, `/members`, `POST /projects/{id}/labels` | `project.create` (admin), `project.manage`, `workflow.manage` |
| `GET/POST /api/views`, `PUT /api/views/{id}`, `PUT /api/views/order`, `DELETE /api/views/{id}` | Saved views (scope `issues` or `my`), own and shared; the stored `json` is `SavedViews.encode` (seeded views hold flat list parameters) |
| `GET /dashboard/{tile}` (Home: `mine`, `due`, `blocked`, `untriaged`, `burndown`, `created-closed`, `by-status`, `my-projects`), `GET /reports/velocity` and `/reports/velocity/export.csv` (`report.read`; `project`, `from`, `to`, at most 24 months) | each count tile answers `total` and the `conditions` of the list it opens |
| `GET /dashboard`, `/board?project=&scope=sprint|all&assignee=`, `/search`, `/audit` (admin) | the board answers columns with `limit`, `count`, `more`, at most 50 cards by rank, `people`, blocked cards |
| `POST /board/move` | `board.move`; `override` with a reason needs `board.override` (a lead: own projects); 409 `wipLimitReached` |
| `POST /issues/{id}/rank` | `issue.rank`; `{ before }` or `{ after }` an issue of the same project |
| `GET /projects/{key or id}` , `/overview`, `/activity` (S21) | `issue.read` for the project itself, where a customer gets the numbers of their own requests and the people on them (`server/guest_view.go`); `/overview` and `/activity` need `report.read`. Project routes take the key or the number. The row has `visibility`, `health` (`onTrack`, `atRisk`, `offTrack`), `healthWhy` and `people` (first five names). The overview answers `{project, numbers{open,done,overdue,unassigned,openPoints}, sprint, series[30 days of created and closed]}`. `PUT /projects/{key}` takes `visibility` and `archived` (409 `sprintActive`, 409 `projectArchived` for anything else on an archived project, and for every write to its issues, comments, files, relations, sprints and releases; a bulk change and its undo skip such issues with the reason `projectArchived`. Watching an issue is the person's own and still works; a relation from an issue of another project is ruled by that project), and `base`, the values the form was opened on (409 `conflict` with `current` and `changedFields` when a sent field has changed since; without `base` the last write wins). `PUT /projects/{key}/members` takes `userIds`, or `add` and `remove`, and `unassign`; `PATCH /labels/{id}` renames or recolours; `DELETE /labels/{id}` needs `?force=1` when the label is in use |
| `GET /workflow-templates`, `GET /projects/key-free?key=`, `GET /projects/{key}/workflow`, `PUT /projects/{id}/workflow` (S22) | templates: `issue.read`, names in the request's language; key-free: `project.create`, `{free, valid}`; the editor reads `{mode, statuses[{key,name,category,wipLimit,resolution,initial}], transitions, version, template, counts}` and PUTs the same with `version` and `remap {removedKey: targetKey}` (`workflow.manage`, own projects for a lead; 422 per rule of plan 5.2 with `statuses.N`, `transitions.N`, `remap.KEY` fields; 409 `conflict` with `current`). `POST /projects` takes `template` and `members` |
| `GET /reports/flow` (`project`, `from`, `to`), `/reports/cycle-time`, `/reports/aging` | `report.read`. Flow: one row per day with `todo`, `doing`, `done`, `created`, `closed`, the last day counted live. Cycle time: from the first move to an in-progress status to the last move to a done one, the last 60 days, at most 400 points with `truncated`; median and 85th percentile over all of them, and per week of the period. Aging: open started issues, the oldest first, `over` when older than the 85th percentile |
| `GET` and `POST /issues/{id}/attachments`, `GET` and `DELETE /attachments/{id}` | read with `issue.read`, add with `issue.comment`, delete by the author or with `issue.delete`. `POST` is multipart with one part `file` (klar-go `App.Upload`): 2 MB a file (422 on the field `file`), 3 MiB a request (413), 10 files an issue (409 `tooManyAttachments`). The type is read from the bytes, the answer is always a download. A deleted file loses its bytes and keeps its name in the history |
| `GET /calendar` (`from`, `to`, `projects` = keys, none for all) | `report.read`. At most 62 days (422) and 300 entries (`truncated`). A key the caller does not see is 404. Issues: open ones with a due date that are the caller's, or that nobody has and are overdue |
| `POST /imports/preview?project=KEY` (`issue.import`; multipart, one part `file`) | 201 with the columns, a guessed `mapping`, and every row as read: values, `unread` texts, `problems` by field, `sameAs` |
| `PUT /imports/{id}/mapping` (`issue.import`, the importer's own) | `{mapping: {field: column}}`; answers the rows read again |
| `POST /imports` (`issue.import`, own) | `{id, triage, skip: [line], rows: [changed rows]}`; 201 `{created, firstKey, lastKey, projectKey}`; 422 with `rows.<line>.<field>`, 409 `alreadyImported` |
| `GET /triage` (`issue.edit`) | the open untriaged issues in the caller's projects, oldest first, at most 100, with `total`, `handledToday` and `labels` by project |
| `GET /issues/{id}/duplicates` (`issue.edit`) | at most 5 open, triaged issues of the project whose titles share at least a third of the weight of this title's words |
| `GET /search?q=&kind=comments&page=` | `comments` (key and title of the issue, author, time, `snippet`), `snippets` (issue id to the place in its description) and `counts` with `comments`; a customer finds the comments of their own requests only |
| `GET /board?lanes=assignee` | the same answer with `lanes`: at most 12 people (the caller first, then those with the most cards), `others`, `none`; 20 cards per column of a lane with `more`; the lane counts add up to the column's `count` |
| `GET /trash` (server list), `DELETE /trash/{id}` | `trash.restore`; `user.manage`. Restore is `POST /issues/{id}/restore`: 409 `parentDeleted` while its epic is deleted. Delete for good: 409 `hasChildren` while the epic has issues left; it writes the audit action `purge` |
| `GET /projects/{id}/backlog` (S20; the client draws it at `/backlog` and in the plan page) | `issue.read`. Triaged open issues of the project by rank, at most 2 000, with `total`, `points`, `truncated` and `velocity`. Numeric project id, like the other project routes |
| `GET /projects/{key}/roadmap` | `report.read` + see the project (a guest has neither). `{items, truncated, today, median}`: at most 60 epics (open, and closed in the last 90 days) with sums, `projected`, `slip`, `risk` (`atRisk`, `stalled`) |
| `GET /projects/{key}/schedule?from=&to=` | same. Spans `{kind: epic|sprint, id, key, title, startDate, endDate, state}`; at most 62 days and 300 spans, `truncated` |
| `GET /releases?project=KEY`, `GET /releases/{id}`, `GET /print/release/{id}`, `GET /releases/{id}/notes-draft` | `report.read` + see the project. At most 200 releases of one project; the detail has at most 500 issues, `truncated`; the draft is `{markdown}` of the finished issues by type, without duplicates and declined ones |
| `POST /releases`, `PUT /releases/{id}`, `POST /releases/{id}/release` `{version, moveOpenTo}` | `release.manage` (a lead: own projects). Name unique in the project, any case (422); 409 `releaseReleased` when it is out, `conflict` on a stale version, `openIssues` until `moveOpenTo` names another planned release, or 0 for none |
| `GET /projects/{key}/next-sprint` | `sprint.manage` (a lead: own projects). `{projectId, name, startDate, endDate, capacity}`: what "New sprint" suggests; nothing is stored |
| `PUT /sprints/{id}/capacity` (S20, server half) | `sprint.manage` (a lead: own projects). `{members:[{user, points 0-200}]}`; members of the project only; closed sprint 409; answers the report |
| `GET /sprints/{id}/report`, `GET /print/sprint/{id}` | The report: tiles (committed, completed, added after start, removed, remaining, days left), every day of the sprint with `remaining` (null after today) and `weekend`, the issues with their group 1-4 and frozen points, capacity per person, velocity (mean of the last three closed sprints), `canManage`. The print route answers the same body |
| `GET /sprints/{id}/burndown` | Points left per day against the ideal line; `remaining` is null after the data clock |

The data clock of the dashboard is the newest issue change, because the seed is anchored in
time (December 2026), not on the wall clock.

## Who sees what (S6)

Projects are `workspace` or `private`; a private project (LAB in the seed) and its issues exist only for its members and admins, everyone else gets 404. A guest sees only the projects they belong to and, in them, only the issues they reported or watch (Gus does not see Hanne's request in SUP, not in the list, the detail, search, comments, activity or notifications). A guest has no `report.read`: the project pages, the board, the backlog, the sprints and the reports are refused by the server and by the page. Comments have no internal kind: a guest reads every comment on an issue they can see. Every issue query carries the literal `deleted_at = ''`. The seed has SUP (the three guests and their requests), LAB (private, led by Tora) and one deactivated user (`user05@northwind.test`, who keeps the issues they own).

## Seed (S7: people, projects, workflows, issues, text; S8: the replayed history and the demo fixtures)

`seedDemo(store, today, size)` fills an empty database relative to `today` (the Oslo date; `main` passes it from the
server clock, tests use 2026-12-16). It is deterministic (`rand.NewPCG(20260101, 7)`), one transaction, written to
`meta.seed_version` (`4`). Seed text is English. Each issue gets a life (created, status moves along its
project's transitions, a priority change, comments) and a plan of which sprint it joins and when; every sprint has a
start (first morning, 08:30) and a close (last afternoon, 17:30:30). `seed_history.go` puts all of it in one queue
ordered by time and replays it: activity with `version_after`, `sprint_issues` (commitment frozen at the start,
outcomes and carry-over to the next sprint at the close), sprint totals, `project_days` and `sprint_days` at each Oslo
midnight (a sprint's last day is its state at the close), audit rows for the last 60 days, notifications for the
last 14. WIP limits bind from 30 days back (an audit row "WIP limit set" of that day): a move into a full status is
put back a working day, at most five times, then dropped. `snapshots.go` holds the pure day functions the replay and
the tests share. With `--demo`, a database whose seed version differs makes the
server print one line and exit: run `node scripts/run.mjs --reset-demo` (deletes `data/tracker.sqlite*`, then starts and reseeds).

| Part | Small (tests, `--seed-size small`) | Full |
| --- | --- | --- |
| People | 20 (9 demo personas) | 90, one deactivated developer (`user05`) who owns issues |
| Projects | WEB, API, SUP, LAB (private) | 12: WEB API MOB INF DAT DSN BIL INT SEC SUP LAB LEG (archived) |
| Workflows | Scrum (6 statuses, strict, In review limit 5, Cancelled = wontfix), Kanban (4, strict, Doing 6 / Review 4; INF 12, SEC 8), Simple (3, free) | same |
| Issues | 330 (WEB-7 holds 220 children; most free issues go to API so its sprints have a history) | 30 000 |
| Sprints | 21 (WEB active + 2 planned; API between sprints, next one starts today) | 328 |

Row counts of the small seed (S8, `TestSmallSeedSize` logs them): users 20, projects 4, project_members 54, labels 40,
workflow_statuses 19, workflow_transitions 35, releases 6, sprints 21, sprint_capacity 30, issues 330, issue_labels 447,
issue_links 29, watchers 859, comments 397, activity 1 740, sprint_issues 224, sprint_days 226, project_days 480,
notifications 86, klar_audit 369, saved_views 3, meta 2; seeded in 0.06-0.2 s. The full-seed numbers below are S7's;
the orchestrator re-times the full seed after S8.
Comments (step 9, done) are written by situation: a question to the reporter, repro confirmed on an environment, review
request, "fixed in <release>", reopened because, pointer to a duplicate; six situations, eight variants each, filled from
the issue's own data (reporter, assignee, key, release). Which one an issue gets comes from a hash of its id, not from the
main random stream, so the other draws and the demo fixtures do not move; no issue repeats a comment body
(`TestSeedCommentsAreSituational`). Text is English.
Full seed: issues 30 060, activity 173 332, comments 44 896, issue_labels 55 340, issue_links 3 033, watchers 97 036,
sprint_issues 19 986, sprints 328, releases 100. Timing, measured with the test binary while other lanes were running:
small 0.1 s, full 22 s (one run), file 53 MB after checkpoint. The full seed is over the 15 s target of the plan; S8's
history replay will add to it, so S8 should budget for a faster issue insert.

Edge-case keys (small and full): `WEB-1` (120-character title), `WEB-2` (`æøå` and an apostrophe), `WEB-3` (every optional
field empty), `WEB-4` (0 points, estimated), `WEB-5` (open, due yesterday), `WEB-6` (title starts with `=`), `WEB-7`
(epic, 220 children, overdue), `WEB-8` (250 different comments), `WEB-9` (80-line description, newest comment 40 lines
with a code block, Ola, In progress, in WEB's active sprint), `API-1` (blocked by the open `API-2`, `API-3`, `API-4`).
The hand-written core also has epics `WEB-10` (children `WEB-11`..`13`), `API-5` (`API-6`..`8`), `MOB-1` (full only,
`MOB-2`, `MOB-3`) and `LAB-1`, `LAB-2`; 40 issues wait in the triage queue (8 titled like open issues, 5 bugs without
steps); Gus has 5 open SUP requests, Hanne 4, Liam 3.

Demo fixtures (S8, `TestDemoScriptData`): WEB's active sprint has exactly five issues in "In review" (`WEB-14`..`18`,
all moved there on the last working day; no generated WEB issue enters review in the last three working days).
API is between sprints: its last sprint closed on the last working day with scope added after the start and three
issues carried over; the next one starts today with 14 issues (two unestimated) and one person over capacity. Mia
has exactly 2 unread notifications, 6 open WEB bugs (3 in the active sprint, 3 labelled `customer`; `WEB-1`, `WEB-5`
among them) and the saved view "My open WEB bugs"; every demo user has something unread. `WEB-12` is open.
`WEB-311` (Mia's bug in "To do") and `API-87` (open) exist only in the full seed: the small seed has fewer issues.
Seeded saved views use only the list parameters of plan section 6 (`TestSeedSavedViewsAreValidQueries`).
