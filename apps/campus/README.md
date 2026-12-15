# Campus

The school office system of the fictional Solbakken International School: students and
guardians, staff, courses, sections, and later the timetable, attendance, the gradebook,
report cards and a guardian portal. See `SPEC.md` for what is built and
`.autobuild/apps/campus.md` for the plan. All demo data is synthetic.

## Status

Slice S5 client (15 Dec): the catalogue is on screen. Courses (list, detail, form with prerequisite rows and the server's cycle message on its row), staff (list, detail, edit drawer), rooms (grouped table, add and edit drawer) and the Search page, plus the palette's server section over `/api/search` (type two characters in Ctrl+K). New shortcuts `g c`, `g r`, `g t`, `g q`. Left: the 409 merge on the three new forms, a create form for staff, a leave guard on the course form.

Slice S1 (server foundation) is built: clock (`--clock`), the school zone, migrations 1-2, sessions, audit, idempotency, optimistic concurrency, the 32 permissions with the record rules, the seed of people and the academic structure, and the S1 routes of plan 6.1.

Slice S2 (client shell) is built in its parts A and B and the teacher's sections of part C: sign-in with demo users, the side navigation by permission, the user menu, the school zone and clock, the start page with three tiles, the students list (year, group, status, search, the query in the address), the student page (Overview, guardians, medical marker), settings (language, mode, density, kept on the server and in localStorage), the guardian's portal home, Not found and No access, in English and Norwegian. The frame has the command palette (Ctrl+K), the shortcut sheet (`?`), the shortcuts `g h` (home), `g s` (students), `g i` (settings) and toasts (`src/Chrome.elm`). The browser files `browser-office` and `browser-teaching` are made by the first slice with a case for them (S3 and S12).

Slice S4 (students list complete, guardians) is built in part: the server side is complete (`GET /api/students/export.csv`, `POST /api/students/bulk/count` and `/bulk`, `GET`/`PUT /api/saved-views/{list}`, `POST`/`PUT /api/guardians`, the primary guardian in the students list), and the students list has saved views per person (the seeded "Year 10" and "On leave"), bulk actions with a count confirm (move to a group, set on leave or active; "all matching" asks the server for the count first and names the filter in words), the CSV of everything that matches and the CSV of the page, "No students match" with Clear filters, and the student page has a History tab (`AuditLog` with `Diff`). Left: the Guardians screens (list, detail, drawer edit).

## Run

    npm start                                  # go run ./server --demo (full seed) on http://127.0.0.1:8807
    node scripts/run.mjs --seed-size small --clock 2026-12-14T10:20:00+01:00

The server prints `Campus ready at http://127.0.0.1:8807`. Flags: `--port` (0 picks a free
port), `--db` (default `data/campus.sqlite`, never reset by startup), `--demo` (seed an empty
database and show the demo users), `--seed-size small|full`, `--clock <RFC 3339>` (the server
clock starts there and runs on; needs `--demo`).

Slice S3 (student form) is built: `/students/new` and `/students/:id/edit` (`src/Page/StudentForm.elm`, declaration in `src/Page/StudentSpec.elm`), with guardian rows, the server's field messages on fields and rows, the 409 path with `ConflictResolver`, `LeaveGuard` (`Main` holds the guard), Ctrl+S, `n` on the students list, a New student button and an Edit button. `Main.elm` is split: `Types.elm` (model, messages), `View.elm`, `Frame.elm`.

## Patterns

A form (copy these): the declaration `src/Page/StudentSpec.elm` (fields, labels in both languages, client rules, `fill`, `fromStudent`, `encode`), the page `src/Page/StudentForm.elm` (one `Form.State`, one request per save with its own key from `Api.takeKey`, the 409 flow, `isDirty` for the guard), the elm-test file `tests/FormTest.elm` (`Check.roundTrip`, `failingWhenHidden`, the rules) and the browser cases C5, C6, C7, C13 in `scripts/browser-office.test.mjs`. Routes in `tests/RouteTest.elm`, the decoder and error mapping in `tests/ApiTest.elm`. A list (copy these): `src/Page/Students.elm` with the filters in `src/Page/StudentFilters.elm` (address, saved views as a `Rule`, `tests/FiltersTest.elm`), `Api.listUrlWith` and `Api.exportUrl`, bulk actions with `Table.selectable` and `ConfirmDialog` (its overlay is given to the shell by `Page.Students.overlays`), and the browser cases C4, C12, C15 (CSV), bulk and saved views in `scripts/browser.test.mjs`. The detail page with tabs: `src/Page/Student.elm` (Overview, History). A drawer edit (copy these): the declaration `src/Page/GuardianSpec.elm`, the page `src/Page/Guardian.elm` (the page opens the `Drawer` with `Drawer.open` from the Edit button, refills one `Form.State` from the loaded record each time, saves with one keyed PUT carrying the version, closes the drawer and announces on success; a 409 reloads the record and shows the `ConflictResolver` inside the open drawer with the draft kept; the drawer is given to the shell by `Page.Guardian.overlays`, and `Ui.trailEntry` draws the History tab), the list `src/Page/Guardians.elm` and the browser case "guardian edit" in `scripts/browser-office.test.mjs`.

## Test

    npm run build        # elm make --optimize into public/main.js
    npm run build:server # go vet ./server and go build
    npm test             # go test ./server (the full seed included)
    npm run test:elm     # elm-test --offline: RouteTest, ApiTest, FormTest
    npm run test:browser # scripts/browser.test.mjs (C1, C2, C3, C8-C11) and scripts/browser-office.test.mjs (C5, C6, C7, C13, guardian edit)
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

JSON under `/api`; errors `{code, message, fields, current?}` in English or Norwegian;
writes need `Idempotency-Key`; lists answer `{items, total, page, pageSize}`. The routes are
in `SPEC.md` and `server/routes.go`.

## Against the bar (COMMON 2.2)

| Measure | Now |
|---|---|
| Screens | 8 built or partial (start, students, student, student form, guardians, guardian, portal home, settings; not found / no access) of 24 |
| Go test functions | 66 (65 in `-short`; `TestFullSeed` runs without it; counted with `grep -c "^func Test"` on 14 Dec 15, S5 added 4) |
| Browser cases | 14 (C1 twice, C2, C3, list reload, C8, C9, C10, C11; C5, C6, C7, C13, guardian edit) |
| elm-test cases | 33 |
| Lines | Go 4 800, Elm about 7931 (largest `Main.elm`, under 600) |
| Full seed (S1 tables) | 1 285 students, 70 staff, 84 courses, 58 rooms, 240 sections this term; ready in 0.6 s (B8, binary run with `--seed-size full`) |
