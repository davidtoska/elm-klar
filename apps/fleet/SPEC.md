# Fleet specification

Fleet is a logistics dispatch application: depots, vehicles, drivers and shifts,
delivery orders with stops and time windows, route planning, proof of delivery,
delivery exceptions and on-time performance. It is a Klar consumer built to find
friction in the library; it is not a product. All data is synthetic.

Stack: Elm client (public Klar modules only), Go `net/http` server, SQLite through
`modernc.org/sqlite`. Default port 8803; `--port 0` picks a free port; flags `--host`, `--port`, `--db`, `--public`, `--demo`, `--seed-size`, `--simulate`, `--simulate-interval`, `--clock` (F2).

## Users and roles

| Role | Does | Sees |
| --- | --- | --- |
| admin | Everything, plus users and roles | Everything |
| dispatcher | Creates and edits orders, builds routes, assigns orders, dispatches, resolves exceptions | All operational data, no audit log |
| driver | Starts own route, records stop results (delivered / failed / damaged), uploads proof of delivery | Only own routes, their stops and orders |
| manager | Everything a dispatcher does, plus vehicle and depot administration, deletion, dashboard, audit log | Everything |
| mechanic | Vehicles, maintenance plans, work orders (read-only drivers and shifts) | Fleet data, no orders |
| viewer | Nothing is changed | Everything operational, read-only |

Demo users are documented in README.md. Passwords are stored as PBKDF2-SHA256 in one text column.
A session is an HttpOnly cookie; a driver user is tied to one driver record.

## Screens (state per screen, 14 Dec 2026, after slice F3)

Slice F1 took the order, route, vehicle and driver detail and form pages, the route board,
the exception queue, the audit log and the command palette out of the tree: they sat on
migration 1's JSON and are rebuilt on the new schema by the slices named here.

1. built: Sign-in (demo users listed, never their passwords); on a demo server the user menu switches demo user without typing (browser C1b).
2. partial: Dashboard: stat tiles only (charts return with F11 and the report slices).
3. partial: Orders list: server paging, sort, status filter, quick filters (Unplanned, Due today, Failed, On hold), text, a line saying the list shows the last 90 days with the "All dates" link, the query in the address, CSV export through `Link.serverFile`, the order number opens the order, a row menu with Open and Delivery note (F5, F8; Edit and Duplicate join the row menu with F9, the other filters with F22).
4. built (F8, 15 Dec 2026): Order page `/orders/:id`: tabs Overview (facts, goods, requirements, money, route and stop, the delivery code line), Tracking, Attempts, Proof (pictures and downloads), Messages, Exceptions, History (audit trail, for those who may read the audit log); the order's state diagram; header actions by permission: put on hold and release (toast with Undo), cancel (confirm dialog) and new attempt (confirm dialog with a date picker and two time pickers, suggested as the next day and the order's window, refused fields shown on their picker), print delivery note (`/print/delivery-note/:id`, no shell, light mode). Edit and Duplicate arrive with the order form (F9).
5. planned (F9): Order create/edit form with per-field server errors and version conflicts.
6. planned: Route board (Klar.Kanban by route status).
7. planned (F10): Route detail: stops in sequence, load against capacity, status actions.
8. partial: Vehicles list (no row link until F25); 9. planned (F25): vehicle detail and form.
10. planned (F23): Drivers list and detail.
11. planned: Shifts: time grid with drivers as resources.
12. planned: Exceptions queue with resolve dialog.
13. planned: Driver mobile view: today's route and stop recording with proof upload.
14. planned: Audit log (the endpoint `GET /api/audit` is built, the screen is not).
15. built: Settings: language (English, Norwegian), theme (light, dark), density.
16. planned: Command palette (the endpoint `GET /api/search` is built, the screen is not).

## How a detail page is built here (F8, 15 Dec 2026)

- A detail page is a module of its own with its own `Model`, `Msg`, `init`, `update`, `view`, and `overlays`;
  Main keeps one `Maybe` of it, starts it afresh on every visit (`openOrder`) and maps its messages.
- The frame is `Ui.Detail.frame`: `PageHeader` with back link, title (the record's number), badges and the
  actions the person may make, over the body. Actions are filtered by the session's named permissions.
- The body is `Tabs`, each tab a lazy panel; a count on a tab says how many rows it holds. Lists inside a
  tab are a client `Table`, a `Timeline` or plain text; the first tab holds the facts as `DescriptionList`s in cards.
- The data is one `GET` answer decoded in `Api/<Entity>.elm` (instants as `Time.Posix`, from Unix milliseconds);
  every write is a `POST` with an Idempotency-Key from `Ui.attemptKey` (a retry of an unanswered write reuses
  the key) and the record's `version`, and answers the whole record, which replaces the model's copy.
- A move that is easy to take back (hold, release) runs at once and shows a toast with `Toast.action` "Undo";
  a move that is not (cancel, new attempt) opens a `ConfirmDialog` that shows the request's life (busy, failed
  with the server's message, closed on success). Dialog and toasts go to `AppShell.overlays` through `overlays`.
- A document to print is a route of its own (`/print/...`) drawn without the shell, in light mode, with the
  `printPage` port behind its button; `public/print.css` hides the button and keeps rows together.
- The delivery code (four digits) goes to the page only for people with `order.write`; the print page never shows it.

## Data model

Decided 14 Dec 2026 (F3), as plan section 3 of `.autobuild/apps/fleet.md`: migration 5 `domain`
drops migration 1's domain tables and creates `depots`, `areas`, `customers`, `addresses`
(sites and recipient addresses, placed by `placeAddress`), `drivers`, `driver_absences`,
`vehicles` (kinds, grams and litres, cooled, regulated, range), `shifts`, `routes` (draft,
published, loading, out, completed, cancelled; planned totals), `orders` (nine statuses,
window in minutes of the day, delivery code, attempts, `route_id` of the current or last route),
`stops` (one row per attempt, copies of day, depot, customer, driver and area),
`daily_stats`, `order_events`, `order_messages`, `pod_blobs`, `pod_files`, `exceptions`,
`maintenance_plans`, `maintenance_plan_dates`, `work_orders`, `work_order_lines`, `imports`,
`import_rows`, `standing_orders`, `standing_order_dates`. F4 fills the tables F3 leaves empty.
Decision (F3): an order that is delivered, failed or returned keeps `route_id` of the route of
its last stop, so a driver's scope and the lists can join on it; it names an open stop's route
only while a stop is `pending` or `arrived`.

## Planning engine (F6, 15 Dec 2026)

`plan.go`: `computeSchedule(PlanInput) Plan` is pure and follows plan section 5.1 exactly
(departure from `departs_at`, else shift start + loading, else 07:00; break before a leg on a
regulated vehicle when the driving since the last break would pass 270 minutes, the return leg
included; waiting for the window; service = the address's minutes, else 6 + 1 per started 50 kg,
at most 30; late = arrival - window end - tolerance; load starts with every delivery on board).
Violations, in the table's order: `capacityWeight`, `capacityVolume`, `licence` (rank or expired
before the day), `coldChain` and `tailLift` (one per stop, naming it), `range`, `dailyDriving`,
`weeklyDriving` (other regulated routes of the ISO week, and of this and the previous week for
the fortnight), `shiftLength`, `vehicleUnavailable` (status or a work order over the day that is
not cancelled), `driverUnavailable` (inactive or an absence), `doubleBooked` (one per other route,
naming it); soft: `late`, `longWait`, `depotClosed`. `hardViolations` counts the hard entries.
`loadPlanInput(db, routeID)` reads a stored route (skipped stops are off it); `planInputFor`
takes a header and a stop list, for F7's preview. `GET /api/routes/{id}` answers `plan`: times as
Unix ms, totals, `violations`, the schematic `points` (depot, done, remaining, late) and
`extentKm` (largest |x| or |y| of the areas the stops are in, plus radius, rounded up to 5).
`invariants.go`: `checkInvariants(db)` returns one line per broken invariant of section 3.

## Route writes (F7, 15 Dec 2026)

Routes are created, edited, sequenced, published and moved through their states by the API of the README (screens come in F10-F12). Decisions: `skipped` rows stay on a route that is out, numbered after the active stops so `seq` has no gaps; a pending stop taken off a draft, published or loading route is deleted; a route beyond draft refuses (409 `notFeasible`) any write that leaves a hard violation, because the invariants say a route beyond draft has none; a draft may still be double-booked (the engine reports it), which `checkInvariants` would flag, so the dispatcher fixes it before publishing; `insert` without `position` appends until F12 adds the best position.

## API rules (decided 14 Dec 2026, F1; COMMON 1.6-1.12)

- JSON under `/api`. Lists answer `{items, total, page, pageSize}` and accept `page`,
  `pageSize` (at most 200), `sort`, `dir`, `q`, `from`, `to` and filters; an unknown sort
  key, filter value or date is 422 with the parameter in `fields`.
- Every POST, PUT, PATCH and DELETE (except sign-in/out) needs `Content-Type:
  application/json` (415 otherwise) and an `Idempotency-Key` of 1 to 120 characters
  (400 `idempotencyKeyRequired`). Idempotency is per user and keyed with a hash of the
  body: a repeat replays the stored answer with `Idempotent-Replay: true`; the same key for
  another request is 422 `idempotencyKeyReused`; a failed request stores nothing.
- Routes are registered only through `read`, `write`, `query` and `upload`, each with a
  named permission (27 permissions, six roles, `server/perms.go`). A depot-bound
  dispatcher may change only records of the own depots (403 with the depot message); a
  driver reads only records of the own routes (404 for others).
- Every write appends to the audit log in the same transaction (a generic row when the
  handler wrote none). `at` in answers is Unix milliseconds.
- Validation errors: status 422, flat Problem
  `{"code":"validation","message":...,"fields":{"name":"text"}}`.
- Orders and vehicles carry a `version`; a stale update answers 409 `conflict` with `current`.
- Roles (F2, 14 Dec 2026): six roles (admin, manager, dispatcher, mechanic, driver, viewer),
  eight demo users, plus System and one deactivated user. Sessions are the SHA-256 of a random
  token in a Strict cookie (12 hours); five wrong passwords for one address in a minute give
  429; a deactivated user's sessions stop at once. Preferences (`locale`, `mode`, `density`)
  and Fleet's interface text are stored per user; the clock under `--demo` starts at 10:30
  Europe/Oslo. Server messages are English and Norwegian by `Accept-Language`.

## Main journeys

1. Dispatcher creates an order, assigns it to a draft route (capacity is checked),
   moves the route to planned, then dispatched.
2. Driver signs in, sees today's route, starts it, records each stop; a late
   delivery, a failure or damage opens an exception automatically.
3. Dispatcher works the exception queue and resolves each item.
4. Manager reads on-time performance, schedules vehicle maintenance, reads the audit log.
