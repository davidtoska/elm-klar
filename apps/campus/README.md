# Campus

School administration demo (Fjordvik International School): see `SPEC.md`.

Status: slice S1 only. The Go server, migrations, seed and tests are done; the Elm client
(`src/`) is not started, so `npm run build` and `npm start` do not work yet.

## Run the server

    go run ./server --demo          # http://127.0.0.1:8807, database in data/campus.sqlite
    go test ./server

Demo sign-in (with `--demo`): ada@campus.test / ivar@campus.test (`admin-demo-pass`),
tove@campus.test / tor@campus.test (`teacher-demo-pass`), gro@campus.test (`guardian-demo-pass`).
The seed (288 students, 96 courses, 20 160 attendance rows, 13 824 grades) is deterministic
and runs once on an empty database.

## Differs from .autobuild/apps/campus.md

- Roles: guardian, teacher, admin (the plan has administrator, registrar, teacher, guardian,
  bursar). Teachers and admins are rows of `users`; no `staff`, `guardians`, `groups`,
  `sections`, `departments` tables (here `classes`, `courses`, `guardian_links`).
- API prefix `/api/v1` and header `X-Campus-Request` (pulse conventions), not `/api`.
- Table names `audit` (plan: `audit_log`), no `counters`, `saved_views`, `school_settings`.
- Student numbers `S1001` (plan `S-20417`); demo users and passwords differ from the plan;
  no `--clock`, no `zone.go`, no terms close/approval flow, no bell schedule table.
- Port 8807 and cookie `campus_session` match the plan; theme `Theme.sand` is planned for the client.
