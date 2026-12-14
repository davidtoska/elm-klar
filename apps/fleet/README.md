# Fleet

A logistics dispatch application built on Klar: depots, vehicles, drivers and
shifts, delivery orders with stops and time windows, routes, proof of delivery,
delivery exceptions and on-time performance. Elm client (public Klar modules only),
Go `net/http` server, SQLite (`modernc.org/sqlite`). All data is synthetic.
[SPEC.md](SPEC.md) describes the target; [FINDINGS.md](FINDINGS.md) lists Klar friction.

Status: slices S1 to S4. The Go server is complete for orders, routes, stops, proof of
delivery, exceptions, vehicles, maintenance, drivers, shifts, dashboard, search and audit.
The Elm client has sign-in, the shell, the dashboard tiles, orders and vehicles lists, order
detail and create/edit (422 per field, 409 field-by-field resolver), route detail (stops,
load against capacity, status actions), vehicle detail (maintenance history, schedule and
complete) and create/edit, drivers list and detail, and settings (language, colour mode,
density, kept with `Settings.encodePreferences`). Screens live in `src/Page/*.elm`; the
route board (Klar.Kanban, `/routes`), exception queue with resolve dialog (`/exceptions`),
audit log for managers (`/audit`) and the Ctrl K command palette are built in S4; the shifts time grid and the
driver mobile view with UploadQueue are the next slice.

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

All under `/api`. Lists: `?page&size&sort&dir&q` plus filters; answer
`{items,total,page,size}`. Writes need an `Idempotency-Key` header. Errors:
`{"error":{"code","message","fields":[{"field","message"}]}}`.

- `POST/GET/DELETE /api/session`, `GET /api/demo-users`
- `GET /api/orders`, `GET|PUT|DELETE /api/orders/{id}`, `POST /api/orders`,
  `POST|DELETE /api/orders/{id}/assign`
- `GET /api/routes` (`day`, `depot`, `status`), `GET /api/routes/{id}`, `POST /api/routes`,
  `PUT /api/routes/{id}/status` (body `{status, version?}`; a stale `version` answers 409)
- `POST /api/stops/{id}/result`, `POST /api/stops/{id}/files?filename=`, `GET /api/files/{id}`
- `GET /api/exceptions`, `POST /api/exceptions/{id}/resolve`
- `GET|POST /api/vehicles`, `GET|PUT|DELETE /api/vehicles/{id}`,
  `POST /api/vehicles/{id}/maintenance`, `POST /api/maintenance/{id}/complete`
- `GET /api/drivers`, `GET /api/drivers/{id}`, `GET /api/shifts?from&to`, `GET /api/depots`
- `GET /api/dashboard`, `GET /api/search?q=`, `GET /api/audit` (manager)

Uploaded proof-of-delivery files are stored under `<db directory>/pod/`.
