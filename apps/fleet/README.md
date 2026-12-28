# Fleet

A logistics dispatch application built on Klar: depots, vehicles, drivers and
shifts, delivery orders with stops and time windows, routes, proof of delivery,
delivery exceptions and on-time performance. Elm client (public Klar modules only),
Go `net/http` server, SQLite (`modernc.org/sqlite`). All data is synthetic.
[SPEC.md](SPEC.md) describes the target; [FINDINGS.md](FINDINGS.md) lists Klar friction.

Status (24 Dec 2026): built, F1-F34 and D1-D6 of the plan `plans/apps/fleet.md`. "Against the bar" at the end has the
measured numbers and what was cut. A route planned by dispatch, driven and recorded by its driver, closed out, and read
in the reports; every change is refused by the server when the role, the depot or a rule does not allow it.

F8 (15 Dec 2026) adds the order page `/orders/:id` (seven tabs, hold/release with Undo, cancel and new attempt
with a confirm dialog, the state diagram), the delivery note `/print/delivery-note/:id`, the quick filters of the
orders list, and on the server `POST /api/orders/{id}/hold|release|cancel|reattempt` (`order.write`, cancel
`order.cancel`; body `{version}`, reattempt also `dueOn, windowFromMin, windowToMin`; 409 `wrongState`,
`maxAttempts`, `conflict`), `GET /api/pod-files/{id}/file`, and the order detail with `attemptList`, `tracking`,
`files`, `messages`, `exceptions` and `trail`.

F9 (15 Dec 2026) adds the order form `/orders/new`, `/orders/:id/edit`, `/orders/:id/duplicate` and on the server
`POST /api/orders` and `PUT /api/orders/{id}` (`order.write`; one function, `validateOrder`, holds every rule:
customer and address of the customer or a `newAddress {street, postalCode, label}` placed by `placeAddress`,
due date not in the past by the server's date, window of 30 minutes or more inside the depot's hours, weight not
above the largest in-service vehicle of the depot, enums and lengths; in `planned` only goods, window, recipient and
instructions may change, the route is recomputed and a new hard violation on a published route is 422; 409
`orderLocked` after that; 409 `conflict` carries `current`; `codeRequired` switched on draws a code, off clears it,
unchanged keeps it). The top bar has a language button; leaving a form with unsaved changes asks first, and so does closing a drawer or a dialog with a form.

## Guided tour (five minutes)

Start with `npm start` (or `go run ./server --demo --simulate`). The fixtures below make every step work on any day of
the week; `--clock 2026-12-13T10:30:00+01:00` gives a Sunday, `--clock 2026-12-16T10:30:00+01:00` a Wednesday (with a
fresh `--db`). The browser case in brackets presses the same step.

1. Dana (dispatcher, Oslo): Operations today, with the on-time rate against its target, the routes out, the exceptions past
   due, tomorrow's unplanned orders and the five routes most at risk. With `--simulate` the numbers move (D1, C16).
2. Exceptions: the "Damaged" one is a partly delivered order, with the same three ways on for the rest. `NF-100003` is past due. Resolve it with "New attempt" for tomorrow; the order shows attempt 2, the whole
   tracking and the message recorded for the recipient (J8).
3. Day plan, tomorrow: "Build draft routes", then a draft's sequence editor. Move a stop with the keys: arrival times, slack
   and kilometres change. Undo. "Propose order", compare, accept (J3, J4).
4. Add the chilled `NF-100005` to a van that is not cooled: "Rule violation - Cold chain", and Publish says why it is
   disabled. Choose a cooled van and it is gone. "Publish all feasible" lists what was skipped and why (F11, J1, J2).
5. Dispatch board, today: with three routes in Loading the bays are full and "Move to" does not offer it. A route whose
   driver's shift is not confirmed is refused, and the card is back (J5).
6. Kari (driver) at phone width checks her vehicle; Ola arrives, adds a photo, a name, the cash and the code `4821`,
   delivers, and marks the next stop failed. Dana has the exception (J7, J15).
7. Schedule: tomorrow's 06:00 shift to Jonas Lie, who works until 22:00: refused by the 11-hour rest rule (J9).
8. Mats (manager): Failed deliveries for the quarter, the worst cell of the heat map, its orders (J13).
9. Mona (mechanic) lands on Maintenance: `EL 10001` is overdue. Book the workshop; the vehicle leaves the plan (J10).
10. Norwegian and dark; Ctrl+K "NF-1"; `?` lists the shortcuts (C9, C10, F32).
11. Ola reports a breakdown and Dana hands over the stops (J14). A standing order on a customer makes two weeks of orders
    (J17). Copy last week in the schedule, the cost report, notes on an exception (D4, D5, D6).

## Run

    npm run build        # elm make -> public/main.js
    npm start            # build, then go run ./server --demo   (http://127.0.0.1:8803)
    npm test             # go test ./server
    npm run verify       # build + test

Flags of the server (`go run ./server ...`): `--host 127.0.0.1` (a non-loopback address is
refused), `--port 8803` (0 picks a free port), `--db data/fleet.sqlite` (never reset by startup),
`--public <dir>` (serve the client from a directory while developing; without it the files built into the program), `--demo` (seed an empty database, list and switch demo
users), `--seed-size small|full` (small: 2 depots, 12 drivers, 10 vehicles, about 550 orders, 21 days back and 7 ahead, under 0.2 s; full: 6 depots, 84 drivers, 64 vehicles, 24 months), `--simulate` and
`--simulate-interval 8s` (the ticker of F19: records stops, sends routes, creates orders), `--clock <RFC 3339>` (needs
`--demo`; without `--demo`, or with a bad value, the server prints one line and exits with 2).
The server prints `Fleet ready at http://127.0.0.1:PORT`.

The clock: with `--demo` and no `--clock` it starts at 10:30 Europe/Oslo of the real date, so the
demo opens on a working morning; with `--clock` it starts at that instant; either way it then
runs at real speed. Without `--demo` it is the real clock. Use a fresh `--db` with `--clock`: a
database seeded under one clock is not adjusted when it is opened under an earlier one.

## Deploy

    npm run build                          # Elm first: the program takes public/main.js into itself
    go build -o fleet.exe ./server
    fleet.exe --db D:/fleet/fleet.sqlite   # one file and its database; no demo data without --demo

The server binds to a loopback address only; a proxy in front of it gives TLS and the public name.

**Before the first start on a database from before 27 December 2026, stop the server and copy the file** (`fleet.sqlite`, and the
`-wal` and `-shm` files beside it when they are there). Migration 12 moves the preferences, the saved views and the notifications into
klar-go's tables and drops the application's own; an older build cannot open the file afterwards.

## Speed

`npm run perf` builds, seeds the full size into a temporary database, starts the server twice and prints every
budget of COMMON 2.6 and plan 6.4 with its measured time (`node scripts/perf.mjs --server` leaves the browser
part out, `--small` tries the script on the small seed, `--no-fail` always exits 0). Run it on an idle machine.
The Go half runs on the full seed without `-short`:

    go test ./server -count=1 -run "TestListBudgets|TestDefaultListsUseIndexes" -v

With `-short` both use the small seed: queries and addresses are checked, the times are not.
Measured on the full seed on 24 Dec 2026, on a machine that other builds kept busy: every budget of the script holds but one,
the proposed sequence of a draft with 38 stops (95 to 137 ms in four runs, budget 100). The first run had six more over
budget; migration 10 (`speed.go`), names looked up per row instead of joined, and a search that stops when it has
enough brought them down: the last page of all orders 392 to 17 ms, the last page of the exceptions 266 to 4, a customer
369 to 6, the failures report 495 to 159, the search 110 to 21. The seed itself takes about a minute on that machine.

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

| Table | small | full (plan) |
| --- | --- | --- |
| depots / areas | 2 (OSL, BGO) / 8 (6 urban, 2 regional: one is the long-haul area OSL-I) | 6 / 40 |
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
arithmetically (`schedule` in `seed_history.go`) up to today - 3. The routes of today - 2 to
today + 3 get theirs from the planning engine (`seedRecent` in `seed_recent.go`, run after the
maintenance): routes with no recorded stop that are not fixtures are reordered by window start
then distance from the depot; then every route stores the leg, arrival and departure of each
stop, its end, kilometres, driving, service, waiting, break, peak load and hard violations from
`computeSchedule` (late stops too while it is draft, published or loading). A linked shift that
would end before the driver is back is lengthened to the return plus 30 minutes.

### Seed, F4: the rest, fixtures and edge cases

Files: `seed_events.go` (tracking entries of the last 90 days, 7 in the small seed; messages to
recipients of the last 30 days, 8 small; the eight 320 x 240 PNG pictures; a `pod_files` row for
every delivered order that needs proof, one in ten also with a signature document),
`seed_exceptions.go` (one exception for every failed or partly delivered stop, resolved except
the last three days'; the late stop; breakdown, absent driver, unavailable vehicle, missing proof),
`seed_maintenance.go` (absences, interval and calendar plans with the literal rule texts
`FREQ=YEARLY` and `FREQ=YEARLY;INTERVAL=2`, plan dates by month arithmetic, work orders and
lines), `seed_audit.go` (audit rows made from the records, notifications of Dana and Bjørn, three
saved views for Dana: orders, routes, exceptions) and `seed_fixtures.go` (below). The small seed
has 2+ rows of every status and kind of the tables the screens filter on
(`TestSeedEveryStatusAndKind`), apart from vehicle status (every small vehicle has a route today).

Fixtures (routes are rebuilt for OSL today, OSL tomorrow and BGO today; staged as at 10:30; codes
`OSL-<yymmdd>-NN`). `TestSeedFixtures` and `TestDemoPreconditions` (seven consecutive days) find them:

| Identity | Full seed | Small seed |
| --- | --- | --- |
| OSL today -01 | out, Ola, cooled van, 9 stops, 3 delivered; stop 4 pending with proof, cash on delivery 1 250,00 and code 4821; stop 5 plain | same |
| OSL today -02 | out, Jonas; stop 2 partial, 3 skipped, 4 failed (NF-100003); stop 6 estimated 25 min past its window, open lateRisk | same |
| OSL today -03, -04 / -05 | out / completed | not seeded |
| OSL today -06, -07 | loading (orders dispatched) | same |
| OSL today -08 (Kari), -09, -10 | published, shifts confirmed | -08 only |
| OSL today -11 | published, driver's shift planned | same |
| OSL today -12 | draft, no driver | draft, no driver and no vehicle |
| BGO today | 2 out, 1 published, 1 completed, 1 loading | no loading route: BGO has 4 vehicles for 4 routes |
| OSL tomorrow -01, -02 | published (Ola, Kari) | same |
| OSL tomorrow -03 | draft, two stops with windows closing 09:00 placed last | no driver and no vehicle (none free) |
| OSL tomorrow -04 | draft truck to the long-haul area OSL-I Innlandet (Lillehammer, about 205 km north; added by the fixture because Lillestrøm and Drammen are too close to break the daily limit): about 9 h 41 min of driving (581 min in the test seed), planned breaks, `dailyDriving` | same |
| OSL tomorrow -05, -06 | cancelled, no stops | same |
| OSL tomorrow -09 | draft, TR 20001, 38 stops in order-number order | no driver (no second C driver) |
| OSL tomorrow unplanned | 45+ orders incl. NF-100004 (900 kg, tail lift) and NF-100005 (cooled, 40 kg) | same |
| EL 10002 / EL 10001 | electric van 800 kg, range 200 km / interval service plan overdue by 12 days; neither has a route tomorrow | same |
| Driver 9001 Fredrik Ledig | the last OSL driver, licence C, cold chain, no shift or route from today | same |
| Jonas (3), driver 4 | Jonas: confirmed shift today to 22:00, none tomorrow; driver 4: planned 06:00-14:00 tomorrow | same |
| NF-100003 / -006 / -007 | failed today, overdue failedDelivery / failed three times, three failed stops / delivered on the oldest day with proof, recipient and 4+ tracking entries | same |

The small seed has 6 OSL vehicles, 7 OSL drivers and 3 EL/TR vehicles excluded from tomorrow, so
OSL today -03, -04, -05, -09, -10 are not seeded and some drafts have no driver or vehicle.

Edge cases: C-00001 has a 120-character name; C-00002 "Åse's Blomster & Hagesenter"; C-00003 has
every optional field empty; C-00004 has 12 addresses and 220 orders (orders of its depot are moved to
it, the rest are added as delivered orders on completed routes); NF-100001 price 0; NF-100002
reference `=SUM(A1:A9)`; driver 9's licence expires in 5 days; `former@fleet.test` is deactivated.
Orders and stops of C-00004 add to the small seed (about 650 orders, 510 stops).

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
- `PUT /api/preferences` (klar-go's: only the fields that are sent change, and the answer is the whole object, `null` in the
  session for a person who never chose), `PUT /api/preferences/ui`, `PUT /api/session/password` (any signed-in
  user, with a key; the password change ends the user's other sessions), `GET /api/rules`
- `GET|PUT /api/saved-views/{list}` (klar-go's, `{views, default}`, lists `orders`, `routes` and `exceptions`; `views` is `null`
  for a person who never saved one)
- Messages follow `Accept-Language` (`nb`, `no`, `nn` give Norwegian, anything else English); the
  answer carries `Content-Language`. Codes are never translated.
- `GET /api/orders` (sorts `number, customer, dueOn, status, id`; filters `status, priority, service` as lists, `depot, customer, import` as ids, `planned, cooled, code` as yes/no, `from, to, window=all, q`; `failedOn=<area id>,<weekday, 0 is Monday>,<from>,<to>` for the orders with a failed attempt there and then, whatever happened to them later; `q` of the form `NF-1042` is a number prefix) and `GET /api/orders/{id}` (`order.read`; a driver sees only own orders)
- Dispatch board (F17): `GET /api/board/{date}?depot=` (`route.read`): `columns` (the day's routes by status with pace, load and slack), `loadingBays`, `unassigned` (the day's new orders) and `open` (routes draft to out with `freeG`, `slackMin` and their pending orders). The moves use the route writes below.
- Route writes (F7, 15 Dec 2026; all `route.plan` with a key and the route's `version`, 409 `conflict` with `current` when stale; a dispatcher of another depot gets 403 with the depot message): `POST /api/routes` (`depotId, plannedOn, driverId?, vehicleId?, departsAt?`, 201, code `OSL-261214-03`), `PUT /api/routes/{id}` (driver, vehicle, departure, note; draft and published only), `DELETE /api/routes/{id}` (empty draft), `PUT /api/routes/{id}/stops` (`{version, orderIds}`, the whole sequence), `POST .../stops/insert` (`{version, orderId, position?}`; without a position the order goes where it adds least driving, F12) and `.../stops/remove`, `GET .../preview?orders=&driver=&vehicle=` or `?moveTo=&moved=` (the two routes before and after; nothing written), `GET .../proposal` (F12: the stored plan and a better order), `POST .../split` (F12: `{version, orderIds, toRouteId}`), `POST /api/routes/{id}/status` (`{to, version}`; `route.dispatch`, or `route.execute` for `out` and `completed`, a driver only on the own route; refusals 409 `notFeasible`, `baysFull`, `shiftNotConfirmed`, `stopsOpen`, `wrongState`, `orderLocked`), `GET /api/plan/{date}?depot=` (routes with violations and minutes, unplanned orders, drivers and vehicles with the reason when not free; a vehicle also carries `capacityG`, `cooled`, `tailLift`, `regulated`, and the answer `maxDailyDriveMin`, F11). Every write recomputes the route with `computeSchedule` and refuses hard violations beyond draft. `openException` (`exceptions.go`) and `recordMessage` (`recipient.go`) are called by the writes; nothing is sent to anyone.
- `GET /api/routes` (sorts `code, day, status, stops, km, id`; filters `status` as a list, `depot, driver, vehicle` as ids, `violations` as yes/no, `from, to, window=all`, `q` of the form `OSL-26...` is a code prefix and is not windowed; cut to the last 90 days by planned day otherwise, with `windowDays` and `windowFrom`), `GET /api/routes/export.csv` (`export.csv`, the same query, the whole answer) and `GET /api/routes/{id}` (`route.read`, a driver only the own route; the route, its `stops` with recipient name, phone and parcels, the `plan` with times, violations, schematic `points` and `extentKm`, and the `trail`)
- `GET /api/vehicles` (`vehicle.read`)
- `GET /api/reports/on-time|failures?from&to&depot&group` and `/export.csv` (`report.read` / `export.csv`; `{ summary, series, rows }`; at most 750 days; an unknown `group` is 422)
- `GET /api/dashboard/tiles|on-time|status|hourly|at-risk|manager?depot=` (`report.read`; one endpoint per dashboard part, F16)
- `POST /api/imports?customer=<id>` (multipart `file`), `GET /api/imports`, `GET /api/imports/{id}`, `PUT /api/imports/{id}/rows` `{version, rows}`, `POST /api/imports/{id}/commit|discard` `{version}`, `GET /api/imports/{id}/problems.csv`, `GET /api/imports/template.csv` (`order.import`)
- `GET /api/search?q=` (any signed-in user): orders, customers, routes, drivers and vehicles, at most 8 of each kind, only the kinds the role may read; a driver finds the own routes and their orders
- The language of messages and files is the one the person saved (`PUT /api/preferences`), else the browser's `Accept-Language`. The page does the same: somebody who never chose gets the browser's language, also after somebody else has used the page.
- `GET|POST /api/users`, `PUT /api/users/{id}`, `POST /api/users/{id}/deactivate|reactivate|password`, `GET /api/roles` (`user.admin`)
- `GET /api/audit/options` (`audit.read`: users and actions for the filters), `GET /api/audit/export.csv` (`export.csv` too)
- `GET /api/audit` (`audit.read`: admin and manager)

The route table is `server/routes.go`; each row names its permission and its wrapper.
Permissions and roles are in `server/perms.go`.

### Day roll and notifications (F20, 16 Dec 2026)

A database seeded days ago is brought to today by the day roll (`server/dayroll*.go`). It runs at startup with `--demo --simulate` and again when the ticker sees the local date change; without `--simulate` the file keeps the day it was seeded on (delete `data/fleet.sqlite*` to seed again). `meta.rolled_to` is the last day rolled to. For each day after it the roll: finishes the days that passed (drafts are cancelled and their orders are due today; the other routes are sent out, their stops recorded with the plan's times and the seed's rates of about 4 % failed and 7 % late, then completed; a failed stop opens its exception); extends every driver's shifts to 14 days ahead from the weekdays the driver worked in at least two of the last four weeks, confirming those within 2 days; tops up each depot's orders for the next 7 days (about four fifths of its recent daily number, through `POST /api/orders` as System); plans a day that has no route for a depot (`/api/plan/{date}/suggest` and `/publish`) for today and tomorrow; on the last day sends out the published routes whose departure has passed and records the stops due before now; resolves as System, with a fitting resolution, exceptions more than 2 hours past due in a depot where no person acted in the last 10 minutes, until at most 6 are open there; and keeps the demo conditions of the Oslo depot true (a free loading bay, one published route whose shift is only planned, a draft route tomorrow). A Sunday has no shifts to plan on, so it has no routes and the last condition may be missing then. While it rebuilds a past day the roll pins the server clock to that day's morning (`Server.pinned`), which is only ever visible at startup, before the server listens.

Notifications are klar-go's (`GET /api/notifications` gives `{items, unread}`, `POST /api/notifications/read` and `/dismiss` take `{ids}` and answer the inbox; own rows only). A row holds a kind and the parts of its sentence (`params`), and the client words it in the reader's language (`Copy/Notices.elm`); rows from before migration 12 hold an English `title` and `body`, which are translated. They are written for: an exception opened (the dispatchers of its depot), a route published (its driver), an import committed, a work order due, a calendar plan or standing order whose dates run out within 4 weeks (the day roll; mechanics and dispatchers). Every answer of `GET /api/changes` says how many are unread and the id of the newest (`unread`, `newestNotification`); the bell (`Notices.elm`) reads the inbox again when it shows anything else, once per answer. The drawer is a `NotificationCenter`; opening an item marks it read and goes to its record, and an item can be dismissed.

## Migrations

1 `core`, 2 `route version`, 3 `infra` (F1: `idempotency` and `audit_log` made again in
their final shape, `user_depots`, `preferences`, `saved_views`, `notifications`,
`planning_rules`), 4 `auth` (F2: `users` with `password`, `active`, `version`; `sessions` by
`token_hash`, so every session ends once), 5 `domain` (F3: the domain tables of plan section 3). 7 `closeout` (D1: `vehicle_checks`, `route_closeouts`), 8 `driver_seen` (D2: what the driver last saw of a changed route). 9 `notes` (D6), 10 `speed` (F34: the indexes the full seed asked for). 12 `personal` (27 Dec 2026: `preferences`, `saved_views` and `notifications` move to klar-go's `klar_preferences`, `klar_saved_views` and `klar_notifications`; the interface text of `PUT /api/preferences/ui` gets the table `user_ui`; the notifications are numbered afresh in the order they came). Migrations are never edited once committed. 6 `klar_tables` (K1: audit rows move to `klar_audit`; `audit_log`, `sessions` and `idempotency` are dropped).

### On klar-go (K1, 16 Dec 2026)

The server's frame (open and migrate, sign-in and sessions, permissions per route, request checks, one transaction per change, Idempotency-Key replay, audit, lists, error body, headers, the built client) is the `klar-go` package. It keeps `schema_migrations`, `klar_sessions`, `klar_idempotency`, `klar_audit`, `klar_preferences`, `klar_saved_views` and `klar_notifications` in Fleet's database; Fleet reads `klar_audit`, and looks in `klar_notifications` for a notice that is unread already. Non-test Go in `server/`: 9 934 lines before, 9 372 after.

The application no longer wraps the App: `Content-Language`, the language a person saved, `App.Serve`, inline files and a fact that outlives a refusal (`Ctx.OnRefusal`) are all in klar-go.

### On `Klar.Api` (27 Dec 2026)

`src/Transport.elm` is the one module that sends. `Klar.Api` makes the requests, reads every answer as a `Remote.Problem` and
keeps the `Idempotency-Key`s: each page has one `Keys`, started from the seed of the visit, and `settle` says after every answer
whether the key is kept for a retry (a dialog that is opened again, and a button that means "whatever there is to do now", take
new ones: `Klar.Api.newKeys`, `Api.writeAnew`). A file has a key of its own (`newKey`), and so has a recording of the driver that waits
for the network (`src/Outbox.elm`). `src/Api.elm` holds `get`, `write` and the shared records. The saved views of a list go
through `src/Page/ListViews.elm`: nothing is saved before the views have been read, and a save that failed is told and can be
tried again. A session that ends keeps the page and its draft for the same person; for anybody else, and after a sign-out or a
demo switch, `Main` starts with empty pages and drops the answers that were asked for before (`Main.update`).

## Against the bar (plan section 11), measured 24 Dec 2026, line, test and case counts 27 Dec

| Measure | Target | Now | |
| --- | --- | --- | --- |
| Routed screens | 29, 31 with D1 and D5, and settings, search, print, Not found, No access | 31 and those (`Route.elm` has 50 addresses) | yes |
| Elm, without tests | 13 000 lines | 50 700 in `src` | yes |
| Go, without tests; tests | 10 000; 3 500 lines | 20 800; 9 400 | yes |
| Seed, full: rows | 101 000 orders | 101 800 orders, 6 200 exceptions, 8 600 routes | yes |
| Seed, full: time and size | 15 s, 80 MB | 50 to 98 s on a busy machine, 256 MB | **no** |
| Seed, small | under 1 s, at most 600 stops, all fixtures | under 0.2 s, about 510 stops, all fixtures | yes |
| Roles, permissions, demo users | 6, 27, 8 | 6, 28, 8 | yes |
| Go tests | 113, coverage 70 % | 261 (24 Dec: 83 % with `-short`) | yes |
| `go test -short` | under 20 s idle | 44 to 64 s on a busy machine; never measured idle | not shown |
| elm-test | 22 cases | 192 | yes |
| Browser cases | 30 | 144 in 26 files, and 2 more by hand (`FLEET_WALK=all`) | yes |
| Browser time | 4 minutes a file, 6 for all | the longest are `-walk` (4 to 6 minutes) and `browser` (2 min 20 s); together about 35 minutes, for four times the cases | **no** |
| Speed | COMMON 2.6, plan 6.4 | all but one, see "Speed" | nearly |
| Lint and format | clean | klar-lint (one finding verified by hand), elm-format, gofmt, vet and check-text clean | yes |
| Module sizes | Elm 800, Go 600 lines | the largest 814 (`Page/MyStop.elm`) and 594 | **no**, one Elm module |
| `main.js` | 3.5 MB | 7.5 MB (1.2 MB gzipped); the other example applications 6.2 to 7.4 | **no** |
| Klar modules | 90 | 96, no CSS beyond `print.css`, one port file | yes |
| Product checks | the tour on a Sunday and a weekday, both languages, light and dark | `browser-walk` opens every page as every role on both days; the tour's journeys pass with both clocks | yes |

Run the cases on a Wednesday with `FLEET_CLOCK=2026-12-16T10:30:00+01:00` in front of `node --test scripts/<file>`.

Cut, with the reason:

- Below 1024 px the plan, the boards, the sequence editor and the schedule show a notice above a page that stays usable; the
  plan asked for a read-only list. A list would have taken work away from people who can do it.
- No confirmation before a stop's result is recorded. The driver does it forty times a day; the form asks for name, cash,
  code or reason first. The price: a wrong press cannot be taken back by the driver.
- The schedule does not shade a driver's usual hours: the data has shifts, not usual hours.
- Dragging an order from the pool into the sequence: `Sortable` is one list, so "Add" is a button.
- Work order titles and lines from the seed stay English in both languages. They are records, like a customer's name.
- No e-mail or SMS, no map tiles and no traffic: messages are recorded, distances are computed. Never planned.

F5 client structure: `Main` (model, update, view), `Route`, `Context` (a record of settings, language and
clock that every page takes), `Copy` and `Copy.Orders` (texts as functions of the language, no `Key` union),
`Api`, `Lists`, `Navigation`, `Ui`, and `Page.*` (sign-in, dashboard, orders, vehicles, settings, not found, no access).
After sign-in on a `--demo` server the user menu has "Switch demo user" (`POST /api/demo-session`).
- Route start and close-out (D1): `GET` and `POST /api/my/route/check` (own route of today) and `/api/routes/{id}/check` `{ odometerKm, items, defects, severity }`; `GET /api/routes/{id}/closeout` (`route.read`; the check, the cash expected, the parcels to bring back) and `POST` `{ odometerKm, codHandedMinor, returnedOrderIds, note }`. Writes need `route.execute`.
- Problems and notices (D2): `POST /api/my/route/problem` and `/api/routes/{id}/problem` `{ kind: breakdown | accident | cannotContinue, note }` (`route.execute`); `POST /api/my/route/seen` `{ version }` (`stop.record`; 409 when the route changed again); `POST /api/exceptions/{id}/resolve` with `{ resolution: "rescue", moves: [{ routeId, orderIds }] }`, route 0 for back to the depot. The run sheet has `problem` and `changes`, the route `problem` and `unseen`, the exception `remaining` with the suggested route of each stop.
- Notes (D6): `GET /api/notes?entity=order|exception&id=` (the read permission of the record) and `POST /api/notes` `{ entity, id, body, replyTo }` (`note.write`) answer `{ items: [{ id, replyTo, author, body, at }] }`, oldest first. Migration 9.
- Maintenance calendar (D6): `GET /api/maintenance/calendar?from=&to=` (`maintenance.read`, at most 100 days) answers `{ days: [{ day, due, workshop }], items }`; the days without a mark are left out.
- Utilisation (D5): `GET /api/reports/utilisation?from=&to=&depot=&group=kind|vehicle|driver|depot` (`report.read`) answers `{ summary, rows, currency }` with sums only (`routes, stops, kmX10, loadG, capacityG, driveMin, workMin, shiftMin, daysUsed, daysOpen, costMinor, costPerStopMinor`); `/export.csv` needs `export.csv`. Amounts are whole øre, rounded once per route. `shiftMin` is 0 by kind and by vehicle, the two day counts are 0 by driver.
- The vehicle of a shift: writing a route gives its shift the route's vehicle and takes that vehicle off a planned shift without the route at the same hours (audit `shift.update`, the shift's `version` goes up). `PUT /api/shifts/{id}` with another vehicle, or none, is 422 on `vehicleId` with the route's code; so is a vehicle that another driver's open route uses.
- The week (D4): `GET /api/shifts` with `depot=` also answers `cover`: `{ day, shifts, routes, covered }` for each day, `covered` the routes whose driver has a shift that day. `POST /api/shifts/copy-week` `{ depotId, fromWeek, toWeek }` (Mondays; `shift.write`) answers `{ created, skipped: [{ driverId, driverName, day, reason }] }`, the reason in the language of the request. `PUT /api/routes/{id}` takes `strict: true`: a draft is refused (409 `notFeasible`) when the change adds a broken hard rule.
- Standing orders (D3): `GET /api/standing-orders?customer=` (`order.read`; empty for a driver), `POST /api/standing-orders` and `PUT /api/standing-orders/{id}` `{ version, customerId, addressId, rrule, startOn, dates, windowFromMin, windowToMin, weightG, volumeL, parcels, cooled, priceMinor, active }` and `POST /api/standing-orders/{id}/generate` (`order.write`, the depot of the site). The writes answer `{ standing, made }`, `made` with the numbers of the new orders. The dates come from the client (at most 26 weeks); the server makes one order per date, 14 days ahead. The day roll calls `generate` through the API.
- Customers (F21; not for a driver, who reads the recipient on the own stops): `GET /api/customers` (sorts `number, name, segment, serviceClass, id`; filters `segment`, `serviceClass` as lists, `status=active|inactive`, `active=yes|no`, `q` over name, number, organisation number and contact), `GET /api/customers/export.csv` (`export.csv`), `GET /api/customers/{id}` (the customer, its site addresses as `addresses` with `uses`, `recipientCount`, the trail), `GET /api/customers/{id}/stats` (`orders90`, `onTimeRate`, `failedRate`, `revenueMinor`, `weeks`: 26 Monday-dated counts), `POST /api/customers`, `PUT /api/customers/{id}` (`version`, address rows `addresses.N.*`, at most 30; a row with `id` is kept, a stored row that is not sent is deleted when unused and deactivated when orders use it) and `POST /api/customers/{id}/deactivate` (`customer.write`).
