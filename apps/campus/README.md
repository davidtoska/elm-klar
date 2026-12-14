# Campus

The school office system of the fictional Solbakken International School: students and
guardians, staff, courses, sections, and later the timetable, attendance, the gradebook,
report cards and a guardian portal. See `SPEC.md` for what is built and
`.autobuild/apps/campus.md` for the plan. All demo data is synthetic.

## Status

Slice S1 (server foundation) is built: clock (`--clock`), the school zone, migrations 1-2, sessions, audit, idempotency, optimistic concurrency, the 32 permissions with the record rules, the seed of people and the academic structure, and the S1 routes of plan 6.1.

Slice S2 (client shell) is built in its parts A and B and the teacher's sections of part C: sign-in with demo users, the side navigation by permission, the user menu, the school zone and clock, the start page with three tiles, the students list (year, group, status, search, the query in the address), the student page (Overview, guardians, medical marker), settings (language, mode, density, kept on the server and in localStorage), the guardian's portal home, Not found and No access, in English and Norwegian. The frame has the command palette (Ctrl+K), the shortcut sheet (`?`), the shortcuts `g h` (home), `g s` (students), `g i` (settings) and toasts (`src/Chrome.elm`). The browser files `browser-office` and `browser-teaching` are made by the first slice with a case for them (S3 and S12).

## Run

    npm start                                  # go run ./server --demo (full seed) on http://127.0.0.1:8807
    node scripts/run.mjs --seed-size small --clock 2026-12-14T10:20:00+01:00

The server prints `Campus ready at http://127.0.0.1:8807`. Flags: `--port` (0 picks a free
port), `--db` (default `data/campus.sqlite`, never reset by startup), `--demo` (seed an empty
database and show the demo users), `--seed-size small|full`, `--clock <RFC 3339>` (the server
clock starts there and runs on; needs `--demo`).

## Test

    npm run build        # elm make --optimize into public/main.js
    npm run build:server # go vet ./server and go build
    npm test             # go test ./server (the full seed included)
    npm run test:browser # scripts/browser.test.mjs: C1, C2, C3, C8, C9, C10, C11 (port 0, small seed, fixed clock)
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
| Screens | 6 built or partial (start, students, student, portal home, settings, not found / no access) of 24 |
| Go test functions | 54 (53 in `-short`; `TestFullSeed` runs without it) |
| Browser cases | 9 (C1 twice, C2, C3, list reload, C8, C9, C10, C11) |
| elm-test cases | 0 (S3) |
| Lines | Go 4 800, Elm about 3 900 (largest `Main.elm`, under 600) |
| Full seed (S1 tables) | 1 285 students, 70 staff, 84 courses, 58 rooms, 240 sections this term; ready in 0.6 s (B8, binary run with `--seed-size full`) |
