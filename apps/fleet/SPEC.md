# Fleet specification

Fleet is a logistics dispatch application: depots, vehicles, drivers and shifts,
delivery orders with stops and time windows, route planning, proof of delivery,
delivery exceptions and on-time performance. It is a Klar consumer built to find
friction in the library; it is not a product. All data is synthetic.

Stack: Elm client (public Klar modules only), Go `net/http` server, SQLite through
`modernc.org/sqlite`. Default port 8803; `--addr 127.0.0.1:0` picks a free port.

## Users and roles

| Role | Does | Sees |
| --- | --- | --- |
| dispatcher | Creates and edits orders, builds routes, assigns orders, dispatches, resolves exceptions | All operational data, no audit log |
| driver | Starts own route, records stop results (delivered / failed / damaged), uploads proof of delivery | Only own routes, their stops and orders |
| manager | Everything a dispatcher does, plus vehicle and depot administration, deletion, dashboard, audit log | Everything |

Demo users are documented in README.md. Passwords are stored as salted PBKDF2-SHA256.
A session is an HttpOnly cookie; a driver user is tied to one driver record.

## Screens (target 12+; built: 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 12, 14, 15, 16; marked [built])

1. [built] Sign-in (demo users listed, never their passwords).
2. [built] Dashboard: stat tiles, on-time rate per day (line), orders by status (bar),
   exceptions by kind, vehicles by status.
3. [built] Orders list: server paging, sort, filter (status, depot, priority, date, text).
4. [built] Order detail with stop, exceptions, proof of delivery.
5. [built] Order create/edit form with per-field server errors and version conflicts.
6. [built] Route board (Klar.Kanban by route status) for one day and depot; a move is
   `PUT /api/routes/{id}/status` with the route `version` (409 when stale or not allowed).
7. [built] Route detail: stops in sequence, load against vehicle capacity, status actions.
8. [built] Vehicles list; 9. [built] vehicle detail with maintenance history and create/edit.
10. [built] Drivers list and detail.
11. Shifts: time grid with drivers as resources.
12. [built] Exceptions queue with resolve dialog (server error on the field).
13. Driver mobile view: today's route and stop recording with proof upload.
14. [built] Audit log (manager): server table, entity filter, search.
15. [built] Settings: language (English, Norwegian), theme (light, dark), density.
16. [built] Command palette (Ctrl K) across pages, orders, vehicles, drivers and routes.

## Data model

- `users` (role, password hash, optional `driver_id`), `sessions`.
- `depots` (code, name, city). `vehicles` (plate, depot, kind, capacity_kg,
  status available/maintenance/retired, odometer, next_service_on, version).
  `maintenance` (vehicle, kind, due_on, done_on, note).
- `drivers` (depot, licence class, active). `shifts` (driver, vehicle, route, start, end).
- `routes` (code, depot, driver, vehicle, planned_on, status draft -> planned ->
  dispatched -> in_progress -> completed, version; migration 2 added `version`).
- `orders` (number, customer, address, depot, status new/planned/dispatched/
  delivered/failed, time window, weight_kg, priority, version) and `stops`
  (order, route, seq, status pending/delivered/failed, completed_at, on_time).
  Orders and stops are the largest tables (12 000 rows each).
- `exceptions` (order, stop, kind failed/late/damaged, status open/resolved).
- `pod_files` (stop, filename, size, path on disk under the data directory).
- `audit_log` (who, action, entity, detail), `idempotency` (key, scope, stored response).

## API rules

- JSON under `/api`. Lists answer `{items, total, page, size}` and accept
  `page`, `size`, `sort`, `dir` and filters; unknown sort columns are rejected.
- Every POST, PUT and DELETE (except sign-in/out) needs an `Idempotency-Key`; a repeat
  returns the stored response with `Idempotent-Replay: true`.
- Every write appends to the audit log in the same transaction.
- Validation errors: status 422, `{"error":{"code":"validation","message":...,"fields":[{"field","message"}]}}`.
- Orders and vehicles carry a `version`; a stale update answers 409 `conflict`.

## Main journeys

1. Dispatcher creates an order, assigns it to a draft route (capacity is checked),
   moves the route to planned, then dispatched.
2. Driver signs in, sees today's route, starts it, records each stop; a late
   delivery, a failure or damage opens an exception automatically.
3. Dispatcher works the exception queue and resolves each item.
4. Manager reads on-time performance, schedules vehicle maintenance, reads the audit log.
