# Campus: build plan

Plan task TB14. Directory `apps/campus`, port 8807, Go module `klar-campus`, cookie
`campus_session`, theme `Theme.sand` (the theme INDEX.md assigns to Campus; no other app has it).
Written 14 Dec 2026 and revised the same day after a realism review and a product review,
against `elm-klar-auto-b` at `0da9e0c` (the merge of `autobuild` is in: `Rule.valuesOf`,
`Settings.encodePreferences` / `preferencesDecoder`, `Date.posixFromIso`, `ai/icons.md` and
RECIPES recipe 10 are in the tree). Conventions, the bar, the slice protocol and the 16
common browser cases are in `COMMON.md`; module names are from `KLAR-CAPABILITIES.md`. This
plan states only what is specific to Campus. "COMMON 1.12" means that section of `COMMON.md`.

How the plan is cut. Slices S1-S24 are **the core**: 24 lane-runs that end in a complete
school office product (30 routed screens, four roles). Slices S25-S34 are **extensions**,
each independent of the others unless it says so, taken with the runs that remain after
fixes in the order section 10 gives (S25-S29, S32, S34, then fees S30 and S31, then the
import S33; the numbers are kept as names and no longer give the order). Everything marked
"(ext)" below belongs to an extension slice and is absent from navigation, permissions,
seed and README until that slice builds it; S24 and the last extension slice taken check
that.

Reading guide for a lane (the plan is long; a slice needs a part of it): the slice's own
entry in section 10 and the rules above the core list; section 2; in section 3 the tables
the slice names, 3.2 for their rules, and the fixtures and bell schedule of 3.4; the
paragraphs of section 4 and the rows of 6.1 that carry the slice's number; the part of
section 5 the slice names; the vocabulary table of section 7; the tests of section 9
that carry the slice's number in brackets.

## 0. State today

- `apps/campus` does not exist at `0da9e0c` (checked 14 Dec, about 01:30; the live tree has
  uncommitted work in helpdesk, people, tracker and a new `apps/pulse`, nothing for Campus).
  Go lines 0, Elm lines 0, screens 0, tests 0. `apps/testkit/` does not exist either.
- There is no SPEC.md to keep or drop. The only earlier text is the two-line entry in
  `PLAN.md` (TB14: courses and classes, enrolment, room timetable on TimeGrid, gradebook in a
  DataGrid, attendance, report cards, guardians). All of it is kept and is the core. Added
  by this plan: term grade approval and term close as a worked flow, cover planning,
  absence rules as Norwegian schools apply them (documented and undocumented absence, the
  10 % limit per course), and as extensions: messages to guardians, admissions, fees (with
  a fifth role, bursar), the term calendar, a CSV import.
- One deliberate widening of the brief: the brief says "guardian (read-only portal)". This
  plan gives the guardian one write besides preferences: reporting a child's absence
  (section 2). If the owner refuses it, S20 leaves out the route and the form and nothing
  else changes.
- Campus follows COMMON section 1 from the first file; COMMON section 7 does not apply.
  One deviation from COMMON, explained where it is used: the 200+ child-row edge case
  only at the full seed (3.4). The `--clock` flag (6.3), query POST routes without an
  Idempotency-Key (6.1) and three browser files from the start (9) are COMMON's own rules
  now (1.2, 1.6, 4.1).
- S1 writes `SPEC.md` as a short version of sections 1-5 of this plan (two pages at most)
  and every slice keeps it in step (COMMON 3.4).

Reconciled in run B5 (14 Dec): run B4 committed bf43d44 after `defc261`, from the old plan, before this plan was read: a Go server (3 138 lines) with 5 migrations, a seed, ~40 endpoints, 3 roles, audit, idempotency and 409 versions, and 10 Go tests; no Elm. Its port, name and cookie follow this plan, its roles and tables do not (README lists the differences). S1 starts from it: keep what fits sections 3 and 6, replace the rest (a committed migration is never edited: add a migration that reshapes, or, since no client or deployed database depends on it yet, the S1 lane may replace the five migrations in one go and say so in its report), and only then does its "Done when" apply.

## 1. Product

Campus is the school office system of one independent secondary school: student and guardian
records, the course catalogue and class sections with enrolment rules, the weekly timetable
by room and teacher with cover for absent teachers, attendance registers, a weighted
gradebook, term grades with approval, report cards, and a portal for guardians. Extensions
add messages to guardians, admissions and tuition fees. The seed holds **Solbakken
International School** in Bergen: 1 080 students in Years 8 to 13 (six homeroom groups of
30 per year), 56 teachers, 14 office staff, 58 rooms in three buildings, 84 courses, 240
sections per term. Seed text is English; names are Norwegian and international.

Measured against PowerSchool SIS, Veracross, Visma InSchool and the admin side of Canvas.
What those do well and Campus must also do:

1. One student record that shows everything on one page: enrolment, timetable, grades,
   attendance, guardians, history (Veracross).
2. Attendance taken in seconds with the keyboard, "all present" as the default, the office
   seeing at 09:15 which registers are missing, and a guardian's absence notice reaching
   registers already taken (PowerSchool, InSchool).
3. A gradebook that behaves like a spreadsheet: type, Enter, paste a column from Excel,
   weighted categories, the mark computed by published rules (Canvas).
4. Timetable changes refused with the reason (room taken, teacher taken, "14 students have
   Spanish then") and answered with where the lesson can go instead (InSchool, Veracross).
5. Enrolment that enforces capacity, prerequisites and clashes; a waiting list that
   promotes the next student by itself; moving a student between sections of a course
   without losing scores (PowerSchool).
6. Term grades: the teacher submits, the office approves or returns, undocumented absence
   over 10 % of a course means "not assessed", the term closes, report cards are frozen
   snapshots that print on one page (InSchool and all four).
7. Guardians see only their own children and only what has been published (all four).
8. Every change is in a history with who and when; exports open in a spreadsheet.

Five-minute demo script. It is written for a server started with
`--clock 2026-12-14T10:20:00+01:00` (a Monday, period 3 running; README gives the command),
so it works on a weekend too. Every record named is a seeded fixture (3.4) that the ticker
never touches.

1. Sign in as the teacher Ingrid Solberg. "My day" lists today's lessons; Mathematics 10-2
   at 10:00 says "Register not taken". Open it.
2. The register opens with every student present, one pre-filled "E" from a guardian's
   notice, and focus in the first row. Press `A`, Enter, ArrowDown, `L`, Tab, `10`, Enter,
   Ctrl+S. Toast "Register saved: 27 present, 1 absent, 1 late, 1 excused".
3. Press `g` then `b` (gradebooks). Open Mathematics 10-2, paste 30 scores copied from a
   spreadsheet into the empty "Test 4" column; the status line says "30 unsaved cells.
   Class average after save: 71.4 %"; the side panel shows the focused student's mark
   going from 4 to 5. Ctrl+S.
4. Tab "Final grades": every student has a suggested mark. Press "Submit to the office".
   Then open Physics 11-1, returned by the office with a note: Yusuf Farah's suggested
   mark is "IV" (not assessed) with "Undocumented absence 12.5 %".
5. Sign in as the registrar Marte Nygård. "Approvals" lists the submitted sections;
   Mathematics 10-2 shows its mark distribution beside last term's. Approve; the next
   section is selected.
6. Ctrl+K, "timetable", Enter. Day by room, building B. Drag Mathematics 10-2 at 10:45 down
   to 12:00, Save. The dialog lists "Ingrid Solberg teaches Physics 11-1 then"
   and "14 students have Spanish 10-1 then", and offers free slots as buttons, the first
   "Today 13:45 in B204". Choose it: "This lesson only", saved.
7. Sections, term "Term 2 2026/27" (enrolment is open for it), Chemistry 11-1: 24 of 24,
   3 waiting. Remove one student; the confirm says who is next; afterwards Jonas Lie is
   enrolled and the history says "promoted from waiting list".
8. Sign in as the guardian Kari Haugen: two children, the published report card of last
   term (Print), today's absence. Report absence for tomorrow. The address `/students`
   shows "No access". Settings: Norwegian and dark; the report card and the server's
   messages are Norwegian.

The README tour adds, each only when its slice is built: a message to the guardians of
10B (S25), the admissions board (S28: Aksel Brenna from Accepted to Enrolled becomes an
admitted student for August 2027), and a billing run (S31).

## 2. Roles and permissions

Four roles in the core, a fifth (bursar) arrives with S30. Seven demo users in the core
(passwords `campus-<role>-<n>`, COMMON 1.5), all on the sign-in page with `--demo`.

| User | Role | Why this user |
|---|---|---|
| Astrid Lund | administrator | everything, incl. users, roles, school settings, overrides |
| Marte Nygård | registrar | students, enrolment, timetable, attendance office, approvals, report cards |
| Ingrid Solberg | teacher | homeroom teacher of 10B; five sections, one co-taught; a register due at the demo clock |
| Jonas Berg | teacher | co-teacher of Science 9-2 with Ingrid (gradebook conflict case); the substitute in J13 |
| Kari Haugen | guardian | two children (Emma, 10A; Magnus, 12A) |
| Omar Farah | guardian | one child, Yusuf (11B, `S-20006`), with undocumented absence over the limit |
| Signe Vik | teacher, deactivated | cannot sign in (COMMON 1.4 edge case) |
| Henrik Dahl (ext, S30) | bursar | fees, invoices, payments, fee report |

Named permissions: 32 in the core, 40 with the extensions (A administrator, R registrar,
T teacher, B bursar, G guardian).

| Permission | A | R | T | B | G | Note |
|---|---|---|---|---|---|---|
| `student.read` | x | x | x | x | | T: full view for students they teach or whose homeroom teacher they are, limited view for the rest (below) |
| `student.write` | x | x | | | | |
| `student.medical` | x | x | per record | | | T: students they teach or their homeroom group |
| `guardian.read` | x | x | per record | x | | T: guardians of full-view students |
| `guardian.write` | x | x | | | | |
| `staff.read` | x | x | x | x | | |
| `staff.write` | x | | | | | |
| `course.read`, `section.read`, `timetable.read`, `calendar.read` | x | x | x | x | | |
| `course.write`, `section.write` | x | x | | | | rooms are under `course.write` |
| `enrolment.write` | x | x | | | | |
| `enrolment.override` | x | | | | | enrol past a level or prerequisite rule, with a reason |
| `timetable.write` | x | x | | | | includes cover |
| `timetable.override` | x | | | | | accept a soft clash, with a reason |
| `calendar.write` | x | x | | | | |
| `attendance.read` | x | x | per record | | | T: own sections, lessons they cover, own homeroom group |
| `attendance.take` | x | x | per record | | | T: own or covered lessons, within 7 days |
| `attendance.amend` | x | x | | | | after the 7 days; absence notices; bulk excuse |
| `gradebook.read` | x | x | own sections | | | |
| `gradebook.write` | x | | own sections | | | not after the section is submitted |
| `grades.approve` | x | x | | | | approve or return submitted term grades |
| `reportcard.read` | x | x | own homeroom | | | T may also write the homeroom comment of a draft card |
| `reportcard.publish` | x | x | | | | close a term, publish, change a term's status |
| `report.read` | x | x | | x | | B: fee report only (checked in the handler) |
| `audit.read` | x | | | | | |
| `user.admin`, `school.settings` | x | | | | | |
| `portal.read` | | | | | x | own children only |
| `portal.reportAbsence` | | | | | x | own children; today to 5 days ahead |
| `message.read`, `message.send` (ext) | x | x | own | x | | T: audience limited to own sections and homeroom |
| `admissions.read`, `admissions.write` (ext) | x | x | | | | |
| `admissions.decide` (ext) | x | | | | | offer, decline |
| `fees.read` (ext) | x | x | | x | | |
| `fees.write`, `fees.run` (ext) | x | | | x | | invoices, payments, credit notes; billing run |

Enforcement (COMMON 1.6): routes are registered only through `s.read(permission, h)`,
`s.write(permission, h)` and `s.query(permission, h)` (6.1). Per-record rules live in
`access.go`, each helper with its own Go test:

- `c.teachesSection(sectionID)`: a row in `section_teachers`.
- `c.coversLesson(lessonID)`: `lessons.substitute_id` is the user's staff id. A substitute
  may read and take that lesson's register and sees the lesson on My day.
- `c.homeroomOf(studentID)`: the student's group has the user as `homeroom_teacher_id`.
- `c.studentView(studentID)` returns `full` or `limited`. Full for A, R, B and for a
  teacher who teaches the student in the current term or is the homeroom teacher. A
  limited answer has number, name, year level, group and status only: no email, phone,
  address, guardians, notes or balance, in the list, the record, the search answer and
  the CSV export. `medical_note` is returned only with `student.medical`; where it is
  returned and not empty, the register and the roster show a "Medical note" marker on the
  name that opens a `Popover` with the text.
- `c.guardianOf(studentID)`: a row in `student_guardians` with `portal_access = 1`.

A teacher asking for a section that is not theirs gets 403 `forbidden` (sections are not
secret); a guardian asking for another child gets 404 `notFound`. A guardian holds no staff
permission, so every `/api/` route outside `/api/portal/`, `/api/session`,
`/api/preferences` and `/api/changes` answers 403. With fees built, `balance`, the
`openBalance` filter and the `balance` sort on students and guardians need `fees.read`
(422 on the parameter without it; the column is absent in the client).

Client: `GET /api/session` returns `permissions`, `role`, `staffId` or `guardianId`,
`homeroomGroupId`. The side navigation is built from permissions; a guardian gets the
portal navigation (Home, Report absence, Settings) and lands on `/portal`. A forbidden
address shows the No access page with the permission name (`StatusPage.forbidden`). A
control the role may not use is absent; a control unavailable because of record state
(register locked, grades submitted) is drawn `ariaDisabled` with the reason as its `title`.

## 3. Domain model

Rules for all tables: integer primary key `id`; `version INTEGER NOT NULL DEFAULT 1` on
every editable table (marked V); moments UTC RFC 3339 text; dates `YYYY-MM-DD`; money
integer minor units + `currency`; codes as lower-case text. Migrations as COMMON 1.3: a
slice appends the next free number and never edits a committed one. The slice named in
each heading creates the tables.

### 3.1 Tables

People and access (S1)

| Table | Key columns | Indexes |
|---|---|---|
| `users` V | email UNIQUE, name, role, password_hash, active, staff_id NULL, guardian_id NULL | email |
| `sessions`, `preferences`, `idempotency`, `audit_log`, `schema_migrations`, `counters` | as COMMON 1.3, 1.5, 1.8, 1.9, 1.14 | as COMMON |
| `staff` V | number UNIQUE (`E-0042`), first_name, last_name, kind (teacher, office), department_id NULL, email, phone, active, max_weekly_lessons | (last_name, first_name, id), department_id |
| `students` V | number UNIQUE (`S-20417`), first_name, last_name, sort_name, date_of_birth, year_level 8-13, group_id NULL FK, status (active, leave, graduated, withdrawn; S29 adds admitted), enrolled_on, left_on NULL, email, phone, address, postal_code, city, notes, medical_note, billing_currency | (sort_name, id), (year_level, group_id), status, number |
| `guardians` V | first_name, last_name, sort_name, email, phone, address, postal_code, city, language (en, nb) | (sort_name, id), email |
| `student_guardians` | student_id FK, guardian_id FK, relation (mother, father, guardian, other), is_primary, is_billing, receives_messages, portal_access; PK (student_id, guardian_id) | guardian_id |
| `groups` V | name (`10B`), year_level, homeroom_teacher_id FK staff, room_id | year_level |
| `school_settings` V | one row: name, zone (`Europe/Oslo`), grade_scale_id NULL, portal_shows_running_average, register_lock_days (7), absence_limit_bp (1000), absence_warn_bp (700), absence_limit_from_year (11) | |
| `saved_views` | user_id, list, json (of `SavedViews.encode`); PK (user_id, list) | |

Academic structure (S1)

| Table | Key columns | Indexes |
|---|---|---|
| `academic_years` | name (`2026/27`), starts_on, ends_on | starts_on |
| `terms` V | academic_year_id, name (`Term 1 2026/27`), starts_on, ends_on, status (planned, open, grading, closed) | starts_on |
| `departments` | name | |
| `periods` | number 1-7, starts_min, ends_min (minutes from midnight, school time) | number |
| `courses` V | code UNIQUE (`MAT10`), title, department_id, year_level, kind (core, elective), credits, weekly_lessons (4), double_lesson (0/1), requires_room_type NULL, description, active | code, department_id, year_level |
| `course_prerequisites` | course_id, requires_course_id, min_mark, allow_concurrent; PK (course_id, requires_course_id) | requires_course_id |
| `rooms` V | code UNIQUE (`B204`), building, floor, capacity, type (classroom, lab, gym, music, art, hall), active | building |
| `sections` V | course_id, term_id, name (`Mathematics 10-2`), block (A-G), group_id NULL (set on core sections: the homeroom group that takes it together), capacity, room_id (default room), status (planned, open, closed, cancelled), grade_status (open, submitted, returned, approved), grade_note, enrolled_count, waitlist_count | (term_id, course_id), (term_id, block), (term_id, grade_status) |
| `section_teachers` | section_id, staff_id, role (primary, assistant); PK (section_id, staff_id) | staff_id |

Enrolment (S6)

| Table | Key columns | Indexes |
|---|---|---|
| `enrollments` V | section_id, student_id, status (enrolled, waitlisted, dropped, completed), waitlist_position NULL, enrolled_at, dropped_at NULL, override_reason NULL, final_percent_bp NULL, final_mark NULL (`6`..`1` or `IV`), final_override_reason NULL, final_comment; UNIQUE (section_id, student_id) | (student_id, status), (section_id, status, waitlist_position) |
| `enrollment_events` | enrollment_id, at, kind (enrolled, waitlisted, promoted, skipped, dropped, moved, override, withdrawn), actor_id, note | enrollment_id |

Timetable (S8)

| Table | Key columns | Indexes |
|---|---|---|
| `meetings` V | section_id, weekday 1-5, period_id (first period), length 1-2, room_id, effective_from, effective_to NULL | (weekday, period_id, room_id), section_id |
| `lessons` V | meeting_id NULL, section_id, date, period_id, length, room_id, teacher_id, status (scheduled, cancelled, substituted, moved), cancel_reason, calendar_event_id NULL (set when a no-school day cancelled it), substitute_id NULL, note, register_status (none, taken), taken_by NULL, taken_at NULL, reminded_at NULL, present_count, absent_count, late_count, excused_count; UNIQUE (meeting_id, date) | (date, period_id), (section_id, date), (teacher_id, date), (substitute_id, date), (room_id, date), (date, register_status) |
| `calendar_events` V | title, kind (holiday, exam, event, parents, deadline), from_date, to_date, starts_min NULL, ends_min NULL, no_school (0/1), audience (all, staff), description | (from_date) |

A "lesson" is one dated occurrence of a meeting; the word `sessions` is taken by sign-in.
A lesson of length 2 occupies `period_id` and the period after it; every clash query
compares period ranges, never `period_id` equality.

Attendance (S12, S13)

| Table | Key columns | Indexes |
|---|---|---|
| `attendance_marks` V | lesson_id, student_id, date (copied from the lesson), status (present, absent, late, excused, activity), minutes_late NULL, note, excused_by_notice_id NULL, batch_id NULL; UNIQUE (lesson_id, student_id) | (date, id), (student_id, date), partial (date, student_id) WHERE status <> 'present' |
| `student_days` | student_id, date, marks, absent, late, excused; PK (student_id, date) | (date) |
| `absence_notices` V (S13) | student_id, from_date, to_date, reason (illness, appointment, family, other), text, source (office, guardian), reported_by (free text: who called), guardian_id NULL, recorded_by FK users, recorded_at | (student_id, from_date), from_date |

`absent` is undocumented absence; `excused` is documented absence (a notice or an office
decision); `activity` is a school activity and counts as present in every rate.
The three secondary indexes of `attendance_marks` are created by `seed_attendance.go`
after its bulk insert and by the migration with `CREATE INDEX IF NOT EXISTS` (the same
three statements in one Go constant), so a seeded and an empty database end the same.

Gradebook and report cards (S15, S19)

| Table | Key columns | Indexes |
|---|---|---|
| `grade_scales`, `grade_bands` | scale: name, pass_mark; band: scale_id, mark (`6` ... `1`), min_bp | scale_id |
| `grade_categories` V | section_id, name, weight (whole percent), drop_lowest, position | section_id |
| `assessments` V | section_id, category_id, title, max_points_x10 (10..2000), due_on, counts (0/1), published (0/1), position | (section_id, position) |
| `scores` V | assessment_id, student_id, points_x10 NULL, flag (none, missing, excused, late), comment; UNIQUE (assessment_id, student_id) | (student_id), (assessment_id) |
| `report_cards` V | student_id, term_id, status (draft, published), issued_on, signatory, published_at NULL, homeroom_comment, lessons_total, absent_days, absent_lessons, excused_lessons, late_lessons; UNIQUE (student_id, term_id) (S34 replaces it by a unique index WHERE superseded_by IS NULL and adds superseded_by NULL, corrected_on NULL, reissue_reason) | (term_id, status) |
| `report_card_lines` | report_card_id, course_code, course_title, teacher_name, percent_bp NULL, mark, credits, comment, position | report_card_id |

Start pages (S21): `notifications` (user_id, at, kind, title, body, link, read_at NULL,
dismissed_at NULL; index (user_id, at)).

Extensions

| Table (slice) | Key columns | Indexes |
|---|---|---|
| `messages` V (S25) | subject, body (Markdown), subject_nb, body_nb (optional second language), sender_id, status (draft, sent), audience (JSON `[{"kind":"year","id":10},{"kind":"group","id":14},{"kind":"section","id":88},{"kind":"school"}]`), sent_at NULL, recipient_count, read_count | (status, sent_at), sender_id |
| `message_recipients` (S25) | message_id, guardian_id, student_id, read_at NULL; PK (message_id, guardian_id) | (guardian_id, read_at) |
| `followups` V (S26) | student_id, section_id NULL, opened_on, reason (chronic, unexplained, limitWarning, limitExceeded), status (open, contacted, resolved), note, assigned_to NULL FK staff (default the homeroom teacher); UNIQUE (student_id, section_id, reason) WHERE status <> 'resolved' | (status, opened_on), assigned_to |
| `student_notes` (S26) | student_id, at, author_id, category (academic, pastoral, behaviour, contact), body, restricted (0/1) | (student_id, at) |
| `staff_absences` V (S27) | staff_id, from_date, to_date, reason, recorded_by | (from_date), staff_id |
| `intakes` (S28) | academic_year_id, year_level, places; PK (academic_year_id, year_level) | |
| `applications` V (S28) | number (`A-2027-0113`), intake_year_id, year_level, first_name, last_name, date_of_birth NULL, current_school, stage (inquiry, applied, reviewing, interview, waitlisted, offered, accepted, enrolled, declined, withdrawn), position, guardian_name, guardian_email, guardian_phone, interview_at NULL, score NULL (0-100), offer_expires_on NULL, decision_note, source (web, referral, fair, sibling), sibling_of NULL FK students, student_id NULL | (intake_year_id, year_level, stage, position), (last_name, id) |
| `application_events` (S28) | application_id, at, actor_id, from_stage, to_stage, note | application_id |
| `application_documents` (S29) | application_id, kind (form, birthCertificate, schoolReport, reference, photo), received_on NULL; PK (application_id, kind) | |
| `fee_items` V (S30) | code, name, kind (tuition, activity, deposit, materials), year_level NULL, amount_minor, currency, per (term, year, once), active; one row per currency (NOK and EUR) for every tuition, activity and deposit item | (kind, currency) |
| `invoices` V (S30) | number NULL until issued (`INV-2026-00412`), kid NULL, student_id, guardian_id (payer), term_id NULL, kind (tuition, deposit, other, credit), credits_invoice_id NULL, status (draft, issued, partly_paid, paid, credited, void), issued_on NULL, due_on NULL, currency, total_minor, paid_minor, credited_minor, reminder_level, last_reminded_on NULL, note; UNIQUE (student_id, term_id) WHERE kind = 'tuition' AND status <> 'void' | (status, due_on), student_id, guardian_id, number |
| `invoice_lines` (S30) | invoice_id, position, fee_item_id NULL, description, quantity, unit_minor, amount_minor (may be negative) | invoice_id |
| `payments` V (S30) | invoice_id, received_on, amount_minor, currency, method (bank, card, cash), reference, recorded_by, reversed_at NULL | (received_on, id), invoice_id |
| `excuse_batches` (S34) | at, actor_id, reason, count, reverted_at NULL; `attendance_marks.batch_id` points here and `attendance_marks.status_before` (added by S34) holds the old status | |

### 3.2 Invariants and state machines

- Enrolment. `enrolled` rows of a section never exceed `capacity`. `waitlist_position` is
  1..n without gaps per section. `sections.enrolled_count` and `waitlist_count` equal the
  counted rows (same transaction). Transitions: (none) -> enrolled | waitlisted;
  waitlisted -> enrolled (promotion) | dropped; enrolled -> dropped | completed (term
  close). A dropped row can be re-enrolled (same row, new event). Adds, moves and waiting
  list changes only in a term that is `planned` or `open`; drops also while `grading`;
  nothing in a `closed` term (409 `termClosed`).
- Lesson. scheduled -> cancelled | substituted | moved; cancelled -> scheduled. A cancelled
  lesson has no register. A register can be taken when the lesson's date is today or
  earlier (409 `lessonNotStarted` otherwise). After `register_lock_days` only
  `attendance.amend` may change it (409 `registerLocked`). A lesson with a register cannot
  be moved or cancelled (409 `clash` kind `registerTaken`). Lessons are never deleted
  except future lessons of a meeting that a series change ends (5.2).
- No-school day. Marking a day cancels its lessons (`status = cancelled`,
  `calendar_event_id` set); refused with 409 `registersTaken` and the count when a lesson
  of the day has a register; removing the mark sets exactly those lessons back to
  `scheduled`.
- Attendance counters. For every lesson with a register the four counters equal the marks;
  for every student and date `student_days` equals the marks. Every write to marks
  (register, notice, bulk excuse, revert) recomputes both in its transaction; a Go test
  recomputes them from the marks.
- Gradebook. Category weights of a section sum to 100 before any score can be saved.
  `0 <= points_x10 <= max_points_x10 <= 2000`; at most 50 assessments per category. A score
  with flag `missing` or `excused` has `points_x10 NULL`.
- Section grades. `grade_status`: open -> submitted (a teacher of the section; every
  enrolled student has a final mark) -> approved (`grades.approve`) or returned (with a
  note) -> submitted. While submitted or approved, scores, assessments, categories and
  final marks are read-only (409 `gradesSubmitted`). Only in a term that is `grading`. Approve
  refuses a section with a missing mark (409 `marksMissing`).
- Term. planned -> open -> grading -> closed, each step by hand through
  `POST /api/terms/{id}/status` (planned -> open -> grading) or the close route; nothing
  changes a term's status by itself. Grading cannot start before the term does (409
  `termNotStarted`), and the page asks first. Close needs every section of the term `approved`
  with a mark for every student (409 `sectionsNotApproved` with the list); it may happen before the
  last day, with a warning that counts the lessons without a register, and those registers stay
  open to be taken; it sets enrolments to `completed`, keeps
  `final_percent_bp` and `final_mark`, and generates draft report cards. A closed term
  never changes; a published card is corrected only by reissue (S34).
- Report card. draft -> published. Its lines are copies, not joins, so a later name change
  does not alter it.
- Invoice (ext). draft -> issued; then the status is derived after every payment, reversal
  and credit note from `open = total_minor - credited_minor`: `credited_minor = total_minor`
  and `paid_minor = 0` -> credited; `paid_minor = 0` -> issued; `paid_minor < open` ->
  partly_paid; `paid_minor >= open` -> paid. An invoice issued with total 0 is `paid` at
  once. draft | issued -> void (only with no payment and no credit). A payment larger than
  `open - paid_minor` is 422. Lines change only in draft; the currency never changes after
  creation. "Overdue" is derived: issued or partly_paid and `due_on < today`.
- Application (ext). inquiry -> applied -> reviewing -> interview -> offered -> accepted ->
  enrolled; reviewing | interview -> waitlisted -> offered; any stage before enrolled ->
  declined | withdrawn; declined -> reviewing with `admissions.decide`. Any other jump is
  409 `invalidTransition` naming both stages. Offered + accepted + enrolled of a year
  level never exceed the intake's `places` (409 `noPlaces`). Interview holds at most 12
  per year level (409 `columnFull`).
- Message (ext). draft -> sent. A sent message and its recipient list never change,
  except `read_at`.

### 3.3 Number, money and time rules

- Points are tenths (`points_x10`), percentages are basis points (`_bp`), weights are whole
  percent. No float in the grade arithmetic, in Go or in Elm (5.3). Absence shares are
  basis points too: `absent * 10000 / held`, integer division.
- Money (ext): NOK by default; `students.billing_currency` is EUR for about 4 % of
  families. An invoice has one currency; totals are shown per currency (`Money.totals`),
  never added. Discounts are computed on the server in integer minor units, rounded half
  away from zero. Sibling discount: the children of one billing guardian billed in the
  same run are ordered by date of birth, then id; the eldest pays full, each further
  child gets 10 % of the tuition line as its own negative line.
- Time: the school has one zone, `Europe/Oslo`. The server imports `time/tzdata`, computes
  the zone's offset changes for today minus 2 years to plus 2 years and returns them in
  `GET /api/session` as `zone: { name, eras: [{ startMs, offsetMinutes }] }` together with
  `nowMs` (the server's clock, 6.3). The client builds `Time.customZone` for
  `Settings.withZone`, keeps `clockOffset = nowMs - browser now`, and gives
  `Settings.withNow` the browser time plus that offset, at start and every minute. So
  "today", the `TimeGrid` now line and `Calendar.setToday` follow the server's clock, and
  everyone sees school time wherever the browser is.
- Lessons are wall-clock: `date` + period. The client turns them into `Time.Posix` with
  the school zone in one module only (`src/Timetable.elm`). "Today" on the server is
  `c.now()` in the school zone.
- Moments in JSON are Unix milliseconds; dates are `YYYY-MM-DD`.
- Student sort order is `sort_name` (lower-case "last first", with `æøå` kept so SQLite's
  binary order puts them after z, as Norwegian does).

### 3.4 Seed

`seedDemo(store, today, size)` as COMMON 1.4, PCG(20260101, 7); `today` is the date of
the server's clock. Files: `seed.go` (driver, names, helpers, fixtures list),
`seed_people.go`, `seed_academic.go`, then one file per slice that adds tables
(`seed_enrolment.go`, `seed_timetable.go`, `seed_attendance.go`, `seed_grades.go`,
`seed_reportcards.go`, later `seed_messages.go`, `seed_admissions.go`, `seed_fees.go`).

Bell schedule (the `periods` rows; every lane uses exactly these):

| P1 | P2 | P3 | P4 | P5 | P6 | P7 |
|---|---|---|---|---|---|---|
| 08:15-09:00 | 09:00-09:45 | 10:00-10:45 | 10:45-11:30 | 12:00-12:45 | 12:45-13:30 | 13:45-14:30 |

All edges are on quarter hours (`TimeGrid` uses `hours { from = 8, to = 15 }`,
`slotMinutes 15`). A double lesson is allowed only on P1+P2, P3+P4 and P5+P6.

Block grid. Seven blocks A-G, four periods a week each (28 of the 35 weekly slots; P7
and Friday afternoon are free), the same in every term:

| | Mon | Tue | Wed | Thu | Fri |
|---|---|---|---|---|---|
| P1 | A | D | G | E | D |
| P2 | A | D | G | F | E |
| P3 | B | E | A | G | F |
| P4 | B | E | B | A | G |
| P5 | C | F | C | B | |
| P6 | C | F | D | C | |

A section has four single meetings in its block's slots; a section of a course with
`double_lesson = 1` (labs, art, PE: about 20 % of courses) has three meetings, the block's
adjacent pair as one meeting of length 2.

Who takes what, without clashes by construction:

- Each year level has 4 core courses and 8 electives (84 courses in all: 72 offered each
  term, 12 not offered this term). Core course number `c` (0-3, catalogue order) of
  homeroom group number `g` (0-5: A-F) is one section in block number `(g + 2c) mod 7`
  with exactly that group as its students, `group_id` set, in the group's home room,
  named `<title> <year>-<g+1>` (Mathematics 10-2 is group 10B, block B).
- So group `g` has blocks `g+1`, `g+3`, `g+5` (mod 7) left. Each elective has two sections
  in different blocks (16 elective sections per year, spread evenly over A-G, capacity
  24-28). A student takes 2 electives (15 % take 3) in sections whose block they have
  left, least filled first. So a student has 6 sections and one free block, or 7 and none.
- A teacher has at most one section per block: 44 full-time teachers with 4-6 sections
  (`max_weekly_lessons` 24), 12 part-time with 2-3 (`max_weekly_lessons` 8-14). Rooms are
  handed out per block without reuse; lab, gym, art and music courses get such a room.
- Then the seed plants, in the current term: one room double-booked, one teacher
  double-booked, one section in a room smaller than its enrolment, and three part-time
  teachers over their `max_weekly_lessons`. `TestSeedTimetableHasOnlyThePlantedClashes`
  asserts exactly these.

Calendar relative to `today`: `yearStart` = the Monday on or before `today - 18 weeks`.
Term 1 runs from `yearStart` for 20 weeks less 3 days (a Friday) and has status
`grading` (the office opened grading two weeks before the end; lessons continue).
Term 2 starts on the Monday 21 weeks after `yearStart`, runs 20 weeks and is `open`:
its sections, meetings, lessons and enrolments exist, and this is where enrolment work
happens. The year before is the same shifted 52 weeks, both terms `closed`. Names come
from the dates. With today = Mon 14 Dec 2026: Term 1 is 10 Aug - 25 Dec 2026, Term 2
4 Jan - 21 May 2027. No-school days (`calendar_events` with `no_school = 1`, seeded in
S8): week 9 of each term, and 24-26 Dec, 31 Dec, 1 Jan, 1 May, 17 May when a term covers
them; a day that would fall on `today` or on one of the two school days before it is left
out. Lessons are generated for both terms of this year, skipping no-school days; none for
last year. README: "delete `data/campus.sqlite` to reseed around today".

Seeded `grade_status` in Term 1: 55 % approved, 25 % submitted, 5 % returned with a note,
15 % open. All Term 2 sections and all of last year's are `open` and `approved`.

Demo fixtures. Seeded by name after the general fill, by the slice that owns the table;
`fixtures.go` lists their ids so the ticker (6.3) never touches them;
`TestDemoFixturesExist` checks each at the small and the full seed. The numbers in the
table are the full seed's; at the small seed a section holds 6 students (a full section
is 6 of 6), so tests read such numbers from the API and never write 24, 30 or 14.

| # | Fixture | Slice |
|---|---|---|
| F1 | Ingrid Solberg is homeroom teacher of 10B and teaches Mathematics 10-2 (block B, room B204), Physics 11-1 (block C), Science 9-2 with Jonas Berg as assistant, and two more sections | S1 |
| F2 | Exactly 14 students of Mathematics 10-2 (small seed: 2) are in Spanish 10-1 (block C); room B204 is free in block C; room B205, the next room in building B's order, is a free classroom in block B with capacity 30 | S6, S8 |
| F3 | Term 2: Chemistry 11-1 has 24 of 24 and 3 waiting; the first, Jonas Lie, has that block free in Term 2; the second has a clash there | S6 |
| F4 | Term 2: Drama 9-1 has exactly one free place; Nora Vik and Elias Moe (Year 9) have its block free and are not in it | S6 |
| F5 | Term 2: Selma Aas (Year 11) has a free block that holds Mathematics R 11-1 (places left), whose prerequisite MAT10 with mark 4 she misses (mark 3 last year) | S6 |
| F6 | On the clock day Mathematics 10-2 has lessons whose registers are never taken by the seed; one 10B student who is not among the first three in name order has an absence notice covering today; a lesson of Ingrid's at least 8 days old has a register | S12, S13 |
| F7 | Yusuf Farah (`S-20006`, 11B, guardian Omar Farah) is in Physics 11-1 with undocumented absence of 12.5 % there and 8 % in English 11-2 (small seed: over and under the limit, whatever the exact share); Emma Haugen (10A) is absent undocumented in P1 of the clock day | S12 |
| F8 | Mathematics 10-2 has assessment "Test 4" (category Tests, 60 points, not published) with no score; every other assessment of the section is scored | S15 |
| F9 | Term 1 grade status: Mathematics 10-2 `open`; Physics 11-1 `returned` with the note "Two students have no mark for the lab report"; English 9-2 (another teacher) `submitted` | S15 |
| F10 | Emma and Magnus Haugen have published report cards for last year's Term 2 | S19 |
| F11 (ext) | Aksel Brenna is in Accepted for Year 8 of intake 2027/28; Interview for Year 8 holds exactly 12 | S28 |
| F12 (ext) | Kari Haugen has one open invoice and one unread message; Omar Farah is billed in EUR | S30, S25 |

Rows (core tables; extension tables below):

| Table | full | small | How it stays realistic |
|---|---|---|---|
| students | 1 080 (+ 180 graduated, 25 withdrawn) | 48 (Years 9-12, groups A and B of 6) | 60 % Norwegian names, 40 % international; 9 % have a medical note; Year 8 has no history |
| guardians / links | 1 720 / 1 990 | 70 / 85 | 1-2 per student; 14 % of families have two or three children |
| staff | 70 (56 teachers) | 14 | departments sized by course count |
| rooms | 58 | 10 | 36 home rooms, labs, gym, music, art, two halls |
| courses / prerequisites | 84 / 30 | 28 / 4 | chains such as MAT10 -> MAT11R -> MAT12R |
| sections | 960 (240 a term, 4 terms) | 132 (44 a term; Term 1, Term 2, last Term 2) | 6 % of elective sections full with a waiting list |
| enrollments | about 27 200 | at most 580 | 6.15 per student and term; 2 % dropped; 110 waitlisted; small: last year only for 16 named students |
| meetings | about 1 820 | about 335 | both terms of this year |
| lessons | about 33 500 | at most 600 (Term 1 from 10 days before today; no Term 2 lessons) | 1.5 % cancelled, 2 % substituted |
| **attendance_marks** | **about 410 000** | at most 450: the last 8 school days of Yusuf Farah's six sections and of Ingrid's five | 93.5 % present, 3 % absent, 2 % late, 1.5 % excused; worse on Mondays, Fridays and first periods; 4 % of students chronic; flu weeks; 2 % of past registers missing |
| student_days | about 90 000 | about 300 | derived |
| assessments / scores | 1 900 / 53 000 | 48 / 290 (eight sections) | Term 1; per section 3-4 categories, 6-10 assessments; scores normal around a per-student ability, 2 % missing, 1 % excused |
| report_cards / lines | 2 160 / 13 300 | 16 / 80 | (900 + 180) students x 2 closed terms, published |
| calendar_events | 60 | 12 | holidays, exam weeks, parents' evenings |
| audit_log | 6 000 | 200 | spread over the 24 months |

Extension tables at the full seed: messages 260 / recipients 38 000; followups 120;
student_notes 900; staff_absences 40; applications 420 / events 1 500 / documents 1 600;
invoices 3 300 / lines 8 900 / payments 2 700 (three terms billed; 88 % paid, 7 % partly,
5 % overdue). Each is at most 300 rows at the small seed.

About 560 000 rows in the core, seven tables over 5 000. Budget: full seed 15 s, database
80 MB (COMMON 2.2). Marks are written with multi-row inserts (500 rows a statement) inside
the one transaction, their secondary indexes created afterwards. If the orchestrator
measures more than 15 s, the knob is `fullSeed.historyWeeks` (default: the whole term so
far): lessons and marks older than the window are not generated at all, and the term
reports then start at that week. The student count is not a knob.

Edge cases (COMMON 1.4), each named in the README: `S-20001` with a 120-character name;
`S-20002` "Bjørn Ærøy-Sæther"; `S-20003` "Aoife O'Connor"; `S-20004` with every optional
field empty and no guardian; `S-20005` whose note starts with `=SUM(`; a score of 0 points
(the zero amount until fees exist; then also an invoice of 0.00 NOK, a full scholarship,
which is `paid`); a register outstanding from the school day before today (overdue today;
with fees also an invoice due yesterday); the deactivated teacher Signe Vik; a student on
leave; a course with no section this term; a section with no meeting. The record with
200+ child rows exists only at the full seed (any student has about 400 marks): 200 rows
under one record do not fit beside the 600-row cap of the small seed, so the small seed's
largest child set is Yusuf Farah's 36 marks. This is the one deviation from COMMON 1.4.

## 4. Screens

30 routed screens in the core and 9 in the extensions (create and edit routes are counted
with their form). Path routes. Every screen follows COMMON 2.4 for its states; the
paragraphs name only what is specific. "List states" means: skeleton rows while loading,
the empty state named in the paragraph, failure with retry and old rows kept (`ServerList`
draws them). Forbidden is always the No access page of section 2. "Built" is the slice
that makes the screen; "+" a slice that adds to it.

| # | Route | Name | Klar modules | Built |
|---|---|---|---|---|
| 1 | `/sign-in` | Sign in | Overlay, Settings, Card, Form.Layout, Form.Submission, TextInput, PasswordInput, Alert, ListItem | S2 |
| 2 | `/` | Start: office dashboard / My day | Layout, Stat, Chart, Card, ListItem, Alert, Badge, Link | S2 + S12, S21 |
| 3 | `/students` | Students | ServerList, FilterBar, SavedViews, Table, PageHeader, Menu, ConfirmDialog, Toast | S2 + S4, S13 |
| 4 | `/students/:id` | Student | PageHeader, Tabs, RemoteView, DescriptionList, Table, Calendar, TimeGrid, AuditLog, Diff, Avatar, Badge, Popover | S2 + S4, S7, S9, S13, S15 |
| 5 | `/students/new`, `/students/:id/edit` | Student form | Form, Form.Spec, Form.Layout, Form.Submission, MaskedInput, Select, LeaveGuard, ConflictResolver | S3 |
| 6 | `/guardians`, `/guardians/:id` | Guardians | ServerList, PageHeader, DescriptionList, Table, Drawer, Form | S4 |
| 7 | `/staff`, `/staff/:id` | Staff | ServerList, Tabs, DescriptionList, Progress, TimeGrid, Drawer, Form | S5 + S9 |
| 8 | `/courses`, `/courses/:id`, `/courses/new`, `/courses/:id/edit` | Course catalogue | ServerList, Form (rows), Select (serverSearch), Tag, Table | S5 |
| 9 | `/rooms` | Rooms | Table (client, groupBy), Drawer, Form, Badge | S5 |
| 10 | `/sections`, `/sections/:id` | Sections | ServerList, Select, Progress, PageHeader, Tabs, Table, StateMachine, Sortable, Timeline | S6 + S7 |
| 11 | `/sections/:id/roster` | Roster editor | Transfer, Select, Alert, Table, Modal, LeaveGuard | S7 |
| 12 | `/timetable` | Timetable | TimeGrid, SegmentedControl, Select, Calendar, Toolbar, Modal, Radio, DatePicker, Drawer, Alert | S8 + S9, S10, S11 |
| 13 | `/timetable/clashes` | Clash report | Table (groupBy), Tabs, Badge, Progress, EmptyState, Link | S9 |
| 14 | `/attendance` | Registers of the day | Calendar, Table, Stat, Progress, Switch | S12 + S21 |
| 15 | `/attendance/lessons/:id` | Register | DataGrid, Toolbar, Kbd, Alert, Toast, Popover, Shortcut, LeaveGuard | S12 |
| 16 | `/attendance/notices` | Absence notices | ServerList, Drawer, Form, Select (serverSearch), DateRangePicker, Alert | S13 |
| 17 | `/attendance/log` | Absence log | ServerList (410 000 rows), FilterBar, DateRangePicker, ConfirmDialog, Table bulk actions | S14 |
| 18 | `/reports/attendance` | Attendance report | DateRangePicker, Chart (line, bar, heatmap), Table, Stat, Link (download) | S14 |
| 19 | `/gradebook` | Gradebooks | Table (client), Progress, Badge, Select | S15 |
| 20 | `/gradebook/:sectionId/setup` | Categories and assessments | Form (rows), NumberInput, Progress, Alert, ConfirmDialog | S15 |
| 21 | `/gradebook/:sectionId` | Gradebook (Scores, Final grades) | DataGrid, Toolbar, Tabs, SegmentedControl, Splitter, Radio, TextArea, StateMachine, ConflictResolver, Stat | S16 + S17 |
| 22 | `/grades/approvals` | Approvals | WorkQueue, Chart (bar), Table, TextArea, Button, Alert | S18 |
| 23 | `/terms/:id/close` | Close term | Form (steps), Stepper via `Form.stepper`, Table, Alert | S18 |
| 24 | `/report-cards`, `/report-cards/:id` | Report cards | Table (groupBy), Progress, Select, DescriptionList, InlineEdit, ConfirmDialog | S19 |
| 25 | `/print/report-card/:id` | Printed report card | Text, DescriptionList, Table, Button (no shell) | S19 |
| 26 | `/reports/grades` | Grades report | Select, Chart (bar), Table, Stat, Link (download) | S19 |
| 27 | `/portal`, `/portal/children/:id`, `/portal/absence` | Guardian portal | CardList, Tabs, Table, TimeGrid (readOnly), Calendar, Form, ListItem, Badge | S2 (landing), S20 |
| 28 | `/admin/users`, `/admin/roles` | Users and roles | ServerList, Modal, Form, PasswordInput, PermissionMatrix, ConfirmDialog | S22 |
| 29 | `/audit` | Audit log | ServerList, FilterBar, Drawer, AuditLog, Diff | S22 |
| 30 | `/admin/school` | School settings | Accordion, Form, NumberInput, StateMachine, Switch, Table | S22 |
| + | `/settings`, `/search`, not found, no access | Common | SegmentedControl, Select, Switch, SearchInput, Search, StatusPage | S2, S5 |
| 31 | `/messages`, `/messages/new`, `/messages/:id`, `/portal/messages` (ext) | Messages | ServerList, MarkdownEditor, Markdown, TreeSelect, Picking, Progress, Table, ConfirmDialog | S25 |
| 32 | `/attendance/follow-up` (ext) | Absence follow-up | WorkQueue, Chart (sparkline), Timeline, TextArea, SplitButton, Drawer | S26 |
| 33 | `/cover` (ext) | Cover | Calendar, Table, Select, Drawer, Form, DateRangePicker, Badge | S27 |
| 34 | `/admissions`, `/admissions/new`, `/admissions/:id/edit` (ext) | Admissions board | Kanban, Drawer, ContextMenu, Form, Timeline, Stat, Select, DateTimePicker, Autocomplete | S28 |
| 35 | `/admissions/ranking` (ext) | Admissions ranking | Table (client), Badge, ConfirmDialog, SegmentedControl | S29 |
| 36 | `/fees/invoices`, `/fees/invoices/:id`, `/fees/invoices/new`, `/fees/payments` (ext) | Invoices and payments | ServerList, Money, MoneyInput, Form (rows), Modal, StateMachine, Stat | S30 |
| 37 | `/fees/billing-run`, `/reports/fees`, `/print/invoice/:id`, `/print/statement/:guardianId` (ext) | Billing run, fee report, fee documents | Stepper, Table, Stat, Chart (stacked bar), Money, Text | S31 |
| 38 | `/calendar` (ext) | Term calendar | TimeGrid (month), Calendar, Modal, Form, ConfirmDialog | S32 |
| 39 | `/admissions/import` (ext) | Import applicants | FileDrop, DataGrid, Stepper, Alert | S33 |

1. **Sign in.** As COMMON; demo users as a list of buttons that fill the form. A guardian
   lands on `/portal`, staff on `/`.
2. **Start.** From S2: three `Stat` tiles from S1 data (students enrolled, sections this
   term, sections full), each on its own endpoint with its own retry, and for a teacher
   the list of their sections. Later slices add their own tile in their own slice. Final
   form (S21), chosen by permission. Registrar: registers missing now, unexplained
   absences today, sections waiting for approval, lessons without cover (when S27 is
   built), waiting-list places freed this week; charts: attendance rate per day for 8
   weeks (`Chart.lineRemote` with `dates`), absences by year level (`barRemote`,
   `onSelect` opens the absence log filtered), grade status of the term's sections
   (`donutRemote`). Administrator: the same plus users and audit counts. Bursar (S30):
   receivable per currency, overdue over 30 days, collected this month against last
   (`Stat.moneyChange`), drafts not issued. Every tile has `Stat.onClick` to the filtered
   list. The tiles are what waits for the person (counts with links); there is no feed of
   latest changes and no separate list. Teacher "My day": the lessons of today in order, own and covered, with room,
   register state and a "Take register" link; on a day without lessons the latest school
   day's lessons with "Register outstanding" where it is; "To grade" (assessments past
   due with ungraded scores); returned sections; and for a homeroom teacher a "My
   homeroom" card: absent today, students near the absence limit. A domain user checks
   that "registers missing" counts lessons whose period has started, not the whole day.
3. **Students.** `ServerList`, default sort name. Columns: number, name, year, group,
   status (S2); primary guardian (S4, empty in a limited row); attendance % of the last
   30 days (S13); balance (S30, with `fees.read`). Filters: year level, group, status;
   "chronic absence" (S13); "has open balance" (S30). Saved views stored per user
   (seeded: "Year 10", "On leave"; "Chronic absence" from S13; "Admitted for 2027/28"
   from S29). Bulk (S4): change group, set leave / active, export; every bulk action on
   "all matching" first asks the server for the count and shows it with the filter in
   words (`Rule.describe`). Empty after a filter: "No students match" with Clear filters;
   with no students at all: "Add the first student". Both CSV exports.
4. **Student.** `PageHeader` with the stable title "Student" and the name as subtitle,
   badges for status and year, the medical marker, actions Edit, Withdraw (S7), Print
   transcript (S34). Tabs as routes (`?tab=`), each its own `Remote`: Overview
   (`DescriptionList`, guardians; S9 adds this week's timetable in a read-only
   `TimeGrid.workWeek`), Enrolment (S7: current and past sections, waiting lists, Drop,
   Change section), Grades (S15: percent and mark per section, a row expands to the
   scores; past terms), Attendance (S13: `Calendar` with three months and a dot per day
   with an absence, this month and the two before it; below it a table for the chosen week, one row per school day and one
   column per period with a status `Badge` and the course as title, so a missed first
   period looks different from a whole day away; counts per status; undocumented absence
   per course with the limit), History (S4: `AuditLog` with diffs); extensions add Notes
   (S26), Messages (S25), Fees (S30). A limited view shows Overview without contact data
   and no other tab than Enrolment.
5. **Student form.** Sections: identity, school (year, group, status, dates), contact
   (`MaskedInput.norwegianPostalCode`), notes and medical note, and guardians as
   `Spec.rows` (pick an existing guardian by server search or add one inline; relation,
   primary, billing, messages, portal). Client rules: date of birth gives an age of 11-21
   on the enrolment date; exactly one primary and one billing guardian when any is given.
   Server rules: unique student number; a guardian email already used by another guardian
   lands on that row's field (`guardians.1.email`). 409 opens `ConflictResolver`.
   `LeaveGuard` on a dirty draft; Ctrl+S saves.
6. **Guardians.** List with children count; detail with children and (extensions)
   invoices and messages received; edit in a `Drawer`. Teachers see guardians of their
   full-view students only.
7. **Staff.** `ServerList` with filters kind, department, active. Detail: sections this
   term, load as `Progress` (weekly lessons of `max_weekly_lessons`, danger tone over
   100 %), the weekly timetable (S9: `TimeGrid.workWeek`, read-only), substitutions
   taken. Create and edit in a `Drawer` (administrator).
8. **Course catalogue.** List by department; detail with prerequisites both ways ("needs",
   "opens") and sections per term with fill; form with prerequisites as `Spec.rows`
   (course by `Select.serverSearch`, minimum mark, concurrent allowed). The server refuses
   a prerequisite cycle (422 on the row).
9. **Rooms.** Client table (58 rows) grouped by building with capacity and type; from S9
   the number of lessons this week; create and edit in a `Drawer`.
10. **Sections.** A term `Select` above the list (default: the term that holds today; a
    badge "Enrolment open" on a term that is planned or open). List with a fill bar per
    row (`Progress` in a `Table.custom` cell), waiting count, block, room, teachers, grade
    status. Detail: tabs Roster (enrolled, with the medical marker; Drop from S7), Waiting
    list (order shown; the registrar reorders with `Sortable` from S7), Meetings (weekday,
    period, room, since; from S8), History (enrolment events as a `Timeline`);
    `StateMachine` for the section status; capacity edited in a `Drawer` (raising it
    promotes).
11. **Roster editor.** `Transfer` with "Eligible students" (active students of the
    course's year level; description = group and current load) and "In the section".
    "Add group…" (a `Select` of the year's groups) moves a whole group to the right-hand
    list. A student whose prerequisite is missing is a `Select.disabledOption` with the
    reason in the description unless the user has `enrolment.override`. "Check" sends the
    difference and shows a verdict table (enrol, wait at position n, blocked: reason; an
    overridable block has a reason field for the administrator). "Apply" saves. Leaving
    with unapplied moves asks (`LeaveGuard`).
12. **Timetable.** Two views chosen with a `SegmentedControl`: "Day by room"
    (`TimeGrid.day` with the rooms of one building, at most 10 at a time, as `resources`;
    a building `Select` and a pager for the rooms) and "Week" for one teacher, one room or
    one homeroom group (`workWeek`; the group view shows the group's core sections, with
    the caption "Core lessons of 10B; electives differ per student"). A `Calendar` beside
    it chooses the date. Opening a lesson shows a `Drawer` (section, teacher, room,
    register state; from S10 the actions Move…, Change room, Substitute, Cancel).
    Gestures and series changes from S11 (5.2). Read-only for roles without
    `timetable.write` (`TimeGrid.readOnly True`). Keys: the grid's own; `t` today, `[` and
    `]` previous and next day or week. At 390 px: one day without resources and the day's
    lessons as a list below it.
13. **Clash report.** Tabs: Clashes (room, teacher, students, capacity, room type; a
    client `Table` grouped by kind, each row links to the timetable at that slot),
    Unscheduled sections, Teacher load (every teacher with a `Progress`; over
    `max_weekly_lessons` first). Empty state: "No clashes in this term's timetable."
14. **Registers of the day.** A `Calendar` chooses the day (dots: days with missing
    registers in the last 30 days). Tiles: taken, missing, attendance rate. Table of the
    day's lessons by period with teacher or substitute, room, state, counts. A teacher
    sees own and covered lessons; the office sees all, with a "missing only" switch and,
    from S21, the bulk action "Remind teachers" (a notification with a link straight to
    the register; a lesson reminded in the last 30 minutes, or whose teacher has no user
    account, is skipped, and the answer gives the number for each reason).
15. **Register.** Section 5.1.
16. **Absence notices.** `ServerList` (student, dates, reason, source: office or
    guardian, recorded by). "Record notice" opens a `Drawer` form: student by server
    search, date range (at most 30 days), reason, who reported it; before saving it shows
    the server's preview "3 marks already taken will change to excused" (5.1). The same
    drawer opens from the palette action "Record absence notice" on any screen.
17. **Absence log.** The 410 000-row list. A date range is required (default the last 14
    days, at most 92 days) and the default rule is "status is not present"; columns date,
    period, student, group, section, status, minutes, note, taken by. Filters: status,
    year level, group, section, "no notice". The one sort is date (newest first). Bulk
    action for the office: "Mark excused" with a reason, on the selection or on all
    matching (`ServerList.target`), after a `ConfirmDialog` with the server's count and
    the filter in words; over 500 rows the dialog uses `typeToConfirm`, over 5 000 the
    server refuses ("narrow the filter"). Server CSV export.
18. **Attendance report.** `DateRangePicker` (default 8 weeks); rate by week
    (`Chart.line` with `dates`), by year level (bar), a heat map weekday x period; a table
    with the same numbers; CSV. Chart and table read one endpoint answer.
19. **Gradebooks.** The teacher's sections this term (the office: all, with a teacher
    filter): students, assessments graded of total as `Progress`, class average, grade
    status. A section without categories says "Set up categories first" with the link.
    Empty for a teacher without sections: "No sections this term."
20. **Categories and assessments.** Two repeating groups in one form: categories (name,
    weight, drop lowest) with a `Progress` of the weight sum and an error until it is 100;
    assessments (title, category, max points 1-200, due date, counts, published) ordered
    with move buttons. Deleting an assessment with scores asks with
    `ConfirmDialog.typeToConfirm`.
21. **Gradebook.** Sections 5.3 (Scores) and 5.5 (Final grades).
22. **Approvals.** Section 5.5.
23. **Close term.** Section 5.5: a three-step `Form` wizard (recipe 5).
24. **Report cards.** A term `Select`; a client table grouped by year with one row per
    group: students, cards draft, cards published, and actions Publish (group or all) and,
    from S34, "Print all". The card view shows the snapshot: courses with percent, mark,
    credits and the teacher's comment, absence as days and lessons, the homeroom comment
    as `InlineEdit` while draft (the homeroom teacher or the office), and Print.
25. **Printed report card.** COMMON 1.19: school name, student, term, the course table,
    absence in days and lessons (undocumented and documented), comment, issue date,
    signatory, signature lines. Norwegian when the request is Norwegian.
26. **Grades report.** Term `Select`, department `Select`: mark distribution per course
    (bar), pass rate and share of "IV" as `Stat`, a table per section; CSV.
27. **Guardian portal.** Home: one card per child (`CardList`) with today's lessons,
    attendance this term, and what is new. Child page tabs: Timetable (read-only week),
    Grades (published assessments only; the running percent only when the school setting
    `portal_shows_running_average` is on), Attendance (the calendar and week table of
    screen 4, own child), Report cards (published; Print). "Report absence": child, today
    or a range up to 5 days ahead, reason from a list, free text; it becomes an absence
    notice with source `guardian`. Messages and Fees tabs arrive with S25 and S31. The
    portal starts in `guardians.language` until the guardian chooses otherwise. Every
    portal route passes the no-sideways-scroll check at 390 px. Empty states say what will
    appear and when ("Report cards appear here when the school publishes them at the end
    of term").
28. **Users and roles.** Users (`ServerList`; create and edit in a `Modal` with a
    `PasswordInput` for the first password, at least 12 characters; change role;
    deactivate with confirmation; one cannot deactivate oneself; the last administrator
    cannot be demoted). Roles: `PermissionMatrix`, grouped by area, read-only (roles are
    code; a caption says so).
29. **Audit log.** `ServerList` over `audit_log` with filters entity, user, action and a
    date range; a row opens a `Drawer` with the `AuditLog` entry and its `Diff`.
30. **School settings.** `Accordion`: terms (dates editable while planned; the status as
    a `StateMachine` with the allowed step), bell schedule (a read-only table of the seven
    periods: changing it would invalidate the timetable, and a caption says so), grade
    scale bands (each mark has a lower limit than the next better mark), absence rules
    (limit, warning level, from which year), portal switches. A refused value is marked on
    its field in its opened section; `LeaveGuard` asks before typed values are lost.
31. **Messages (ext).** Sent and drafts as a `ServerList` (subject, audience, sent,
    read %). Compose: subject, `MarkdownEditor` with preview, an optional Norwegian
    version, audience (`TreeSelect.multiple` over School > Year > Group and "My
    sections"; node ids are `school`, `year:10`, `group:14`, `section:88`), a live count
    from the server ("Recipients: 212 guardians; 150 Norwegian, 62 English"),
    `ConfirmDialog` before sending. Detail: the message rendered, read progress,
    recipients with read time. Portal: an inbox (`ListItem.viewRemote`); opening marks
    read; the guardian's language version is shown when there is one.
32. **Absence follow-up (ext).** `WorkQueue` of open follow-ups: `limitExceeded` and
    `limitWarning` (undocumented absence in one course over the school's limit or warning
    level, Years 11-13), `chronic` (10 % or more absent or excused over 30 days with at
    least 20 marks), `unexplained` (three undocumented absences in a row). The office sees
    all; a homeroom teacher sees the students of the group. 50 at a time with the real total and
    "Load more"; the search and the reason filter run on the server. Detail: the 30-day rate as a
    sparkline, absence per course against the limit, absences as a `Timeline`, guardian
    contacts, a note field, actions Contacted / Resolved / Record absence notice / (with
    S25) Send warning to guardians. Each action writes a `contact` note to the student's
    Notes tab; the next item is then selected.
33. **Cover (ext).** For one date (a `Calendar`): absent teachers (record an absence in a
    `Drawer`: teacher, dates, reason) and the lessons that need cover, each with the
    server's ranked list of free teachers in a `Select` (free that period, same department
    first, lowest weekly load) and "Assign". An uncovered lesson is a tile on the
    registrar's start page; the substitute gets a notification and the lesson on My day.
34. **Admissions board (ext).** Section 5.6.
35. **Admissions ranking (ext).** Section 5.6.
36. **Invoices and payments (ext).** Section 5.7.
37. **Billing run, fee report, fee documents (ext).** Section 5.7.
38. **Term calendar (ext).** `TimeGrid.month` with holidays, exam weeks and events; a
    `Calendar` with three months beside it. Create and edit in a `Modal` form (no
    repeating events). Marking a day "no school" asks with the count ("212 lessons will
    be cancelled") and follows the rule of 3.2.
39. **Import applicants (ext).** Section 5.6.

## 5. Signature features

Five in the core (5.1-5.5) and one in the extensions (5.6). Fees (5.7) is an extension
that is specified here because its rules need one place; it is not counted as a signature
feature.

### 5.1 Attendance register by keyboard

- Behaviour. The register lists the enrolled students in name order with columns Name
  (read-only, with the medical marker), Status, Minutes late, Note. Status is a choice
  whose option labels are the one-letter codes `P`, `A`, `L`, `E`, `S` (present, absent
  undocumented, late, excused, school activity), from the start and not as a fallback,
  because the grid starts an edit with the typed key and accepts text that equals a
  label. A legend above the grid explains the codes with `Kbd`. A lesson with no register
  opens with every student `P` (nothing stored yet) except students covered by an absence
  notice, who are `E` with the notice's reason as the note. The teacher changes only the
  exceptions. The demo sequence, also J1: `A`, Enter (row 1 absent; focus on row 2),
  ArrowDown (row 3), `L`, Tab (commits; focus on Minutes), `10`, Enter, Ctrl+S.
- What the grid does not do, and how the page does it:
  - Minutes cannot be read-only per cell (`Grid.readOnly` is per column). It stays
    editable; a row with minutes and a status other than `L` shows an `Alert` above the
    grid, Save is disabled, and the server answers 422 `marks.N.minutesLate` for the same.
  - Save sends every row: the page's rows with `Grid.changes` merged over them. Save is
    enabled when the register is not taken yet, or `changes` is not empty, or the page's
    own `dirty` flag is set, and `Grid.canSave` holds.
  - "All present" cannot write cells: it replaces the page's rows with all-present (the
    notice rows stay `E`), calls `Grid.revertAll` and sets `dirty`. `LeaveGuard` reads
    `dirty || changes /= []`.
  - The result of a save is a `Toast` with the counts; the grid's own status line belongs
    to the grid.
- Data. `attendance_marks`, counters on `lessons`, `student_days` (3.1).
- Server rule. `PUT /api/lessons/{id}/register` takes all marks with the lesson's
  `version`. In one transaction: the per-record permission (a teacher of the section, the
  lesson's substitute, or `attendance.amend`), the date rules of 3.2, the student set
  equals the enrolled set (422 naming a missing or extra student), upsert, recompute the
  lesson's counters and each student's `student_days`, one audit row with the counts.
  A save from an older version is 409 `conflict` with `current`.
- Absence notices reach registers already taken. Recording, changing or deleting a notice
  (office, or a guardian through the portal) sets the student's `absent` marks inside the
  date range to `excused` with `excused_by_notice_id` (and back to `absent` on delete or
  when the range shrinks), recomputes counters and `student_days`, writes one audit row,
  and answers `marksChanged`. `POST /api/absence-notices/preview` (a query POST) gives
  the count before saving. A guardian's report that overlaps the child's own earlier
  notice is refused on the date field. It works past the 7-day lock because the notice routes need
  `attendance.amend` (the portal route carries that right for the guardian's own child
  and for today onwards only).
- Why feasible. `Klar.DataGrid`: `Grid.text`, `Grid.choice`, `Grid.number` (`whole`,
  `range 0 45`), `changes`, `canSave`, `accept`, `revertAll`; Enter moves down, a
  printable key starts an edit, `Mod+D` fills down: all in `ai/modules/Klar.DataGrid.md`.
- Fallback. If the grid turns out unusable for this, the register becomes a `Table` with a
  `SegmentedControl` per row and the shortcuts `p`, `a`, `l`, `e` on the focused row;
  noted in FINDINGS.md. A lane must not build its own grid.

### 5.2 Timetable with clash rules, suggestions and cover

- Behaviour. A lesson is changed in two ways that end in the same server call. The form
  path (S10): the lesson drawer's "Move…" (date, period, room as fields, with the
  server's suggestions as buttons), "Change room", "Substitute", "Cancel". The gesture
  path (S11): in "Day by room" a lesson is dragged or moved with the keyboard to another
  room column or time; in "Week" to another weekday or time; the app draws the change as
  a `pending` event and opens a `Modal` with a `Radio` ("This lesson only" / "Every week
  from") and a `DatePicker` shown for the second choice (default the lesson's date), one
  Save button. `ConfirmDialog` is not used here: it has one confirm action. On refusal
  the dialog stays open with an `Alert` that lists every clash and up to 8 suggested slots
  as buttons; choosing one runs the same move. Cancel puts the event back and the focus on
  it (`TimeGrid.focusEvent`). (Changed 25 Dec: the alert stood above the grid, outside the
  window for every slot after noon.) The dialog names the period the lesson will get, and
  Save is off for a time that is no period. Nothing is silently adjusted. Clicking an empty slot offers "Add a
  lesson" for a section chosen with `Select.serverSearch` (a new weekly meeting from that
  date, or a single extra lesson). Resizing to two periods makes a double lesson on an
  allowed pair with the second period free; any other length is refused.
- Server rule. `POST /api/timetable/check` (a query POST) and the write routes share
  `findClashes(db, move) []Clash`. A move is (section, date, first period, length, room,
  teacher). A start time is mapped to the period that contains it; a start within the 15
  minutes before a period is snapped to that period; any other time between periods is
  422 `notAPeriod`. Hard clashes (409 `clash`, body `clashes: [{ kind, message, ids }]`
  and `suggestions`): `room`, `teacher` (the teacher or substitute has another lesson),
  `students` (n enrolled students have another lesson then; the message names the other
  section and n), `noSchool`, `registerTaken`. Soft clashes, accepted only with
  `timetable.override` and a reason: `capacity` (room smaller than `enrolled_count`),
  `roomType`, `load` (the teacher over `max_weekly_lessons`).
- Suggestions. A refused check or write answers `suggestions`, and
  `GET /api/timetable/suggest?lesson=&scope=day|week` gives the same for the "Move…"
  form: up to 8 slots with no hard clash, cheapest change first. When only the room
  clashes: the requested period in another room of the same type. Otherwise: other
  periods the same day, then the same week, in the lesson's own room when it is free
  then, else another room of the type. Each carries its soft clashes. For a core section
  the free slots are mostly period 7 and Friday afternoon, which is what a school would
  use. Budget 100 ms; `TestSuggestionsHaveNoHardClash`.
- Series change (`PATCH /api/meetings/{id}` with `effectiveFrom`), in one transaction:
  the old meeting gets `effective_to = effectiveFrom - 1 day`; a new meeting is inserted
  from that date; the old meeting's lessons on or after the date that are `scheduled` and
  have no register are deleted; the others (moved, cancelled, substituted or with a
  register) are kept and returned as `kept: [{ date, reason }]`; lessons for the new
  meeting are generated to the term's end, skipping no-school days; clashes are checked
  for every generated date and the first 5 are returned (any hard clash refuses the whole
  change).
- Cover (S27). `staff_absences` gives, per date, the lessons whose teacher is absent and
  have no substitute; `GET /api/cover?date` ranks free teachers per lesson (free that
  period by `findClashes`, same department first, lowest weekly load); assigning is the
  lesson PATCH with `substituteId`.
- Why feasible. `TimeGrid` gives the finished gesture as a `Change` with `changeWhen` and
  `changeResource`; the docs say the grid never judges overlap and the server validates;
  `pending` draws the draft; the spring-back is the documented behaviour when the app
  drops the draft. Keyboard (from `website/TIMEGRID.md`, which a lane of S11 reads): Tab
  to the event layer, arrows to the event, Space grabs it, Up/Down move by one slot,
  Left/Right by one column, Enter drops, Escape cancels. Drawn cells stay under 3 000:
  28 slots x 10 rooms in the day view, 28 x 5 in the week view.
- Fallback. If a gesture cannot be read reliably in the browser test, the form path is
  the tested path and stays in any case (it is also the path on a phone).

### 5.3 Weighted gradebook in a grid

- Behaviour. Rows are students; columns are the assessments of the chosen category
  (`SegmentedControl`: All, or one category, which keeps the grid narrow), then read-only
  Average %, Mark and Flags. Type a score, Enter; paste a column from a spreadsheet;
  `Mod+D`; undo. A status line under the toolbar says "14 unsaved cells. Class average
  after save: 71.4 %". Ctrl+S saves. A side panel (`Splitter`, S17) follows the focused
  cell (`Grid.focusedCell`): the flag as a `Radio` (none, missing = counts as zero,
  excused = left out, late; missing and excused empty the cell, and a score typed in such
  a cell takes the flag away), a comment, the student's category averages, and the
  projected result next to the saved one ("71.4 % -> 74.0 %, mark 4 -> 5"), computed by
  `Grading.elm` from the saved scores plus `Grid.changes` and the pending panel edits.
- Edits outside the grid. Flag and comment are not cells, so the page keeps
  `pending : Dict ( studentId, assessmentId ) { flag, comment }`. Unsaved count = changed
  cells + pending entries; the page is dirty when either is not empty; the PUT merges
  both; `LeaveGuard` and Ctrl+S use the same test.
- Numbers. `Grid.number` gives `Maybe Float`; the page converts in one function,
  `pointsX10 = round (value * 10)`, and refuses a value with more than one decimal
  (`abs (value * 10 - toFloat (round (value * 10))) > 0.001`: an `Alert` names the cell
  and Save is disabled); the server answers 422 `cells.N.pointsX10` for the same.
- Arithmetic, identical in `server/grading.go` and `src/Grading.elm`, integers only:
  - An assessment counts for a student when `counts = 1` and the score has points or the
    flag `missing` (0 points).
  - Per category, drop the `drop_lowest` counted assessments while one remains, in this
    order: lowest points/max ratio (compared by cross-multiplication), then larger
    `max_points_x10`, then lower `position`, then lower id.
  - `cat_bp = (2 * 10000 * sum(points) + sum(max)) / (2 * sum(max))` (half up). The
    limits of 3.2 (max 200 points, 50 assessments a category) keep `2 * 10000 *
    sum(points)` under 2^31, so Elm's integer division agrees with Go's; a fixture sits
    at that bound.
  - `course_bp = (2 * sum(weight * cat_bp) + sum(weight)) / (2 * sum(weight))` over the
    categories with a counted assessment.
  - `shown_tenths = (course_bp + 5) / 10` is what the screen shows (one decimal). The
    mark is the band with the highest `min_bp <= shown_tenths * 10`, so a student shown
    as 90.0 % has the mark of 90.0 % (seeded scale 6: 9000, 5: 7700, 4: 6200, 3: 4700,
    2: 3300, 1: 0; pass mark 2). No counted assessment: no percent and no mark.
  - The same 14 fixture cases are written as a Go table test and an elm-test, among them
    8 995 bp (shown 90.0, mark 6), a tie in drop-lowest, and the upper bound.
- Server rule. `PUT /api/sections/{id}/scores` takes `cells: [{ studentId, assessmentId,
  pointsX10, flag, comment, version }]` (version 0 for a new score). All or nothing. A
  cell whose stored version differs is a conflict: 409 `conflict` with `current.cells`.
  Refused when the section is submitted or approved, or the term closed.
- Conflict UI. `ConflictResolver` with one field per conflicting cell (label "Test 4,
  Ola Nordmann", yours, theirs); apply writes the choices and saves again. Feasible
  because the resolver's fields are text triples.
- Why feasible. `DataGrid` number columns with `Grid.range 0 max` validate in the cell;
  columns are built from the assessment list (one `Grid.columnId` per assessment id);
  paste, fill, undo and `changes` are documented.
- Known limits. A read-only column shows the saved row, so Average and Mark change on
  save; the status line and the side panel carry the preview. A grid cell cannot show a
  flag: the read-only "Flags" column summarises ("1 missing, 1 excused"). Both go to
  HANDOFF-B (section 8).

### 5.4 Enrolment with capacity, prerequisites and a waiting list

- Rules, in `server/enrolment.go`, one function `checkEnrolment(db, student, section)`
  returning a verdict and reasons: `level` (the student's year differs from the
  course's), `prerequisite` (no completed enrolment in the required course with a mark at
  or above `min_mark`, and no current one when `allow_concurrent`; `IV` never satisfies),
  `clash` (one of the student's sections of that term has a meeting that overlaps a
  meeting of this section: weekday, period range and effective dates), `duplicate`
  (already in a section of the course that term), `full` (capacity reached: the verdict
  is "wait at position n", not blocked), `closed` (term or section), `inactive` (the
  student is not `active`). `level` and `prerequisite` can be overridden with
  `enrolment.override` and a reason, stored on the row and in the history; the others
  cannot. Capacity is never overridden: the registrar raises the capacity instead.
- Section status (`server/section_status.go`). Planned to open or cancelled, open to closed or
  cancelled; closed and cancelled have no way back, and any other step is 409
  `invalidTransition`. The page asks first, with the numbers of the section. Closing empties
  the waiting list; the roster and the lessons stay. Cancelling also drops the enrolled
  students (events with the reason, the block is free) and cancels every lesson that has no
  register; lessons with a register stay. A cancelled section takes no new or restored lesson
  (409 `sectionCancelled`), and a section that has ended takes no new capacity.
- Promotion. Dropping an enrolled student, or raising capacity, promotes waiting students
  in position order while places remain, re-checking `clash` for each: a student who now
  clashes is skipped with an event `skipped` that says why, and keeps the position. One
  transaction; a notification to the registrar (from S21).
- The three everyday actions (S7):
  - Change section: `POST /api/enrolments/{id}/move { sectionId }` moves a student to
    another section of the same course in one transaction, clash- and capacity-checked;
    scores are copied to assessments of the target with the same title, the others stay
    on the old row as history; events `moved` on both. Offered on the student's Enrolment
    tab with the alternatives and their free places.
  - Add a whole group in the roster editor.
  - Withdraw a student: `POST /api/students/{id}/withdraw { date, reason }` after a
    `ConfirmDialog` whose `consequences` come from a query POST: n enrolments dropped, who
    is promoted where, portal access ends (and, with fees, open invoices). It sets status
    `withdrawn`, `left_on`, drops enrolments in terms that are not closed, removes waiting
    list rows, promotes. The bulk route sets only leave / active.
- UI. The roster editor (screen 11), the drop action with a `ConfirmDialog` that says who
  will be promoted ("Dropping Ada frees a place. Next on the waiting list: Jonas Lie"),
  the waiting list order with `Sortable`.
- Why feasible. `Transfer.values` before and after gives the difference; verdicts are an
  app `Table`. Nothing in Klar needs to know the rules.

### 5.5 Term grades: suggestion, approval, close

- Final grades tab (S17), a second `DataGrid` on the gradebook page: Name, Percent and
  Suggested (read-only), Absence % (read-only: undocumented absent lessons of the lessons
  held in this course), Final mark (`Grid.choice` over `6`..`1`, `IV`), Reason and
  Comment (text). The suggestion is the arithmetic of 5.3, or `IV` when the student's
  year is at or above `absence_limit_from_year` and the absence share is over
  `absence_limit_bp`. A final mark that differs from the suggestion needs a reason (the
  page shows an `Alert` and disables Submit; the server answers 422
  `rows.N.finalOverrideReason`). A row without a stored final mark starts with the
  suggestion as its value while the section can be edited, and is empty when it is with the office (the page builds its rows so, and sets its `dirty` flag, since
  the grid cannot be written to); Save sends every row. "Submit to the office" needs a
  final mark for every enrolled student.
- `courseAbsence(db, studentID, sectionID)` in `server/absence.go`:
  `absent * 10000 / held` over the section's lessons with a register up to today, where
  `absent` counts marks with status `absent` only. `TestAbsenceLimitGivesIV`.
- Approvals (S18), `/grades/approvals`: a `WorkQueue` of submitted sections (title =
  section, summary = teacher and count). The detail shows the mark distribution
  (`Chart.bar`) beside the same course's distribution last term, the overrides with their
  reasons, the students with `IV` and their absence share, and the actions Approve and
  Return (a note is required). After an action the app selects the next item
  (`WorkQueue.setSelected`). A returned section shows the note to the teacher on My day
  and in the gradebook.
- Close term (S18), `/terms/:id/close`: a `Form` wizard with `Spec.step`. Step 1 "Check":
  the server's status per year (sections open, submitted, returned, approved) and the
  blockers as links; Next is refused until every section is approved. Step 2 "Report
  cards": issue date (`Spec.date`), signatory (`Spec.text`), "publish at once"
  (`Spec.toggle`). Step 3 "Confirm": what will happen in numbers (enrolments completed,
  cards generated). The last `Form.advance` gives the values; the page keeps a
  `FormLayout.Status` for the request and uses `Form.rejected` on a 422 (recipe 5).
- Server rule for close: 3.2 Term. Report card lines are copied from the enrolments
  (course, teacher, percent, final mark, credits earned: 0 for the marks 1 and IV, as on
  the transcript, the teacher's comment); absence is
  counted from `student_days` (an absent day is a day with marks where absent + excused
  equals the marks) and from the marks (lessons undocumented, documented, late).
- Why feasible. `DataGrid` choice and text columns; `WorkQueue` with app-owned actions in
  `detail`; the wizard is recipe 5. No Klar part needs to know the approval rules.

### 5.6 Admissions pipeline (ext: S28, S29, S33)

- Board. A `Kanban` for one intake year and one year level (a `Select` each; 30-90
  cards), columns Inquiry, Applied, Reviewing, Interview (limit 12), Waitlisted, Offered,
  Accepted, Enrolled; Declined and Withdrawn are collapsed columns. Cards show name,
  current school, score, "3 of 5 documents" (S29), days in stage (a `Badge` turns warning
  after 14 days) and for an offer "Offer expires in 3 days". Cards move with "Move to…"
  (Kanban has no drag; no text may promise it). What the board itself does and does not:
  - A full column refuses a card in the component, so the 13th card into Interview never
    reaches the server: the browser case asserts the board's own refusal text, and
    `TestInterviewLimit` covers the server's 409 `columnFull`.
  - The board cannot limit destinations per card, so an illegal jump is proposed freely
    and the server answers 409 `invalidTransition`; the card goes back and the message
    shows.
  - A target that needs fields (interview: an interview time; offered: score and decision
    note; applied: date of birth and a guardian contact) is not saved from the panel: the
    app puts the card back, opens the `Drawer` on that application with those fields
    required and a button "Move to Interview"; a 422 from `/move` lands on those fields.
  - Other moves save optimistically with `Kanban.saves`.
- Ranking (S29), `/admissions/ranking`: a `SegmentedControl` switches Board / Ranking.
  A client `Table` (at most 200 rows) sorted by score with sibling, source, documents,
  stage, and "Places left: n" above it; bulk "Offer" on the selection is refused as a
  whole when it exceeds the places (409 `noPlaces` with the count). Moving to Reviewing
  needs all five documents received (422 naming the missing ones); the drawer has the
  checklist. A tile "Offers lapsed" lists offers past `offer_expires_on`, each with
  "Withdraw offer" (`POST /api/applications/{id}/lapse`), after which the registrar
  offers the next waitlisted applicant from the ranking.
- Enrolled means admitted, not active. Moving to Enrolled creates, in one transaction,
  the guardian (matched on email, else created), a student with status `admitted`,
  `enrolled_on` = the first day of the intake year, no group, the link, and (with fees) a
  deposit invoice. An admitted student is left out of active counts, registers, roster
  eligibility, tuition billing runs and messages; the students list has the status value
  and the seeded view "Admitted for 2027/28". The year rollover (admitted to active,
  year level + 1) is not built; the SPEC says so.
- Import (S33), `/admissions/import`: `FileDrop` takes one CSV (at most 512 KiB; the app
  reads it with `File.toString` and sends the text as JSON). `POST
  /api/applications/import/preview` (a query POST) parses on the server and returns the
  rows with per-cell problems (missing date of birth, a duplicate of an existing
  application by name and birth date, an unknown year level). The rows are shown in a
  `DataGrid` where the registrar corrects cells (paste and fill work); "Check again"
  sends the rows back; "Import 38 rows" commits all or nothing as stage `applied`. A
  sample file is in the README.
- Why feasible. `Kanban.move` / `applyMove` / `limit` / `saves`, `FileDrop.rawFiles`,
  `DataGrid` are documented; the rules are the server's.

### 5.7 Fees (ext: S30, S31)

- Invoice. A draft is a form with lines as `Spec.rows`; `invoiceForm : Money.Currency ->
  Form` is a function called with the draft's currency in `init`, `update` and `view`,
  because `Spec.money` takes the currency in the declaration. Issue gives the number, the
  KID (the invoice number's digits plus a MOD10 check digit) and the due date (30 days).
  Record payment in a `Modal` with a `MoneyInput` limited to the balance
  (`MoneyInput.setLimits`); Reverse payment and Void with a reason. `StateMachine` shows
  the status, derived as in 3.2.
- Lists. Invoices with status, due date, total and balance as `Table.money` columns
  (decoded with `Money.minorDecoder`); the grand totals per currency come from the server
  and are `Stat` tiles above the list (server-mode footers cover one page). Saved view
  "Overdue". Bulk "Issue" for drafts; bulk "Send reminder" (all matching allowed) raises
  `reminder_level`, sets `last_reminded_on`, writes a notification (and with S25 a
  message) to the billing guardian, and is refused for an invoice reminded in the last 14
  days.
- Billing run (`/fees/billing-run`, three steps drawn with `Stepper`): choose term and
  year levels; the server's preview (students to invoice, already invoiced, sibling
  discounts, total per currency with `Money.totals`); run. One draft tuition invoice per
  `active` student without one for the term (the unique index makes a second run a
  no-op: "0 created, 1 080 already invoiced"). Lines: tuition for the year level and the
  activity fee in the student's `billing_currency`, the sibling discount of 3.3.
- Credit note. `POST /api/invoices/{id}/credit { lines, reason }` creates an invoice of
  kind `credit` with negative lines, linked by `credits_invoice_id`, issued at once, and
  adds the amount to the original's `credited_minor`; the status follows 3.2; a guardian
  whose payments exceed what is open shows a credit on the statement.
- Documents. `/print/invoice/:id` (payer, lines, due date, bank account, KID, the line
  "Tuition is exempt from VAT") and `/print/statement/:guardianId` (invoices, payments,
  credit notes, balance per currency).
- Why feasible. `Klar.Money` is exact and refuses to add two currencies, which is the
  behaviour wanted. Payment plans are not built.

## 6. Server

Files (COMMON 1.2): the common ones plus `access.go`, `clock.go`, `zone.go`, `fixtures.go`,
`people.go` (students), `guardians.go`, `staff.go`, `catalogue.go` (courses, rooms),
`sections.go`, `enrolment.go`, `roster.go`, `timetable.go`, `clashes.go`, `meetings.go`,
`attendance.go`, `notices.go`, `absencelog.go`, `absence.go`, `gradebook.go`, `grading.go`,
`finalgrades.go`, `terms.go`, `reportcards.go`, `reports.go`, `dashboard.go`, `search.go`,
`notifications.go`, `portal.go`, `admin.go`, and with the extensions `messages_school.go`
(`messages.go` is `say`), `followups.go`, `cover.go`, `admissions.go`, `import.go`,
`fees.go`, `billing.go`, `calendar.go`. Split a file before it passes 600 lines.

### 6.1 Routes

"List" means the contract of COMMON 1.12. Every write is idempotent by Idempotency-Key
(COMMON 1.8) and audited; the "Idem." column says whether a repeat without the key would
also be harmless. Per-record helpers apply as in section 2.

The query POST (COMMON 1.6 and 1.8). A POST that writes nothing (a check, a
preview, a count) is registered with `s.query(permission, h)`: JSON body, the permission
check, no Idempotency-Key, no transaction write, no audit row. Otherwise every "Check"
press would store an answer, write a generic audit row and move `/api/changes`, so other
pages would refresh for nothing. `TestEveryWriteNeedsItsPermission` checks 403 for these
routes too; `TestQueryRoutesWriteNothing` compares every table's row count and the last
audit id before and after each of them. They are marked "query" below.

Core:

| Method | Path | Permission | Idem. | Validates / does | Slice |
|---|---|---|---|---|---|
| POST, GET, DELETE | `/api/session` | - | - | COMMON 1.5; GET adds `zone`, `nowMs`, `school`, `staffId`, `guardianId`, `homeroomGroupId`, `currentTermId`, `enrolmentTermId` | S1 |
| PUT | `/api/preferences` | signed in | yes | the nine tokens | S1 |
| GET | `/api/health`, `/api/demo-users`, `/api/changes` | - / demo / signed in | | COMMON 1.7, 1.5, 1.17 | S1 |
| GET | `/api/dashboard/{tile}` | per tile | | one endpoint per tile so each fails alone; a tile checks its own permission (a teacher asking a fee tile gets 403). S1: `students`, `sections`, `sectionsFull`; later slices add theirs | S1 + |
| GET | `/api/students` | student.read | | List. sort: name, number, yearLevel, group, status (S13 adds attendance; S30 balance). filters: yearLevel, group, status (S13 chronic; S30 openBalance). Limited rows per `studentView` | S1 |
| GET | `/api/students/{id}` | student.read | | record, guardians, trail; limited view as section 2; `medicalNote` only with `student.medical` | S1 |
| POST | `/api/students` | student.write | no | 3.1 fields, guardian rows, unique number, age rule | S1 |
| PUT | `/api/students/{id}` | student.write | yes | same + `version` | S1 |
| GET | `/api/guardians`, `/api/guardians/{id}` | guardian.read | | List (sort name, children) | S1 |
| GET | `/api/staff`, `/api/staff/{id}` | staff.read | | List; filters kind, department, active | S1 |
| GET | `/api/courses`, `/api/courses/{id}` | course.read | | List; filters department, yearLevel, kind, active | S1 |
| GET | `/api/rooms` | course.read | | all rooms in one answer | S1 |
| GET | `/api/sections`, `/api/sections/{id}` | section.read | | List. sort: name, course, block, fill, waitlist, gradeStatus. filters: term (default the current term), department, yearLevel, teacher, full, gradeStatus. The record includes teachers and, from S8, `meetings` | S1 |
| GET | `/api/terms`, `/api/groups`, `/api/departments`, `/api/periods` | section.read | | reference lists | S1 |
| GET | `/api/students/export.csv` | student.read | | COMMON 1.18; a limited row has no contact data | S4 |
| POST | `/api/students/bulk/count` | student.write | query | the count for a selection or a matching query | S4 |
| POST | `/api/students/bulk` | student.write | yes | action setGroup or setStatus (leave, active only) on ids or a matching query; at most 5 000; answers the count | S4 |
| GET, PUT | `/api/saved-views/{list}` | signed in | yes | JSON of `SavedViews.encode`, at most 64 KiB | S4 |
| POST, PUT | `/api/guardians`, `/api/guardians/{id}` | guardian.write | no / yes | unique email | S4 |
| POST, PUT | `/api/staff`, `/api/staff/{id}` | staff.write | no / yes | unique number; `max_weekly_lessons` 1-35 | S5 |
| POST, PUT | `/api/courses`, `/api/courses/{id}` | course.write | no / yes | unique code; prerequisite rows; no cycle (422 on the row) | S5 |
| POST, PUT | `/api/rooms`, `/api/rooms/{id}` | course.write | no / yes | unique code; capacity >= 1 | S5 |
| GET | `/api/search?q` | signed in staff | | students, guardians, staff, courses, sections (extensions add invoices, applications): 8 each and `more` when there are others, sections with their term and the term of today first, by permission, limited rows per `studentView` | S5 |
| PUT | `/api/sections/{id}` | section.write | yes | capacity >= enrolled count; a raise promotes; status (steps and consequences in 5.4); teachers | S6 |
| GET | `/api/sections/{id}/roster`, `/eligible` | section.read | | enrolled + waiting (the medical marker by permission); eligible students with verdict hints | S6 |
| POST | `/api/sections/{id}/roster/check` | enrolment.write | query | `add`, `remove` id lists -> verdict per student | S6 |
| PUT | `/api/sections/{id}/roster` | enrolment.write | yes | applies add/remove with `version`; overrides need enrolment.override + reason | S6 |
| PUT | `/api/sections/{id}/waitlist` | enrolment.write | yes | the new order of enrolment ids | S6 |
| POST | `/api/enrolments/{id}/drop` | enrolment.write | yes | version; promotes; 409 `termClosed` | S6 |
| GET | `/api/students/{id}/enrolments` | section.read | | current and past, waiting lists, alternatives for a move | S6 |
| POST | `/api/enrolments/{id}/move` | enrolment.write | yes | 5.4 | S7 |
| POST | `/api/students/{id}/withdraw/preview` | student.write | query | the consequences | S7 |
| POST | `/api/students/{id}/withdraw` | student.write | yes | 5.4 | S7 |
| GET | `/api/timetable?from&to&room|teacher|group|building|student` | timetable.read | | lessons in the range (at most 31 days) with section, teacher, substitute, room names; `student` needs the full view | S8 |
| GET | `/api/calendar?from&to` | calendar.read | | events and no-school days | S8 |
| GET | `/api/timetable/clashes?term` | timetable.read | | clashes, unscheduled, load | S8 |
| POST | `/api/timetable/check` | timetable.write | query | a move -> clashes and suggestions | S10 |
| GET | `/api/timetable/suggest?lesson&scope` | timetable.write | | 5.2 | S10 |
| GET | `/api/timetable/free-teachers?date&period&length` | timetable.write | | teachers free then, ranked as for cover | S10 |
| PATCH | `/api/lessons/{id}` | timetable.write | yes | this lesson: date, period, length, room, substitute, status, note; clashes (5.2); `version` | S10 |
| PATCH | `/api/meetings/{id}` | timetable.write | yes | series from `effectiveFrom` (5.2); answers `kept` | S11 |
| POST | `/api/meetings`, `/api/lessons` | timetable.write | no | a new weekly meeting from a date, or one extra lesson; clashes | S11 |
| DELETE | `/api/meetings/{id}` | timetable.write | yes | ends the meeting from a date; future lessons without a register go | S11 |
| GET | `/api/attendance/day?date` | attendance.read | | the day's lessons with register state (own and covered for a teacher) and the tiles | S12 |
| GET | `/api/attendance/missing-days?from&to` | attendance.read | | days with missing registers (for `Calendar` marks) | S12 |
| GET, PUT | `/api/lessons/{id}/register` | attendance.read / attendance.take | yes | 5.1 | S12 |
| GET | `/api/my-day` | signed in staff | | lessons of today or of the latest school day, own and covered; later slices add "to grade", returned sections, the homeroom card | S12 + S21 |
| GET | `/api/absence-notices` | attendance.read | | List. sort: from, student. filters: source, reason | S13 |
| POST | `/api/absence-notices/preview` | attendance.amend | query | how many taken marks would change | S13 |
| POST, PUT, DELETE | `/api/absence-notices`, `/{id}` | attendance.amend | no / yes / yes | from <= to, at most 30 days; 5.1; answers `marksChanged` | S13 |
| GET | `/api/students/{id}/attendance?from&to` | attendance.read | | days with counts, the week table, counts per status, absence per course | S13 |
| GET | `/api/attendance/log` (+ `/export.csv`) | attendance.read | | List over marks; `from` and `to` required, at most 92 days apart (422); sort: date only. filters: status, yearLevel, group, section, noNotice; 6.2 | S14 |
| POST | `/api/attendance/log/excuse/count` | attendance.amend | query | the count for a selection or a matching query | S14 |
| POST | `/api/attendance/log/excuse` | attendance.amend | yes | ids or a matching query + reason; only `absent` and `late` rows change; at most 5 000 (422 "narrow the filter"); counters recomputed; answers the count | S14 |
| GET | `/api/reports/attendance` (+ `.csv`) | report.read | | from/to; reads `lessons` counters and `student_days` | S14 |
| GET | `/api/gradebooks?term&teacher` | gradebook.read | | screen 19 | S15 |
| GET | `/api/sections/{id}/gradebook` | gradebook.read | | categories, assessments, students, scores, computed percent and mark, status, note | S15 |
| PUT | `/api/sections/{id}/gradebook/setup` | gradebook.write | yes | categories + assessments with versions; weights sum to 100; limits of 3.2 | S15 |
| GET | `/api/students/{id}/grades` | gradebook.read | | per section; past terms | S15 |
| PUT | `/api/sections/{id}/scores` | gradebook.write | yes | 5.3 | S16 |
| GET, PUT | `/api/sections/{id}/final-grades` | gradebook.read / gradebook.write | yes | suggestion, absence share, final mark, reason, comment (5.5) | S17 |
| POST | `/api/sections/{id}/grades/submit` | gradebook.write | yes | 3.2; 422 naming students without a final mark | S17 |
| GET | `/api/grades/approvals?term` | grades.approve | | submitted sections with distribution, last term's, overrides, IV list | S18 |
| POST | `/api/sections/{id}/grades/approve`, `/return` | grades.approve | yes | 3.2; return needs a note | S18 |
| POST | `/api/terms/{id}/status` | reportcard.publish | yes | planned -> open -> grading only | S18 |
| GET | `/api/terms/{id}/close-status` | reportcard.read | | counts per year, blockers | S18 |
| POST | `/api/terms/{id}/close` | reportcard.publish | yes | issue date, signatory, publish flag; 409 `sectionsNotApproved` with the list | S18 |
| GET | `/api/report-cards?term&group`, `/api/report-cards/{id}` | reportcard.read | | a homeroom teacher: own group | S19 |
| PUT | `/api/report-cards/{id}` | reportcard.read + office or `homeroomOf` | yes | the homeroom comment while draft | S19 |
| POST | `/api/report-cards/publish` | reportcard.publish | yes | term + group, or all | S19 |
| GET | `/api/reports/grades` (+ `.csv`) | report.read | | term, department | S19 |
| GET | `/api/portal/children`, `/api/portal/children/{id}/{timetable|grades|attendance|report-cards}`, `/api/portal/report-cards/{id}` | portal.read | | own children; published data only | S20 |
| POST | `/api/portal/children/{id}/absence` | portal.reportAbsence | no | from today, at most 5 days ahead, at most 5 days long; a reason from the list; becomes a notice with source `guardian`; 5.1 | S20 |
| GET, POST | `/api/notifications`, `/api/notifications/read`, `/dismiss` | signed in staff | yes | own rows | S21 |
| POST | `/api/attendance/remind` | attendance.amend | yes | lesson ids; skips lessons reminded in the last 30 minutes and lessons whose teacher has no user account, and says how many of each | S21 |
| GET, POST, PUT | `/api/users`, `/api/users/{id}` | user.admin | no / yes | unique email, a known role, `password` of at least 12 characters on create; cannot deactivate oneself; the last administrator cannot be demoted | S22 |
| GET | `/api/roles` | user.admin | | the permission map for the matrix | S22 |
| GET | `/api/audit` | audit.read | | List; filters entity, user, action | S22 |
| GET, PUT | `/api/school` | school.settings | yes | grade bands, absence rules, portal switches | S22 |
| PUT | `/api/terms/{id}` | school.settings | yes | dates, only while planned | S22 |

Extensions:

| Method | Path | Permission | Idem. | Validates / does | Slice |
|---|---|---|---|---|---|
| GET | `/api/messages`, `/api/messages/{id}`, `/{id}/recipients`, `/api/messages/audiences` | message.read / message.send | | List; own messages for a teacher; the audience tree limited by the sender's right | S25 |
| POST | `/api/messages/audience-count` | message.send | query | audience -> guardians with `receives_messages = 1`, de-duplicated, split by language | S25 |
| POST, PUT | `/api/messages`, `/api/messages/{id}` | message.send | no / yes | draft; subject 1-140, body 1-20 000 | S25 |
| POST | `/api/messages/{id}/send` | message.send | yes | expands the audience, snapshots the recipients; 409 `alreadySent` | S25 |
| GET | `/api/students/{id}/messages`, `/api/guardians/{id}/messages` | message.read | | the Messages tabs | S25 |
| GET, POST | `/api/portal/messages`, `/api/portal/messages/{id}`, `/{id}/read` | portal.read | yes | own | S25 |
| GET | `/api/followups?status&cursor`, `/api/followups/{id}` | attendance.amend or `homeroomOf` | | queue, 30 per page; detail with the 30-day rate, absence per course, absences, guardian contacts | S26 |
| POST | `/api/followups/{id}/action` | attendance.amend or `homeroomOf` | yes | contacted, resolved (+ note), version; writes a `contact` note | S26 |
| GET, POST | `/api/students/{id}/notes` | student.read (full view) / student.write or `homeroomOf` | no | restricted notes: office only | S26 |
| GET | `/api/cover?date` | timetable.write | | absent teachers, lessons to cover, ranked free teachers | S27 |
| GET, POST, PUT, DELETE | `/api/staff-absences`, `/{id}` | timetable.write | | from <= to | S27 |
| GET | `/api/applications?intake&yearLevel` | admissions.read | | the board: stages with cards (at most 200) | S28 |
| GET, POST, PUT | `/api/applications/{id}`, `/api/applications` | admissions.read / admissions.write | | fields of 3.1 | S28 |
| POST | `/api/applications/{id}/move` | admissions.write (+ decide) | yes | 5.6 | S28 |
| GET, PUT | `/api/intakes` | admissions.read / school.settings | yes | places per level | S28 |
| PUT | `/api/applications/{id}/documents` | admissions.write | yes | received dates | S29 |
| POST | `/api/applications/offer` | admissions.decide | yes | ids; all or nothing against the places | S29 |
| POST | `/api/applications/{id}/lapse` | admissions.decide | yes | only an offer past its expiry | S29 |
| GET | `/api/invoices` (+ `/export.csv`), `/api/invoices/{id}` | fees.read | | List. sort: number, dueOn, total, balance, status. filters: status, overdue, term, currency, yearLevel. The answer adds `totals: [{ currency, total, balance }]` | S30 |
| POST, PUT | `/api/invoices`, `/api/invoices/{id}` | fees.write | no / yes | lines; draft only (409 `notDraft`) | S30 |
| POST | `/api/invoices/{id}/issue`, `/void`; `/api/invoices/issue` (bulk) | fees.write | yes | 3.2 | S30 |
| GET, POST | `/api/payments`, `/api/invoices/{id}/payments`; POST `/api/payments/{id}/reverse` | fees.read / fees.write | no | amount > 0 and within the balance; the invoice's currency | S30 |
| GET, PUT | `/api/fee-items`, `/api/fee-items/{id}` | fees.read / fees.write | yes | | S30 |
| GET | `/api/students/{id}/invoices`, `/api/guardians/{id}/statement` | fees.read | | the Fees tabs and the statement | S30 |
| POST | `/api/billing/preview` | fees.run | query | 5.7 | S31 |
| POST | `/api/billing/run` | fees.run | yes | 5.7 | S31 |
| POST | `/api/invoices/remind` | fees.write | yes | ids or a matching query; the 14-day rule | S31 |
| POST | `/api/invoices/{id}/credit` | fees.write | no | lines within what is open; a reason | S31 |
| GET | `/api/reports/fees` (+ `.csv`), `/api/portal/children/{id}/invoices` | report.read / portal.read | | aged receivables per currency, collected per month | S31 |
| POST, PUT, DELETE | `/api/calendar`, `/api/calendar/{id}` | calendar.write | no / yes / yes | from <= to; a no-school change follows 3.2 and answers `lessonsCancelled` or `lessonsRestored` | S32 |
| POST | `/api/applications/import/preview` | admissions.write | query | CSV text -> rows with problems | S33 |
| POST | `/api/applications/import` | admissions.write | no | rows; all or nothing | S33 |
| POST | `/api/report-cards/{id}/reissue` | reportcard.publish | no | corrected lines + reason; the old card is kept as superseded | S34 |
| GET | `/api/report-cards/print?term&group`, `/api/students/{id}/transcript` | reportcard.read | | every card of a group; all closed terms with credits | S34 |
| POST | `/api/attendance/batches/{id}/revert` | attendance.amend | yes | within 24 hours; restores statuses and counters | S34 |

About 115 route-table rows in the core and 55 in the extensions.
`TestEveryWriteNeedsItsPermission` (COMMON 1.6) walks them.

### 6.2 Lists, errors, concurrency

- Lists: COMMON 1.12 without change. `Api.listUrl` maps `ServerList.Request`; filter values
  come from `Rule.valuesOf` (in the tree). Filter fields are `Rule.bareField` with
  `withOperators` limited to what the SQL builder supports (Is, IsAnyOf, Between for
  dates).
- The absence log is the one list with its own rules, because sorting or counting
  410 000 rows without a range scans. `from` and `to` are required; the only sort is
  `date` (descending, then id), which the `(date, id)` index serves; with the default
  rule the partial index serves it. `q` is applied as `student_id IN (SELECT id FROM
  students WHERE sort_name LIKE ? ESCAPE '\' LIMIT 200)`; year level and group the same
  way through `student_id IN (...)`; section through `lesson_id IN (SELECT id FROM
  lessons WHERE section_id = ? AND date BETWEEN ? AND ?)`. This query is in
  `TestDefaultListsUseIndexes`.
- Errors: COMMON 1.11. State codes used: `termClosed`, `gradesSubmitted`,
  `registerLocked`, `lessonNotStarted`, `registersTaken`, `clash` (with `clashes` and
  `suggestions`), `sectionsNotApproved`; extensions add `alreadySent`, `noPlaces`,
  `columnFull`, `invalidTransition`, `notDraft`. Row field names: `guardians.0.email`,
  `categories.1.weight`, `cells.14.pointsX10`, `marks.3.minutesLate`,
  `rows.7.finalOverrideReason`, `lines.2.amount`.
- 409 with `current` -> `ConflictResolver` on: student, course, section, the gradebook
  cells (5.3); extensions: application, draft invoice. The register and every other
  editable record answer 409 and the page shows "Changed by someone else" with Reload,
  keeping the draft.
- Transactions: every rule of 3.2 is checked inside the write's transaction (the wrapper
  of COMMON 1.8), using only the `DB` it is given.

### 6.3 Clock, live activity, export, print, speed

- Clock. The flag `--clock <RFC 3339>` (COMMON 1.2; honoured only with `--demo`): with
  it, `s.now()` is that instant plus the time elapsed since start, and the seed uses its
  date; without it, the real clock. Reason: lessons, registers and "missing now" depend on
  the weekday and the hour, and the build job, its browser tests and the owner's demo run
  at night and on weekends. `scripts/server.mjs` starts every browser server with
  `--clock 2026-12-14T10:20:00+01:00`; Go tests set `s.now` to the same instant; the
  README shows the flag for demoing outside school hours. The client follows the server's
  clock through `nowMs` (3.3).
- Ticker (`--simulate`, COMMON 1.17), built in S21 with the steps that exist and extended
  by later slices. One step is one of, weighted: a teacher takes a register for a lesson
  of today whose period has started (60 %; realistic absences); a teacher saves scores
  for one assessment (15 %); a guardian's absence notice arrives (10 %); a waiting-list
  place frees (5 %); extensions: a payment arrives, a new inquiry arrives, a guardian
  reads a message (the remaining 10 %, else given to the register step). When no lesson
  has started the register step is skipped and the others take its share. Each step calls
  the handler's own function and audits as "System". The ticker never touches a record
  listed in `fixtures.go` (lessons of Mathematics 10-2, sections, students, applications
  and invoices of the demo users) nor one a person changed in the last 10 minutes.
  `TestSimulateKeepsInvariants`: 300 steps from the fixed clock, then the invariants of
  3.2 and `TestDemoFixturesExist` again.
- Client: `/api/changes` every 10 s (COMMON 1.17); entities `lesson`, `attendance`,
  `score`, `enrolment`, `notice` (and `invoice`, `payment`, `application`, `message`).
  The register and the gradebook never refresh while they hold unsaved cells; they show
  "Changed on the server" with a Reload button instead.
- CSV: students, absence log (server, all matching), the attendance and grades reports;
  `Table.exportCsv` on sections, staff, gradebooks. Extensions: invoices, the fee report.
- Print: the report card (COMMON 1.19); extensions: invoice, statement, a group's report
  cards with a page break between (`.print-page { break-after: page }` on the app's own
  wrapper in `print.css`), transcript.
- Budgets: COMMON 2.6. Campus-specific: register GET and PUT under 100 ms; gradebook GET
  (30 students x 10 assessments) under 100 ms; `findClashes` under 50 ms and suggestions
  under 100 ms; timetable range for one day of one building under 100 ms; the absence log
  page 1 with the default range under 150 ms; the attendance report over 8 weeks under
  300 ms (reads `lessons` counters and `student_days`, never scans `attendance_marks`);
  the first screen after sign-in drawn under 1 s.

## 7. Cross-cutting

- Languages: COMMON 1.13. Copy modules: `Copy.elm`, `Copy/People.elm`, `Copy/Academic.elm`,
  `Copy/Timetable.elm`, `Copy/Attendance.elm`, `Copy/Grades.elm`, `Copy/Admin.elm`, with
  the extensions `Copy/Office.elm`. Every slice finishes both languages for what it
  builds; S23 checks sentences, not vocabulary. The vocabulary is fixed here, written by
  S2 into `Copy.elm` as named functions (`Copy.reportCard locale`, ...) that later slices
  must use:

  | English | Norwegian |
  |---|---|
  | student / guardian | elev / foresatt |
  | homeroom group / homeroom teacher | klasse / kontaktlærer |
  | course / section | fag / undervisningsgruppe |
  | roster / waiting list | gruppeliste / venteliste |
  | timetable / lesson / cover (substitute) | timeplan / time / vikar |
  | register / absence / absence notice | fraværsføring / fravær / fraværsmelding |
  | undocumented / documented absence | udokumentert / dokumentert fravær |
  | gradebook / assessment / term grade | karakterbok / vurdering / halvårsvurdering |
  | not assessed (IV) | ikke vurdert (IV) |
  | report card / transcript | karakterutskrift / kompetansebevis |
  | term / registrar / bursar | termin / skolesekretær / økonomiansvarlig |
  | admissions / invoice / reminder | opptak / faktura / purring |

- Preferences: COMMON 1.14 with `Settings.encodePreferences` and `preferencesDecoder`
  (both in the tree): server per user and `localStorage`. A guardian without stored
  preferences starts in `guardians.language`.
- Keyboard. Global: `Mod+K` palette, `?` help, `g` then `d` start page, `g s` students,
  `g t` timetable, `g a` attendance, `g b` gradebooks, `g e` sections, `/` focuses the
  list search, `n` new record on a list. Page: `Mod+S` saves a form, register or
  gradebook; `t`, `[`, `]` on the timetable; `j`, `k` in the queues. One `Shortcut` list
  feeds `listen`, `subscription` and `ShortcutHelp`; the slice that builds a page adds
  its shortcuts to that list. Palette sections: Go to (by permission), Create (student,
  course), Do (record absence notice; take the next register, for a teacher), and a
  server search section (`CommandPalette.remote` over `/api/search`, from S5).
- Saved views: students, sections, absence log (stored per user); invoices with S30.
- Notifications (S21): the bell button in `AppShell.actions` is wrapped in
  `Indicator.count` with the unread number (always drawn, also at zero, so the button
  keeps its focus when the number changes; the indicator has an `id` and the button names
  it in `aria-describedby`, so a keyboard user hears "Notifications, 3 new");
  `NotificationCenter` in a `Popover`; kinds: waiting-list promotion (registrar), grades submitted (registrar),
  grades returned (teacher), register missing (teacher, from "Remind teachers"), cover
  assigned (substitute, S27), payment received (bursar, S30). Staff only: a guardian sees
  what is new on the portal home.
- Audit: the Audit screen (29) and a History tab on student and section (extensions:
  invoice, application).
- Unsaved changes: `LeaveGuard` on every form route, the roster editor, the register and
  the gradebook, each with the dirty test its section defines.
- Bulk actions on "all matching": always a count from the server and a `ConfirmDialog`
  that states it with the filter in words; `typeToConfirm` over 500 rows; the server
  refuses over 5 000.
- Accessibility: COMMON 2.8. Campus adds: every timetable action has a form path (the
  drawer's "Move…"); save results of the register and gradebook are `Toast`s and the
  status line under the toolbar is a polite live region of the app's own text.
- Responsive floor 390 px: the timetable shows one day without resources and the lesson
  list of the day below it; the gradebook shows one category at a time and the side panel
  below the grid; `Transfer` stacks; the portal is checked route by route.
- Errors: COMMON 1.11 mapping; 401 returns to sign-in and keeps the route and an open
  form's draft; offline shows the kept rows with retry; a 409 state code shows the
  server's sentence in an `Alert` on the page that asked.

## 8. Klar coverage

| Module | Where |
|---|---|
| Klar, Settings, Locale, Theme, Layout, Text, Card, Icon, Icon.People / Calendar | everywhere |
| AppShell, SideNav, PageHeader, Breadcrumbs, Tabs, Link, Menu | frame, detail pages |
| Remote, RemoteView, Format, Date, Ids, Shortcut, Search | everywhere; `Search.highlight` on the search page |
| ServerList, FilterBar, SavedViews, Rule, Table | students, guardians, staff, courses, sections, notices, absence log, users, audit |
| **DataGrid** | three uses: register (5.1), gradebook scores (5.3), final grades (5.5); a fourth with the import (5.6) if S33, the last extension, is built. The main showcase of it among the ten |
| **TimeGrid** | timetable by room / teacher / group: resources with clash reasons and suggested slots, and the series scope ("this lesson only / every week from"); read-only weeks on student, staff and portal; month span in the term calendar (ext) |
| **Transfer** | roster editor |
| **WorkQueue** | approvals (5.5); absence follow-up (ext) |
| Calendar | day chooser for registers, timetable and cover; student attendance tab; portal |
| Form, Form.Spec, Form.Layout, Form.Submission, Form.Check, Validate | all forms; rows in student, course, gradebook setup; the close-term wizard (steps) |
| TextInput, TextArea, NumberInput, PasswordInput, SearchInput, MaskedInput, Checkbox, Switch, Radio, SegmentedControl | forms, settings, filters, the flag panel, the series dialog |
| Select | pickers everywhere; `serverSearch` for students, courses, sections |
| DatePicker, DateRangePicker | forms, notices, reports, the series dialog |
| Stat, Chart (line, bar, donut, heatmap) | start pages, reports, approvals |
| Timeline, Splitter, Sortable, InlineEdit, Accordion, Toolbar, DescriptionList, ListItem, CardList | histories, gradebook side panel, waiting list order, card comment, school settings, portal |
| StateMachine | section status, section grade status, term status |
| Stepper (via `Form.stepper`), Progress, Badge, Tag, Avatar, Kbd, Tooltip | close term, fill and load bars, statuses, the register legend |
| Modal, Drawer, ConfirmDialog, Toast, Popover, Overlay, CommandPalette, ShortcutHelp, LeaveGuard | overlays |
| ConflictResolver, Diff, AuditLog | 409 paths; audit |
| PermissionMatrix | roles page (read-only) |
| NotificationCenter, Indicator, Alert, EmptyState, ErrorState, StatusPage, Skeleton, Spinner, Button, ButtonGroup | feedback; `Indicator.count` on the bell (S21) |
| Extensions: **Kanban**, ContextMenu, DateTimePicker, Autocomplete (admissions, S28-S29); Markdown, MarkdownEditor, TreeSelect, Picking (messages, S25); SplitButton, Chart.sparkline (follow-up, S26); Money, MoneyInput (fees, S30-S31); FileDrop (import, S33) | S25-S34 |

95 distinct modules in the core rows above and 107 with the extensions. Campus is the
intended best showcase of DataGrid (three grids used all day), of Transfer and of
Calendar. For TimeGrid the main showcase is Northstar; Campus's own aspect is resources
with clash reasons and suggested slots, and the series scope.

Library gaps. For each: the line the lane reports under LIBRARY (the orchestrator copies
it to HANDOFF-B.md) and the app-side fallback, so no slice waits.

| Need | Request for HANDOFF-B.md | Fallback in the app |
|---|---|---|
| A flag or mark on a grid cell | `campus: DataGrid cells cannot carry a mark or tone per cell (gradebook flags: missing, excused, late)` | read-only "Flags" column + side panel (5.3) |
| Computed read-only column that follows typed values | `campus: a DataGrid read-only column shows the saved row, so an average does not follow unsaved cells` | preview in the status line and the side panel |
| Read-only per cell | `campus: DataGrid.readOnly is per column; a register wants Minutes editable only when the status is late` | editable column + page rule + server 422 (5.1) |
| Writing a cell from the app | `campus: DataGrid has no way to set a cell from the application ("All present", "use the suggestion")` | replace the rows, `Grid.revertAll`, a page `dirty` flag |
| One-key entry in a choice cell | none (works when labels are one letter) | one-letter labels + legend (5.1) |
| Pinned first column in a wide grid | `campus: DataGrid has no pinned column; the student name scrolls away with 12 assessments` | the category filter keeps the grid under 8 columns |
| Uneven periods in the time grid | `campus: TimeGrid slots are uniform; a bell schedule has breaks` | 15-minute slots, periods on quarter hours, the server snaps and refuses breaks |
| The grab and drop keys of TimeGrid in the module doc | `campus: ai/modules/Klar.TimeGrid.md does not name Space/Enter/Escape for a keyboard move; only website/TIMEGRID.md does` | S11 reads `website/TIMEGRID.md` |
| A second action in ConfirmDialog | none (by design) | `Modal` with `Radio` (5.2) |
| Destinations per card on a board | `campus: Kanban cannot limit which columns a card may move to` | the server's 409 `invalidTransition` (5.6) |
| Printing a timetable; drag on the board; `Form` binding for `Transfer`, `TreeSelect` | none (documented) | `Table` in print views; "Move to…"; state beside the form + `Form.outside` |

## 9. Tests

Go (target 110+ test functions in the core, every route hit). One file per area; the slice
in brackets writes the tests.

- `harness_test.go` [S1]: test server on the small seed with `s.now` fixed at
  `2026-12-14T10:20:00+01:00` (a Monday, period 3 running), helper `as(role)`,
  `pbkdf2Rounds = 1000`.
- `store_test.go` [S1, extended by every slice with a table]: `TestMigrateFreshAndAgain`,
  `TestSeedIsDeterministic`, `TestSeedEdgeCasesExist`, `TestDemoFixturesExist`,
  `TestClockFlagMovesNow`; [S8] `TestSeedTimetableHasOnlyThePlantedClashes` (three
  clashes and exactly three over-loaded teachers), `TestSeedSkipsNoSchoolDays`.
- `auth_test.go`, `http_test.go`, `list_test.go` [S1]: the tests of COMMON 1.5-1.12 and
  1.16, incl. `TestEveryWriteNeedsItsPermission`, `TestQueryRoutesWriteNothing`,
  `TestListInjection`, `TestSecurityHeaders`, `TestMessagesAreNorwegian`,
  `TestIdempotentReplay`, `TestIdempotencyKeyReused`.
- `access_test.go` [S1]: `TestGuardianGets403OnEveryStaffRoute`,
  `TestTeacherSeesLimitedStudent`, `TestMedicalNoteNeedsPermission`,
  `TestStudentConflictReturnsCurrent`; [S4] `TestTeacherExportHasNoContactData`,
  `TestBulkCountMatchesBulk`; [S5] `TestSearchRespectsPermissions`,
  `TestCourseCycleRefused`; [S12] `TestTeacherSeesOnlyOwnSectionsRegister`,
  `TestSubstituteTakesRegister`; [S20] `TestGuardianSeesOnlyOwnChildren` (404),
  `TestHomeroomTeacherSeesOwnGroupOnly`.
- `enrolment_test.go` [S6]: `TestEnrolFullSectionWaits`,
  `TestPrerequisiteBlocksAndOverride`, `TestStudentClashBlocks`,
  `TestDropPromotesFirstWaiting`, `TestPromotionSkipsClashing`,
  `TestCapacityRaisePromotes`, `TestRosterCheckThenApply`, `TestClosedTermRefuses`,
  `TestEnrolmentCountsMatchRows`; [S7] `TestMoveKeepsScoresAndPlace`,
  `TestWithdrawDropsAndPromotes`, `TestBulkStatusOnlyLeaveOrActive`.
- `timetable_test.go` [S8]: `TestRoomClash`, `TestTeacherClash`,
  `TestStudentClashNamesSection`, `TestDoubleLessonOccupiesBothPeriods`; [S10]
  `TestSoftClashNeedsOverride`, `TestMoveThisLessonOnly`, `TestBreakIsNotAPeriod`,
  `TestStartSnapsToNextPeriod`, `TestRegisterTakenBlocksMove`, `TestNoSchoolDayIsAClash`,
  `TestSuggestionsHaveNoHardClash`, `TestSubstituteMustBeFree`; [S11]
  `TestMoveSeriesRegeneratesFuture`, `TestSeriesKeepsChangedLessons`,
  `TestAddMeetingGeneratesLessons`, `TestDoubleOnlyOnAllowedPairs`.
- `attendance_test.go` [S12]: `TestRegisterDefaultsAndNotices`,
  `TestRegisterSaveCounters`, `TestRegisterStudentSetMustMatch`,
  `TestRegisterMinutesOnlyWhenLate`, `TestRegisterBeforeLessonRefused`,
  `TestRegisterConflict`, `TestStudentDaysMatchMarks`, `TestMyDayOnAWeekend`; [S13]
  `TestRegisterLockedAfterSevenDays`, `TestNoticeExcusesExistingMarks`,
  `TestNoticeDeleteRestoresAbsent`, `TestNoticePreviewCounts`; [S14]
  `TestLogNeedsARange`, `TestBulkExcuseAllMatching`, `TestBulkExcuseRefusesOver5000`,
  `TestAttendanceReportMatchesMarks`.
- `grading_test.go` [S15]: `TestGradingFixtures` (the 14 cases), `TestDropLowestOrder`,
  `TestExcusedLeftOutMissingIsZero`, `TestBandsUseShownTenths`.
- `gradebook_test.go` [S15]: `TestWeightsMustSumTo100`, `TestAssessmentLimits`,
  `TestGradebookGetHasPercentAndMark`; [S16] `TestScoresAllOrNothing`,
  `TestScoreCellConflictReturnsCurrent`, `TestScoreDecimalsRefused`; [S17]
  `TestAbsenceLimitGivesIV`, `TestOverrideNeedsReason`, `TestSubmitNeedsEveryMark`,
  `TestSubmittedIsReadOnly`.
- `terms_test.go` [S18]: `TestSubmitApproveReturn`, `TestTermStatusSteps`,
  `TestTermCloseNeedsAllApproved`, `TestCloseWritesFinalsAndReportCards`; [S19]
  `TestPublishedCardIsSnapshot`, `TestCardAbsenceDaysAndLessons`,
  `TestHomeroomTeacherWritesComment`, `TestGradesReportMatchesEnrolments`.
- `portal_test.go` [S20]: `TestPortalShowsPublishedOnly`, `TestGuardianReportsOnlyOwnChild`,
  `TestGuardianAbsenceBecomesNotice`, `TestPortalAbsenceDateLimits`.
- `dashboard_test.go`, `ticker_test.go`, `notifications_test.go` [S21]:
  `TestEachTileChecksItsPermission`, `TestMissingRegistersCountsStartedLessons`,
  `TestSimulateKeepsInvariants`, `TestTickerLeavesFixtures`, `TestRemindOncePer30Minutes`.
- `admin_test.go` [S22]: `TestDeactivatedUserSessionStops`,
  `TestLastAdministratorStays`, `TestNewUserNeedsLongPassword`, `TestAuditListFilters`,
  `TestBandChangeMovesBoundaryMark`, `TestTermDatesOnlyWhilePlanned`.
- `export_test.go` [S4, S14], `perf_test.go` [S24]: `TestStudentsExportGuardsFormulas`,
  `TestExportRowsEqualTotal`; `TestListBudgets`, `TestDefaultListsUseIndexes` (both
  skipped with `-short`); `TestNoUnbuiltExtension` [S24, kept green by every extension
  slice]: every permission guards a route, every role has a demo user and a permission.
- Extensions: `messages_test.go` [S25] (`TestTeacherAudienceLimited`,
  `TestAudienceExpandsAndDeduplicates`, `TestRecipientsSnapshot`); `followups_test.go`
  [S26] (`TestFollowupOpensOnChronicAbsence`, `TestWarningOpensOnceAtThreshold`,
  `TestActionWritesContactNote`, `TestRestrictedNotesOfficeOnly`); `cover_test.go` [S27]
  (`TestCoverListsUncoveredLessons`, `TestFreeTeachersRanked`); `admissions_test.go`
  [S28, S29] (`TestStageTransitions`, `TestInvalidTransition`, `TestInterviewLimit`,
  `TestOfferNeedsPlace`, `TestEnrolCreatesAdmittedStudent`,
  `TestAdmittedStudentNotInRegisters`, `TestReviewingNeedsDocuments`,
  `TestBulkOfferAllOrNothing`, `TestLapsedOfferFreesPlace`); `fees_test.go` [S30, S31]
  (`TestInvoiceStatusDerived`, `TestZeroInvoiceIsPaid`, `TestPaymentOverBalanceRefused`,
  `TestReversalRestoresStatus`, `TestVoidWithPaymentRefused`, `TestTotalsPerCurrency`,
  `TestBillingRunTwiceCreatesOnce`, `TestSiblingDiscountEldestPaysFull`,
  `TestRunUsesBillingCurrency`, `TestReminderOncePer14Days`, `TestCreditNoteNetsOut`,
  `TestKidCheckDigit`, `TestTeacherListHasNoBalance` [S30]); `calendar_test.go` [S32] (`TestNoSchoolDayCancelsLessons`,
  `TestNoSchoolDayRefusedWithRegisters`, `TestNoSchoolDayRestore`); `import_test.go` [S33]
  (`TestImportPreviewFlagsDuplicates`, `TestImportAllOrNothing`); `reissue_test.go` [S34]
  (`TestReissueKeepsOldCard`, `TestBatchPrintHasEveryStudent`,
  `TestExcuseBatchRevertRestoresCounters`).

Elm (`tests/`, set up by S3; 30+ cases in the core): `RouteTest` (round trip of every
route; every slice adds its routes), `ApiTest` (`listUrl`, `toSubmission`), `FormTest`
(`Form.Check.roundTrip` for the student, course, gradebook setup and close-term forms),
`TimetableTest` [S8] (lesson to `TimeGrid.event` and back across the clock change of 25
Oct 2026 with a custom zone; a time to its period, with the snap rule), `GradingTest`
[S15] (the same 14 fixtures as Go, written out in both), `RegisterTest` [S12] (merging
`changes` over the rows; the minutes rule).

Browser. Three files from S2 on, each with its own server and under 600 lines and 4
minutes (COMMON 1.1 names one file; one file would pass 600 lines by S10, so the split is
made at the start): `scripts/browser.test.mjs` (the common cases and the portal),
`scripts/browser-office.test.mjs` (students, enrolment, timetable),
`scripts/browser-teaching.test.mjs` (registers, gradebook, term grades). A slice that
would take a file past 550 lines starts a new `scripts/browser-<area>.test.mjs` (expected:
`-timetable` at S10 or S11, `-term` at S18, one for the extensions) and reports it under
SHARED. `package.json`'s `test:browser` runs them all; SHARED asks the orchestrator to
list them in `apps.json`.
`scripts/server.mjs` holds the helpers of COMMON 4.1 while `apps/testkit/app.mjs` does not
exist (about 150 lines) and starts each server with `--demo --seed-size small --clock
2026-12-14T10:20:00+01:00`. The 16 common cases C1-C16 of COMMON 4.3 (C4 on students, C5
and C6 on the student form, C15 on the students CSV and the report card print route, C16
on the registers-missing tile) plus these journeys, each one written by the slice in
brackets:

- J1 Register [S12]: Ingrid opens the due lesson from My day; `A`, Enter, ArrowDown, `L`,
  Tab, `10`, Enter, Ctrl+S; the API holds 1 absent, 1 late with 10 minutes, the noticed
  student excused, the rest present; the day list says taken.
- J2 Register rules [S13]: a lesson at least 8 days old is read-only for the teacher with
  the reason; the registrar can amend it; the registrar records a notice for a student
  marked absent in J2's own lesson, the preview says "1 mark", and after saving the API
  holds excused.
- J3 Gradebook [S16]: type three scores; focus the first cell of "Test 4" and paste a
  column of five whole numbers the way case i of `scripts/datagrid-browser.test.mjs`
  does (set the value of `document.activeElement`, the grid's hidden text box, to the
  TSV and dispatch an `input` event with `inputType: 'insertFromPaste'`; never a class
  selector); the grid's status says "Pasted 5 cells"; the unsaved count shows 8; save;
  Average and Mark of one student equal the API's values.
- J4 Gradebook conflict [S17]: Jonas saves a cell through `api`; Ingrid saves the same
  cell; the resolver lists that cell; "keep mine" saves; the API holds hers. A flag-only
  edit in the side panel makes the page dirty and is saved.
- J5 Timetable clash [S10]: the registrar moves a lesson with the drawer's "Move…" to a
  room and period taken by another lesson (read from the API); the alert names the room
  clash; the API still has the old slot; choosing the first suggestion saves and the API
  has that slot.
- J6 Timetable move by keys [S11]: in "Day by room" open the drawer of Mathematics 10-2
  at 10:45 and close it with Escape (focus is back on the event), Space, ArrowRight once
  (room B205, fixture F2), Enter; the pending draft is drawn; "This lesson only", Save;
  the API has room B205 for that date and the meeting is unchanged. The time is not
  changed in the keyboard case.
- J7 Enrolment [S7]: roster editor of Drama 9-1 (Term 2), move Nora Vik and Elias Moe in;
  Check shows one "enrol" and one "wait at 1"; Apply; the API agrees.
- J8 Promotion [S7]: drop an enrolled student of Chemistry 11-1; the confirm names Jonas
  Lie; afterwards the API shows him enrolled with an event `promoted`.
- J9 Prerequisite [S7]: in the roster editor of Mathematics R 11-1 the registrar sees
  Selma Aas disabled with the reason; as administrator Check shows "blocked: prerequisite"
  with a reason field; with a reason Apply enrols and the API holds the override.
- J10 Term grades and close [S17-S20, extended by each]: Ingrid submits Mathematics 10-2
  (S17); Marte sees it in Approvals with the distribution, returns English 9-2 with a
  note and approves Mathematics 10-2 (S18); the test approves every other section through
  the API, Marte walks the close wizard, and the API has draft report cards (S18);
  publish for one group, the print route shows the same marks as the API (S19); the
  guardian sees the card (S20).
- J11 Guardian [S20]: Kari sees two children; the address of another child shows Not
  found; `/students` shows No access; a direct `PUT /api/students/1` answers 403; she
  reports absence for tomorrow, and the API's register for one of the child's lessons
  tomorrow opens with that student excused.
- J12 Absence log [S14]: the count on screen equals the API total; "Mark excused" on all
  matching shows the confirm with the same count; after it the API holds no `absent` row
  in the filter and the counters of one touched lesson agree with its marks.
- J13 Substitute [S12]: the test sets Jonas as substitute of one of Ingrid's lessons
  through the API; Jonas sees it under My day, opens the register and saves; Ingrid's
  other lessons are not in his list.
- J14 Series [S11]: move a lesson with "Every week from" its date; the API has a new
  meeting from that date, the old one ended the day before, and the answer's `kept`
  names the lesson that had a register.
- T1 Tour [S24]: the eight demo steps of section 1, in order, as one journey.
- Extensions: J15 Messages [S25] (compose to group 10B; the count equals the API's;
  send; the guardian's inbox shows it unread; opening marks it read; the staff detail
  shows 1 read). J16 Follow-up [S26] (the queue lists Yusuf Farah with "limit exceeded";
  "Contacted" with a note selects the next item, by `j` and Tab; the note is on his Notes
  tab). J17 Cover [S27] (record an absence for Ingrid today; her lessons are listed;
  assign the first free teacher; the API has the substitute). J18 Admissions [S28, S29]
  (move Aksel Brenna from Accepted to Enrolled; `/api/students` has him with status
  `admitted`; a 13th card into Interview shows the board's refusal text; Applied to
  Offered shows the server's message and the card is back). J19 Fees [S30, S31] (billing
  preview and run for Term 2; the count equals the active students without an invoice;
  a second run creates 0; issue one, record a part payment, balance and status change; a
  payment over the balance shows the field error; an EUR invoice is in no NOK total).
  J20 Calendar [S32] (mark a future day no school; the confirm has the lesson count; the
  API's lessons of the day are cancelled; unmark restores them). J21 Import [S33] (drop
  the sample CSV; the grid shows two problems; correct one cell, "Check again", import;
  the API has the rows as `applied`).

Extra runs: C11 (keys only) covers sign-in, J1 and saving a student; a run of C3 in
Norwegian + dark + compact (`C3-nb-dark`), asserting no English navigation label remains.

## 10. Slices

Marks as COMMON 3.5. "needs" lists the slices that must be `[x]` or `[~]`. One lane takes
one slice per run: the core in number order unless "needs" allows otherwise, the
extensions in the order they are listed under "Extensions" (not number order).

Model. Every slice is written for a Sonnet lane (track B has no other lane, COMMON
"Words used"). Slices that carry design judgement were cut in two so that neither half
needs more than the plan says: S3/S4 (the pattern), S10/S11 (timetable editing), S16/S17
(the gradebook grid). S24 is marked "opus": PLAN.md's model hint O means the orchestrator
does it itself; if it gives the slice to a Sonnet lane instead, the Done-when list is
written so that a lane can check it.

Sizes. S1 and S2 are new code in an empty directory, where run B1 measured 5 350 to
6 560 lines from one lane (COMMON 2.1); they are planned at 3 800 and 3 100, each as one
run with a written cut order (below), because every later slice stands on them. Every later
slice is planned at 900 to 1 950 new lines (average 1 550) and at most three screens; the
estimate is at the end of each slice as (Go incl. tests and seed / Elm incl. tests /
browser). That is a little over the 800 to 1 500 COMMON 2.1 expects, so the plan counts
on four to six core slices needing a second run (about 30 runs for the core). A lane
that sees at minute 40 that it will not finish builds the parts in the order written and
reports the rest under "left" (COMMON 3.3); the next run finishes the slice before
taking a new one. Core total: about 17 400 Go, 19 500 Elm, 3 500 browser.

Cut order for S1 and S2. Both are built in the parts below, in this order, each part
compiling and green before the next is started. A lane that is not inside the last part
at minute 45 stops after the part it is in, marks the slice `[~]` and lists the parts not
built under "left"; the next Campus run builds them, and only then is the next slice
taken. Part A is never left out: if part A is not green the slice is `[!]`. The second
runs this costs are among the four to six counted above.

| Part | S1 (server) | S2 (client) |
|---|---|---|
| A, first run always | The COMMON layout copied; `clock.go`, `zone.go`; the whole S1 migration (both table groups: a committed migration is not changed by a second run); auth, `say`, audit, idempotency and the three registrations; the permissions and `access.go`; the small seed of people and the academic structure with F1; `/api/session`, `/api/health`, `/api/demo-users`, `/api/preferences`; `GET /api/students` and `/api/students/{id}` with `studentView`; the reference lists; the three tiles; `harness_test.go`, the auth, list and access tests for these routes; the ready line. About 2 300 lines. | `elm.json`, `Main`, `Route`, `Api`, `Api/People.elm`, `Context`, `Clock`, `Copy` in both languages, `Ui`; sign-in with demo users; `AppShell` with navigation by permission, the user menu, the zone and clock; the start page with the three tiles; the Students list with filters and the query in the address; Not found and No access; `scripts/server.mjs` and the three browser files with C1, C2, C3. About 1 900 lines. |
| B | `POST` and `PUT /api/students` with guardian rows, `version` and their tests (S3 needs them). | The Student page with the Overview tab and the medical marker; Settings with preferences on the server and in `localStorage`; the guardian's minimal `/portal`; C8, C9, C10. |
| C | The lists and records of guardians, staff, courses, rooms and sections with their tests (S4-S6 need them). | `CommandPalette` with navigation, `ShortcutHelp`, toasts; the teacher's sections on the start page. |
| D | The full-seed sizes of the S1 tables and the edge-case students; `/api/changes`; the remaining COMMON 1.5-1.12 tests up to 30+; SPEC.md, README.md, FINDINGS.md. | None (documents are written in whichever part ends the run). The SHARED line for `apps.json` (Elm entry, `format` `src`, `lint`, `verify`, the three browser files; `tests` joins `format` with S3) is written by the run that ends part A, when `src/Main.elm` and the files exist. |

What a first run that stops after part A must still show: S1 answers the Done-when
statements about `GET /api/students`, the limited student record, `/api/session` and the
ready line; S2 passes C1, C2 and C3 (C3 over the routes that exist) with a clean
`npm run build` and klar-lint, and no navigation entry leads to a page that is not built.
For these two slices "needs" means `[x]`: S2 is not started on a half-built S1, nor S3 on
a half-built S2.

Rules for every slice:

- Follows COMMON 3.2-3.7. Server first with its Go tests, then the client, then the
  browser cases, then the documents.
- Both languages for every string it adds, client and server, with the vocabulary of
  section 7. Its shortcuts go into the one `Shortcut` list. Its routes go into
  `RouteTest`. Its screens enter the navigation only when they work.
- A new table means a new migration, its rows at the small and the full seed in the
  slice's seed file, its fixtures of 3.4, and a line in `TestSeedIsDeterministic` and
  `TestDemoFixturesExist`.
- Files. Unless the slice says otherwise it creates, for each area it names, the Go file
  of section 6 with `<area>_test.go` and `seed_<area>.go`, and in the client
  `src/Api/<Area>.elm`, one `src/Page/<Screen>.elm` per screen and the area's
  `src/Copy/<Area>.elm`; it touches the shared files listed under "Must not touch".
- Every route it adds is in `routes.go` with its permission and is hit by a Go test.
- Its browser cases are added to the file named; C3 (the route sweep) gets its new
  navigation entries.
- Updates SPEC.md (screen states), README.md (the "Against the bar" numbers) and
  FINDINGS.md.
- Verify: the commands of COMMON 3.6 for `apps/campus`, all green; while working
  `go test ./server -short -run '<the tests named in the slice>'`. From S3 on (when
  `tests/` exists) also `(cd $APP && npm run test:elm 2>&1 | tail -30)`, as COMMON
  3.6 lists it (the script is COMMON 1.20's; never `npx`). A lane does not run
  full-seed tests; where a slice adds one, Done-when says "exists and compiles" and the
  orchestrator runs it and files failures under Discovered.
- Must not touch: anything outside `apps/campus/` except its own line in this file; a
  committed migration; the files of an area the slice does not name, except `routes.go`,
  `Route.elm`, `Main.elm`, `Copy*.elm`, `seed.go`, `fixtures.go` and the test and
  document files, which every slice extends.

### Core

- [x] S0b B4 bf43d44: built from the old two-line plan before this one was read: SPEC, 5 migrations, seed (288 students, 96 courses, 20 160 attendance rows, 13 824 grades), ~40 endpoints, 3 roles, audit, idempotency, 409 versions, 10 Go tests; no client. Port, name and cookie follow this plan; roles and tables do not. Not S1: S1 reconciles it (see section 0).

- [x] **S1 Server foundation** fcf2930 (B8; orchestrator: go test (full, with TestFullSeed) ok 460 s under load, gofmt clean; build is go vet + go build until S2 adds src/Main.elm and restores the elm build plus test:elm/test:browser in verify) B8 lane: parts A-D done; B7 "hang" was a 3-min compile under load, suite runs in 18 s; 53 Go tests (52 -short) PASS, gofmt/vet clean; added POST/PUT students (guardian rows, 409 current), guardians, staff, courses/{id}, sections lists and records; full seed fixed (room codes, student seat key) and smoke-run: 1 285 students, ready in 0.6 s; package.json build = go vet + go build until S2; SPEC/README/FINDINGS rewritten; left: nothing (orchestrator: run TestFullSeed without -short). (sonnet; needs: none). Goal: a running, tested server with
  people, the academic structure and the clock.
  Server: the layout of COMMON 1.1-1.2 copied from the reference files (Ledger's store,
  http, list; Tracker's token hash and throttle); `clock.go` with `--clock` (6.3);
  `zone.go`; the migration for 3.1 "People and access" and "Academic structure"; auth,
  audit, idempotency, `say`; the `read` / `write` / `query` registrations; the core
  permissions of section 2 and `access.go` (`studentView`, `teachesSection`,
  `homeroomOf`, `guardianOf`); `seed.go`, `seed_people.go`, `seed_academic.go` with the
  bell schedule, the block rule and the relative calendar of 3.4 (terms with their
  statuses; sections with block, group and teachers; no enrolments, meetings or lessons
  yet), fixture F1, the edge-case students; the routes marked S1 in 6.1.
  Client: none.
  Files: everything under `apps/campus/server/`, `go.mod`, `go.sum`, `package.json`,
  `scripts/run.mjs`, `.gitignore`, `public/index.html`, `public/boot.js`,
  `public/print.css`, `public/embed.go`, `SPEC.md`, `README.md`, `FINDINGS.md`.
  Done when: `go test ./server -short` passes with 30+ tests incl. the S1 tests of section
  9; `GET /api/students?yearLevel=10&sort=name` answers 12 items on the small seed and an
  unknown sort answers 422; a teacher's `GET /api/students/{id}` for a student they do
  not teach has no `email`; `GET /api/session` has `nowMs` equal to the `--clock` instant
  (within a second) and `zone.eras`; `GET /api/dashboard/students` answers a number; the
  server prints `Campus ready at http://127.0.0.1:8807`; no Go file over 600 lines.
  SHARED: nothing for `apps/apps.json` yet. The entry comes with S2: `scripts/apps/run.mjs
  build` runs `elm make` on every entry and `test-browser` runs every listed file, so an
  entry before `src/Main.elm` and the browser files exist breaks both for all apps.
  Not: no enrolment, timetable or attendance table; no bulk, CSV or saved views (S4).
  Built in parts A to D of "Cut order for S1 and S2"; a run that ends early leaves the
  later parts under "left". (3 800 / 0 / 0)
- [x] **S2 Client shell, students, start page, browser files** 9e1d817 (B8; orchestrator: go test -short ok 25 s; browser file alone 12:17Z: 7 of 8, C8 roles failed after 22.7 s (the lane saw 8/8): next run reruns it alone and fixes C8; then add campus to apps.json (elm src/Main.elm -> public/main.js, format/lint src, verify, browserTests apps/campus/scripts/browser.test.mjs); part C palette, shortcut help and toasts still to build; red for INDEX 5.2) B8 lane (S2 parts A, B and the teacher's sections of C): shell, sign-in with demo users, start page with 3 tiles, students list with year/group/status filters in the address, student page (Overview, medical marker), settings (server + localStorage), guardian /portal home (new GET /api/portal/children), nb/en; 54 Go tests, one browser file with C1 (x2), C2, C3, list reload, C8, C9, C10; left: CommandPalette with navigation, ShortcutHelp, toasts (part C), the browser-office and browser-teaching files (first slice with a case makes them), the apps.json SHARED entry (see report) B9 lane: part C built (Chrome.elm: CommandPalette with navigation, ShortcutHelp, global shortcuts g h / g s / g i, toasts for saved settings), case C11 added; C8 passed 8/8 in 3 of 3 runs (not reproduced; sign-in helper now checks that the typed text landed before submit); C11 flaked (palette did not open in 2 of 4 runs, cause not found); left: C11 flake, browser-office/browser-teaching files (S3), apps.json entry (SHARED) (sonnet; needs S1). Goal: **B9 orchestrator: cd19a1b (build, klar-lint; lane go test -short ok 42 s); still [~]: C11 flake.** **B11: [x] 99b0450 (Opus lane: focus moves to app-shell at session start (Chrome.focusShell), C11 keys paced by frames; browser 9/9 twice under load; C8 not reproduced, a stalled sign-in POST under load); apps.json entry 5e7207c.**
  sign in, navigate, see students, in both languages, with the browser harness in place.
  Client: `elm.json`, `Main`, `Route`, `Api`, `Api/People.elm`, `Context`, `Clock` (the
  server-clock offset of 3.3), `Copy` with the vocabulary of section 7, `Ui`; sign-in
  with demo users; `AppShell` with navigation by permission, user menu, the school zone
  and clock from the session, preferences on the server and in `localStorage`;
  `CommandPalette` with navigation, `ShortcutHelp`, toasts; the start page `/` with the
  three tiles of screen 2 (each its own request and retry) and, for a teacher, their
  sections; Students list on `ServerList` with filters and the query in the address;
  Student page with the Overview tab and the medical marker; Settings; Not found; No
  access; a guardian lands on a real minimal `/portal` that lists the children as cards
  with year and group. The Search page comes with S5; until then the palette has
  navigation only and the shell shows no search entry that leads nowhere.
  Browser: `scripts/server.mjs` (helpers, `--clock`), the three test files; cases C1, C2,
  C3, C8 (teacher and guardian), C9 (navigation, a heading, the client message of the
  empty sign-in form, the server's 401 message, a date of birth and the students tile
  number in Norwegian; persists), C10.
  Done when: `npm run build` and klar-lint are clean; C1, C2, C3, C8, C9, C10 pass; the
  students list survives reload with a filter in the address; the start page shows
  "Monday 14 December" from the server's clock while the machine's date differs (asserted
  in C1); `Main.elm` under 600 lines; no navigation entry leads to an unbuilt page.
  SHARED: add campus to `apps/apps.json` (Elm entry `src/Main.elm` to `public/main.js`,
  `format`, `lint`, `verify`, the three browser files); `tests` joins `format` with S3.
  Not: no form, no bulk action, no tabs beyond Overview. Built in parts A to C of "Cut
  order for S1 and S2". (0 / 2 650 / 450)
- [x] **S3 Student form with the conflict path** (sonnet; needs S2). 84cc02c, aa281c5 (B13 L1 finished: GuardMsg no longer clears the dirty mark on focus messages, guardian rows merge in the conflict view, leave-dialog and guardian-conflict browser cases; office 7/7, main file 8/9 under load with C8 green alone. B12 L8: form + guardian rows, 409 path, LeaveGuard, Ctrl+S, n, Main split into Main/Types/View/Frame, elm-test 25, browser-office C5 C6 C7 C13 + keys; orchestrator: browser 9/9 + office 5/5 alone, elm-test 25, in apps.json; left: side navigation bypasses LeaveGuard (first thing next run), the conflict merge covers student fields not guardian rows, n and Escape on the leave dialog untested in a browser) Goal: one form done
  with every quality item, for later forms to copy.
  Client: `Page/StudentForm.elm` (create, edit) with guardian rows, the client rules of
  screen 5, server field errors on rows, 409 with `ConflictResolver`, `LeaveGuard`,
  Ctrl+S, `n` on the list; `tests/` with `RouteTest`, `ApiTest`, `FormTest`.
  Server: only what the form shows to be missing (the write routes exist from S1).
  Browser (`browser-office`): C5, C6, C7, C13.
  README: section "Patterns": which file to copy for a form, its tests and its cases.
  Done when: C5, C6, C7, C13 pass; a duplicate guardian email lands on its row's field;
  the 409 case keeps the draft and saves the merged value; `Form.Check.roundTrip` passes;
  elm-test has 8+ cases; the README section exists.
  Not: the students list, guardians pages. (150 / 1 150 / 250)
- [x] **S4 Students list complete, guardians** (sonnet; needs S3). a23c0f9, 2c98c3a (orchestrator: go ok, elm-test 33, office 8/8; main browser file 10/14 under track A's parallel load, each failing case green alone - RED for B14: make the file pass whole (C8 after C2/survives flakes; 20 s waits)) B13 L16: done: server (export.csv, bulk + count, saved views, guardian POST/PUT, primary guardian in list; 9 new Go tests), students list (saved views, bulk with count confirm, both CSV, empty states, primary guardian), History tab; browser C4, C12, C15-CSV, bulk, saved view pass; B13 L25: Guardians list, detail with History, drawer edit with 409 ConflictResolver, nav, palette, README drawer pattern, SPEC screen 6 built, browser case guardian edit (nothing left). Goal: one list done
  fully, and guardians.
  Server: `GET /api/students/export.csv`, `/bulk/count`, `/bulk`, saved views, guardian
  writes; the primary guardian in the list answer (not in a limited row).
  Client: saved views stored per user with the two seeded views; bulk actions with the
  count confirm; both CSV exports; the History tab (`AuditLog` with `Diff`); Guardians
  list, detail and drawer edit.
  Browser (`browser.test.mjs`): C4, C12, C15 (the CSV half).
  README "Patterns": list, detail page, drawer edit, a browser case.
  Done when: C4, C12, C15-CSV pass; `TestTeacherExportHasNoContactData`,
  `TestBulkCountMatchesBulk`, `TestStudentsExportGuardsFormulas`, `TestExportRowsEqualTotal`
  pass; "all matching" shows the server's count before it runs; a saved view survives
  signing in again.
  Not: attendance or balance columns (S13, S30). (500 / 1 000 / 200)
- [x] **S5 Catalogue, staff, rooms, search** (sonnet; needs S4). 12b87c9 (B16 orchestrator: build, elm-test 43, go -short ok, browser 14/14 + office 15/15 alone; B16 L2 lane (opus) verified B15's dead lane diff whole: 409 ConflictResolver on course form + staff/room drawers, New staff member drawer, course LeaveGuard + Ctrl+S, TestStaffAndRoomStaleVersion) 0616cfc client (orchestrator: build, elm-test 42, browser 25/25 then 8/14 under load, then 14/14: the main file is still flaky; left: 409 merge on course/staff/room forms, staff create form, course LeaveGuard) f3c3390 (orchestrator: server part committed, go ok, browser 22/22; browser flake fixed in the same commit) B14 L7 lane: client done: courses list/detail/form with prerequisite rows (422 on the row), staff list/detail/drawer, rooms table/drawer, Search page, palette server section, 4 routes in C3 (8 addresses), browser-office cases Search / courses cycle / staff and rooms, FormTest course form; browser 14 + 11 green, elm-test 42; left: 409 merge on the course, staff and room forms, a create form for staff, a leave guard on the course form.
  Server: writes for courses (prerequisite rows, the cycle check), staff, rooms;
  `search.go`; seed the prerequisites.
  Client: courses list, detail, form with prerequisite rows; staff list, detail (sections
  and load) and drawer form; rooms table with drawer form; the Search page and the
  palette's server section.
  Browser (`browser-office`): C3 gets the four entries; one case "Search": `sol` shows
  grouped results, a teacher's results have no guardians.
  Done when: the four lists pass `checkPage` in C3; a prerequisite cycle answers 422 on
  its row and the form shows it there; `/search?q=sol` shows grouped results by
  permission; `TestCourseCycleRefused` and `TestSearchRespectsPermissions` pass;
  `FormTest` covers the course form.
  Not: sections pages (S6). (550 / 1 100 / 100)
- [x] **S6 Sections and the enrolment engine** (sonnet; needs S5). 86916f77 (B17 orchestrator: go -short ok, browser-office 15/15, build; L8 lane: F2/F5 at both sizes, fixture error no longer hidden, TestFullSeed 8.5 s and TestEnrolmentCountsMatchRows 5.6 s green without -short, browser 14/14; clash by block stays until S8; cf67ea3e moved export/bulk onto klar-go Ctx.All). 12b87c9 (B16 orchestrator: same checks green; L2 lane: migration 3 enrollments + events, enrolment.go checkEnrolment/enrol/recount/promote, roster.go routes, seed_enrolment.go with F3/F4, 9 Go tests, /sections list + section page with fill bars, StateMachine, Roster/Waiting/History tabs, capacity drawer; B16 L19 lane built F2 + F5 (seed_enrolment.go, TestFixtureF2/F5): green at -short and in both browser files, but RED at the full seed (TestFullSeed: "F2 needs 14 students of 10B with block D free (0)": the full seed keeps Spanish 10-1 in block D while the fixture moved it to C only at the small seed path); stashed as autobuild-b-B16-campus-S6-F2F5-fullseed-red-2219Z (apply by SHA 2364cfa8), fix the full-seed path, then run TestFullSeed + TestEnrolmentCountsMatchRows without -short (both green at 8813175 without the fixtures); Clock.elm era fix committed 8813175; left: fixtures F2 (Spanish 10-1 from 10B) and F5 (Mathematics R 11 replacing an elective, Selma Aas mark 3 in MAT10), full-seed TestEnrolmentCountsMatchRows not run, clash by block until S8, F3 at small seed is 5 of 5) Goal: the rules of 5.4
  on the server, and sections on screen.
  Server: the enrolment migration; `enrolment.go` (`checkEnrolment`, promotion, counts);
  `seed_enrolment.go` (four terms, final marks in the closed terms, waiting lists in Term
  2, fixtures F2 (the Spanish half), F3, F4, F5); `sections.go` PUT; the routes marked S6.
  Client: Sections list with the term `Select`, fill bars and filters; section detail
  with the Roster and Waiting list tabs (read-only), History, the status `StateMachine`
  and the capacity drawer.
  Done when: the nine S6 tests of `enrolment_test.go` pass; no section of the small seed
  is over capacity and counts equal rows (`TestEnrolmentCountsMatchRows`; the same test
  without `-short` at the full seed exists and compiles); with the term `Select` on Term
  2, Chemistry 11-1 shows a full bar and 3 waiting, and its Waiting list tab names Jonas
  Lie first; raising a full section's capacity by one enrols its first waiting student
  (`TestCapacityRaisePromotes`; no browser case changes F3, which J8 needs); the sections
  list is in C3 and survives reload with the term in the address.
  Not: the roster editor, drop, move (S7). (1 250 / 600 / 100)
- [x] K1 ddd7b8be: server onto klar-go by the klar-go merge (B17 L1, Opus): server 5736 -> 4872 lines, migration 4 klar_tables; go -short ok, browser 14/14 + office 15/15. KLAR-GO GAPs kept app-local: listAll (a list without paging, for export/bulk), noStorePage (index.html no-store)
- [x] **S7 Roster editor and enrolment actions** (sonnet; needs S6). 632e42cd (B17 orchestrator: go -short ok, elm-test 43, browser 14/14 + office 18/18 alone). B17 L17 lane: done, all Done-when green (3 Go tests, J7-J9, build, elm-test 43, browser 14 + 18); left: SPEC/README/FINDINGS not updated, no browser case for the student Enrolment tab (Drop, Change section, Withdraw), no Go test of the 'alternatives' field.
  Server: `roster.go` additions if needed; `/enrolments/{id}/move`; withdraw preview and
  withdraw; the bulk status limit.
  Client: `Page/Roster.elm` (`Transfer`, "Add group…", Check, verdict table, override
  reason, Apply, `LeaveGuard`); Drop with the promotion confirm; waiting list order with
  `Sortable`; the student Enrolment tab with Drop and Change section; Withdraw.
  Browser (`browser-office`): J7, J8, J9.
  Done when: J7, J8, J9 pass; `TestMoveKeepsScoresAndPlace` (scores part skipped until
  S15 adds scores: the test then gains its assertion), `TestWithdrawDropsAndPromotes`,
  `TestBulkStatusOnlyLeaveOrActive` pass; the withdraw confirm lists the consequences
  from the server; leaving the roster editor with unapplied moves asks.
  Not: no wizard. (450 / 1 050 / 250)
- [x] 5db1d73e (B18 orchestrator: gofmt, vet, go -short 12 s, build, elm-test 53, lint 0 warnings, browser 16/16) **S8 Timetable data and the day view** (sonnet; needs S6). B18 L7 lane: done: migration 5, seed_timetable/seed_calendar (planted faults, no-school days, rooms), clashes.go read side, GET /api/timetable /calendar /timetable/clashes, meetings in the section answer, /timetable day view (TimeGrid, Calendar, drawer), Meetings tab, TimetableTest (8 cases), 6 Go tests, 2 browser cases + C3 entry; also the missing-settings lint warnings fixed (0 warnings); left: SPEC row only partial by design (S9+).
  Server: the timetable migration (`meetings`, `lessons`, `calendar_events`);
  `seed_timetable.go` (meetings from the block grid with doubles, lessons for both terms
  skipping no-school days, the holidays, the planted faults, F2's rooms); `clashes.go`
  with `findClashes` (read side) and period-range comparison; `GET /api/timetable`,
  `/calendar`, `/timetable/clashes`; `meetings` in the section answer.
  Client: `src/Timetable.elm` (the one place lessons become `TimeGrid` events) with
  `TimetableTest`; the Timetable screen with "Day by room" (building `Select`, room
  pager), the date `Calendar` with no-school days marked, the read-only lesson drawer;
  the section Meetings tab.
  Done when: `TestSeedTimetableHasOnlyThePlantedClashes`, `TestSeedSkipsNoSchoolDays` and
  the four S8 tests of `timetable_test.go` pass; the day view of building B at the test
  clock shows Mathematics 10-2 in B204 at 10:00 and the now line inside period 3
  (browser assertion on the event's accessible name and on the grid's current-time
  text); a lesson in the week of 25 Oct 2026 is drawn at its school time (elm-test); the
  timetable is in C3; `go test -short` stays under 60 s.
  Not: no editing, no week view. (1 100 / 550 / 100)
- [x] **S9 Week views and the clash report** 35a17b2d + 722e4945 (B19: --clock-stopped for tests fixed the drifting now-line case; Timetable 791, Section 767 lines; go -short 33 s, elm-test 55, browser 22/22 + office 18/18 for me; clash rows link to weeks, not slots: S10 may add weekday/period to termClashes). B19 orchestrator: 35a17b2d (gofmt, vet, go -short 34 s, build, elm-test 55, office 18/18; browser 21/22 in the full run, the building-B day view case failed at 2.2 s and passed alone); LEFT: Page/Timetable.elm 1045 lines > 800 (split), find why the building-B day-view case failed in the full run (narrow flag from the new onResize?). (sonnet; needs S8). B19 L10 lane: done: Week view (teacher/room/group), week on staff detail and student Overview, lessons this week on Rooms, /timetable/clashes with three tabs, t [ ] keys, 390 px list layout (asserted), server group/student/teachers params, 4 Go + 2 elm-test + 6 browser cases, both browser files green; left: Page/Timetable.elm is 1045 lines (over 800, split before S10), clash rows link to the room/teacher week, not a slot. B19 L16 lane: done: Timetable.elm split (791 lines; new Page/TimetableDay.elm, TimetableLesson.elm), Section.elm split (767; new Page/SectionParts.elm), flaky building-B case fixed at the cause (server --clock ran on, so the grid read 10:21 after a minute of the run; new --clock-stopped flag used by scripts/server.mjs, test unchanged); browser.test.mjs 22/22 green; left: clash rows still link to the room/teacher week, not a slot.
  Client: the "Week" view for a teacher, a room or a homeroom group; the weekly timetable
  on staff detail and student Overview; lessons-this-week on Rooms; the Clash report with
  its three tabs; the 390 px layout of the timetable (one day and a list); `t`, `[`, `]`.
  Server: only query parameters that S8 lacks (`group`, `student`).
  Done when: the week view of Ingrid Solberg shows her lessons of the clock week; the
  group view of 10B shows only sections with `group_id` of 10B and the caption; the clash
  report lists exactly three clashes and three over-loaded teachers on the small seed; a
  teacher sees the timetable read-only; at 390 px the timetable route has no sideways
  scroll (asserted here, not left to S23).
  Not: no write. (150 / 900 / 150)
- [x] **S10 B20 1d5b7c0a (orchestrator: gofmt, vet, go -short 21 s, build, elm-test 57, browser 22/22 + office 18/18 + timetable 3/3 alone; apps.json browser-timetable). Left for later: browser-office 613 lines (split J7-J9 enrolment next). B20 lane: done: week grid reloads after a save (WeekPlan.reload, browser case waits for the new room code), clash rows link to the day view at date/building/room page (locateClashes, 1 Go test), 409 clash body read with Remote.withBody/extension (2 elm-test), browser-office split into browser-timetable.test.mjs (J5 + 2 cases), SPEC/README/FINDINGS; left: apps.json must list browser-timetable.test.mjs, browser-office.test.mjs is 613 lines (> 600; the enrolment cases J7-J9 + sections F3 are the next split). B19 orchestrator: 817d59f4 (gofmt, vet, go -short 17 s, build, elm-test 55, office 19/19 incl. J5, browser 21/22 under load: C3 sweep 24 s timeout, green alone); LEFT: the week grid does not refresh after a save, SPEC/README/FINDINGS, split browser-office.test.mjs (645 lines) into browser-timetable.test.mjs (+ apps.json, package.json), KLAR GAP marker for the 409 clash body in current (Problem extension members).  B19 L22 lane: done (PATCH lesson, check, suggest, free-teachers, findClashes, drawer actions, J5, 8 Go tests); left: week grid not refreshed after a save, clash rows still link to weeks, SPEC/README not updated.** **S10 Timetable changes by form, with clash rules and suggestions** (sonnet; needs
  S9). Goal: every change of one lesson through the drawer, refused with reasons.
  Server: `PATCH /api/lessons/{id}`, `POST /api/timetable/check`, `/suggest`,
  `/free-teachers`; the write side of `findClashes` (hard and soft, snap rule);
  `coversLesson` in `access.go`.
  Client: the drawer's actions Move… (form with suggestions as buttons), Change room,
  Substitute (a `Select` of free teachers), Cancel and Restore; the clash `Alert`; a soft
  clash with the override reason for the administrator.
  Browser (`browser-office`): J5.
  Done when: the eight S10 tests of `timetable_test.go` pass; J5 passes; a refused change
  leaves the API unchanged and the drawer open with the alert; a teacher sees no action
  in the drawer; `findClashes` is the only place a clash is decided (grep shows no second
  query for room or teacher overlap).
  Not: no gesture, no series. (850 / 650 / 150)
- [x] **S11 B20 534df303 (orchestrator: gofmt, vet, go -short 38 s, build, elm-test 58, browser 22/22 + office 15/15 + timetable 7/7 + enrolment 3/3 alone; apps.json browser-enrolment). Left: Page/TimetableGesture.elm 853 lines > 800 (split in S12). Timetable gestures, series changes, added lessons** (sonnet; needs S10). B20 lane: built and verified (4 S11 Go tests, J6, J14, spring-back and Add-a-lesson cases pass); DELETE meetings has no button; J14 keeps a cancelled lesson (no registers exist before S12).
  Reads `website/TIMEGRID.md`, "Decisions" item 9 "Keyboard", besides the module doc.
  Server: `meetings.go` (`PATCH`, `POST`, `DELETE` meetings, `POST /api/lessons`) with
  the series rule of 5.2.
  Client: gestures read with `TimeGrid.change`, the pending draft, the "This lesson only
  / Every week from" `Modal`, spring-back with focus on the event, resize to a double,
  "Add a lesson" from an empty slot.
  Browser (`browser-office`): J6, J14.
  Done when: the four S11 tests pass; J6 and J14 pass; a refused gesture leaves the grid
  as it was with focus on the event (`TimeGrid.focusEvent`) and the alert shown; the
  answer's `kept` list is shown after a series change; no text promises a behaviour the
  grid lacks (no "drag to copy").
  Not: cover (S27). (600 / 550 / 200)
- [x] **S12 60083589 (B21 L4: Timetable.elm 898 -> 783, RegisterTest 13 cases (elm-test 71), F7 shares exact on the Physics 11 and English 11 sections Yusuf is actually in (11-2, not 11-1: enrolment by group; noted in FINDINGS), TestYusufShares; five browser files green alone). B20 orchestrator: 3dccfd72 (gofmt, vet, go -short 26 s, build, elm-test 58, browser 22 + office 15 + timetable 7 + enrolment 3 + teaching 3 alone; apps.json browser-teaching); LEFT: RegisterTest elm-test, F7 exact shares, split Page/Timetable.elm 898 > 800. Registers** (sonnet; needs S10). B20 lane: done except RegisterTest (elm-test), exact F7 shares, "Remind teachers" is S21; see report.
  Server: the attendance migration (`attendance_marks`, `student_days`);
  `seed_attendance.go` (multi-row inserts, the distributions of 3.4, indexes after the
  insert, F6's lessons, F7); `attendance.go` (day, missing days, register GET and PUT);
  `/api/my-day`; the tile `registersMissing`.
  Client: Registers of the day; the Register on `DataGrid` exactly as 5.1 (codes, legend,
  minutes rule, merged save, "All present", `LeaveGuard`, Ctrl+S, the medical marker);
  My day on the start page for a teacher; `RegisterTest`.
  Browser (`browser-teaching`): J1, J13.
  Done when: the eight S12 tests of `attendance_test.go` and the two S12 access tests
  pass; J1 and J13 pass; the small seed has at most 450 marks and the seed-twice test
  passes; Save is enabled on an untouched, untaken register and sends every row; the
  README states "full seed time: not measured by the lane" for the orchestrator to fill.
  Not: notices, the log. (1 000 / 650 / 200)
- [x] **S13 109a4df4 (B21 L12: notices server with excuse/give-back in registers already taken, preview, student attendance endpoint and tab, attendance column + chronic filter (two rules, FINDINGS), 6 Go tests; go -short 30 s, elm-test 78 for me; five browser files green alone per lane; Main 793 near 800)** **Absence notices, register rules, student attendance** (sonnet; needs S12).
  Server: `notices.go` (the notices migration, list, preview, create, change, delete
  with the retroactive rule of 5.1); the lock rule; `GET /api/students/{id}/attendance`;
  the students list gains the `attendance` column and sort, the `chronic` filter and the
  seeded view "Chronic absence"; F6's notice.
  Client: Absence notices list with the drawer form and preview sentence; the palette
  action; the student Attendance tab (`Calendar`, the week table, counts, absence per
  course); the locked register state with its reason.
  Browser (`browser-teaching`): J2.
  Done when: the four S13 tests pass; J2 passes; a notice recorded for a student already
  marked absent answers `marksChanged: 1` and the lesson's counters agree with its marks;
  the student tab distinguishes a missed first period from a whole day in the week table
  (asserted on Yusuf Farah); the students list filter "chronic absence" lists him.
  Not: follow-up (S26). (700 / 750 / 150)
- [x] **S14 Absence log and the attendance report** 2aecfabf + 9699ee34 (B22 L3: Main 819 -> 510 (Enter.elm), section filter, two start tiles, docs; build, lint, elm-test 85 for me; browser 5 files green alone per lane; TestDefaultListsUseIndexes ok) (B21 L22: log with filters, saved views, CSV, bulk excuse (ids or matching, refuses over 5000), attendance report (week line, year bars, heat map, CSV), two dashboard tiles on the server, Emma Haugen search fix; 6 Go tests, LogFiltersTest; go -short 31 s, elm-test 84 for me; browser 22/22 + teaching 10/10 alone per lane); LEFT: split Main.elm (819 > 800) first, the two start-page tiles in Page/Start.elm, section filter UI, TestDefaultListsUseIndexes at full seed, README/FINDINGS (sonnet; needs S13).
  Server: `absencelog.go` (the list with the rules of 6.2, CSV, excuse count, excuse);
  `reports.go` with the attendance report and its CSV; tiles `attendanceRate`,
  `unexplainedToday`.
  Client: the Absence log (`ServerList`, required range, saved views, bulk excuse with
  the confirm rules); the Attendance report (three charts and a table from one answer).
  Browser (`browser-teaching`): J12; C3 gets both entries.
  Done when: the four S14 tests pass; J12 passes; a request without `from` answers 422;
  the report's table and charts are built from one decoded value (one request in the
  network log); `TestDefaultListsUseIndexes` has the log's default query (the test
  exists and compiles; the orchestrator runs it at the full seed).
  Not: batch undo (S34). (750 / 750 / 150)
- [x] **S15 Gradebook data, arithmetic and setup** 4b8863c9 (B22 L19: migration 7, grading.go, seeds, gradebooks list, setup with one 422 for all rows, student grades tab; go -short, elm-test 104, lint, build for me; 5 browser files green alone per lane; Page/Student.elm at 800: split before the next tab) (sonnet; needs S6).
  Server: the gradebook migration; `grading.go`; `seed_grades.go` (categories,
  assessments, scores for Term 1; F8; the seeded `grade_status` and F9);
  `GET /gradebooks`, `GET .../gradebook`, `PUT .../gradebook/setup`,
  `GET /students/{id}/grades`.
  Client: `src/Grading.elm` with `GradingTest`; the Gradebooks list; the Setup screen;
  the student Grades tab.
  Done when: `TestGradingFixtures` and `GradingTest` pass with the same 14 cases, written
  out in both files; `TestWeightsMustSumTo100`, `TestAssessmentLimits`,
  `TestGradebookGetHasPercentAndMark` pass; the setup form shows the weight sum live and
  the server's row errors; `FormTest` covers the setup form; `TestMoveKeepsScoresAndPlace`
  gains its score assertion.
  Not: the grid. (850 / 750 / 50)
- [x] 7d7642d3 **S16 Gradebook grid** (sonnet; needs S15).
  Server: `PUT /api/sections/{id}/scores`.
  Client: `Page/Gradebook.elm`: dynamic columns, the category filter, the one-decimal
  rule, the status line with the unsaved count and the class preview, the read-only
  Average, Mark and Flags columns, Ctrl+S, `LeaveGuard`, "Changed on the server" notice,
  the read-only state with its reason when submitted.
  Browser (`browser-teaching`): J3.
  Done when: `TestScoresAllOrNothing`, `TestScoreCellConflictReturnsCurrent`,
  `TestScoreDecimalsRefused` pass; J3 passes; a score over the maximum shows the grid's
  own problem and Save is disabled; after a save the Average column equals the server's
  value for every row (browser assertion against the API).
  Not: the side panel, the resolver, final grades (S17). (300 / 850 / 150)
- [x] 52df760f **S17 Gradebook side panel, cell conflict, final grades** (sonnet; needs S16, S12).
  Server: `absence.go` (`courseAbsence`); `finalgrades.go` (GET, PUT, submit).
  Client: the `Splitter` side panel (flag, comment, category averages, the projected
  result) with the `pending` model of 5.3; the cell `ConflictResolver`; the Final grades
  tab as a second `DataGrid` (5.5) with Submit and the `StateMachine`.
  Browser (`browser-teaching`): J4; J10 first part (submit).
  Done when: the four S17 tests pass; J4 passes incl. the flag-only edit; Yusuf Farah's
  row in Physics 11-1 shows "IV" as the suggestion with his absence share; a final mark
  that differs without a reason disables Submit and names the row; after Submit the
  Scores tab is read-only with the reason.
  Not: approval (S18). (500 / 850 / 150)
- [x] 9a1259aa **S18 Approvals and term close** (sonnet; needs S17).
  Server: `terms.go` (status steps, close-status, close with draft report cards: the
  report card migration is here), approvals list, approve, return; tile
  `sectionsToApprove`.
  Client: the Approvals `WorkQueue` (5.5) with next-item selection; the Close term wizard;
  the returned note on the gradebook.
  Browser (`browser-teaching`): J10 second part (return, approve, close).
  Done when: the four S18 tests of `terms_test.go` pass; J10 passes to "the API has draft
  report cards"; Next on step 1 of the wizard is refused while a section is not approved
  and the blocker links to it; a 422 on the issue date lands on its field
  (`Form.rejected`); `FormTest` covers the wizard's form.
  Not: the report cards screen and print (S19). (800 / 700 / 150)
- [x] edbd37c2 (B23 lane, finished and verified by B25 L1: go -short 27 s, elm-test 125, browser 23/23, teaching 13/13, grades 4/4 per lane; go vet + go -short 51 s for me) **S19 Report cards, print, grades report** (sonnet; needs S18).
  Server: `reportcards.go` (list, get, comment, publish); `seed_reportcards.go` (last
  year's published cards, F10); the grades report and its CSV.
  Client: the Report cards screen and the card view with `InlineEdit`; the print route
  with `print.css` and the `printPage` port; the Grades report.
  Browser (`browser-teaching`): J10 third part (publish, print); C15's print half.
  Done when: the four S19 tests pass; C15 passes whole; a published card does not change
  when the course title is edited afterwards; the print route in Norwegian has Norwegian
  labels and the same marks as the API; the homeroom teacher can edit the comment of a
  draft card of the own group and of no other (Go test).
  Not: batch print, reissue, transcript (S34). (650 / 750 / 100)
- [x] 7add1279 (B25 L12: portal home, child tabs, absence report form, guardian language on session, demo user switcher in the client; gofmt, vet, go -short 18 s for me; browser 27/27, elm-test 127 per lane; grades/office green for me, teaching 13/13 alone on rerun (attendance-rate tile once not yet '%')) **S20 Guardian portal** (sonnet; needs S19, S13).
  Server: `portal.go` (the read routes with the published-only rules; the absence route
  with the notice rule).
  Client: portal home with a card per child; the child page with its four tabs; Report
  absence; the portal navigation; language from `guardians.language`.
  Browser (`browser.test.mjs`): J11; J10's last part (the guardian sees the card); C8
  extended to the full portal; the portal routes at 390 px.
  Done when: the four tests of `portal_test.go`, `TestGuardianSeesOnlyOwnChildren` and
  `TestHomeroomTeacherSeesOwnGroupOnly` pass; J11 passes; an unpublished assessment and a
  draft report card are in no portal answer (Go test walks the answers); no sideways
  scroll at 390 px on the three portal routes.
  Not: messages and fees tabs (S25, S31). (600 / 800 / 200)
- [x] 5214d606 (B26 L5: my-day to-grade + homeroom, Live pause, bell links, matching tiles, waiting-list + cover notifications; go -short 16 s, six files 73/73 for me) + ccd6a097 (B25 L25: migration 9 notifications + bell (NotificationCenter in a Popover), chart routes + StartCharts, Remind teachers, --simulate ticker, C16; go -short 14 s, grades + browser 33/33 for me; teaching 13/13 etc. per lane. LEFT: my-day to-grade + homeroom cards, Live mark/pause, waiting-list and cover notification kinds + ticker steps, tiles whose list count matches, bell opens a notification's link; Main 596) **S21 B25 L25 lane: partly (see report). Start pages by role, live activity, notifications** (sonnet; needs S14, S18).
  Server: `dashboard.go` complete (tiles by permission, the three chart endpoints);
  `my-day` complete (to grade, returned sections, the homeroom card); `ticker.go` with
  the steps that exist; the notifications migration and `notifications.go`;
  `/attendance/remind`.
  Client: the office dashboard and My day in their final form; `/api/changes` polling
  with the Live mark; the bell with `Indicator.count` and `NotificationCenter` (section
  7); "Remind teachers" on Registers of the day.
  Browser (`browser.test.mjs`): C16; one case "Tiles fail alone".
  Done when: the five S21 tests pass; C16 passes; with one tile endpoint failing the page
  shows the other tiles and one error with retry; a register with unsaved cells is not
  refreshed by polling (browser assertion); every tile's `onClick` lands on a list whose
  count equals the tile; the bell's count equals the unread rows of
  `GET /api/notifications` and the bell button's `aria-describedby` names the indicator's
  id (asserted in C16).
  Not: bursar tiles (S30). (850 / 700 / 150)
- [x] a601a759 + 5214d606 (B26 L21: audit FilterBar, term StateMachine, Copy.Admin/School; go -short 19 s, six files 73/73 for me; deactivate-with-confirm not built (not in Done when); L5 part 1: admin.go users/roles/audit/school + pages; LEFT: audit FilterBar, term StateMachine, Copy modules, docs; L21 finishing) **S22 Administration and audit** (sonnet; needs S4; can be taken early if a slice
  is blocked).
  Server: `admin.go` (users with the guards, roles map, school settings, term dates);
  the audit list.
  Client: Users with the modal form; Roles with `PermissionMatrix`; the Audit log with
  the drawer; School settings.
  Done when: the six tests of `admin_test.go` pass; the matrix shows every permission in
  `permissions` grouped by area (a Go test compares the route table's permissions with
  the map); a band change moves a boundary student's mark in the gradebook answer; the
  three screens are in C3.
  Not: no role editing. (500 / 900 / 100)
- [x] b3b8cf24 (B26 L26: C11 keys only, C14 390 px, C3 nb-dark on 14 routes incl. admin, TestMessagesAreNorwegian, html lang via boot.js (HANDOFF-B); go -short 35 s, seven files 75/76 under load, teaching gradebooks 13/13 alone; no per-dialog focus sweep) **S23 Sweeps: keys only, narrow, Norwegian in dark and compact** (sonnet; needs
  S21, S22). A checking slice: each earlier slice has done its own keys, narrow layout
  and Norwegian; this one proves it across the app and fixes what the sweeps find.
  Work: C11 with J1 by keys alone; C14; the `C3-nb-dark` run; focus after every route
  change, dialog and save; read every Copy module as a Norwegian school secretary would
  (sentences; the vocabulary is fixed); `TestMessagesAreNorwegian` gets one failing
  request per area (10 areas).
  Done when: C11, C14 and `C3-nb-dark` pass; `?` lists every shortcut the app listens to
  (one source list); klar-lint reports no `shortcut-without-listen` and no
  `opener-without-id`; no sideways scroll at 390 px on the ten main routes; the report
  lists each string changed. (150 / 500 / 300)
- [x] 38e4c228 (T1, perf.mjs, 3 perf tests; over budget: grade approvals, main.js 7.4 MB, seed time on a busy machine, see README) **S24 Hardening, speed, tour, the bar** (opus, see "Model" above; needs S23).
  Work: embedded files and the header set (COMMON 1.16) if not complete; `perf_test.go`
  (`TestDefaultListsUseIndexes`, `TestListBudgets`); `scripts/perf.mjs`; every index of
  3.1 checked against the queries; file-size splits; the journey T1 and the README's
  guided tour from the demo script; walk every screen as the four roles and fix what a
  school user would trip on (empty states that teach, the same badge and date format
  everywhere, numbers that disagree between a list, a detail page and a report); fill
  the "Against the bar" table of section 11 with measured numbers.
  Done when: T1 passes; the perf tests exist, compile and pass at the small seed with the
  row-count threshold lowered by a test flag (the orchestrator runs them at the full
  seed and files failures under Discovered); `perf.mjs` exists and prints the table of
  COMMON 2.6; no Elm module over 800 lines and no Go file over 600; every line of the
  core column of section 11 is true or listed in the README with its reason; FINDINGS.md
  has every Klar friction met so far with its workaround; there is no navigation entry,
  palette entry, permission, role, demo user or seed row of an extension that was not
  built, and no README or SPEC line that describes one (checked: every navigation and
  palette destination is a route that C3 opens; `TestNoUnbuiltExtension` passes: every
  permission of `permissions` guards a route of the route table, every role has a demo
  user and a permission (an extension's tables arrive only with its own migration, so
  an unbuilt one has none); the
  slice's report lists the extension slices that are `[ ]` and says for each that a
  search of `apps/campus` for its routes of section 4 finds nothing). (350 / 300 / 250)

### Extensions

Taken when S1-S24 are `[x]` and no fix is waiting, in the order of this list, which is
not number order: S25, S26, S27, S28, S29, S32, S34, then fees (S30, S31), then the
import (S33). The slices keep their numbers because sections 2 to 9 name them. Fees come
late because Ledger, Console and Harbor already build invoices, credit notes and
reminders and a school office is complete without them; the import comes last because
Fleet F30 is the full import among the ten. Each slice leaves the app green and complete
without the later ones, keeps `TestNoUnbuiltExtension` green, adds its navigation
entries to C3, and adds its line to the README tour. The last slice taken, whichever it
is, redoes S24's "Against the bar" table and the tour, and repeats S24's check that
nothing of an unbuilt extension is in the navigation, the permissions or the seed.

- [x] 3238028a (B27 L12 + L21: migration 10 messages, composer with TreeSelect audience and live count, sent view, guardian inbox, Messages tab, students-list bulk; grades J4 race (old 'Scores saved' toast) fixed by clearing toasts on save; go -short 15 s, grades 4/4 + messages 2/2 + browser 31/31 alone for me) **S25 Messages to guardians** (sonnet; needs S20). Server: the messages migration,
  `messages_school.go`, `seed_messages.go` (F12's message), the permissions; routes of
  6.1. Client: Messages list, compose with the audience tree, the count split by
  language, the optional Norwegian version, detail with recipients; the portal inbox; the
  Messages tabs on student and guardian; bulk "Message guardians" on the students list.
  Browser: J15. Done when: the three tests of `messages_test.go` pass; J15 passes; a
  teacher's audience tree holds only own sections and homeroom; a sent message cannot be
  edited (409 `alreadySent`). (650 / 900 / 150)
- [x] ae31cad3 (B29 L4: migration 11 followups + student_notes, afterMarksChanged, screen 32 /attendance/follow-up, Notes tab; demo-session already existed; go -short 94 s, followups 1/1 alone for me; open points: SplitButton on screen 32, home-card link, queue paging) **S26 Absence follow-up, the absence limit, student notes** (sonnet; needs S17,
  S21). Server: the followups and notes migration, `followups.go` (the four reasons,
  opened by the register save and the notice routes through one function
  `afterMarksChanged`, once per student, section and reason), notes routes; seed. Client:
  the follow-up `WorkQueue` (screen 32); the student Notes tab (`Timeline` and a small
  form); the homeroom card's "near the limit" list links here. Browser: J16. Done when:
  the four tests of `followups_test.go` pass; J16 passes; a homeroom teacher sees only
  the own group's follow-ups; with S25 built, "Send warning to guardians" creates a
  draft message from a template. (700 / 800 / 150)
- [x] 26996bbe (B29 L12: migration 12 staff_absences, /api/cover, ranked free teachers without the absent, tile lessonsWithoutCover, screen 33 /timetable/cover; go -short 17 s, cover 1/1, followups 1/1, browser 31/31 alone for me; small open point: no edit/delete button for an absence (routes tested)) **S27 Cover planning** (sonnet; needs S10, S21). Server: the `staff_absences`
  migration, `cover.go`, seed (two teachers absent on the clock day, one lesson
  uncovered), tile `lessonsWithoutCover`, the notification. Client: the Cover screen
  (33). Browser: J17. Done when: the two tests of `cover_test.go` pass; J17 passes; the
  ranked list never offers a teacher with a hard clash; the substitute sees the lesson
  on My day. (500 / 600 / 150)
- [x] 5fbec52e (with S29; 10 Go tests, 4 elm-tests, J18 6/6; an illegal move is refused on the board by `validateMove`, the server's 409 is tested in Go) **S28 Admissions board** (sonnet; needs S5). Server: the admissions migration,
  `admissions.go` (transitions, required fields, the Interview limit, places; Enrolled
  creates the admitted student: the `admitted` status and its exclusions from counts,
  registers, eligibility), `seed_admissions.go` (F11), intakes. Client: the board (5.6)
  with the drawer for required fields, the application form, tiles. Browser: J18. Done
  when: the first six tests of `admissions_test.go` pass; J18 passes; no text promises
  drag; the board answer has at most 200 cards. (800 / 850 / 150)
- [x] 5fbec52e **S29 Admissions ranking, documents, lapsed offers** (sonnet; needs S28). Server:
  the documents migration, bulk offer, lapse, the Reviewing rule. Client: the Ranking
  view, the checklist in the drawer, the card's documents and expiry badges, the "Offers
  lapsed" tile, the seeded view "Admitted for 2027/28". Done when: the last three tests
  of `admissions_test.go` pass; a bulk offer over the places is refused as a whole with
  the count; J18 gains the documents step. (450 / 600 / 100)
- [x] 67456980 (migration 14 status_before, /api/calendar writes and preview; 3 Go tests, J20 3/3) **S32 Term calendar** (sonnet; needs S10). Server: `calendar.go` (writes with the
  no-school rule of 3.2). Client: screen 38. Browser: J20. Done when: the three tests of
  `calendar_test.go` pass; J20 passes; a no-school day shows in the timetable's
  `Calendar` and its lessons are drawn cancelled. (350 / 550 / 100)
- [x] f1164870 (migration 15; 6 Go tests, J22 4/4) **S34 Reissue, batch print, transcript, excuse undo** (sonnet; needs S19, S14).
  Server: the reissue migration and route, the group print answer, the transcript, the
  excuse batches with revert. Client: "Reissue" on a published card with the corrected
  line and reason, "Corrected on <date>" in the portal; `/print/report-cards`;
  `/print/transcript/:studentId`; "Undo" in the excuse toast and "Revert batch" on the
  audit entry. Done when: the three tests of `reissue_test.go` pass; the batch print of
  a group has as many cards as the group has students (browser assertion); credits on
  the transcript add up to the lines. (600 / 600 / 100)
- [x] d85d20ec (migration 16, role bursar; 12 Go tests, J19 first half 7/7) **S30 Fees: invoices and payments** (sonnet; needs S5; taken after S34). Server: the fees
  migration, the bursar role, its permissions and demo user; `fees.go` (invoices, lines,
  issue with KID, void, payments, reversal, derived status, totals per currency), fee
  items in NOK and EUR, `seed_fees.go` (F12); the students and guardians lists gain
  `balance`, `openBalance` behind `fees.read`. Client: invoices list with totals tiles
  and the "Overdue" view, invoice detail and form (`invoiceForm currency`), payments
  list and modal; the Fees tabs; the bursar's start page tiles. Browser: J19 first half;
  C9 gains an amount. Done when: the first six tests of `fees_test.go` and
  `TestKidCheckDigit` pass; a teacher's students list has no balance and
  `sort=balance` answers 422 for a teacher (`TestTeacherListHasNoBalance`); an EUR
  invoice is in no NOK total; the bursar is in the demo users and the roles page, and
  `TestNoUnbuiltExtension` passes with `fees.read` and `fees.write` (`fees.run` is
  added by S31 with its routes). Not: a billing run,
  reminders, credit notes, fee documents or the fee report, and no navigation entry or
  button for them (S31). (900 / 900 / 100)
- [x] e8a35ecb (8 Go tests, J19 second half 5/5) **S31 Fees: billing run, reminders, credit notes, documents, report** (sonnet;
  needs S30; the first extension to be cut, section 12: fees are whole at invoices and
  payments without it). Server: the permission `fees.run`; `billing.go` (preview, run, sibling order), reminders, credit
  notes, the fee report, the statement, the portal invoices route. Client: the billing
  run, bulk "Send reminder", credit note modal, `/print/invoice/:id`,
  `/print/statement/:guardianId`, the fee report, the portal Fees tab. Browser: J19
  second half. Done when: the remaining tests of `fees_test.go` pass; J19 passes; a
  second run answers "0 created"; a reminder within 14 days is refused with the date of
  the last one; the fee report's chart and table agree. (800 / 850 / 150)
- [x] 3dff90c2 (2 Go tests, J21 2/2) **S33 Import applicants from CSV** (sonnet; needs S28 and every other
  extension `[x]`; the orchestrator takes at most one of Campus S33, Tracker E6 and
  Harbor H42, INDEX 3.3: the full import is Fleet F30). Server: `import.go`
  (preview, import), a sample file under `public/`. Client: screen 39. Browser: J21.
  Done when: the two tests of `import_test.go` pass; J21 passes; a file over 512 KiB is
  refused in the page with the size named; a row with a problem shows it in the grid
  and "Import" stays disabled until "Check again" answers no problems. (400 / 550 / 100)

Order. S1 to S7 in order. Then two chains that do not depend on each other: timetable and
attendance (S8-S14) and grades (S15, S16; S17 needs S12). One lane per run for Campus, so
take them in number order. S22 can be taken at any point after S4 when the next slice is
blocked. The extensions follow the order of their list above, not their numbers.

### Discovered

(Lanes add proposed slices here.)

## 11. Definition of done

The core column is what S1-S24 must reach; the last column is the app with every
extension built. S24 measures the core column; the last extension slice taken measures
again.

| Item | Core (S1-S24) | With all extensions |
|---|---|---|
| Routed screens | 30 (section 4) + settings, search, not found, no access | 39 + the same four |
| Application code | Elm 15 000+, Go 9 000+ without tests and seed tables, Go tests 4 000+ | Elm 21 000+, Go 13 000+, Go tests 5 500+ |
| Seed | about 560 000 rows; `attendance_marks` about 410 000; seven tables over 5 000; full seed <= 15 s, database <= 80 MB; small seed <= 600 rows in every table (marks <= 450), under 1 s | about 620 000 rows; the same limits |
| Roles / permissions / demo users | 4 / 32 / 7; per-record rules: own sections, covered lessons, own homeroom, own children, the limited student view | 5 / 40 / 8 |
| Go tests | 110+ functions (section 9), every route-table row hit, coverage of `server` 70 %+, `-short` under 20 s idle | 145+ |
| elm-test | 30+ cases incl. the 14 grading fixtures | 34+ |
| Browser | 16 common cases + J1-J14 + Search + Tiles fail alone + T1 + C3-nb-dark (34 cases); every file under 600 lines and 4 minutes, all files together under 6 minutes alone (COMMON 4.2) | + J15-J21 (41 cases) |
| Signature features | 5.1-5.5, each with its Go tests and its journey | + 5.6; fees (5.7) |
| Speed | COMMON 2.6 and the Campus numbers of 6.3, measured by `perf.mjs`, in the README with the date | the same |
| Lint and format | klar-lint 0 errors, 0 warnings without a `verified` reason; elm-format and gofmt clean; `check-text` clean | the same |
| Sizes | no Elm module over 800 lines, no Go file over 600; `main.js` <= 3.5 MB (if over: say so in the README, the app uses about 100 modules) | the same |
| Documents | SPEC.md in step; README with run (incl. `--clock`), test, deploy, demo users, the fixtures and edge-case records, the guided tour, "Against the bar", measured speed; FINDINGS.md | the same, tour extended |
| Rules proven by a test | every invariant of 3.2 that is built has a named Go test; the grade arithmetic is identical in Go and Elm; `TestDemoFixturesExist` and `TestQueryRoutesWriteNothing` pass | the same |

## 12. Risks and cut lines

Most likely to go wrong for an unattended lane:

1. `DataGrid` used past what it does. Section 5 names, for each of the three uses, what
   the grid does not do (per-cell read-only, writing a cell, flags, live computed
   columns) and what the page does instead. A lane must not build its own grid.
2. The wall clock. Everything about lessons depends on the weekday and the hour. The
   `--clock` flag, the fixed test clock and the client's clock offset remove it; a lane
   that calls `time.Now()` in a handler or `Time.now` for "today" in a page breaks tests
   at night and on weekends. S1 and S2 each have a Done-when line that proves the clock.
3. `TimeGrid` gestures in a browser test. The form path is built and tested first (S10);
   the gesture slice (S11) asserts one keyboard move with the keys written in J6 and
   never a pointer drag.
4. The seed: the block rule, the fixtures and the size. 3.4 gives the rule as a formula
   and the fixtures as a table, `TestSeedTimetableHasOnlyThePlantedClashes` and
   `TestDemoFixturesExist` guard them, and each slice seeds only its own tables. Marks
   need multi-row inserts and indexes created afterwards; the knob is `historyWeeks`. A
   lane does not run the full seed; the orchestrator measures it after S12.
5. Two implementations of the grade arithmetic drifting apart: the 14 shared fixtures
   are the guard; any change to one side changes the fixtures in both.
6. Counter tables (`lessons` counters, `student_days`, section counts) going stale: four
   writers touch marks (register, notice, bulk excuse, revert); each calls the one
   recompute function, each has a test, and the ticker test checks them after 300 steps.
7. Slices that do not finish. The estimates average 1 550 lines, a little over what
   COMMON 2.1 says a later run yields, because most server halves follow written rules.
   The plan counts on four to six core slices needing a second run: about 30 runs for
   the core. Extensions take what is left; none is needed for the core to be complete.
8. The guardian leak: one missed `guardianOf` check exposes another family's data.
   `TestGuardianGets403OnEveryStaffRoute` walks the route table; every portal route has
   a test with the other guardian; the teacher's limited view has its own tests for the
   list, the record, search and CSV.
9. `Main.elm`, `Api.elm` and the browser files growing: pages and `Api/<Area>.elm` from
   S2; a browser file that would pass 550 lines is split by the slice that passes it.
10. Elm compile errors in large `Form.Spec` records (positional): keep each form's spec
    under 15 fields per record and use `Form.Check.roundTrip`.
11. Two terms on screen (Term 1 in grading, Term 2 open for enrolment). Every list and
    rule that depends on a term takes the term as a parameter; the session names
    `currentTermId` and `enrolmentTermId`; no query says "the open term".

Cut order when time runs out (first cut first). A cut leaves the navigation without that
entry and the README says so.

1. Extensions are cut from the end of the order in section 10. S33 (the import) is not
   started unless every other extension is `[x]`, so it is the first to go without
   anyone deciding it. Of the rest S31 is cut first (fees stay at invoices and
   payments), then S30 (the bursar role, its demo user and permissions go with it),
   then S34, S32, S29 (the board stays), S27, S26, S28, S25.
2. Inside the core, if runs are short after S20: the grades report (S19), "Remind
   teachers" and the "Waiting for you" list (S21), school settings beyond grade bands and
   absence rules (S22), series changes and added lessons (S11; one lesson at a time
   remains), the student week table (S13), the guardian's absence report (S20).
3. S23 and S24 are never dropped as a whole: at the least C11, C14, `C3-nb-dark`, T1 and
   the measured table are done.

Never cut: sign-in with roles and the per-record rules; students with the full form and
the 409 path; sections and enrolment with capacity, prerequisites and the waiting list;
the timetable with server clash refusal by form; the register; the gradebook with the
weighted arithmetic; final grades, approval, term close and the printed report card; the
guardian portal's read-only view; both languages; the 16 common browser cases; the Go
tests for every invariant that remains.


## 13. Library shortfalls (owner, 14 Dec)

Where a Klar component does not reach what this plan asks for (a missing feature, a bug, an
awkward API, a doc that misleads), the library is to be improved; the fallback named in this
plan is a way to keep the slice moving, not the end state. Follow COMMON.md 3.3 "Library
shortfalls": mark the workaround `-- KLAR GAP: <what>`, write it in FINDINGS.md and the report,
and replace it when the library change arrives. This holds for gaps this plan did not foresee
too. The closing slice lists every `KLAR GAP` still in the app and why.

State 25 Dec: after three rounds of library work no `KLAR GAP` marker is left in the app; `apps/campus/FINDINGS.md`,
section "The library after three rounds", says how each was closed.
