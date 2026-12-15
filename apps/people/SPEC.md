# People: specification

Rewritten from the plan in S3b (14 Dec 2026). The plan is `.autobuild/apps/people.md`; this
file says what is true of the code now and marks each screen `built`, `partial` or `planned`.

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
role and their relation to the employee allow. What exists today (S3b): employees,
departments, leave requests with approval, simple reviews, onboarding tasks, an audit log,
roles with editable grants. The rest of the plan (effective-dated records, ledger leave,
cycles, checklists as workflows, reports) is built by the later slices.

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
Under `--demo` the user menu can switch demo user (`POST /api/demo-session`).

## Screens

Built in the client today: sign in (demo users from `GET /api/demo-users`), dashboard,
directory, employee detail, employee create and edit, departments (org chart), department
detail, my leave, leave approvals, reviews, audit log, settings, command palette.
The 36 screens of the plan are listed in plan section 4 and are `planned` until their slices:
Home, Inbox, New hire wizard, Employee record tabs, Change job or pay, History and compare,
Organisation, My time off, Request time off, Leave requests, Leave request, Absence calendar,
Leave policies, Balances, Reviews, Review cycle, Review form, Calibration, Checklists,
Checklist, Pay and bands, Pay round, Documents, Headcount, Absence report, Equality
statement, Users, Roles and permissions, Search, Employment confirmation and the printed
equality statement.

| Screen | State |
| --- | --- |
| Sign in | built (S4a: own page module, demo users as a list, language control) |
| Dashboard (old shape, `/api/dashboard`) | built, replaced by Home in S13a |
| Directory | built (S4b: `ServerList` with the filter bar - state, department with sub-departments, location, employment type, level, hired between - the query in the address, `?managerId=` as a removable tag) |
| Employee detail | built (moved as it is in S4a; Page/Employee.elm in S6) |
| Edit personal details (/people/:id/edit) | built (S4a: personal and emergency fields only; job and pay edits return in S7) |
| New employee (/people/new) | planned (S18a); the address is Not found until then |
| Not found, No access | built (S4a: StatusPage; No access names the permission) |
| Departments, department detail | built (replaced by Organisation in S8a) |
| My leave, Leave approvals | built (replaced in S9a, S10, S11a) |
| Reviews | built (replaced in S19) |
| Audit log | built |
| Settings | built (S4b: language, mode, density saved to the server and to `localStorage` through the `savePreferences` port; `boot.js` hands them to the sign-in page) |
| Roles and permissions | partial: server `GET /api/roles`, `PUT /api/roles/grants` built; screen planned (S14a) |
| All others | planned |

## Data model (SQLite, migrations 1 to 4)

Migrations 1 to 3 are as committed (`migrations(version, at)` is the tracking table).
Migration 4 (S3b) recreates `users` without the role `CHECK` and with `active`, `version`,
`last_sign_in_at`; recreates `sessions(token_hash, user_id, expires_at, created_at)` and
`preferences(user_id, json)` (the old rows are copied); `idempotency(user_id, key, method,
path, body_hash, status, body, at)` with the key per user; renames `audit` to `audit_log`
(`user_id`, `user_name`, `detail`, `idempotency_key`); adds `role_permissions`, `meta(key,
value)` (`seed_version`) and `saved_views`.

- `departments`, `employees`, `history`, `leave_requests`, `leave_days`, `reviews`,
  `onboarding_tasks` as in migrations 1 and 2 (`employees.salary` is whole kroner until S5).
- Moments are UTC RFC 3339 text in SQLite and Unix milliseconds in JSON (a field named `at`
  or ending in `At`). Dates are `YYYY-MM-DD`.
- Seed: `seedDemo(db, today, size)` with `smallSeed` (60 employees; tests) and `fullSeed`
  (3 000 employees; the demo), `rand.NewPCG(20260101, 7)`, relative to `today`. Employee
  numbers are `10000 + id`, so 10020 to 10028 are the nine named people.

## HTTP contract

JSON under `/api`; session cookie `people_session` (HttpOnly, Strict, hashed in
`sessions`). Lists answer `{items,total,page,pageSize}`. Errors answer
`{code,message,fields}`, in Norwegian when `Accept-Language` starts with `nb`/`no`/`nn`:
401, 403, 404, 409 `conflict`, 422 `validation`, `roleLocked`, `idempotencyKeyReused`.
Every write except sign-in and the demo switch needs `Idempotency-Key` (1 to 120
characters); a repeat by the same user with the same method, path and body replays the first
answer with `Idempotent-Replay: true`; rows older than 24 hours are removed at startup.
`GET /api/health` answers `{"status":"ok","app":"people","schema":4}`.
`PUT /api/preferences` takes `{locale, mode, density}`.
New in S3b: `GET /api/roles`, `PUT /api/roles/grants` (`{changes:[{role, permission,
granted}]}`), `GET /api/demo-users` (only with `--demo`). `GET /api/permissions` is gone.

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

No effective dates yet (S5), no field-group omission by access (S5), pay is whole kroner,
leave is whole days with the constant entitlement, reviews have one form per employee. A
seed from an older version is left alone and the start says so: delete
`data/people.sqlite` for the new company.

## Step 0 numbers (S3a, 14 Dec 2026; still true except where S3b changed them)

- Go `server/`: no file over 600 lines. Go test functions: 33 after S3a, 43 after S3b.
- Elm `src/`: `Main.elm` 1 560 lines (over the 800 limit, split in S4a), `Copy.elm` 740,
  `Api.elm` about 520, `Route.elm` 90, `Shared.elm` 219, eight `Page/*.elm` modules.
- Client routes (`Route.elm`): dashboard, directory, `/people/new`, `/people/:id`,
  `/people/:id/edit`, `/departments`, `/departments/:id`, `/leave`, `/approvals`,
  `/reviews`, `/audit`, settings.
- Flags: `--host`, `--port`, `--db`, `--public`, `--demo`, `--seed-size` (`small`, `full`),
  `--simulate` (accepted, no ticker yet), `--clock` (only with `--demo`).

### API paths the client reads today

- `Main`: `GET /api/me` (user, permissions, preferences); `GET /api/demo-users`;
  `POST /api/session` (sign-in, no key); `DELETE /api/session`; `PUT /api/me/preferences`;
  `GET /api/dashboard`; `GET /api/employees?...`; `GET /api/departments`; `GET /api/search?q=`.
- `Page.EmployeeDetail`: `GET /api/employees/{id}`; `GET /api/employees/{id}/history`;
  `GET /api/employees/{id}/onboarding`; `PUT /api/onboarding-tasks/{id}`.
- `Page.EmployeeForm`: `GET /api/departments`, `GET /api/employees/{id}`,
  `GET /api/employee-options?q=`, `POST /api/employees`, `PUT /api/employees/{id}`.
- `Page.Departments`, `Page.Department`: `GET /api/departments`, `GET /api/departments/{id}`,
  `GET /api/employees?department={id}&direct=1&pageSize=200&sort=name`.
- `Page.Leave`: `GET /api/leave-balance`, `GET /api/leave-requests?scope=mine`,
  `POST /api/leave-requests`, `DELETE /api/leave-requests/{id}`.
- `Page.Approvals`: `GET /api/leave-requests?scope=...`, `POST /api/leave-requests/{id}/decision`.
- `Page.Reviews`: `GET /api/reviews?scope=...`, `GET /api/employee-options?q=&reports=1`,
  `POST /api/reviews`, `POST /api/reviews/{id}/submit`.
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
too (C6). Every request, not only the sign-in, sends `Accept-Language` from the chosen locale: `Api.get` and `Api.send`
take the `Locale` as their first argument and no page can forget it. Language, mode and density survive a reload and a
new sign-in on a browser with nothing stored (the server's copy, C5). Known gap: `<html lang>` stays `en` after a
change to Norwegian (the document language is set by `public/index.html`, no port may change it).
