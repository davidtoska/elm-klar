# People: build plan

Plan task TB11, directory `apps/people`, port 8804. Written Mon 14 Dec 2026, revised the
same night after two reviews and the cross-app review (`INDEX.md`), against the tree
`elm-klar-auto-b` at `defc261` (People last changed in `559306d`, run B3). Read `COMMON.md`
first: this plan follows its architecture (section 1), bar (2), slice protocol (3), browser
rules (4) and pitfalls (5) and states only what is specific to People or differs.
`KLAR-CAPABILITIES.md` is the source for Klar names; a lane still opens
`ai/modules/Klar.<Module>.md` before it writes a call.

To the orchestrator: `559306d` is run B3's People lane, built on the OLD plan's "S3 (detail
+ create/edit forms)". It is recorded on the line `S2b` in section 10. This plan's `S3a` is
a different slice and stays `[ ]`. Slice numbers are names, not an order: the list order
of section 10 rules, never the number.

Words: **record** = one effective-dated row (job or pay) of an employee. **Snapshot** = the
columns on `employees` that hold what is true today. **Roll-forward** = the server function
that moves the company to a new day. **Centiday** = 1/100 of a day, the unit of all leave
amounts (an integer; 12.5 days = 1250). **Tier 1** = the 18 slices taken first.
**Tier 2** = the slices taken after tier 1: its first four (S18a, S13b, S8b, S25) are
**required**, the eleven after them are optional. **Required** = tier 1 + those four + the three closing slices = the 25 slices that must
ship (section 10).

## 0. State today

Committed, measured with `wc -l` at `559306d` (run B1 `6899087` = S1 + S2; run B3
`559306d` = the line S2b, built on the old plan):

| | Lines | Notes |
|---|---|---|
| Go `server/*.go` | 3 997 (769 of them `server_test.go`, over the 600 limit) | 16 test functions, all in that one file; `employees.go` 591, `http.go` 526, `seed.go` 467, `leave.go` 415, `overview.go` 368 (it holds the route registrations); B3 added `lookups.go` (37) |
| Elm `src/**/*.elm` | 4 670 (1 968 after B1) | `Main.elm` 1 189 (over the 800 limit), `Copy.elm` 740 (a `Key` union), `Page/EmployeeForm.elm` 537, `Api.elm` 478, `Page/Reviews.elm` 475, `Page/Leave.elm` 394, `Page/EmployeeDetail.elm` 385, `Shared.elm` 211, `Page/Department.elm` 186, `Route.elm` 75 |
| Routes in the client | 10 | `/` dashboard (three stat tiles, no charts), `/people` directory (hand-wired server `Table`), `/people/:id` (read only), `/people/new` and `/people/:id/edit` (one sectioned `Form` for both), `/departments/:id`, `/leave`, `/reviews`, `/settings`, not found |
| API routes | 30 through the route helpers (29 after B1) | employees, departments, leave, reviews, onboarding tasks, audit, dashboard, search, session, preferences, permissions; B3 added `GET /api/employee-options` |
| Tables | 12 in 3 migrations | `departments`, `employees`, `history`, `users`, `sessions`, `leave_requests`, `leave_days`, `reviews`, `onboarding_tasks`, `audit`, `idempotency`, `preferences` |
| Seed | 3 000 employees, 13 500 history rows, 5 400 leave requests, 22 700 leave days | fixed day `2026-12-01`, own splitmix generator, `seedCompany(db, n)` |
| Roles | 3 (employee, manager, hr), 15 permissions in `permissions.go` | role is a `CHECK` on `users.role` |
| Tests | Go only | no browser file, no elm-test, no `scripts/server.mjs` (only `scripts/run.mjs`); `apps/testkit` does not exist |

Nothing of People is uncommitted at this revision. B3 followed the old plan, so its five
page modules sit on the old schema and the old routes. What each is and what this plan
does with it (no slice builds one of them a second time, and none is thrown away before
its replacement or its reason is there):

| B3 module | Today | In this plan |
|---|---|---|
| `Page/EmployeeDetail.elm` | the record read only, the history table, onboarding ticks (`PUT /api/onboarding-tasks/{id}`) | S4a moves it as it is; S6 brings it to the pattern as `Page/Employee.elm` |
| `Page/EmployeeForm.elm` | one form for create and edit with every field, `salary` in whole kroner among them; a 409 offers "Load current values" (B3 finding 10) | S4a removes the create mode and the job and pay section (S5 replaces those columns by records and refuses the fields); S6 makes the rest `Page/EmployeeEdit.elm` with `ConflictResolver`; job and pay edits return in S7, create returns as the wizard in S18a |
| `Page/Department.elm` | a department's facts and members at `/departments/:id` | kept until S8a, which builds `/org/:id` and deletes it |
| `Page/Leave.elm` | own requests, balance and a request form on `/api/leave-requests` and `/api/leave-balance` | kept until S9a, which replaces those routes and deletes the page; the leave screens return in S10 and S11a |
| `Page/Reviews.elm` | reviews on the old `reviews` table | kept until S19 (optional), which deletes it; if S19 is not reached, S26 decides whether it stays in the navigation |
| `Shared.elm` | `keyFor` (the same Idempotency-Key for a repeated body), amount and date helpers | S4a moves `keyFor` into `Api.elm` and the helpers into `Ui.elm` |

What B3 did not do and the slices must: there is no `Overlay.host` in the shell (so no
`ConfirmDialog`: B3 finding 14), no `ServerList`, `LeaveGuard` or `ConflictResolver`;
moments travel as RFC 3339 text (section 3 changes that in S3a); a form's labels are fixed
in the language of the moment the page opened (B3 finding 7: S6 keeps that rule and
writes it under "Patterns").

Facts of the committed code that the slices must respect:

- Migrations are a `[]string` applied by position, tracked in the table
  `migrations(version, at)` (`store.go` lines 22, 167, 180). COMMON 1.3 names another
  table (`schema_migrations`). People keeps `migrations(version, at)`: renaming it would
  make the owner's database look unmigrated and run migrations 1 to 3 again. The Go slice
  may gain names; the table does not change.
- `foreign_keys(1)` is on, so a migration drops child tables before the parent.
- `employees.salary` holds whole kroner (the B1 seed writes 480 000 to 1 180 000), not
  minor units. The B1 seed has the locations Oslo, Bergen, Trondheim, Stavanger,
  Stockholm, Copenhagen (DKK) and Remote.
- The client calls today: `/api/session`, `/api/me`, `/api/me/preferences`,
  `/api/dashboard` (decodes `onboarding` and `leaveDaysByKind` among others),
  `/api/departments` and `/api/departments/{id}`, `/api/employee-options`,
  `/api/employees...`, `/api/leave-requests...`, `/api/leave-balance`, `/api/reviews...`,
  `/api/onboarding-tasks/{id}`. S3a writes the full list into SPEC.md so each later slice
  knows which answers it must keep until the client part is replaced.
- Seven Go fields carry a moment as RFC 3339 text (`updatedAt`, `createdAt`, `decidedAt`,
  `doneAt` and `at` on history and audit rows); the client reads them as strings and
  `Page/EmployeeDetail.elm` formats them through `Date.posixFromIso`.

What differs from `COMMON.md` section 1 today: `Main.elm` still holds the shell, sign-in,
the dashboard, the directory and settings; `Copy` is a `Key` union; lists are hand-wired;
preferences are three columns with `theme`; the seed has no `today` and no size; moments
are text in JSON; the cookie is `SameSite=Lax` and a bearer header is accepted; `audit`
lacks `detail` and `idempotency_key`; `idempotency` has the key alone as primary key; one
security header; no `/api/health`; an unknown sort key is not a 422; `SetMaxOpenConns(1)`;
flags lack `--seed-size`, `--simulate`, `--clock`.

`SPEC.md`: kept: the product idea, the three first roles, the journeys, the HTTP contract.
Changed: six roles in place of three; field access by group and permission in place of four
booleans; leave becomes a ledger with policies per country in place of the constant
`annualEntitlement = 25`; the single `salary` column becomes effective-dated pay records
with bands; `reviews` becomes cycles with forms and calibration; `onboarding_tasks` becomes
checklist runs. Dropped: nothing a user could see. S3b rewrites `SPEC.md` from this plan
(sections 1, 2, 4 and the journeys, two to three pages).

Constraint that shapes the migrations: committed migrations 1 to 3 are never edited, and
three of their `CHECK` constraints are too narrow (`users.role`, `employees.status`,
`reviews.status`). `users` has only two child tables and is recreated in migration 4;
`employees.status` keeps its three stored values and the richer state is derived (3.2);
`reviews` is dropped and replaced (it has no children).

Already in the tree since the B3 merge (use them, write no substitute):
`Date.posixFromIso`, `Rule.valuesOf`, `Settings.encodePreferences` and
`Settings.preferencesDecoder` (B3 already uses the two), `Table.money`, `Table.progress`,
and the module `Klar.Indicator` (exposed in `elm.json`; `KLAR-CAPABILITIES.md` section 3
still lists it as missing).

Reconciled in run B5 (14 Dec): run B4 committed e79aa4d after `defc261`, from the old plan: a leave approvals queue with a decide dialog, an org chart on Tree, dashboard charts, an audit log and a Ctrl+K palette, with one more Go test. S9b (approvals) and the org chart, dashboard, audit and palette slices keep, port or delete each of these pages and say which.

## 1. Product

People is the HR system of record for **Nordvik Group AS**, a fictional software and
logistics company of about 3 000 employees in Oslo (head office), Bergen, Trondheim,
Stockholm and London. It holds who works where, for whom and for what pay, and what was
true on any earlier date and what is planned for a later one; it runs time off with
balances that can be audited row by row, approval chains and an absence calendar; it runs
review cycles with calibration, onboarding and offboarding checklists, salary bands and a
yearly pay round; and it shows each person only the fields their role and their relation
to the employee allow.

Measured against BambooHR, Personio, HiBob and Workday. What those do well and this app
must also do:

1. Every job and pay change has an effective date, may lie in the future, and the record
   and the organisation can be read "as of" any date (Workday, HiBob).
2. A leave balance is a ledger a person can check: granted, carried over, taken, expired,
   adjusted, each row dated and explained (Personio).
3. Requesting leave shows, before sending, the working days it costs by the person's own
   work pattern, the balance after, public holidays inside it and who else is away
   (Personio, BambooHR).
4. Approval follows a chain with deputies and escalation; the approver decides from an
   inbox with the keyboard, can undo a slip and can ask a question (Workday inbox).
5. Field-level access: a manager sees the team's job data and emergency contacts but not
   pay; the employee sees who looked at their pay and documents; an administrator can
   preview what each role sees (HiBob, Workday).
6. Managers propose, HR and payroll approve: a promotion or a bank-account change is a
   request with a chain, not a form only HR may type into (Workday, HiBob).
7. Review cycles move through phases and end in a calibration session where ratings are
   adjusted against a guide distribution (Lattice-style, Workday).
8. Onboarding and offboarding are checklists whose tasks are real work (upload, fill in,
   acknowledge) and that start by themselves when someone is hired or leaves (BambooHR).
9. Headcount, turnover and absence reports agree with the records, to the person and the
   day, and can be exported; the equality statement a Norwegian employer must produce is
   one of them.

Five-minute demo (the README's guided tour; S26 runs it as the browser case TOUR with
`--clock 2026-12-14`). The people it names are fixed seed rows (3.4, "Named people").

1. Sign in as `hr`. Home shows headcount, joiners and leavers this month, sick-leave rate,
   "Away today", "Requests waiting" and a "Latest activity" list; within 20 seconds a new
   line arrives in the list and "Requests waiting" or "Away today" changes (the ticker).
2. Ctrl+K, type "nyg", Enter: the record of Ingrid Nygaard (10010). Tab "Job and pay":
   band, position in range, and a promotion scheduled from the first of next month.
3. Ctrl+K, "jonas berg" (10011, no scheduled change). "Change job or pay": promote with a
   date next month; the salary field refuses a figure over the band until "Outside the
   band" is ticked. Save. The record shows it as scheduled.
4. "History": the timeline of records; pick one and see what changed; "Compare" two; set
   "As of" to a date last year and the header says what was true then.
5. Organisation, "By reporting line", "As of" the first of next month: a banner lists the
   planned moves (Ingrid's and Jonas's among them).
6. Sign in as `employee` (use "Switch demo user" in the user menu). "Request time off":
   pick Monday to Friday of the week of the next 17 May; for 2027 the preview says
   "4 working days: Monday 17 May is a public holiday", "Counts against your 2027
   entitlement (projected)", the balance after, and who is away; send.
7. Switch to `manager`. Inbox: the request, with the team's absences beside it; press `a`
   to approve, then `u` to undo, then `a` again; the absence calendar shows it.
8. As `manager`, open a report's record: pay shows "Restricted: needs Pay: see team".
9. Switch to `admin`. Roles: tick "Pay: see team" for managers; "Preview access" shows
   the cell change before saving; save. Back as `manager` the pay appears; as `employee`,
   "Who has seen my data" lists the manager.
10. As `hr`: Reviews, cycle "H2 2026" (seeded in the calibration phase), Calibration for
    Platform: the proposed ratings sit above the guide; change two in the grid, the
    distribution chart follows, save. (Tier 2.)
11. As `hr`: Onboarding, Sofie Dahl's checklist (one task open in the active stage):
    complete it; the stage is done and the next one opens in the Process tab. (Tier 2.)
12. Settings: Norwegian, dark, compact. Everything follows, also after reload.

Steps 10 and 11 are in the tour only when their slices are ticked.

## 2. Roles and permissions

One role per user. Being a manager for record rules is **derived**, not a role: whoever has
direct or indirect reports gets the team rules, whatever the role (an HR partner who leads
a team approves that team's leave).

| Role | Demo user (email, all `@people.example`) | Who |
|---|---|---|
| `employee` | `employee`, `newhire` (starts in 9 days, onboarding open) | everyone without another role |
| `manager` | `manager` (8 direct reports, one is `employee`), `director` (the manager's manager; second approver, deputy) | people leaders |
| `hr` | `hr` | HR partners |
| `payroll` | `payroll` | pay, bands, exports, bank-account checks; no reviews, no medical documents |
| `auditor` | `auditor` | read-only: records without pay amounts, leave, audit log, reports |
| `admin` | `admin` | users, roles, policies, settings; every permission, locked |

Eight demo users, passwords `people-<name>-1` (COMMON 1.5), listed by `GET /api/demo-users`.
A ninth seeded account, `deactivated@people.example`, is inactive (edge case).

Permissions (32). Default grants in the columns; `admin` has all.

| Permission | employee | manager | hr | payroll | auditor | Meaning and record rule |
|---|---|---|---|---|---|---|
| `directory.view` | x | x | x | x | x | names, titles, departments, work contact of everyone |
| `profile.editOwn` | x | x | x | x | | own phone, address, emergency contacts, bank account |
| `personal.viewTeam` | | x | | | | reports': private phone, emergency contacts (not birth date, address, national id) |
| `personal.viewAll` | | | x | | | all personal fields of everyone |
| `personal.editAll` | | | x | | | |
| `employment.viewAll` | | | x | x | x | contract type, FTE, probation, notice, history of records; own and reports' always |
| `employment.propose` | | x | | | | propose a job or pay change for a report (tier 2, S27) |
| `employment.change` | | | x | | | job changes, termination |
| `compensation.viewTeam` | | | | | | reports' pay (off by default: demo step 9) |
| `compensation.viewAll` | | | x | x | | own pay is always visible to oneself |
| `compensation.change` | | | x | x | | pay records; approving a bank-account change |
| `bands.manage` | | | | x | | |
| `employee.create` | | | x | | | |
| `org.manage` | | | x | | | departments, bulk reassign, shared views |
| `leave.request` | x | x | x | x | | own leave |
| `leave.viewTeam` | | x | | | | reports' requests with type and reason |
| `leave.viewAll` | | | x | | x | |
| `leave.approve` | | x | x | | | only where one is a pending approver of the step |
| `leave.override` | | | x | | | decide for an approver; shorten leave that has started |
| `leave.manage` | | | x | | | types, policies, holidays, adjustments, year end |
| `calendar.view` | x | x | x | x | x | own team's absences; the type shows only with `leave.viewTeam`/`viewAll` or on one's own |
| `reviews.participate` | x | x | x | x | | own forms, forms one authors, own goals |
| `reviews.manage` | | | x | | | cycles, calibration, all forms |
| `checklists.work` | x | x | x | x | | tasks assigned to oneself |
| `checklists.manage` | | | x | | | all runs |
| `documents.manage` | | | x | | | all documents; own documents marked for the employee are always visible to them |
| `reports.view` | | | x | x | x | headcount, turnover, absence (managers get the team's figures on Home without it) |
| `reports.compensation` | | | x | x | | pay figures in reports, equality statement, pay round |
| `audit.view` | | | x | | x | |
| `export.csv` | | | x | x | x | server CSV exports |
| `users.manage` | | | | | | admin only |
| `roles.manage` | | | | | | admin only; includes "Preview access" |

Enforcement on the server:

- Grants live in the table `role_permissions(role, permission)`, are cached in the
  `Server` value and reloaded after `PUT /api/roles/grants`. This differs from COMMON 1.6
  (a Go map only) because field access is People's subject: the six roles are fixed, and
  what an administrator sets at run time is which role holds the permissions that open
  each field group, with a `Klar.Compare` preview of the effect (screen 32). Custom roles
  are not part of People; Console is the app that shows those.
  The default rows are inserted by migration 4 itself (SQL generated from the Go map
  `defaultGrants`; `TestDefaultGrantsMatchMigration` proves the two agree), so a database
  started without `--demo` has working routes. `admin` is locked: its grants cannot be
  changed (422 `roleLocked`). Routes still name one permission each in `routes.go`;
  routes that everyone may call but that are scoped per record name `directory.view` and
  check inside.
- Field groups. `groupsFor(user, employee) -> {public, personal, employment, compensation,
  documents}` each `none | limited | view | edit`, from the permissions above plus
  self/report relation (report = the user is anywhere above the employee in the manager
  chain, by a recursive query on `employees.manager_id`, at most 12 levels). The JSON of an
  employee **omits** the keys of a group the user may not see and carries
  `"access": {"personal":"limited", "compensation":"none", ...}` so the client can say why.
  A write that contains a field of a group the user may not edit is 403, not a silent drop.
- A record the user may not know exists (a leave request of another team, a document) is
  404; one they may see but not change is 403 (COMMON 1.6).
- `access_log` (one row per viewer, employee, group and day) is written by exactly three
  reads: `GET /employees/{id}` when the compensation group is returned for another
  person, `GET /employees/{id}/records` when pay rows are returned for another person,
  and a document download. Lists, reports and exports write one audit row instead
  (`export.csv`, `report.view`), never 25 access rows per page. The employee sees the
  list on their own record.
- `GET /employees/{id}?viewAs=<userId>` (permission `roles.manage`) answers what that user
  would get, by running `groupsFor` for them; it writes no `access_log`. With a query
  `grants=` it uses unsaved matrix cells, so the administrator sees an effect before Save.

What a forbidden user sees: a navigation entry they cannot use is not built; a Home tile
is built only when `can` holds its permission (the auditor's Home has the company tiles
and no "My time off"); an address they may not open shows the No access page naming the
permission ("You need: Audit log: view"); inside a record a hidden group is a row
"Restricted" with the permission's name; a disabled action has a tooltip with the reason
(`Tooltip.wrap`, `Button.ariaDisabled`).

Under `--demo` only, the user menu has "Switch demo user": `POST /api/demo-session
{email}` (registered only with `--demo`, accepts only the demo users) signs in as that
user and the client stays on the same address. The tour uses it in place of six sign-ins.

## 3. Domain model

Migration 4 onward (1 to 3 stay as committed). All tables that are edited have `version`.
Money is integer minor units plus a currency code. Dates are `YYYY-MM-DD` text, in SQLite
and in JSON.

How a moment travels: UTC RFC 3339 text in SQLite (COMMON 1.2), and in JSON **Unix
milliseconds as a number, in a field named `at` or ending in `At`** (`createdAt`,
`updatedAt`, `decidedAt`, `doneAt`, `readAt`; the rule of COMMON 1.11 for new apps, the
same as Ledger, Fleet, Tracker, Pulse, Campus and Console). A moment that has not happened
is `null`. The client reads every one with a single decoder, `Api.moment`
(`Decode.map Time.millisToPosix Decode.int`), and never turns text into a moment.
Request bodies carry no moments: the client sends dates, the server stamps the time. The
committed code does it the other way (section 0); S3a changes the Go fields and the client
decoders in the same slice, and `TestMomentsAreUnixMillis` keeps every later route to it.

 Migrations 4, 5 and 6 are tier 1 and land in that order; the later ones
are named by area and take the next free number in the order their slices land.

### 3.1 Tables

Migration 4 (S3b, refit): drop `sessions`, `preferences` (children first; foreign keys are
on); recreate `users` without the role `CHECK` (copy rows) with `active INTEGER`,
`version`, `last_sign_in_at`; new `sessions(token_hash PK, user_id, expires_at,
created_at)`, `preferences(user_id PK, json)`; drop and recreate `idempotency` per COMMON
1.8; `ALTER TABLE audit RENAME TO audit_log` then add `detail TEXT`, `idempotency_key
TEXT`, rename `actor_id`/`actor_name` to `user_id`/`user_name`, index `(at, id)`;
`role_permissions(role, permission, PRIMARY KEY(role, permission))` with the default rows
inserted; `meta(key PK, value)` (`seed_version`, `rolled_to`); `saved_views(id, user_id,
list, name, json, is_shared, is_default, position)` index `(user_id, list)`.

Migration 5 (S5, organisation and records). Reference data and backfill are part of the
migration, so a database that was not freshly seeded still meets the invariants: one
`locations` row per distinct `employees.location` (Copenhagen keeps DKK); per employee one
open `employment_records` row and one open `compensation_records` row from the snapshot
columns (`INSERT ... SELECT`, `effective_from = hire_date`, reason `hire`);
`employees.salary_minor = salary * 100`; `fx_rates` for SEK, GBP, DKK; `settings` rows.

| Table | Key columns | Indexes |
|---|---|---|
| `locations` | id, name, country (`NO`/`SE`/`GB`/`DK`), currency (`NOK`/`SEK`/`GBP`/`DKK`) | |
| `holidays` | country, day, name_en, name_nb; PK (country, day) | |
| `employees` (add) | country, location_id, job_family, level (1-7), fte_percent (default 100), work_days (ISO weekdays as text, default `'12345'`), probation_end, notice_months, termination_date, termination_reason, gender (`''`/`f`/`m`/`x`), national_id (masked on output), bank_account, private_phone, preferred_name, salary_minor, currency | `(location_id, id)`, `(termination_date)`, `(level, id)` |
| `emergency_contacts` | id, employee_id, position, name, relation, phone | `(employee_id, position)` |
| `departments` (add) | hr_partner_id, min_coverage_percent (default 50), active, version, updated_at | `(parent_id, id)` |
| `employment_records` | id, employee_id, effective_from, effective_to (NULL = open), department_id, title, job_family, level, manager_id, location_id, employment_type, fte_percent, work_days, reason (`hire`/`promotion`/`transfer`/`reorganisation`/`contract`/`correction`/`termination`), note, created_by, created_at, cancelled_at | `(employee_id, effective_from)`, `(effective_from, effective_to)`, `(department_id, effective_from)`, `(manager_id, effective_from)` |
| `compensation_records` | id, employee_id, effective_from, effective_to, salary_minor (per year at 100 % FTE), currency, bonus_percent, band_id, reason (`hire`/`merit`/`promotion`/`market`/`correction`), note, created_by, created_at, cancelled_at | `(employee_id, effective_from)` |
| `salary_bands` | id, job_family, level, currency, min_minor, mid_minor, max_minor, version; UNIQUE (job_family, level, currency) | |
| `fx_rates` | currency PK, nok_numerator, nok_denominator, as_of | |
| `access_log` | viewer_id, employee_id, grp, day, PK of the four | `(employee_id, day)` |
| `settings` | key PK, value (company name, `hr_fallback_id`, `it_contact_id`, `payroll_contact_id`, `ceo_id`) | |

The snapshot of pay is `employees.salary_minor` + `currency`. The old column `salary` is
no longer written or read. JSON carries `salaryMinor` and `currency` (decoded with
`Money.minorDecoder`); S5 changes the client decoders that read `salary` in the same slice.

Migration 6 (S9a, leave). It inserts the five `leave_types` and one default policy per
type and country, so leave works without the demo seed.

| Table | Key columns | Indexes |
|---|---|---|
| `leave_types` | code PK (`vacation`, `sick`, `care`, `parental`, `unpaid`), name_en, name_nb, has_balance, private (shown as "Away" to peers), tone, position | |
| `leave_policies` | id, type_code, country, method (`grant`/`monthly`/`none`), annual_c, extra_from_age, extra_c, carry_cap_c, carry_expiry (`MM-DD` or NULL = carried days do not expire), half_days, min_notice_days, max_days, negative_limit_c, statutory_min_c, chain (`none`/`manager`/`manager_hr`/`hr`), hr_step_over_days, selfcert_max_days, selfcert_max_spells, employer_period_days, followup_plan_day, dialogue_meeting_day, version; UNIQUE (type_code, country) | |
| `leave_ledger` | id, employee_id, type_code, leave_year, effective, kind (`opening`/`grant`/`accrual`/`carry_over`/`taken`/`reversal`/`expired`/`carry_expired`/`adjustment`), amount_c (signed), request_id, note, created_by, created_at | `(employee_id, type_code, leave_year, effective)`, `(leave_year, type_code, employee_id)`, `(request_id)`, `(effective, id)` |
| `leave_requests` (add) | version, half_start, half_end, amount_c, needs_certificate, is_open (0/1), grade_percent (default 100), registered_by, updated_at (the old `kind` column holds `leave_types.code`; `days` stays as whole days rounded up) | `(created_at, id)` |
| `leave_days` (add) | type_code, department_id, part_c (1 to 100) | `(day, department_id, type_code)` |
| `leave_comments` | id, request_id, author_id, body, created_at | `(request_id, id)` |
| `approval_steps` | id, subject (`leave`/`change`/`bank`/`merit`), subject_id, position, label, quorum (`any`/`all`), due | `(subject, subject_id, position)` |
| `approval_approvers` | step_id, employee_id, decision (`pending`/`approved`/`rejected`), decided_at, comment, acting_for; PK (step_id, employee_id) | `(employee_id, decision)` |
| `delegations` | id, manager_id, delegate_id, from_date, to_date, created_at | `(manager_id, from_date)` |
| `notifications` | id, employee_id, kind, params (JSON), entity, entity_id, created_at, read_at, dismissed_at | `(employee_id, id)` |

Migration "checklists" (S17, tier 2): drops `onboarding_tasks` after copying nothing (its
rows are B1 seed content); S17 deletes the old routes, handlers, tests and client
decoders that used it in the same slice.

| Table | Key columns |
|---|---|
| `checklist_templates` | id, kind (`onboarding`/`offboarding`), name, country (`''` = any), definition (the app's own JSON, 3.2), items (JSON: node id -> list of `{id, title_en, title_nb, owner, dueOffsetDays, kind, param}`), active, version, updated_at |
| `checklist_runs` | id, template_id, template_version, definition, items (both copied at start), employee_id, kind, anchor_date, status (`running`/`done`/`cancelled`), active_node, version, started_at, finished_at; index `(status, anchor_date)`, `(employee_id)` |
| `checklist_steps` | run_id, seq, node_id, outcome (`completed`/`chosen`), label, by_id, at; PK (run_id, seq): the log of moves |
| `checklist_tasks` | id, run_id, node_id, item_id, title_en, title_nb, owner (`hr`/`it`/`manager`/`employee`/`payroll`), assignee_id, due_date, kind (`tick`/`document`/`details`/`acknowledge`), param, status (`open`/`done`/`skipped`), done_by, done_at, note, version; index `(assignee_id, status, due_date)`, `(run_id, node_id)` |

Migration "documents" (S18b, tier 2): `documents(id, employee_id, category (`contract`/
`certificate`/`identity`/`medical`/`policy`/`other`), title, file_name, mime, size, sha256,
content BLOB, expires_on, for_employee INTEGER, uploaded_by, uploaded_at, deleted_at)`;
index `(employee_id, uploaded_at)`, `(expires_on)`.

Migration "reviews" (S19, tier 2): drops `reviews`; S19 deletes the old routes, handlers,
tests and client decoders that used it.

| Table | Key columns |
|---|---|
| `review_cycles` | id, name, period_from, period_to, self_due, manager_due, calibration_due, audience (the query string of an employee filter, 3.2), status (`draft`/`self`/`manager`/`calibration`/`shared`/`closed`), version |
| `review_forms` | id, cycle_id, employee_id, kind (`self`/`manager`), author_id, status (`not_started`/`draft`/`submitted`), overall (0-5), summary (Markdown), strengths, growth (plain text), submitted_at, version; UNIQUE (cycle_id, employee_id, kind); index `(author_id, status)` |
| `review_ratings` | form_id, competency (`delivery`/`collaboration`/`craft`/`ownership`/`leadership`), rating (1-5), comment; PK (form_id, competency) |
| `review_results` | cycle_id, employee_id, department_id, manager_id, proposed (from the manager form), final, potential (`''`/`low`/`medium`/`high`), note, calibrated_by, calibrated_at, shared_at, acknowledged_at, version; PK (cycle_id, employee_id); index `(cycle_id, department_id)` |
| `goals` | id, employee_id, title, description, status (`open`/`achieved`/`missed`/`dropped`), progress (0-100), due_date, version; index `(employee_id, status)` |
| `goal_updates` | id, goal_id, progress, note, by_id, at; index `(goal_id, id)` |

Migration "pay round" (S22, tier 2): `merit_rounds(id, name, effective_date, budget_bp,
status (`draft`/`submitted`/`approved`/`rejected`/`applied`), version)`,
`merit_lines(round_id, employee_id, department_id, manager_id, current_minor, currency,
proposed_minor, suggested_bp, note, version, PRIMARY KEY(round_id, employee_id))`,
`merit_guide(rating, ratio_band (`low`/`mid`/`high`), suggested_bp, PRIMARY KEY(rating,
ratio_band))`.

Migration "proposals" (S27, tier 2): `change_requests(id, employee_id, kind
(`change`/`bank`), payload (JSON: the body of the change form, or the new account),
status (`pending`/`approved`/`rejected`/`cancelled`), requested_by, created_at,
decided_at, version)`; index `(employee_id, status)`.

### 3.2 Invariants and state machines

Employee state (derived in SQL from stored facts, with today as a parameter; the list
filter `state` uses the same expression): `starting` (hire_date > today), `leaving`
(termination_date >= today), `terminated` (status = 'terminated'), `on_leave` (status =
'on_leave': an approved leave of 30+ calendar days is in progress), else `active`.

Records (job and pay, same rules; Go test names in section 9):

- Per employee the non-cancelled records do not overlap and have no gap: each
  `effective_to` is the day before the next `effective_from`; exactly one is open.
- A change at date D: D >= hire_date. D after the open record's start: the open record is
  closed at D-1 and a new one added. D equal to its start: reason must be `correction`,
  the row is updated in place and each changed field goes to `history`. D before it: 422
  `effectiveBeforeLatest` on `effectiveFrom`.
- At most one future record per employee and kind; a second is 422 `changeAlreadyScheduled`
  until the first is cancelled (`cancelled_at` set, the previous record reopened). This is
  a product decision, written under "Limits" in SPEC.md: the change form shows the
  scheduled change in an `Alert` with "Cancel it and continue" (one confirmed action that
  cancels it and keeps the draft).
- If D <= today the snapshot on `employees` is updated in the same transaction; if later,
  roll-forward applies it on the day.
- A new manager must be active on D and must not be the employee or below the employee.
- Pay: the currency is the location's currency; salary outside the band's min..max is 422
  on `salaryMinor` naming the range unless `outsideBand: true`; a decrease needs a note.
- No change to a terminated employee. Termination: `lastDay` >= today - 30; reason one of
  `resignation`/`dismissal`/`retirement`/`contractEnd`/`other`; if the person has direct
  reports on the last day the request must name `successorId` (422 `successorRequired` on
  that field), and the reports get a record with reason `reorganisation` from lastDay + 1.
  Termination is exempt from the one-future-record rule: a scheduled record that starts
  after the last day is cancelled, and the preview says so. Built in three steps: S5 sets
  the record, the snapshot, the reports' records and cancels scheduled records; S9a adds
  "approved leave after the last day is cancelled with reversal rows"; S17 adds "an
  offboarding run starts".

The organisation as of a date D (past or future): a person's department and manager on D
are those of the employment record that covers D. `GET /departments/tree?asOf=` and
`GET /employees/{id}/reports?asOf=` answer from `employment_records`
(`effective_from <= D AND (effective_to IS NULL OR effective_to >= D)`, not cancelled);
without `asOf` they answer from the snapshot.

Leave request: `pending -> approved | rejected | cancelled`; `rejected` and `cancelled`
are final. A type whose chain is `none` (sick, care) is created `approved`
("registered"). Editing a pending request resets its approvals and raises `version`; a
decision on a request that is no longer pending is 409 `notPending`.

- Cancelling an approved leave that has **not started** (by the employee, or by
  `leave.override`): status `cancelled`, a `reversal` row for the whole amount.
- A leave that **has started** is never cancelled, it is shortened (`leave.override`
  only): `end_date` = yesterday, `amount_c` and `leave_days` recomputed, status stays
  `approved`, a `reversal` row for the returned part, audit action `leave.shorten`. So
  the ledger invariant below holds without exception.
- The approver who decided may revoke that decision
  (`POST .../decision/revoke`) while no later step has a decision and the first day has
  not passed; if the decision had approved the request, the `taken` row is reversed and
  the request is `pending` again. Later: 409 `tooLateToRevoke`.

Leave rules, all in one function `checkLeave(db, employee, input, today)` used by the
preview and by create (so the preview never lies):

1. `from <= to`, both within today - 30 days .. today + 400 days (sick: not after today + 1).
2. Working days = the days of the range that are in the employee's `work_days` on that
   date (from the employment record) minus the `holidays` of the employee's country; a
   half day at either end counts 50 centidays when the policy allows half days; zero
   working days is 422. The preview names the pattern when it is not Monday to Friday
   ("3 working days (you work Monday to Wednesday)").
3. No overlap with another pending or approved request of the same person (`leave_days`).
4. `min_notice_days` before the first day; `max_days` per request.
5. Balance, per leave year the request touches; available - amount >= -`negative_limit_c`.
   - Current leave year: available = `SUM(amount_c)` of the year's ledger rows (monthly
     policies: plus the accruals still to come up to the request's last month) minus the
     amounts of pending requests in that year.
   - A later leave year (its `grant` row is not posted yet): available = projected
     entitlement (the amount the grant function would post on 1 January: `annual_c`, plus
     `extra_c` from the year the person turns `extra_from_age`, scaled by work pattern)
     + projected carry-over (min(max(0, the current year's available), `carry_cap_c`))
     + the year's ledger rows already there (`taken` and `reversal` rows of leave
     approved ahead) - pending amounts in that year. The preview answers
     `projected: true` and the page says "Counts against your 2027 entitlement
     (projected)". `taken` rows may therefore precede the year's `grant` row.
   One function `availableFor(employee, type, year, today)` holds both cases and is the
   one the cards, the preview, the balances list and the invariant test use.
6. Sick: longer than `selfcert_max_days` calendar days, or more than
   `selfcert_max_spells` spells in the last 12 months, sets `needs_certificate`; it is
   not refused. The flag clears when a `medical` document is attached to the request
   (tier 2, S18b).
7. The preview also returns, without refusing: holidays inside the range, teammates away
   on each day (same manager), whether the department falls under
   `min_coverage_percent` on any day, and who will approve.

Approval chain, built at creation into `approval_steps`:

- Step 1 "Manager", quorum `any`: the manager on the first day and, if a `delegations`
  row of that manager covers today (the day of creation), the delegate (`acting_for` =
  the manager). Step 2 "HR", quorum `any`: the department's `hr_partner_id`, only when
  the chain is `manager_hr` or the amount is over `hr_step_over_days`. Chain `hr`: only
  the HR step.
- The requester is dropped from every step's approvers: one never approves one's own
  request. If the Manager step is then empty, or the manager is terminated or on leave
  of 30+ days on the first day, the next manager up the chain takes it; if there is
  none (the CEO, or the CEO's reports when escalating), the step is omitted.
- If the HR step is empty or `hr_partner_id` is NULL, its approver is the employee named
  in `settings.hr_fallback_id` (seeded: the `hr` demo user). If that is the requester,
  the step has no named approver and any holder of `leave.override` except the requester
  may decide it. A chain with no step at all is approved at creation.
- A step whose `due` (5 working days after creation) passes gets the manager's manager
  added as approver by roll-forward, with a notification; with no manager above, the HR
  fallback is added.
- The quorum rules must match what `Klar.ApprovalFlow` derives (`status`,
  `stepIsRejected`): the lane reads the doc and writes the Go rule table from it, so the
  page and the server never disagree. A holder of `leave.override` decides as a new
  approver row with `acting_for`.
- A comment on a request by an approver (`leave_comments`) notifies the requester; the
  request stays pending and its Inbox summary starts with "Question asked".

Ledger: the balance of a type in a leave year (calendar year) is `SUM(amount_c)` of that
year's rows. "Taken" on a card = `taken` + `reversal` rows with `effective` <= today;
"planned" = those dated later plus pending requests. Postings:

- `grant` on 1 January (or the hire date, pro rata by remaining whole months, rounded to
  a half day) for `method = grant`, scaled by `len(work_days) / 5` and with `extra_c`
  from the year the person turns `extra_from_age`; `accrual` on the first of each month
  for `method = monthly`: `annual_c / 12` rounded down, the December row takes the
  remainder.
- `taken` at approval, one row per leave year, dated the first day in that year;
  `reversal` at cancellation, shortening or a revoked decision.
- Year end (roll-forward crossing 1 January): unused = max(0, last year's balance);
  `carry_over` of min(unused, `carry_cap_c`) into the new year and `expired` of the rest
  in the old; then the new year's `grant`.
- On `carry_expiry` (only where the policy has one): `carry_expired` of max(0, carry_over
  - days taken from 1 January up to and including that day, counted from `leave_days`
  rows (`part_c`), not from ledger rows, so a leave that straddles the day counts only
  its days before it).
- `adjustment` by `leave.manage`, with a required note.
- Invariant (Go property test over the seed and after the ticker): for every employee and
  type, `SUM(amount_c)` of `taken` + `reversal` rows equals minus the sum of `amount_c` of
  their approved requests; `availableFor` of the current and the next year is never below
  -`negative_limit_c` except through `adjustment`.

Seeded policies (what a Nordic HR practitioner expects; the words are in section 7):

| Type, country | Rule |
|---|---|
| Vacation NO | grant 2500 (five weeks, counted in working days Monday to Friday: "arbeidsdager"); `extra_c` 500 from age 60; carry cap 1200; no carry expiry; statutory minimum 2100; over 10 days adds the HR step |
| Vacation SE | grant 2500; carry cap 500 (days above 20 may be saved); no carry expiry; statutory minimum 2500 |
| Vacation GB | monthly 2500 a year; carry cap 500, carried days expire 03-31 (an employer rule: the one policy that shows `carry_expired`); statutory minimum 2000 |
| Sick NO | chain `none`; self-certified 3 days x 4 spells; `employer_period_days` 16, `followup_plan_day` 28, `dialogue_meeting_day` 49 |
| Sick SE, GB | chain `none`; self-certified 7 days |
| Care | a plain yearly count of 1000, no carry, chain `none` |
| Parental | chain `hr`, notice 28 days, no balance |
| Unpaid | chain `manager_hr`, no balance |

A policy edited below `statutory_min_c` warns on the form and is saved (the server does
not refuse it).

Sick leave follow-up (tier 2, S28; until then sick leave is a closed range the employee
registers): `to` may be empty, which sets `is_open`; while open, roll-forward appends the
day's `leave_days` row and moves `end_date`; `POST /leave/requests/{id}/return` closes it
on a last day; `grade_percent` (20 to 100) is the `part_c` of each day; a holder of
`leave.viewTeam` may register sick and care leave for a direct report (`registered_by`);
roll-forward creates Inbox tasks for the manager on `followup_plan_day` and
`dialogue_meeting_day` of a spell, and the request page shows "Day 12 of 16 in the
employer period".

Change proposals and bank-account checks (tier 2, S27; until then `employment.change`
holders type changes directly and one's own bank account saves at once):

- `change`: a holder of `employment.propose` files the change form for a report. It is
  stored in `change_requests`, not applied. Chain: step 1 the proposer's manager
  (director), step 2 the department's HR partner, built with the same fallback rules as
  leave. On the final approval `scheduleChange` runs in the same transaction with the
  payload; if it refuses now (another change was scheduled meanwhile), the decision is
  409 with the rule's code and the request stays pending. The proposer sees the band
  only as "inside" or "outside" unless they hold `compensation.viewTeam`.
- `bank`: a changed `bankAccount` in `PUT /employees/{id}` by the employee is held as a
  `change_requests` row; the old account stays in force; one step "Payroll" (the
  employee in `settings.payroll_contact_id` and every active user with role `payroll`,
  quorum `any`). The record shows "Pending approval by Payroll". Approve applies it;
  both outcomes notify the employee.

Review cycle: `draft -> self -> manager -> calibration -> shared -> closed`, forward only,
by `reviews.manage`. The audience is an employee filter (employment type, department with
sub-departments, location, level, hired before), stored on the cycle as the query string
of `GET /employees`; the count on the cycle form is that list's `total`. Launch
(`draft -> self`) creates a self form and a manager form for every active employee the
filter matches (no manager form for a person without a manager). A form may be submitted
while the cycle is in its own phase or a later one before `calibration` (a late self form
is accepted during `manager`). Leaving `manager` with forms not submitted needs
`force: true` and reports the count. Entering `calibration` fills
`review_results.proposed` from the submitted manager forms. Visibility: one's own self
form always; the manager's form and the final rating only from `shared`; a manager sees a
report's self form once submitted; `note` and `potential` only with `reviews.manage`. A
submitted form is read-only (409 `alreadySubmitted`).

Checklist run. The definition is the app's own JSON, stored as text and parsed by Go and
by the client (no library format is stored):

```json
{"nodes":[{"id":"before","kind":"input|task|wait|decision|output","title_en":"","title_nb":""}],
 "edges":[{"from":"before","to":"wait","label":"","maxVisits":null}]}
```

Onboarding: Before the first day -> wait until the start date -> First day -> First week
-> First month -> decision "Probation" (`Confirmed` -> Done; `Extended` -> back to First
month, `maxVisits` 1, its due days counted from the day of the decision; `Ended` -> Done).
The outcome is confirmed in a dialog that names it and the person, and is shown on the
checklist afterwards. Offboarding: Notice -> Before the last day ->
wait until the last day -> After the last day -> Done. When a stage becomes active the
server opens its items as tasks (all at once, any order). Task kinds: `tick` (done by
hand); `document` (completes itself when a document of category `param` is uploaded for
the person; before S18b lands it behaves as `tick`); `details` (completes itself when the
personal fields named in `param` are non-empty; its link opens the edit form at that
section); `acknowledge` (shows a policy text and records who accepted and when). A
self-completing task cannot be ticked by hand, only skipped with a reason by
`checklists.manage`. When every task of the stage is done or skipped the stage completes
and the run moves along its one exit; a `wait` node completes in roll-forward when its
date is reached; a `decision` node is answered by the manager or HR with one of its
labels. Each move appends to `checklist_steps`. Reaching the output node sets `done`.
The server's answer for a run carries, per node: status (`waiting`/`active`/`done`),
visits, and the open task count, so the client draws the process without an engine.

Pay round: `draft -> submitted -> approved -> applied`, or `submitted -> rejected ->
draft`. Lines are made for every active employee at creation; `suggested_bp` comes from
`merit_guide` by the last closed cycle's final rating and the compa-ratio band (under
90 %, 90 to 110 %, over 110 %). A manager with reports edits only the lines of people
below them; `reports.compensation` sees all sheets. Submit is refused (422 `overBudget`
with the amounts) when, in any currency, the sum of increases exceeds `budget_bp` of the
sum of current salaries of the lines, or when a proposed salary is below the current one
or outside the band without a note. Approval: `approval_steps` with the two approvers
named on the round (the Chief People Officer, then the Chief Financial Officer). Applying
creates one `compensation_records` row per changed line at the round's date, through the
same function as a manual change.

### 3.3 Time, money, numbers

- The company's day is the date in `Europe/Oslo`: `c.today()` uses
  `time.LoadLocation("Europe/Oslo")` with `import _ "time/tzdata"` (standard library, so it
  works on Windows). Leave and effective dates are plain dates with no zone. Moments show
  in the browser's zone (`Settings.withZone` from `Time.here`).
- `--clock <moment>` (the flag name all ten apps share; accepted only with `--demo`,
  otherwise the server refuses to start) sets where the server's clock starts: an RFC
  3339 moment, or a plain `YYYY-MM-DD`, which means 00:00 that day in `Europe/Oslo`. The
  clock runs on from there, so `c.now()`, `c.today()`, roll-forward and the ticker all
  advance from it, and the seed's `today` is its date. Browser files and the tour depend
  on it (section 9).
- Roll-forward `rollForward(db, today)`: idempotent, stores `meta.rolled_to`. It runs at
  startup, and **every request** compares `c.today()` with the cached `rolled_to` (one
  string compare); when they differ the server runs it once under a mutex before the
  handler. The ticker relies on the same check, so a server left running over midnight
  without `--simulate` still moves. For each day since `rolled_to`: apply due records to
  snapshots, set `terminated`/`on_leave`, post accruals, grants, year-end and carry
  expiry, extend open sick spells, complete `wait` nodes, escalate overdue approval
  steps, and write notifications (probation ends in 14 days, a document expires in 30
  days, a task is overdue, a work anniversary, a sick-leave follow-up is due). Each part
  is added by the slice that owns its tables.
- Leave amounts are centidays everywhere, shown with `Format.decimalUpTo` and the unit
  "days"/"dager"; never a float in Go or SQL.
- Salary is per year at 100 % FTE. Sums are per currency (`Money.totals`); a NOK
  equivalent uses `fx_rates` with `Money.convert` and is labelled "at the reporting rate
  of <date>". Compa-ratio = salary / band midpoint, shown as a percentage with one decimal.
- Numbers typed in tests use `10 000` or `10000` (KLAR-CAPABILITIES 2.6, NumberInput).

### 3.4 Seed

`seedDemo(store, today, size)` per COMMON 1.4, `rand.NewPCG(20260101, 7)`. Files
`seed.go` (driver, names, named people), `seed_org.go`, `seed_records.go`,
`seed_leave.go`, `seed_rest.go`. The seed calls the same posting functions as the
handlers for ledger rows (with prepared statements), so the invariants hold by
construction. The seed adds people and history only: roles, leave types, default
policies and locations of an old database come from the migrations (3.1).

| Table | Full | Small | Slice |
|---|---|---|---|
| employees | 3 650 (3 000 active, 40 starting, 610 left in the last 24 months; 8 % part-time with `work_days` `123`, `1234` or `135`) | 40 | S5 |
| departments / locations | 46 in 4 levels / 6 | 8 / 3 | S5 |
| employment_records | 7 400 | 80 | S5 |
| compensation_records | 9 800 | 100 | S5 |
| emergency_contacts | 4 500 | 50 | S5 |
| history | 14 000 | 300 | S5 |
| access_log | 9 000 (HR partner and payroll views clustered around pay-change dates; none by managers, so demo step 9 adds the first) | 40 | S5 |
| audit_log (last 120 days of activity) | 22 000 | 150 | S5 on |
| salary_bands / holidays | 168 (8 families x 7 levels x 3 currencies) / about 110 (three countries, three years; Easter computed) | same | S5 |
| leave_requests | 51 000 (60 of them sick with `needs_certificate`; 40 pending for more than 5 working days with the escalated approver present) | 180 | S9a small, S9c full |
| **leave_days** (largest) | **186 000** | under 600 | S9c |
| leave_ledger | 62 000 | 260 | S9c |
| approval_steps / approvers | 34 000 / 36 000 | 120 / 130 | S9b |
| delegations / leave_comments | 25 (3 active today, see below) / 600 | 3 / 6 | S9b |
| notifications | 3 000 | 30 | S16 |
| checklist_runs / tasks / steps | 1 500 / 16 500 / 6 000 | 6 / 60 / 20 | S17 |
| documents | 8 000 | 30 | S18b |
| review_forms / ratings / results | 27 000 / 54 000 (ratings for the two newest cycles only) / 13 500 | 70 / 250 / 35 | S19 |
| goals / goal_updates | 2 000 / 3 000 (the demo teams and a sample) | 40 / 40 | S19 |

About 570 000 rows with every slice landed; about 440 000 with tier 1 alone. Budget: 15 s
and 80 MB (COMMON 2.2), measured once in S5 and once in S9c. If over: audit rows to 60
days, then leave history to 18 months (still over 100 000 leave days).

Delegations: of the three active today none belongs to the `manager` demo user (J5 sets
that one itself); one belongs to the director's manager, so a seeded pending request of a
director's report shows a deputy in its `ApprovalFlow`.

Realism: sizes by department weight (Customer Support and Product Engineering largest);
span of control 5 to 10; levels pyramid-shaped; tenure skewed to short; hires peak in
August, September and January, leavers in March and after summer; vacation peaks in weeks
28 to 30, week 8, Easter week and the last week of December; sick leave is 4 to 5 % of
working days, higher in January and February; salaries spread around the band midpoint
with about 3 % outside the band; a small pay gap at levels 5 to 7 so the equality report
has something to show; manager ratings visibly inflated in two departments (Platform is
one). Names: Norwegian, Swedish and British lists by location, with `æøå`. Dates are
relative to `today`: 24 months back, 8 weeks ahead (approved leave, scheduled promotions,
people who start soon), and approved vacation up to 7 months ahead so the next summer has
rows. Seed text (job titles, department names, notes) is English in both languages; the
README says so. Documents (S18b) are readable text generated from the person's own record
(a contract with name, title, start date, notice months and signature lines; certificates
with issuer and expiry), not filler.

Named people, the same employee numbers in both sizes (the tour, the journeys and the
README use them):

| Number | Who | What the seed guarantees |
|---|---|---|
| 10001 | name of 120 characters | |
| 10002 | Siân O'Brien-Åsheim | |
| 10003 | every optional field empty | |
| 10004 | unpaid board observer | salary 0 |
| 10005 | long history | 210 `history` rows (the "200+ child rows" case of the small seed) and 9 job records |
| 10006 | aged 61 | vacation grant 3000 (the extra week) |
| 10007 | works Monday to Wednesday | `work_days` `123`, grant 1500 |
| 10008 | London employee | carried vacation days in the current year, so `carry_expired` and J18 have a case |
| 10010 | Ingrid Nygaard, Platform, level 4 | a promotion scheduled for the first of next month; salary inside the band |
| 10011 | Jonas Berg, Platform, level 3 | no scheduled change; salary 4 % under the band maximum |
| 10020 | Maja Lunde = `employee` | reports to 10021; one pending two-step vacation request; an unsubmitted self form in the open cycle |
| 10021 | Henrik Solberg = `manager` | leads Platform (12 people in the small seed), exactly 8 direct reports |
| 10022 | Astrid Haugen = `director` | manager of 10021 |
| 10023 | Kari Moen = `hr` | `hr_partner_id` of Platform; `settings.hr_fallback_id` |
| 10024 | Erik Lindqvist = `payroll` | `settings.payroll_contact_id` |
| 10025 | Priya Shah = `auditor` | London |
| 10026 | Tor Halvorsen = `admin` | |
| 10027 | Sofie Dahl = `newhire` | starts in 9 days; onboarding run with exactly one open task in the active stage |
| 10028 | deactivated user | |

Other edge cases, each named in the README: a leave request whose reason starts with
`=SUM(`; a pending request that starts today; a task due yesterday; a person leaving next
week; full seed only: department Customer Support with 380 members. Small seed layout:
8 departments in 3 countries (Platform 12 people, the other seven 4 each), people in all
five states, the 19 named people above, 180 leave requests inside the 600-row cap.
Review cycles: three closed, "H2 2026" in `calibration` with every manager form submitted
and `proposed` filled, and "2027 goals check-in" in `self`.

When the seed's shape changes, `seed_version` rises; a `--demo` start on an older database
prints "Demo data is from an older seed: delete data/people.sqlite for the new company"
and changes nothing. No lane or test touches `apps/people/data/`. Every lane that raises
`seed_version` says so under SHARED, and S26 asks the orchestrator to write into
STATUS.md: "delete apps/people/data/people.sqlite before the first demo".

## 4. Screens

36 routed screens plus Not found and No access. 19 of them and the two status pages are
tier 1; the required slices S18a (screens 5, 35) and S13b (27, 28) make it 23, which is 25
with the status pages, past COMMON's 24. Theme `Theme.violet` (INDEX assigns it to
People). All
screens: header from `PageHeader` with breadcrumbs, the four Remote states, both
languages, `X.settings` on every component. A server file (CSV, document) is fetched by a
`Button` whose message runs `Api.download url` (= `Browser.Navigation.load`); the server
answers `Content-Disposition: attachment`, so the page stays. `Link.download` is not used
for server files: it puts text the client already has into a `data:` address and asks no
server. `Table.exportCsv` stays for "what is on screen".

| # | Route | Name | Slice | Built from |
|---|---|---|---|---|
| 1 | `/sign-in` | Sign in | S4a | `Overlay.host`, `Settings.scope`, `Card`, `Form.Layout`, `Form.Submission`, `TextInput`, `PasswordInput`, `ListItem` (demo users), `SegmentedControl` (language) |
| 2 | `/` | Home | S13a | `Layout.grid`, `Stat`, `Chart` (line, bar, donut), `Card`, `Table` (my team), `Timeline` (latest activity), `ListItem`, `Alert.stale`, `Avatar`, `Progress` |
| 3 | `/inbox` | Inbox | S11a | `WorkQueue`, `ApprovalFlow`, `ConfirmDialog`, `Shortcut`, `Badge`, `Calendar`, `CommentThread`, `Alert.actions` (Undo) |
| 4 | `/people` | Directory | S4b; bulk, views, CSV in S8b | `ServerList` (table, filter bar, saved views), `Table.bulkActions`, `Avatar`, `Tag` (manager filter), `Modal`, `TreeSelect`, `Button` (CSV) |
| 5 | `/people/new` | New hire (wizard) | S18a | `Form` with `Spec.step`, `Form.stepper`, `Form.stepBody`, `Select.serverSearch`, `TreeSelect`, `MoneyInput`, `DatePicker`, `MaskedInput`, `DescriptionList` (review step), `LeaveGuard` |
| 6 | `/people/:id` and `/people/:id/:tab` | Employee record | S6 | `PageHeader.tabs`, `Breadcrumbs` (manager chain), `Tabs`, `RemoteView`, `DescriptionList`, `Card`, `Badge`, `Progress`, `Table`, `AuditLog`, `Avatar`, `Tooltip`, `Menu`; `Chart.line` (pay over time, S21) |
| 7 | `/people/:id/edit` | Edit personal details | S6 | `Form`, `Form.Spec` with `Spec.rows` (emergency contacts), `Form.Layout` sections, `MaskedInput`, `LeaveGuard`, `ConflictResolver` |
| 8 | `/people/:id/change` | Change job or pay | S7 | `Form`, `DatePicker`, `TreeSelect`, `Select.serverSearch`, `MoneyInput`, `Checkbox`, `Alert`, `Diff.fields` (what will change) |
| 9 | `/people/:id/history` | History and compare | S7 | `Timeline`, `Diff`, `Table` (selectable), `Compare`, `DatePicker` (as of), `SegmentedControl`, `Splitter` |
| 10 | `/org` and `/org/:id` | Organisation | S8a | `Splitter`, `SegmentedControl`, `Tree` (lazy), `DatePicker` (as of), `Alert`, `Diff.fields`, `DescriptionList`, `ServerList` (members), `Drawer` + `Form` (department), `TreeSelect`, `ConfirmDialog` |
| 11 | `/leave` | My time off | S10 | `Card`, `Progress`, `Stat`, `Table` (ledger, client mode with `groupBy` and `footerSum`), `Calendar` (marks), `Accordion`, `Alert` (year-end line) |
| 12 | `/leave/new` and `/leave/requests/:id/edit` | Request time off | S10 | `Form`, `Radio`, `DateRangePicker`, `Switch` (half days), `TextArea`, `Alert`, `DescriptionList` (preview), `Avatar.group` |
| 13 | `/leave/requests` | Leave requests | S11a | `ServerList` with saved views, `Table.bulkActions` (approve), `Button` (CSV, S11b) |
| 14 | `/leave/requests/:id` | Leave request | S10 | `ApprovalFlow`, `StateMachine`, `DescriptionList`, `ConfirmDialog`, `CommentThread`, `AuditLog`; `FileDrop` (certificate, S18b) |
| 15 | `/leave/calendar` | Absence calendar | S11b | `Table` (client mode, `custom` day columns, `pinned`, `footer`), `Badge`, `SegmentedControl`, `Select`, `Alert`, `Drawer`, `TimeGrid` (month, "My team" only) |
| 16 | `/leave/policies` | Leave policies and holidays | S12 | `Tabs`, `Table`, `Compare` (the three countries), `Drawer` + `Form`, `NumberInput`, `Select`, `Alert` |
| 17 | `/leave/balances` | Balances and ledger | S12 | `ServerList`, `Table.bulkActions`, `Drawer` (ledger of one person), `Modal` + `Form` (adjustment), `Button` (CSV) |
| 18 | `/reviews` | Reviews | S19 | `Tabs`, `CardList` (cycles), `Table` (my forms, forms I write, my goals), `Stepper`, `Progress` |
| 19 | `/reviews/cycles/:id` | Review cycle | S19 | `Stepper` (phases), `Stat`, `Chart.bar` (progress by department), `ServerList` (participants), `RuleBuilder` (audience, in the cycle form), `ConfirmDialog` |
| 20 | `/reviews/forms/:id` | Review form | S19 | `Form`, `Spec.rows` (competencies), `Form.segmented`, `Form.markdownEditor`, `Markdown`, `Compare` (self beside manager), `LeaveGuard` |
| 21 | `/reviews/cycles/:id/calibration` | Calibration | S20 | `DataGrid`, `Chart.bar`, `Chart.heatmap` (nine-box), `Select` (department, manager), `Form.Layout.unsavedChanges`, `LeaveGuard` |
| 22 | `/checklists` | Onboarding and offboarding | S17 | `Tabs`, `ServerList`, `Progress`, `Badge` |
| 23 | `/checklists/:id` | Checklist | S17 | `Tabs`, `ListItem`, `Checkbox`, `Progress`, `WorkflowNode`, `Workflow` (definition), `WorkflowBuilder.readOnly` (the diagram), `ConfirmDialog`, `Avatar` |
| 24 | `/pay` | Pay and bands | S21 | `Tabs`, `ServerList`, `Table.money`, `Chart.scatter`, `DataGrid` (bands), `Select` |
| 25 | `/pay/rounds/:id` | Pay round | S22 | `DataGrid`, `Stat`, `Money`, `ApprovalFlow`, `Alert` |
| 26 | `/documents` | Documents | S18b | `ServerList`, `UploadQueue`, `Modal`, `Select`, `DatePicker`, `Button` (download) |
| 27 | `/reports/workforce` | Headcount and turnover | S13b | `DateRangePicker`, `Chart.combo`, `Chart.line`, `Chart.bar` (`stacked`), `Chart.donut`, `Table` with `exportCsv`, `Stat` |
| 28 | `/reports/absence` | Absence | S13b | `DateRangePicker`, `Chart.line`, `Chart.heatmap`, `Table` with `groupBy`, `Stat` |
| 29 | `/reports/equality` | Equality statement | S21b | `Select` (year), `Table` (client mode, `groupBy`), `Chart.bar`, `Stat`, `Alert`, `Button` (CSV, print) |
| 30 | `/audit` | Audit log | S14b | `ServerList`, `Drawer`, `Diff`, `JsonViewer`, `Button` (CSV) |
| 31 | `/admin/users` | Users | S14a | `ServerList`, `Modal` + `Form`, `Switch`, `Select` |
| 32 | `/admin/roles` | Roles and permissions | S14a | `PermissionMatrix`, `Compare` (preview access), `Select.serverSearch`, `Drawer` |
| 33 | `/settings` | Settings | S4b; deputy in S11b | `Tabs`, `SegmentedControl`, `Select`, `Form`, `DateRangePicker` |
| 34 | `/search` | Search | S13a | `SearchInput`, `ListItem`, `Search.highlight`, `EmptyState` |
| 35 | `/print/confirmation/:id` | Employment confirmation | S18a | `Text`, `DescriptionList`, `Button` |
| 36 | `/print/equality/:year` | Equality statement, printed | S21b | `Text`, `Table`, `DescriptionList` |
| - | any other | Not found; No access | S4a | `StatusPage` |

Per screen (S = states beyond the common four; K = keys; N = what makes a practitioner nod).

1. **Sign in.** Card in the centre; demo users as a list that fills the form. S: wrong
   password keeps the email; 429 names the wait. K: Enter submits once.
2. **Home.** Role-aware; a block is built only when `can` holds its permission. Everyone
   with `leave.request`: "My time off" balance, my next leave, my tasks, my scheduled
   changes; `newhire` instead gets the onboarding task list with a `Progress` and the
   first day's facts (manager, location, start date). Anyone with reports: a client-mode
   `Table` "My team" of direct reports (avatar, title, state, away until, vacation days
   left, next review step, probation end; row opens the record). `reports.view`: company
   tiles: headcount with a 12-month trend, joiners and leavers this month, sick-leave
   rate this month against the same month last year (`Stat.lowerIsBetter`), "Away
   today", "Requests waiting"; charts: headcount by month (line), hires against leavers
   (bar), headcount by level-1 department (donut, at most 7 segments plus "Other";
   `Chart.onSelect` opens the directory filtered); "Latest activity": a `Timeline` of the
   last 15 audit rows the user may see. Each block is its own `Remote` from its own
   endpoint (`/me/home/{part}`), with retry. N: a number is a link to the list that
   proves it.
3. **Inbox.** `WorkQueue`: what waits for me, oldest first: leave approvals, and from
   their slices checklist tasks, review forms to write, probation decisions, change
   proposals, bank-account checks, sick-leave follow-ups. Detail pane: the request with
   its `ApprovalFlow`, the preview facts (days, balance after, teammates away as a small
   `Calendar` with count marks), the `CommentThread`, and the action buttons. S: empty =
   "Nothing waits for you" with a link to the absence calendar. K: `j`/`k`, `a` approve,
   `x` reject (dialog asks why), `u` undo my last decision, `e` open the record; after a
   decision the next item is selected (`WorkQueue.setSelected`) and an `Alert` with
   "Undo" stands above the queue (a toast lay over the buttons on a phone). N: reject needs a reason, approve does not; a question
   keeps the item pending.
4. **Directory.** Columns: name with avatar, employee number, title, department, location,
   manager, state badge, hire date. Filters in the bar: state, department (with
   sub-departments), location, employment type, level, hired between. `?managerId=<id>`
   is an address-only filter shown as a removable `Tag` above the list ("Reports to
   Henrik Solberg"); it is set by the "Direct reports" link on a record and by the
   shared view "My reports" (`managerId=me`). S8b adds: saved views stored on the server
   (four shared views are seeded: "Starting soon", "On probation", "Leaving", "My
   reports"); bulk actions (`org.manage`) "Change manager" and "Move to department", each
   a modal with an effective date, sent with `ServerList.target`; CSV of all matches.
   S: empty filter result offers "Clear filters"; an employee sees no bulk box. K: `/`
   focuses search.
5. **New hire.** Steps: Person, Job (department `TreeSelect`, manager search, location,
   start date, work pattern), Pay (band shown beside the field; outside-band tick),
   Onboarding (template choice with its stages listed; shown once S17 has landed, else
   the step is absent), Review. One request creates the employee, the first job and pay
   records, the vacation grant and (after S17) the onboarding run. S: a duplicate email
   comes back on step 1 (`Form.rejected` + `Form.goToProblem`). N: a start date in the
   future makes a "Starting" person who already shows in the organisation as of that day.
6. **Employee record.** Header: name, title, state badge, department link, and the manager
   chain upward as `Breadcrumbs`; actions by permission in a `Menu` (edit, change,
   terminate, preview access). Tabs as addresses: Overview (facts by group; a hidden
   group is a "Restricted" row; scheduled changes card; "Direct reports" with a link to
   the filtered Directory), Job and pay (current record, band and position in range as
   `Progress` with the compa-ratio, record history table; from S21 a `Chart.line` with
   `dates` of salary per effective date and the band's min, mid and max as three `dashed`
   series, drawn only when the compensation group is visible), Time off (S10), Documents
   (S18b), Reviews and goals (S19), Checklists (S17), Activity (`AuditLog` trail merged
   with the creation rows of job and pay records, so every record has a line even where
   the 120-day audit window has passed; and "Who has seen my data"). S: partial = a tab
   fails alone. N: "as today" facts and dated facts are visibly different sections.
7. **Edit personal details.** Sections: Name and contact, Home address, Emergency contacts
   (repeating rows, at most three), Bank and identity (`MaskedInput.norwegianBankAccount`
   for Norway, `iban` otherwise; national id shows only its last digits to all but
   `personal.viewAll`). Fields outside the user's groups are not drawn. 409 opens
   `ConflictResolver`. After S27 a changed bank account says "Sent to Payroll for
   approval" and the section shows the pending value beside the one in force.
8. **Change job or pay.** Kind (promotion, transfer, pay change, contract change,
   correction), effective date, then only the fields of that kind. A panel "What will
   change" is a `Diff.fields` of the current record against the draft. Warnings from the
   server preview: outside band, manager away. If a change is already scheduled: an
   `Alert` describing it with "Cancel it and continue". After S27 a holder of
   `employment.propose` gets the same form with the button "Send for approval".
9. **History and compare.** Left: `Timeline` of job and pay records and personal-field
   changes (from `/employees/{id}/history`), for reading; `withOnClick` selects one
   record (the selection is in the address as `?record=`). Right: the selected record as
   a `Diff.fields` against the one before. "Compare" mode (`SegmentedControl`) replaces
   the timeline with a client-mode `Table` of the records with `selectable` rows, capped
   at four, and the right side with `Compare` (baseline, "only differences"). "As of"
   date: the header and facts show that day's record, with a banner and "Back to today".
   S: pay rows are absent, not blank, without the permission.
10. **Organisation.** A `SegmentedControl` "By department / By reporting line" over one
    `Tree` in a `Splitter`. By department: departments with `withCount` = people, head as
    description. By reporting line: people from the CEO down, children loaded lazily from
    `/employees/{id}/reports`, `withCount` = everyone below, `withBadge` for "Starting",
    "Leaving" and "No successor" (a leaver with reports and no successor named). An "As
    of" `DatePicker`: with a future date an `Alert` banner says "Planned organisation on
    1 January" and lists the scheduled moves, each as `Diff.fields` (old manager and
    department against new). Right side: the selected department (facts, head, HR
    partner, coverage rule, span of control, members list) or the selected person (a
    short card with a link to the record). Actions (`org.manage`): new, edit, move (a
    `TreeSelect` for the new parent; Klar has no drag re-parenting), close (refused while
    it has people or children). The HR partner is required in the department form.
    K: arrows in the tree, Enter opens. N: a reorganisation scheduled for next month can
    be looked at before it happens.
11. **My time off.** One card per type with a balance: available, taken, planned, carried
    over (with its expiry date where the policy has one). Between 1 November and 31
    December a year-end line per balance type, from the year-end function for one person:
    "If you take no more leave, 6 days carry over and 2.5 are lost on 31 December". The
    ledger of the year as a table grouped by type with a sum footer that equals the card.
    A `Calendar` with my leave and public holidays marked. S: a type without a balance
    (sick) shows counts: spells and days in the last 12 months; a year select shows next
    year's projected balance, marked "projected".
12. **Request time off.** Type, range, half-day switches, note. Under the form the live
    preview from the server (asked after each change, replies correlated): working days
    (by the person's pattern), holidays inside, balance after ("projected" for a later
    year), teammates away, coverage warning, who will approve. Errors from `checkLeave`
    land on their fields. Sick is "Register absence" with the self-certification count.
13. **Leave requests.** `leave.viewTeam`: reports' requests; `leave.viewAll`: everyone's.
    Columns: person, type, dates, days, status, waiting for, requested. Quick filters as
    seeded views "Waiting for me", "Starts this week", "Certificate missing". Bulk
    approve for rows where I am a pending approver (the server answers per row). CSV.
14. **Leave request.** Facts, `ApprovalFlow` (viewer = me; overdue step marked; a deputy
    is a second approver whose comment line says "for <manager>"), `StateMachine` of the
    status with the allowed next actions, the `CommentThread`, the trail. Cancel asks for
    confirmation and says how many days come back; for a leave that has started the
    action is "Shorten" (HR only). "Undo my decision" while it is allowed.
15. **Absence calendar.** Default view "Matrix": a client-mode `Table`, one row per person
    (name column `pinned`), one narrow `Table.custom` column per day of the shown month
    drawing a `Badge` cell (tone by type, neutral "Away" where the type is private to the
    viewer, outline when pending, a muted dash on weekends and public holidays); each day
    column has a `footer` = people away; an `Alert` above names the days on which the
    department falls under its coverage rule. `maxHeight` with its own scrolling. Scope
    select: my team, my department, a department (`leave.viewAll`), capped at 60 people
    with a note. Previous and next month buttons; a cell opens a `Drawer` with the
    request (or only name and dates). Second view "Month" (`SegmentedControl`), offered
    for scope "My team" only: `TimeGrid.month`, read-only, one all-day event per request
    (`tentative` when pending), public holidays as events, `onOpen` opens the drawer.
    N: in July at department scope every away person is visible without a "+n more".
16. **Leave policies and holidays.** Table of type x country with the rule columns; a
    `Compare` of the three countries' vacation policies side by side; edit in a drawer; a
    change applies to requests from now on and says so; a value under the statutory
    minimum warns. Holidays per country and year, add and remove; "Add company day off"
    inserts a holiday and reports how many approved requests get a day back.
17. **Balances and ledger.** One row per person and type for a chosen year: granted,
    carried, taken, planned, expired, balance; sorted by name, number or department. Row
    opens the ledger. "Adjust" posts an `adjustment` with a note; the bulk action "Adjust
    selected" posts one per selected person (`ServerList.target`, at most 500). "Year end
    preview" lists what would carry and expire.
18. **Reviews.** My forms; forms I must write; with `reviews.manage` the cycles as cards
    with phase and completion. From S19b "My goals": a `Table` with `Table.progress`,
    status, due date, `InlineEdit` on the title, a drawer to update progress with a note.
19. **Review cycle.** Phase stepper with the dates, completion by department, participants
    with form states, "Advance to next phase" with the count of unfinished forms. The
    cycle form (new, edit in `draft`) has the audience as a `RuleBuilder` over
    `Rule.bareField`s limited with `Rule.withOperators`, `matchCount` from the employees
    list total, and shows the stored audience as `Rule.describe` text. An unfinished rule, and
    one the query cannot say ("Any" over several fields), is not saved.
20. **Review form.** Competency rows with a 1 to 5 rating and a comment each, overall
    rating, a Markdown summary and two text fields, and from S19b the period's goals with
    their final status beside it. Draft saves; Submit locks. From `shared`, the employee sees self
    and manager side by side in `Compare` and acknowledges.
21. **Calibration.** `DataGrid` for one department: person, level, tenure, manager,
    manager's rating (read-only), final rating (choice), potential (choice), note. Beside
    it: a bar chart of the guide distribution (5/20/50/20/5 %) against the current one,
    recomputed from `DataGrid.changes`, with a `Select` "by manager" that narrows the
    chart to one manager's people; and a 3x3 `Chart.heatmap` of counts, final rating
    (low 1-2, middle 3, high 4-5) against potential. Save sends all changed rows in one
    request (all or nothing); stale rows come back and are marked failed in the grid.
    K: the grid's own keys, fill down, undo. N: the chart moves while typing.
22. **Onboarding and offboarding.** Two tabs. Columns: person, start or last day, stage,
    progress, overdue tasks, owner of the next task.
23. **Checklist.** Tab Tasks: tasks by stage with owner, due date and what the task is:
    a tick, "Upload: contract" (opens the upload), "Fill in: bank details" (opens the
    edit form), "Read and accept" (opens the text with an Accept button); skip with a
    reason; the decision as buttons. Tab Process: the stages in order as
    `WorkflowNode.view` with the server's status per node (waiting, active, done, visits),
    and above them the definition as a diagram (`WorkflowBuilder.view` with
    `readOnly True` over a `Workflow.Definition` built from the app's JSON).
24. **Pay and bands.** Tab People: person, level, salary (`Table.money`), band, compa-
    ratio, last change; filters "Outside band", level, department; a scatter of salary by
    level per currency. Tab Bands: `DataGrid` of min, mid, max for one currency, saved
    with its Save bar. Tab Rounds (S22). S: a manager without `compensation.viewAll` gets
    No access.
25. **Pay round.** One sheet per department (`DataGrid`): current, proposed, increase in
    percent, new compa-ratio, last final rating and "suggested %" (both read-only). Tiles
    per currency: budget, used, left. A manager sees only the sheet of the people below
    them; `reports.compensation` sees all sheets with their status. Submit; the
    `ApprovalFlow`; "Apply" after approval.
26. **Documents.** All documents (`documents.manage`): person, category, title, expiry,
    uploaded. Filter "Expires within 60 days". Upload to a person with `UploadQueue`.
27. **Headcount and turnover.** Period (default 24 months), split by department or
    location. Headcount at each month end, hires and leavers (combo), rolling 12-month
    turnover in percent (line), leavers by month split voluntary (resignation,
    retirement) against involuntary (stacked bar), leavers by reason (donut), a `Stat`
    "Left within 12 months of hire", and the table of the same numbers with `exportCsv`.
    N: the definition is printed under the chart: "leavers in the last 12 months /
    average headcount".
28. **Absence.** Sick-leave rate by month (days absent / possible working days by each
    person's work pattern), heat map weekday x month, table by department grouped by
    type, tiles: rate, spells per person, share with a certificate.
29. **Equality statement.** For a year: a table grouped by level group (1-2, 3-4, 5-7)
    with counts by gender, average and median pay, women's pay as a percentage of men's,
    part-time share, temporary-contract share, parental leave weeks by gender; a bar
    chart of the percentage per level group. A group with fewer than 5 people of either
    gender shows "Fewer than 5" and is left out of the chart (the server withholds the
    figures). CSV and a print version. N: this is the report a Norwegian employer with
    50 or more employees must publish, and it never shows one person's pay.
30. **Audit log.** Filters: who, action, entity, date range, text. Row opens a drawer:
    the change as `Diff.fields` from `detail.changes`, the raw detail in a `JsonViewer`.
31. **Users.** Account per employee, role, active, last sign-in; create an account for an
    employee, change role, deactivate (their sessions end).
32. **Roles and permissions.** `PermissionMatrix` grouped by area, `admin` column
    `locked`, unsaved cells marked, Save and Discard in its toolbar. "Preview access":
    pick an employee; a `Compare` with one column per demo user (employee as self, a
    peer, manager, director, hr, payroll, auditor) and one row per field; a hidden cell
    reads "Restricted: <permission>"; `onlyDifferences`; unsaved matrix cells are part of
    the preview, so the effect shows before Save.
33. **Settings.** Language, mode, density, profile; from S11b "My deputy for approvals"
    (a person and a date range; the deputy also gets the requests that already wait), and the
    password.
34. **Search.** The page behind the palette: results by kind (people, departments, leave
    requests, and from their slices checklists and documents), matches marked with
    `Search.highlight`.
35. **Employment confirmation.** A one-page letter (name, employee number, title,
    department, employed since, FTE; pay only when the requester ticks it and may see
    it), light mode, Print button (COMMON 1.19). Only for a person who is employed today,
    and only by that person, a manager above, HR or payroll; anything the reader may
    not see is left out.
36. **Equality statement, printed.** The table of screen 29 with the company name, year
    and the definitions, light mode, Print button.

## 5. Signature features

1. **Effective-dated records with time travel, for a person and for the organisation.**
   Behaviour: every job and pay change has a date; future changes wait as "scheduled"
   and can be cancelled; any record and the whole reporting line can be read as of a
   date, past or planned; two versions can be compared. Data: `employment_records`,
   `compensation_records`, snapshot columns. Server: the invariants of 3.2 in one
   function `scheduleChange`, applied by roll-forward; `asOf` on the tree and reports
   routes. UI: screens 8, 9, 10. Feasible: `Diff.fields` takes label/before/after lists,
   `Compare` takes records with a baseline, `Timeline.dayEvent` takes a `Date` and
   `withOnClick`, `Tree.lazy` with `withCount` and `withBadge`.
2. **Leave you can audit.** Behaviour: the preview tells the cost before sending, by the
   person's work pattern and for a year that has not opened yet; the balance is a ledger
   whose sum is the number on the card; policies differ by country as the law does;
   carried days are capped; sick leave counts self-certification. Data: `leave_ledger`,
   `leave_policies`, `holidays`, `employees.work_days`. Server: `checkLeave` and
   `availableFor` shared by preview, create and cards; postings in one place. UI:
   screens 11, 12, 17. Feasible: client-mode `Table` with `groupBy` and `footerSum`,
   `Calendar` marks, `DateRangePicker`.
3. **Approval chains with deputies, escalation, undo and a keyboard inbox.** Behaviour:
   steps with concrete approvers; a deputy acts for an absent manager; an overdue step
   gains the next manager; decisions from the inbox with single keys, undone with one
   more; a question keeps the request pending; team absence shown beside the decision
   and in a matrix of people by days. Data: `approval_steps`, `approval_approvers`,
   `delegations`, `leave_comments`. UI: screens 3, 13, 14, 15. Feasible: `ApprovalFlow`
   draws steps with `any`/`all` and `withDue`; `WorkQueue` has j/k and `setSelected`;
   `Toast.action`; `CommentThread`; a client-mode `Table` with `custom` columns,
   `pinned` and `footer` draws the matrix (Klar has no resource timeline; `TimeGrid.month`
   shows three lanes and "+n more", so it is used only for one team).
4. **Field-level access that explains itself.** Behaviour: groups of fields by permission
   and relation; a role matrix whose cells grant the permissions behind each field group,
   with a preview of what each role then sees of one employee; an access log the employee
   can read. Data: `role_permissions`, `access_log`. Server:
   `groupsFor`, keys omitted from JSON, `viewAs`. UI: "Restricted" rows, screen 32, the
   Activity tab. Feasible: `PermissionMatrix` with `onChange`, `locked`,
   `unsavedChanges`; `Compare` with `onlyDifferences`.
5. **Managers propose, HR and payroll approve (tier 2).** Behaviour: a manager proposes a
   promotion or pay change for a report; it runs a chain and is scheduled on the last
   approval; an employee's bank-account change waits for payroll. Data:
   `change_requests`, `approval_steps` with subjects `change` and `bank`. Server: the
   chain builder of leave reused; `scheduleChange` on approval. UI: screens 3, 7, 8.
   Feasible: nothing new in Klar is needed; the Inbox and `ApprovalFlow` already exist.
6. **Review cycle with calibration (tier 2).** Behaviour: phases, an audience rule,
   forms, a calibration grid with a live distribution and a nine-box, sharing and
   acknowledgement. Data: migration "reviews". UI: screens 18 to 21. Feasible:
   `DataGrid.choice` columns, `changes`, `accept`, row-by-row save states; `Chart.bar`
   and `Chart.heatmap` are stateless and redraw from the model; `RuleBuilder.matchCount`.
7. **Checklists whose tasks are work (tier 2).** Behaviour: hiring or terminating starts a
   run; stages open tasks for their owners; a task can be an upload, a set of details or
   an acknowledgement that completes itself; a wait and a decision are part of the
   process; the Process tab shows where it stands. Data: migration "checklists", the
   app's own definition JSON. Server: a small Go runner (section 6), the authority on
   the run. UI: screens 22, 23 and the new hire's Home. Feasible: the client builds a
   `Workflow.Definition String` from the JSON with `Workflow.node`, `Workflow.edge` and
   `Workflow.loop` for the diagram, and draws the status with `WorkflowNode.view` and its
   `status` attribute. `Workflow.Engine` and `WorkflowRun` are **not** required: S17
   spends at most 15 minutes on an elm-test that starts an `Engine` run of the
   onboarding definition, completes each stage and chooses "Extended" once; if
   `Engine.current` matches the server's path the Process tab may use `WorkflowRun.view`,
   otherwise the result goes to FINDINGS.md as a measurement and nothing waits for it.

## 6. Server

Layout per COMMON 1.2. Area files: `employees.go`, `records.go` (scheduleChange, as-of),
`access.go` (groups, access log, viewAs), `org.go`, `leave.go`, `leave_rules.go`,
`ledger.go`, `approvals.go`, `calendar.go`, `leave_admin.go`, `reviews.go`,
`calibration.go`, `goals.go`, `checklists.go`, `runner.go`, `documents.go`, `pay.go`,
`merit.go`, `proposals.go`, `reports.go`, `equality.go`, `home.go`, `users.go`,
`roles.go`, `views.go`, `notifications.go`, `rollforward.go`, `search.go`, `export.go`.

Routes (all under `/api`; W = write, idempotent by `Idempotency-Key` per COMMON 1.8).
"scoped" = the handler narrows rows or fields by the record rules of section 2. The last
column is the slice that adds the route.

| Method and path | Permission | Validates / notes | Slice |
|---|---|---|---|
| GET `/health`; POST, GET, DELETE `/session`; PUT `/preferences` | none / session | COMMON 1.5, 1.14; sign-in sets `last_sign_in_at` | S3a |
| GET `/demo-users`; POST `/demo-session` | none (registered only with `--demo`) | demo users only; the second signs in as one | S3b; S14a |
| GET `/roles`, PUT `/roles/grants` W | read `directory.view`, write `roles.manage` | body: changed cells; `roleLocked`; unknown permission 422 | S3b |
| GET `/dashboard` (old shape) | `directory.view` | kept until S13a replaces the old Home; deleted there | B1 |
| GET `/employees` | `directory.view` | list; filters `state`, `department`, `subtree`, `location`, `employmentType`, `level`, `managerId` (an id or `me`), `from`/`to` on hire date; sorts `name`, `number`, `title`, `department`, `location`, `hireDate`; `q` over name, email, number | S3a (refit), S4b |
| GET `/employees/{id}?asOf=&viewAs=&grants=` | `directory.view` scoped | groups omitted by access; `asOf` any date from hire to the last record's start; `viewAs` and `grants` need `roles.manage` | S5; viewAs S14a |
| PUT `/employees/{id}` W | `profile.editOwn` scoped | `version`; emergency contacts as `contacts.<n>.<field>`; 403 on a field outside the groups; 409 `conflict` with `current`; after S27 a changed bank account becomes a `bank` request | S5 |
| GET `/employees/{id}/records` | `directory.view` scoped | job and pay records, cancelled ones marked | S5 |
| GET `/employees/{id}/history` | `directory.view` scoped | personal-field changes (the `history` rows), fields of hidden groups left out | S5 |
| GET `/employees/{id}/reports?asOf=` | `directory.view` | direct reports with the count below each | S5 |
| GET `/employees/{id}/change-preview` | `employment.change` or `employment.propose` scoped | the body as query; warnings and the diff, writes nothing | S5 |
| POST `/employees/{id}/changes` W | `employment.change` (pay part: `compensation.change`) | 3.2 record rules | S5 |
| DELETE `/employees/{id}/changes/{recordId}` W | same | only a future record; never one of a hire or a termination (409) | S5 |
| POST `/employees/{id}/termination` W; DELETE same W | `employment.change` | 3.2; DELETE while `leaving` undoes | S5 |
| GET `/employees/{id}/trail`, `/employees/{id}/access-log` | scoped (self or `audit.view`) | trail merges audit rows and record creation rows | S5 |
| GET `/employees/{id}/leave-balances?year=` | scoped: self, a manager above with `leave.viewTeam`, `leave.viewAll` | `availableFor` per type; `projected` for a later year | S9a |
| GET `/departments/tree?asOf=` | `directory.view` | every department with people count (recursive CTE) | S8a |
| GET `/org/planned?asOf=` | `directory.view` | the scheduled moves between today and the date: person, old and new manager and department | S8a |
| GET `/departments/{id}`, GET `/departments/{id}/members` | `directory.view` | members is a list | S8a |
| POST `/departments`, PUT `/departments/{id}`, POST `/departments/{id}/move`, DELETE `/departments/{id}` W | `org.manage` | unique name; HR partner required; no cycle; not closed while it has people or children (409 `notEmpty`) | S8a |
| POST `/employees/bulk/manager`, `/employees/bulk/department` W | `org.manage` | `{target: {ids} or {matching: query, except}, effectiveFrom, ...}`; at most 500; all or nothing; answers the count | S8b |
| GET `/employees/export.csv` | `export.csv` | same parameters as the list; public and employment columns only | S8b |
| GET `/saved-views?list=`, PUT `/saved-views?list=` W | session | the JSON of `SavedViews.encode`; shared views need `org.manage` | S11a |
| GET `/leave/types`, GET `/leave/ledger?employee=&year=` (`directory.view`), GET `/leave/balances/me?year=` (`leave.request`) | scoped | | S9a |
| GET `/leave/preview` | `leave.request` | runs `checkLeave`; answers facts, `projected` and `fields` problems with status 200 | S9a |
| GET `/leave/requests` | scoped by `leave.viewTeam` / `leave.viewAll` / own | filters `status`, `type`, `department`, `waitingFor=me`, `certificate=missing`, `from`/`to` on the first day; sorts `start`, `created`, `person`, `days` | S9a |
| GET `/leave/requests/{id}` | scoped | with steps, approvers, comments, trail | S9a; steps S9b |
| POST `/leave/requests`, PUT `/leave/requests/{id}` W | `leave.request` (for another person: `leave.override`; after S28 sick and care for a report: `leave.viewTeam`) | `checkLeave` | S9a |
| POST `/leave/requests/{id}/cancel` W | `leave.request` scoped | not started: cancel; started: 409 `alreadyStarted` unless `leave.override`, which shortens | S9a |
| POST `/leave/requests/{id}/decision` W | `leave.approve` | `{approve, comment}`; comment required to reject; must be a pending approver or hold `leave.override`; not one's own | S9b |
| POST `/leave/requests/{id}/decision/revoke` W | `leave.approve` | own decision; 409 `tooLateToRevoke` | S9b |
| POST `/leave/requests/bulk/decision` W | `leave.approve` | per-row results `{id, ok, code}` | S9b |
| POST `/leave/requests/{id}/comments` W | scoped: requester, an approver, `leave.override` | body 1 to 2 000 characters | S9b |
| GET, POST `/delegations`, DELETE `/delegations/{id}` W | session | own deputy; the deputy must have reports or hold `leave.override`, not oneself; dates in order | S9b |
| GET `/leave/calendar?from=&to=&scope=` | `calendar.view` | at most 62 days and 60 people; one row per person and absence; type omitted where private; holidays; coverage days | S9b |
| GET `/inbox` | session | paged; items `{kind, id, title, summary, at}`; each later slice adds its kind | S11a |
| GET `/leave/requests/export.csv` | `export.csv` scoped | | S11b |
| GET `/leave/policies`; GET, PUT `/leave/policies/{id}` W | `leave.manage` | caps >= 0, expiry a valid `MM-DD` or empty; below the statutory minimum is a warning in the answer, not a refusal | S12 |
| GET `/holidays?country=&year=`, POST `/holidays`, DELETE `/holidays/{country}/{day}` W | read `calendar.view`, write `leave.manage` | POST answers how many approved requests got a day back (reversal rows) | S9a read; S12 write |
| GET `/leave/balances`, `/leave/balances/export.csv` | `leave.viewAll` | list per person and type for `year`; sorts `name`, `number`, `department` only (see Lists) | S9c; CSV S12 |
| POST `/leave/adjustments` W; POST `/leave/adjustments/bulk` W | `leave.manage` | note required, amount a multiple of 50; bulk: a `target`, at most 500, all or nothing, answers the count | S9c; bulk S12 |
| GET `/leave/year-end-preview?year=&employee=` | `leave.manage`; own with `employee=me` | | S9c |
| POST `/leave/requests/{id}/return` W | requester, a manager above, `leave.override` | closes an open sick spell on a last day | S28 |
| GET `/me/home/{part}` | session; per part | parts `me`, `team`, `company`, `headcountByMonth`, `hiresAndLeavers`, `byDepartment`, `activity`; a part the user lacks the permission for is 403 | S13a |
| GET `/search?q=` | `directory.view` | at most 10 each of people (name, email, exact number), departments, leave requests of matching people, and from their slices checklist runs and documents; every kind scoped by its record rules | S13a |
| GET `/changes?since=` | session | COMMON 1.17 | S16 |
| GET `/notifications`, POST `/notifications/read`, POST `/notifications/{id}/dismiss` W | session | | S16 |
| GET `/users`; POST `/users`; PUT `/users/{id}`; POST `/users/{id}/password` W | `users.manage` | one account per employee; a one-time password must be replaced at the first sign-in (PUT `/me/password`); cannot deactivate oneself or the last admin | S14a |
| GET `/audit`, `/audit/export.csv` | `audit.view` | COMMON 1.9 | S14b |
| GET `/reports/workforce`, `/reports/absence` | `reports.view` | `from`, `to`, `by`; writes one audit row `report.view` per request, at most one per user, report and day | S13b |
| POST `/employees` W | `employee.create` | the wizard's body; all field problems at once; duplicate email on `email` | S18a |
| GET `/checklist-templates`, GET `/checklist-templates/{id}` | `checklists.manage`, `employee.create` | read only; templates are seeded | S17 |
| GET `/checklists`, GET `/checklists/{id}` | `checklists.work` scoped / `checklists.manage` | detail carries definition, per-node status, steps, tasks | S17 |
| POST `/checklist-tasks/{id}/done`, `/skip`, `/acknowledge` W; POST `/checklists/{id}/decision` W | assignee or `checklists.manage` | a self-completing task refuses `done` (409 `completesItself`); skip needs a note; the label must be an exit of the active decision | S17 |
| GET `/documents`, GET `/employees/{id}/documents` | `documents.manage` / scoped | | S18b |
| POST `/employees/{id}/documents` W (multipart, 5 MiB cap) | `documents.manage` or own with `forEmployee` | type by extension and sniffed content; the one write that is not JSON | S18b |
| GET `/documents/{id}/content` | scoped | attachment, `nosniff`, access log | S18b |
| DELETE `/documents/{id}` W | `documents.manage` | soft | S18b |
| GET `/reviews/mine`, GET `/review-cycles`, GET `/review-cycles/{id}`, GET `/review-cycles/{id}/participants`, GET `/employees/{id}/reviews` | `reviews.participate` scoped / `reviews.manage` | | S19 |
| POST `/review-cycles`, PUT `/review-cycles/{id}`, POST `/review-cycles/{id}/advance` W | `reviews.manage` | dates in order; the audience parses as an employee filter; `force` | S19 |
| GET `/review-forms/{id}`, PUT `/review-forms/{id}`, POST `/review-forms/{id}/submit` W | `reviews.participate` scoped | author only; ratings 1-5; submit needs every competency and an overall rating | S19 |
| POST `/review-results/{cycle}/{employee}/acknowledge` W | `reviews.participate` | own, from `shared` | S19 |
| GET `/goals?employee=`, POST `/goals`, PUT `/goals/{id}`, POST `/goals/{id}/updates` W | `reviews.participate` scoped (self, a manager above, `reviews.manage`) | progress 0-100 | S19b |
| GET `/review-cycles/{id}/calibration?department=`, PUT same W | `reviews.manage` | only in `calibration` (409 `wrongPhase`); rows with `version`; one transaction, all or nothing; field problems as `rows.<n>.final`; a stale row: 409 `conflict` with `current.rows` = the current values of the stale rows | S20 |
| GET `/pay/people`, `/pay/people/export.csv` | `compensation.viewAll` | export writes an audit row | S21 |
| GET `/pay/bands?currency=`, PUT `/pay/bands` W | read `compensation.viewAll`, write `bands.manage` | min <= mid <= max; rows with `version` | S21 |
| GET `/reports/equality?year=`, `/reports/equality/export.csv` | `reports.compensation` | groups under 5 people of either gender carry no figures | S21b |
| GET, POST `/pay/rounds`; GET `/pay/rounds/{id}?department=`; PUT `/pay/rounds/{id}/lines`; POST `/pay/rounds/{id}/submit`, `/decision`, `/apply` W | `reports.compensation`; lines of one's own reports: any manager | 3.2 | S22 |
| GET `/change-requests/{id}`; POST `/employees/{id}/change-requests` W; POST `/change-requests/{id}/decision`, `/cancel` W | `employment.propose` scoped; decision: a pending approver | 3.2 | S27 |

About 105 routes. `TestEveryWriteNeedsItsPermission` and `TestEveryRouteIsHit` walk the table.

Lists: the contract and builder of COMMON 1.12, unchanged. `Api.listUrl` maps a
`ServerList.Request` to it: `offset`/`limit` to `page`/`pageSize`, the first sort column
to `sort`/`dir`, the search to `q`, and each choice condition of the filter bar's `Rule`
to one comma-separated parameter with `Rule.valuesOf`. Filter bar fields are
`Rule.bareField` choice and date fields restricted with `Rule.withOperators` to `IsAnyOf`
and `Between`, so nothing can be asked that the SQL builder does not support. The
manager filter is not a filter-bar field (a choice among 400 managers): it lives only in
the address (`managerId`) and Main keeps it beside the `ServerList` query.

`GET /leave/balances` is an aggregate, so it pages the people first: select the 25
employee ids of the page by name (with the department and `q` filters, on the employees
name index), then aggregate `leave_ledger` and pending requests for those ids only. No
sort on amounts. The CSV export streams employee by employee. The year-end preview uses
the index `leave_ledger(leave_year, type_code, employee_id)`.

Validation reaches `Klar.Form` through `Api.toSubmission` (COMMON 1.11); form field keys
are the JSON names (`Spec.serverKey`); rows use `rows.<n>.<field>` (`contacts.<n>.<field>`
on the edit form). Optimistic concurrency on: employee personal details (the
`ConflictResolver` showcase), departments, leave requests, policies, review forms,
calibration rows, band rows, pay lines, checklist tasks, users, change requests. State
refusals have their own codes: `notPending`, `alreadyStarted`, `tooLateToRevoke`,
`alreadySubmitted`, `changeAlreadyScheduled`, `effectiveBeforeLatest`,
`successorRequired`, `notEmpty`, `roleLocked`, `overBudget`, `wrongPhase`,
`completesItself`.

Transactions that matter: approve leave (decision + status + ledger `taken` + audit +
notification); cancel or shorten (status or dates + `reversal`); revoke; change (close
record + new record + snapshot + history + audit); terminate (record + reports' records
+ scheduled records + leave cancellations + run); hire; approve a proposal (decision +
`scheduleChange`); apply pay round; calibration save; advance cycle.

Go runner (`runner.go`, S17): parses the stored definition (3.2) for nodes `{id, kind}`
and edges `{from, to, label, maxVisits}`; checks it at start (one input, one output,
every edge joins known nodes, a decision has two or more labelled exits, every cycle
passes an edge with `maxVisits`); `advance(db, run, now)` loops: open tasks for a stage;
complete a stage when no task is open; complete a wait when its date has come; stop at a
decision; finish at the output. The server is the only authority on a run.

Simulated activity (`ticker.go`, COMMON 1.17), one of these per step, chosen by weight,
each through the handlers' functions; a kind whose tables do not exist yet is skipped:
an employee requests vacation in the next 90 days (40); a manager decides a request
pending for more than a day (25, approve 9 in 10); someone registers a sick day (15); a
checklist task is done (12); a review form is submitted while a cycle is open (5); a hire
starting in 2 to 6 weeks (2); a resignation (1). Invariants after 300 steps (Go test):
ledger invariant of 3.2, no overlapping leave, record chains without gap or overlap, no
run with an open task in a completed stage. The client polls `/changes` every 10 s;
entities: `employee`, `leave`, `checklist`, `review`, `notification`. Home's "Requests
waiting", "Away today" and "Latest activity" refresh on `leave`, so the ticker is visible
within two polls.

Export and print: server CSV for employees, leave requests, balances, pay people, the
equality statement and audit (COMMON 1.18; the pay and equality exports need their
permission and write an audit row). Print: `/print/confirmation/:id`,
`/print/equality/:year`.

Budgets: COMMON 2.6 (list page 1 under 100 ms, with `q` or last page under 250 ms,
dashboard and report endpoints under 300 ms, sign-in to Home drawn under 1.5 s).
People-specific measurements in `perf.mjs`: `/leave/requests` (51 000 rows) page 1 and
with `q`; `/leave/balances` for a year; `/leave/calendar` for a department and month;
`/reports/absence` over 24 months (the covering index of `leave_days`);
`/reports/workforce` over 24 months; `/departments/tree` today and with `asOf`; each
`/me/home/{part}` as `hr`. Roll-forward of one ordinary day under 200 ms; of 1 January
under 3 s.

## 7. Cross-cutting

- Languages: COMMON 1.13. `Copy.elm` plus `Copy/Employee.elm`, `Copy/Leave.elm`,
  `Copy/Org.elm`, `Copy/Admin.elm`, `Copy/Reports.elm`, and with their slices
  `Copy/Reviews.elm`, `Copy/Checklists.elm`, `Copy/Pay.elm`. HR terms in Bokmål as
  Norwegian HR systems say them: "Fravær", "Ferie", "Feriedager", "Arbeidsdager" (leave
  is counted in working days Monday to Friday; never "virkedager", which in the Holiday
  Act includes Saturdays), "Egenmelding", "Sykmelding", "Arbeidsgiverperiode",
  "Overførte feriedager", "Prøvetid", "Oppsigelsestid", "Stillingsprosent", "Nærmeste
  leder", "Stedfortreder", "Første arbeidsdag", "Siste arbeidsdag", "Sjekkliste",
  "Medarbeidersamtale", "Egenvurdering", "Lederens vurdering", "Kalibrering",
  "Lønnsbånd", "Lønnsoppgjør", "Lønnsramme", "Likestillingsredegjørelse". Leave type,
  holiday and checklist item names come from the server in both languages and the client
  picks. Audit actions and notification kinds are codes translated in Copy. Job titles,
  department names and free text from the seed stay English in Norwegian mode (README).
- Preferences: COMMON 1.14 with `Settings.encodePreferences` and
  `Settings.preferencesDecoder` (in the tree); `theme` is renamed `mode` in S3b.
- Keyboard: `Mod+K` palette; `?` help; `/` list search; sequences `g h` Home, `g i`
  Inbox, `g p` People, `g o` Organisation, `g l` My time off, `g c` Absence calendar,
  `g r` Reviews; `n` then `l` "Request time off"; Inbox keys of screen 3. Palette
  sections: Go to (by permission), Actions ("Request time off", "Register sick day",
  "New hire", "Switch language", "Dark mode"), People and more (`CommandPalette.remote`
  from `/search`, with a ticket; the first three per kind and "All results"), Recent
  (last five opened records, kept in the model).
- Saved views: Leave requests (S11a) and Directory (S8b), stored per user through
  `/saved-views`.
- Notifications: a bell in `AppShell.actions`: an icon-only `Button` wrapped in
  `Indicator.count` (unread count, `Indicator.tone Danger`, `Indicator.max 99`, an
  `Indicator.id` that the button names in `aria-describedby`, as in
  `ai/modules/Klar.Indicator.md`; no mark at zero), opening a `Popover` that holds
  `NotificationCenter`; read and dismissed state on the server; fed by roll-forward,
  decisions, comments and the ticker. `Badge.count` is for counts inside a row or a
  table cell, not for the bell.
- Audit: every write (COMMON 1.9) with `detail.changes`; the audit log keeps 120 days in
  the demo seed (README); reads of pay and documents go to `access_log` (section 2).
- Unsaved changes: `LeaveGuard` on screens 5, 7, 8, 12, 20, 21, 24 (bands), 25, 32.
- Accessibility: COMMON 2.8; in addition a restricted field is announced as text, not
  only by absence; the calibration chart has `ariaLabel` and the grid is the accessible
  source of the numbers; a cell of the absence matrix has a text ("Vacation", "Away",
  "Pending"), not only a colour.
- Responsive floor: 390 px. The `Splitter` screens (9, 10) stack (`Splitter.stacked`)
  under 900 px; `DataGrid` screens and the absence matrix scroll inside their own
  container.
- Errors: COMMON 1.11. 401 anywhere returns to sign-in and comes back to the address with
  drafts kept; 403 page names the permission; 404 inside the shell; 409 resolver or the
  state code's text; 422 on fields; 500 and offline as failures with retry, old rows kept.
- Every client slice from S10 on adds its routes to the route lists of C3 and, once S14b
  has made them, of C9 (Norwegian), C10 (dark, compact) and C14 (390 px), and passes.

## 8. Klar coverage

About 100 modules with every slice landed, about 85 with tier 1 alone (the table
below names each). People is the main showcase (the table in INDEX section 2) of `Tree` (two hierarchies,
as of a date), `Diff` and `Compare` (record against record, country against country, role
against role), and, if S17 is reached, of `WorkflowNode` drawn from server state.

Modules another app is the main showcase of, and the aspect People adds to them:

| Module | Main showcase | People's own aspect |
|---|---|---|
| `PermissionMatrix` | Console (custom roles per tenant) | field access: six fixed roles over permissions that open field groups, with a `Compare` preview of one employee as each role sees them, before Save |
| `ApprovalFlow` | Harbor (steps derived from amount rules) | a chain of named people: a deputy as second approver, an overdue step that gains the manager above, the requester never an approver |
| `WorkQueue` | Helpdesk (the product is the queue) | decide by key with undo (`u` revokes my last decision) and a question that keeps the item pending |
| `Timeline` | Pulse (incident timeline) | an employee's history: effective-dated records, selectable, beside a `Diff` |
| `Calendar` | Campus | absence: my leave and public holidays as marks; teammates away as count marks beside a decision |
| `Table` | Tracker | a client-mode table as a people-by-days absence matrix (`custom` day columns, `pinned`, `footer`) |
| `DataGrid` | Campus | calibration: a distribution chart and a nine-box that follow unsaved cells (optional slices) |
| `ConflictResolver` | Tracker | personal details edited by the employee and HR at once |

| Module | Where (screen numbers) |
|---|---|
| `AppShell`, `SideNav`, `PageHeader`, `Breadcrumbs`, `Menu`, `Avatar` | frame, every screen |
| `CommandPalette`, `Shortcut`, `ShortcutHelp`, `Kbd`, `Toast`, `Overlay` | frame |
| `NotificationCenter`, `Popover`, `Indicator`, `Badge` | bell (`Indicator.count` on the icon button); `Badge` on 15 |
| `Settings`, `Locale`, `Theme`, `Layout`, `Card`, `Text`, `Icon`, `Button`, `Link`, `Tooltip` | everywhere |
| `Remote`, `RemoteView`, `Format`, `Date`, `Ids`, `Search` | everywhere; `Search.highlight` on 34 |
| `ServerList`, `Table`, `FilterBar`, `SavedViews`, `Rule`, `Tag` | 4, 10, 13, 17, 19, 22, 24, 26, 30, 31; client-mode `Table` on 2, 9, 11, 15, 29 |
| `Form`, `Form.Spec`, `Form.Layout`, `Form.Submission`, `Form.Check` (tests), `Validate` | 1, 5, 7, 8, 12, 16, 19, 20, 31 |
| `TextInput`, `PasswordInput`, `TextArea`, `NumberInput`, `MaskedInput`, `Checkbox`, `Switch`, `Radio`, `SegmentedControl`, `Select`, `SearchInput` | forms, settings, search |
| `Money`, `MoneyInput` | 5, 6, 8, 24, 25 |
| `DatePicker`, `DateRangePicker`, `Calendar`, `TimeGrid` | 8, 9, 10, 12, 27; 3, 11; 15 |
| `Tree`, `TreeSelect`, `Picking`, `Splitter` | 10; 4, 5, 8; 9 |
| `Tabs`, `Stepper`, `Accordion`, `DescriptionList`, `ListItem`, `CardList` | 6, 16, 18; 19; 11; many; 2, 23; 18 |
| `Stat`, `Chart`, `Progress`, `Alert`, `EmptyState`, `StatusPage` | 2, 21, 24, 27, 28, 29; 6, 11, 22 |
| `ApprovalFlow`, `StateMachine`, `WorkQueue`, `CommentThread`, `ConfirmDialog`, `Modal`, `Drawer` | 3, 14, 25 |
| `PermissionMatrix` | 32 (field access) |
| `Timeline`, `Diff`, `Compare`, `AuditLog`, `JsonViewer`, `ConflictResolver`, `LeaveGuard` | 9, 2; 8, 9, 10, 30; 9, 16, 20, 32; 6; 30; 7; forms |
| `DataGrid` | 21, 24, 25 |
| `RuleBuilder`, `InlineEdit` | 19; 18 (goals) |
| `Workflow`, `WorkflowNode`, `WorkflowBuilder` (read-only) | 23 |
| `Markdown`, `MarkdownEditor` | 20 |
| `UploadQueue`, `FileDrop` | 26, 14 |

Not used on purpose: `Kanban` (a checklist stage is derived, so "Move to" would lie),
`AiChat`/`AiReview`, `Budget`, `Workflow.Codec` and `History`/`Sortable` (no template
editor: Harbor is the app that spends slices on a workflow designer), `Pagination` (the
tables page themselves). `Workflow.Engine` and `WorkflowRun` only if S17's spike passes.

Library gaps (each goes to FINDINGS.md and, where the library should change, to the
lane's report for HANDOFF-B.md; the fallback is used at once, so no slice waits):

| Need | Request | Fallback in the app |
|---|---|---|
| A link or button that downloads a file from the server | "a `Link` target for a server file that does not go through `onUrlRequest`" | a `Button` whose message runs `Browser.Navigation.load`; the server sends `Content-Disposition: attachment` |
| People down, days across (an absence planner) | "resource rows over a day axis" | a client-mode `Table` with one `custom` column per day; if 60 rows x 31 columns is slow or unreadable, a plain table "Who is away" with one row per person and absence (name, type, from, to, days, status) |
| An org chart as boxes and lines | none: not planned in Klar | `Tree` in a `Splitter`, two hierarchies; say "Organisation", not "org chart diagram", in the UI |
| A run diagram from server state | "a documented way to draw a run from the server's per-node status, without replaying an `Engine`" | `WorkflowNode.view` per stage with `status`; the diagram is the read-only builder |
| `ApprovalFlow` has no deputy or "acting for" label | "`approver` with a note line (acting for X)" | the deputy is a second approver in an `any` step; "for <manager>" in the decision's comment |
| `WorkQueue` rows are plain strings | "a trailing badge or meta on a queue row" | kind and age are put first in the summary text |
| `Timeline` events cannot be ticked | none | Compare mode swaps the timeline for a selectable `Table` |
| `ConflictResolver` values are text | none | format dates and choices to text and parse back in `Page/EmployeeEdit.elm` |
| Half-day leave as a control | none | two `Switch` controls "Half day at the start / at the end" |
| A footer cell cannot carry a tone | none | the days under the coverage rule are named in an `Alert` above the matrix |

## 9. Tests

Go (target 100+ functions with every slice, 80+ with the required slices, 70+ with tier
1; `harness_test.go` has
`newTestServer(t, size)`, `as(role)`, `get`/`post` helpers, `atDate(t, "2026-06-10")` to
move the clock, default today `2026-12-13`). The full-seed tests share one database built
once in `TestMain` behind `sync.Once` when `-short` is absent. Named by area file, with
the slice that writes them:

- `auth_test.go` (S3a): `TestSignInAndThrottle`, `TestSessionCookieStrictAndHashed`,
  `TestDeactivatedUserLosesSession`, `TestPreferencesAcceptOnlyTokens`,
  `TestSecurityHeaders`, `TestIdempotentReplay`, `TestIdempotencyKeyReuse`,
  `TestIdempotencyFailedStoresNothing`, `TestHealth`, `TestClockFlagNeedsDemo` (a start
  with `--clock` and no `--demo` fails; a plain date is midnight in Oslo; a moment is
  taken as given).
- `routes_test.go` (S3a): `TestEveryWriteNeedsItsPermission`, `TestEveryRouteIsHit`,
  `TestUnknownApiPathIsJson404`, `TestListInjection`, `TestUnknownSortIs422`,
  `TestMomentsAreUnixMillis` (walks every GET route as `hr`: a key named `at` or ending
  in `At` holds a number or `null`, never text);
  `TestMessagesInNorwegian` (S3b, one failing request per area, extended by each slice).
- `roles_test.go` (S3b): `TestMigrateFromB1Database` (builds the database with the three
  committed SQL strings and the `migrations(version, at)` rows, inserts a user, a session
  and a preference, then runs the new migrate; the user and the role survive),
  `TestMigrateFreshAndAgain`, `TestDefaultGrantsMatchMigration`, `TestAdminRoleIsLocked`,
  `TestGrantChangeTakesEffect`, `TestStartWithoutDemoHasGrants`.
- `access_test.go` (S5): `TestGroupsByRoleAndRelation` (table of 6 roles x self, report,
  indirect report, stranger), `TestHiddenGroupKeysAreAbsentFromJson` (signs in as
  `employee` and as `manager`, walks every GET route, removes from each body the object
  whose id is the user's own employee id, and asserts the keys `salaryMinor`,
  `nationalId`, `birthDate`, `bankAccount` are absent from the rest),
  `TestWriteToHiddenFieldIs403`, `TestAccessLogOncePerDay`,
  `TestAccessLogOnlyForRecordReads`, `TestNationalIdMasked`; S14a:
  `TestViewAsEqualsRealSession`, `TestViewAsWithUnsavedGrants`.
- `records_test.go` (S5): `TestBackfillGivesEveryEmployeeOneOpenRecord` (a B1 database
  after migration 5), `TestSalaryMinorBackfill`, `TestChangeClosesOpenRecord`,
  `TestFutureChangeWaitsForRollForward`, `TestSecondScheduledChangeRefused`,
  `TestCancelScheduledReopensPrevious`, `TestCorrectionUpdatesInPlace`,
  `TestChangeBeforeLatestRefused`, `TestManagerCycleRefused`, `TestOutsideBandNeedsFlag`,
  `TestAsOfReturnsRecordOfThatDay`, `TestReportsAsOf`,
  `TestRecordChainsHaveNoGapOrOverlap` (small seed; full seed without `-short`),
  `TestTerminationNeedsSuccessor`, `TestTerminationCancelsScheduledChange`,
  `TestEmployeeConflictReturnsCurrent`, `TestEmergencyContactRows`.
- `rollforward_test.go`: S5 `TestRollForwardIdempotent`,
  `TestRollForwardOnFirstRequestOfNewDay` (the harness clock moved one day, no restart);
  S9c `TestRollForwardAcrossNewYear`; S16 `TestRollForwardNotifications`.
- `org_test.go` (S8a): `TestTreeCounts`, `TestTreeAsOfFutureDate`, `TestPlannedMoves`,
  `TestMoveDepartmentNoCycle`, `TestCloseDepartmentNotEmpty`,
  `TestDepartmentNeedsHrPartner`; S8b: `TestBulkManagerAllOrNothing`,
  `TestBulkMatchingTarget`, `TestExportRowsEqualTotal`, `TestCsvFormulaGuard`.
- `leave_test.go` (S9a): `TestWorkingDaysSkipWeekendsAndHolidays`,
  `TestPartTimePatternCountsOnlyWorkDays`, `TestHalfDays`, `TestOverlapRefused`,
  `TestNoticeAndMaxDays`, `TestBalanceCountsPending`,
  `TestRequestInNextLeaveYearUsesProjectedGrant`, `TestProjectedCarryIsCapped`,
  `TestRequestAcrossYearEndSplits`, `TestLeaveRulesOnFourDates` (the same table of
  requests at today = 2026-06-10, 2026-12-13, 2026-12-31 and 2027-01-02),
  `TestSickSelfCertificationLimits`, `TestPreviewEqualsCreate`,
  `TestCancelBeforeStart`, `TestShortenAfterStartKeepsInvariant`,
  `TestTerminationCancelsFutureLeave`, `TestLeaveWorksWithoutDemoSeed`.
- `ledger_test.go`: S9a `TestGrantProRata`, `TestGrantScaledByWorkPatternAndAge`,
  `TestApproveWritesTaken` (S9b), `TestLedgerEqualsApprovedRequests` (small seed; full
  without `-short`); S9c `TestMonthlyAccrualProjection`, `TestYearEndCarryAndExpire`,
  `TestCarryExpiryCountsDaysBeforeExpiry`, `TestAdjustmentNeedsNote`,
  `TestBalancesListPagesPeopleFirst`.
- `approvals_test.go` (S9b): `TestChainManagerThenHr`, `TestRequesterIsNeverApprover`
  (the HR partner requests 12 days; the fallback decides), `TestEmptyManagerStepClimbs`,
  `TestCeoRequestHasHrStepOnly`, `TestDeputyMayDecide`,
  `TestQuorumMatchesApprovalFlowDoc`, `TestOverdueStepEscalates`, `TestOverrideActsFor`,
  `TestOwnRequestCannotBeApproved`, `TestEditResetsApprovals`,
  `TestDecisionOnNonPendingIs409`, `TestRevokeOwnDecision`,
  `TestRevokeAfterNextStepIs409`, `TestBulkDecisionPerRow`, `TestCommentNotifies`,
  `TestPrivateTypeHiddenInCalendar`, `TestCalendarCaps`.
- `leave_admin_test.go` (S12): `TestPolicyBelowStatutoryWarns`,
  `TestBulkAdjustmentAllOrNothing`, `TestNewHolidayReturnsDays`.
- `home_test.go` (S13a): `TestHomePartsByPermission`, `TestHeadcountMatchesRecords`,
  `TestSearchScopes` (one case per kind proving a stranger's row is never returned).
- `reports_test.go` (S13b): `TestTurnoverDefinition`, `TestFirstYearAttrition`,
  `TestAbsenceRateDefinition` (with a part-timer), `TestReportViewAuditedOncePerDay`.
- `users_test.go` (S14a): `TestCreateUserForEmployee`, `TestCannotDeactivateLastAdmin`,
  `TestDemoSessionOnlyWithDemo`; `audit_test.go` (S14b): `TestAuditFilters`,
  `TestEveryWriteHasChanges`, `TestAuditExport`.
- `ticker_test.go` (S16): `TestSimulate300StepsKeepsInvariants`,
  `TestTickerLeavesRecentRecordsAlone`, `TestChangesNamesEntities`.
- `hire_test.go` (S18a): `TestHireCreatesRecordsAndGrant`, `TestHireDuplicateEmail`.
- `checklists_test.go` (S17): `TestHireStartsRun` (once S18a is ticked), `TestTerminationStartsRun`,
  `TestStageCompletesWhenTasksDone`, `TestWaitCompletesOnDate`, `TestDecisionLoopsOnce`,
  `TestSkipNeedsNote`, `TestDetailsTaskCompletesItself`, `TestAcknowledgeRecordsWho`,
  `TestDefinitionValidation`.
- `documents_test.go` (S18b): `TestUploadCapAndType`, `TestDocumentScopes`,
  `TestMedicalClearsCertificateFlag`, `TestDownloadWritesAccessLog`,
  `TestDocumentTaskCompletesOnUpload`.
- `reviews_test.go` (S19): `TestLaunchCreatesFormsForAudience`, `TestPhasesForwardOnly`,
  `TestAdvanceNeedsForce`, `TestLateSelfFormAccepted`, `TestManagerFormHiddenUntilShared`,
  `TestSubmitLocksForm`, `TestAcknowledge`; S19b `TestGoalScopes`,
  `TestGoalUpdateWritesHistory`; S20 `TestCalibrationAllOrNothing`,
  `TestCalibrationStaleRowReturnsCurrent`, `TestCalibrationOnlyInPhase`.
- `pay_test.go` (S21): `TestBandsOrdering`, `TestPayPeopleNeedsPermission`; S21b
  `TestEqualityFigures`, `TestEqualitySuppressesSmallGroups`; S22 `TestRoundOverBudget`,
  `TestRoundSuggestedFromGuide`, `TestManagerEditsOnlyOwnLines`,
  `TestRoundApplyCreatesRecords`.
- `proposals_test.go` (S27): `TestManagerProposalRunsScheduleChangeOnApproval`,
  `TestProposalRefusedLaterStaysPending`, `TestBankChangeWaitsForPayroll`.
- `sick_test.go` (S28): `TestOpenSickSpellGrowsDaily`, `TestReturnClosesSpell`,
  `TestGradedSickLeaveCountsPart`, `TestManagerRegistersForReport`,
  `TestFollowUpTasksAtFourAndSevenWeeks`.
- `seed_test.go`: S3b `TestSeedDeterministic`; S5 `TestSmallSeedHasEveryStatusAndEdgeCase`
  (the named people of 3.4 and, as their slices land, one row each of: a delegation
  active today, an escalated step, a `needs_certificate` request, an access-log row);
  full seed, skipped with `-short` (S25): `TestFullSeedNumbers`, `TestListBudgets`,
  `TestDefaultListsUseIndexes`.

Elm (`tests/`, added in S4a; target 30+ cases): `RouteTest` (round trip of every route),
`ApiTest` (`listUrl` with `Rule.valuesOf`, `toSubmission`), `FormsTest`
(`Form.Check.roundTrip` for each `Spec`), `AccessTest` (which rows are "Restricted"),
`LeaveTest` (centidays to text in both languages; balance card arithmetic; the matrix
cell for a day), `OrgTest` (planned moves to `Diff` rows), and with their slices
`CalibrationTest` (distribution and nine-box counts from grid changes), `PayTest`
(compa-ratio, round budget per currency with `Money`), `ChecklistTest` (the definition
JSON to a `Workflow.Definition`; the optional `Engine` spike).

Browser: `apps/people/scripts/browser.test.mjs` (a second file `browser-leave.test.mjs`
when it passes 600 lines, a third `browser-hr.test.mjs` for tier 2), on
`scripts/lib/browser.mjs`. Until `apps/testkit/app.mjs` exists, S4a writes the helper
functions of COMMON 4.1 (`startApp`, `byRole`, `click`, `fill`, `type`, `see`, `gone`,
`frames`, `signIn`, `api`, `checkPage`, `problems`) at the top of `scripts/server.mjs`
and the orchestrator moves them. `scripts/server.mjs` starts every file's server with
`args: ['--clock', '2026-06-10T09:00:00+02:00']`, so no case depends on the real date or
runs near midnight; J18 and TOUR start their own servers with another date.

The 16 common cases C1 to C16 of COMMON 4.3, with: C4 on the Directory, C5 on "Edit
personal details" until S10 and then on "Request time off" (server-only rule: overlap
lands on the dates), C6 on "Edit personal details", C8 as `auditor`, C15 on the
employees CSV (S8b; until then the leave requests CSV, S11b) and the confirmation print
(S18a). Journeys (those of tier 1 first, then J9 and J10 of the required slices, then
the optional ones):

- J1 Promote (S7): as hr, change job and pay of 10011 next month; record shows
  "Scheduled"; API has one future record; a second change shows the scheduled one with
  "Cancel it and continue"; cancel it; the open record is as before.
- J2 Time travel (S7): set "As of" to a seeded date; title and department are the old
  ones; compare two records shows exactly the changed fields.
- J3 Request and approve (S11a): employee requests 3 days in February of next year; the
  preview says "projected" and its days and balance equal the API's; manager approves
  from the Inbox with `a`; the ledger has the `taken` row in next year's ledger; (from
  S11b) the absence matrix has the person's row marked on those days.
- J4 Refusals (S10): a request longer than the balance is refused on its field; a
  weekend-only range says zero working days; an overlap names the other request; as
  10007 a full week costs 3 days.
- J5 Two steps and a deputy (S11b): the manager first sets the director as deputy in
  Settings; then the employee requests 12 days of vacation: Manager then HR; the
  director approves step 1 ("for Henrik Solberg"); hr approves step 2; status approved.
- J6 Reject, undo, cancel (S11a): manager rejects without a reason (blocked), with a
  reason (ok); approves another and presses `u`: it is pending again and the ledger row
  is reversed; employee cancels an approved request and the balance returns.
- J7 Restricted pay (S14a): manager sees "Restricted" on a report's pay; admin ticks
  `compensation.viewTeam` in the matrix, "Preview access" shows the manager column
  change before Save; save; switch demo user to `manager`: an amount; the employee's
  "Who has seen my data" lists the manager; revoke restores.
- J8 Organisation (S8a): expand the department tree by keys, open a department, move it
  under another parent, the tree and the API agree; closing a department with people is
  refused; switch to "By reporting line", set "As of" to next month: the banner lists
  10010's planned move.
- J16 Reports agree (S13a): the headcount tile on Home and
  `GET /employees?state=active,on_leave,leaving` total are the same number; (from S13b)
  so is the last point of the workforce chart's table.
- J19 Question (S11a): the manager writes a comment on a pending request; the employee's
  notification list (API) has it; the request is still pending and its queue line starts
  with "Question asked".
- J9 Bulk reassign (S8b): open `/people?managerId=<id>` from the "Direct reports" link on
  a manager's record, select all matching, change manager from next month; the API has
  that many scheduled records; the organisation as of next month shows them under the
  new manager.
- J17 Saved view (S11a on Leave requests; S8b repeats it on the Directory): save a
  filtered list as a view, reload, apply it; the address carries the filter.
- J10 New hire (S18a): the wizard start to end; duplicate email returns to step 1; after
  success the person is "Starting", has a vacation grant and (after S17) an onboarding
  run.
- J18 Year end (S12): a server started with `--clock 2027-01-02`: as 10008 (London) "My
  time off" shows carried days with the expiry date 31 March, and the ledger sum equals
  the card; as 10020 (Oslo) carried days show no expiry.
- J11 Checklist (S17): as `newhire`, a "Fill in" task completes itself after saving the
  bank details; complete the last task of a stage; the next stage is active in the
  Process tab; as hr answer the probation decision "Extended": First month is active a
  second time.
- J12 Terminate (S7; run part from S17): a manager with reports cannot be terminated
  without a successor; with one, reports move, future leave is cancelled, (S17) an
  offboarding run exists.
- J13 Review (S19): as `employee`, write and submit the seeded draft self form in the
  open cycle; it is read-only; in the shared seeded cycle the manager form is visible,
  in the open one it is not.
- J14 Calibration (S20): in "H2 2026", Platform: change two final ratings in the grid;
  the chart's bars change; save; reload shows them; a second session's change gives a
  failed row with the other value.
- J15 Document (S18b): upload a certificate with an expiry; it is listed; download
  answers the same bytes; a stranger gets 404.
- J20 Proposal (S27): manager proposes a promotion for a report; director and hr approve
  from the Inbox; the record shows a scheduled change; the employee changes the bank
  account, payroll approves, the record has the new account.
- J21 Pay round (S22): manager fills the sheet of the team; over budget blocks Submit
  with the amounts; within budget, both approvals, Apply; a person's record has a
  scheduled pay record.

Runs: K1 keys only (S24; C11 extended: sign in, `g i`, approve with `a`, `g p`, `/`,
search, Enter, edit, save, `Mod+K`, `?`, Escape); N1 Norwegian and dark together (S14b):
J3 again with `nb` and dark, asserting "arbeidsdager", a Norwegian server message, a date
such as `8. februar 2027` and a dark background; TOUR (S26): the demo script of section
1, the steps whose slices are ticked, on a server with `--clock 2026-12-14`.

Count: 16 common + 14 journeys of the required slices (tier 1: J1 to J8, J16, J17, J19
and J12 without the run part; S8b: J9; S18a: J10) + K1 + N1 + TOUR = 33; up to 40 with
every slice (J11, J13, J14, J15, J18, J20, J21).

## 10. Slices

How a lane picks. **The list order rules, never the number.** Slice numbers are names
kept from earlier revisions (S9a stands before S8a, S25 stands in tier 2, closing is S15,
S24, S26). A lane and the orchestrator read the blocks below from the top and never sort
by number.

There are three blocks. 25 slices are **required** (INDEX 5.1 schedules 25): the 18 of
tier 1, the first four of tier 2, the three closing slices.

- **Tier 1** (18 slices) is taken first, top to bottom: the first `[ ]` whose "needs" are
  all `[x]` or `[~]`.
- **Tier 2** is taken only when no tier 1 slice can be taken (all ticked, or the open
  ones blocked), in the order listed. Its first four are marked **required**: S18a (the
  multi-step form and the print document), S13b (the two report screens), S8b (saved
  views, bulk actions and the CSV on the Directory), S25 (speed on the full seed).
  COMMON 2.3 items 5, 7 and 12 and COMMON 2.6 are not met without them, so "tier 1 is
  ticked" is never reported as "People is done"; it is the Friday 22:00 checkpoint of
  INDEX 5.3. The eleven slices after them are optional.
- **Closing** (S15, S24, S26) is taken when tier 1 and the four required slices are
  ticked and no optional slice can be taken.

The date rule (INDEX 5.4; if the orchestrator's prompt gives another time, that rules).
Compare with `date` before choosing.

- From Saturday 19 Dec 2026 12:00 local no optional slice is started. A lane takes the
  first of S18a, S13b, S8b, S25, S15, S24, S26 that is open and can be taken.
- From Saturday 19 Dec 2026 18:00 local a lane takes only S15, then S24, then S26,
  whatever else is open. S26 removes from the navigation what is not finished and lists
  every required slice that stayed open under "Open" in the README, with the COMMON item
  it leaves unmet.

Every slice: read COMMON 3.2 first; one lane-run, 800 to 1 800 net lines; verify with the
commands of COMMON 3.6 (while working: `go test ./server -short -run '<the names given>'`
and the browser cases named; from S4a on also `(cd $APP && npm run test:elm 2>&1 | tail -30)`,
as COMMON 3.6 lists it); update SPEC.md, README.md ("Against the bar"), FINDINGS.md;
leave every route compiling, linted and green. "Must not" for every slice: touch anything
outside `apps/people/` and its own line here; edit a committed migration; touch
`apps/people/data/`; remove a route or JSON field the client still reads (grep `src/` for
the path first; the list is in SPEC.md since S3a). A slice that adds a migration raises
`schema` in `/api/health` and says so in its report. Every client slice from S10 on adds
its routes to the lists of C3, C9, C10 and C14 (the last three once S14b has made them).

Done:

- [x] S1 B1 6899087: SPEC, schema, seed, server
- [x] S2 B1 6899087: shell, sign-in, directory, detail, settings
- [x] S2b B3 559306d: old-plan "detail + create/edit forms": employee detail, one
  sectioned form for create and edit, department detail, leave and review screens on the
  old schema (Elm 1 968 -> 4 670 lines, 16 Go tests). Not a slice of this plan; section 0
  says which slice keeps, ports or deletes each of its pages.
- [x] S2c B4 e79aa4d: old-plan S4: leave approvals queue with a decide dialog, org chart Tree, dashboard charts, audit log, Ctrl+K palette (4 050 Go / 6 054 Elm). Not a slice of this plan; S9b, the org chart, dashboard, audit and palette slices keep, port or delete these pages.

### Tier 1

- [x] S3a 768706d (B8; orchestrator: go test -short ok 89 s with four lanes running, gofmt clean; Done when 5 and 8 seen at the API only, the browser view of them is S4a's first case; TestFullSeedSizeAndDeterminism still runs under -short until S3b adds smallSeed; Main.elm 1 545 lines needs a split slice) B8 L3: go vet clean, gofmt clean, `go test ./server -short` PASS (32 test functions, 35 s), Elm build ok, klar-lint ok, check-text clean for people; fixed in B8: test harness public dir had no index.html (static Cache-Control), /api/onboarding ignored `q`; SPEC.md step 0 lists and README written; left: nothing for the slice (no browser run of the built client: no browser file exists yet; done-when 5 and 8 checked by API sign-in of the three demo users and decoders compile only; TestFullSeedSizeAndDeterminism (25 s) still runs under -short until S3b adds smallSeed; TestDeactivatedUserLosesSession not written, needs users.active in S3b). needs: nothing.
  Goal: the server has COMMON's file layout, route table, list builder, session and
  clock, with no new feature and no schema change.
  Step 0 (15 minutes): check section 0 against the tree (`wc -l`, routes, test
  functions, client routes; `559306d` should be the last People commit) and write into
  SPEC.md: the numbers, and the list "API paths the client reads today" with the JSON
  fields it decodes, per B3 page module.
  Server: split `http.go` into `http.go`, `routes.go` (route table `{method, pattern,
  permission, handler}`), `list.go` (COMMON 1.12 builder; 422 on unknown sort, filter
  value or date), `auth.go`, `audit.go`, `messages.go` (`say`, used by new code; old
  messages are converted in S3b); `SameSite=Strict`, no bearer header, sign-in throttle,
  `pbkdf2Rounds` variable (1 000 in tests); `/api/health`; the six headers and the Origin
  check; `DisallowUnknownFields`; `c.now()` and `c.today()` in `Europe/Oslo`; flags
  `--seed-size`, `--simulate` (accepted, no ticker yet), `--clock` (3.3: only with
  `--demo`; a moment or a plain date); every moment in JSON as Unix milliseconds through
  one helper `millis(t)` (section 3: the seven fields of today);
  pool of 4 with `_txlock=immediate`; the idempotency wrapper in one transaction (table
  unchanged until S3b); the ready line stays `People ready at http://...`; split
  `server_test.go` into `harness_test.go`, `auth_test.go`, `routes_test.go` and area
  files. Session tokens are hashed in S3b (the table changes there).
  Client: only what must change to compile and sign in, and the moment decoders:
  `Api.moment` replaces the string fields and `Date.posixFromIso` in
  `Page/EmployeeDetail.elm`.
  Files: `server/*`, `src/Api.elm`, `src/Page/EmployeeDetail.elm` (the moment decoders
  only), `SPEC.md`, `README.md`.
  Done when: (1) no Go file over 600 lines; (2) the `auth_test.go` and `routes_test.go`
  tests of section 9 marked S3a pass (`TestSessionCookieStrictAndHashed` asserts Strict
  here, the hash in S3b); (3) `GET /api/health` answers `{"status":"ok","app":"people",
  "schema":3}`; (4) `GET /api/employees?sort=nope` is 422 with `sort` in `fields`; (5) the
  three B1 demo users still sign in in the built client; (6) `go test ./server -short`
  passes with 24+ functions; (7) SPEC.md has the step 0 lists; (8)
  `TestMomentsAreUnixMillis` passes and the history table of an employee still shows its
  times in the built client; (9) a start with `--clock 2026-06-10` and no `--demo` exits
  with a message that names `--demo`.
  Must not: add a migration, a role or a screen.

- [x] S3b Roles, migration 4, seed signature (sonnet). d3b6a88 (B8; orchestrator: go test -short ok 12.3 s, gofmt clean; smallSeed is 60 not 40 and named edge-case people wait for S5, see lane notes) B8 L6: done, 43 Go test functions, go test -short PASS, build and klar-lint ok; left: nothing for the slice (no browser run: no browser file yet; the named people of 3.4 beyond the demo users come with S5). needs: S3a.
  Goal: six roles with editable grants, the refit tables, the seed with `today` and size.
  Server: migration 4 (3.1; children dropped before `users`; default `role_permissions`
  rows in the migration; the tracking table stays `migrations(version, at)`); hashed
  session tokens; idempotency per user; `defaultGrants`, the grant cache, `GET /api/roles`,
  `PUT /api/roles/grants`; the 32 permission names (the old 15 mapped; routes renamed in
  `routes.go`); roles `payroll`, `auditor`, `admin`; `seedDemo(store, today, size)` with
  `smallSeed`/`fullSeed` (the existing content, sized, `rand.NewPCG(20260101, 7)`) and
  the eight demo users plus the deactivated one with the relations of 3.4 that the
  current tables can hold (manager with 8 reports of whom one is `employee`, director
  above, `newhire` starting in 9 days); `GET /api/demo-users`; preferences as one JSON
  with `mode`; `say` on every existing message. Rewrite SPEC.md from this plan.
  Client: demo users from the API, `mode`, the session shape.
  Files: `server/*`, `SPEC.md`, `README.md`, small edits in `src/Api.elm`, `src/Main.elm`.
  Done when: (1) the `roles_test.go` tests of section 9 pass, among them
  `TestMigrateFromB1Database` and `TestStartWithoutDemoHasGrants`; (2)
  `TestSeedDeterministic`, `TestMessagesInNorwegian`, `TestSessionCookieStrictAndHashed`,
  `TestIdempotencyKeyReuse` pass; (3) health says `"schema":4`; (4) the eight demo users
  sign in and `deactivated` does not; (5) `PUT /api/roles/grants` on `admin` is 422
  `roleLocked`; (6) `npm run build` and klar-lint pass; (7) 34+ Go test functions.
  Must not: add screens; change migrations 1-3.

- [x] S4a B9 lane: client split done (Main 466 lines, Pages, Context, Ui, Api/Employee, Api/Session, Copy as functions), 37 elm-test cases, browser C1+C3; see report for the browser result. needs: S3b. **B9 orchestrator: 0b203e3 (also: session cookie Expires from the June clock was dropped by the browser, the likely cause of C1 staying on sign-in: now Max-Age; go test -short ok 34 s, build, elm-format); still [~]: browser file not seen green.** **B11: [x] 6adbcd7 (signIn accepts an existing session, checkPage skips aria-hidden; C1+C3 green alone 49 s, go test -short ok 74 s, elm-test 37, klar-lint ok).**
  Goal: the client has COMMON's module layout and a browser file.
  Client: `Main.elm` under 600 lines; `Context.elm`, `Ui.elm`, `Route.elm` (`parse`,
  `href`, `title`; B3's routes kept, the tier 1 routes of section 4 declared, unbuilt
  ones resolve to Not found and are not in the navigation), `Api.elm` (`Failure`, `toProblem`,
  `toSubmission`, `download`) and `Api/Employee.elm`, `Api/Session.elm`; `Copy` as
  functions at every call site; `Overlay.host` in the shell; the pages still inside
  `Main.elm` moved out as they are: `Page/SignIn`, `Page/Home` (the existing tiles),
  `Page/Directory`, `Page/Settings`, `Page/NotFound`, `Page/NoAccess`; B3's five page
  modules keep their names and what they do, with two cuts in `Page/EmployeeForm.elm`
  (section 0): the create mode goes (`/people/new` resolves to Not found until S18a and
  its buttons are removed) and the job and pay section goes (S7 brings those edits
  back); `Shared.elm` is folded into `Api.elm` (`keyFor`) and `Ui.elm`; document titles.
  Tests: `scripts/server.mjs` with the helper functions of COMMON 4.1 and
  `--clock 2026-06-10T09:00:00+02:00`; `scripts/browser.test.mjs` with C1 and C3;
  `tests/RouteTest.elm`, `tests/ApiTest.elm`; `elm.json` test dependencies as `apps/calendar/elm.json`;
  `package.json` per COMMON 1.20.
  Files: `src/**`, `tests/**`, `scripts/**`, `package.json`, `elm.json`.
  Done when: (1) no Elm module over 800 lines and `Main.elm` under 600; (2) no `Copy.Key`
  union is left (`grep -c "Copy.Key" src` is 0); (3) C1 and C3 pass alone in under 2
  minutes; (4) `elm-test` passes with 8+ cases; (5) klar-lint has 0 errors and 0
  warnings; (6) the report asks the orchestrator to add `browserTests` and `tests` to
  `apps.json` and to move the helpers to `apps/testkit/app.mjs`; (7) the edit form sends only personal fields (`grep -c salary src/Page/EmployeeForm.elm`
  is 0) and `/people/new` shows Not found.
  Must not: change what a screen does, except the two cuts named above; change server
  behaviour beyond a bug the browser run shows (say so).

- [x] S5 00aa89f (B12 L2: records, changes, termination, roll-forward, access groups + access log, seed v2; full seed 5.8 s / 11 MB; orchestrator: go test -short ok 108 s under load, build ok, browser C1+C3; deviations: small seed keeps the B1 60 people/18 departments, 8 locations, pay/access-log counts below plan, change routes under directory.view with the job/pay permission checked in the handler) Effective-dated records and field access, server (sonnet). needs: S3b. **B11: 4c8a662 part: migration 5 + backfill, salaryMinor read from the open pay record, PUT no longer writes pay. Left: records.go, rollforward.go, access.go, the S5 routes, seed_org/seed_records, S5 tests, full-seed timing; terminated employees keep an open record; posted salary is ignored, not refused (403 left). demo-session already exists in routes.go.**
  Goal: migration 5 and the record rules of 3.2, with the people seed.
  Server: migration 5 with its backfill (3.1); `records.go` (`scheduleChange`,
  `cancelChange`, `recordAt`, `applyDue`); `rollforward.go` (records and status only;
  `meta.rolled_to`; the check on every request, 3.3); `access.go` (`groupsFor`, omitted
  keys, `access_log` on the three reads); termination without the leave and run parts
  (3.2); the routes marked S5 in section 6; seed files `seed_org.go` (46 departments, 6
  locations, holidays, bands, fx, settings) and `seed_records.go` (3 650 people with
  record chains, work patterns, emergency contacts, access log, the named people of 3.4);
  the `seed_version` notice. JSON carries `salaryMinor` and `currency`; the client code
  that reads `salary` changes here (the decoder in `Api/Employee.elm` and the pay line of
  `Page/EmployeeDetail.elm`, shown with `Money`); the old `POST /api/employees` handler
  and its tests are deleted (no client calls it since S4a; S18a writes the new one);
  `PUT /api/employees/{id}` takes personal fields only; `/api/dashboard` keeps its shape.
  Files: `server/*`, `src/Api/Employee.elm`, `src/Page/EmployeeDetail.elm`, `SPEC.md`,
  `README.md`.
  Done when: (1) every `records_test.go` and S5 `access_test.go` test of section 9
  passes; (2) `TestRollForwardIdempotent`, `TestRollForwardOnFirstRequestOfNewDay`,
  `TestSmallSeedHasEveryStatusAndEdgeCase` pass; (3) `GET /api/employees/{id}` as
  `manager` for a report has no `salaryMinor` key and `access.compensation == "none"`;
  (4) C1 and C3 still pass and the record's pay line shows an amount with its currency
  read from `salaryMinor` (no decoder in `src/Api` reads a `salary` field); (5) the lane
  measures the full seed once (`--seed-size full --demo` into a temp database, then stops it) and reports seconds and file size: under
  15 s and 80 MB, or the cut of 3.4 is applied.
  Must not: touch leave, reviews or onboarding tables; write the leave or run part of
  termination.

- [x] S4b 39af8d1, f03eae2 (B13 L5 finished: Accept-Language on every request, avatar column, C5 prefs survive reload + new sign-in, C6 clear filters; browser 6/6, elm-test 48. B12 L11: directory on ServerList with filters in the address, manager tag, 401 back to the filtered address, preferences in localStorage + server, sign-in sends the chosen Accept-Language; orchestrator: go test -short ok, browser C1-C4 4/4 alone, elm-test 48, in apps.json; left: a browser case for language/mode/density surviving reload and a new sign-in, avatar column, Clear filters empty state, other requests still send the browser language) Directory on ServerList, settings, session (sonnet). needs: S4a.
  Goal: the first list is done to the bar and preferences follow the user.
  Client: `Api.listUrl` with `Rule.valuesOf`; `Page/Directory` on `ServerList` with the
  filter bar (state, department with sub-departments, location, employment type, level,
  hired between), the query in the address, the `managerId` `Tag`; `Page/Settings`
  (language, mode, density; saved to the server and `localStorage` through the
  `savePreferences` port); `public/boot.js` per COMMON 1.14; 401 returns to sign-in and
  back to the address; `public/print.css` frame.
  Server: the `/employees` filters of section 6 (`subtree`, `managerId=me`, `from`/`to`).
  Tests: C2, C4; `ApiTest` cases for `listUrl`.
  Files: `src/Page/Directory.elm`, `src/Page/Settings.elm`, `src/Api.elm`, `src/Main.elm`,
  `public/*`, `server/employees.go`, `scripts/browser.test.mjs`.
  Done when: (1) the Directory address carries search, sort, filter and page and
  survives reload; (2) `/people?managerId=<id>` shows the tag and removing it clears the
  parameter; (3) C1 to C4 pass; (4) language, mode and density survive reload and a new
  sign-in; (5) an expired session on the Directory returns to sign-in and then to the
  same filtered address; (6) `elm-test` has 12+ cases.
  Must not: add saved views or bulk actions (S8b).

- [x] S6 43cf551 + 7f82972 (B16 orchestrator: build, elm-test 56, go -short ok, browser 17/17 alone; L3 lane finished B15's dead lane diff: C5 server rule on its field, C8 auditor/employee refusals, C12, C13 draft through 401, checkPage on all three tabs as manager, flaky waits fixed; band Progress/compa-ratio move to S21) (earlier: orchestrator: build, elm-test 54, go -short ok, browser 9/10 then 10/10 (S6 Record 20 s timeout under load); left: band Progress + compa-ratio (needs S21 bands), actions Menu (S7), C5/C8/C12/C13 on the form; seed v4) B14 L9 lane: record (3 tabs as addresses, chain, Restricted rows, scheduled, reports, records, trail, who has seen) and edit form (rows, masked bank, LeaveGuard, ConflictResolver, one write, draft through 401), seed v4; browser 10/10, elm-test 54, go -short ok; left: band Progress/compa-ratio (no bands until S21), actions Menu, C5 server-only-rule case and C8/C12/C13 browser cases, checkPage on Job and Activity as manager. Employee record and edit form: the pattern (opus; by INDEX 5.5 it waits at
  most one run for an Opus lane and then goes to a Sonnet lane with this list).
  needs: S4b, S5.
  Goal: bring B3's detail page and edit form to the full bar, for later slices to copy.
  Client: B3's `Page/EmployeeDetail.elm` becomes `Page/Employee.elm` and its
  `Page/EmployeeForm.elm` becomes `Page/EmployeeEdit.elm` (renamed, then rebuilt where
  the bar asks; "Load current values" gives way to `ConflictResolver`).
  `Page/Employee.elm` with tabs as addresses (Overview, Job and pay, Activity
  now; the other tabs join in their slices), the manager chain as `Breadcrumbs`,
  `Ui.restricted`, band `Progress`, scheduled changes card, direct reports with the link
  to the filtered Directory, trail with `AuditLog`, "Who has seen my data";
  `Page/EmployeeEdit.elm`: `Form.Spec` with sections and `Spec.rows` for emergency
  contacts, `serverKey`, `MaskedInput` for the bank account, `LeaveGuard`, 409 with
  `ConflictResolver`, one write per press, drafts kept through a 401. A section
  "Patterns" in README.md lists the files to copy from and what each shows.
  Tests: C5 (on this form: a server-only rule, a duplicate work email), C6, C7, C8, C12,
  C13; `tests/FormsTest.elm` (`Form.Check.roundTrip`), `tests/AccessTest.elm`.
  Files: `src/Page/Employee.elm`, `src/Page/EmployeeEdit.elm`, `src/Ui.elm`,
  `src/Copy/Employee.elm`, `tests/*`, `scripts/browser.test.mjs`, `README.md`.
  Done when: (1) C1 to C8, C12, C13 pass; (2) a 409 shows both versions and the merged
  save succeeds; (3) a dirty form asks before leaving by link and by Back; (4) as
  `manager` the pay section is a "Restricted" row naming the permission; (5) adding a
  third emergency contact and removing the first saves two rows in the API; (6)
  `checkPage` is clean on all three tabs.
  Must not: build the change form or history (S7).

- [x] S7 7f82972 + 58b48715 (B16 orchestrator, second lane L16: build, elm-test 56, browser 18/18 alone; Employee.elm 915 -> 797 (EmployeeActions, EmployeeActivity), Change/Terminate texts in Copy, stable Actions id, ?record= on History (J2b), README Patterns + FINDINGS 37-40; still left, moved to S9a: fifth-tick test (no seed employee with five job records), main.js 4.06 MB > 3.5 MB, J12 roll-forward for a future last day, History Ui.pick texts) (first lane: L3 lane: Actions menu, Page/EmployeeChange (Diff, cancel scheduled), Page/EmployeeHistory (as-of banner, Timeline, Compare only differences), Page/EmployeeTerminate (successor search, server message on field), J1 J2 J12 pass; left: split Page/Employee.elm (915 > 800) FIRST, ?record= on History, fifth-tick refusal untested (no seed employee with five job records), Ui.pick strings in Change/Terminate to Copy, README Patterns + FINDINGS for S7, main.js 4.06 MB > 3.5 MB bar, check J12 roll-forward rule for a future last day) Change job or pay, history, compare, termination (sonnet). needs: S6.
  Client: `Page/EmployeeChange.elm` (screen 8: the server preview, `Diff.fields`, the
  "Cancel it and continue" alert), `Page/EmployeeHistory.elm` (screen 9: `Timeline` with
  `withOnClick` and `?record=`, `Diff`, Compare mode with a selectable `Table` and
  `Compare`, as-of), the terminate modal with the successor search and the preview of
  what will be cancelled, cancel of a scheduled change from the record. Server: only
  fixes found. Tests: J1, J2, J12 (without the run).
  Files: `src/Page/EmployeeChange.elm`, `src/Page/EmployeeHistory.elm`,
  `src/Page/Employee.elm`, `src/Api/Employee.elm`, `scripts/browser.test.mjs`.
  Done when: (1) J1, J2, J12 pass; (2) the as-of banner shows the date and "Back to
  today" clears it; (3) Compare with "only differences" hides equal rows and a fifth
  tick is refused with a message; (4) terminating a manager without a successor shows
  the server message on the successor field; (5) SPEC.md "Limits" states the
  one-scheduled-change rule.
  Must not: add proposal mode (S27).

- [x] S9a Leave: requests and balance, server (sonnet). needs: S5. 87c211a (orchestrator: go -short ok 79 s, elm-test 46, browser 5/6 under load with C4 green alone; seed version 3: delete data/people.sqlite; Page/Approvals.elm also removed) B13 L18 lane: done; migration 6, ledger, checkLeave/availableFor, 11 routes, seed v3, 20 new Go tests, old leave client deleted (also Page/Approvals); left: nothing in the slice, orchestrator to verify and tick.
  Goal: a person can request leave and the balance is a ledger; no approvals yet
  (requests with a chain stay `pending`).
  Server: migration 6 with its reference rows (3.1; all its tables, also those S9b and
  S16 fill); `leave_rules.go` (`checkLeave`, working days by pattern, `availableFor` for
  the current and a later year); `ledger.go` (`grant` with pattern and age, `taken`,
  `reversal`); `leave.go` (the routes marked S9a: types, balances, ledger, preview,
  requests list and detail, create, edit, cancel and shorten, `/holidays` read,
  `/employees/{id}/leave-balances`); termination cancels future leave; `seed_leave.go`
  for the small seed (grants, 180 requests, the named people's requests); the old leave
  routes (`/api/leave-requests...`, `/api/leave-balance`, `/api/leave-calendar`) are
  replaced, and B3's `Page/Leave.elm`, which reads them, is deleted with its route, its
  navigation entry and its `Api` functions (the leave screens return in S10 and S11a;
  the README says so under "Open"); grep `src/` for the old paths afterwards. Keep
  `/api/dashboard` answering the same JSON (its leave figures now read `leave_types`
  codes).
  Files: `server/leave*.go`, `server/ledger.go`, `server/seed_leave.go`, `server/store.go`,
  tests; in `src/` only the deletion.
  Done when: (1) every `leave_test.go` test of section 9 passes; (2) `TestGrantProRata`,
  `TestGrantScaledByWorkPatternAndAge`, `TestLedgerEqualsApprovedRequests` (small seed)
  pass; (3) `GET /api/leave/preview` for a week in next year answers `projected: true`
  and a balance that equals `availableFor`; (4) health says `"schema":6`; (5) C3 still
  passes (the old Home still draws) with `/leave` taken out of its list, and
  `grep -rn "leave-requests\|leave-balance" src` finds nothing.
  Must not: write client code beyond that deletion and a decoder fix; build decisions,
  delegations or the
  calendar (S9b); post accruals or year end (S9c).

- [x] K1 06967dcc: server onto klar-go (B17 orchestrator: gofmt, vet, go -short ok 53 s, build, browser 18/18 alone; L11 lane: server 8192 -> 7548 lines, migration 7 klar_tables (sessions kept, audit copied with actor -> user id, old migration history adopted); handlers keep (q *req, db DB) through s.handle; COMMON 1.0 differences: sign-in 200, page no-store, 415 without JSON; KLAR-GO GAPs: adopting a pre-klar migrations table, multi-column sorts, LIKE escaper, raw body, bound args in List.From)
- [x] S9b 68726390 (B18 orchestrator: gofmt, vet, go -short 56 s, browser 18/18; seed v5) B18 L5: done; approvals.go/approvals_decide.go/delegations.go/calendar.go, 7 routes + calendar, migration 8 (override, escalated; schema 8), seed v5, 20 new Go tests (all 17 of section 9 plus seed check); gofmt, vet, go -short, build, elm-test 56, browser 18/18, check-text clean; left: nothing in the slice (no client code, as specified). Leave (S9b) Leave: approvals, server (sonnet). needs: S9a.
  Server: `approvals.go` (chain building with the empty-step rules of 3.2, quorum table
  from the `ApprovalFlow` doc, decision, revoke, bulk decision, override, escalation in
  roll-forward), delegations, comments with a notification row, `calendar.go`
  (`/leave/calendar`), steps and comments in the request detail; seed: approval steps
  for every seeded request, 3 delegations, 6 comments, one escalated step, the pending
  two-step request of 10020.
  Files: `server/approvals.go`, `server/calendar.go`, `server/leave.go`,
  `server/rollforward.go`, `server/seed_leave.go`, tests.
  Done when: (1) every `approvals_test.go` test of section 9 and `TestApproveWritesTaken`
  pass; (2) `TestQuorumMatchesApprovalFlowDoc` quotes the doc lines it follows in a
  comment; (3) `TestSmallSeedHasEveryStatusAndEdgeCase` now requires a delegation active
  today and an escalated step; (4) a request by the `hr` user for 12 days has a decidable
  HR step that does not name the requester; (5) `/leave/calendar` for a scope of 61
  people is 422.
  Must not: write client code.

- [x] S10 1287f427 + 8679f737 (B19 orchestrator: gofmt, vet, go -short 34 s, build, elm-test 62, browser 20/20 alone with lanes running; DK/NO/SE/GB holidays computed per year, ConflictResolver on 409, self-cert count; year-end line is S9c). B18 orchestrator: 1287f427 (build, elm-test 62, lint ok, go -short 35 s, browser 19/19); LEFT: SPEC/README/FINDINGS for S10, the seed has no 17 May 2027 holiday (J4 accepts N days), ConflictResolver on a 409 edit, Register absence count, Page/Employee.elm 797 of 800. My time off, request form, request page (sonnet). needs: S6, S9b. B18 L17: done; Api/Leave, Copy/Leave, Ui/Leave, Page/MyLeave (cards, year buttons, ledger Table with groupBy + footerSum, Calendar marks, my requests), Page/LeaveForm (create/edit, ticketed preview that drops late replies, server 422 on the period field), Page/LeaveRequest (ApprovalFlow with deputy/escalated/override notes, StateMachine events, ConfirmDialog cancel and reject, CommentThread, AuditLog, Undo my decision), Time off tab of the record (Page/EmployeeLeave), nav entry + 5 routes; elm-test 62, browser J4 green alone, C3 has /leave; left: year-end line (S9c), full browser run result in report, the preview shows no holiday for 17 May 2027 (the seed has no 2027 May holidays: server finding), Radio has no `settings`. B19 L7 lane: done: DK holidays computed per year (seed NO SE DK GB, +3 years; the demo employee is in Copenhagen: 17 May 2027 = Whit Monday, exact 4 days asserted in J4, Go tests TestDemoEmployeeFindsMay2027Holiday and TestHolidaysOfAnyYear), ConflictResolver on a 409 edit (Page/LeaveConflict.elm, browser J4b), Register absence self-certification count (preview selfCert, Page/LeavePreview.elm), LeaveForm split to 677 lines, Page/Employee.elm still 797 (untouched); SPEC README FINDINGS written; left: year-end line (S9c), Radio.settings (library).
  Client: `Api/Leave.elm`, `Copy/Leave.elm`, `Page/MyLeave.elm` (11; cards from
  `availableFor`, year select with "projected", ledger table, `Calendar`),
  `Page/LeaveForm.elm` (12, create and edit, preview with correlated replies),
  `Page/LeaveRequest.elm` (14: `ApprovalFlow`, `StateMachine`, `CommentThread`, cancel,
  "Undo my decision"), the Time off tab of the record (balances of a report through
  `/employees/{id}/leave-balances`). C5 moves to this form. Tests: J4;
  `tests/LeaveTest.elm`.
  Files: `src/Page/MyLeave.elm`, `src/Page/LeaveForm.elm`, `src/Page/LeaveRequest.elm`,
  `src/Api/Leave.elm`, `src/Copy/Leave.elm`, `src/Ui/Leave.elm`, tests.
  Done when: (1) the card's balance equals the ledger footer and the API; (2) the
  preview updates after a date change without losing focus, and a late reply is
  dropped; (3) J4 and C5 pass; (4) a request for next year shows "projected" in the
  preview and on the card of that year; (5) in Norwegian the preview says "arbeidsdager"
  and a refused request shows a Norwegian server message; (6) the new routes are in C3.
  Must not: build the Inbox or the list (S11a); the year-end line (S9c adds it).

- [x] S11a B20 1cf5eabd (orchestrator: gofmt, vet, go -short 57 s, build, elm-test 66, browser 20/20 + leave 5/5 alone; shared Ui/Leave view, AllMatching bulk on the server, stored per-user default, overriddenBy). B20 lane: done all four: shared Ui/Leave.facts + approval (Inbox and request page, steps/flow on /inbox items), bulk over all matching via matching{query,except} (client gathering removed; Go + browser case with 30 waiting), per-user default of a shared view in meta, override rows as ApprovalFlow.overriddenBy; docs updated; B19 orchestrator: cc812617 + a53474aa (go -short 53 s, elm-test 66, browser 20/20 + leave 4/4; docs, RouteTest, refused-row case and all-matching bulk done); LEFT: the shared Ui/Leave request view for Inbox and request page, a browser case for Select all N matching (needs 26+ pending), per-user default of a locked shared view. Earlier: cc812617 (gofmt, vet, go -short 44 s, build, elm-test 60, browser 20/20 + leave 3/3); LEFT: SPEC/README/FINDINGS, RouteTest cases for /inbox and /leave/requests, the shared Ui/Leave request view, a bulk-approve browser case with one refused row, bulk over all matching rows, per-user default view. B19 L18 lane: done: GET /inbox, GET/PUT /saved-views (3 shared views seeded, locked for others), Page/Inbox (WorkQueue a x u e, reject dialog, Toast Undo, next line selected), Page/LeaveRequests (ServerList, saved views, bulk approve with per-row outcome), Inbox count in nav, 2 Go tests, browser-leave J3 J6 J17 J19 green; left: SPEC/README/FINDINGS not written, request detail not shared via Ui/Leave.elm, bulk-approve not covered by a browser case, default flag of a locked shared view not stored, CSV button is S11b. Inbox (sonnet). B19 L23 lane: done: SPEC/README/FINDINGS entries, 5 RouteTest cases (elm-test 66), browser-leave bulk case with one refused row (4/4), bulk after "Select all N matching" pages through the filter ids on the client (server cap 1000; no browser case); left: shared Ui/Leave request view, stored default view, CSV (S11b). needs: S10.
  Server: `/inbox` (leave approvals; a kind per later slice), `/saved-views` with three
  seeded shared views for the leave list. Client: `Page/Inbox.elm` (3: `WorkQueue`,
  keys `j` `k` `a` `x` `u` `e`, reject dialog, next item selected, Undo toast, the
  request view shared with screen 14 through `Ui/Leave.elm`), `Page/LeaveRequests.elm`
  (13: `ServerList`, saved views, bulk approve with per-row results), Inbox count in the
  navigation (`SideNav.withCount`). Tests: J3 (without the matrix), J6, J17, J19.
  Files: `server/inbox.go`, `server/views.go`, `src/Page/Inbox.elm`,
  `src/Page/LeaveRequests.elm`, `src/Api/Leave.elm`, `scripts/browser-leave.test.mjs`.
  Done when: (1) J3, J6, J17, J19 pass; (2) `a`, `x` and `u` work only while the queue
  has focus and are in the shortcut list; (3) after `u` the API shows the request
  pending and a `reversal` row; (4) bulk approve of three rows of which one is not mine
  reports two done and one refused with its reason; (5) the Inbox count in the
  navigation equals `/inbox` total.
  Must not: build the calendar or the deputy setting (S11b).

- [x] S14a B20 c7e92e89 (orchestrator: gofmt, vet, go -short 53 s, build, elm-test 67, browser 20/20 + admin 2/2 + leave 4/5 under load then 5/5 alone; apps.json browser-admin). Roles, access preview, users (sonnet). needs: S6. B20 lane: done; Go -short ok, build, lint, elm-test 67, three browser files alone ok (J7 + Users in browser-admin.test.mjs).
  Server: `users.go`, `viewAs` and `grants` on the employee GET, `POST /demo-session`.
  Client: `Page/Roles.elm` (32: `PermissionMatrix`, locked admin, save and discard,
  "Preview access" with `Compare`), `Page/Users.elm` (31), "Switch demo user" in the user
  `Menu` (only when `/demo-users` answers), "Preview access" in the record's `Menu`.
  Tests: `users_test.go`, `TestViewAsEqualsRealSession`, `TestViewAsWithUnsavedGrants`;
  J7; C8 as `auditor`.
  Files: `server/users.go`, `server/access.go`, `server/roles.go`, `src/Page/Roles.elm`,
  `src/Page/Users.elm`, `src/Copy/Admin.elm`, `src/Main.elm`.
  Done when: (1) J7 and C8 pass; (2) the preview's manager column changes when the cell
  is ticked and before Save; (3) Discard restores the matrix; (4) deactivating a user
  ends their session at the next request; (5) `POST /api/demo-session` on a server
  started without `--demo` is 404.
  Must not: build the audit screen (S14b).

- [x] S8a 3660f0a6 + 5283b386 (B21 L21: Org.elm 1419 -> 726 + State/View/Nodes/Form; /reports carries status, belowCount, noSuccessor; badges; J8b, J8c 390 px; browser 23/23 alone; go -short 45 s, elm-test 71 for me; left to S8b: the top person's badge (tree answer has no status), split scripts/browser.test.mjs (~700 > 600)). B21 L15: tree and as-of endpoints, planned moves, move with cycle check, close refused while not empty, HR partner required, 409 on version; Page/Org.elm with Tree, Splitter, As-of DatePicker, Diff of planned moves, forms; 6 Go tests, OrgTest 5, J8; browser 21/21 on the third run under load; elm-test 71); LEFT: split Page/Org.elm (1419 > 800) first, SPEC/README/FINDINGS, under-900 px stacking in a browser case (Splitter has no responsive mode: HANDOFF), Starting/Leaving/No successor badges (/reports needs status), everyone-below counts. Organisation (sonnet). needs: S7.
  Server: `org.go`: tree with counts and `asOf`, `/org/planned`, department detail and
  members, create, edit (HR partner required), move, close. Client: `Page/Org.elm` (10):
  `Splitter`, the two hierarchies over one `Tree` state, lazy reports, the "As of"
  picker with the planned-moves banner, department drawer form, move with `TreeSelect`.
  B3's `Page/Department.elm` is deleted; `/departments/:id` is parsed as `/org/:id`.
  Tests: the S8a `org_test.go` tests; `tests/OrgTest.elm`; J8.
  Files: `server/org.go`, `src/Page/Org.elm`, `src/Api/Org.elm`, `src/Copy/Org.elm`.
  Done when: (1) J8 passes; (2) the tree opens to a person by keys alone in both
  hierarchies; (3) with "As of" the first of next month the banner names 10010 and the
  tree counts equal `GET /departments/tree?asOf=`; (4) closing a department with people
  shows the server's reason; (5) under 900 px the splitter stacks.
  Must not: build bulk reassign, saved Directory views or the CSV (S8b).

- [x] S13a 27be7a19 Home, palette, search, shortcuts (sonnet). (B22 L7: home parts by permission, /search, palette + help from one list, /api/dashboard gone; go -short 45 s, elm-test 74, lint for me; browser 23+5+2+7 alone per lane; apps.json browser-home. LEFT for the next People slice: Main.elm 650 > 600, move palette/help handling out of Main.) needs: S11a.
  Server: `home.go` (`/me/home/{part}`), `search.go`; `/api/dashboard` and its client
  decoders are deleted. Client: `Page/Home.elm` (2: role-aware blocks, 6+ tiles, 3
  charts with a table each, "My team", "Latest activity", drill-down links),
  `Page/Search.elm` (34), the palette with the remote section, `ShortcutHelp`, the
  sequences of section 7. Tests: `home_test.go`; J16 (tile against API); C11 first
  version.
  Files: `server/home.go`, `server/search.go`, `src/Page/Home.elm`, `src/Page/Search.elm`,
  `src/Main.elm` (or `src/Main/Palette.elm`), `src/Api/Home.elm`.
  Done when: (1) J16 and C11 pass; (2) each block fails and retries alone (the case
  blocks one `/me/home/` request and the other blocks draw); (3) as `auditor` Home has no
  "My time off" block and no failed request; (4) `Mod+K` "nyg" Enter opens 10010; (5)
  every chart has a table with the same numbers; (6) `grep -r "api/dashboard" src server`
  finds nothing.
  Must not: build the report screens (S13b).

- [x] S11b db53752d Absence calendar, deputy, leave CSV (sonnet). (B22 L14: matrix + month grid, deputy, leave CSV; Main 650 -> 585; go -short 40 s, elm-test 78, lint, build for me; browser 23+5+2+7, home 7/7 on third run, alone per lane; 54x31 matrix 172 ms at full seed; apps.json browser-calendar) needs: S11a.
  Server: `export.go` and `/leave/requests/export.csv`. Client: `Page/AbsenceCalendar.elm`
  (15: the matrix as a client-mode `Table`, scope select, month buttons, coverage alert,
  drawer; the "Month" view with `TimeGrid.month` for "My team"), "My deputy" in Settings,
  the CSV button on Leave requests. Tests: J5; J3 gains the matrix assertion; C15 (CSV
  part, on the leave requests export); `LeaveTest` cases for the matrix cell.
  Files: `src/Page/AbsenceCalendar.elm`, `src/Page/Settings.elm`,
  `src/Page/LeaveRequests.elm`, `server/export.go`, `server/leave.go`.
  Done when: (1) J5, J3 and C15 (CSV) pass; (2) at department scope in July 2026 (the
  test server's date is 10 June) the number of rows with a mark equals the number of
  people the API returns as away, with no "+n more" anywhere; (3) a private type reads
  "Away" for a peer and its real name for the manager; (4) changing month refetches and
  keeps the scope; (5) if the matrix takes more than 1 s to draw 60 x 31 the lane
  switches to the "Who is away" table of section 8 and records the finding; (6) the CSV
  has `total` + 1 lines.
  Must not: use a `TimeGrid` week or day span.

- [x] b6312d0d S14b Audit log; Norwegian, dark and narrow cases (sonnet). needs: S11a, S14a.
  Server: `/audit` filters, `/audit/export.csv`, `detail.changes` checked on every write
  so far (`TestEveryWriteHasChanges`). Client: `Page/Audit.elm` (30). Tests:
  `audit_test.go`; C9, C10, C14 with route lists that later slices extend; N1.
  Work for the cases: read every `Copy` module written so far for word-for-word
  Norwegian and fix it with the terms of section 7.
  Files: `server/audit.go`, `src/Page/Audit.elm`, `src/Copy*.elm`,
  `scripts/browser.test.mjs`.
  Done when: (1) C9, C10, C14 and N1 pass; (2) the audit drawer shows a `Diff` for an
  employee edit and the raw detail; (3) no sideways scroll at 390 px on the routes in the
  C14 list; (4) the C9 list holds every route built so far and the page text of each has
  none of 40 listed English UI words; (5) the audit CSV has `total` + 1 lines.
  Must not: add a screen other than the audit log.

- [x] 74f0344c S9c Leave: the year and the volume (sonnet). needs: S9b.
  Server: monthly accrual, year end (`carry_over`, `expired`, the new `grant`), carry
  expiry, adjustments, `/leave/year-end-preview` (also for one person), `/leave/balances`
  with the people-first query, `on_leave` status in roll-forward; `seed_leave.go` at full
  size: 24 months through the posting functions, two year ends, vacation up to 7 months
  ahead, the counts of 3.4. Client: the year-end line on "My time off" (1 November to
  31 December).
  Files: `server/ledger.go`, `server/leave_admin.go`, `server/rollforward.go`,
  `server/seed_leave.go`, `src/Page/MyLeave.elm`, tests.
  Done when: (1) the S9c `ledger_test.go` tests and `TestRollForwardAcrossNewYear` pass;
  (2) `TestLeaveRulesOnFourDates` still passes; (3) the lane measures the full seed once:
  100 000+ `leave_days`, under 15 s and 80 MB (reported with the numbers), or the cut of
  3.4 is applied; (4) on a server with `--clock 2026-12-14` the card of 10020 shows the
  year-end line and its numbers equal the preview API; (5) `seed_version` is raised and
  the report says so under SHARED.
  Must not: build the administration screens (S12).

- [x] 4a3686d3 S16 Ticker, live updates, notifications (sonnet). B23 L24 lane: done, 5 new routes, 6 Go tests, 3 browser cases, 7 elm-test cases; needs: S13a, S9c.
  Server: `ticker.go` (the kinds whose tables exist), `/changes`, `notifications.go`,
  roll-forward notifications. Client: polling per COMMON 1.17, the Live mark with pause,
  the bell: an icon `Button` in `Indicator.count` opening `NotificationCenter` in a
  `Popover` (section 7). Tests: `ticker_test.go`,
  `TestRollForwardNotifications`; C16.
  Files: `server/ticker.go`, `server/notifications.go`, `server/main.go`, `src/Main.elm`,
  `src/Api/Notifications.elm`.
  Done when: (1) C16 passes: "Requests waiting" or "Latest activity" changes without
  reload while a typed search text keeps focus; (2) a refresh keeps scroll, an open
  drawer and an open request form's draft; (3) `TestSimulate300StepsKeepsInvariants` and
  `TestTickerLeavesRecentRecordsAlone` pass; (4) reading a notification lowers the count
  in the bell's `Indicator` and survives reload, the bell's accessible description carries the
  count, and at zero no mark is drawn; (5) pausing Live stops the requests to `/changes`.

### Tier 2

Each tier 2 slice has, besides its own list, this Done-when line: its new routes are in
the lists of C3, C9, C10 and C14 and those cases pass; its Norwegian texts use the terms
of section 7.

Required (the first four; taken in this order as their needs allow):

- [x] ba32827d (B25 L9: POST /api/employees in one transaction, GET /api/locations, grant on hire, 4-step wizard, print confirmation; gofmt, vet, go -short 27 s for me; elm-test 86, browser 23/23 + hire 2/2 per lane. Simpler than planned: Select for department, NumberInput salary, no band beside salary, Onboarding step waits for S17) S18a New hire wizard and employment confirmation (sonnet; **required**: COMMON 2.3
  item 5, the multi-step form, and item 12, the print document). needs: S7, S9a.
  Server: `POST /employees`, new (S5 deleted the B1 handler): employee, first job and pay
  records, vacation grant; the onboarding run once S17 has landed. The route
  `/people/new`, Not found since S4a, is built here and its buttons return.
  Client: `Page/NewHire.elm` (5, RECIPES recipe 5; the Onboarding step only when
  `/checklist-templates` exists),
  `Page/PrintConfirmation.elm` (35), `print.css`, the Print button on the record.
  Tests: `TestHireCreatesRecordsAndGrant`, `TestHireDuplicateEmail`; J10; C15 (print).
  Done when: (1) J10 and C15 pass; (2) a duplicate email returns to step 1 with the
  message on the field; (3) the new person is "Starting" and is in the organisation as of
  the start date; (4) the print route has no navigation and is light in dark mode; (5)
  two fast presses on the last step create one person.

- [x] 98ddf1ac (B25 L16: GET reports/workforce and reports/absence with stated definitions, audited once per day; charts with showTable, CSV; go -short for me; elm-test 91, browser 23/23 + home 10/10 per lane; public holidays not removed from the denominator, said in the definition) S13b Workforce and absence reports (sonnet; **required**: COMMON 2.3 item 7, two
  report screens). needs: S13a, S9c.
  Server: `reports.go` (workforce with first-year attrition and voluntary/involuntary;
  absence with the pattern-based denominator). Client: `Page/ReportWorkforce.elm` (27),
  `Page/ReportAbsence.elm` (28). Tests: `reports_test.go`; J16 gains the chart-table
  assertion.
  Done when: (1) J16 passes with all three numbers; (2) every chart has a table with the
  same numbers and `exportCsv`; (3) the definitions are printed under the charts in both
  languages; (4) `/reports/absence` over 24 months on the small seed equals a sum the
  test computes from `leave_days`; (5) as `manager` both routes show No access.

- [x] 069af88a (B25 L19: bulk manager/department all-or-nothing with cap 500, CSV export with formula guard, 4 seeded shared views, Reports to: Me and Probation filters; go -short 27 s, home+admin 12/12 for me; directory 4/4, browser 23/23, elm-test 91 per lane) S8b Directory: bulk reassign, saved views, CSV (sonnet; **required**: the list every
  demo opens gets the saved views, bulk actions and server CSV of COMMON 2.3 item 3).
  needs: S8a, S11a.
  Server: the two bulk routes on `scheduleChange`, `/employees/export.csv`, four seeded
  shared views. Client: Directory saved views, bulk actions with the effective-date
  modal (`ServerList.target`), the CSV button. Tests: the S8b `org_test.go` tests; J9;
  J17 on the Directory; C15 moves to the employees CSV.
  Done when: (1) J9, J17, C15 pass; (2) "select all matching" over 500 people is refused
  with a message; (3) the shared view "My reports" as `manager` lists exactly the 8
  reports; (4) the export has `total` + 1 lines and the `=SUM(` cell is guarded.

- [x] 8d73e18f (B29: quiet perf.mjs at the full seed all within budget, absence report 81 ms) a0e98268 (B28 L4: absence report per month, not per day, same figures (TestPossibleByMonthMatchesPerDayCount); full-seed TestListBudgets 208 ms under load; README table from my quiet perf.mjs 15:06Z; LEFT: one quiet perf.mjs to confirm the absence report under 300 ms) 466d7647 (B27 L11: migration 11 indexes, perf_test.go full-seed budgets (seed 23 s, all three pass), TestRequestBodyCap, scripts/perf.mjs, embedded client; go -short 29 s, browser 23/23 alone for me; LEFT for the orchestrator: node scripts/perf.mjs on a quiet machine and the numbers into README; absence report over 24 months ~400 ms vs 300 ms (possibleDays loop in reports.go)) S25 Performance and hardening (sonnet; **required**: COMMON 2.6; the orchestrator
  runs the measurements in the quiet runs of INDEX 5.3). needs: S16.
  Work: `scripts/perf.mjs` with the measurements of section 6; `TestListBudgets`,
  `TestDefaultListsUseIndexes`, `TestFullSeedNumbers` on the shared full-seed database;
  missing indexes as a new migration; `public/embed.go`; request size caps; the README's
  deploy paragraph.
  Done when: (1) the lane's own run of the three full-seed tests passes once (it may run
  them once, alone, as an exception to COMMON 3.6, with a 600 s timeout); (2) no default
  list query scans a table over 5 000 rows; (3) `/leave/balances` page 1 uses the
  people-first query (its plan is in the test's comment); (4) the README has the
  measured numbers or says "to be measured by the orchestrator".

Optional (in this order):

- [x] 5f5c84e9 (B26 L2: policies per country with statutory warning, company days off returning booked days, single + bulk adjustments all-or-nothing, balance CSV; J8 race fixed in the test; NewHire goToProblem dropped; go -short 54 s, six browser files 37/37 for me) S12 Leave administration (sonnet). needs: S9c, S11b.
  Server: policies PUT with the statutory warning, holidays write with "days back",
  `/leave/adjustments/bulk`, `/leave/balances/export.csv`. Client:
  `Page/LeavePolicies.elm` (16, with the `Compare` of countries), `Page/LeaveBalances.elm`
  (17: ledger drawer, adjustment, bulk adjust, year-end preview, CSV). Tests:
  `leave_admin_test.go`; J18 (its own server with `--clock 2027-01-02`).
  Done when: (1) J18 passes; (2) an adjustment changes the balance and writes an audit
  row with the note; (3) a policy edit with a negative cap is refused on its field and
  one below the statutory minimum saves with a warning; (4) "Add company day off" on a
  day inside seeded leave reports the count and the ledger has the reversal rows; (5)
  bulk adjust of 3 selected people posts 3 rows or none.

- [x] 3b18ed23 (B26 L12: runs from templates, stages, waits, decision loop, details tasks; go -short 31 s, five files 41/41 for me) S17 Checklists: runner, runs, run page (sonnet). needs: S7, S11a.
  Server: migration "checklists", `runner.go`, `checklists.go`, three seeded templates in
  the app's JSON with task kinds, runs started by hire (if S18a is ticked) and
  termination, tasks in `/inbox` and in the ticker; the old onboarding routes, handlers,
  tests and client decoders are deleted (grep `src/` and list them in the report).
  First 15 minutes: the `Engine` spike of section 5 (report the result either way).
  Client: `Page/Checklists.elm` (22), `Page/Checklist.elm` (23), the Checklists tab of
  the record, the new hire's Home block. Tests: `checklists_test.go`,
  `tests/ChecklistTest.elm`; J11; J12 gains the run.
  Done when: (1) J11 and J12 pass; (2) the Process tab marks the same active stage as
  the Tasks tab after each move; (3) a "Fill in" task refuses a manual tick with the
  server's reason; (4) a definition with an unbounded loop is refused by
  `TestDefinitionValidation`; (5) FINDINGS.md has the spike's result.

- [x] cf83af31 (B26 L19: migration 10, cycles/forms/results, audience = directory filter, forward-only phases with force; go -short 41 s, all 14 files 74/74 for me; reviews in /inbox not done; delete data/people.sqlite before a demo: schema 10, seed 8) S19 Reviews: cycles and forms (sonnet). needs: S6, S11a.
  Server: migration "reviews", `reviews.go`, the audience as an employee filter, seed of
  three closed cycles, "H2 2026" in `calibration` and "2027 goals check-in" in `self`
  (10020 has a draft self form); review forms in `/inbox`; the old review routes,
  handlers, tests and decoders and B3's `Page/Reviews.elm` are deleted. Client: a new
  `Page/Reviews.elm` (18, without
  goals), `Page/ReviewCycle.elm` (19, with the `RuleBuilder` audience and `matchCount`),
  `Page/ReviewForm.elm` (20), the Reviews tab. Tests: the S19 `reviews_test.go` tests;
  J13.
  Done when: (1) J13 passes; (2) the audience count on the form equals
  `GET /employees` total for the same filter; (3) advancing with unfinished forms shows
  the count and needs a second confirmation; (4) the form keeps its draft through a
  failed save; (5) `FormsTest` has the round trip of the review form's `Spec.rows`.

- [x] 35d9f7eb (B29 L9: calibration GET/PUT with 409 per row, screen 21 DataGrid + distribution bar + nine-box heatmap, leave guard; go -short 39 s, calibration 4/4, reviews 4/4 alone for me) S20 Calibration (sonnet). needs: S19.
  Server: `calibration.go`. Client: `Page/Calibration.elm` (21). Tests: the three
  calibration Go tests, `tests/CalibrationTest.elm`, J14.
  Done when: (1) J14 passes; (2) the bar chart and the nine-box follow an unsaved
  change; (3) leaving with unsaved changes asks; (4) fill-down over ten rows saves as
  one request; (5) a stale row is marked failed with the other value and the other
  changed rows stay dirty.

- [x] 4f470e6d (B30 L9: /pay + /pay/bands, band DataGrid with 409/422, pay on the record; browser-pay 5/5) S21 Pay and bands (sonnet). needs: S6.
  Server: `pay.go` (people, export, bands). Client: `Page/Pay.elm` (24), the pay-over-
  time `Chart.line` on the record's Job and pay tab. Tests: `TestBandsOrdering`,
  `TestPayPeopleNeedsPermission`, `tests/PayTest.elm`.
  Done when: (1) salaries are `Table.money` and sort; (2) totals are per currency; (3) a
  band row with min over mid is refused in the grid before saving and by the server; (4)
  `manager` gets No access; (5) the record's chart is absent, not empty, without the
  compensation group.

- [x] c7d32c12 (J15, 6 MiB refused before sending and by the server, access_log, contract text; browser-documents 6/6, go -short ok; also fixed: idempotency keys per page visit, top bar at 390 px) S18b Documents (sonnet). needs: S10.
  Server: migration "documents", `documents.go`, seed documents generated from records;
  `document` tasks complete on upload (if S17 is ticked); a `medical` document clears
  `needs_certificate`. Client: `Page/Documents.elm` (26, `UploadQueue` per RECIPES recipe
  9; fallback `FileDrop` in a `Modal`), the Documents tab, the certificate `FileDrop` on
  the leave request. Tests: `documents_test.go`; J15.
  Done when: (1) J15 passes; (2) an upload of 6 MiB is refused before sending and by the
  server; (3) a download as another person writes one `access_log` row; (4) a seeded
  contract opens as readable text with the person's name and start date.

- [x] (hash in the next board commit; four merit_test.go tests, browser-round 2/2) S22 Pay round (sonnet). needs: S21, S9b; the rating column needs S20, else it is
  left out.
  Server: migration "pay round", `merit.go`, the seeded guide matrix. Client:
  `Page/PayRound.elm` (25) and the Rounds tab on 24; pay-round approvals in `/inbox`.
  Tests: the four S22 `pay_test.go` tests; J21.
  Done when: (1) J21 passes; (2) over budget in one currency blocks Submit with the
  amounts; (3) a manager's request for another manager's sheet is 404; (4) after both
  approvals "Apply" creates scheduled pay records visible on a person's record.

- [x] 17e1aae9 (three proposals_test.go tests, browser-proposals 3/3) S27 Proposals and the payroll check (sonnet). needs: S11a, S7.
  Server: migration "proposals", `proposals.go` (3.2), kinds `change` and `bank` in
  `/inbox`. Client: "Send for approval" mode of screen 8, the pending-change card on the
  record, the Inbox detail for both kinds (a `Diff.fields` of what will change with the
  `ApprovalFlow`), the pending bank account on screen 7. Tests: `proposals_test.go`; J20.
  Done when: (1) J20 passes; (2) the proposer without `compensation.viewTeam` sees
  "inside the band" or "outside the band" and no amounts of the band; (3) a proposal
  whose change is refused at the last approval stays pending and shows the rule's
  message; (4) the old bank account is in force until payroll approves.

- [x] e52f992c (five sick_test.go tests, browser-sick 4/4) S28 Sick leave follow-up (sonnet). needs: S11a, S9c.
  Server: open spells, return, grade, registering for a report, follow-up tasks in
  roll-forward and `/inbox` (3.2). Client: "Register absence" without an end date and
  with a grade, "Back at work" on the request, the employer-period `Progress` on the
  request page, registering for a report from the record's Time off tab. Tests:
  `sick_test.go`.
  Done when: (1) the five `sick_test.go` tests pass; (2) an open spell registered by the
  manager for a report shows "Day n of 16" and grows after the harness clock moves a
  day; (3) "Back at work" closes it and the absence matrix ends on that day; (4) on day
  28 the manager's Inbox has the follow-up task.

- [x] 743dedb4 (goals table with InlineEdit, drawer with history, record tab, review form; browser-goals 2/2, go -short ok) S19b Goals (sonnet). needs: S19.
  Server: `goals.go`, seed goals and updates. Client: "My goals" on screen 18 (`Table`
  with `Table.progress`, `InlineEdit` on the title, the update drawer), the goals on the
  record's Reviews tab and beside the review form.
  Done when: (1) `TestGoalScopes` and `TestGoalUpdateWritesHistory` pass; (2) an update
  with a note appears in the goal's history; (3) a peer cannot open another person's
  goals (404).

- [x] 95b15e0b (/reports/equality, CSV, /print/equality/:year; withheld groups and total; browser-equality 3/3, go -short ok) S21b Equality statement (sonnet). needs: S21, S9c.
  Server: `equality.go`, the CSV. Client: `Page/ReportEquality.elm` (29),
  `Page/PrintEquality.elm` (36). Tests: `TestEqualityFigures`,
  `TestEqualitySuppressesSmallGroups`.
  Done when: (1) both tests pass; (2) a group under 5 shows "Fewer than 5" and is not in
  the chart or the CSV figures; (3) the print route is light and has the definitions;
  (4) `payroll` may open it and `auditor` gets No access.

### Closing

- [x] S15 e5189369 (24 Dec 2026): done. C9, C10, C14 open 44 routes (every navigation route and one of each kind under them); C9 also fails on a raw date or month; audit summaries in Norwegian (`server/audit_nb.go`); `TestMessagesInNorwegian` has 25 areas. Language and finish sweep (sonnet). needs: S16 and the four required slices
  of tier 2 (or the date rule).
  Goal: every route in the navigation of `admin` is right in Norwegian, dark, compact
  and at 390 px, and looks finished.
  Work: complete the route lists of C9, C10, C14 from `Route.elm`; read every `Copy`
  module for word-for-word Norwegian and fix it with the terms of section 7;
  `TestMessagesInNorwegian` has one failing request per area; every list, tile and tab:
  the empty state says why and offers the next step; one badge per status and one date
  and money format everywhere (`Ui.elm`). No new screen.
  Done when: (1) C9, C10, C14, N1 pass with every navigation route in their lists; (2)
  no listed English UI word on any route in `nb`; (3) no sideways scroll at 390 px; (4)
  the report lists every route with "swept" or the reason it is not.

- [x] S24 e5189369 (24 Dec 2026): done. `browser-keys.test.mjs` (K1 and C11 as three journeys by keys alone, disabled controls, 200 % zoom on ten routes); C3 runs as HR and as the administrator and checks focus; the organisation cases moved to `browser-org.test.mjs`. Keyboard and accessibility pass (sonnet). needs: S15.
  Work: K1; C11 final; every route in C3 with `checkPage`; focus after each route change,
  dialog close and delete; every disabled control has a reason; `ShortcutHelp` lists all
  shortcuts; 200 % zoom on five routes. Fix what is found; findings on Klar to FINDINGS.md.
  Done when: (1) K1 and C11 pass; (2) C3 covers every navigation entry of `admin` and is
  clean; (3) the absence matrix and the organisation tree are operable by keys alone
  (asserted in K1); (4) FINDINGS.md lists what was found and fixed.

- [x] S26 a74f8abe, 223f0ae0, 8349ec0f and the commit after it (24 Dec 2026): TOUR passes, README and FINDINGS are complete, section 11 is measured in "Against the bar", klar-lint is clean, no navigation entry leads to an unfinished screen, and `npm run verify` passed in one go (20 min 44 s, 122 browser cases). Fixed on the way: Sign out moved while the bar loaded, and a failed sign-out looked like a real one. Over the bar and listed under "Open" in the README, on a busy machine: `go test -short` 99 to 113 s against 60, all browser files 17 minutes against 6. Measure against the bar and close gaps (opus lane, or the orchestrator
  itself: INDEX 5.5 allows that for an app's last slice). needs: S24 (or the date rule).
  Work: fill "Against the bar" with measured numbers (COMMON 2.2, section 11 here);
  write the TOUR browser case from section 1 (the steps whose slices are ticked) and fix
  what stumbles; remove anything half-built from the navigation and the palette;
  FINDINGS.md complete; the guided tour, the named people and the demo users in the
  README; the server's start notice for an old seed; ask the orchestrator to write
  "delete apps/people/data/people.sqlite before the first demo" into STATUS.md. If S25
  is open: write `TestDefaultListsUseIndexes` and mark the speed numbers "to be measured
  by the orchestrator". Every required slice still open (S18a, S13b, S8b, S25) goes
  under "Open" in the README with the COMMON item it leaves unmet.
  Done when: (1) every line of section 11 is measured and met, or listed under "Open"
  in the README with a reason; (2) TOUR passes; (3) `npm run verify` passes; (4)
  klar-lint is clean; (5) no navigation entry or palette action leads to an unfinished
  screen.

Discovered (lanes add below):

- For S26 (found after S19b): the full-seed tests that `go test -short` skips are over budget on this machine under load. `TestFullSeedLeaveVolume` takes 21 to 31 s against 15 s (documents and goals are 0.3 s of it, the leave seed is the rest), and `TestListBudgets` had the last page of `/api/leave/requests` at 532 ms against 500 ms. After the repair with S28: the list passes, the volume test takes 18 to 20 s and is still red.

## 11. Definition of done

"Required" is what must be true on Sunday: tier 1, the four required slices of tier 2
(S18a, S13b, S8b, S25) and closing. "All" is the plan with every slice. Tier 1 alone is
the Friday 22:00 checkpoint and not a finished app: 19 screens and the two status pages,
12 journeys, 70+ Go tests, and no wizard, report screen or print document yet.

| | Required | All |
|---|---|---|
| Routed screens (section 4), each in both languages with all Remote states | 23 + Not found + No access = 25 | 36 + 2 |
| COMMON 2.3, item by item | every item met: among them the multi-step form (S18a), two reports (S13b), the print document (S18a), saved views and bulk actions on two lists (S11a, S8b), three server CSV exports (S11b, S14b, S8b) | same |
| Application code, no Elm module over 800, no Go file over 600 | 21 000+ lines: Elm 10 500+, Go 7 500+, Go tests 3 000+ | 28 000+: Elm 14 000+, Go 9 500+, Go tests 4 500+ |
| Seed (3.4) | about 440 000 rows; `leave_days` 186 000; five tables over 20 000; full seed in 15 s, file under 80 MB; small seed under 1 s, at most 600 rows in the largest table | about 570 000 rows, same budget |
| Roles and permissions | 6 roles, 32 permissions, 8 demo users, field groups with omitted keys, the field-access matrix with its preview | same |
| Go | 80+ test functions, every route hit, coverage of `server` 70 %+, `-short` in 20 s idle | 100+ |
| elm-test | 20+ cases | 30+ |
| Browser | 16 common cases + 14 journeys (J1-J10, J12, J16, J17, J19) + K1 + N1 + TOUR = 33; each file under 4 minutes and all of People's files together under 6 minutes alone | up to 40 (J11, J13-J15, J18, J20, J21) |
| Performance (S25) | COMMON 2.6 (list page 1 under 100 ms, reports under 300 ms, sign-in to Home under 1.5 s), roll-forward of a day under 200 ms; measured by the orchestrator | same |
| Lint | klar-lint 0 errors, 0 warnings or `verified` with a reason; `gofmt`, `go vet`, `elm-format`, `check-text` clean | same |
| Klar modules used (section 8) | 85+ | about 100 |
| README | run, test, deploy, eight demo users, the named people, seed numbers and edge cases, the guided tour, "Patterns", "Against the bar", the measured speeds, "seed text is English", "the audit log keeps 120 days" | same |
| FINDINGS.md | every gap of section 8 with what was done; old entries marked fixed | same |

## 12. Risks and cut lines

Most likely to go wrong for an unattended lane:

1. **The leave rules.** They are split over S9a, S9b and S9c so that no lane holds all of
   them. Inside a slice a lane that runs out of time cuts in this order and says so on
   its `[~]` line: S9a: half days, then the age rule; S9b: escalation, then bulk
   decision; S9c: carry expiry, then the 7-months-ahead vacation. Never cut: `checkLeave`
   and `availableFor` shared by preview, create and cards; the ledger invariant test;
   `TestLeaveRulesOnFourDates`.
2. **Seed size and time.** 440 000 to 570 000 rows through modernc SQLite may pass 15 s
   or 80 MB. Measured in S5 and S9c. Cut: audit rows to 60 days, then leave history to
   18 months (still over 100 000 leave days). The orchestrator's `verify` runs the
   full-seed tests on every People commit: they share one database (section 9).
3. **Slice ids, slice order and B3.** B3's `559306d` is read as this plan's `S3a`, or a
   lane sorts the slices by number. The header and the `S2b` line say what `559306d`
   is, "How a lane picks" says the list order rules, and S3a's step 0 checks section 0
   against the tree before it changes anything.
4. **ApprovalFlow quorum semantics.** If the doc's derivation of a rejected `any` step
   differs from the plan's intent, the server follows the doc.
5. **Migrations on the owner's database.** Migrations 4 and 5 recreate `users` and
   backfill records on real B1 rows. `TestMigrateFromB1Database` and
   `TestBackfillGivesEveryEmployeeOneOpenRecord` build a database with the committed
   SQL and the `migrations(version, at)` table, with rows, then migrate.
6. **`Main.elm` growing again.** 36 pages mean 36 `Msg` wrappers; keep page wiring in
   `Main/Pages.elm` and the palette in `Main/Palette.elm` if Main nears 600 lines.
7. **Field access leaks.** A list, search or home answer that includes a hidden field.
   `TestHiddenGroupKeysAreAbsentFromJson` (section 9) walks every GET route; each slice
   that adds a GET route runs it.
8. **Browser file length and time.** Split by area at 600 lines; journeys create their
   own requests and people ("J3 ...") so they do not disturb each other.
9. **Time-dependent tests.** Everything takes `today` from the harness or from
   `--clock`; `TestLeaveRulesOnFourDates` runs the leave rules in June, December, on 31
   December and on 2 January; the browser files run on 10 June 2026.
10. **The absence matrix.** 60 rows by 31 custom columns may be slow or unreadable. The
    fallback (a plain "Who is away" table) is named in section 8 and in S11b's Done when.
11. **A slice removes what the old client reads.** S5, S8a, S9a, S13a, S17 and S19
    replace B1 routes that B3's pages read; section 0 has the fate of each page, each
    slice names what it keeps or deletes, and C3 must stay green in every slice. Between
    S9a and S10 the app has no leave screen, and between S4a and S18a no create form:
    both are stated in the README under "Open" while they last.
12. **An Opus slice stalls the chain.** S6 waits at most one run for an Opus lane
    (INDEX 5.5); S26 may be done by the orchestrator.
13. **Tier 1 is taken for the whole app.** Without S18a, S13b, S8b and S25 the app has no
    multi-step form, report screen or print document and no measured speed. Section 10
    marks the four as required, section 11 measures against "Required", and S26 lists an
    open one in the README.

Cut order if runs are short (what remains is still an HR product with records, leave,
approvals and access). First the optional slices, from the bottom up: S21b equality
statement, S19b goals, S28 sick follow-up, S27 proposals, S22 pay round, S18b documents,
S21 pay, S20 calibration, S19 reviews, S17 checklists, S12 leave administration. The four
required slices are cut only by the date rule of section 10, and then in this order:
S8b first (Leave requests already has saved views, bulk actions and a CSV), then S25 (its
index test moves to S26 and the speeds are measured by the orchestrator), then S13b, and
S18a last; each one cut is an unmet COMMON item that S26 writes into the README. Inside
tier 1, only these parts may be dropped, in this order: the "Month" `TimeGrid` view of the
absence calendar, the `CommentThread`, "Preview access" (the matrix stays), the
planned-moves banner (as-of stays).

Never cut: effective-dated records with history and as-of (S5 to S7); the leave ledger,
the preview with the projected year, and the approval chain (S9a to S11a); field-level
access with the matrix (S5, S14a); both languages (S14b, S15); the browser file with
the common cases; the ticker (S16); the closing slices S15, S24, S26, which the date rule
of section 10 protects.


## 13. Library shortfalls (owner, 14 Dec)

Where a Klar component does not reach what this plan asks for (a missing feature, a bug, an
awkward API, a doc that misleads), the library is to be improved; the fallback named in this
plan is a way to keep the slice moving, not the end state. Follow COMMON.md 3.3 "Library
shortfalls": mark the workaround `-- KLAR GAP: <what>`, write it in FINDINGS.md and the report,
and replace it when the library change arrives. This holds for gaps this plan did not foresee
too. The closing slice lists every `KLAR GAP` still in the app and why.
