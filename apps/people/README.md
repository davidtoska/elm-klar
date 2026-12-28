# People

An HR system for a company of about 3,000 employees: who works where, for whom and for what
pay, on any day; time off with a ledger; approvals; reviews with calibration; onboarding;
salary bands and the yearly pay round; and for each person only the fields their role allows.
Built with Elm, Klar, Go, `klar-go` and SQLite. [SPEC.md](SPEC.md) has the users, screens,
rules, data model and journeys; [FINDINGS.md](FINDINGS.md) what using Klar was like.

All screens of the plan are built, in English and Norwegian. "Open" at the end lists what is
over a budget.

## Run

**Before the first start on a database from before 27 December 2026, stop the server and copy the file** (`data/people.sqlite`, and the
`-wal` and `-shm` files beside it when they are there). Migration 19 moves what klar-go keeps now into its tables and drops the
application's own; an older build cannot open the file afterwards.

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

If `data/people.sqlite` was seeded by an older version, the start says so and changes nothing:
delete the file for the new company. The seed version is now 16.

## Demo users

All data is fictional. A new account gets a one-time password, which opens nothing but the page
where the person chooses their own; it is changed later in Settings, and an administrator can
make a new one-time password under Users. It is shown once: the server does not store the answer it is in. Passwords are stored as salted PBKDF2-SHA256 hashes.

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

"Switch demo user" in the account menu changes person without signing out (only with `--demo`).

## Guided tour (five minutes)

Start with `node scripts/run.mjs --port 0 --db <a new file> --clock 2026-12-14 --simulate` to get the dates
below; without `--clock` they follow today. `scripts/browser-tour.test.mjs` does the same steps.

1. Sign in as `hr`. Home shows headcount, joiners, leavers, the sick-leave rate and who is away;
   within seconds a new line comes into "Latest activity" by itself.
2. Ctrl+K, "nyg", choose Ingrid Nygaard. "Job and pay": her place in the band, and a promotion
   scheduled for the first of next month.
3. Ctrl+K, "jonas berg". Actions, "Change job or pay": a promotion from next month with a salary
   over the band is refused until "Outside the band" is ticked. Save: it is scheduled.
4. Ingrid's "History": tick two job records to compare them, and set "As of" to a day last year.
5. Organization, "By reporting line", "As of" the first of next month: the banner lists both moves.
6. Switch to Maja Lunde. "Request time off", 17 to 21 May 2027: 4 working days, because Monday
   is a holiday, counted against the projected balance of 2027. Send.
7. Switch to Henrik Solberg. Inbox: `a` approves, Undo takes it back, `a` again. The absence
   calendar of May shows it.
8. As Henrik, open Maja's "Job and pay": the pay is "Restricted", with the permission it needs.
9. Switch to Tor Halvorsen. Roles: tick "See the team's pay" for managers, look at the preview,
   save. Henrik now sees the pay, and Maja's "Who has seen my data" lists him.
10. Switch to Kari Moen. Reviews, "H2 2026", Calibration: change two ratings, the distribution
    follows, save.
11. Onboarding and offboarding: search for Sofie Dahl and open her checklist. Her two open tasks
    are her own. Switch to Sofie, fill in the bank account, accept the handbook:
    the stage is done and the next one opens.
12. Settings: Norwegian, dark, compact. Everything follows, also after a reload.

## The demo company

The seed is deterministic for a given day (`--clock` or today). Seed text (job titles,
department names, notes) is English in both languages. Employee numbers are `10000 + id`.

| | `small` | `full` |
| --- | --- | --- |
| Employees (with starters and leavers) | 66 | 3,650 |
| Leave days / leave ledger | at most 600 rows in any main table | 109,367 / 64,730 |
| Review ratings / review forms | | 54,305 / 27,645 |
| Leave requests / history | | 20,557 / 16,778 |
| All tables together | | about 393,000 rows, 57 MB |

The same people are in both sizes:

| Number | Who | Why |
| --- | --- | --- |
| 10001 | a name of 120 characters | layout |
| 10002 | Siân O'Brien-Åsheim | letters and an apostrophe |
| 10003 | every optional field empty | empty states |
| 10004 | unpaid, salary 0 | pay without an amount |
| 10005 | 210 history rows, 9 job records | a long history |
| 10006 | aged 61 | the extra week of vacation |
| 10007 | works Monday to Wednesday | part-time leave |
| 10008 | London | carried days that expire on 31 March |
| 10010 | Ingrid Nygaard | promotion scheduled for the first of next month, pay inside the band |
| 10011 | Jonas Berg | 4 % under the band maximum, nothing scheduled |
| 10020 | Maja Lunde (`employee`) | reports to Henrik; a pending request in two steps |
| 10021 | Henrik Solberg (`manager`) | 8 direct reports |
| 10027 | Sofie Dahl (`newhire`) | starts in 9 days, onboarding with two open tasks of her own |
| 10028 | Olav Strand | a deactivated account |

Other edge cases: a leave request whose reason starts with `=SUM(` (the CSV guard), a pending
request that starts today, a person who leaves next week, a run that waits for the probation
decision, one person in each state (starting, active, on leave, leaving, terminated).

The audit log is seeded with the leave requests and decisions of the last 120 days (about 2,600
rows in the full company); older events are in the records and their history. The log is never
pruned.

## Test and verify

```sh
npm test             # go test ./server: rules, permissions per role, routes, seed, plans, budgets
npm run test:elm     # elm-test --offline
npm run test:browser # 27 files, one server and one browser each, one after the other
npm run verify       # build, Go, Elm, browser
node scripts/perf.mjs --no-fail   # the speeds below, on a full seed of its own
```

`go test ./server -short` leaves out the tests that seed the full company. Browser files start the
server on port 0 with the small seed, a database in a temporary folder and
`--clock 2026-06-10T09:00:00+02:00`; run one with `node --test scripts/browser-leave.test.mjs`.

## API in short

JSON under `/api`, session in the `people_session` cookie (HttpOnly, SameSite=Strict). `GET /api/health`
needs no session. Moments are Unix milliseconds, days `YYYY-MM-DD`. Lists answer
`{items,total,page,pageSize}` and take `page`, `pageSize` (1 to 200), `sort`, `dir`, `q` and filters.
Errors are `{code,message,fields}`, in the language the person has stored, else in the one of `Accept-Language`. Every write except sign-in needs an
`Idempotency-Key`. klar-go serves two parts itself: `PUT /api/preferences`, and the bell (`GET /api/notifications`,
`POST /api/notifications/read` and `/dismiss` with `{ids}`, own rows only). Six roles and their permissions are in `server/roles.go`; an administrator
edits the grants. SPEC.md has the routes.

## Layout

- `server/`: Go on `klar-go` (sessions, passwords, idempotency, preferences, notices, audit writes, paging,
  static files).
  `main.go` (flags), `store.go` and `migration*.go` (the schema), `routes.go` (one line per route),
  `roles.go` (permissions), `access.go` (what a person may see of another), one file per subject
  (`changes.go`, `leave_rules.go`, `ledger.go`, `approvals_decide.go`, `reviews.go`, `checklists.go`, `pay.go`,
  `merit.go`, `proposals.go`, `sick.go`, `reports.go`, `equality.go`, `documents.go` ...), `messages.go` and
  `audit_nb.go` (Norwegian), `ticker.go` (`--simulate`), `seed*.go`.
- `src/`: `Main.elm` (session, shell, palette, notices), `Pages.elm` (which screen, which messages),
  `Route.elm`, `Navigation.elm`, `Palette.elm`, `Live.elm` (polling and the bell), `Context.elm` (what a page
  gets and answers), `Transport.elm` (the one module that sends; the library's `Klar.Api` makes the requests,
  reads the answers and keeps the `Idempotency-Key`s), `Api.elm` and `Api/` (uploads, lists, decoders), `Copy.elm` and `Copy/` (texts), `Ui.elm` and `Ui/`
  (views that screens share), `Page/` (one module per screen with its own model, update and view;
  `Page/ListViews.elm` is the saved views of the two lists that have them).
- `public/`: `boot.js` (preferences before the first frame), `print.css`. `scripts/`: tests and tools.

How some of it works:

- **Leave is a ledger** (`ledger.go`, `ledger_year.go`): grants, accruals, carry-over, expiry, taken and
  returned days are rows, posted one day at a time by `postDay`. The preview, the cards and the write
  use the same `checkLeave` and `availableFor`.
- **Live updates**: the client asks `GET /api/changes?since=` every 10 s while the tab is visible and Live
  is on, and only the lists that changed are read again; a form with a draft never is.
- **A write and its key.** A write that must not run twice keeps its key until it is answered (`Api.write`), so trying
  again is safe. What can be done, undone and done again says what the person saw: the `version` of the record, the
  `event` (the newest audit row of the request, `server/events.go`), or the phase or step it was asked at. Without
  that the second approval after an undo could be answered as the first, and nothing would happen. A dialog that is
  opened again is a new wish (`Klar.Api.newKeys`). A press that sets a state takes a new key each time (`Api.writeAnew`):
  the grants of the roles, moving a department, acknowledging a review, the saved views. After a failure the page
  reads the record again, for the write may have gone through.
- **Who the page belongs to.** A session that ends keeps the page and its draft for the same person. Anybody else, and
  a sign-out or a demo switch, starts with empty pages, and what was asked for before is dropped (`Main.elm`).
- **The ticker** (`--simulate`) sends the requests a person would send through the real routes.

- **What a page offers is what the server allows.** `GET /api/employees/{id}` has `can`: what the reader may open
  or start for that person (time off, reviews, activity, absence, a proposal, the confirmation), by the
  rules of the routes. Tabs, buttons and the forms behind an address read it, so nobody
  fills in a form that cannot be saved. Payroll has "Change pay" on the record and no job fields.
- **Undo.** A scheduled change is cancelled from the record, a last day is undone there
  (`DELETE /api/employees/{id}/termination`), and a sick-leave follow-up that was marked as done opens
  again with `POST /api/leave/follow-ups/{id}/reopen`. The records of a hire cannot be cancelled.
- **A confirmation of employment** is printed only for somebody who is employed today, by the person,
  a manager above and HR or payroll; what the reader may not see is left out.
- **A salary in DKK, SEK or GBP** is compared with the NOK band converted at `fx_rates`; the page says so.
- **Permissions have names.** `Copy/Permission.elm` and `permissionTable` hold the same names in both
  languages (a test compares them); a key such as `audit.view` is never shown.
- **The outcome of a probation** is asked about before it is saved, with the person and what follows, and stands
  on the checklist afterwards with who chose it and when. It cannot be changed. Tasks that come again after
  "Extended" count their days from that day.
- **The search of the audit log** finds the words that stand on the page, in the language of the reader (the trail is
  stored in English): `people_trail_en` and `people_trail_nb` in `server/audit_nb.go` are functions of the database.
- **An audience** is what the query of the employee list can say: all of the conditions, each with one or more values.
  A cycle with an unfinished condition, or with "Any" over several fields, is not saved.

## Patterns

The files to copy from when an application needs the same kind of page:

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
- `src/Ui/Conflict.elm`: a form or dialog whose save met a newer record. The 409 carries the record as it is now
  (`Api.current decoder failure`); `merge` keeps what was typed, takes the rest from the server and lists what is new, and the
  next save has the new version (`Page/Org.elm`, `LeavePolicies`, `Users`, `ReviewForm`, `ReviewCycleForm`).
  `src/Ui/SheetConflict.elm` does the same for a `DataGrid`: the cell both changed is marked, "Keep my values" or "Use the new
  values" (`Page/Calibration.elm`, `PayBands`, `PayRound`). A rule over several cells of a row is
  `src/Page/PayBands/Order.elm`: checked on Save, and again after each change of the rows it marked. `ConflictResolver` stays for the two long forms.
- `src/Ui/Discard.elm`: "Discard the changes?" before a dialog or a drawer with typed changes closes
  (X, Escape, the backdrop and Cancel). `LeaveGuard` asks only when the address changes.
- `tests/FormsTest.elm` (`Form.Check.roundTrip`), `tests/AccessTest.elm` (what a decoder gives per access).
- Browser: `C6 Conflict`, `C7 One write`, `S6 Contacts`, `S6 Record` in `scripts/browser.test.mjs`;
  every other kind of conflict in `scripts/browser-conflict.test.mjs`.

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

## Against the bar

Measured 24 December 2026 on a shared machine at 70 to 90 % load.

| | Bar | People |
| --- | --- | --- |
| Routes with their own content | 24 | 46, sign-in, and Not found and No access |
| Code without tests | 18,000 | Elm 39,000 lines, Go 19,700 lines, Go tests 8,300 lines |
| Rows, full seed | 120,000 in all, 50,000 in one table, three over 5,000 | 393,000, 109,367, eleven |
| Full seed | 15 s, 80 MB | 57 MB; 5 to 17 s depending on the load, see "Open" |
| Small seed | 600 rows, 1 s | at most 600; about 0.3 s |
| Roles, permissions, demo users | 4, 12, 6 | 6, 32, 8 and a deactivated one |
| Go tests | 60 functions, 70 % coverage | 253 functions, 81.0 % with `-short` |
| `go test -short` | 60 s with other work running | 47 to 113 s depending on the load, see "Open" |
| elm-test | 15 | 193 |
| Browser cases | 22 | 164 tests in 27 files, 9 to 17 minutes in all depending on the load, see "Open" |
| Languages | client and server | both; the audit trail too |
| klar-lint | 0 errors, 0 warnings | 0, 0 |
| Largest Elm module / Go file | 800 / 600 lines | 800 / 594 |
| Klar modules in use | 85 | 98 |
| `main.js`, optimized, not minified | 3.5 MB | 7.1 MB, see "Open" |

Speeds, `scripts/perf.mjs` on the full seed, median of 7 (budget), at about 90 % load:

| What | ms |
| --- | --- |
| Start on an existing database | 324 (2,000) |
| Sign-in request | 421 (1,500) |
| Employees: page 1 / last page / search | 14 / 54 / 16 (100 / 250 / 250) |
| Leave requests: page 1 / last page / search | 11 / 11 / 62 (100 / 250 / 250) |
| Leave balances: page 1 / last page / search | 82 / 100 / 86 (100 / 250 / 250) |
| Audit log, checklists, departments, users: page 1 | 3 to 7 (100) |
| Absence report / workforce report, 24 months | 164 / 93 (300) |
| Inbox / search "lund" / changes poll | 141 / 42 / 4 (300 / 300 / 100) |
| Absence calendar, one month / department tree as of a day | 31 / 45 (300) |
| Home, the slowest block | 77 (300) |

What the speed rests on: no default list scans a table over 5,000 rows without an index
(`TestDefaultListsUseIndexes`; the database has no statistics, so a few queries name their index); deep
pages find the ids first and then read the 25 rows; reports group by ids before they look up names. The
seed is one transaction on one connection, prepares each statement once (`seed_stmts.go`), writes
requests, days and approvals 60 rows to a statement (`seed_batch.go`), makes the
indexes after the rows (`seed_indexes.go`), and writes with the foreign keys off
(`seed_tx.go`; `TestSeedReferencesHold` checks every reference).

## Deploy

`npm run build`, then `go build -o <dir>/people ./server`. The client files are embedded, so the one
binary serves them; the database is made where `--db` says. People binds to a loopback address only,
behind a reverse proxy that terminates TLS.

## Open

- After the move to the improved library (25 December 2026) every part of `verify` passed run by itself: `go test -short`,
  143 elm-test cases and the 25 browser files (123 cases, 8 min 38 s), each file alone.
- `npm run verify` passed in one go on 24 December 2026 (20 min 44 s: Go suite 188 s, 142 elm-test cases,
  122 browser cases) on a machine with other work running. No quiet machine has been available.
- `TestFullSeedLeaveVolume` (15 s) still fails on some runs while the machine is busy. Run alone the seed took
  7.1 s at 28 % load, and 12.1, 14.6 and 16.5 s in three runs in a row with other work running, the last one over
  the budget; one run in the suite took 24.7 s. It is processor time on one core, spread over many small steps.
- `go test -short` is over its 60 s on a busy machine: 47, 79 and 99 to 113 s have been measured.
- All browser files together take 9 to 17 minutes, against a bar of 6 minutes.
- `main.js` is 7.1 MB before minifying; Klar itself is most of it.
- `TestListBudgets` can fail at the absence report when the whole suite runs on a busy machine
  (538 ms against 500); alone it passes (112 ms).
