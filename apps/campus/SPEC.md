# Campus: specification

Campus runs the administration of a fictional school ("Fjordvik International School", years
8 to 10 in the demo seed): courses and classes, enrolment, a room timetable, a gradebook,
attendance registers, report cards and guardians. Elm client on public Klar, Go `net/http`
server, SQLite (`modernc.org/sqlite`). English and Norwegian; light and dark. This file is
the S1 spec; the larger plan lives in `.autobuild/apps/campus.md` (see README, "Differs").

## Users and roles

| Role       | Can do |
|------------|--------|
| `guardian` | Read their own children (students, attendance, grades, published report cards, enrolments); preferences. |
| `teacher`  | Read all students, courses, rooms, timetable, guardians, gradebooks; mark attendance; grade and add assessments in their own courses; edit report card comments (not publish). |
| `admin`    | Teacher plus courses, students, enrolments, timetable lessons (with clash checks), grading in any course, publishing report cards, the audit log. |

Demo users: Ada Admin, Ivar Admin (admin); Tove Teacher, Tor Teacher (teacher); Gro Guardian
(guardian, two children). Other seeded teachers and guardians cannot sign in.

## Screens (target: 14)

1. Sign in  2. Overview  3. Students (server-paged list)  4. Student detail (guardians,
enrolments, grades, attendance)  5. Student form  6. Classes  7. Courses (list)  8. Course
detail with enrolment (waitlist)  9. Timetable (TimeGrid by room, clash errors on the form)
10. Gradebook (DataGrid per course)  11. Grades (flat DataGrid, 14 000 rows)  12. Attendance
register (per class and day) and history  13. Report cards (list, editor, publish)
14. Guardians, Settings and audit log.

## Data

`users`, `sessions`, `preferences`, `terms`, `subjects`, `rooms`, `classes`, `courses`,
`timetable_slots`, `students`, `guardian_links`, `enrolments`, `assessments`, `grades`
(14 000 rows in the demo), `attendance` (20 000 rows), `report_cards`, `audit`,
`idempotency`, `schema_migrations`. Times are RFC 3339 UTC, dates `YYYY-MM-DD`, lesson times
minutes since midnight.

## Main journeys

1. Admin registers a student, enrolls them (waitlist when the course is full), schedules a
   lesson; a room, teacher or class clash is refused with a message on the form.
2. Teacher opens the gradebook of their course, enters scores, adds an assessment.
3. Teacher marks the morning register for a class; absences show in the overview.
4. Teacher drafts report card comments; admin publishes; the guardian reads the card.

## HTTP API (`/api/v1`)

Writes need the role, `X-Campus-Request: 1` and an `Idempotency-Key`, run in one transaction
with audit rows, and replay the stored answer for the same key. Errors are
`{code,message,fields}`; 409 `version_conflict` carries `current`; bulk errors `failures`.
Lists take `page,pageSize` (or `offset,limit`), `sort,dir`, `q` and filters, and answer
`{items,total,page,pageSize}`.

- `POST/DELETE/GET /session`, `PUT /preferences`, `GET /demo-users` (demo), `GET /health`
- `GET /terms|subjects|classes|rooms|teachers|overview`
- `GET|POST /courses`, `GET|PUT /courses/{id}`, `GET /courses/{id}/gradebook`
- `GET|POST /students`, `GET|PUT /students/{id}`, `GET /guardians`
- `GET|POST /enrolments`, `PUT /enrolments/{id}`
- `GET /timetable?room|teacher|class|course`, `POST /timetable/slots`, `PUT|DELETE /timetable/slots/{id}`
- `GET /grades`, `PUT /grades`, `POST /assessments`
- `GET /attendance`, `GET /attendance/summary`, `PUT /attendance` (a whole register)
- `GET /report-cards`, `GET|PUT /report-cards/{id}`, `GET /audit` (admin)
