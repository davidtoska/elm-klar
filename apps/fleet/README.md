# Fleet

A logistics dispatch application built on Klar: depots, vehicles, drivers and
shifts, delivery orders with stops and time windows, routes, proof of delivery,
delivery exceptions and on-time performance. Elm client (public Klar modules only),
Go `net/http` server, SQLite (`modernc.org/sqlite`). All data is synthetic.
[SPEC.md](SPEC.md) describes the target; [FINDINGS.md](FINDINGS.md) lists Klar friction.

Status: slice F3 (domain schema and core seed, 14 Dec 2026) on top of F2 (sessions, preferences, languages, flags, clock) on top of F1 (server frame) of
the plan `.autobuild/apps/fleet.md`. The server has the request frame of COMMON 1.6-1.12 (flat
error body, the four route wrappers from one table, 27 named permissions over six roles,
idempotency per user with a body hash, one audit writer, one list builder) and, from F2: users
with one `pbkdf2$...` password column and eight demo users of six roles, sessions stored as the
SHA-256 of the token in a Strict cookie, a sign-in throttle, deactivated users cut off at once,
preferences and interface text per user, `GET /api/session` with permissions, preferences, zone,
clock and depots, every message in English and Norwegian (`Accept-Language`), the six security
headers and the Origin check, the flags of COMMON 1.2, the demo clock and a CSV writer (no route
uses it yet). Only the handlers the client uses are on the frame: session, orders list and
detail, vehicles list, dashboard, search and the audit list. The other handlers return in the
slices that own them.

F3 added migration 5 `domain` (the tables of plan section 3), `geometry.go` (`leg`,
`placeAddress`, `localInstant`), the seed in both sizes (`seedDemo(store, today, size)`; files
`seed*.go`), `daily_stats` (`stats.go`), the orders list with every sort and filter and the default
90-day window, order detail (`codeRequired` for all, `deliveryCode` only with `order.write`), the
vehicles list, the dashboard tiles and search on the new tables. The seed has orders, routes, stops,
shifts, customers, addresses and `daily_stats`; order events, messages, exceptions, maintenance,
audit rows, proof files and the fixtures follow in F4 (until then a screen reads empty tables for
those, and the exception and service tiles show 0).

Screens now built: sign-in, dashboard (stat tiles), orders list, vehicles list and
settings. The order detail and form, route detail and board, vehicle detail and form,
drivers, exceptions queue, audit log and the command palette were taken out of the tree
in F1; they return in F8-F10, F23, F25 and the slices after them (plan section 0). The
orders and vehicles lists have no row links until then.

## Run

    npm run build        # elm make -> public/main.js
    npm start            # build, then go run ./server --demo   (http://127.0.0.1:8803)
    npm test             # go test ./server
    npm run verify       # build + test

Flags of the server (`go run ./server ...`): `--host 127.0.0.1` (a non-loopback address is
refused), `--port 8803` (0 picks a free port), `--db data/fleet.sqlite` (never reset by startup),
`--public public` (compiled client), `--demo` (seed an empty database, list and switch demo
users), `--seed-size small|full` (small: 2 depots, 12 drivers, 10 vehicles, about 550 orders, 21 days back and 7 ahead, under 0.2 s; full: 6 depots, 84 drivers, 64 vehicles, 24 months), `--simulate` and
`--simulate-interval 8s` (accepted; the ticker arrives in F19), `--clock <RFC 3339>` (needs
`--demo`; without `--demo`, or with a bad value, the server prints one line and exits with 2).
The server prints `Fleet ready at http://127.0.0.1:PORT`.

The clock: with `--demo` and no `--clock` it starts at 10:30 Europe/Oslo of the real date, so the
demo opens on a working morning; with `--clock` it starts at that instant; either way it then
runs at real speed. Without `--demo` it is the real clock. Use a fresh `--db` with `--clock`: a
database seeded under one clock is not adjusted when it is opened under an earlier one.

## Demo users

Eight demo users, six roles. The passwords are synthetic; the sign-in screen lists the users
(with `--demo`) but never their passwords, and the sign-in is a demo facility. Signed in, the
user menu route `POST /api/demo-session` switches user without typing.

| Email | Role | Password | Notes |
| --- | --- | --- | --- |
| admin@fleet.test | admin | fleet-admin-1 | Ada Admin |
| manager@fleet.test | manager | fleet-manager-1 | Mats Manager |
| dana@fleet.test | dispatcher | fleet-dispatcher-1 | Dana, depots OSL and KRS |
| bjorn@fleet.test | dispatcher | fleet-dispatcher-2 | Bjorn Berg, depots BGO and SVG |
| mona@fleet.test | mechanic | fleet-mechanic-1 | Mona Mechanic |
| ola@fleet.test | driver | fleet-driver-1 | driver 1, Oslo |
| kari@fleet.test | driver | fleet-driver-2 | driver 2, Oslo |
| viewer@fleet.test | viewer | fleet-viewer-1 | Vera Viewer |

Two more seeded users cannot sign in: `system@fleet.test` (the ticker's actor) and the deactivated
`former@fleet.test`. Passwords are PBKDF2-SHA256, stored as `pbkdf2$<rounds>$<salt>$<key>`.
A database from before F2 keeps its old users (their hashes are converted) and gains the new
ones when started with `--demo`; their old emails (`dispatch@`, `driver@`, `driver2@`) stay.

## Seed

`--demo` seeds an empty database once, deterministically for a given day (generator
`PCG(20260101, 7)`); delete `data/fleet.sqlite*` to seed again. Migration 5 empties the users,
sessions and everything on them and drops the domain tables of migration 1 (the data is synthetic),
so an older database is seeded afresh on the next `--demo` start. What F3 writes, small seed
(measured, `TestSeedSmallIsDeterministic` prints the time):

| Table | small | full (plan, not measured yet) |
| --- | --- | --- |
| depots / areas | 2 (OSL, BGO) / 7 (6 urban, 1 regional) | 6 / 39 |
| drivers / vehicles | 12 / 10 | 84 / 64 |
| customers / addresses | 40 / about 130 | 2 400 / about 19 800 |
| routes / stops | about 80 / about 410 (at most 95 / 600) | about 8 600 / 105 000 |
| orders | about 560 | about 101 000 |
| shifts, daily_stats | about 85, one row per day and depot | about 11 000, about 4 300 |

Days run from 21 (small) or 730 (full) days before today to 7 or 14 after. Routes exist for the
days up to tomorrow; days after tomorrow have unplanned orders only. Today's routes are `out`
(stops due before 10:30 recorded) and one `published`; tomorrow's are `published` and `draft`.
The days from today - 2 to tomorrow are working days whatever the weekday, so a Sunday demo has
routes. Drivers 1 and 2 (Ola, Kari) have a route every day that has routes. Times are written
arithmetically (`schedule` in `seed_history.go`), F6 will compute the recent days.

## API (summary)

All under `/api`. Lists: `?page&pageSize&sort&dir&q` plus filters (`from`, `to` as dates);
answer `{items,total,page,pageSize,windowDays}`; the orders list is cut to the last 90 days
by due date unless `from`, `to`, `window=all` or an order-number search is given, and then says
`windowDays: 90` and `windowFrom`. An unknown sort key, filter value or date is 422 with
the parameter in `fields`. Writes need `Content-Type: application/json` and an
`Idempotency-Key` header of 1 to 120 characters; the same key with the same body replays
the stored answer (`Idempotent-Replay: true`), the same key with another request is 422
`idempotencyKeyReused`. Errors are one flat body:
`{"code","message","fields":{"name":"text"}}` (and `current` with a 409 `conflict`).

- `POST/GET/DELETE /api/session`, `GET /api/health` (no permission, no key); `GET /api/demo-users`
  and `POST /api/demo-session` exist only with `--demo` (no key; the switch audits `auth.switch`)
- `GET /api/session`: id, email, name, role, `driverId`, `depotIds`, `permissions`, `preferences`
  (the `{locale, mode, density}` object), `ui` (text, at most 2 KiB), `zone` (arguments of
  `Time.customZone`), `now` (Unix ms), `demo`
- `PUT /api/preferences`, `PUT /api/preferences/ui`, `PUT /api/session/password` (any signed-in
  user, with a key; the password change ends the user's other sessions), `GET /api/rules`
- Messages follow `Accept-Language` (`nb`, `no`, `nn` give Norwegian, anything else English); the
  answer carries `Content-Language`. Codes are never translated.
- `GET /api/orders` (sorts `number, customer, dueOn, status, id`; filters `status, priority, service` as lists, `depot, customer, import` as ids, `planned, cooled, code` as yes/no, `from, to, window=all, q`; `q` of the form `NF-1042` is a number prefix) and `GET /api/orders/{id}` (`order.read`; a driver sees only own orders)
- `GET /api/vehicles` (`vehicle.read`)
- `GET /api/dashboard`, `GET /api/search?q=` (`report.read`)
- `GET /api/audit` (`audit.read`: admin and manager)

The route table is `server/routes.go`; each row names its permission and its wrapper.
Permissions and roles are in `server/perms.go`.

## Migrations

1 `core`, 2 `route version`, 3 `infra` (F1: `idempotency` and `audit_log` made again in
their final shape, `user_depots`, `preferences`, `saved_views`, `notifications`,
`planning_rules`), 4 `auth` (F2: `users` with `password`, `active`, `version`; `sessions` by
`token_hash`, so every session ends once), 5 `domain` (F3: the domain tables of plan section 3). Migrations are never edited once committed.

## Against the bar (COMMON 2.2), after F3

| Measure | Now |
| --- | --- |
| Screens built | 5 (target 24) |
| Go test functions | see the report of the lane (`server/frame_test.go`, `auth_test.go`; harness in `harness_test.go`) |
| Browser cases | 0 (no browser file yet) |
| elm-test cases | 0 (no `tests/` yet) |
