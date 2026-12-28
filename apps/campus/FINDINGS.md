# Campus: findings

## S1 (server only, runs B6 to B8)

- No Klar friction: S1 has no Elm client, so no Klar module was used yet.
- The B7 "hang" of `go test ./server -short` was not a hang: under the load of that run the
  first compile of the test binary (SQLite included) took more than three minutes with no
  output. Built alone, the whole `-short` suite runs in about 20 s. Lesson for later runs:
  when a Go test seems stuck, `go test -c` first, then run the binary with `-test.run`.
- The full seed failed with `UNIQUE constraint failed: rooms.code`: the extra classrooms
  (`C2nn`) and the art and music rooms (`C11n`) reused home-room codes of years 12 and 13,
  which only exist at six groups per year. Extra classrooms now take the free numbers of
  floor C2; art and music rooms are `C12n` and `C13n`. The small seed is unchanged.
- The full seed then failed with `UNIQUE constraint failed: students.number`: the seat key
  of the named students was `year*100 + group*10 + place`, which repeats once a group has
  more than 10 places, so a numbered edge case was added twice. The key is now
  `specialKey(year, group, place)`. `TestFullSeed` counted only `active` students
  (1 079 with the one on leave); it now counts active and on leave (1 080).
- Go 1.22+ query parsing drops a parameter that contains a raw `;`, so
  `sort=id;DROP TABLE users` reaches the handler as no sort at all (200). The injection
  test now sends the semicolon encoded (`%3B`), which does reach the sort check (422).

## S2 (client shell, run B8)

- Back after sign-out showed the old page: Chromium restores the previous document from the
  back/forward cache with its data, and `Cache-Control: no-cache` on `index.html` does not stop
  that. The server now sends `no-store` on HTML documents (scripts and styles stay `no-cache`):
  a small deviation from COMMON 1.16, kept because browser case C2 needs it. Not a Klar issue.
- A write needs a JSON body and a JSON `Content-Type` (415 otherwise). `Http.emptyBody` on the
  sign-out `DELETE` therefore failed on the server while the client already showed sign-in, so the
  session stayed alive; found because C3 started signed in as the wrong person. `Main` now sends
  `{}`. A helper in `Api.request` that always sends a JSON body for a non-GET would remove the trap
  for every page (not done: Campus has two writes so far).
- `ServerList` with the page's own filters kept in the address (ledger's pattern, copied): the
  filters are `SegmentedControl`s and one `Select` outside the table; `Select.setValue` must be
  called when the address changes, and the group options arrive after the list. Answered in part (25 Dec): the filters are
  page parameters of the list (`ServerList.setParamNames`, `Page.ListKit.enter`), so the loop guard, the second request path and
  the address writing of our own are gone. What a page still writes: reading its record from the address, and its controls.
- No Klar component was missing for S2. `Stat.remote` with its own retry, `StatusPage`, `CardList`
  and `Popover` did what their docs say.

## S3 (student form), 14 Dec

- Closed: the save status region is now `<form id>--status`, so the field is declared as "status" again.
- Closed: the invisible submit button of the form is named, and the library's `checkPage` skips `aria-hidden` as ours does.
- Closed: a save with the focus in a field could send a message of the form to the table of the next page (`TypeError ...
  reading '$'`). `AppShell.pageKey` (`View.pageKey`, one key per address) replaces the page instead of patching it, so the detour
  of the focus through the shell and the message `Navigate` are gone. Two addresses that are one page (board and ranking, notices
  and the new notice) share a key. The browser case "Enter in the last field saves" holds it.
- Choosing a version in `ConflictResolver` lists every compared field, also those no one changed;
  "Use all theirs" and "Apply resolved values" are the buttons the browser case uses. Guardian rows
  are one compared field of our own ("Guardians": a line per guardian with relation and flags);
  the component has no merge of repeating rows, so choosing theirs refills the rows from theirs.
- `Form.Check.roundTrip` needs a `fill : values -> State -> State`; the student form's `fill` takes
  `Values`, so a loaded record goes through `fromStudent` (dates that do not read give `Nothing`).
- A `Select` with `serverSearch` inside a `rows` group: one search result list is shared by all
  rows (the last answer wins). Enough for the guardian picker; a per-row list would need the rows'
  handles in the model.
- The browser here is Norwegian (`navigator.language`): `browser-office` sets the locale override
  to en-US in `before`, so its cases do not depend on the machine's language.

- Fixed (B13): the side menu did ask the `LeaveGuard` all along; our own `GuardMsg` handler cleared the
  dirty mark after every guard message, and a click sends the guard a focus message (`Seen`) before the
  link request. The mark is now cleared only when the dialog gives a decision ("Leave"). The docs say the
  same ("call `setDirty` only in the branches of the messages that edit a form"); worth a lint hint.

- Browser file flake (B14, app test, not the library): the main file failed C12, bulk and saved view in English
  expectations after C9 once in two runs. Cause: a person with no stored preferences takes the browser's
  (`startSession` falls back to the settings in localStorage, by design), and `freshSignIn` cleared localStorage while
  the previous case's session was still alive in the page; the page's answer to its session check then wrote its
  preferences back into the storage after the clear. Fix in `scripts/browser.test.mjs`: sign out and load the sign-in
  page before the storage is cleared, and C9 waits until the server holds English again before it ends (a navigation
  would cancel the save). Two whole-file runs in a row 22/22.
  That was not the whole cause (it came back, B14 L15). Instrumented runs (an XHR/localStorage logger in the page,
  astrid's server preferences and the storage before and after every case) showed no PUT, no storage write and
  `preferences: null` for astrid, yet a fresh page booted with empty storage in Norwegian, once already in C3 before
  C9 ran. A probe of the bare browser found it: Edge in a fresh profile on this machine (Windows region Norway)
  rewrites its language list about 7 s after start, `navigator.language` "en-GB" becomes "nb" in 2 of 3 starts, and
  the app rightly follows the browser's language for a person with no preferences. When that moment lands depends on
  the load, hence the flake. Fix: `englishBrowser` in `scripts/server.mjs` pins the accept-language to en-GB
  (`Network.setUserAgentOverride`) in `before` (the office file already pinned en-US). App unchanged. The shared
  `scripts/lib/browser.mjs` could start the browser with `--lang` and `--accept-lang` for every app.

- Palette remote section (S5): the items of a `CommandPalette.remote` section arrive after the palette's own text
  settles; a test that presses Enter at once selects nothing. The case waits for the hit's text and presses
  ArrowDown first (the first remote hit is not highlighted when it arrives). A highlight on the first item of a remote
  section would match what the local sections do.
- Form rows (S5): a new row of `Form.addRow` has no defaults, so a prerequisite row starts with an empty minimum mark
  and the first save says "Required" on it. A way to give a new row its values (`Form.addRowWith`?) would remove the click.
- `Form.select` with `Select.serverSearch` needs the application to run the search itself (`Form.query` before and after
  each update, as in the student form); the same twenty lines were written again for the course rows.

- Conflict resolver on forms with a list or a lookup (B15, S5): `Conflict.field` compares plain strings, so every non-text
  field (a department, a kind, a yes/no switch) is shown by its label and mapped back in `merge` by comparing the label;
  a list of rows (the prerequisites, the guardians) is one field whose value is a summary line per row, and "theirs" rebuilds
  the rows with `Form.fillRows`. Works, but each form writes about 150 lines of `compared` / `merge` / `conflictFields`.
  A resolver that took typed values with a label function per field (or derived the fields from the `Form.Form` spec itself)
  would remove them. No `-- KLAR GAP` marker: nothing is worked around, it is only long.
- `LeaveGuard` with two forms (B15): the guard is keyed by a string per form (`"student-form"`, `"course-form"`) and
  `cleanGuard` in `Main` clears all of them on a decision, on a new route and on sign-out; a form that is forgotten there
  would ask again after the person chose Leave.

- `Tabs.withCount` (B16, S6): the count is part of the tab's text, so the tab's accessible text reads "Waiting list3" and
  a test that finds the tab by its label must add the count. Not a gap in behaviour; a note for test writers. No marker.
- `StateMachine` (B16, S6): the event name is both the button's text and the key `onTransition` sends, so a localised
  button means matching the localised text back to a target state (`targetOf locale current event` in `Page.Section`).
  Closed: `label` is apart from `event`; the event is now the status it leads to and `targetOf` is gone.
- `Select` option labels are matched whole by the browser helper: a term shown as "Term 2 2026/27 (open for enrolment)"
  is chosen by that whole text in `browser-office`.

- `Calendar.visibleRange` (B18, S8): a month calendar shows up to six weeks (42 days), so the marks of its days cannot be
  fetched with the 31-day range the timetable route allows; `/api/calendar` takes 62. Not a library gap, a note for routes
  that feed a `Calendar`.
- `TimeGrid` now line (B18, S8): the browser case reads it as a line of the grid's text ("10:20"); the doc names no stable
  id or label for the now line, so the assertion is on text. No marker.
- `TimeGrid.resources` draws every resource given (no paging of its own), so the rooms of a building are paged by the
  application, ten at a time (`Page.Timetable.shownRooms`). Not a gap yet; a long list of resources would want it.


- Window width (B19, S9): Klar has no way to ask for the viewport (no breakpoint or media-query attribute on `Layout` or
  `TimeGrid`), so the 390 px layout of the timetable needs the application's own `Browser.Events.onResize` and a `narrow`
  flag in `Context` (`Main`, `Context.withNarrow`). A "show only below N px" attribute on `Layout` would remove it.
  No `-- KLAR GAP` marker: a plain workaround.
- `TimeGrid` without `resources` still takes `TimeGrid.resource` on events and ignores it, which is what the week view
  relies on (the room is put in the `detail` instead). Fine, but the doc does not say it.

- Problem body (B20, S10): the 409 `clash` of a save carries `clashes` and `suggestions` in the body's `current`.
  `Remote.withBody` and `Remote.extension` (answered request 4ffba0c9) read it: `Klar.Api` keeps the body in the problem and
  `Page.TimetableChange.clashOf` reads `current`. The earlier workaround is gone; no `-- KLAR GAP` marker is left for it.
  Tested in `tests/ApiTest.elm`.
- Browser case waits (B20, S10): the week grid case waits for the new room code on the event, which the page did not show before
  the save (checked first), not for words already on screen.

- Gestures (B20, S11): `TimeGrid.change` is read in `Page.Timetable` (day) and `WeekPlan` (week, through `Outcome.changed`); the draft is
  `Timetable.pendingEvent`, which replaces the lesson's own event until the dialog is answered. Cancel puts the draft away (a refusal stays in the dialog), which
  springs the event back, and `TimeGrid.focusEvent` returns the focus; the browser case reads the focus after a refused and after a saved move.
  Space is not in the browser helper's key table, so `browser-timetable` sends it with `Input.dispatchKeyEvent` (key " ", code "Space").
- `Modal` + `Radio`: `Radio` options are indexed by position in the DOM (`input[name=gesture-scope]`, value "0", "1"), not by their value,
  so the case clicks the second input for "Every week from". A `Radio` option has no id of its own. No marker.
- `Select.serverSearch` in a `Modal` ("Add a lesson"): the list is empty until a text is typed, so the case types the section's name first.
- A click on an empty slot is a `Change` with no event; the keyboard way (Enter, Enter on a slot) is what the browser case uses, no pointer drag.
- Series change rule decisions the plan left open: a date on which the old meeting has a kept lesson (moved, cancelled, substituted or with a
  register) gets no new lesson, so the kept lesson stands for that date; `effectiveFrom` must be after the meeting's start (422), so the first
  lesson of a term cannot be changed "from" its own date; soft clashes of a series need `timetable.override` and one reason for all dates.
- Doubles: a length of 2 is only allowed on P1+P2, P3+P4 and P5+P6 (`allowedPeriod`), in the lesson PATCH, in meetings, in added lessons and in
  the suggestions. `DELETE /api/meetings/{id}?from=&version=` is built and has no button (nothing in S11 asks for one).

- Register on `DataGrid` (B20, S12): worked as 5.1 says, no fallback. The status cell is the second cell of a row and the pinned name cell takes the first focus, so a person presses ArrowRight (or clicks the Status cell) before typing `A`; the page does not move the focus there because the grid had no such command. Closed: `Grid.focusCell` puts the focus on the Status of the first student when the register opens, so the first key is a code.
- A key sent through the DevTools protocol must carry `text` to start an edit in the grid (the browser helper's `key()` does not); `browser-teaching` has its own `typeKey`.
- A synthetic `element.click()` on a grid cell did not give it the focus; a real mouse press at the cell's centre did.
- `Table.Column row msg` (not `Column id row`): the module doc's signature list does not make the order obvious; an annotation with the arguments swapped compiles only after a round trip.
- The `absence_notices` table is created by the S12 migration because a register defaults covered students to excused; S13 builds the routes. Fixture F6's notice and F7's planted absences (Yusuf: 2 in Physics 11-1, 1 in English 11-2, over the shown share only by the numbers the 10-day window gives) are seeded here; the exact 12.5 % and 8 % need the full window and are left to S13/S14, which read the shares.

## F7 and the physics section (S12, B21)

The plan puts Yusuf Farah (11B) in Physics 11-1, but the core enrolment by group gives 11B Physics 11-2 (11-1 belongs to 11A, Ingrid's). The seed plants the F7 shares on whichever Physics 11 and English 11 section he is in: 12.5 % and 8 % of the lessons, rounded to whole lessons (exact when the count divides by 8 and 25); at the small seed Physics gets at least one absence (over 10 %) and English none (under). `TestYusufShares` checks it. Moving him to Physics 11-1 needs a block check in `seed_enrolment.go`; left to the orchestrator.

## S13 notes (B21, L12)

- "Chronic absence" has two rules. The plan's rule (10 % or more of at least 20 marks absent or excused over 30 days) does not list Yusuf Farah: F7 plants his absence in two courses only, so overall he is near 3 %. The students filter therefore also counts a Year 11-13 student with undocumented absence over the school's limit in one course of the term (`server/chronic.go`). Both are in one SQL condition; the follow-up queue of S26 may split them.
- The attendance column of the students list is the share of marks that were neither absent nor excused over the last 30 days, read from `student_days` (kept equal to the marks by every write). The per-course share on the student tab is absent marks over marks of that student and section, read from `attendance_marks`.
- A server search for a student matches `sort_name` ("haugen emma") and the number, so the words "Emma Haugen" find nothing; the notice drawer's student box needs "Haugen" or "Emma". A multi-word match would be one more `Search` column in `studentsSpec`.
- `Page.Notices` writes the list query to the address only after the person changes it, not when the page opens, because the page is rebuilt on every address change (Main.elm has 7 lines to spare; a `kept` model would take 15). Back inside the list therefore restarts it.

## S14 notes (B22)

- `Main.elm` passed 800 lines with S14; `enter`, `apply`, `signedOut`, `cleanGuard` and `nextKey` now live in `src/Enter.elm` (no behaviour change). `Page/AbsenceLog.elm` was 851 lines with the section filter: columns, status words, the reason field and the confirmation moved to `Page.AbsenceLogColumns` and `Page.AbsenceLogParts` (both take their messages as arguments). The page list in `Enter.enter` is still one long `case`; each new screen adds 5 to 15 lines there.
- The section filter is a `Select.serverSearch` over `GET /api/sections?q=`; with `section=7` in the address the select shows nothing but an id until `GET /api/sections/7` answers, so the page looks the name up (`Select.setOption`). A select that could be given a value and a label for it at once from the address would remove that request; no library request, the fallback is two small functions.
- A saved view does not hold the section (sections belong to one term; the saved rule would go stale), and the confirmation of a bulk action names the section by its looked-up name.
- `browser-office` failed once, in `Search: sol finds staff`, during a run with other lanes on the machine, and passed alone: load, not the change.

## S15 notes (B22)

- Migration 7 adds `grade_scales`, `grade_bands`, `grade_categories`, `assessments` and `scores`; `school_settings.grade_scale_id` points at the seeded 1-6 scale. The arithmetic is `server/grading.go` and `src/Grading.elm` with the same 14 fixtures in `grading_test.go` and `tests/GradingTest.elm`.
- The seed fills Term 1 (the term in grading): eight sections at the small seed (Ingrid's, English 9-2, Yusuf Farah's), all at the full seed. F8 and F9 are planted after the fill, F9 by an UPDATE of the three named sections.
- The setup PUT names an assessment's category by the position of the category row. Moving or removing a category row in the form changes the positions, so a person who reorders categories must check the assessments' category selects; a stable key per row would need a hidden id the form cannot give a new row. Categories have no move buttons for this reason.
- The row ids and versions travel as unrendered number fields of the rows (`Spec.number` with no control), because a row's handle is the only thing that moves with it.
- Deviation: removing an assessment with scores is answered 409 `hasScores`; the page shows an alert and a button that saves again with `confirmDelete`, not `ConfirmDialog.typeToConfirm`.
- `Page.Student` was at 800 lines; split in S16 (`Page.StudentParts` holds the identity rows, the address and the dash; 771 lines now).

## S16 notes (B23)

- `PUT /api/sections/{id}/scores` reads `pointsX10` as a float so that a typed 52.5 is a field problem (`cells.0.pointsX10`, 422), not unreadable JSON (400). An empty cell that never existed is not written.
- The grid's columns follow the category filter, and `Grid.changes` knows only the columns in the attributes: a typed cell of a column that left the grid would be forgotten. The page therefore disables the category control while cells are unsaved ("Save first to change category").
- Average, Mark and Flags are `Grid.computed` columns: they read the row with the typed values written in, so Average and Mark follow the typing (the plan said they show the saved row until the save; the figure is `Grading`'s, the same as the server's, and the browser case compares them to the API after a save).
- A 409 `conflict` keeps the typed text, reloads the saved figures (new versions) and shows "Changed on the server" with "Discard my changes"; pressing Save again keeps the person's values. The per-cell resolver is S17.
- Scoring.elm holds the preview arithmetic that is not in Grading (class average, flags text, the one-decimal rule); ScoringTest has 10 cases.

## S17 notes (B23)

- Yusuf Farah is in Physics 11-2 in the seed (his group 11B), not in Physics 11-1 as the plan's wording has it. The Go and browser tests find his Physics section through his enrolment. His suggestion there is IV (12.5 % absent of the lessons with a mark, limit 10 %, year 11).
- `courseAbsence(db, student, section, today)` counts the lessons of the section with a taken register up to today that hold a mark for the student; the share is absent over those marks, as the student's Attendance tab does. The older struct of that name in `studentattendance.go` is now `courseAbsenceRow`.
- Pending edits of the panel (flag, comment) are merged with the grid's typed cells by (student, assessment); one unsaved count, one PUT. A flag of missing or excused clears the typed points of that cell (the server refuses points with those flags).
- Cell conflict: on a 409 the page keeps the loaded rows as the base, shows one ConflictResolver field per conflicting cell (yours, theirs, base as text such as "15, late"), and Apply keeps the chosen cells, writes the server's points into the grid for "theirs", and saves again at once with the new versions.
- Final grades: a row without a stored mark starts with the suggestion and the page is dirty (the grid cannot be written to, as the plan says). Submit saves first when something is unsaved. The `StateMachine` is read-only on this page (approve and return are S18).
- The leave guard counts the Final grades tab only after it has been opened, so the default marks alone do not warn.
- The plan's "J4 and J10 first part" live in `browser-grades.test.mjs`, with their own server: the absence-log case of `browser-teaching` excuses Yusuf's absences and would change his suggestion.

## S18 notes (B23)

- Close writes the lines from `enrollments` with a mark of '' when a section was approved without a stored mark (the seed's submitted section English 9-2 has none); a real submit refuses that, so only seeded data can do it.
- Last term's distribution counts `final_mark` of the same course in the term before; the seed stores no final marks in closed terms yet, so the chart shows zeros there until S19's seed.
- The queue's own "next item" key behaviour is not used: after Approve or Return the page calls `WorkQueue.setSelected` with the section that followed it.
- Next on step 1 of the wizard is a disabled button (and ignored in `update`) while a blocker exists; the blockers are links to the gradebooks.
- `GET /api/gradebooks` allows `pageSize` 100 at most; a browser case that needs all sections of the small seed pages through it.

## S19 notes (B23)

- `writeReportCards` is the one place that makes cards; the seed calls it for every closed term inside the seed transaction (it takes `DB`, which a `*sql.Tx` satisfies). The seed first gives a completed enrolment without a mark the mark 3 so no line is empty.
- A card that closes with an empty mark (English 9-2 approved with no stored marks, S18) shows an empty mark on screen and in print; only seeded data can do this.
- The report cards table is grouped by year level with `Table.groupBy` on a visible "Year" column; one row per group, not per student (the cards of a group are a list under it).
- The print route is drawn by `View.viewPrint` instead of the frame; the light theme comes from `Settings.withMode Theme.Light` for that route only. The print table is plain `Html.table` with inline styles (COMMON 1.19 allows plain Html; `print.css` has no Klar class names).
- The plan puts J10 in `browser-teaching`; it lives in `browser-grades` (own server, S17 note), so the third part is there too.

## S20 notes (B25)

- The portal reuses `WeekPlan` (query `portal=<id>` asks the portal route) and `Page.StudentAttendance` (`initAt` with the portal base path) instead of copies.
- `Settings.preferencesDecoder` accepts a JSON null (no stored preferences) as the settings it is given, so the guardian's language is applied only when `preferences` is null (`Clock.startSettings`).
- Kari Haugen's `guardians.language` is `en` and Omar Farah's `nb` (seed), so the earlier browser cases that read English for Kari are unchanged.
- The print route stays one page for staff and guardians; it asks the portal route when the session has `portal.read`.

## S21 notes (B25)

- Main.elm is at 596 of 600 lines: the bell lives in `Chrome` (new `Bell.elm`), the change poll reaches the start page through one `Chrome.Changed` command. A second page that refreshes on change needs Main to be split first.
- The flaky browser-teaching case (the rate tile asserted `%` before the tile had its final text) now waits for the `%`.
- The browser case C16 starts its own server with `--simulate` because the shared server runs a stopped clock and other cases rely on untaken registers.
- B26 S21 finish: `Bell.update` returns an `Out` (`Moved`, `Open route`, `Ended`), so a notification opens its page (and marks itself read). The Live mark is a pressed toggle `#live-toggle` beside the bell; paused means no polling subscription. My day cards live in `Page.StartDay`, which took them out of `Start`. Tiles open lists with the filter that makes the count equal: students `?status=active`, unexplained `?status=absent&noNotice=true&from=today&to=today`. The ticker has `step` (register 88 %, waiting place 6 %, cover 6 %); the waiting step drops the newest enrolled non-guardian-child student of a non-fixture section and promotes, the cover step gives Jonas Berg (at most three times) a later lesson of another teacher. `Clock.startSettings` applies the school's language first and then the stored preferences (the decoder accepts null).
- B26 S22: `Page.Admin` is one page of the application (one `Page` constructor, one Main branch) that hosts Users, Roles, Audit and School, because Main has 592 of 600 lines. Users edit in a Drawer, not a Modal (the pattern of Staff). School settings are plain text inputs with one save; the terms save their dates one by one. A 422 marks its field and opens the section (`Page.School.placeOf`).

- B26 S22 (L21): the audit filters are a `ServerList.viewFilterBar` whose rule is turned into the address parameters (`entity`, `action`, `user`, `from`, `to`) in `Page.Audit.paramsOf` and back by `ruleOf`; the fields are choice fields with `withOperators [ Is ]` and two date fields with `GreaterOrEqual` / `LessOrEqual`. The user choices come from `GET /api/users?pageSize=100`. The term status is a `StateMachine` (planned, open, grading, closed); `closed` is reached on the Close term screen, so that button navigates. Strings of the four screens are in `Copy.Admin` and `Copy.School`. Not built: deactivating a user with a `ConfirmDialog` (the drawer has an Active switch and a Save); the Users form is a `Drawer`, not a `Modal`.

## S25 notes (B27, messages to guardians)

- Main.elm stays at 596 of 600 lines: the four message screens are one page, `Page.Messages` (list, composer, sent message, inbox), the same way `Page.Portal` and `Page.Admin` do it. `Page.Student` is at 792 of 800 lines after the Messages tab; the next tab there needs a split first.
- `messages_test.go` already existed (S23: the server's Norwegian sentences), so S25's tests are in `messages_school_test.go`.
- The plan composes to "group 10B" in J15; the browser case writes to 10A because Kari Haugen (the demo guardian) has Emma in 10A.
- `TreeSelect.multiple` collapses a fully checked branch to its parent id (`year:10`, `school`); the composer maps the teacher's two branches (`homeroom`, `sections`) back to their leaves and sends only `school`, `year`, `group`, `section` and `student` nodes. Labels of an audience are written by the server in the sender's language when the draft is saved.
- Not built: `LeaveGuard` on the composer (a draft is saved with Save draft; Main has no room for another dirty flag), "Send warning to guardians" (S26), a message from "all matching" students (only the selected rows), a Messages tab with the guardians' read time. Closed: dates and times of messages are the school's (they were UTC).

## S28, S29 notes (admissions)

- Both slices share migration 13 and were built together. `students.status` has a CHECK, so `admitted` is added by rewriting the table's text through `PRAGMA writable_schema`; the same way works for `users.role` when S30 adds the bursar.
- The plan let the server answer an illegal move. `Kanban.validateMove` is newer than the plan and its documentation says to refuse what is always illegal on the board, with the reason; the server's 409 stays and is tested in Go.
- A move that needs fields is not applied: `AdmissionsBoard.needsMore` opens the drawer with the target. The first field of the stage gets the focus when the application has loaded (`Klar.focus`), because `Drawer.setInitialFocus` runs while the body is still a skeleton.
- The board, the ranking and their addresses are one page (`Enter.admissions` keeps the model), so the switch reads nothing again. Every read and write of the board has a round number; an older answer is dropped.
- In a browser test a card's move button is pressed by the keyboard: a toast can lie over the last card of a column for a few seconds.
- Documents are dates of receipt only; there is no upload.

## S32 notes (term calendar)

- "Sets exactly those lessons back to `scheduled`" (plan 3.2) would lose a substitute's lesson, so the status before is kept in a column and restored.
- The preview is asked only when the event is or was a no-school day. With registers in the way the save goes on without a question, and the server's 409 with the count stands in the form.
- Closed: `Format.monthYear` writes "December 2026"; `monthName` is gone.
- `Calendar.setMonths 3` lies side by side and takes the width of the page: a fixed `Layout.width 260` stacks the months, and a phone leaves them out.
- The no-school days of the seed have no lessons (they were skipped when lessons were made), so unmarking Christmas restores nothing.

## S34 notes (reissue, transcript, undo)

- SQLite cannot drop a UNIQUE constraint, so migration 15 rebuilds `report_cards` and its lines. During a reissue the old card points at itself for a moment, because the partial unique index is checked per statement.
- One line is corrected at a time; the server takes several.
- A toast with an action disappears after its duration, so the undo of a bulk change is also on its audit entry. The toast stays 20 seconds and F8 moves the focus to it.
- A write without fields still needs a JSON body (`{}`): without one the server answers "Send application/json.".
- A guardian gets no notice that a card was corrected; the card in the portal carries "Corrected on".
- The audit log was oldest first although the page says "newest first": `klar.List{Sort: "-at"}` is not a key of `Sorts`, and klar-go falls back to `Key` without a word. The direction is `Desc: true`. `TestAuditIsNewestFirst` holds it.
- J13 of `browser-teaching` was red after the timetable seed gave Jonas Berg classes in the periods of Ingrid's open lessons; the case now cancels his class first when nothing is free.

## S30 notes (invoices and payments)

- The sums of a list come from the server with each page (`totals` beside the rows), so `Page.Invoices` has its own `follow`: `Api.Json.answer` is paired with a second decoder. `Klar.ServerList` has no place for data that belongs to the whole match.
- "Overdue" is a quick filter in the address, not a stored saved view (the plan says saved view): one click for everybody, and the start tile links to it.
- The bursar gets no notice of a payment: the only people who record one are the bursar and the administrator. A notice goes to the bursars when somebody else recorded it.
- Closed: the toast "Draft saved" lay over the Save button of a form opened right after it (1024 x 768). It now stands above the row of buttons; Save was pressed with the mouse beside it. The browser case keeps Ctrl+S, the only test of that key on an invoice.
- Closed: `Stat.money` writes "NOK 56,800.00" as the tables do.
- Closed: the text of a `StateMachine` transition wraps in its card, so the invoice says "Part payment", "Full payment" and "Rest paid" again.
- The start page asked for the registers tile without the permission check; the bursar is the first staff role without `attendance.read` and got a 403.
- A fee's price is changed on a small page of its own (`/fees/items`), which the plan has as a route only.

## S31 notes (billing run, reminders, credit notes, fee report)

- The report needs `fees.read`, not the plan's `report.read`: the bursar has no `report.read`, which would also open the attendance and grades reports.
- The plan speaks of a credit on the statement when payments exceed what is open. The same plan limits a credit note to what is open, so that cannot happen.
- "The same run" of the sibling discount is literal: a child billed in a later run than its older sister pays full. Bill whole years together.
- A guardian gets no notification (they are for staff), only the message. The seed's Kari has the invoices of the children she pays for.
- Closed: `Layout.width` is a width in a stack too; the row around the term field is gone.
- Closed: a chart's axis thins long names under their own bars, so the months have their full names (`Format.monthYear`). Every second month is named at 1280 px and three of twelve at 390 px; the tooltip and the table have all.

## S33 notes (import of applicants)

- The grid holds every cell as text, also dates and year levels: a wrong value from the file has to stay visible, and a `date` column would show it empty. The server judges it.
- `Grid.rejected` fits the "check again" loop well: `revertAll`, new rows, `rejected`. It does not count against the page's own rule "changed since the check", which is `Grid.changes` not being empty.
- Closed: `Grid.width`. The line number stands first, 72 px, pinned with the first name; the grid lets go of pinned columns itself below 480 px.
- Found on the way: `cleanGuard` in Enter forgot three forms (invoice, gradebook, close term), so leaving one of them without saving could ask again on the next page. Fixed.

## S24 notes (hardening, speed, tour)

- The tour found what single cases had missed: after a save on the Scores tab the Final grades tab still held the old suggestions, so the marks it sent differed from the server's suggestion and were refused. One journey across pages is worth its time.
- klar-go: `List` counts and pages with the whole `From`. With inner joins that only fetch names, the count and every skipped row pay for them (absence log, last page: 1.2 s). Names as subqueries brought it under 0.2 s. Closed: `List.Joins` does the same with ordinary joins (`logJoins`).
- A self-join of 1 000 meetings on "same weekday, overlapping periods" took 1.5 s in SQLite and a few milliseconds in Go.
- modernc.org/sqlite spends as long on parsing a multi-row insert as on running it: compiled statements and a larger page cache halved the seed.

## The library after three rounds (25 Dec)

- No `KLAR GAP` marker is left in the app. The entries above say how each was closed.
- Found and fixed in the app on the way, all in Norwegian: the steps of "Close term" and the names of form rows ("Guardian 1",
  "Line 1", "Category 1", "Assessment 1", "Prerequisite 1") were English, the sections in the way of closing a term showed the
  server's words (`submitted`), and three "Could not save." had no Norwegian.
- Possible and not done, since nothing is worked around: `ConflictResolver.fieldWith` (typed conflict fields) in the four forms with a
  resolver, and `Spec.initial` for the minimum mark of a new prerequisite row.
- Still the app's own: the window width (`Browser.Events.onResize`, `Context.narrow`), since Klar has no "only below N px" for the
  timetable and the term calendar.

## After two testers drove every role (25 Dec)

- A register has a resolver of its own (`Page.RegisterConflict`): one `ConflictResolver` field per student the two versions disagree on.
  It was the last form with a 409 and no way on. "All present" follows `noticeId`, which the server now gives for a stored register too.
- Rights: marks in the enrolment list need the full view of the student; the filter `chronic` needs `attendance.read` (403 without it); the
  close-term wizard needs `reportcard.publish`; a print address that is refused shows "No access" as every other page.
- What a person is told must be what happened: "Remind teachers" gives the number for each reason, a teacher at the weekly maximum is
  disabled with the reason in both places that offer a cover, a refused assignment stands on its row, a toast is titled by what was saved.
- `Plural.count` is the one place for a number with its noun. `Query` keeps the open tab in the address (`?tab=`), so a reload keeps it.
- The excuse of an absence is "dokumentert fravær" in Norwegian everywhere; a score that is left out is "fritatt". They are two things.
- The day by room names a lesson by course code and section number (`MAT10-2`): a column is too narrow for the name, and the end of the
  name is what tells the sections apart. The full name is in the event's label and in the drawer.
- Search folds case and marks on both sides (`searchtext.go`): "odegard" finds Ødegård, and "Ødegård, Tobias" is read as the list shows it.

## After the recheck (25 Dec)

- A field the server leaves out (`omitempty`) must be optional in the decoder: one follow-up without a section took the whole queue down.
- A demo seed must hold what the rules demand. Approved and submitted sections had no stored final marks, the tab showed the
  suggestion in their place, and the report cards came out with a dash. The seed stores them now, approve and close refuse a section
  with a missing mark, and migration 18 sends such sections of an older demo database back to the teacher.
- A `WorkQueue` over a server list needs `totalCount` and `onLoadMore` from the first day: 25 of 427 looked like all of them.
- After a term is closed its enrolments are `completed`: registers, the portal and the timetable read `enrolled` and `completed`, so
  the last lessons of a term that is closed early still work.
- The browser cases are in `scripts/browser-recheck.test.mjs`, the server's in `server/recheck_test.go`.

## After the last tester (25 Dec, campus-f1-1 to f1-8)

- A step with no way back asks first, and the question has the numbers of the record. The server does what the question says in one
  write: a cancelled section left six students enrolled and its lessons in the timetable. "Terminal" on a `StateMachine` is no question.
- An answer belongs where the person looks. The refusal of a gesture stood above a grid that is taller than the window; it stands in
  the dialog now, and the dialog stays open. The answer of a series change still stands above the grid, so it also gives a toast.
- `TimeGrid` says "Moved to ..." when the event is dropped, before the application has asked or saved, and has no way to take it back. The
  page starts the grid's state over when a move ends (`TimetableDay.emptyGrid`, `WeekPlan.restart`): the public API has only `init` for it.
- `DataGrid.changes` leaves out a cell whose text cannot be saved. "Is something unsaved" must also ask `problems` or `canSave`: the scores,
  the final grades and the register all missed it, and leaving threw the text away.
- `Ui.Notice` is a success. What was not done is `Ui.Caution`, and a missing field is an error on the field with the focus in it.
- A seed for a term that has not started must not use the term's first day as "when it happened".
- The browser cases are in the timetable, enrolment, grades and teaching files; the server's in `server/section_status_test.go`.

## After the second fresh tester (25 Dec, campus-f2-1 to f2-6)

- A list in an answer is never nil in Go: `null` is not a list to the client, so a drop that was saved was told as a failure. `promote`
  and `suggest` give an empty list themselves now, and no caller has to remember it. The preview of a withdrawal had the same fault.
- What the server stores as a sentence (the audit trail and the notes of the enrolment events) is read by people of both
  languages. The bell has kept kinds and parts since 27 Dec. `server/sentences.go` has each sentence in both and says it in the reader's language when it is read, so older rows are right
  too, and the search of the audit log reads what the page shows. A new `Audit` needs its sentence there: `sentences_test.go` finds a
  missing one in the source, and `newApp` in the tests finds a changed text. What a person typed stays as it was typed.
  Days and amounts in it are in the reader's format since the third tester (below).
- The values in the drawer of an audit entry (`setGroup`, `active`, an id) are still the stored ones; the names of the fields are words.
  A day and an amount are written as the page writes them (`Ui.changed`).
- `TimeGrid`, `Kanban` and `Sortable` keep saying what a move did after the page has taken it back. The term calendar, the board of
  admissions and the waiting list start the component's state over then, as the timetable does; the board keeps its collapsed columns.
- A section has the same name every term, so a hit of the search has the term, and the term of today comes first. A list that stops at
  eight says so (`more` in the answer).
- The password of a new user is `Spec.requiredWhen`; an edit uses the same declaration without it.

## After the third fresh tester (25 Dec, campus-f3-1 to f3-4)

- A lookup that ends in `other -> other` shows the code of the server when a word is missing. `tests/AuditTest.elm` runs every action of
  the filter through the words, and `sentences_test.go` checks that every stored action is in the filter, so a new action fails a test.
- A sentence in `server/sentences.go` marks a day and an amount: `{day a}` and `{sum a}`. They are stored one way (2026-12-14, 1000.00 NOK)
  and said as `Klar.Format.date` and `Klar.Money.toString` write them (`dayText`, `sumText`). The tests fail on an audit row that still
  has the stored form in Norwegian. The same two functions write the refusals and the reminder to a guardian; a reminder that was sent
  before keeps its text. The search of the audit log reads the shown form in both languages.
- "It needs guardian.read" is wrong for somebody who has it. `forbidden` is for a permission the role lacks; `notYours` is for one record
  and says the real reason (guardian, student, gradebook, message, report card). The client shows only that answer
  (`NoAccess.recordOr`): no tabs, heading or buttons that have nothing to work on.
- A conflict shows a day in the reader's format, and `Ui.readDate` puts the chosen one back in the form.
- A tile's name is one line. `browser-fees.test.mjs` measures the tiles at three widths in Norwegian.
- `Klar.MoneyInput` and `Spec.money` write a limit as "28,400.00 NOK" in English, where `Money.toString` writes "NOK 28,400.00". Reported.

## After the closing test (26 Dec, campus-g1-1 to g1-7)

- "Some fields need attention" is only an answer where the fields are on the screen. `Api.reason` says the messages of the
  fields instead, so a dialog, a toast or an alert has the reason; `Api.reason` is never empty, also when the connection is lost. Use it
  wherever a refusal is shown as text.
- A record a page waits for is a `Remote`, not a `Maybe`: with `Nothing` drawn as loading, a failed read was a skeleton for ever (the edit forms
  of a student and a course).
- "Compare and choose" (`conflictOf`) is for a page with a `ConflictResolver`. Every other late write answers `changedFirst`: somebody was first,
  and the change was not saved. A new write chooses one of the two.
- A stored sentence has no code word in English either. An English text that changes moves the old one to `olderSentences`, so rows of an
  older database are read in the new words.
- What the server sends as a sentence uses `c.Say` and `c.day`; what it sends as a code (why a lesson of a series was kept) gets its word in the
  client. The conflict of a student showed the codes `active` and `mother`, the one of a guardian `nb`: words now.

## After the second closing test (26 Dec, campus-g2-1 to g2-3)

- A refused late save needs a way on. The answer has the record as it is (`current`): `Api.current` reads it, `Ui.loadAgain` is the notice with
  "Load again", and the list behind the dialog is read again. A new form without a `ConflictResolver` uses the two. The same fault was in the
  places of a year level, the reissue of a report card, a message draft, the roster, the removal of an event, a lesson changed by form or by a
  gesture, the final grades and the invoice page; the queues of follow-ups and approvals kept the row somebody else had taken.
- A list of choices is a `Remote` with `Select.onRetry`, never a `List` where a failed read is `[]`: that says "No options" or "Unknown value".
  "Try again" of a page reads its lists too; the retry of a list reads only the lists, so what is typed stays. `FilterBar` has no retry for the
  choices of a field: the audit log asks for its users again with the next page it reads.
- A line that appears when a field is left moves the buttons under it between press and release, and the click is lost. The preview of an absence
  notice did this to Save; it has its place from the start now.
- The notes the app writes on a student are stored sentences (`note` in `server/sentences.go`), said in the reader's language.
- Open: the setup of a gradebook is saved whole. An assessment without scores that somebody else added meanwhile is not in the save and is
  deleted without a refusal; only changed rows have a version to compare.
- The browser cases are in `scripts/browser-again.test.mjs`.

## The shared core of the server and the client (27 Dec)

The preferences, the saved views, the inbox, the `Idempotency-Key`s and the reading of answers moved to klar-go and `Klar.Api`. What the app
did wrong before, and does right now:

- **A corrected form was sent with the key of the lost answer.** When a write got no answer and the person changed the form before trying again,
  the old key went with the new body and the server refused it. A key belongs to a body and an address now.
- **Somebody else in the same tab got what the one before had open**: the saved views of the students (and a save wrote them over their own), and
  the draft of a student form after a session that ended. The views, the bell and the drafts start empty for another person, and what was asked
  for in another session is dropped (`Main.late`).
- **A late 401, or the late answer to a sign-out, ended the session of whoever had signed in since**, also the same person's next one.
- **A save of the views could be lost without a word**, and a list that a role may show only in part was saved without the hidden part.
  `Page.ListViews` keeps reads and saves apart, says when a save failed, and saves the hidden views with the rest.
- **The words of a notification were the server's**, in both languages. klar-go keeps the kind and the parts, and `Bell.wording` makes the
  sentence. A row from before migration 19 whose sentence the migration knew got its parts; one it did not know shows its old text.
- **The bell marked "all" without naming them**, also those that came after the list was drawn. It names the ids it shows. A notification can be
  dismissed now, one at a time. The list stands as it was until the server has answered.
- **The bell asked for its inbox every ten seconds.** The poll says how many are unread and which is the newest, and the inbox is read when that
  differs from what is shown.
- The audit log tells a changed preference in the words of the settings page, not in codes. The entries of saved views from before stand under
  "Saved views (older)".
- A bell that hears a 401 ends the session on the screen too; it was silent, and the page went on until the next press.
- A failed mark or dismissal was told by the inbox itself, as "Old data. Refresh failed". The list stays as it was, and an alert in the bell says
  that the notifications were not changed, or, without an answer, that it is not certain.
- **A save answered after its form was left** marked the next form of the same kind as saved and left it, so what was typed there was lost without a
  question. An answer to a page that was left is dropped now (`Types.isOfPageLeft`,
  `browser-persons.test.mjs`).
- **A sign-out that failed looked like one that was done**, while the session lived on. The page stays and says that the person is still signed in
  (`browser-persons.test.mjs`). A demo switch that fails is told too.
- **Somebody who never chose a language got that of the one before** at the same machine, and the look too. They get the browser's, a guardian
  the one in the school's records (`Clock.startSettings`, `SettingsTest`).
- **A press repeated after a lost answer was a second change or an error**: one more row in the log and a raised version for each student of a bulk
  change, and "There is no draft to publish" for report cards that were out. The handlers look first (`Ctx.asItIs`,
  `server/pressed_twice_test.go`). The reminder of an invoice is still refused the second time, with the day of the last one.
- **Grades, offers and withdrawals sent no version.** The same press after somebody had undone the first one could get the first answer again, and grades
  that were returned and submitted again could be approved unseen. The page sends the version it shows; the server compares it
  (`changedFirst`), and a caller that leaves it out is served as before.
- **Two parts of one page had the same seed.** The notes of a student and the student page both counted from the page's own seed, so the
  first note and the first withdrawal sent one key for two requests, and the second was refused. Each `Keys` of a page has a word of its own.
- **A refusal was told twice** in the gradebook and the final grades: `Api.reason` has the texts of the fields already.
- **A message whose send got no answer could not be pressed again.** The page saved the draft first, and a message that is sent cannot be
  saved. A draft that is as it was saved goes straight to the send, with the key it had. The send has the version of the draft now, so
  what somebody else wrote since is not sent.
- **A bulk excuse asked for again after its answer was lost and somebody undid it got the old answer, and nothing was done.** The question
  opens only when the server has counted something to change, so each opening is a new wish with new keys.
- The browser cases are in `scripts/browser-persons.test.mjs` and the last five of `scripts/browser-again.test.mjs`; the Elm tests are `BellTest`, `InboxTest` and `ListViewsTest`.
