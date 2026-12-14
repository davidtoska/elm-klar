# Fleet

A logistics dispatch application built on Klar: depots, vehicles, drivers and
shifts, delivery orders with stops and time windows, routes, proof of delivery,
delivery exceptions and on-time performance. Elm client (public Klar modules only),
Go `net/http` server, SQLite (`modernc.org/sqlite`). All data is synthetic.
[SPEC.md](SPEC.md) describes the target; [FINDINGS.md](FINDINGS.md) lists Klar friction.

Status: slice F1 (server frame) of the new plan `.autobuild/apps/fleet.md`. The server has
the request frame of COMMON 1.6-1.12: a flat error body, the four route wrappers (read,
write, query, upload) registered from one table, a permission map of 27 named permissions
over six roles, idempotency per user with a body hash, one audit writer, one list builder
(`pageSize`, 422 on an unknown sort or filter value) and migration 3 (`infra`). Only the
handlers the client uses are on the new frame: session, orders list and detail, vehicles
list, dashboard, search and the audit list. The other handlers (order, route, stop,
proof, exception, vehicle, maintenance, driver and shift writes and details) were deleted
and return in the slices that own them.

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

Flags of the server (`go run ./server ...`): `--port 8803` (0 picks a free port),
`--addr 127.0.0.1:0` (overrides `--port`), `--db data/fleet.sqlite`, `--public public`,
`--demo` (seed an empty database and list the demo users). The server prints
`Fleet ready at http://127.0.0.1:PORT`. It refuses non-loopback addresses.

## Demo users

| Email | Role | Password |
| --- | --- | --- |
| dispatch@fleet.test | dispatcher | dispatch-2026 |
| manager@fleet.test | manager | manager-2026 |
| driver@fleet.test | driver (Ola, driver id 1, Oslo) | driver-2026 |
| driver2@fleet.test | driver (Kari, driver id 2, Oslo) | driver2-2026 |

Passwords are stored as salted PBKDF2-SHA256. The sign-in screen lists the users but
never their passwords.

## Seed

`--demo` seeds an empty database once, deterministically for a given day: 6 depots, 72
vehicles, 96 drivers, about 1 100 routes and shifts, about 12 500 orders and 12 200 stops
(45 days back, 6 days ahead), exceptions and maintenance. Drivers 1 and 2 have a route
every day, in progress today.

## API (summary)

All under `/api`. Lists: `?page&pageSize&sort&dir&q` plus filters (`from`, `to` as dates);
answer `{items,total,page,pageSize}`. An unknown sort key, filter value or date is 422 with
the parameter in `fields`. Writes need `Content-Type: application/json` and an
`Idempotency-Key` header of 1 to 120 characters; the same key with the same body replays
the stored answer (`Idempotent-Replay: true`), the same key with another request is 422
`idempotencyKeyReused`. Errors are one flat body:
`{"code","message","fields":{"name":"text"}}` (and `current` with a 409 `conflict`).

- `POST/GET/DELETE /api/session`, `GET /api/demo-users` (no permission, no key)
- `GET /api/orders` and `GET /api/orders/{id}` (`order.read`; a driver sees only own orders)
- `GET /api/vehicles` (`vehicle.read`)
- `GET /api/dashboard`, `GET /api/search?q=` (`report.read`)
- `GET /api/audit` (`audit.read`: admin and manager)

The route table is `server/routes.go`; each row names its permission and its wrapper.
Permissions and roles are in `server/perms.go`. The seeded demo users still have the three
roles above; the other three roles (admin, mechanic, viewer) are seeded in F2.

## Migrations

1 `core`, 2 `route version`, 3 `infra` (F1: `idempotency` and `audit_log` made again in
their final shape, `user_depots`, `preferences`, `saved_views`, `notifications`,
`planning_rules`). Migrations are never edited once committed.

## Against the bar (COMMON 2.2), after F1

| Measure | Now |
| --- | --- |
| Screens built | 5 (target 24) |
| Go test functions | 20 (`server/frame_test.go`; harness in `harness_test.go`) |
| Browser cases | 0 (no browser file yet) |
| elm-test cases | 0 (no `tests/` yet) |
