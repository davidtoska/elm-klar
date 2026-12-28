# People: specification

Rewritten from the plan in S3b (14 Dec 2026). The plan is `.autobuild/apps/people.md`; this
file says what is true of the code now and marks each screen `built` with the slice that built it.

People is the HR system of record for **Nordvik Group AS**, a fictional software and
logistics company of about 3 000 employees in Oslo, Bergen, Trondheim, Stockholm and London.
It is a Klar consumer: an Elm client on public Klar modules only, a Go `net/http` server and
SQLite (`modernc.org/sqlite`). Business rules live in Go; the client shows state and reports
server problems per field.

## Product

Who works where, for whom and for what pay, what was true on an earlier date and what is
planned for a later one; time off with balances that can be audited row by row, approval
chains and an absence calendar; review cycles with calibration; onboarding and offboarding
checklists; salary bands and a yearly pay round; and each person sees only the fields their
role and their relation to the employee allow. All of it is built.

## Roles and permissions

One role per user. Being a manager for record rules is derived (direct or indirect reports),
not a role.

| Role | Demo user (`@people.example`, password `people-<name>-1`) | Who |
| --- | --- | --- |
| `employee` | `employee` (Maja Lunde), `newhire` (Sofie Dahl, starts in 9 days) | everyone without another role |
| `manager` | `manager` (Henrik Solberg, 8 direct reports, one is `employee`), `director` (Astrid Haugen, his manager) | people leaders |
| `hr` | `hr` (Kari Moen) | HR partners |
| `payroll` | `payroll` (Erik Lindqvist) | pay, bands, exports |
| `auditor` | `auditor` (Priya Shah) | read-only |
| `admin` | `admin` (Tor Halvorsen) | users, roles; every permission, locked |

`deactivated@people.example` (Olav Strand) is a ninth account with `users.active = 0`: it
cannot sign in and a session it had stops working at once.

32 permissions (`server/roles.go`, `permissionTable`). Default grants are in `defaultGrants`
and are inserted by migration 4 into `role_permissions`; `TestDefaultGrantsMatchMigration`
proves the two agree. The grants are cached in the `Server` and reloaded after
`PUT /api/roles/grants`. `admin` is locked (422 `roleLocked`); every role keeps
`directory.view` (nearly every route needs it). The names: `directory.view`,
`profile.editOwn`, `personal.viewTeam`, `personal.viewAll`, `personal.editAll`,
`employment.viewAll`, `employment.propose`, `employment.change`, `compensation.viewTeam`,
`compensation.viewAll`, `compensation.change`, `bands.manage`, `employee.create`,
`org.manage`, `leave.request`, `leave.viewTeam`, `leave.viewAll`, `leave.approve`,
`leave.override`, `leave.manage`, `calendar.view`, `reviews.participate`, `reviews.manage`,
`checklists.work`, `checklists.manage`, `documents.manage`, `reports.view`,
`reports.compensation`, `audit.view`, `export.csv`, `users.manage`, `roles.manage`.

Record rules inside handlers use permissions, not role names: `leave.viewAll` or
`leave.viewTeam` for the scope of leave lists, `leave.override` to act for others,
`reviews.manage` for all reviews, `checklists.manage` for all onboarding, `reports.view` for
company figures on the dashboard (others get their team), and the field groups of an
employee by `personal.*` and `compensation.*` with the self and direct-report relation.
Routes that everyone may call but that are scoped per record name `directory.view`.
The account menu always has Settings; under `--demo` it can also switch demo user (`POST /api/demo-session`).
A sign-out the server did not carry out keeps the page and says that the person is still signed in.

## Screens

Every screen of plan section 4 is built, in both languages. All routes of the navigation, and the
screens of one thing under them, are swept by the browser cases C9 (Norwegian), C10 (dark and
compact) and C14 (390 px); C3 opens every navigation entry of HR and of the administrator.

| Screen | State |
| --- | --- |
| Onboarding and offboarding (`/checklists`, `?kind=offboarding`) | built (S17, 17 Dec 2026: `Page/Checklists.elm`; `Tabs` over one `ServerList` of the running checklists with person, first or last day, stage, `Progress`, overdue badge and the owner and date of the next task; search, sort, pages and the tab are in the address, and the number on a tab is every running checklist of its kind; no saved views) |
| Checklist (`/checklists/:id`) | built (S17: `Page/Checklist.elm`; Tasks tab by stage with the kind of each task (tick, fill in, read and accept), skip with a reason in a `ConfirmDialog`, the decision as buttons; Process tab, for `checklists.manage`: one `WorkflowNode` per stage with who works on it and the server's status and visits; both tabs mark the same active stage) |
| Sign in | built (S4a: own page module, demo users as a list, language control) |
| Home (`/`) | built (S13a, 16 Dec 2026: `Page/Home.elm` with `Page/Home/Tiles.elm`; each block is its own `Remote` from `GET /api/me/home/{part}` with its own retry; "My time off", "My tasks" (a new hire gets the first-day facts and the onboarding `Progress`), "My scheduled changes" for `leave.request`; "My team" client-mode `Table` for `leave.viewTeam`; six company tiles that are links, three charts each with a visible table of the same numbers (headcount by month, hires against leavers, headcount by level-1 department as a donut whose segment opens the Directory filtered) for `reports.view`; "Latest activity" `Timeline` of the last 15 audit rows for `audit.view`. The old `/api/dashboard` is deleted) |
| Search (`/search?q=`) | built (S13a: `Page/Search.elm`, `SearchInput`, people, departments and leave requests, at most ten each, the text in the address, the match marked with `Search.highlight` in a second text because a `ListItem` title is plain text) |
| Shortcuts and palette | built (S13a: `Palette.elm` holds the shortcut list: Mod+K, `?` (`ShortcutHelp`), `g h`, `g i`, `g p`, `g o`, `g r`, `g l`, `n l`; palette sections Go to, Actions, People, Departments, Leave requests, All results, Recent (last five picked records). `g c` (S11b, with `calendar.view`). Not yet: "Register sick day" and "New hire" actions (S28, S18a), `/` for list search) |
| Directory | built (S4b: `ServerList` with the filter bar - state, department with sub-departments, location, employment type, level, hired between - the query in the address, `?managerId=` as a removable tag; S8b, 16 Dec 2026: saved views on the server (`?list=directory`, four shared and locked: Starting soon, On probation, Leaving, My reports - the filter bar has the fields "Reports to: Me" and "Probation" for them), bulk "Change manager" and "Move to department" for `org.manage` in `Page/Directory/Bulk.elm` with an effective date, and a CSV button for `export.csv`) |
| Employee record (/people/:id, /:id/job, /:id/activity) | built (S6, 15 Dec 2026: Page/Employee.elm, tabs as addresses, manager chain as Breadcrumbs, Restricted rows naming the permission, scheduled changes, direct reports with the Directory link, records tables, trail on AuditLog, Who has seen my data; the Time off, Reviews and Documents tabs came with S11, S19 and S18b; S17: the Overview tab has a Checklists card that opens the runs) |
| Edit personal details (/people/:id/edit) | built (S6: Page/EmployeeEdit.elm, sections, up to three emergency contacts as Spec.rows, bank account as MaskedInput, LeaveGuard, 409 with ConflictResolver, one write per press, the draft survives a new sign-in; job and pay edits return in S7) |
| Change job or pay (/people/:id/change) | built (S7: Page/EmployeeChange.elm, kind and date, `Diff.fields` of what will change, the scheduled-change alert with "Cancel it and continue") |
| History and compare (/people/:id/history) | built (S7: Page/EmployeeHistory.elm, "As of" with a banner and "Back to today", `Timeline` of field changes with the change as a `Diff`, `Compare` of two to four ticked job records with "only differences"; `?record=` in the address is not done) |
| End employment (dialog on the record) | built (S7: Page/EmployeeTerminate.elm, last day, reason, successor with server search, the scheduled changes that will be cancelled; the record's Actions menu and the cancel of a scheduled change are on Page/Employee.elm) |
| New hire (/people/new) | built (S18a, 16 Dec 2026): `Page/NewHire.elm`, a `Form` of four steps (Person, Job, Pay, Review) with `Form.stepper` and `Form.stepBody`; `POST /employees` (`employee.create`) creates the person, the first job and pay records (reason `hire`, from the start date), a history row, an audit row and the vacation grant in one transaction; all field problems come back at once and the form goes to the first step that has one (a duplicate email returns to step 1); one `Idempotency-Key` per body and a second press is ignored while one runs. Not built: the Onboarding step (no checklist templates until S17), `TreeSelect` for the department, `MaskedInput` for the bank account, the band shown beside the salary (the server refuses outside the band until the box is ticked) |
| Employment confirmation (/print/confirmation/:id) | built (S18a): `Page/PrintConfirmation.elm`, drawn by `Main` without `AppShell` and in light mode (`Shell.printLight`), `public/print.css`, the Print button calls the `printPage` port of `Ports.elm`; "Print confirmation" opens it in a new tab from the record |
| Not found, No access | built (S4a: StatusPage; No access names the permission) |
| Organisation (`/org`, `/org/:id`) | built (S8a, 16 Dec 2026): `Page/Org.elm` (update) with `Page/Org/State.elm`, `Page/Org/View.elm`, `Page/Org/Nodes.elm`, `Page/Org/Form.elm`; one `Tree` in a `Splitter` over "By department" and "By reporting line" (lazy reports), "As of" with the planned-moves banner (`Diff.fields`), department dialog, move with `TreeSelect`, close with `ConfirmDialog`; each person shows everyone below as the count and a badge Starting, Leaving or No successor (`GET /employees/{id}/reports` answers `belowCount`, `status`, `noSuccessor`); when the splitter is narrower than 720 px the panes stack (`Splitter.stackBelow`); partial: the top person of the reporting line has no badge (the tree answer has no status) |
| Departments, department detail | built (`/departments/:id` opens `/org/:id`) |
| My time off (/leave), Request time off (/leave/new, /leave/requests/:id/edit), Leave request (/leave/requests/:id) | built (S10: cards and ledger, form with live server preview, self-certification count for sick leave, ConflictResolver on a 409 edit, approval flow, cancel, comments, trail); year-end line from 1 November (S9c, 16 Dec 2026); the certificate of a sick leave is attached on the request (S18b) |
| Equality statement (/reports/equality), printed (/print/equality/:year) | built (S21b: `reports.compensation`) |
| Documents (/documents), the Documents tab (/people/:id/documents) | built (S18b: `documents.manage` for every person's papers with category and expiry filters, upload and delete; own papers with `directory.view`, own upload with `profile.editOwn`) |
| Live mark and the bell (every screen, S16, 16 Dec 2026) | built: `Live.elm`, `Copy/Live.elm`, `Klar.Api.inbox`; polling of `/api/changes` every 10 s with a pause, `NotificationCenter` in a `Popover` on an `Indicator.count` bell, where a notice can be marked as read or dismissed; the roll-forward writes probation and anniversary notices; a `--simulate` ticker (`server/ticker.go`) |
| Leave requests list, Inbox | built (S11a; S11b adds the CSV button: `GET /api/leave/requests/export.csv`, `export.csv`, the list's own filters and scope, UTF-8 BOM, one line per request so `total` + 1 lines, an audit row `export.csv`) |
| Headcount and turnover (`/reports/workforce`) and Absence (`/reports/absence`) | built (S13b, 16 Dec 2026: `Page/ReportWorkforce.elm`, `Page/ReportAbsence.elm`, `Api/Reports.elm`, server `reports.go`; `reports.view`, others see No access. Workforce: `DateRangePicker` (default 24 months) and a department/location split; `Chart.combo` (hires and leavers as bars, headcount on the second axis), rolling 12-month turnover `Chart.line`, voluntary against involuntary stacked `Chart.bar`, leavers by reason `Chart.donut`, three `Stat` (headcount, turnover, left within 12 months of hire), a `Table` by month and one by group with `exportCsv`. Absence: sick-leave rate line, weekday x month `Chart.heatmap`, `Table` by department with `groupBy` type, tiles for rate, spells per person and share with a certificate. Every chart has `Chart.showTable`; the definitions are printed under the charts in both languages. Navigation entries for `reports.view`) |
| Absence calendar (`/leave/calendar`, `?month=2027-02`) | built (S11b, 16 Dec 2026: `Page/AbsenceCalendar.elm`; "Matrix" is a client-mode `Table`, one pinned name column and one `custom` column per day (a `Badge` with the first letter, the full text in `title` and `aria-label`, outline when pending, a muted dash on weekends and public holidays of the person's country), a footer per day with the people away, page size 100 so no row is cut, a coverage `Alert` from the server; scope select My team / My department / (with `leave.viewAll`) each department; previous and next month refetch with the scope kept; "Month" (`TimeGrid.month`, read-only, all-day events, tentative when pending) for My team only. A row (or its menu item "Show absence") and an event open a `Drawer` with the request link, or only name and dates where the request is not the viewer's. Deviation: a row opens the drawer, not each cell) |
| Reviews (`/reviews`), Review cycle (`/reviews/cycles/:id`, `/new`, `/:id/edit`), Review form (`/reviews/forms/:id`), the Reviews tab of the record (`/people/:id/reviews`) | built (S19, 17 Dec 2026): `Page/Reviews.elm` (tabs My forms, Forms I write, with `reviews.manage` Cycles as `CardList`), `Page/ReviewCycle.elm` (`Stepper` over the six phases with the due dates, three `Stat`, stacked `Chart.bar` of progress by department with `showTable`, participants in a `ServerList`, "Advance" in a `ConfirmDialog` that names the count of forms not submitted and then sends `force`), `Page/ReviewCycleForm.elm` (name and five dates, the audience as a `RuleBuilder` over department, location, employment type, level and "hired on or before", `matchCount` = the total of `GET /employees` for the same query, the stored audience read back with `Rule.describe`; edit only in `draft`), `Page/ReviewForm.elm` (five competency rows as `Spec.rows` with a `Form.segmented` 1-5 and a comment, overall rating, Markdown summary, strengths and growth; Save draft and Submit; read-only once submitted; from `shared` the self and manager forms side by side in `Compare` and "Acknowledge"), `Page/Review.elm` (one `Pages` entry for the four), `Page/EmployeeReviews.elm` (the record's tab). Not built: goals and the goals block of the form (S19b), "review forms in /inbox" (the Inbox decodes leave items only; the forms are in Reviews > Forms I write) |
| Calibration (`/reviews/cycles/:id/calibration`) | built (S20, 17 Dec 2026): `Page/Calibration.elm` (`DataGrid` of one department: person, level, tenure, manager, manager rating read-only, final rating and potential as choices, note; a department `Select`; a bar `Chart` of the final-rating distribution against the 5/20/50/20/5 guide with a "by manager" `Select`; a 3x3 `Chart.heatmap` nine-box; both follow the typed cells via `Grid.changes`; one all-or-nothing save; after a 409 the rows of the answer replace the old ones, and a cell both changed is marked through `Grid.rejected` until the person types another value, keeps the typed ones or takes the new ones (`Ui/SheetConflict.elm`); `Ui/Calibration.elm` holds the counting), `Api/Calibration.elm`, server `calibration.go` (`GET/PUT /api/review-cycles/{id}/calibration`, 409 `wrongPhase` outside `calibration`, 409 `conflict` with `fields rows.N.final` and `rows.N.version` and `current.rows`, 422 `rows.N.final`); leave guard through `isDirty` |
| Pay and bands (`/pay`, `/pay/bands`) | built (S21, 17 Dec 2026): `Page/Pay.elm` (`ServerList` of everyone's pay: `Table.money` salary that sorts on the server, compa-ratio, band, last change; filter bar outside band, level, department; one total tile per currency over all matching rows; a `Chart.scatter` of salary by level for each currency on the page; CSV with an audit row), `Page/PayBands.elm` (`DataGrid` of min, mid, max of the 56 bands of one currency; an order problem is marked in the grid before sending; one all-or-nothing PUT with versions and a 409 per stale band; read only without `bands.manage`), `Ui/Pay.elm` (`Tabs.links`). The Rounds tab comes with S22. `compensation.viewAll` is the permission of both tabs; a manager sees No access and no navigation entry. The record's Job and pay tab (`Page/EmployeePay.elm`) shows the position in the band (`Progress`, compa-ratio) and a `Chart.line` of salary over time with the band's min, mid and max as three dashed series; both are absent without the compensation group. |
| Audit log | built |
| Settings | built (S4b: language, mode, density saved to the server and to `localStorage` through the `savePreferences` port; `boot.js` hands them to the sign-in page; S11b: "My deputy for approvals" (`Page/Deputy.elm`: a person with server search and a `DateRangePicker`, the deputies I have named with "End"; shown with `leave.approve`; field errors of the server land on the fields); "Password" (`Page/Password.elm`: the password in use, the new one twice) |
| Roles and permissions (`/admin/roles`) | built (S14a, 16 Dec 2026): `PermissionMatrix` with the admin column locked, unsaved cells marked, Save and Discard, and "Preview access" (`Compare`, one column per demo user, unsaved cells included; `?employee=<id>` from the Actions menu of the record) |
| Users (`/admin/users`) | built (S14a): server table with search, role and status filters; a dialog creates an account for an employee without one (a one-time password is shown once) and changes the role or the active flag; the key of a row makes a new one-time password, after a question |
| Keyboard (every screen, S24, 24 Dec 2026) | built: `/` goes to the search box of the list on the page (the command palette where there is none), `g c` opens the absence calendar, `?` lists the shortcuts with the keys of the Inbox and of the pay grids; after a decision in the Inbox focus goes to the queue, or to the page when the queue is empty |

On a checklist only the person a task belongs to is offered "Read and accept", and only
`checklists.manage` is offered "Skip" on a task that completes itself: what the server refuses is
not drawn.

## Data model (SQLite, migrations 1 to 4)

Seed version 14: the audit log starts with the leave requests and decisions of the last 120 days
(`seed_audit.go`), sick leave is registered on its first day, and 10010 is a Software Engineer of
level 4 with pay inside her band. The seed runs with the foreign keys off and
`TestSeedReferencesHold` checks every reference afterwards.


Migrations 1 to 3 are as committed (`migrations(version, at)` is the tracking table).
Migration 4 (S3b) recreates `users` without the role `CHECK` and with `active`, `version`,
`last_sign_in_at`; recreates `sessions(token_hash, user_id, expires_at, created_at)` and
`preferences(user_id, json)` (the old rows are copied); `idempotency(user_id, key, method,
path, body_hash, status, body, at)` with the key per user; renames `audit` to `audit_log`
(`user_id`, `user_name`, `detail`, `idempotency_key`); adds `role_permissions`, `meta(key,
value)` (`seed_version`) and `saved_views`.

- `departments`, `employees`, `history`, `leave_requests`, `leave_days`,
  `onboarding_tasks` as in migrations 1 and 2 (`employees.salary` is whole kroner until S5). Migration 9 (S17, 17 Dec 2026) drops `onboarding_tasks` and adds `checklist_templates` (three seeded: Onboarding, Onboarding for GB with a right-to-work task, Offboarding), `checklist_runs`, `checklist_steps` and `checklist_tasks` (plan 3.1). A run copies its template's definition and items; `runner.go` is the only authority: stage completes when no task is open, a wait completes when its date has come (roll-forward and every move), a decision waits for `POST /checklists/{id}/decision`. Hire starts an onboarding run (anchor: the start date), termination an offboarding run (anchor: the last day; undone with the termination). Task kinds: tick, details (completes itself when the named personal fields are filled in, also at start), acknowledge (`POST /checklist-tasks/{id}/acknowledge`, only the assignee), document (completes itself when a document of the category in `param` is uploaded; ticking it by hand is 409 `completesItself`). Owners employee and manager are assigned to the person and the manager; hr, it and payroll tasks have no assignee and are worked with `checklists.manage`.
- Moments are UTC RFC 3339 text in SQLite and Unix milliseconds in JSON (a field named `at`
  or ending in `At`). Dates are `YYYY-MM-DD`.
- Seed: `seedDemo(db, today, size)` with `smallSeed` (60 employees; tests) and `fullSeed`
  (3 000 employees; the demo), `rand.NewPCG(20260101, 7)`, relative to `today`. Employee
  numbers are `10000 + id`, so 10020 to 10028 are the nine named people.

### Server on klar-go (K1)

The server runs on `klar-go` (`klar.Open`). Tables kept by klar-go: `schema_migrations`
(replaces `migrations`), `klar_sessions`, `klar_idempotency`, `klar_audit` (replace `sessions`,
`idempotency`, `audit_log`), and since migration 19 `klar_preferences` and `klar_notifications` (replace `preferences`
and `notifications`; a notice to an employee without an account waits in `notifications_waiting` until the account is
made). Migrations 1 to 6 keep their numbers; migration 7 `klar_tables`
copies sessions and the audit rows (ids kept, `detail ''` becomes `'{}'`, `user_id` maps from
employee id to users.id, 0 if none) and drops the three old tables. A database that still has
the old `migrations` table is adopted by `klar.Open`, which keeps it as `migrations_before_klar`. The audit list
joins `users`, so `actorId` and `?actor=` stay employee ids. `last_sign_in_at` is no longer
written. Grants are read from `role_permissions` once per request (no cache).

COMMON 1.0 differences met: sign-in answers 200 (was 201); a page (`.html`) is sent with
`Cache-Control: no-store`; a change with a wrong media type is 415 before the body is read;
sign-in text is "The email or password is wrong."; audit actions are `auth.login`,
`auth.logout`, `auth.failed` (the client labels the old `signin`/`signout` too); new hashes use
600 000 PBKDF2 rounds; paging errors name `page` or `pageSize`.

## HTTP contract

JSON under `/api`; session cookie `people_session` (HttpOnly, Strict, hashed in
`klar_sessions`). Lists answer `{items,total,page,pageSize}`. Errors answer
`{code,message,fields}`, in the language the person has stored, else in the one of `Accept-Language`:
401, 403, 404, 409 `conflict`, 422 `validation`, `roleLocked`, `idempotencyKeyReused`.
Every write except sign-in and the demo switch needs `Idempotency-Key` (1 to 120
characters); a repeat by the same user with the same method, path and body replays the first
answer with `Idempotent-Replay: true`, but an answer with a one-time password is not stored, and its repeat is 409
`alreadyDone`. A change with a new key that asks for what is so already (a grant, a move of a department, saved views, an
acknowledged result) writes no audit row and raises no version; rows older than 24 hours are removed at startup.
`GET /api/health` answers `{"status":"ok","app":"people","schema":6}`.
`PUT /api/preferences` (klar-go) takes `{locale, mode, density}`. The session has `null` for a person who
never chose, and the client takes the language of the browser and the default look, also when somebody else chose
something at the same machine before (`Shell.settingsOf`). The bell is klar-go's too: `GET /api/notifications`
answers `{items, unread}`, and `POST /api/notifications/read` and `/dismiss` take `{ids}`, answer the inbox as it then
is, and change only the person's own rows; the id of somebody else's notice changes nothing.
New in S3b: `GET /api/roles`, `PUT /api/roles/grants` (`{changes:[{role, permission,
granted}]}`), `GET /api/demo-users` (only with `--demo`). `GET /api/permissions` is gone.
New in S14a: `GET /api/users` (`role`, `active`, `q`), `POST /api/users` (`{employeeId, role, email?}`; answers `{user, temporaryPassword}`), `PUT /api/users/{id}` (`{version, role?, active?}`; 422 `ownAccount`, 422 `lastAdmin`, 409 `conflict`; deactivating ends the sessions), `POST /api/demo-session` (`{email}`, only with `--demo`, else 404), `GET /api/employees/{id}?viewAs=<userId>&grants=role:permission:1|0,...` (`roles.manage`; writes no access_log), `GET /api/employee-options?withoutAccount=1`.

One-time passwords (`server/password.go`, migration 18 `users.must_change`): somebody who signed in with one gets 403
`choosePassword` from every route but the session, `GET /api/me` (`mustChangePassword`) and `PUT /api/me/password`
(`{current, password}`; at least 10 characters; `current` is not asked for after a one-time password; the person's other
sessions end; audit `auth.password`). `POST /api/users/{id}/password` (`users.manage`; 422 `ownAccount` for oneself) answers
`{user, temporaryPassword}` and ends the person's sessions; audit `password.reset`. The password is in the answer of this route
and of `POST /api/users` and nowhere else (`NoReplay`). When that answer is lost, the next press is told that the first one went
through: a new account is in the table and gets a new password with its key, and a reset is pressed once more.

The routes the old client still reads are listed below.

## Journeys

1. HR hires someone: form with server validation, onboarding checklist appears, history and audit rows are written.
2. Employee requests leave; the manager approves or rejects with a comment; the days appear in the team calendar.
3. Manager writes a review for a direct report and submits it; the employee sees it.
4. Employee updates the emergency contact; HR sees it in the history and the audit log.
5. HR searches with Ctrl+K and opens a record by keyboard.
6. Admin gives managers a permission; the manager sees the change on the next request.
7. Switch demo user (employee, manager, hr, admin) without typing a password.

## Limits

One scheduled job change and one scheduled pay change at a time per employee: a second change is refused until the first is cancelled (the change page offers "Cancel it and continue"). Reports of a person who leaves move to the successor on the last day (the rule runs in the roll-forward), so a last day in the future leaves them in place until then.

No effective dates yet (S5), no field-group omission by access (S5), pay is whole kroner,
leave is whole days with the constant entitlement, reviews have one form per employee. A
seed from an older version is left alone and the start says so: delete
`data/people.sqlite` for the new company.

## Step 0 numbers (S3a, 14 Dec 2026; still true except where S3b changed them)

- Go `server/`: no file over 600 lines. Go test functions: 33 after S3a, 43 after S3b.
- Elm `src/`: `Main.elm` 1 560 lines (over the 800 limit, split in S4a), `Copy.elm` 740,
  `Api.elm` about 520, `Route.elm` 90, `Shared.elm` 219, eight `Page/*.elm` modules.
- Client routes (`Route.elm`): dashboard, directory, `/people/new`, `/print/confirmation/:id`, `/people/:id`,
  `/people/:id/edit`, `/departments`, `/departments/:id`,
  `/reviews`, `/audit`, settings.
- Flags: `--host`, `--port`, `--db`, `--public`, `--demo`, `--seed-size` (`small`, `full`),
  `--simulate`, `--simulate-interval` (the ticker, S16), `--clock` (only with `--demo`).

### API paths the client reads today

- `Main`: `GET /api/me` (user, permissions, preferences); `GET /api/demo-users`;
  `POST /api/session` (sign-in, no key); `DELETE /api/session`; `PUT /api/preferences`;
  `GET /api/employees?...`; `GET /api/departments`; `GET /api/search?q=` (answers `people`, `departments`, `leave`).
- `Page.Home` (S13a): `GET /api/me/home/{part}` with `me` (`leave.request`), `team` (`leave.viewTeam`), `company`, `headcountByMonth`, `hiresAndLeavers`, `byDepartment` (`reports.view`), `activity` (`audit.view`); a part without its permission is 403 and the client does not ask. Headcount of a day: hired on or before it and no last day before it; for today it equals the Directory total of the states active, on leave and leaving.
- `Page.Employee` (S6): `GET /api/employees/{id}` (with `chain`, the managers upward, nearest first);
  `/records`, `/reports`, `/checklists`, `/trail`, `/access-log` of `/api/employees/{id}`.
- `Page.Checklists`, `Page.Checklist` (S17): `GET /api/checklists`, `GET /api/checklists/{id}` (definition, `nodes` with status and visits, `steps`, `tasks`, `exits`), `POST /api/checklist-tasks/{id}/done|skip|acknowledge`, `POST /api/checklists/{id}/decision` (`label`, and `steps`, how many steps the run had when the person was asked: 409 `movedOn` when it has more by now), `GET /api/checklist-templates[/{id}]`. The old `/api/onboarding`, `/api/employees/{id}/onboarding` and `PUT /api/onboarding-tasks/{id}` are gone.
- `Page.EmployeeEdit` (S6): `GET /api/employees/{id}`, `PUT /api/employees/{id}` (personal fields, `contacts.1-3.*`, `bankAccount`, `version`).
- `Page.Departments`, `Page.Department`: `GET /api/departments`, `GET /api/departments/{id}`,
  `GET /api/employees?department={id}&direct=1&pageSize=200&sort=name`.
- `Page.Leave` and `Page.Approvals` are gone (S9a); nothing reads `/api/leave-requests`, `/api/leave-balance` or `/api/leave-calendar` any more.
- `Page.Reviews`, `Page.ReviewCycle`, `Page.ReviewCycleForm`, `Page.ReviewForm`, `Page.EmployeeReviews` (S19): `GET /api/reviews/mine`, `GET|POST /api/review-cycles`, `GET|PUT /api/review-cycles/{id}`, `GET /api/review-cycles/{id}/participants`, `POST /api/review-cycles/{id}/advance` (`force`, and `from`, the phase the page showed: 409 `wrongPhase` when the cycle has left it), `GET|PUT /api/review-forms/{id}`, `POST /api/review-forms/{id}/submit`, `POST /api/review-results/{cycle}/{employee}/acknowledge`, `GET /api/employees/{id}/reviews`, and `GET /api/employees?...&pageSize=1` for the audience count. The old `/api/reviews` routes, their handlers, test and the client decoders are gone.
- `Page.Audit`: `GET /api/audit?...`.

## S5: effective-dated records and field access (server, 15 Dec 2026)

- Migration 5: `locations`, `holidays`, `salary_bands` (168), `fx_rates`, `access_log`, `settings`, `emergency_contacts`,
  `employment_records`, `compensation_records`, new employee columns; the backfill gives every employee one open job
  record and one open pay record, so an older database meets the invariants. `employees.salary_minor` holds the pay in
  minor units; the old `salary` column is no longer read.
- Records: non-cancelled records do not overlap and have no gap, exactly one is open (a scheduled record is the open one).
  A change on a later day closes the open record the day before; the same day needs reason `correction` and updates in
  place (history rows per field); an earlier day is 422 `effectiveBeforeLatest`; a second scheduled change is 422
  `changeAlreadyScheduled`. A change that has started updates the snapshot at once, a later one on the day (roll-forward).
- Field access: `groupsFor` gives `public`, `personal`, `employment`, `compensation`, `documents` as `none`, `limited`,
  `view` or `edit`; `GET /employees/{id}` omits the keys of a group the user cannot see and carries `access`. A manager
  sees `limited` personal data of reports (private phone, emergency contacts) and no pay. National ids are masked.
- `PUT /employees/{id}` writes personal fields only (`contacts.<n>.<field>` for emergency contacts); job and pay fields
  and fields of a group the user cannot edit are 403, not ignored.
- Termination: last day, successor required when there are direct reports (422 `successorRequired`), records after the
  last day are cancelled, the open job record is closed on the last day and a `termination` record stays open, reports
  get a `reorganisation` record under the successor from the next day; `DELETE` undoes it while the last day has not passed.
- `access_log`: one row per viewer, employee, group and day, written by `GET /employees/{id}` (pay shown for another
  person) and `GET /employees/{id}/records` only.
- Decision (15 Dec): a termination does not restore records it cancelled when it is undone.
- Decision (25 Dec): the records of a hire cannot be cancelled one by one (409), as a termination cannot; a last day is
  undone from the record. `GET /api/review-cycles/audience?audience=` counts who gets forms: employed today.

## S9a: leave requests and balance (server, 15 Dec 2026)

- Migration 6 (`migration6.go`): `leave_types` (vacation, sick, care, parental, unpaid), `leave_policies` (the five types in
  NO, SE, GB and DK; DK follows Norway; a country without a row uses Norway's), `leave_ledger`, `leave_comments`,
  `approval_steps`, `approval_approvers`, `delegations`, `notifications` (the last four are filled by S9b and S16), new columns on
  `leave_requests` (`version`, `half_start`, `half_end`, `amount_c`, `needs_certificate`, `is_open`, `grade_percent`,
  `registered_by`, `updated_at`) and `leave_days` (`type_code`, `department_id`, `part_c`). The old kinds are renamed:
  `annual` is `vacation`, `study` is `care`. `leave_requests.kind` holds the type code; JSON calls it `type`.
- Amounts are centidays. `checkLeave` (`leave_rules.go`) is the one set of rules behind `GET /leave/preview`, create and edit:
  working days by the work pattern of the job record that covers each day, minus public holidays of the country, half days
  at either end where the policy allows, no overlap, notice and maximum days, the balance per leave year, the
  self-certification limits of sick leave. The preview answers 200 with `fields` where create answers 422 with the same.
- `availableFor`: a year whose grant is posted is its ledger sum minus pending requests (monthly policies add the accruals still
  to come); a year whose grant is not posted yet (a later year, or the new year before roll-forward) is projected: the
  entitlement plus the carry-over (the previous year's available, capped) plus the rows already there minus pending; the
  answer says `projected: true`.
- Ledger postings (`ledger.go`): `grant` (policy amount, plus the extra from the age, scaled by days per week out of five, pro
  rata by remaining whole months in the hire year, rounded to a half day), `accrual` (monthly: a twelfth, December takes the
  remainder), `taken` at approval (one row per leave year, dated the first day in it), `reversal` on cancel or shortening,
  `carry_over` and `expired` at the year boundary. A type with no chain (sick, care) is registered: created `approved`, with
  its `taken` rows. Other types are created `pending`; the decision route is S9b.
- Cancel (`POST /leave/requests/{id}/cancel`): pending becomes `cancelled`; approved leave that has not started is cancelled
  with a reversal of every day; leave that has started (first day before today) is 409 `alreadyStarted` for the employee and
  is shortened to yesterday by `leave.override` (audit `shorten`), so the ledger invariant holds without exception.
  Termination (S5) now cancels leave that starts after the last day (with reversals) and cuts leave that spans it.
- Visibility: own leave, a manager above with `leave.viewTeam`, everyone with `leave.viewAll`; a request of someone outside
  that is 404, a balance or ledger of someone outside that is 403. Reading a ledger needs `directory.view`, not `leave.request`,
  so the read-only auditor sees it; adjusting needs `leave.manage`, and the page offers it to nobody else.
- Routes: `GET /leave/types`, `/leave/balances/me`, `/leave/ledger`, `/leave/preview`, `/leave/requests`, `/leave/requests/{id}`,
  `/employees/{id}/leave-balances`, `/holidays`; `POST /leave/requests`, `PUT /leave/requests/{id}` (`version`, 409 with
  `current`), `POST /leave/requests/{id}/cancel`. Old routes `/leave-requests...`, `/leave-balance`, `/leave-calendar` are gone.
- Seed version 4 (S6: seeded bank accounts carry a valid modulus 11 check digit). Seed version 3 (`seed_leave.go`, after the records): requests over 14 months, the fixed cases (Maja's pending vacation, a
  request that starts today, a reason that starts with `=`), then `backfillLedger`, which also gives an older database its
  ledger once. Delete `data/people.sqlite` before the first demo.
- Not in S9a: decisions and the chain (S9b), the absence calendar (S9b), accruals and year end by roll-forward (S9c), carry
  expiry (S9c), the leave screens (S10, S11a).

## S9b: leave approvals (server, 16 Dec 2026)

- Migration 8 adds `approval_approvers.override` (a decision by a holder of `leave.override`, final for its step) and
  `.escalated` (the approver roll-forward added to an overdue step). Health says `"schema":8`. Seed version 5.
- Chain (`approvals.go`, `buildChain`, the one function behind create, edit, the preview's "who will approve" and the seed):
  step "Manager" (chain `manager`, `manager_hr`): the manager on the first day (the job record that covers it), and the
  deputy of a delegation that holds that day as a second approver (`acting_for` = the manager; `seatDeputies` gives the
  deputy a seat in the requests that already wait when the period begins, and takes the open seats away when it ends); a manager
  who is terminated, on leave of 30+ days or the requester is skipped and the next one up takes the step; none above
  omits the step. Step "HR" (chain `hr`, `manager_hr`, or over `hr_step_over_days`): the department's HR partner, else
  `settings.hr_fallback_id`; when that person is the requester the step names nobody and any holder of `leave.override`
  except the requester may decide it. The requester is never an approver. No step at all: approved when made. Both steps
  have quorum `any`; due five working days after creation.
- Rules of a step and of the flow follow `Klar.ApprovalFlow` (`approvalStep.outcome`, `flowStatus`; the doc lines are in
  `TestQuorumMatchesApprovalFlowDoc`): `any` one approval wins, fails when every approver rejected; `all` one rejection
  wins; steps after a failed one are skipped; a step is decided only when the one before is met.
- `POST /leave/requests/{id}/decision {approve, comment}` (`leave.approve`): 403 `ownRequest`, 409 `notPending`,
  409 `alreadyDecided`, 409 `notYourTurn`, 422 `comment` (required to reject, at most 2 000 characters), 404 for a request
  the user may not know. A holder of `leave.override` decides the current step as a new row (`override`, `acting_for` the
  first pending approver). Approving the last step posts the `taken` rows; rejecting makes the request `rejected`. The
  requester gets a notification (`leave.approved`, `leave.rejected`), the next step's approvers `leave.waiting`.
- `event`: the newest audit row of the request, the person or the pay round. It comes with `GET /leave/requests` (of the whole
  list), `GET /leave/requests/{id}` and each line of the Inbox, and goes back with every step (decision, revoke, cancel, follow-up
  done and reopen, bulk; a pay round sends its `version`). The server checks nothing with it: it tells "approve" after an undo from
  the "approve" before it, which the `Idempotency-Key` alone would answer with the old answer.
- `POST .../decision/revoke`: the user's own decision, while no later step has a decision and the first day has not
  passed (else 409 `tooLateToRevoke`; none to take back 409 `nothingToRevoke`). An approved request is pending again and
  its days are reversed in the ledger.
- `POST /leave/requests/bulk/decision {ids | matching, approve, comment}` (1 to 1000 rows): 200 with `results [{id, ok, code}]`, `decided`,
  `failed`; each row is refused or done on its own. `matching: {query, except}` means every request the list shows for that query string
  (the same filters as `GET /leave/requests`, read by one function) minus the exceptions; the server finds the rows itself. More than 1000
  matches is 422 on `matching` (nothing is decided on a part of a filter); `ids` together with `matching` is 422.
- `POST /leave/requests/{id}/comments {body}` (1 to 2 000 characters; requester, an approver, `leave.override`; others 404):
  the other side gets `leave.comment`; the request stays pending. The detail's `questionAsked` is true while the last
  comment is not the requester's.
- `GET /leave/requests/{id}` now answers `steps` (with approvers and status per step), `flow`, `comments`, `canDecide`,
  `canRevoke`, `questionAsked`. An approver who may not otherwise see the request can open it.
- Delegations: `GET /delegations` (those the user named and those naming the user), `POST` (`delegateId`, `fromDate`,
  `toDate`; the deputy must have reports or hold `leave.override`, not oneself, dates in order), `DELETE /delegations/{id}`
  (own only, else 404).
- `GET /leave/calendar?from&to&scope=team|department|all&department=<id>` (`calendar.view`): at most 62 days (422 on `to`)
  and 60 people (422 on `scope`); `people`, `absences` (pending and approved; the type is empty where it is private and
  the viewer may not see that person's leave, and then `requestId` is 0), `holidays` of the people's countries and
  `coverage` (days under the department's minimum). `all` and `department` need `leave.viewAll`.
- Roll-forward (`escalateOverdue`): a step being decided whose due day has passed gets the manager of its first pending
  approver (climbing past people already on the step and people who cannot act), else the HR fallback, once; the new
  approver is told (`leave.escalated`).
- Seed: steps and decisions for every seeded request with a chain, three delegations that hold today (the CEO's deputy is
  Kari Moen, so a request of Astrid Haugen shows a deputy; `manager` has none), six comments, Maja's pending request is
  12 working days (two steps), requests that started their wait long ago are escalated by the first roll-forward.

## Directory bulk, views and CSV (S8b, 16 Dec 2026)

- `POST /employees/bulk/manager {ids | matching, effectiveFrom, managerId, note}` and `/employees/bulk/department {..., departmentId}`, `org.manage`: every person goes through `scheduleChange` (reason reorganisation), so the rules of one change hold (loop, manager active on the day, a planned record blocks a later one). One refusal refuses all and nothing is written (one transaction); the 422 names the person on `ids`. A person who already has the value is skipped (`unchanged`). At most 500 people: more is 422 on `matching` ("Narrow the filter"), and the dialog does not open. Answer: `{count, unchanged}`. `matching.query` is the query string of the list, read by the same `employeeFilter` as the list and the CSV.
- `GET /employees/export.csv` (`export.csv`): the list's filters; number, name, email, title, department, manager, status, location, type, level, hired; `total` + 1 lines; cells starting with = + - @ are guarded with an apostrophe; audit row `export.csv`.
- `GET/PUT /saved-views?list=directory`; the shared views use the rule fields `state`, `probation=on` and `manager=me` (`managerId` is accepted as before).

## Directory list (S4b, 15 Dec 2026)

`GET /api/employees` takes `page`, `pageSize`, `sort` (`name`, `number`, `title`, `department`, `location`,
`hireDate`, `status`, `lastName`, `firstName`, `id`), `dir`, `q` and the filters, each a comma-separated list:
`state` (`starting`, `active`, `on_leave`, `leaving`, `terminated`, derived as in `employeeRecord.state`),
`department` (ids, with sub-departments unless `direct=1` or `subtree=0`), `location`, `employmentType`, `level`;
`from`/`to` on the hire date; `managerId` (an id or `me`; `manager` is the old name). Any value that is not known is
422 on the parameter. A row carries `state` and `level` besides the public fields. The client writes the list into the
address (`/people?sort=-hireDate&page=2`), `Main` keeps the query beside the route, and a page asks for a change of it
with `Out.ReplaceQuery`. The preferences also live in `localStorage` (`people.preferences`).

Finished 15 Dec 2026 (B13): the name column shows an `Avatar` (initials, decorative) before the link; a filter or
search that hides every row shows the table's own "No matches" with "Clear search and filters", which clears the address
too (C6). Every request, not only the sign-in, sends `Accept-Language` from the chosen locale: `Api.get`, `Api.write` and
`Api.writeAnew` take the `Locale` as their first argument and no page can forget it. Language, mode and density survive a reload and a
new sign-in on a browser with nothing stored (the server's copy, C5). Known gap: `<html lang>` stays `en` after a
change to Norwegian (the document language is set by `public/index.html`, no port may change it).

## S10 decisions (16 Dec 2026)

- Public holidays are computed from Easter for NO, SE, DK and GB (`holidaysOf`) and the seed writes the previous year and the three
  next ones. The demo employee sits in Copenhagen, so 17 May 2027 is Whit Monday for her (a request for 17 to 21 May 2027 costs 4 days).
- The preview answers `selfCert {spells, maxSpells, maxDays}` for sick leave only; "Register absence" shows it as a row.
- An edit of a pending request that meets a newer `version` (409) fetches the current request and shows `ConflictResolver`
  with base = the request the form loaded, yours = the form, theirs = the server now; applying saves on the current version.

## S11a decisions (Inbox and leave requests, 16 Dec 2026)

- `GET /api/inbox` is paged and answers `{kind, id, event, title, summary, at}`; S11a adds only the kind `leave` (pending requests the user can
  decide). Later slices add their kinds to the same list. The nav badge reads the total.
- `GET/PUT /api/saved-views?list=leave` store the views per user as the JSON of `SavedViews.encode`. Three shared views are seeded; they
  are locked for users without `org.manage`. A person's default among the shared views is stored per user on the server (`meta` key `viewdefault:<user>:<list>`, the id of the shared
  view); the shared row is not changed, so one person's choice does not reach another, and an own default replaces it. The shared views come
  back with `default` set for the person who chose them. A view keeps its id when its owner saves the list again (by its key, else by its
  name), so a save by HR does not take the default from anybody; a view that is removed takes the defaults on it along.
- `/inbox` is a `WorkQueue` with the keys a (approve), x (reject, a dialog with a required reason), u (undo) and e; what was done stands
  above the queue with an Undo button, not in a toast, which would lie over the buttons of the next request on a phone; the next
  line is selected after a decision. `/leave/requests` is a `ServerList` with saved views; the bulk action approves the selected rows and
  shows one outcome line per row (a refused row does not undo the others: S9b answers 200 with a result per row).
- Bulk approve after "Select all N matching" sends the query and the exceptions of `ServerList.target` as `matching`; the client gathers no ids.
  Browser case: 27 more requests wait, one click decides all of them.
- The request is one view (`Ui.Leave.facts`, `Ui.Leave.approval`) shared by the Inbox detail and `/leave/requests/:id`; `GET /inbox` items
  carry `steps` and `flow` for it. An override row is not an approver of its step: it settles the step with `ApprovalFlow.overriddenBy`
  (a step with only override rows shows them as approvers). The CSV button is S11b.

- `GET /api/reports/workforce?from&to&by=department|location` and `GET /api/reports/absence?from&to` (`reports.view`, S13b): months, groups, reasons, first-year leavers; absence months with sick and possible centidays (possible days follow each person's own work pattern, holidays are not taken off), a weekday heat grid, a table by department and type, tiles. `to` never passes today, at most 60 months (422 on `from`), `by` other than department or location is 422. One audit row `report.view` per user, report and day. Turnover of a month: leavers in the 12 months up to its end over the average month-end headcount. Voluntary: resignation and retirement.

## Reviews (S19, 17 Dec 2026)

- Migration 10 `reviews` drops `reviews` and adds `review_cycles`, `review_forms`, `review_ratings` and `review_results` (plan 3.1; the goals tables come with S19b). `/api/health` `schema` is 10; `seed_version` is 8 (delete `apps/people/data/people.sqlite` before the first demo).
- Phases `draft -> self -> manager -> calibration -> shared -> closed`, forward only (`reviews.manage`). Launch (`draft -> self`) creates a self form for every active person the audience matches (hired on or before the day) and a manager form for each who has a manager. Leaving `manager` with forms not submitted is 409 `unfinishedForms` (`fields.unfinished` = the count) unless `force: true`; entering `calibration` fills `review_results.proposed` from the submitted manager forms; entering `shared` sets `shared_at` and `final` (= proposed where none was set). An edit of a cycle after launch is 409 `wrongPhase`.
- The audience is the query string of `GET /employees` (`department`, `subtree`, `direct`, `state`, `location`, `employmentType`, `level`, `from`, `to`); `employeeFilterOf` is the one function behind the directory and the cycle, so the count on the form equals the list total.
- A form is written by its author only, in its own phase (self forms in `self` and `manager`, manager forms in `manager`), 409 `alreadySubmitted` after submit, 409 `wrongPhase` otherwise. Submit needs an overall rating and all five competencies; problems are `overall` and `competencies.<n>.rating`. Visibility: own self form always; the manager form and the final rating only from `shared`; a manager sees a report's self form once submitted; `reviews.manage` sees all (404 otherwise).
- Seed: three closed cycles (H1 2025, H2 2025, H1 2026), "H2 2026" in `calibration` (every manager form submitted, `proposed` filled), "2027 goals check-in" in `self` (10020 has a draft self form). Ratings exist for H1 2026 and H2 2026 only.

## Documents (S18b)

- Migration 12 `documents`: the bytes are in the row (at most 5 MiB), never in a list. `GET /api/documents` (`documents.manage`; `q`, `category`, `expiry=soon|expired`), `GET`/`POST /api/employees/{id}/documents` (self or `documents.manage`), `GET /api/documents/{id}/content` (an attachment), `DELETE /api/documents/{id}` (`documents.manage`).
- Categories: contract, certificate, identity, medical, policy, other. Types: PDF, PNG, JPEG and text; the content must match the name, 422 on `file` otherwise; 413 for a body over 6 MiB.
- A document that is not `forEmployee` is for HR only: the person gets 404 on it and does not see it in the list or the search. Anyone else gets 404 on every document; a manager has no access to a report's documents.
- A download by another person than the owner writes one `access_log` row (group `documents`). Uploads and deletes are in the audit log.
- A medical document with `leaveRequestId` belongs to that sick leave and clears its missing-certificate mark; an edit of the leave keeps it cleared. `GET /api/leave/requests/{id}` carries `certificate {items, canAttach}` for the person and HR.
- An uploaded document tells the person (`document.added`); 30 days before a document expires the person and HR are told once (`document.expires`).
- Seed (version 9): a contract as readable text for the named people and a part of the others, a certificate that expires soon, one that has expired and one HR-only paper.
- The upload dialog checks type, size and the fields before it sends; each file is a request of its own with progress, cancel and retry.
- Idempotency keys carry the page visit: the keys of `Klar.Api` (`Context.keys`) are counted from the start on every page, so before S18b a second equal write after leaving and opening a page again could get the answer of the first.

## Equality statement (S21b)

- `GET /api/reports/equality?year=` and `/export.csv` (`reports.compensation`: hr and payroll, and admin): one of the last five years, 422 on `year` otherwise. The people are those employed in Norway on 31 December (today for the current year) without contractors, at the level, share and pay of that day; other currencies through `fx_rates`.
- Level groups 1-2, 3-4, 5-7 and all. A group with fewer than 5 women or men is `withheld`: no count and no figure leave the server. "All" is withheld when the withheld groups together have fewer than 5 women or men, because the difference would give them away. Weeks of parental leave are withheld for a gender where fewer than 5 took any.
- People with no registered gender or another one are not in the figures; the page says so. A view is audited once per person and day, an export each time.
- The printed page shares the model of the report and is light whatever the person's mode is.

## Goals (S19b)

- Migration 13 `goals` and `goal_updates`; seed version 10 gives the named people and every third of the others one to three goals with their updates.
- `GET /api/goals?employee=` (the viewer's own without it; each goal carries its updates, newest first), `POST /api/goals`, `PUT /api/goals/{id}` (title, description, due date), `POST /api/goals/{id}/updates` (progress 0-100, status `open`/`achieved`/`missed`/`dropped`, note). All need `reviews.participate`, and the person, a manager above them or `reviews.manage`; anyone else gets 404. `version` older than the goal is 409.
- "Achieved" sets the progress to 100. The due date of a new goal is today or later; an existing goal may keep a date that has passed. Goals are not deleted: "dropped" is the end of one.
- The review form lists the person's goals read only, above the competencies.

## Sick leave follow-up (S28)

- Migration 14 `sick_followups` (`plan` due on day 28, `meeting` due on day 49; `open`, `done`, `cancelled`) and other indexes on the leave tables. Seed version 11 adds sick leaves that run now, some with a grade.
- A sick leave may be registered without a last day (`endDate` empty): it is approved at once, has `open: true`, and the daily roll-forward adds the working days until it is closed. `gradePercent` is 20 to 100; a day counts as that part of a day.
- `leave.approve` with the person as a direct report, or `leave.override`, registers sick and care leave for somebody else (`employeeId` in the body); the person gets a notification and the request says who registered it.
- `POST /api/leave/requests/{id}/return` (`leave.request`; the person, the manager or HR; body `lastDay`) closes it, corrects the days and drops open follow-ups. `POST /api/leave/follow-ups/{id}/done` (`leave.approve`; body `note`) and `/reopen` (the one who did it).
- `GET /api/leave/requests/{id}` has `spell` for an approved sick leave: the day it is on, the days of the employer period (16 in Norway), `canReturn` and the follow-ups. `GET /api/employees/{id}/leave-balances` has `canRegister` and `openSpell`.
- The Inbox is a union of kinds (`leave`, `followup`); an item is listed only while the step it belongs to is the one being decided and the person has not decided it.
- Client: `/leave/absence` (oneself) and `/people/:id/absence` (`Page/Absence.elm`), the card "Following up the sick leave" on the request (`Page/SickSpell.elm`).

## Proposals and the payroll check (S27)

- Migration 15 `change_requests` (kind `change` or `bank`, the input and the difference as JSON, at most one pending of each kind per person); the steps are `approval_steps` with the same subject. Seed version 12 has one of each.
- `POST /api/employees/{id}/change-requests` (`employment.propose`, for somebody below the proposer): the body of a change. Steps: the proposer's manager, then the HR partner of the person's department, with the fallbacks of leave; nobody approves what they asked for. A second one while one waits is 409 `proposalPending`. A pay change needs a note.
- Somebody without sight of the pay gets `band` (`inside`/`outside`) from `change-preview` and from the proposal, never the pay in force, the ends of the band or whether it is a decrease.
- `GET /api/employees/{id}/change-requests` lists what waits for a person; `GET /api/change-requests/{id}`, `POST .../decision` (approve, comment; a rejection needs one) and `.../cancel` (whoever sent it). Visible to whoever sent it, the approvers, and who may make the change directly; 404 for everybody else, also the person a proposal is about.
- The last approval runs `scheduleChange` in the same transaction. If a rule refuses it now, the answer is 409 with the rule's code, the decision is undone and the proposal stays pending; `problem` tells the approvers beforehand.
- A new bank account of one's own is held until somebody in Payroll approves it, and the old one stays in force. HR changes other people's accounts directly, and the first account of a new employee is saved at once.
- Client: `/people/:id/change` is "Propose a change" for who may only propose; the pending cards on the record and in the edit form (`Page/PendingChanges.elm`); the kinds `change` and `bank` in the Inbox (`Ui/Change.elm`).

## Pay round (S22)

- Migration 18 `one-time passwords`: see S14a.
- Migration 17 `people by name`: the index `employees_name` ignores case, so the directory reads it in order.
- Migration 16 `merit_rounds`, `merit_lines` (the rating and the suggestion are kept on the line) and `merit_guide` (its rows are part of the migration). Seed version 13 has one open round. The settings `merit_people_approver_id` and `merit_finance_approver_id` name the two approvers (in the demo HR and the director).
- `GET`/`POST /api/pay/rounds`, `GET /api/pay/rounds/{id}?department=`, `PUT .../lines`, `POST .../submit`, `.../decision`, `.../apply`. Opening, submitting and applying need `reports.compensation` and `compensation.change` (HR, Payroll, Admin). One round is open at a time.
- `reports.compensation` and the approvers see every sheet; a manager (`employment.propose`) sees and fills the lines of the people below, also when `compensation.viewTeam` is off: a round cannot be filled without the pay in force. Each reading is in the access log. Another sheet or line is 404; nobody fills their own line (403 `ownLine`).
- A line is a number of whole or minor units not below the current pay and at most twice of it. Submit is refused with 422 `overBudget` (the amounts per currency), `noteNeeded` (a new salary outside the band without a note) or `nothingToSubmit`. A rejected round goes back to draft with the next edit, or is submitted again as it is.
- Apply makes a pay record per changed line with `scheduleChange` (reason `merit`). Somebody whose record refuses it is skipped and named in the answer; the others get theirs.
- Client: the Rounds tab of Pay (`Page/PayRounds.elm`), the round (`Page/PayRound.elm`), the kind `merit` in the Inbox (`Ui/Round.elm`). The audit log names the changed lines, not the amounts.
