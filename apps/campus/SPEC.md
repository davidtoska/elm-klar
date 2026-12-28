# Campus: specification

Campus is the school office system of one independent secondary school: student and guardian
records, the course catalogue and class sections, enrolment, the timetable, attendance
registers, a weighted gradebook, term grades with approval, report cards and a portal for
guardians. The seed holds the fictional **Solbakken International School** in Bergen. Go
`net/http` server, SQLite (`modernc.org/sqlite`), an Elm client on public Klar (from slice
S2). English and Norwegian. The full plan is `.autobuild/apps/campus.md`; this file says
what is built.

All demo data is synthetic; no name, number or address belongs to a real person.

- 17 Dec 2026 (S21): migration 9 `notifications`; `GET /api/notifications` (own rows, newest first, with `unread`), `POST /api/notifications/read` and `/dismiss` (`{ids}`, own rows only; the answer is the inbox as it is then) - served by klar-go since migration 19, `POST /api/attendance/remind` (attendance.amend; `lessonIds`; answers `reminded` and `skipped`; a lesson reminded in the last 30 minutes, taken, not started or without a user is skipped), `GET /api/dashboard/charts/attendance|absences|grades` (report.read). Kinds in use: gradesSubmitted (registrars, on submit), gradesReturned (the section's teachers), registerMissing (from Remind teachers). The ticker (`--simulate`, needs `--demo`) takes registers of lessons that have started, never Mathematics 10-2, and audits as System. The bell (`Bell.elm`, in `Chrome`) polls `/api/changes` every 10 s, also in a hidden tab, and reads the inbox only when the unread count or the newest notification there has changed; a changed audit id refreshes the start page only. A notification is stored as a kind and its parts and is worded in the reader's language by `Bell.wording`.

## State (14 Dec 2026, after S2, all parts)

The server foundation is built (S1): clock, zone, migrations 1-2, auth, audit, idempotency, permissions, the seed of people and the academic structure, and the routes below. The client shell is built (S2): sign-in with demo users, the side navigation by permission, the user menu, the school zone and clock from the session, the start page, the students list, the student page (Overview), settings with preferences on the server and in localStorage, and the guardian portal home. The frame also has the command palette (Ctrl+K, navigation entries), the shortcut sheet (`?`), the global shortcuts `g h`, `g s`, `g i` and toasts (settings saved or not): `src/Chrome.elm`, `src/Copy/Chrome.elm`.

## Roles and permissions

Five roles: `administrator`, `registrar`, `teacher`, `guardian` and `bursar` (S30).
40 named permissions in `server/access.go` (`permissions`); the table in plan section 2 is
the source. Record rules (`server/access.go`):

- `studentView`: administrators and registrars see every student in full; a teacher sees in
  full the students of the groups they teach this term or are homeroom teacher of, and a
  limited row (number, name, year, group, status; no contact data, guardians, notes) for
  the rest. `medicalNote` needs `student.medical` and the full view.
- `teachesSection`, `homeroomOf`, `guardianOf` (a `student_guardians` row with portal access).
- A teacher reads only the guardians of full-view students (403 otherwise).
- A guardian holds no staff permission: every staff route answers 403.
- The bursar (S30) reads students in the limited view (no contact data, marks, absence or notes), guardians,
  staff, courses, sections, timetable and messages, and does the fees: `fees.read` (administrator, registrar,
  bursar), `fees.write` and `fees.run` (administrator, bursar). A teacher sees no balance anywhere.

Demo users (with `--demo`; password `campus-<role>-<n>`): Astrid Lund (administrator), Marte
Nygård (registrar), Ingrid Solberg and Jonas Berg (teachers), Kari Haugen and Omar Farah
(guardians), Henrik Dahl (bursar), Signe Vik (teacher, deactivated: cannot sign in).

## Screens

| # | Screen | State |
|---|---|---|
| 1 | Sign in (`/sign-in` is the shell state, not a route) | built |
| 2 | Start (`/`): three tiles, and for a teacher their sections | partial (S21, 17 Dec): tiles by permission, three charts (attendance per day, absences by year level with a click to the absence log, grade status), My day, the live refresh by `/api/changes` every 10 s; left: the registrar tiles for waiting-list places and unexplained-absence drill-down, `to grade` and the homeroom card of My day, the Live mark and its pause |
| 3 | Students (`/students`): year, group, status filters and search in the address | built (S2, S4): primary guardian column, saved views per person, bulk (group, leave, active) with the server's count, CSV of all matching and of the page, empty states |
| 4 | Student (`/students/:id`): Overview, guardians, medical marker | partial: Overview, Enrolment and History (S4, S7, S9); Attendance built (S13: three months in a Calendar with a dot per day away, the week table by period, counts, undocumented absence per course against the limit); Grades built (S15: a card per section with the running percent, mark and scores) |
| 27 | Guardian portal (`/portal`: a card per child with today, absence this term and what is new; `/portal/children/:id`: Timetable, Grades, Attendance, Report cards; `/portal/absence`) | built (S20) |
| + | Settings (`/settings`), Not found, No access | built |
| 5 | Student form (`/students/new`, `/students/:id/edit`): identity, school, contact, notes, guardian rows (pick by server search or add inline); client rules (age 11-21 on the enrolment day, exactly one primary and one billing guardian, number `S-nnnnn`); server field errors on fields and rows; 409 with `ConflictResolver`; `LeaveGuard`; Ctrl+S; `n` on the list (S3, 14 Dec) | built; the 409 merge covers the student's fields and the guardian rows (one compared field "Guardians"); the side menu asks like every link |
| 6 | Guardians (`/guardians`, `/guardians/:id`): list with children count, detail, drawer edit | built (S4, 15 Dec): list with name, email and children count (search, sort by name or children, query in the address); detail with the children and History (audit with diffs); edit in a `Drawer` with a 409 `ConflictResolver`; a teacher reaches only the guardians of full-view students |
| 7 | Staff (`/staff`, `/staff/:id`): list (search, sort by name, number, department, kind), detail with the sections of this term and the homeroom groups, edit in a `Drawer` | built (S5, 15 Dec): new member in a `Drawer` from the list (staff.write), edit drawer with a 409 `ConflictResolver`; partial: no timetable tab (S9) |
| 8 | Course catalogue (`/courses`, `/courses/new`, `/courses/:id`, `/courses/:id/edit`): list (search, sort), detail (prerequisites, sections of the term), form with prerequisite rows (course by server search, minimum mark 1-6, concurrent); a 422 such as the cycle check lands on the row | built (S5, 15 Dec): 409 `ConflictResolver` on the course form (the prerequisites are one compared field), `LeaveGuard` on a dirty draft, Ctrl+S |
| 9 | Rooms (`/rooms`): client table grouped by building, drawer to add and edit | built (S5, 15 Dec): the drawer keeps the draft on a 409 and offers the `ConflictResolver` (no single-room GET: the list is reloaded and the room found in it) |
| + | Search (`/search?q=`): grouped hits by permission (a teacher gets no guardians); the palette has the same results as a server section | built (S5, 15 Dec); section hits open the section page (S6) |
| 10 | Sections (`/sections?term=&full=`, `/sections/:id`): list with the term `Select`, a "full" filter, a fill bar per section (`Progress`), sort by name, course, block, fill, waiting; detail with the fill bar, the status `StateMachine` (planned, open, closed, cancelled; buttons for section.write), the tabs Roster (medical marker by permission) and Waiting list (read-only) and History (enrolment events as a `Timeline`), and the capacity `Drawer` (a raise promotes; under the enrolled count is a 422 on the field) | built (S6, 15 Dec); partial: no roster editor, drop or waiting-list reordering on screen (S7; the server routes exist) |
| 12 | Timetable (`/timetable?date=&building=&rooms=`): "Day by room" on `TimeGrid` (rooms of one building, ten at a time), a `Calendar` that marks the days without school, a read-only lesson `Drawer`; server `GET /api/timetable`, `/api/calendar`, `/api/timetable/clashes` (the read side of the clash rules); the section page has a Meetings tab | partial (S9, 16 Dec): "Week" view (`?view=week&kind=teacher|room|group&who=`, `TimeGrid.workWeek`, group caption), the week on staff detail and student Overview, `t` `[` `]`, 390 px list layout; S10 (16 Dec): the lesson drawer (a person with `timetable.write`) has Move…, Change room, Substitute, Cancel and Restore; every change is checked (`POST /api/timetable/check`) and saved (`PATCH /api/lessons/{id}`, `version`); a clash is listed in an `Alert` with up to 8 suggested slots as buttons, a soft clash can be passed by the administrator with a reason; the day and the week grids show a saved change without a reload; a 409 `clash` from the save is read from its body (`Remote.extension "current"`). Clash report rows link to the day view at the date, building and room page of the clash (`date`, `building`, `roomPage` of `GET /api/timetable/clashes`, first lesson from today on). S11 (16 Dec): in the day and week grids a lesson is moved or resized with the keyboard (Space, arrows, Enter) or the pointer; a `Modal` asks "This lesson only" or "Every week from" a date; a refusal puts the lesson back, shows every clash with up to 8 suggestions and returns the focus to the event; a series change shows the lessons it kept; an empty slot offers "Add a lesson" (one lesson or a weekly meeting). |
| 14 | Registers of the day (`/attendance`): a `Calendar` with dots on days with a register missing (`GET /api/attendance/missing-days`), tiles taken / missing / attendance rate, the day's lessons in a `Table` by period with state and counts, a "missing only" switch for the office; `GET /api/attendance/day` | built (S12, 16 Dec); "Remind teachers" comes with S21 |
| 15 | Register (`/attendance/lessons/:id`): `DataGrid` with Name (read-only, medical marker), Status (choice of the codes P A L E S), Minutes late, Note; legend with `Kbd`; "All present"; Ctrl+S; `LeaveGuard` through `isDirty`; a notice-covered student starts as E with the reason; the grid is read-only with the reason when the lesson is cancelled, not started, locked or not the user's. `GET`, `PUT /api/lessons/{id}/register` (`version`, one transaction: marks, lesson counters, `student_days`, audit) | built (S12, 16 Dec) |
| 2 (My day) | Start page: for a teacher a "My day" card (today's lessons, own and covered, with register state and a link; the latest school day's with "Register outstanding" when today has none; `GET /api/my-day`); for the office a "Registers missing now" tile (`/api/dashboard/registersMissing`) | built (S12); "to grade", returned sections and the homeroom card come with S21 |
| 17 | Absence log (`/attendance/log?from=&to=&status=&yearLevel=&group=&section=&noNotice=`): the marks that are not present in a required range (at most 92 days, last 14 by default; 422 without `from`/`to`), `ServerList` with the one sort (date), filters in the address, saved views (`absence-log`), CSV of all matching; the office selects rows and "Mark excused" with a reason after a `ConfirmDialog` that shows the server's count (type a word over 500 rows, refused over 5 000: `POST /api/attendance/log/excuse/count`, `/excuse`; only absent and late rows change; counters and `student_days` are recounted; one audit row) | built (S14, 16 Dec; the section filter, a searchable select, 16 Dec B22); the start page has the tiles `attendanceRate` and `unexplainedToday` |
| 18 | Attendance report (`/reports/attendance`): period (8 weeks by default), tiles, rate by week (line), by year level (bar), weekday by period (heat map) and a table of the same numbers from one `GET /api/reports/attendance` (reads `student_days` and the lesson counters); CSV; dashboard tiles `attendanceRate` (30 days, basis points) and `unexplainedToday` exist on the server | built (S14, 16 Dec); the two tiles are not on the start page yet |
| 11, 13, 16, 19-26, 28-30 | Roster editor (built, S7), Clash report (built, S9: `/timetable/clashes`, three tabs), Absence notices, Absence log, Attendance report, Gradebooks (built, S15: `/gradebook`), Categories (built, S15: `/gradebook/:id/setup`), Gradebook (built, S16 + S17: `/gradebook/:id` with the Scores and Final grades tabs, the side panel and the cell resolver), Approvals (built, S18: `/grades/approvals`, a `WorkQueue`), Close term (built, S18: `/terms/:id/close`, a three-step wizard), Report cards (built, S19: `/report-cards`, `/report-cards/:id`), Printed report card (built, S19: `/print/report-card/:id`, no shell), Grades report (built, S19: `/reports/grades`), Users and roles (built, S22: `/admin/users` with a drawer form, `/admin/roles` with a read-only `PermissionMatrix` grouped by area), Audit log (built, S22: `/audit`, a `FilterBar` for entity, action, user and a date range that is also in the address, a row opens a `Drawer` with `AuditLog` and `Diff`), School settings (built, S22: `/admin/school`, an `Accordion`; each planned term has a `StateMachine` whose step buttons call `POST /api/terms/{id}/status`, the last step opens Close term; dates, bands and absence rules save with `version`) | built (S22) |
| 31 | Messages to guardians (S25, 17 Dec; `/messages`, `/messages/new`, `/messages/:id`, `/portal/messages`): the list (subject, audience, sent, read share; a teacher sees their own), the composer (subject, `MarkdownEditor` with preview, optional Norwegian version, audience as a `TreeSelect.multiple`: school > year > group for the office, own homeroom and own sections for a teacher; the server's live count split by language; `ConfirmDialog` before sending; a draft is saved and opens in the composer again), the sent message with a read `Progress` and the recipients, the guardian's inbox (the guardian's language version, a New badge, opening marks it read once), a Messages tab on a student and on a guardian, and "Message guardians" on the selected rows of the students list (`/messages/new?students=1,2`; audience kind `student`, not for "all matching"). Server: migration 10 (`messages`, `message_recipients`), permissions `message.read` and `message.send` (administrator, registrar, teacher), `GET`, `POST /api/messages`, `GET`, `PUT /api/messages/{id}`, `/recipients`, `/send` (409 `alreadySent`; `version` of the draft that was saved, 409 `conflict` when it has changed, not compared when it is left out), `GET /api/messages/audiences`, `POST /api/messages/audience-count` (query), `GET /api/students/{id}/messages`, `/api/guardians/{id}/messages`, `GET /api/portal/messages`, `/{id}`, `POST /{id}/read`. Messages stay in the database; nothing is sent outside. | built (S25, 17 Dec) |
| 32 | Absence follow-up (S26, 17 Dec; `/attendance/follow-up`): a `WorkQueue` of open follow-ups (limit exceeded first), the office sees all, a homeroom teacher the own group; detail with the 30-day sparkline, absence per course against the limit, absences as a `Timeline`, guardian contacts, a note, Contacted, Resolved (note required), Record absence notice, Send warning to guardians (draft message). Each action writes a contact note to the Notes tab of the student (office and homeroom teacher; restricted notes office only). Server: migration 11, `GET /api/followups`, `/{id}`, `POST /{id}/action`, `/{id}/warning`, `GET`, `POST /api/students/{id}/notes`. | built (S26, 17 Dec) |
| 33 | Cover (S27, 17 Dec; `/timetable/cover`, `timetable.write`): a `Calendar` for the day, tiles (teachers away, lessons without cover), the teachers away, a `Table` of their lessons with the ranked free teachers in a `Select` (same department first, lowest weekly load, never a teacher with a lesson at that time or who is away) and Assign (lesson PATCH with `substituteId`, the substitute gets a bell row and the lesson on My day), a `Drawer` to record an absence. Server: migration 12 `staff_absences`, `GET /api/cover`, `GET, POST, PUT, DELETE /api/staff-absences`. Start tile `lessonsWithoutCover` | built (S27, 17 Dec); delete and edit of an absence only by API |
| 34 | Admissions board (S28; `/admissions?intake&yearLevel`, `admissions.read`): places left, taken, in interview and lapsed offers; a `Kanban` of ten stages (Interview holds at most 12; Declined and Withdrawn start folded); a move is applied at once, saved behind, and goes back when the server refuses; a stage that does not follow and a decision without `admissions.decide` are refused on the board with the reason (`validateMove`); a stage that needs more (contact, five documents, interview time, score and reason) opens the application's `Drawer` with those fields. The drawer has the data, the checklist of documents (saved per box), the history, "Withdraw offer" on a lapsed one and the link to the student. "Change places" needs `school.settings`. `/admissions/new` and `/admissions/:id/edit` (`admissions.write`): sibling by server search, 409 with `ConflictResolver`, `LeaveGuard`, Ctrl+S. Start tiles `applicationsToReview`, `offersLapsed` | built |
| 35 | Applicant ranking (S29; `/admissions/ranking`, same query): open applications by score with stage, documents, sibling and source; an administrator selects and offers places together (all or nothing) | built; the interviewers' separate scores of a panel are one number |
| 38 | Term calendar (S32; `/calendar`, `calendar.read`): `TimeGrid.month` with holidays, exams and events, and a `Calendar` of three months with the days without school (left out on a phone). `calendar.write` adds, changes and deletes an event in a `Modal`; an event moved by the keyboard opens there with its new days. When a save or a deletion touches lessons the server is asked first and a `ConfirmDialog` names the count. 409 with `ConflictResolver`. Others open an event to read it | built; no repeating events |
| 40 | Correct and reissue (S34; a drawer on `/report-cards/:id`, `reportcard.publish`): pick a line of a published card, give the right mark, percent and comment, and a reason; the page goes to the new card. `/print/report-cards?term&group` prints every card of a group, one per page; `/print/transcript/:id` prints all closed terms of a student with credits (the office and the homeroom teacher). "Undo" in the toast after a bulk excuse, and "Undo the bulk change" on its audit entry | built |
| 36 | Invoices and payments (S30; `fees.read`, changes with `fees.write`): `/fees/invoices` (sums per currency over every match, "Show" and "Currency" filters in the address, search on number, KID, student and payer, CSV, issue the selected drafts), `/fees/invoices/new` and `/:id/edit` (lines from the price list or written by hand, the total as it is typed), `/fees/invoices/:id` (sums, `StateMachine`, lines, payments, history; Issue, Record payment at most what is open, Reverse and Void with a reason), `/fees/payments`, `/fees/items` (the price list). Fees tab on a student and on a guardian; a balance column in both lists; two tiles on the start page | built |
| 37 | Billing run, fee report and fee documents (S31): `/fees/billing-run` (`fees.run`; a `Stepper` of three steps: term and year levels, the server's preview, the result), `/reports/fees` (`fees.read`; one currency at a time, open by age and year level as a stacked chart and a table, collected per month, CSV), `/print/invoice/:id` (also a credit note; a guardian prints an own invoice), `/print/statement/:guardianId`. On an invoice: Credit, and Send reminder when it is overdue; in the list the overdue selection, or every match, is reminded together. The portal has a Fees tab on each child | built |
| 39 | Import applicants (S33): `/admissions/import` (`admissions.write`), from "Import" on the admissions page: a CSV file, the server's reading of it in a `DataGrid` with what is wrong in each cell, "Check again", and the import of all rows or none | built |

## Data model (migrations 1 to 3)

- Personal data and the write path are klar-go's since migration 19: `klar_preferences`, `klar_saved_views` (one row per person
  and list), `klar_notifications` (kind, parts, entity), beside its audit, idempotency and session tables. Migration 19
  (`server/migrate_personal.go`) moved the app's own `preferences`, `saved_views` and `notifications` there and dropped them.
- People and access: `users`,
  `counters`, `departments`, `staff`, `rooms`, `groups`, `students`, `guardians`,
  `student_guardians`, `school_settings`.
- Academic structure: `academic_years`, `terms` (planned, open, grading, closed),
  `periods` (the bell schedule, 7 periods), `courses`, `course_prerequisites`, `sections`
  (block A-G, group on core sections, capacity, counters), `section_teachers`.
- Enrolment (migration 3, S6): `enrollments` (enrolled, waitlisted, dropped, completed;
  waiting position 1..n without gaps; override reason; final mark and percent for closed
  terms; UNIQUE section and student, a dropped row is used again) and `enrollment_events`
  (enrolled, waitlisted, promoted, skipped, dropped, moved, override, withdrawn).
  `sections.enrolled_count` and `waitlist_count` are recounted in the same transaction.
  The rules are one function, `checkEnrolment` in `server/enrolment.go`: inactive, closed,
  level, duplicate, clash, prerequisite (level and prerequisite overridable with
  `enrolment.override` and a reason), and a full section answers "wait at n". Until the
  meetings of S8 exist, two sections clash when they share a block in the same term (the
  block grid of the plan is the same in every term). Promotion re-checks the clash and
  skips (event `skipped`, the place in the list is kept).

Editable tables carry `version` (409 `conflict` with `current`). Moments are RFC 3339 UTC in
the database and Unix milliseconds in JSON; dates are `YYYY-MM-DD`; the school zone is
`Europe/Oslo`. Student sort order is `sort_name` (lower-case "last first").

- Admissions (migration 13): `intakes` (year, level, places), `applications` (number `A-<year>-nnnn`,
  stage, position, contact, interview, score, offer), `application_events`, `application_documents`.
  Stages go inquiry, applied, reviewing, interview or waitlisted, offered, accepted, enrolled; any open
  one may be declined or withdrawn, and a declined one reviewed again. Offered, accepted and enrolled
  hold a place. Enrolled creates or finds the guardian and creates a student with status `admitted`,
  who is in no active count, register, roster, message audience or eligible list. The year rollover that
  makes an admitted student active is not part of the application.

- Calendar (migration 14): a `calendar_events` row with `no_school` cancels the lessons of its days and is
  their `calendar_event_id`; `lessons.status_before` remembers what they were. Taking the mark away,
  moving the event or deleting it sets exactly those lessons back; a lesson another no-school day also
  covers goes over to that one. A day with a register taken is refused (409 `registersTaken`, with the
  count).

- Reissue (migration 15, S34): `report_cards` has no plain UNIQUE any more; a partial unique index keeps one
  card per student and term **where `superseded_by` is null**. A reissue writes a new card (a copy with the
  corrected lines, `corrected_on`, `reissue_reason`) and points the old one at it. The old card and its lines are
  never changed. Only the current card is counted, listed, printed and shown to guardians, who see "Corrected on",
  not the reason. The enrolment of the closed term keeps the mark it was closed with (that is history); the
  student's Grades tab and the portal show the corrected mark, the grades report still counts the closing marks.
- Transcript: the current published cards of closed terms. Only the marks 2 to 6 earn the course's credits.
- Bulk excuse (S34): `excuse_batches` (who, when, reason, count, reverted_at); `attendance_marks` keeps
  `batch_id`, `status_before`, `minutes_before` and `note_before`. Taking a batch back works for 24 hours and
  once. It touches only marks that are still as the batch left them: a register saved since takes its marks out of
  the batch, and the answer says how many (`changedSince`).

- Fees (migration 16, S30): `fee_items` (one row per code and currency), `invoices`, `invoice_lines`, `payments`;
  `users.role` takes `bursar`. All amounts are whole minor units with the currency beside them, and nothing adds two
  currencies. The invoice's currency is the student's billing currency.
- Status is derived: `draft` until issued, then `issued`, `partly_paid` or `paid` from what is paid; `void` is final.
  An invoice of nothing is `paid` when issued. "Overdue" is not a status: it is open with a due date before today.
  Drafts and void invoices have no balance, and void invoices are in no sum.
- Issuing gives the number, the KID (the digits of the number and a MOD10 check digit) and the due date 30 days on.
- A payment is more than 0, at most the balance, and never dated after today. A reversal keeps the row, marks it and
  opens the amount again. An invoice with a payment that stands cannot be voided.

- Billing run (S31): one draft tuition invoice per active student with a billing guardian and none for the term, in
  the student's billing currency: tuition of the year, activity fee, and for every child after the eldest of the same
  payer **in the same run** a line of -10 % of the tuition, rounded half away from zero. A second run makes none.
  A missing price stops the whole run (422 `noPrice`); students without a payer are counted, not billed.
- Reminder: only for an overdue invoice and at most every 14 days. The payer gets a message in both languages; a
  payer without a portal user has it on the guardian page only. When nothing is sent because of the rule the answer is
  409 `remindedRecently` with the day of the last one.
- Credit note: an invoice of kind `credit` with negative lines, its own number and status `paid`, linked to the
  original, whose `credited_minor` grows. At most what is open, so a payer never has money to get back; to credit a
  paid invoice the payment is reversed first. Credit notes count with their minus in the sums of the list.
- Import of applicants (S33): at most 512 KiB and 300 rows; comma or semicolon; the headings of
  `public/sample-applicants.csv` or their Norwegian names, in any order; an unknown, repeated or missing heading and a
  ragged line refuse the file (422 `csv`). A row has the rules of an application in the stage Applied. An applicant with the same
  first name, last name and birth date in the same intake, or earlier in the file, is a problem. `sibling` is refused as
  a source, since a file cannot name the sibling. Any problem at import answers 422 with `rows.<index>.<column>` and
  nothing is written.
- The portal shows a guardian the invoices billed to that guardian: no drafts, no void ones, nothing of the other parent.

- Keys: `g` and a letter goes to the daily places (h start, s students, g guardians, a admissions, c courses, e sections,
  r rooms, l timetable, u cover, d registers, o absence log, m messages, b gradebooks, p approvals, k report cards,
  v invoices, y payments, t staff, q search, i settings). The command palette has every place of the navigation. Both
  are one list in `Chrome.places`, filtered by `Route.allowed`.

## HTTP API (`/api`)

Errors are `{code, message, fields, current?}` in the language of the person's stored preferences, and in that of
`Accept-Language` when none is stored or nobody is signed in. Writes need JSON, the same origin and an `Idempotency-Key`; they run in
one transaction with an audit row and replay the stored answer for the same key; a key belongs to one body and address. A change with a new key that asks for what is so
already (a group or status of students, report cards that are out, a message that is read) writes no audit row and raises no version. Lists take
`page`, `pageSize` (1-200), `sort`, `dir`, `q` and filters, answer
`{items, total, page, pageSize}`, and refuse an unknown sort or filter value with 422.

| Method | Path | Permission |
|---|---|---|
| POST, GET, DELETE | `/api/session` (GET adds `zone`, `nowMs`, `school`, `staffId`, `guardianId`, `homeroomGroupId`, `currentTermId`, `enrolmentTermId`) | - / signed in |
| PUT | `/api/preferences` (klar-go; `{locale, mode, density}`) | signed in |
| GET, POST | `/api/notifications`, `/api/notifications/read`, `/api/notifications/dismiss` (klar-go; `{ids}`; every answer is `{items, unread}`) | signed in |
| GET | `/api/health`, `/api/demo-users` (demo), `/api/changes?since` (`latest`, `entities`, `unread`, `newestNotification`) | - / demo / signed in |
| POST | `/api/demo-session` (demo switch) | signed in, demo |
| GET | `/api/dashboard/{students,sections,sectionsFull}` | per tile |
| POST, PUT, DELETE | `/api/calendar`, `/api/calendar/{id}` (answers `lessonsCancelled`, `lessonsRestored`), `POST /api/calendar/preview` (the counts before a save) | calendar.write |
| POST | `/api/report-cards/{id}/reissue` (`{version, reason, lines: [{id, mark, percentBp, comment}]}`; answers the new card; 409 `cardSuperseded`, `cardNotPublished`, `conflict`; 422 `reason`, `lines.N.*`) | reportcard.publish |
| GET | `/api/report-cards/print?term&group` (every current card of a group), `/api/students/{id}/transcript` | reportcard.read (a homeroom teacher: own group) |
| POST | `/api/attendance/batches/{id}/revert` (answers `{count, changedSince}`; 409 `batchReverted`, `batchTooOld`) | attendance.amend |
| GET | `/api/invoices` (+ `/export.csv`; filters status, overdue, currency, term, yearLevel, student, guardian; answers `totals: [{currency, totalMinor, balanceMinor}]`), `/api/invoices/{id}`, `/api/payments`, `/api/fee-items`, `/api/students/{id}/invoices`, `/api/guardians/{id}/statement` | fees.read |
| POST, PUT | `/api/invoices`, `/api/invoices/{id}` (draft only, 409 `notDraft`), `/issue`, `/void` (409 `hasPayments`), `POST /api/invoices/issue` (`{ids}` answers `{issued, skipped}`), `PUT /api/fee-items/{id}` | fees.write |
| POST | `/api/invoices/{id}/payments` (409 `notPayable`; 422 `amountMinor` over the balance), `/api/payments/{id}/reverse` (409 `alreadyReversed`) | fees.write |
| POST | `/api/billing/preview` (writes nothing), `/api/billing/run` (`{termId, yearLevels}` answers `{created, alreadyInvoiced}`) | fees.run |
| POST | `/api/invoices/remind` (`{ids}`, or `{matching: true, except}` with the list's query in the address; answers `{sent, recentlyReminded, notOverdue}`), `/api/invoices/{id}/credit` (`{version, reason, lines: [{description, amountMinor}]}`) | fees.write |
| GET | `/api/reports/fees?currency` (+ `.csv`), `/api/invoices/{id}/document` | fees.read |
| GET | `/api/portal/children/{id}/invoices`, `/api/portal/invoices/{id}` | portal.read (own) |
| POST | `/api/applications/import/preview` (`{intakeYearId, csv}` or `{intakeYearId, rows}`; writes nothing; answers the rows with their problems), `/api/applications/import` (`{intakeYearId, rows}` answers `{created, numbers}`) | admissions.write |
| GET | `/api/intakes`, `/api/applications?intake&yearLevel` (the board, at most 200 cards), `/api/applications/{id}` | admissions.read |
| PUT | `/api/intakes` (places, never under those taken) | school.settings |
| POST, PUT | `/api/applications`, `/api/applications/{id}`, `/{id}/move`, `/{id}/documents` (409 `invalidTransition`, `columnFull`, `noPlaces`; offers and refusals also need admissions.decide) | admissions.write |
| POST | `/api/applications/offer` (all or nothing; `{ids, versions, decisionNote}`, the versions in the order of the ids), `/api/applications/{id}/lapse` | admissions.decide |
| GET | `/api/portal/children` (the guardian's own children with portal access, with today's lessons, absence counts of the term, new cards) | portal.read |
| GET | `/api/portal/children/{id}/timetable?week`, `/grades`, `/attendance`, `/report-cards`, `/api/portal/report-cards/{id}` (S20; published assessments and published cards only; the running percent only with `portal_shows_running_average`; another child is 404) | portal.read |
| POST | `/api/portal/children/{id}/absence` (S20; from today, the first day at most 5 days ahead, at most 5 days; becomes a notice with source `guardian`) | portal.reportAbsence |
| GET | `/api/students` (sort name, number, yearLevel, group, status; filters yearLevel, group, status, from, to, q), `/api/students/{id}` | student.read |
| POST, PUT | `/api/students`, `/api/students/{id}` (guardian rows, unique number, age 11-21 on the enrolment date, one primary and one billing guardian, `version`) | student.write |
| GET | `/api/guardians` (sort name, children), `/api/guardians/{id}` | guardian.read |
| POST, PUT | `/api/guardians`, `/api/guardians/{id}` (unique email, `version`, 409 with `current`) | guardian.write |
| GET | `/api/students/export.csv` (the list's parameters, no paging; BOM, formula guard, audited; a limited row has no contact data) | student.read |
| POST | `/api/students/bulk/count`, `/api/students/bulk` (action setGroup or setStatus leave/active on `ids` or a `query` with `except`; at most 5 000; 422 refuses the whole action; a `query` without a match answers `count` 0) | student.write |
| GET, PUT | `/api/saved-views/{list}` (klar-go; `students` and `absence-log`; `{views, default}`, `views` null before the first save; at most 100 views) | signed in |
| GET | `/api/staff` (filters kind, department, active), `/api/staff/{id}` | staff.read |
| GET | `/api/courses` (filters department, yearLevel, kind, active), `/api/courses/{id}`, `/api/rooms` | course.read |
| POST, PUT | `/api/staff`, `/api/staff/{id}` (S5: unique number, `maxWeeklyLessons` 1-35, version check, 409 with `current`) | staff.write |
| POST, PUT | `/api/courses`, `/api/courses/{id}` (S5, server only so far: unique code, `prerequisites` rows `{courseId, minMark, allowConcurrent}` replaced as a set, a cycle or a self-reference is a 422 on `prerequisites.<row>.courseId`) | course.write |
| POST, PUT | `/api/rooms`, `/api/rooms/{id}` (S5, server only so far: unique code, capacity 1-1000, type one of the six) | course.write |
| GET | `/api/search?q=` (S5, server only so far: two letters at least; up to 8 hits per kind in groups `{kind, items: [{id, label, detail, path}]}`: students (name, number, year, group, no contact data), guardians only for who holds guardian.write, staff, courses, sections; a guardian gets 403) | student.read |
| GET | `/api/gradebooks`, `/api/sections/{id}/gradebook`, `/api/students/{id}/grades` (S15) | gradebook.read (a teacher: own sections) |
| PUT | `/api/sections/{id}/scores` (S16; cells with `version`, all or nothing, 422 `cells.N.pointsX10` for a decimal or a value over the maximum, 409 `conflict` with `current.cells`, 409 `gradesSubmitted`/`termClosed`) | gradebook.write |
| GET, PUT | `/api/sections/{id}/final-grades` (S17; suggestion, absence share, final mark, reason, comment, row `version`; 422 `rows.N.finalOverrideReason`, 409 `conflict`, 409 `gradesSubmitted`) | gradebook.read / gradebook.write |
| GET | `/api/grades/approvals?term` (S18; submitted sections with distribution, last term's distribution, overrides, IV list, counts per status) | grades.approve |
| POST | `/api/sections/{id}/grades/approve`, `/return` (S18; return needs a `note`, 422; `version` as for submit; only a submitted section in a term in grading, else 409 `notSubmitted` / `termNotGrading`) | grades.approve |
| POST | `/api/terms/{id}/status` (S18; planned -> open -> grading, 409 `invalidTransition`, `conflict`, `termClosed`) | reportcard.publish |
| GET | `/api/terms/{id}/close-status` (S18; per year level counts, blockers, enrolments, students, cards) | reportcard.read |
| GET | `/api/report-cards?term&group` (S19; one row per homeroom group, and the cards of `group`; a homeroom teacher sees only the own group, 403 otherwise) | reportcard.read |
| GET, PUT | `/api/report-cards/{id}` (S19; PUT is the homeroom comment of a draft card, office or the homeroom teacher of the student's group; 409 `cardPublished`, `conflict`) | reportcard.read |
| POST | `/api/report-cards/publish` (S19; `termId`, optional `groupId`; `published` is 0 when all of them are out already, 409 `nothingToPublish` when there is no card) | reportcard.publish |
| GET | `/api/reports/grades` and `.csv` (S19; `term`, `department`; distribution per course and section, pass rate 2 to 6, share of IV) | report.read |
| POST | `/api/terms/{id}/close` (S18; issue date, signatory, publish; 409 `sectionsNotApproved` with `current.sections`; completes enrolments, writes report cards and lines from migration 8, closes the sections) | reportcard.publish |
| POST | `/api/sections/{id}/grades/submit` (S17; open or returned -> submitted; 422 naming students without a final mark; `version` of the section shown, 409 `conflict` when it has changed) | gradebook.write |
| PUT | `/api/sections/{id}/gradebook/setup` (S15; weights sum to 100, 409 `hasScores` unless `confirmDelete`, 409 `gradesSubmitted`) | gradebook.write |
| GET | `/api/sections` (term defaults to the current term; filters department, yearLevel, teacher, full, gradeStatus; sort name, course, block, fill, waitlist, gradeStatus), `/api/sections/{id}` | section.read |
| PUT | `/api/sections/{id}` (S6: `{version, capacity, status}`; capacity not under the enrolled count; a raise promotes and the answer lists `promoted`; 409 `termClosed` in a closed term) | section.write |
| GET | `/api/sections/{id}/roster` (enrolled, waiting in order, `events`, `acceptsChanges`), `/api/sections/{id}/eligible` (active students of the course's year with a verdict each), `/api/students/{id}/enrolments` | section.read |
| POST | `/api/sections/{id}/roster/check` (query: `{add, remove}` -> a verdict per added student: enrol, wait at n, blocked with reasons) | enrolment.write |
| PUT | `/api/sections/{id}/roster` (`{version, add, remove, overrides}`; a blocked student is a 422 on `add.<studentId>`), `/api/sections/{id}/waitlist` (`{version, order}`: every waiting enrolment once) | enrolment.write |
| POST | `/api/enrolments/{id}/drop` (`{version}`; promotes; drops also while grading; 409 `termClosed`) | enrolment.write |
| GET | `/api/terms`, `/api/groups`, `/api/departments`, `/api/periods` | section.read |

## Decisions

- 14 Dec 2026 (S1): student and guardian names may be up to 120 characters (the edge-case
  student `S-20001` has a 120-character name).
- 14 Dec 2026 (S1): until S2 adds `src/Main.elm`, `npm run build` is `go vet` and `go build`
  of the server (`scripts/run.mjs --build`); `verify` has no `test:elm` or `test:browser`
  step yet (COMMON 1.20).

- 17 Dec 2026 (S20): the session answer carries `language` (the guardian's `guardians.language`, null for staff); a guardian with no stored preferences starts in it, and anybody else without them in the language of the browser, whoever used the page before. The seed gives Kari Haugen `en` and Omar Farah `nb`. The user menu has "Switch demo user" (COMMON 1.5) when the session says `demo`. A guardian may open `/print/report-card/:id` (the server serves the published card of the own child).
- 14 Dec 2026 (S2): `GET /api/portal/children` (portal.read) was added to S1's routes so that the guardian's landing is real; S20 widens the portal. The three browser files of the plan start as one file, `scripts/browser.test.mjs`; `browser-office` and `browser-teaching` are made by the first slice that has a case for them.
- 14 Dec 2026 (S2): `npm run build` is the Elm build again (COMMON 1.20); the server build (go vet and go build) is `npm run build:server` and part of `verify`.


### Registers (S12, 16 Dec)

Tables `attendance_marks`, `student_days` and, because a register reads it, `absence_notices` (migration 6; the notice routes and screens are S13, built 16 Dec: `GET /api/absence-notices`, `POST /api/absence-notices/preview` (query), `POST`, `PUT`, `DELETE` on notices with the retroactive rule of 5.1, `GET /api/students/{id}/attendance`, the students list `attendanceBp` column, sort `attendance` and filter `chronic`). The seed (`seed_attendance.go`) takes registers for the last school days of Yusuf Farah's sections and Ingrid Solberg's at the small seed (the running term at the full seed), leaves the clock day's registers untaken except period 1 of Emma Haugen's group (Emma absent, F7), and gives one 10B student a notice covering the clock day (F6). Permissions: `attendance.read` / `attendance.take` narrowed per record (a teacher of the section, the lesson's teacher or substitute; the office through `attendance.amend`); a register of a future lesson is 409 `lessonNotStarted`, after `register_lock_days` it is 409 `registerLocked` for a teacher.
