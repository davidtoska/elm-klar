# People

An HR application for a company of about 3,000 employees, built with Elm, Klar,
Go and SQLite. See [SPEC.md](SPEC.md) for users, screens, data model and journeys
and [FINDINGS.md](FINDINGS.md) for the friction met while consuming Klar.

Status: slice S22 (the pay round: `migration16.go`, `merit.go`, `Page/PayRounds.elm`, `Page/PayRound.elm`, `Ui/Round.elm`, `Api/Round.elm`; `/pay/rounds`, `/pay/rounds/:id`; browser file `scripts/browser-round.test.mjs`; seed version 13: delete `data/people.sqlite` from before) on top of slice S27 (proposals and the payroll check: `migration15.go`, `proposals.go`, `seed_proposals.go`, `Page/PendingChanges.elm`, `Ui/Change.elm`, `Api/Change.elm`; browser file `scripts/browser-proposals.test.mjs`) on top of slice S28 (sick leave follow-up: `migration14.go`, `sick.go`, `inbox.go`, `seed_indexes.go`, `Page/Absence.elm`, `Page/SickSpell.elm`, `Ui/Inbox.elm`, `Api/Inbox.elm`; `/leave/absence`, `/people/:id/absence`; browser file `scripts/browser-sick.test.mjs`) on top of slice S19b (goals: `migration13.go`, `goals.go`, `seed_goals.go`, `Page/Goals.elm`, `Api/Goal.elm`; the tab "My goals" on `/reviews`, the goals on a record's Reviews tab and on the review form; browser file `scripts/browser-goals.test.mjs`) on top of slice S21b (the equality statement: `equality.go`, `Page/ReportEquality.elm`, `Page/PrintEquality.elm`, `Ui/Equality.elm`; `/reports/equality`, `/print/equality/:year`; browser file `scripts/browser-equality.test.mjs`) on top of slice S18b (documents: `migration12.go`, `documents.go`, `seed_documents.go`, `Page/Documents.elm`, `Page/EmployeeDocuments.elm`, `Page/DocumentDialogs.elm`, `Ui/Document.elm`, `Api/Document.elm`; `/documents`, `/people/:id/documents` and the certificate on a leave request; browser file `scripts/browser-documents.test.mjs`) on top of slice S21 (pay and bands: `pay.go`, `Page/Pay.elm`, `Page/PayBands.elm`, `Page/EmployeePay.elm`, `Ui/Pay.elm`, `Api/Pay.elm`; `GET /api/pay/people`, `/api/pay/people/export.csv`, `GET`/`PUT /api/pay/bands`; `/records` carries the person's `band`; browser file `scripts/browser-pay.test.mjs`) on top of slice S20 (calibration: `calibration.go`, `Page/Calibration.elm`, `Ui/Calibration.elm`, `Api/Calibration.elm`; browser file `scripts/browser-calibration.test.mjs`) on top of slice S19 (reviews: cycles, forms and the Reviews tab: `migration10.go`, `reviews.go`, `review_forms.go`, `seed_reviews.go`, `Page/Review*.elm`, `Page/Reviews.elm`, `Page/EmployeeReviews.elm`, `Api/Review.elm`; the old reviews table, routes and page are gone; browser file `scripts/browser-reviews.test.mjs`) on top of slice S17 (checklists: `runner.go`, `checklists.go`, `/checklists`, `/checklists/:id`, the Checklists card of the record; the old onboarding tasks are gone; browser file `scripts/browser-checklists.test.mjs`) on top of slice S13b (the workforce and absence reports: `/reports/workforce`, `/reports/absence`, `reports.go`) on top of S13a (Home with per-block endpoints, the palette with remote people, the Search page, the shortcut sequences and the help; the old `/api/dashboard` is gone) on top of S14a (roles, access preview and users: `/admin/roles`, `/admin/users`, `viewAs`, the demo switch in the user menu) on top of S4a (client structure and the first browser cases) on top of S3b (roles, migration 4, seed signature) and S4. The Go server (schema migrations, deterministic seed,
sessions, roles, audit log, idempotent writes, server paging/sorting/filtering,
handler tests) is complete for employees, departments, leave, reviews,
onboarding, audit, dashboard and search. The Elm client has the shell, sign-in,
directory, dashboard figures, settings and, as page modules in `src/Page/`:
employee detail (sections, onboarding checklist, change history), the employee
create/edit form (server field errors, version conflict), department detail with
members and performance
reviews (list, create, submit). Slice S4 adds: the organisation (`/org`: a Klar.Tree in a Splitter, by department or by reporting line, with "As of" and its planned moves; the page is split into `Page/Org.elm`, `Page/Org/State.elm`, `View.elm`, `Nodes.elm` and `Form.elm`),
dashboard charts (headcount by department, hires per month, leave days by kind), the audit log
(`/audit`, HR: server paging, sorting, search, entity and action filters) and a command palette
(Ctrl K or the search field of the top bar: screens, employees and departments from `/api/search`).
The team calendar, onboarding and the PermissionMatrix are a later slice.

Client layout (S4a): `Main.elm` holds the session, the shell, the palette and the notice;
Directory (S4b, S8b): `Page/Directory.elm` on `ServerList` with saved views, the CSV button and bulk actions (`Page/Directory/Bulk.elm`, the dialog; `POST /api/employees/bulk/{manager,department}`, `GET /api/employees/export.csv`; browser file `scripts/browser-directory.test.mjs`: My reports, J17, J9, C15), `Api.listUrl` maps the list request to the server's parameters, `public/boot.js` has the one port (`savePreferences`), `public/print.css` is the print frame.

`Pages.elm` dispatches to the screens in `src/Page/` (`SignIn`, `Home`, `Directory`,
`Settings`, `NotFound`, `NoAccess` and the older ones). Beside them: `Context`, `Ui`, `Route`,
`Navigation`, `Palette`, `Api` (transport, `Failure`, `toProblem`, `toSubmission`, `keyFor`,
`download`), `Api/Employee`, `Api/Session`, `Copy` (one function per text) and `Copy/Labels`.
The edit form changes personal details only; `/people/new` is the hire wizard (S18a) and `/print/confirmation/:id` the printed employment confirmation.

## Run

From the repository root run `npm install` once, then from `apps/people`:

```sh
npm start                      # builds the client, seeds an empty database, serves port 8804
node scripts/run.mjs --port 0  # an automatically assigned port, printed on start
```

Open **http://127.0.0.1:8804**. Flags of the Go server (`go run ./server`):

| Flag | Default | Meaning |
| --- | --- | --- |
| `--port` | `8804` | Port; `0` picks a free one and prints it |
| `--host` | `127.0.0.1` | Must be a loopback address |
| `--db` | `data/people.sqlite` | SQLite file; never reset by startup |
| `--public` | empty | Serve the client from this directory; empty serves the embedded files (`public/embed.go`) |
| `--demo` | off | Seed the synthetic company when the database is empty; enables the demo flags |
| `--seed-size` | `full` | `small` (60 employees) or `full` (3 000) |
| `--simulate` | off | One event a company would have every `--simulate-interval` (default 8 s): a vacation request, a decision, a sick day, an onboarding task |
| `--simulate-interval` | `8s` | Time between simulated events |
| `--clock` | real clock | RFC 3339 moment or `YYYY-MM-DD`; only with `--demo`, else the server exits naming `--demo`. Use a fresh `--db` with it |

The seed is deterministic (`seedDemo(db, today, size)`, `rand.NewPCG(20260101, 7)`,
relative to the server's day): 3,000 employees, about 13,500 history entries, 5,400
leave requests and 22,700 leave days for `full`; 60 employees for `small`. Employee
numbers are `10000 + id`. Seed text is English. If `data/people.sqlite` was seeded by an
older version, the start says so and changes nothing: delete the file for the new company.

Seed speed (B21, modernc sqlite, `GOMAXPROCS=3`): the whole seed is one transaction. A CPU
profile of one full `seedDemo` showed about 60 % of the time in `seedLeave`, and in it about half
in SQLite parsing the same statements again (`tx.Exec` of the request, day, ledger and
approval statements and the lookup queries, some 90 000 calls). `seed_stmts.go` (`stmtCache`)
prepares each distinct statement once; `seedLeave` (and with it `backfillLedger`) and the band
lookups of `seedRecords` run through it. Before: 15.0 s for one full seed under load (a profile
run; the lane brief reports over 10 minutes for two seeds on a loaded machine). After: 6.2 s on a
quiet machine, phases: people 1.9 s, org 0.16 s, records 0.5 s, leave 3.4 s, backfill 0.23 s. The
database file after one full seed is not measured here (not recorded). Seed content and
determinism are unchanged (same random streams, same statements, same order). Since then documents,
goals and longer leave history came in: the leave part is now 18-20 s (S28; it was 28 s before the
indexes were made after the rows, `seed_indexes.go`), against a budget of 15 s.

## Demo users

All data is fictional. Passwords are stored as salted PBKDF2-SHA256 hashes.

| Role | Email (`@people.example`) | Password | Person (employee number) |
| --- | --- | --- | --- |
| employee | `employee` | `people-employee-1` | Maja Lunde (10020) |
| manager | `manager` | `people-manager-1` | Henrik Solberg (10021), 8 reports, one is Maja |
| manager | `director` | `people-director-1` | Astrid Haugen (10022), Henrik's manager |
| hr | `hr` | `people-hr-1` | Kari Moen (10023) |
| payroll | `payroll` | `people-payroll-1` | Erik Lindqvist (10024) |
| auditor | `auditor` | `people-auditor-1` | Priya Shah (10025) |
| admin | `admin` | `people-admin-1` | Tor Halvorsen (10026) |
| employee | `newhire` | `people-newhire-1` | Sofie Dahl (10027), starts in 9 days |
| employee | `deactivated` | `people-deactivated-1` | Olav Strand (10028), inactive: cannot sign in |

The sign-in page lists the users of `GET /api/demo-users` (only with `--demo`) as buttons that fill in these credentials.

## Test and verify

```sh
npm test      # go test ./server: handlers, validation, idempotency, roles, seed
npm run build # elm make --optimize
npm run test:elm     # elm-test --offline (tests/RouteTest.elm, tests/ApiTest.elm)
npm run test:browser # scripts/browser.test.mjs: C1 sign in, C3 route sweep, C2 deep link, C4 list, C5 preferences, C6 directory avatar and clear filters
npm run verify
```

`npm run verify` runs the build, the Go tests, elm-test and the browser file. The browser
server starts on port 0 with the small seed and `--clock 2026-06-10T09:00:00+02:00`.

## API in short

JSON under `/api`, session in the `people_session` cookie (HttpOnly, SameSite=Strict; no bearer header). `GET /api/health` needs no session. Moments in JSON are Unix milliseconds; five wrong passwords for one address in a minute give 429.
Lists answer `{items,total,page,pageSize}` and take `page`, `pageSize` (1 to 200),
`sort`, `dir`, `q` and filters (`status`, `department`, ...). Errors are
`{code,message,fields}`. Every POST, PUT and DELETE except sign-in needs an
`Idempotency-Key`; see SPEC.md. Six roles and 32 permissions are in `server/roles.go`; an administrator edits the grants with `PUT /api/roles/grants`.

## Layout

- `server/` (on `klar-go`, which owns sessions, passwords, idempotency, audit writes, paging, headers and static files; tables `schema_migrations`, `klar_sessions`, `klar_idempotency`, `klar_audit`): `main.go` (flags), `store.go` (migrations 1 to 7, `adoptOldMigrations`), `seed.go`, `http.go`
  (`Server`, `User`, `req` and the `handle` adapter), `routes.go` (`newServer`, one line per route), `auth.go` (credentials, session body, preferences, demo switch), `messages.go` (Norwegian texts for problems), `roles.go` (roles, grant cache, `/api/roles`), `migration4.go`,
  `employees.go`, `departments.go`, `leave.go` (leave routes), `leave_rules.go` (`checkLeave`, `availableFor`), `ledger.go` (postings, backfill), `migration6.go`, `seed_leave.go`, `reviews.go`, `lookups.go` (pick lists for forms),
  `overview.go` (onboarding, audit, dashboard, search), tests per area (`harness_test.go`, `auth_test.go`, `routes_test.go`, ...).
- `src/`: `Main.elm` (shell, sign-in, directory, dashboard, settings, routing to the pages),
  `Api.elm` (HTTP boundary), `Route.elm`, `Copy.elm` (English and Norwegian),
  `Shared.elm` (context of a page, failure mapping, Idempotency-Key discipline),
  `Page/*.elm` (one module per screen: its own model, messages, update and view; `Departments`
  and `Audit` are new; their texts are written beside their use with `Shared.pick`, Norwegian then English).

## S9a status (leave, server)

Leave is a ledger on the server: types and policies per country (migration 6), a preview that runs the same rules as create,
projected balances for a later leave year, half days, work patterns and public holidays, cancel and shorten with reversal
rows, and a seed whose ledger equals its approved requests. The client has no leave screen until S10 and S11a (B3's My leave
and Leave approvals pages read the old routes and were deleted). Seed version 4 since S6 (valid bank account check digits): delete `data/people.sqlite*` before the first demo.

## S9b status (leave approvals, server)

Leave requests have an approval chain (manager, then HR over the policy's limit, with deputies, escalation of overdue steps
and a leave.override decision), decisions, revoke, bulk decision, comments, delegations and the absence calendar
(`/api/leave/calendar`), all on the server with no screen yet (the Inbox and request pages are S10 and S11a). Schema 8,
seed version 6 (S9c): delete `data/people.sqlite*` before the first demo.

## S11b status (absence calendar, deputy, CSV)

`/leave/calendar` (Matrix and Month), "My deputy for approvals" in Settings and the CSV of the leave requests list are built. Browser file
`scripts/browser-calendar.test.mjs` (J5, the matrix of J3, the private type, the department in July, C15 CSV, the Month view, speed).

## Patterns (S6)

The files to copy from when a later slice builds a record page or an edit form:

- `src/Page/Employee.elm`: a record page. Tabs that are addresses (`/people/:id`, `/job`, `/activity`;
  `Pages.employee` keeps the loaded model when only the tab changes), the manager chain as header
  `Breadcrumbs`, a hidden group as `Ui.restricted` ("Restricted" plus the permission by name),
  "As today" facts apart from dated facts, each part loaded when its tab opens and failing alone.
- `src/Page/EmployeeEdit.elm`: an edit form. One constant `Form.Spec` with `Spec.label` per language
  (so the language may change while it is open), `Spec.rows` with `atMost 3`, a `masked` field,
  server keys (the server's 1-based `contacts.N.field` rekeyed to the form's 0-based rows in
  `fromServer`), one write per press, 409 -> fetch the current record -> `ConflictResolver` (the
  contacts as one summary field) -> Apply fills the form and saves at the new version.
- `src/Main.elm` and `src/Pages.elm`: `LeaveGuard` (dirty mark from `Pages.isDirty` after each page
  message, the page dropped on "Leave"), `AppShell.pageKey` from `Pages.key`, and a draft kept through
  a 401 (`Pages.init` keeps the same edit page after the new sign-in).
- `tests/FormsTest.elm` (`Form.Check.roundTrip`), `tests/AccessTest.elm` (what a decoder gives per access).
- Browser: `C6 Conflict`, `C7 One write`, `S6 Contacts`, `S6 Record` in `scripts/browser.test.mjs`.

## Patterns (S7)

- `src/Page/EmployeeChange.elm`: a dated change with a preview. One `Form` whose fields depend on the kind
  (job or pay), a `Diff.fields` card "What will change" that is rebuilt from the form, and one scheduled
  change per kind: a second one is refused by the server, the page shows an `Alert` with "Cancel it and
  continue" (a `DELETE` of the scheduled record, then the form is free).
- `src/Page/EmployeeHistory.elm`: a timeline whose selection is in the address (`?record=<id>`). `Pages.init`
  hands the query to the page; the page answers a click with `Context.ReplaceQuery` (no history entry), and
  `Main` writes it. A client-mode `Table` with `selectable` rows plus `Compare` (four at most, a notice
  after that); the "As of" date asks the server for the record on that day and shows a banner.
- `src/Page/EmployeeTerminate.elm`: a `Modal` with its own model, opened from a `Menu` item with
  `Menu.triggerId` so focus goes back to the button; its `Out` (`Terminated | Expired | Stay`) lets the
  record page refresh. The server message for a missing successor lands on the successor field.
- `src/Page/Employee.elm` stays under 800 lines by handing views to modules that take the page's messages as
  arguments: `Page/EmployeeActions.elm` (the Actions `Menu`, by permission; its id `employee-actions-<id>` is
  the trigger's DOM id the browser test uses) and `Page/EmployeeActivity.elm` (Activity tab, onboarding card).
- Every text of these pages is in `Copy/Employee.elm`, a function per text with the locale last, not `Ui.pick`.
- Browser: `J1 Promote`, `J2 Time travel`, `J2b History ?record=`, `J12 Terminate`.
  The fifth-tick refusal in Compare is not tested: no seeded employee has five job records.

## Open

- Leave screens: Inbox and Leave requests (S11a). My time off, Request time off and Leave request are built (S10).
- Screens for decisions, the approval flow and the absence calendar (S10, S11a, S11b).

## S5 status (server)

Effective-dated job and pay records, field access by group, termination and roll-forward are built on the server (see
SPEC.md, "S5"). Routes added: `GET /employees/{id}/records|reports|change-preview|trail|access-log`,
`POST /employees/{id}/changes`, `DELETE /employees/{id}/changes/{recordId}?kind=job|pay`,
`POST|DELETE /employees/{id}/termination`; `POST /employees` is the hire wizard's route (S18a, `employee.create`) and `GET /locations` feeds its pick list.
Full seed (measured 15 Dec, one run): 3 650 employees, 46 departments, 8 locations, 7 578 job and 8 842 pay records,
4 422 emergency contacts, 4 540 access-log rows, about 6 s to start, 11 MB database. Seed version 2: delete
`data/people.sqlite` before the first demo.

## S10 status (time off, client)

My time off (`/leave`), Request time off (`/leave/new`, `/leave/requests/:id/edit`) and Leave request (`/leave/requests/:id`) are built on
the S9a/S9b server. Holidays are computed per year for NO, SE, DK and GB (seed: previous year and three ahead). A 409 on an edit shows
the conflict resolver; sick leave ("Register absence") shows the self-certification count. Browser J4 asserts the exact cost (4 working
days for 17 to 21 May 2027 in Copenhagen) and J4b the conflict card. A database seeded before S10 lacks DK holidays: delete `data/people.sqlite*`.

## S11a status (inbox and leave requests, client)

`/inbox` (approvals work queue, keys a x u e) and `/leave/requests` (all requests, saved views, bulk approve) are built on
`GET /api/inbox` and `/api/saved-views`. Browser file `scripts/browser-leave.test.mjs` covers J3, J6, J17, J19 and the bulk approve with one
refused row and "Select all N matching" over 30 waiting requests (the server applies the filter). The Inbox and the request page draw one
shared request view (`Ui/Leave`, with the approval flow and override rows); the default of a shared view is stored per user. Left: CSV (S11b).

## Leave: the year and the volume (S9c)

- Postings through `postDay` (server/ledger_year.go), called one day at a time by roll-forward, the seed and the backfill: grants on 1 January or the hire date, monthly accruals, the year end on 1 January (`carry_over` to the cap, `expired` for the rest, also for types with no cap), carry expiry on the policy's day (`carry_expired`, counted from `leave_days`). `on_leave` follows an approved leave of 30+ days.
- Routes: `GET /api/leave/balances` (people first, 25 a page; sorts name, number, department), `POST /api/leave/adjustments` (note required, multiples of 50), `GET /api/leave/year-end-preview?year=&employee=me|id` (without employee: company totals for `leave.manage`).
- Full seed measured (Windows, shared machine, one run): about 13 s, 21 000 requests, 110 000 leave days, 65 000 ledger rows, 40 MB. The plan's 51 000 requests did not fit 15 s; the cut of plan 3.4 was applied (leave history 18 months back instead of 24, vacation up to 7 months ahead, longer and fewer absences) and the seed asks for a 400 MB page cache in its one transaction. `TestFullSeedLeaveVolume` (not in -short) checks 100 000 days, 15 s and 80 MB.
- "My time off" shows the year-end line from 1 November to 31 December (the server says `window`); browser case `browser-yearend.test.mjs` runs with `--clock 2026-12-14`.

## Live updates and notifications (S16, 16 Dec 2026)

- **Ticker** (`server/ticker.go`, only with `--simulate`): a step makes the request a person would make, in the
  process and through the real routes, as the HR account's one-minute session, so every rule holds (leave rules, approval
  chain, ledger, notifications). The audit rows of a step are renamed to the user "System". The kinds are weighted:
  vacation request 40, a decision on a request that has waited a day and was not changed in the last 10 minutes 25 (nine in
  ten approve), sick day 15, onboarding task done 12. Left for their slices: a review form submitted (S19), a hire (S18a), a
  resignation, checklist runs (S17).
- **`GET /api/changes?since=<audit id>`**: `{latest, entities, unread, newestNotification}`. Entities are `employee`,
  `leave`, `checklist`, `review`, `notification`. The client asks every 10 s while the tab is visible and Live is on; the
  Live mark in the header pauses it (no request while paused). Home, the Directory, Leave requests and the Inbox ask again
  and keep their rows, scroll, drawers and selection; a form or a request page with a draft is never refreshed.
- **Bell** (`src/Live.elm`): an icon `Button` in `Indicator.count` opening `NotificationCenter` in a `Popover`. Read and
  dismissed state is on the server (`GET /api/notifications`, `POST /api/notifications/read`,
  `POST /api/notifications/{id}/dismiss`), so it survives a reload; the count is in the bell's accessible description
  and no mark is drawn at zero.
- **Roll-forward notifications**: probation ends in 14 days (to the manager) and work anniversaries (to the person), for each
  day the server moves over; a gap over 31 days tells only about the last 31.
- **Seed** version 7: 30 notifications in the small seed, 3 000 in the full one, made from the newest decided and pending
  requests. A database seeded under version 6 has none until it is re-seeded.

## Speed and deploy (S25)

Budgets: COMMON 2.6. Measured by the orchestrator with `node scripts/perf.mjs --no-fail` on 2026-12-17
(full seed, quiet machine), median ms (worst of the runs), before the fix of the absence report:

| ms (worst) | budget | what |
|---|---|---|
| 168 | 2000 | server start on an existing database (first start with seeding: 27.6 s) |
| 270 | 1500 | sign-in request |
| 7 (8) / 17 (20) / 7 (9) | 100 / 250 / 250 | employees: page 1 (3650 rows) / last page / q=lund |
| 15 (16) / 236 (274) / 29 (61) | 100 / 250 / 250 | leave requests: page 1 (21253 rows) / last page / q=lund |
| 54 (105) / 28 (36) / 58 (76) | 100 / 250 / 250 | leave balances: page 1 (3076 rows) / last page / q=lund |
| 2-3 (4) | 100 / 250 | audit log (4 rows), all three |
| 6 (10) / 7 (13) / 4 (6) | 100 / 250 / 250 | checklists (243 rows) |
| 6 (6) / 6 (6) / 7 (9) | 100 / 250 / 250 | departments (46 rows) |
| 3 (4) / 3 (4) / 2 (3) | 100 / 250 / 250 | users (9 rows) |
| 54 (60) | 300 | leave balances for 2025 |
| 30 (49) | 300 | leave calendar, one month |
| **522 (539)** | 300 | absence report, 24 months: OVER, closed below; **81 (83)** after the fix (orchestrator, `node scripts/perf.mjs`, full seed, quiet machine, 2026-12-17 18:45Z: "All within budget"; workforce report 73, home block team 69) |
| 255 (318) | 300 | workforce report, 24 months |
| 11 (14) / 25 (28) | 300 | department tree / as of 2026-01-01 |
| 3 / 26 / 57 / 2 / 12 / 2 | 300 | home blocks me / company / headcountByMonth / hiresAndLeavers / byDepartment / activity |
| 264 (276) | 300 | home block team (manager) |
| 16 (20) / 33 (40) / 2 (2) | 300 / 300 / 100 | inbox / search "lund" / changes poll |

The absence report was over budget because `possibleDays` walked every day of every month for every person
(3 650 people x 24 months) and the sick days were read row by row and parsed in Go. Now the weekday counts of
each month are made once and summed per distinct work pattern (only people hired or leaving inside a month are
counted day by day, `possibleByMonth`), and the database sums the sick days by month and weekday. The numbers
are unchanged (`TestPossibleByMonthMatchesPerDayCount` compares with the day-by-day count, including partial
first and last months; `TestAbsenceRateDefinition` is unchanged and green). Full-seed Go test
(`TestListBudgets`, loaded machine): 333 ms before the SQL step, 208 ms after (budget 300). `perf.mjs` itself
could not be re-run by the lane: its server start timed out (300 s) on the loaded machine while seeding.
The lane ran the
three full-seed Go tests once (`go test ./server -run "TestFullSeedNumbers|TestListBudgets|TestDefaultListsUseIndexes" -count=1`,
skipped by `-short`; they share one database built in a temporary directory), on a loaded shared machine:
the full seed has 3 650 employees, 21 267 leave requests, 111 760 leave days and 16 598 history rows, seeds
in about 23 s and the server starts on the finished file in 55 to 85 ms (budget 2 s). Every list answers
page 1, last page and a search within the test's 500 ms; the slowest were `/leave/requests` last page
(about 180 ms), `/reports/absence` over 24 months (about 400 ms then, fixed above) and `/me/home/team` (about 180 ms).

Migration 11 (`performance`) adds three indexes: `leave_requests(employee_id, kind, status, start_date)`
(the planner used `leave_status` and read every approved request from the cut-off on: the balance cards cost
60 ms a person, 2.5 s a page of /leave/balances; now under 100 ms a page) and two covering indexes on
`leave_days` for the absence report. `TestDefaultListsUseIndexes` checks the plans: no default list scans a
table over 5 000 rows without an index. `/leave/balances` pages the people first (`employees` by
`employees_hire` with a temporary b-tree over 3 650 rows, then the ledger and pending requests of those 25 people
by `employee_id`; the ledger is never scanned). Request bodies are capped at 1 MiB by klar-go
(`TestRequestBodyCap`).

Deploy: `npm run build`, then `go build -o <dir>/people ./server`. The client files are embedded
(`public/embed.go`), so the one binary serves them; a database is created beside it (`--db`), and `--public public`
serves the files from disk instead. People binds to a loopback address only, behind a reverse proxy that
terminates TLS. Delete `data/people.sqlite` before the first demo if it was seeded by an older version.
