# Campus

The school office system of the fictional Solbakken International School: students and
guardians, staff, courses, sections, and later the timetable, attendance, the gradebook,
report cards and a guardian portal. See `SPEC.md` for what is built and
`plans/apps/campus.md` for the plan. All demo data is synthetic.

## Status

Library update (25 Dec): the workarounds for Klar are gone (`FINDINGS.md`, "The library after three rounds"): `AppShell.pageKey`, page parameters in `ServerList`, `Grid.focusCell` and `Grid.width`, `Format.monthYear`, `List.Joins` for the absence log. Tests added: 3 elm-test (`FormTest`, `LogFiltersTest`), a browser case in `browser-office`, checks in `browser-teaching` and `browser-sweeps`.

Slice S24 (hardening, speed, tour): `scripts/perf.mjs`, `server/perf_test.go` (budgets, query plans, `TestNoUnbuiltExtension`), the tour T1 in `scripts/browser-tour.test.mjs`, `scripts/browser.test.mjs` split (the timetable views and the portal are in `scripts/browser-views.test.mjs`), migration 17 (indexes). Found and fixed on the way: the Final grades tab kept old suggestions after scores were saved and Submit failed without saying why; the command palette and the `g` keys knew only 11 of the places in the navigation; the clash report, the absence log, grade approvals and the seed were slow.

Slice S33 (an optional extension, server and client): import of applicants from CSV at `/admissions/import`; the sample file is `public/sample-applicants.csv` (two of its five rows are wrong on purpose). Server: `server/import.go`, `TestImportPreviewFlagsDuplicates` and `TestImportAllOrNothing`. Client: `Page.AdmissionsImport`. Tests: browser J21 (2 cases) in `scripts/browser-import.test.mjs`.

Slice S31 (an optional extension, server and client): the billing run, reminders, credit notes, the fee documents, the fee report and the portal tab. Server: `server/billing.go`, `server/fees_follow.go`, `server/fees_report.go`, 8 Go tests in `billing_test.go`. Client: `Page.BillingRun`, `Page.FeesReport`, `Page.PrintFees`, `Api.Billing`; credit and reminder in `Page.Invoice` and `Page.Invoices`; `FeesTab` in `Page.PortalChild`. Tests: browser J19 second half (5 cases) in `scripts/browser-billing.test.mjs`. Not built: payment plans, and money to get back.

Slice S30 (an optional extension, server and client): invoices and payments, and the role bursar. Server: migration 16 (`server/fees_schema.go`), `server/fees.go` (reads), `server/fees_write.go`, `server/seed_fees.go`, 12 Go tests in `fees_test.go`. Client: `Page.Fees` is the one page Main knows; behind it `Invoices`, `Invoice` (with `InvoiceActionSpec`), `InvoiceForm` (with `InvoiceSpec`, a function of the currency), `Payments` and `FeeItems`; `FeesTab` on a student and a guardian; `Api.Fees`, `Copy.Fees`. Tests: `tests/FeesTest.elm`, browser J19 first half (7 cases) in `scripts/browser-fees.test.mjs`.

Slice S34 (an optional extension, server and client): reissue of a report card, batch print, transcript and undo of a bulk excuse. Server: migration 15 (`server/reissue_schema.go`), `server/reissue.go`, 6 Go tests in `reissue_test.go`. Client: `Page.Reissue` and `ReissueSpec` (the drawer on a card), `Page.Print` (one host for the three printed documents) with `PrintKit`, `PrintReportCard` and `PrintTranscript`, the Undo action of the toast in `Chrome` (F8 moves to it), the button on the audit entry in `Page.Audit`; the page titles moved from `Route` to `RouteTitle`. Tests: browser J22 (4 cases) in `scripts/browser-reissue.test.mjs`.

Slice S32 (an optional extension, server and client): the term calendar. Server: migration 14 (`lessons.status_before`), `server/calendar.go` (preview, add, change, delete, the no-school rule); `GET /api/calendar` now answers up to 130 days. Client: `Page.TermCalendar` (screen 38, `/calendar`), `TermCalendarView`, `TermCalendarSpec`, `TermCalendarMerge`, `Api.SchoolCalendar`. Tests: 3 Go in `calendar_test.go`, browser J20 (3 cases) in `scripts/browser-calendar.test.mjs`. Left: lessons of a meeting that was added while the day was marked are not made afterwards.

Slices S28 and S29 (optional extensions, server and client): admissions. Server: migration 13 (`intakes`, `applications`, `application_events`, `application_documents`, the student status `admitted`), `server/admissions.go` (stages, board, detail, tiles), `server/admissions_write.go` (form, move, the admitted student), `server/admissions_offers.go` (documents, bulk offer, lapse, places), `server/seed_admissions.go` (Aksel Brenna accepted for Year 8, twelve in Interview, one lapsed offer). Permissions `admissions.read` and `admissions.write` (administrator, registrar), `admissions.decide` (administrator). Client: `Page.Admissions` with `AdmissionsBoard`, `AdmissionsRanking`, `AdmissionsDetail` (drawer), `AdmissionsPlaces`, `AdmissionsSpec`, and `Page.ApplicationForm`; two start tiles; the saved view "Admitted for 2027/28". Tests: 10 Go in `admissions_test.go`, 4 elm-test in `AdmissionsTest`, browser J18 (6 cases) in `scripts/browser-admissions.test.mjs`. Left: no simulated inquiry from the ticker, no year rollover of admitted students.

Slice S27 (17 Dec, B29, an optional extension, server and client): cover planning. Server: migration 12 (`staff_absences`), `server/cover.go` (`GET /api/cover?date`: teachers away, their lessons with and without cover, ranked free teachers per lesson; `GET, POST, PUT, DELETE /api/staff-absences`; `freeTeacherRows` is shared with `/api/timetable/free-teachers` and leaves out teachers who are away), `server/seed_cover.go` (two teachers away on the clock day, one lesson without cover), tile `lessonsWithoutCover`; assigning is the existing lesson PATCH with `substituteId` (it already notifies the substitute and puts the lesson on My day). Client: `Page.Cover` (screen 33, `Calendar`, `Table` with a `Select` of free teachers and Assign, a `Drawer` with a `Form` to record an absence), `Page.CoverSpec`, `Api.Cover`, a start tile. Tests: 2 Go in `cover_test.go`, 2 elm-test in `CoverTest`, browser J17 in `scripts/browser-cover.test.mjs`. Left: delete or edit an absence from the screen (the routes exist and are tested), a free-teacher count in the day's calendar dots.

Slice S26 (17 Dec, B29, an optional extension): absence follow-up, the absence limit and student notes. Server: migration 11 (`followups`, `student_notes`), `server/followups.go` (`afterMarksChanged`, called by the register save and every notice write and by the seed: chronic, three unexplained in a row, limitWarning and limitExceeded per course, once per student, section and reason, not again for 14 days after a resolve), `server/followups_routes.go` (queue, detail, `action` contacted/resolved with a `contact` note, `warning` drafts a message to the guardians), `server/notes.go` (office and homeroom teacher; restricted notes for the office only). Client: `Page.Followups` (screen 32, `WorkQueue` with a sparkline, course shares, a `Timeline` of absences, contacts), `Page.StudentNotes` (the Notes tab), `Api.Followups`. Tests: 4 Go in `followups_test.go`, browser J16 in `scripts/browser-followups.test.mjs`.

Slice S25 (17 Dec, B27, an optional extension): messages to guardians. Server: migration 10 (`messages`, `message_recipients`), `server/messages_school.go` (list, get, create and change a draft, send with a snapshot of the recipients, 409 `alreadySent`), `server/messages_audience.go` (the audience tree for the office or a teacher, the count, the expansion to guardians who receive messages, once each), `server/messages_portal.go` (the inbox, mark read, the Messages tabs), `server/seed_messages.go` (F12: Kari Haugen has one unread message, Omar Farah has read his; two sent, one draft by Ingrid Solberg), permissions `message.read` and `message.send`. Client: `Page.Messages` (one page for Main: list, composer, sent message, inbox), `Page.MessagesTab` on student and guardian, "Message guardians" on the students list. Tests: 3 Go in `messages_school_test.go` (the file `messages_test.go` is S23's), 3 elm-test, browser file `scripts/browser-messages.test.mjs` (J15, J15b). The tour adds: as Marte Nygård write to group 10A, send, then sign in as Kari Haugen and open the message.

Slice S21 (17 Dec, B25, partly): start pages, live activity, notifications. Server: migration 9 (`notifications`), `server/notifications.go` (list, read, dismiss, `/api/attendance/remind`), `server/ticker.go` (`--simulate`: registers of started lessons), `server/dashboard_charts.go` (three chart endpoints), notifications on grade submit and return; 5 Go tests in `notifications_test.go`. Client: `Bell` (`Indicator.count` on the button, `NotificationCenter` in a `Popover`, polling), `Page.StartCharts`, the start page refreshes when `/api/changes` moves, "Remind teachers" on Registers of the day. Tests: C16 and "Tiles fail alone" in `scripts/browser.test.mjs`. Left: `to grade` and the homeroom card in My day, the Live mark with pause, the waiting-list and cover notifications, scores and notice steps of the ticker, a bulk selection for Remind teachers (it reminds all missing lessons of the day), tile click counts equal to list counts.

Slice S20 (17 Dec, B25): the guardian portal. Server: `server/portal.go` (home with today's lessons, absence counts and new cards; the week; the absence report with its date rules), `server/portal_child.go` (published grades, attendance, published cards), 8 new Go tests in `portal_test.go`; `studentAttendance` and `reportCardGet` share their bodies with the portal. Client: `Page.Portal` (home, one page for three routes), `Page.PortalChild` (tabs), `Page.PortalAbsence` (a `Form` with a `DateRangePicker`), `Api.Portal`; the portal navigation has Home, Report absence, Settings; "Switch demo user" in the user menu; a guardian starts in the language on record. Tests: J11, switch demo user, the portal in Norwegian and the portal at 390 px in `scripts/browser.test.mjs`, 2 elm-test in `RouteTest`.

Slice S19 (16 Dec, B23): report cards, print and the grades report. Server: `server/reportcards.go` (`writeReportCards` shared by the close and the seed, list per group, get, comment while draft, publish), `server/reportgrades.go` (grades report and CSV), `server/seed_reportcards.go` (every closed term gets published cards, so Emma and Magnus Haugen have last year's Term 2; F10), 4 Go tests in `reportcards_test.go`. Client: `Page.ReportCards` (term `Select`, groups grouped by year level, Publish for a group or all behind a `ConfirmDialog`), `Page.ReportCard` (the snapshot, `InlineEdit` for the homeroom comment while draft), `Page.PrintReportCard` (no shell, light theme, `printPage` port, labels follow the language), `Page.GradesReport` (term and department `Select`, `Stat` tiles, a bar chart per course, a table per section, CSV). Tests: the third part of J10 in `scripts/browser-grades.test.mjs`, C15 print in `scripts/browser.test.mjs`. Batch print, reissue and transcript came with S34.

Slice S18 (16 Dec, B23): approvals and term close. Server: migration 8 (`report_cards`, `report_card_lines`), `server/terms.go` (status steps, close-status, close), `server/approvals.go` (list, approve, return, the `sectionsToApprove` tile), 4 Go tests in `terms_test.go`; `GET /api/my-day` also lists the teacher's returned sections with the note. Client: `Page.Approvals` (a `WorkQueue`, a `Chart.bar` of this term against last term, overrides and IV lists, Approve and Return with a required note, next item selected after an action), `Page.CloseTerm` with `Page.CloseSpec` (a `Form` wizard in three steps, `Form.rejected` on a 422), the returned note on the gradebook and on the start page, the dashboard tile "Sections to approve". Tests: 4 elm-test in `FormTest` (the wizard), the second part of J10 in `scripts/browser-grades.test.mjs`. Left for S19: the report cards screen, print and the grades report.

Slice S17 (16 Dec, B23): the gradebook side panel, the cell conflict and final grades. Server: `server/absence.go` (`courseAbsence`), `server/finalgrades.go` (GET and PUT final-grades, POST grades/submit), 4 Go tests in `finalgrades_test.go`. Client: `Page.Gradebook` is split into `GradebookModel` (state and pure functions), `GradebookView`, `GradebookPanel` (a `Splitter` side panel that follows `Grid.focusedCell`: flag `Radio`, comment, category averages, projected result), `GradebookConflict` (one `ConflictResolver` field per conflicting cell) and `GradebookFinal` (the Final grades `DataGrid`, `StateMachine`, Submit). Tests: 3 more elm-test in `ScoringTest`, `GradebookConflictTest` (3), browser J4 and the first part of J10 in `scripts/browser-grades.test.mjs`. Left for S18: approval.

Slice S16 (16 Dec, B23): the gradebook grid. `PUT /api/sections/{id}/scores` (`server/scores.go`: all or nothing, versions per cell, decimals and values over the maximum refused, 409 with `current.cells`), `Page.Gradebook` at `/gradebook/:id` (a `DataGrid` with one column per assessment, a category `SegmentedControl`, read-only Average, Mark and Flags, a status line with the unsaved count and the class average after save, Ctrl+S, `LeaveGuard`, the "Changed on the server" notice, the read-only reason when submitted); the gradebooks list now opens the grid and the grid links to the setup. `Page.Student` was split first (`Page.StudentParts`). Tests: 3 Go in `scores_test.go`, 10 elm-test (`ScoringTest`), browser J3 in `browser-teaching`. Left for S17: side panel, cell resolver, final grades.

Slice S14 (16 Dec, B21 and B22): the absence log and the attendance report. `server/absencelog.go` (`GET /api/attendance/log` with `from` and `to` required and at most 92 days apart, filters `status`, `yearLevel`, `group`, `section`, `noNotice`, the CSV, `POST /api/attendance/log/excuse/count` and `/excuse`: ids or a matching query, refused over 5 000), `server/reports.go` (`GET /api/reports/attendance` and its CSV from `student_days` and the lesson counters), the tiles `attendanceRate` (basis points) and `unexplainedToday`. Client: `Page.AbsenceLog` (range picker, status, year, group, section and no-notice filters, all in the address; saved views; bulk "Mark excused" behind a confirm dialog that shows the server's count), with its columns in `Page.AbsenceLogColumns`, the reason field and dialog in `Page.AbsenceLogParts`, the section search in `Page.LogSections` (a `serverSearch` select: the address keeps the section id, the select looks its name up); `Page.AttendanceReport` (week line, year bars, heat map, one table from the same answer). B22 finished it: `Main.elm` is split (`src/Enter.elm` holds opening a page, carrying out a page's effect and the sign-out reset; Main is 510 lines), the start page has two more tiles ("Attendance, last 30 days" for `report.read`, linking to the report, and "Unexplained absence today" for `attendance.amend`, linking to the log), and the section filter is on screen. A section is not part of a saved view (a section belongs to one term). Left: `TestDefaultListsUseIndexes` at the full seed (the orchestrator runs it); batch undo came with S34.

Slice S13 (16 Dec, B21): absence notices, the register lock and student attendance. `server/notices.go` (list, preview, create, change, delete; a notice excuses the student's undocumented absent marks in its days, also in registers already taken, and gives them back when it shrinks or goes), `server/studentattendance.go` (`GET /api/students/{id}/attendance`), `server/chronic.go` (the attendance column, sort and `chronic` filter of the students list). Client: `Page.Notices` (`/attendance/notices`, `/attendance/notices/new`, a drawer form with the preview sentence, the palette action), `Page.StudentAttendance` (the Attendance tab), the 30-day column and the "Chronic absence" switch and seeded view on Students. Tests: 6 Go in `notices_test.go`, 6 elm-test, five browser cases in `scripts/browser-teaching.test.mjs` (J2 and four more).

Slice S12 (16 Dec, B20): registers. Migration 6 (`attendance_marks`, `student_days`, `absence_notices`), `server/attendance.go` (`GET /api/attendance/day`, `/api/attendance/missing-days`, `GET`, `PUT /api/lessons/{id}/register`, `GET /api/my-day`, the tile `registersMissing`), `server/seed_attendance.go` (full seed time: not measured by the lane). Client: `Page.Registers` (`/attendance`), `Page.Register` (`/attendance/lessons/:id`, a `DataGrid` with one-letter status codes, Ctrl+S through `Chrome`, `LeaveGuard` key `register`), "My day" and the missing-registers tile on `Page.Start`. Also this run: `Page.TimetableGesture` split into `TimetableGestureState` and `TimetableGestureView` (S11 repair). Tests: 10 Go in `attendance_test.go`, browser file `scripts/browser-teaching.test.mjs` (J1, J13, a series change keeps a lesson with a register).

Slice S11 (16 Dec, B20): timetable gestures, series changes, added lessons. Server `server/meetings.go`: `PATCH /api/meetings/{id}` (series from `effectiveFrom`, answers `kept`, `generated`, `removed`), `POST /api/meetings`, `DELETE /api/meetings/{id}?from&version`, `POST /api/lessons`; a double lesson is only P1+P2, P3+P4, P5+P6; lessons carry `meetingId` and `meetingVersion`. Client: `Page.TimetableGesture` (the finished `TimeGrid.change`, the pending draft, a `Modal` with a `Radio` "This lesson only / Every week from" and a `DatePicker`, the clash `Alert` and suggestion buttons in the dialog, spring-back on Cancel, "Add a lesson" from an empty slot with `Select.serverSearch`); the day and week grids are no longer read-only for `timetable.write`. Tests: 4 Go in `meetings_test.go`, 1 elm-test, browser J6, J14, a refused gesture and Add a lesson in `browser-timetable.test.mjs`; J7-J9 moved to `browser-enrolment.test.mjs`.
Slice S10 (16 Dec, B20): timetable changes by form. `PATCH /api/lessons/{id}` (date, period, length, room, substitute, status, note; `version`; a clash is a 409 `clash` whose `current` holds `clashes`, `suggestions` and `overridable`), `POST /api/timetable/check`, `GET /api/timetable/suggest`, `GET /api/timetable/free-teachers`; `server/findclashes.go` is the one place a clash is decided on write, `server/clashes.go` the read side, and `locateClashes` gives each row of the report a date, building and room page. Client: `Page.TimetableChange` (the drawer's actions, check then save, suggestions as buttons, the override reason), the week grid reloads after a save (`WeekPlan.reload`), `Klar.Api` keeps the body of an error, so a 409 is read with `Remote.extension`. Tests: 9 Go in `timetable_write_test.go`/`timetable_test.go` for S10, 2 elm-test, browser file `scripts/browser-timetable.test.mjs` (J5, the week grid after a save, the clash links).

Slice S9 (16 Dec, B19): week views and the clash report. `GET /api/timetable` takes `group` (core sections of a homeroom group) and `student` (enrolled sections); `GET /api/timetable/teachers` feeds the picker; `GET /api/rooms` adds `lessonsWeek`. Client: `WeekPlan` (read-only `TimeGrid.workWeek`, used by `Page.TimetableWeek`, staff detail and the student Overview), `Page.Clashes` at `/timetable/clashes`, the Week view of `/timetable`, keys `t` `[` `]`, a 390 px layout (the window width comes from `Browser.Events.onResize`, `Context.narrow`). Tests: 4 Go, 2 elm-test, 6 browser cases.

Slice S8 (16 Dec, B18): the timetable data and the day view. Migration 5 (`meetings`, `lessons`, `calendar_events`); `server/seed_timetable.go` makes the meetings from the block grid (doubles on P1+P2, P3+P4, P5+P6), the lessons of this year's terms without the no-school days (`seed_calendar.go`: week 9 of a term, Christmas, New Year, 1 and 17 May; small seed: Term 1 from 10 days before today), gives the sections that had no room one (the seed adds labs, art and music rooms: 69 rooms at the full seed), makes every room hold its section, leaves one elective section per term with no meeting, and plants in Term 1 one room booked twice, one teacher booked twice, one section in a room smaller than its enrolment and three over-loaded teachers. `server/clashes.go` is the read side of the clash rules (room, teacher, students, capacity, room type; period ranges, so a double lesson holds both periods); `server/timetable.go` has `GET /api/timetable?from&to&room|teacher|building` (at most 31 days), `GET /api/calendar` (at most 62) and `meetings` in the section answer. Client: `/timetable` (`g l`), `src/Timetable.elm` (the one place lessons become `TimeGrid` events, with the school zone), a Meetings tab on the section page. Left for S9-S11: week views, the clash report screen, every change.

Slice S5 client (15 Dec): the catalogue is on screen. Courses (list, detail, form with prerequisite rows and the server's cycle message on its row), staff (list, detail, edit drawer), rooms (grouped table, add and edit drawer) and the Search page, plus the palette's server section over `/api/search` (type two characters in Ctrl+K). New shortcuts `g c`, `g r`, `g t`, `g q`. B15 closes S5: a 409 `ConflictResolver` on the course form, the staff drawer and the room drawer (draft kept, "Use all theirs", merged save), a "New staff member" drawer on the staff list, and a `LeaveGuard` plus Ctrl+S on the course form. Nothing is left of S5.

Slice S6 (15 Dec, B16): sections and the enrolment engine. Migration 3 (`enrollments`, `enrollment_events`); `server/enrolment.go` holds the rules of plan 5.4 in one function (`checkEnrolment`: inactive, closed, level, duplicate, clash, prerequisite, full means "wait at n") and promotion (clash re-checked, a clashing student is skipped and keeps the place); `server/roster.go` has the S6 routes (section capacity and status, roster, eligible, check, apply with overrides, waiting-list order, drop, a student's enrolments); `server/seed_enrolment.go` fills the core sections with their groups, electives in free blocks, final marks in closed terms, waiting lists in Term 2, fixture F3 (Chemistry 11-1 full, three waiting, Jonas Lie first with the block free, the next two clash) and F4 (Drama 9-1 with exactly one free place; Nora Vik and Elias Moe have its block free). On screen: the Sections list (`g e`, term `Select`, a full filter, fill bars, all in the address) and the section page (fill, status `StateMachine`, Roster, Waiting list, History, capacity drawer). Left of S6: fixtures F2 (exactly 2 of Mathematics 10-2 in Spanish 10-1) and F5 (Selma Aas and a "Mathematics R 11" course, which needs a catalogue change the full-seed count of 84 courses does not allow yet); clashes are by block until the meetings of S8.

Slice S1 (server foundation) is built: clock (`--clock`), the school zone, migrations 1-2, sessions, audit, idempotency, optimistic concurrency, the 32 permissions with the record rules, the seed of people and the academic structure, and the S1 routes of plan 6.1.

Slice S2 (client shell) is built in its parts A and B and the teacher's sections of part C: sign-in with demo users, the side navigation by permission, the user menu, the school zone and clock, the start page with three tiles, the students list (year, group, status, search, the query in the address), the student page (Overview, guardians, medical marker), settings (language, mode, density, kept on the server and in localStorage), the guardian's portal home, Not found and No access, in English and Norwegian. The frame has the command palette (Ctrl+K), the shortcut sheet (`?`), the shortcuts `g h` (home), `g s` (students), `g i` (settings) and toasts (`src/Chrome.elm`). The browser files `browser-office` and `browser-teaching` are made by the first slice with a case for them (S3 and S12).

Slice S4 (students list complete, guardians) is built in part: the server side is complete (`GET /api/students/export.csv`, `POST /api/students/bulk/count` and `/bulk`, `GET`/`PUT /api/saved-views/{list}`, `POST`/`PUT /api/guardians`, the primary guardian in the students list), and the students list has saved views per person (the seeded "Year 10" and "On leave"), bulk actions with a count confirm (move to a group, set on leave or active; "all matching" asks the server for the count first and names the filter in words), the CSV of everything that matches and the CSV of the page, "No students match" with Clear filters, and the student page has a History tab (`AuditLog` with `Diff`). Left: the Guardians screens (list, detail, drawer edit).

## Run

**Before the first start on a database from before 27 December 2026, stop the server and copy the file** (`data/campus.sqlite`, and the
`-wal` and `-shm` files beside it when they are there). Migration 19 moves what klar-go keeps now into its tables and drops the
application's own; an older build cannot open the file afterwards.

    npm start                                  # go run ./server --demo (full seed) on http://127.0.0.1:8807
    node scripts/run.mjs --seed-size small --clock 2026-12-14T10:20:00+01:00

The server prints `Campus ready at http://127.0.0.1:8807`. Flags: `--port` (0 picks a free
port), `--db` (default `data/campus.sqlite`, never reset by startup), `--demo` (seed an empty
database and show the demo users), `--seed-size small|full`, `--clock <RFC 3339>` (the server
clock starts there and runs on; needs `--demo`), `--clock-stopped` (with `--clock`: the clock stays
at that instant; the browser tests use it, so a case that reads "now" does not drift during a long run).

Slice S3 (student form) is built: `/students/new` and `/students/:id/edit` (`src/Page/StudentForm.elm`, declaration in `src/Page/StudentSpec.elm`), with guardian rows, the server's field messages on fields and rows, the 409 path with `ConflictResolver`, `LeaveGuard` (`Main` holds the guard), Ctrl+S, `n` on the students list, a New student button and an Edit button. `Main.elm` is split: `Types.elm` (model, messages), `View.elm`, `Frame.elm`.

## Patterns

Transport: `src/Transport.elm` is the one module that sends; the library's `Klar.Api` makes the requests, reads the answers and keeps the `Idempotency-Key`s, and `src/Api.elm` adds the app's two or three words about them. A write is `Api.write` (the same body to the same address keeps its key until an answer has come) when sending it again must not do it twice, and `Api.writeAnew` when an older answer would be wrong and doing it again is harmless (publishing report cards, the bulk change of students, a reminder, the sign-out). A write that can be meant again after somebody undid it sends the version it was decided on (submit, approve, return, an offer, withdrawing a student, sending a message), which makes it another write. A dialog that creates something, and the question of the bulk excuse, takes new keys each time it opens (`Klar.Api.newKeys`). Every `Keys` of a page has a seed of its own (`nonce ++ "-notes"`). `Main` marks every command with the person and the sign-in (`Main.late`), so an answer that comes after another sign-in is dropped; a student form that was open when the session ended waits for the same person only.

A form (copy these): the declaration `src/Page/StudentSpec.elm` (fields, labels in both languages, client rules, `fill`, `fromStudent`, `encode`), the page `src/Page/StudentForm.elm` (one `Form.State`, one `Api.write` per save with the page's own `Klar.Api.Keys`, the 409 flow, `isDirty` for the guard), the elm-test file `tests/FormTest.elm` (`Check.roundTrip`, `failingWhenHidden`, the rules) and the browser cases C5, C6, C7, C13 in `scripts/browser-office.test.mjs`. Routes in `tests/RouteTest.elm`, the decoder and error mapping in `tests/ApiTest.elm`. A list (copy these): `src/Page/Students.elm` with the filters in `src/Page/StudentFilters.elm` (address, saved views as a `Rule`, `tests/FiltersTest.elm`), `Api.listUrl`, `Api.exportUrl` and `Page.ListViews` (the views of a person), bulk actions with `Table.selectable` and `ConfirmDialog` (its overlay is given to the shell by `Page.Students.overlays`), and the browser cases C4, C12, C15 (CSV), bulk and saved views in `scripts/browser.test.mjs`. The detail page with tabs: `src/Page/Student.elm` (Overview, History). A drawer edit (copy these): the declaration `src/Page/GuardianSpec.elm`, the page `src/Page/Guardian.elm` (the page opens the `Drawer` with `Drawer.open` from the Edit button, refills one `Form.State` from the loaded record each time, saves with one keyed PUT carrying the version, closes the drawer and announces on success; a 409 reloads the record and shows the `ConflictResolver` inside the open drawer with the draft kept; the drawer is given to the shell by `Page.Guardian.overlays`, and `Ui.trailEntry` draws the History tab), the list `src/Page/Guardians.elm` and the browser case "guardian edit" in `scripts/browser-office.test.mjs`.

## Test

    npm run build        # elm make --optimize into public/main.js
    npm run build:server # go vet ./server and go build
    npm test             # go test ./server (the full seed included)
    npm run test:elm     # elm-test --offline: RouteTest, ApiTest, FormTest
    npm run test:browser # scripts/browser.test.mjs (C1, C2, C3, C8-C11) and scripts/browser-office.test.mjs (C5, C6, C7, C13, guardian edit), browser-enrolment, browser-timetable and browser-teaching (J1, J13); package.json lists every file, browser-persons (two people after each other on one page, and the bell) is the newest
    go test ./server -short -timeout 600s

The tests run on the small seed with the clock fixed at Monday 14 December 2026 10:20
(Europe/Oslo), period 3.

## Demo users (`--demo`)

Password `campus-<role>-<n>`, email `first.last@solbakken.example`:

| User | Role | Why |
|---|---|---|
| Astrid Lund | administrator | everything |
| Marte Nygård | registrar | students, enrolment, timetable, approvals |
| Ingrid Solberg | teacher | homeroom teacher of 10B, five sections, one co-taught |
| Jonas Berg | teacher | co-teacher of Science 9-2 |
| Kari Haugen | guardian | Emma (10A) and Magnus (12A) |
| Omar Farah | guardian | Yusuf (11B, `S-20006`) |
| Henrik Dahl | bursar | invoices, payments, the price list |
| Signe Vik | teacher, deactivated | cannot sign in |

## Seed

Deterministic, relative to the clock's date, and only on an empty database.

- Small (tests): 48 students in Years 9-12, 2 groups a year, 12 teachers, 4 office staff,
  7 periods, three terms (closed, grading, open), no table over 600 rows.
- Full (default): 1 080 active students in Years 8-13 (six groups of 30), 180 graduated,
  25 withdrawn, 56 teachers, 14 office staff, 84 courses, sections for every term, 6 000
  audit rows.

Edge cases: `S-20001` has a 120-character name; `S-20002` Bjørn Ærøy-Sæther; `S-20003` Aoife
O'Connor; `S-20004` has every optional field empty and no guardian; `S-20005` has a note that
starts with `=SUM(`; a student on leave; the deactivated teacher Signe Vik.

## API shape

JSON under `/api`; errors `{code, message, fields, current?}` in English or Norwegian, and so are the stored
sentences of the audit trail (`server/sentences.go` says them in the language of the reader, days and amounts in its format; the bell's are
made in the client from the parts klar-go keeps: `Bell.wording`);
writes need `Idempotency-Key`; preferences, saved views and the inbox are klar-go's routes; lists answer `{items, total, page, pageSize}`. The routes are
in `SPEC.md` and `server/routes.go`.

## A tour in five minutes

    node scripts/run.mjs --seed-size small --clock 2026-12-14T10:20:00+01:00 --db data/tour.sqlite

The same journey is `scripts/browser-tour.test.mjs` (T1). It is a Monday in period 3.

1. Sign in as the teacher Ingrid Solberg. "My day" says that the register of Mathematics 10-2 is not taken. Open it.
2. Everyone is present, one student is excused by a guardian's notice. The focus is on the status of the first row: type
   `A`, Enter, ArrowDown, `L`, Tab, `10`, Enter, Ctrl+S.
3. Press `g` then `b`, open Mathematics 10-2, and paste a column of scores into "Test 4". The status line counts the
   unsaved cells and shows the class average after the save. Ctrl+S.
4. Tab "Final grades": every student has a suggested mark. Submit to the office.
5. Sign in as the registrar Marte Nygård, "Grade approvals": the distribution beside last term's. Approve; the next
   section is selected.
6. Ctrl+K, "timetable", Enter. Open a lesson, "Move", choose a taken room: the page says who is there and offers
   free slots.
7. Sections, Term 2 2026/27, Chemistry 11-1: full, three waiting. Drop one student: the dialog says who is next.
8. Sign in as the guardian Kari Haugen: two children, a report card to print, "Report absence" for tomorrow.
   `/students` says "No access". Settings: Norwegian and dark.

With the extensions:

9. As Marte write a message to group 10A and send it; Kari has it under Messages.
10. "Admissions": move a card to another stage; "Import", choose `public/sample-applicants.csv`, correct the two marked
    cells, "Check again", import.
11. "Cover": a teacher away today, her lessons, and who is free.
12. As the bursar Henrik Dahl: "Billing run" for Term 2, then a payment, a credit note and a reminder on an overdue
    invoice, and the fee report.

## Speed (COMMON 2.6)

`node scripts/perf.mjs` at the full seed, median of seven requests, 24 December 2026, on a machine that other work kept
about 90 % busy (so an idle one does better):

| What | Budget | Measured |
|---|---|---|
| Server start on an existing database | 2 s | 229 ms |
| Lists, page 1, default sort (14 lists) | 100 ms | at most 61 ms |
| Lists, last page, and with `q` | 250 ms | at most 99 ms |
| Attendance report, eight weeks | 300 ms | 206 ms |
| Clash report | 300 ms | 70 ms |
| Grade approvals (every submitted section with its marks) | 300 ms | 544 ms, **over** |
| Absence log over three months, page 1 (the default is two weeks) | 300 ms | 18 ms (25 Dec, a quieter machine, with `List.Joins`) |
| Sign in pressed to the start page drawn | 1.5 s | 502 ms |
| Navigation to a list with its rows drawn | 500 ms | 231 ms |
| Requests for four letters typed in a search | 1 | 1 |

The full seed takes 23-28 s on that machine (budget 15 s on an idle one) and the database is 65 MB.
`TestListBudgets` (500 ms per request) and `TestDefaultListsUseIndexes` pass at the full seed; with `-short` or
`-perf-small` they run on the small seed.

## Against the bar (section 11 of the plan, with all extensions; 24 December 2026)

| Item | Bar | Now |
|---|---|---|
| Routed screens | 39 + settings, search, not found, no access | all of them, see section "Screens" of SPEC.md |
| Application code | Elm 21 000+, Go 13 000+, Go tests 5 500+ | Elm 54316 with tests, Go 20383, Go tests 8587 |
| Roles / permissions / demo users | 5 / 40 / 8 | 5 / 40 / 8 |
| Go tests | 145+ functions | 274; coverage is not measured; `-short` takes 70-200 s, by how busy the machine is, **over** the 20 s of the plan: each test seeds its own database |
| elm-test | 34+ | 205 |
| Browser | 41 cases, a file under 600 lines and 4 minutes | 157 cases in 21 files, the longest 591 lines; all files together take more than the 6 minutes of the plan |
| Speed | COMMON 2.6 | the table above: one row over |
| Lint and format | clean | klar-lint, elm-format, gofmt and check-text clean |
| Sizes | Elm module 800 lines, Go file 600, `main.js` 3.5 MB | 799 (`Page/Timetable.elm`), 536; `main.js` is 7.8 MB, **over**: `elm make --optimize` without a minifier, which the repository does not have |
| Rules proven by a test | every invariant has a named Go test | yes; `TestNoUnbuiltExtension` checks that every permission guards something and every role has a user |

Open: the seed's time, the approvals page and the size of `main.js`, as above. Nothing of the plan's slice board is unbuilt.
