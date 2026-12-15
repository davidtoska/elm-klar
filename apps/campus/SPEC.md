# Campus: specification

Campus is the school office system of one independent secondary school: student and guardian
records, the course catalogue and class sections, enrolment, the timetable, attendance
registers, a weighted gradebook, term grades with approval, report cards and a portal for
guardians. The seed holds the fictional **Solbakken International School** in Bergen. Go
`net/http` server, SQLite (`modernc.org/sqlite`), an Elm client on public Klar (from slice
S2). English and Norwegian. The full plan is `.autobuild/apps/campus.md`; this file says
what is built.

All demo data is synthetic; no name, number or address belongs to a real person.

## State (14 Dec 2026, after S2, all parts)

The server foundation is built (S1): clock, zone, migrations 1-2, auth, audit, idempotency, permissions, the seed of people and the academic structure, and the routes below. The client shell is built (S2): sign-in with demo users, the side navigation by permission, the user menu, the school zone and clock from the session, the start page, the students list, the student page (Overview), settings with preferences on the server and in localStorage, and the guardian portal home. The frame also has the command palette (Ctrl+K, navigation entries), the shortcut sheet (`?`), the global shortcuts `g h`, `g s`, `g i` and toasts (settings saved or not): `src/Chrome.elm`, `src/Copy/Chrome.elm`.

## Roles and permissions

Four roles: `administrator`, `registrar`, `teacher`, `guardian` (the bursar comes with S30).
32 named permissions in `server/access.go` (`permissions`); the table in plan section 2 is
the source. Record rules (`server/access.go`):

- `studentView`: administrators and registrars see every student in full; a teacher sees in
  full the students of the groups they teach this term or are homeroom teacher of, and a
  limited row (number, name, year, group, status; no contact data, guardians, notes) for
  the rest. `medicalNote` needs `student.medical` and the full view.
- `teachesSection`, `homeroomOf`, `guardianOf` (a `student_guardians` row with portal access).
- A teacher reads only the guardians of full-view students (403 otherwise).
- A guardian holds no staff permission: every staff route answers 403.

Demo users (with `--demo`; password `campus-<role>-<n>`): Astrid Lund (administrator), Marte
Nygård (registrar), Ingrid Solberg and Jonas Berg (teachers), Kari Haugen and Omar Farah
(guardians), Signe Vik (teacher, deactivated: cannot sign in).

## Screens

| # | Screen | State |
|---|---|---|
| 1 | Sign in (`/sign-in` is the shell state, not a route) | built |
| 2 | Start (`/`): three tiles, and for a teacher their sections | built (S2); the final form comes with S12 and S21 |
| 3 | Students (`/students`): year, group, status filters and search in the address | built (S2, S4): primary guardian column, saved views per person, bulk (group, leave, active) with the server's count, CSV of all matching and of the page, empty states |
| 4 | Student (`/students/:id`): Overview, guardians, medical marker | partial: Overview and History (S4, audit with diffs); Enrolment, Grades, Attendance come later |
| 27 | Guardian portal home (`/portal`): a card per child | partial (S2 landing; S20 builds the rest) |
| + | Settings (`/settings`), Not found, No access | built |
| 5 | Student form (`/students/new`, `/students/:id/edit`): identity, school, contact, notes, guardian rows (pick by server search or add inline); client rules (age 11-21 on the enrolment day, exactly one primary and one billing guardian, number `S-nnnnn`); server field errors on fields and rows; 409 with `ConflictResolver`; `LeaveGuard`; Ctrl+S; `n` on the list (S3, 14 Dec) | built; the 409 merge covers the student's fields and the guardian rows (one compared field "Guardians"); the side menu asks like every link |
| 6 | Guardians (`/guardians`, `/guardians/:id`): list with children count, detail, drawer edit | built (S4, 15 Dec): list with name, email and children count (search, sort by name or children, query in the address); detail with the children and History (audit with diffs); edit in a `Drawer` with a 409 `ConflictResolver`; a teacher reaches only the guardians of full-view students |
| 7 | Staff (`/staff`, `/staff/:id`): list (search, sort by name, number, department, kind), detail with the sections of this term and the homeroom groups, edit in a `Drawer` | built (S5, 15 Dec); partial: no create form for staff, no 409 merge (a 409 shows the form's failure message), no timetable tab (S9) |
| 8 | Course catalogue (`/courses`, `/courses/new`, `/courses/:id`, `/courses/:id/edit`): list (search, sort), detail (prerequisites, sections of the term), form with prerequisite rows (course by server search, minimum mark 1-6, concurrent); a 422 such as the cycle check lands on the row | built (S5, 15 Dec); partial: no 409 merge, no leave guard on the course form |
| 9 | Rooms (`/rooms`): client table grouped by building, drawer to add and edit | built (S5, 15 Dec); partial: no 409 merge |
| + | Search (`/search?q=`): grouped hits by permission (a teacher gets no guardians); the palette has the same results as a server section | built (S5, 15 Dec); sections are left out of the hits until S6 builds their page |
| 10-26, 28-30 | Sections, Roster editor, Timetable, Clash report, Registers, Register, Absence notices, Absence log, Attendance report, Gradebooks, Categories, Gradebook, Approvals, Close term, Report cards, Printed report card, Grades report, Users and roles, Audit log, School settings | planned |
| 31-39 | Extensions: messages, follow-up, cover, admissions board and ranking, invoices, billing run, term calendar, import applicants | planned |

## Data model (migrations 1 and 2)

- People and access: `users`, `sessions`, `preferences`, `idempotency`, `audit_log`,
  `counters`, `departments`, `staff`, `rooms`, `groups`, `students`, `guardians`,
  `student_guardians`, `school_settings`, `saved_views`.
- Academic structure: `academic_years`, `terms` (planned, open, grading, closed),
  `periods` (the bell schedule, 7 periods), `courses`, `course_prerequisites`, `sections`
  (block A-G, group on core sections, capacity, counters), `section_teachers`.

Editable tables carry `version` (409 `conflict` with `current`). Moments are RFC 3339 UTC in
the database and Unix milliseconds in JSON; dates are `YYYY-MM-DD`; the school zone is
`Europe/Oslo`. Student sort order is `sort_name` (lower-case "last first").

## HTTP API (`/api`)

Errors are `{code, message, fields, current?}` in the request's language (`Accept-Language`
nb gives Norwegian). Writes need JSON, the same origin and an `Idempotency-Key`; they run in
one transaction with an audit row and replay the stored answer for the same key. Lists take
`page`, `pageSize` (1-200), `sort`, `dir`, `q` and filters, answer
`{items, total, page, pageSize}`, and refuse an unknown sort or filter value with 422.

| Method | Path | Permission |
|---|---|---|
| POST, GET, DELETE | `/api/session` (GET adds `zone`, `nowMs`, `school`, `staffId`, `guardianId`, `homeroomGroupId`, `currentTermId`, `enrolmentTermId`) | - / signed in |
| PUT | `/api/preferences` | signed in |
| GET | `/api/health`, `/api/demo-users` (demo), `/api/changes?since` | - / demo / signed in |
| POST | `/api/demo-session` (demo switch) | signed in, demo |
| GET | `/api/dashboard/{students,sections,sectionsFull}` | per tile |
| GET | `/api/portal/children` (the guardian's own children with portal access) | portal.read |
| GET | `/api/students` (sort name, number, yearLevel, group, status; filters yearLevel, group, status, from, to, q), `/api/students/{id}` | student.read |
| POST, PUT | `/api/students`, `/api/students/{id}` (guardian rows, unique number, age 11-21 on the enrolment date, one primary and one billing guardian, `version`) | student.write |
| GET | `/api/guardians` (sort name, children), `/api/guardians/{id}` | guardian.read |
| POST, PUT | `/api/guardians`, `/api/guardians/{id}` (unique email, `version`, 409 with `current`) | guardian.write |
| GET | `/api/students/export.csv` (the list's parameters, no paging; BOM, formula guard, audited; a limited row has no contact data) | student.read |
| POST | `/api/students/bulk/count`, `/api/students/bulk` (action setGroup or setStatus leave/active on `ids` or a `query` with `except`; at most 5 000; 422 refuses the whole action) | student.write |
| GET, PUT | `/api/saved-views/{list}` (`{views}`, null before the first save; at most 50 views, 64 KiB) | signed in |
| GET | `/api/staff` (filters kind, department, active), `/api/staff/{id}` | staff.read |
| GET | `/api/courses` (filters department, yearLevel, kind, active), `/api/courses/{id}`, `/api/rooms` | course.read |
| POST, PUT | `/api/staff`, `/api/staff/{id}` (S5, server only so far: unique number, `maxWeeklyLessons` 1-35, version check, 409 with `current`) | staff.write |
| POST, PUT | `/api/courses`, `/api/courses/{id}` (S5, server only so far: unique code, `prerequisites` rows `{courseId, minMark, allowConcurrent}` replaced as a set, a cycle or a self-reference is a 422 on `prerequisites.<row>.courseId`) | course.write |
| POST, PUT | `/api/rooms`, `/api/rooms/{id}` (S5, server only so far: unique code, capacity 1-1000, type one of the six) | course.write |
| GET | `/api/search?q=` (S5, server only so far: two letters at least; up to 8 hits per kind in groups `{kind, items: [{id, label, detail, path}]}`: students (name, number, year, group, no contact data), guardians only for who holds guardian.write, staff, courses, sections; a guardian gets 403) | student.read |
| GET | `/api/sections` (term defaults to the current term; filters department, yearLevel, teacher, full, gradeStatus; sort name, course, block, fill, waitlist, gradeStatus), `/api/sections/{id}` | section.read |
| GET | `/api/terms`, `/api/groups`, `/api/departments`, `/api/periods` | section.read |

## Decisions

- 14 Dec 2026 (S1): student and guardian names may be up to 120 characters (the edge-case
  student `S-20001` has a 120-character name).
- 14 Dec 2026 (S1): until S2 adds `src/Main.elm`, `npm run build` is `go vet` and `go build`
  of the server (`scripts/run.mjs --build`); `verify` has no `test:elm` or `test:browser`
  step yet (COMMON 1.20).

- 14 Dec 2026 (S2): `GET /api/portal/children` (portal.read) was added to S1's routes so that the guardian's landing is real; S20 widens the portal. The three browser files of the plan start as one file, `scripts/browser.test.mjs`; `browser-office` and `browser-teaching` are made by the first slice that has a case for them.
- 14 Dec 2026 (S2): `npm run build` is the Elm build again (COMMON 1.20); the server build (go vet and go build) is `npm run build:server` and part of `verify`.
