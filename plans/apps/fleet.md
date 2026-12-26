# Fleet: build plan

Plan task TB10. Directory `apps/fleet`, port 8803, Go module `klar-fleet`. Written Mon 14 Dec 2026,
revised the same day after two reviews and the cross-app review (`INDEX.md`), from
`elm-klar-auto-b` at `defc261` (run B3's Fleet commit `9a40ae7` included). This plan follows
`COMMON.md` (architecture, bar, slice protocol, browser cases C1-C16) and `KLAR-CAPABILITIES.md`;
it states only what is specific to Fleet or differs. "COMMON 1.12" means that section of
`COMMON.md`. Where this plan differs from COMMON it says so and why (list at the end of section 7).

A lane takes the first slice in section 10 marked `[ ]` whose "needs" are done. This file is long
(about 2 200 lines); a lane reads this header, the opening of section 10, its own slice, sections
2 and 3, and from sections 4-9 only the parts its slice names (a screen note, a 5.x feature, the
6.1 rows marked with its slice, its tests in 9), not the whole file. Names of tables, columns, routes, permissions and
codes in this plan are binding: later slices rely on them. Slices of this plan are numbered F1-F34
and D1-D6, so they cannot be confused with S1-S3 of the old two-line plan. The first line of a
lane's report (COMMON 3.7) therefore carries the F or D number in place of `S<n>`:
`SLICE fleet F7 Route writes and status: done`, `SLICE fleet D2 ...: partly (...)`.

## 0. State today

Measured Mon 14 Dec 03:10 in `elm-klar-auto-b` (`autobuild-b` at `defc261`); `apps/fleet` has no
uncommitted change.

Committed in `apps/fleet`: 6899087 (slices S1+S2 of the old plan) and 9a40ae7 (run B3, the old
plan's S3: 4 110 lines added, almost all Elm).

- Go: 3 471 lines in 10 files (`routes.go` 625, `fleet.go` 529, `server_test.go` 510, `orders.go`
  468, `http.go` 406, `seed.go` 327, `auth.go` 212, `store.go` 162, `reports.go` 162, `main.go` 70).
  12 test functions (B3 added `TestDetailShapesForScreens`). One migration with 16 tables. 41
  route registrations: orders (list, detail, create, update, delete, assign, unassign), routes
  (list, detail, create, status), stop result, proof-of-delivery upload and download, exceptions
  (list, resolve), vehicles (CRUD), maintenance (create, complete), drivers (read), shifts (read),
  dashboard, search, audit. B3 changed no handler.
- Elm: 5 578 lines in 12 files. Screens that exist: sign-in, dashboard (stat tiles only), orders
  list, order detail, order form (new and edit), route detail with status buttons, vehicles list,
  vehicle detail with a maintenance entry form, vehicle form, drivers list, driver detail,
  settings, not found. Lists are hand-wired server `Table`s; Copy is a `Key` union; every page
  takes `Ui.Ctx`. All of it reads migration 1's tables through migration 1's JSON.
- Seed: 6 depots, 72 vehicles, 96 drivers, about 1 100 routes, 12 500 orders, 12 200 stops, 51 days.
- No browser test, no elm-test, no ticker, no Norwegian on the server, no CSV export, no print.
  No page has been opened in a browser (FINDINGS.md says "compile-checked only").

What happens to B3's client. F1 deletes the handlers behind most of these pages, F3 replaces the
tables behind all of them, and F5 replaces `Copy`'s `Key` union and `Ui.Ctx`, which every page
imports. A page left in the tree would have to be repaired three times before the slice that owns
its screen rebuilds it. So the seven B3 pages leave the work tree in F1's first step, and the
slice that owns each screen starts from B3's file, read with
`git show 9a40ae7:apps/fleet/src/<path>` (a read-only git command, allowed by COMMON 3.8), and
moves it onto the new schema, `Context` and `Copy` functions. Between F1 and the owning slice the
screen does not exist and no link points at it; the app's screens are then the five of 6899087.

| File at 9a40ae7 | Lines | What it holds | Decision |
|---|---|---|---|
| `src/Page/Order.elm` | 255 | read-only order detail: facts as `DescriptionList`, exceptions as `Timeline`, proof file links | out in F1; **ported in F8** (becomes the Overview tab; the proof links become the Proof tab in F13) |
| `src/Page/OrderForm.elm` | 763 | `Form.Spec` built as `form : Locale -> ...` with `serverKey` per field, a cross-field window check, `ConflictResolver` with base/yours/theirs, the retry key for a write that got no answer | out in F1; **ported in F9**: the wiring is kept, the fields are replaced (customer `Select.serverSearch`, address, date + two times in minutes, goods, money, requirements) |
| `src/Page/RouteDetail.elm` | 357 | route facts, load as `Progress`, stops `Table`, status buttons posting `PUT /routes/{id}/status` | out in F1; **ported in F10** (the status buttons become the `StateMachine` + `ConfirmDialog` of screen 13) |
| `src/Page/Vehicle.elm` | 479 | vehicle detail with a maintenance table and an inline "schedule maintenance" form on migration 1's `maintenance` table | out in F1; **ported in F25** without the inline form, which is **deleted** (maintenance plans are F26's drawer on new tables) |
| `src/Page/VehicleForm.elm` | 440 | create and edit form with server field errors | out in F1; **ported in F25** (fields change to grams, litres, kind, licence, range, costs) |
| `src/Page/Drivers.elm`, `src/Page/Driver.elm` | 196, 166 | drivers list (server `Table` + depot `Select`), driver detail with a routes table | out in F1; **ported in F23** (the list onto `ServerList`) |
| `src/Ui.elm` | 244 | `Ctx`, tone per status, `kg`, `windowText`, date texts, `failureAlert`, the attempt-key helpers (`attemptKey`, `attemptAnswered`) | **kept**; F5 rewrites it in place (tones, weight and window text and the attempt-key helpers stay; `Ctx` becomes `Context.elm`; the ISO-text date helpers go, since F3's API sends Unix milliseconds) |
| `src/Api.elm` | 610 | every decoder of migration 1's JSON, `get`, `send` | **kept** through F1-F4 with only the decoders the five remaining screens use touched; F5 rewrites and splits it (`Api`, `Api/Orders`, `Api/Fleet`) and deletes the rest |
| `src/Copy.elm` | 731 | `Key` union with English and Norwegian for every B3 screen | **kept** through F1-F4 untouched (unused keys do no harm); F5 turns it into functions and keeps only the texts of its own screens; a porting slice takes the Norwegian texts of its screen from `git show 9a40ae7:apps/fleet/src/Copy.elm` |
| `src/Main.elm`, `src/Route.elm` | 1 194, 143 | wiring of 13 screens | F1 removes the seven pages' routes, model fields, messages and navigation entries (the compiler lists every place); F5 rewrites both |
| `server/server_test.go` (+39) | | `TestDetailShapesForScreens` | deleted in F1 with the handlers it calls |

What B3 found that this plan uses (FINDINGS.md 8-10): `Form.Spec` labels are fixed strings, so a
form is declared as a function of the locale and the field handles are taken once from
`Form.fields (form Locale.en)`; the form's state survives a language change because the handles
are the same in every language (F9 keeps exactly this). A write that got no answer keeps its
Idempotency-Key and body and reuses the key when the same body is sent again (F5 keeps the two
helpers). F8-F10, F23 and F25 budget about a third of their client lines as ported, not new.

Library state: `Rule.valuesOf`, `Settings.encodePreferences` / `preferencesDecoder`, RECIPES
recipe 10 (path routes) and `ai/icons.md` are merged into `autobuild-b` (B3's merge). They can be
used. `apps/testkit` does not exist yet.

Where the committed code differs from COMMON section 1 (fixed in F1-F5): error body is
`{"error":{...,"fields":[{field,message}]}}` (must be the flat Problem of 1.11); lists answer
`size` (must be `pageSize`); roles are lists on `handle` (must be named permissions, 1.6);
idempotency is keyed by key + scope text without a body hash (1.8); the session token is stored
in clear and the cookie is Lax (1.5); password is `salt` + `hash` columns at 60 000 rounds (1.5);
flag `--addr` (must be `--host`/`--port`, plus `--seed-size`, `--simulate`); proof files are written
to disk under the data directory (become BLOBs, so tests leave nothing behind and the binary plus
one database file is the whole deployment); `routes.go` is 625 lines and `Main.elm` 1 194 (2.7).

SPEC.md: kept: the product idea, path routes, the three original roles, the journeys. Changed:
six roles with named permissions; orders get customers, addresses, a recipient, volume, cooling,
cash on delivery and attempts; a stop is one attempt (an order may have several); route statuses
gain `published` and `loading`; exceptions gain kinds, severity and an action deadline. Dropped:
"it is not a product" (the bar now is that it could be one), deletion of orders and vehicles
(replaced by cancel and retire, so history stays), files on disk.

Reconciled in run B5 (14 Dec): run B4 committed 449d7d1 after `defc261`, from the old plan: a route board on Kanban with a version check (migration 2 adds `routes.version`), an exceptions queue, an audit log and a command palette. F1 handles migration 2 like migration 1 (kept or folded into the new schema, never edited) and takes these screens out of the tree with the S3 pages; the route board, exceptions, audit and palette slices port them.

## 1. Product

Fleet is the dispatch and fleet system of **Nordfrakt AS**, a synthetic Norwegian carrier doing
same-day and next-day distribution for businesses (pharmacies, building suppliers, grocers, web
shops) from six depots: Oslo, Bergen, Trondheim, Stavanger, Kristiansand and Tromsø. Today about
21 routes and 250 stops on an ordinary day, grown from 8 routes a day two years ago. Most routes
are vans in town; each depot also runs one or two truck routes to places 60-160 km away.
Dispatchers plan tomorrow's routes in the afternoon and run today's in the morning; drivers record
each stop on a phone-width run sheet; the workshop keeps the vehicles legal and available; the
operations manager reads on-time and failure figures. Theme: `Theme.teal` (the orchestrator may
reassign so the ten apps differ). All times are shown in Europe/Oslo.

Measured against Onfleet, Samsara, Routific and Transporeon. What they do well and Fleet must do:

1. A route is always shown with its consequences: arrival time per stop, slack or lateness against
   each time window, load against capacity, driving time against the legal limit (Routific).
2. Reordering stops is immediate and can be undone; an "optimise" proposal is shown as a
   comparison before it is accepted, never applied silently (Routific, Onfleet).
3. The dispatcher works from exceptions, not from lists: late risk, failed delivery, breakdown and
   missing proof each arrive as a task with a deadline and a small set of resolutions (Onfleet).
4. Proof of delivery is attached to the stop, required where the order says so, and can be found
   and printed weeks later from the order (Onfleet, Transporeon).
5. Rules are enforced by the system, with the rule named in the refusal: capacity, licence class,
   cold chain, driving and rest time for heavy vehicles, vehicle in workshop (Samsara compliance).
6. Maintenance is due by time or by distance since the last service, whichever comes first, and a
   booked workshop day takes the vehicle out of planning (Samsara).
7. The recipient is told: a message is recorded when the delivery is planned, when the van leaves,
   when the estimate moves and when it is delivered or failed (Onfleet, Routific). Fleet records
   the messages and shows them; it sends nothing.
8. Bulk and import: 200 orders arrive as a CSV file, are checked, corrected in a grid and
   committed; a filtered list can be changed or exported as a whole (all four).
9. History is exact: who changed what and when on every order, route and vehicle, and the numbers
   in a report equal the rows behind it.

Five-minute demo script. Demo users are in section 2; the sign-in page lists them, and one click
on a name fills the form, so switching person takes two clicks. The seed fixtures of section 3
make every step work on any day of the week (Go test `TestDemoPreconditions`). Steps marked (D1)
need depth slice D1 and are left out of the script until it is built.

1. Sign in as Dana (dispatcher, Oslo). Operations today: on-time rate against the 95 % target,
   routes out, open exceptions past due, tomorrow's unplanned orders, and the five routes most at
   risk; the numbers move while you watch (ticker).
2. Open the exception queue: the failed delivery `NF-100003` with its clock past due. Resolve it
   with "New attempt tomorrow 08:00-12:00". Open the order: Attempts shows attempt 2, Tracking the
   whole history, Messages the text recorded for the recipient.
3. Day plan, tomorrow, Oslo: press "Build draft routes" and read the result. Open the draft with
   the most late stops. In the sequence editor move a stop up with the keyboard: arrival times,
   slack and kilometres change at once. Undo. Press "Propose order": compare current and proposed
   (kilometres, lateness), accept.
4. Add the chilled order `NF-100005` from the pool: the violation "Cold chain" appears with the
   rule, and Publish is disabled with the reason. Change the vehicle to a cooled van: the
   violation is gone. Back in the day plan press "Publish all feasible" and read which were
   skipped and why.
5. Dispatch board, today: Loading holds two routes and Oslo has three bays. Move one published
   route to Loading. Now the "Move to" panel no longer offers Loading: the bays are full. Send
   one loading route out, then move the route whose driver's shift is not confirmed to Loading:
   refused, the card is back, the rule is named.
6. Sign in as Kari (driver) at phone width and check the vehicle of the route (8 items, the
   odometer); it can start once dispatch has it in Loading. Then as Ola: next stop, Arrive, add a photo,
   recipient name, cash collected, and the four-digit delivery code the recipient reads out
   (`4821`; a wrong code is refused on the field). Deliver. Mark the next stop failed ("Nobody at
   the address"). As Dana the failure is in the queue.
7. Schedule: move tomorrow's 06:00 shift to Jonas Lie, who works until 22:00 today: refused by
   the 11-hour rest rule, the shift springs back.
8. Sign in as Mats (manager): failures report for the quarter, first-attempt rate, select the
   worst cell of the heat map and land on the orders list filtered to the orders that failed there on that weekday.
9. Sign in as Mona (mechanic): she lands on Maintenance. Vehicle `EL 10001` has a service overdue
   ("every 180 days or 30 000 km"). Book the workshop for tomorrow; as Dana the vehicle is marked
   unavailable in tomorrow's plan.
10. Switch to Norwegian and dark; Ctrl+K "NF-1" finds orders; `?` lists the shortcuts.

## 2. Roles and permissions

| Role | Demo user (email, password) | Works with | Lands on |
|---|---|---|---|
| admin | Ada Admin, `admin@fleet.test`, `fleet-admin-1` | users, roles, everything else | `/` |
| manager | Mats Manager, `manager@fleet.test`, `fleet-manager-1` | reports, fleet, drivers, audit, everything a dispatcher does | `/` |
| dispatcher | Dana Dispatcher, `dana@fleet.test`, `fleet-dispatcher-1` (depots OSL, KRS); Bjørn Berg, `bjorn@fleet.test`, `fleet-dispatcher-2` (BGO, SVG) | orders, customers, planning, dispatch, shifts, exceptions | `/` |
| mechanic | Mona Mechanic, `mechanic@fleet.test`, `fleet-mechanic-1` | vehicles, maintenance plans, work orders | `/maintenance` |
| driver | Ola Hansen, `ola@fleet.test`, `fleet-driver-1` (driver 1, OSL); Kari Olsen, `kari@fleet.test`, `fleet-driver-2` (driver 2, OSL) | own route, stop results, proof of delivery | `/my-route` |
| viewer | Vera Viewer, `viewer@fleet.test`, `fleet-viewer-1` | reads everything operational, changes nothing | `/` |

A ninth seeded user, "System", has no password and is the ticker's actor. One seeded user
(`former@fleet.test`) is deactivated.

Permissions (27) and the roles that hold them. `R` = holds it.

| Permission | admin | manager | dispatcher | mechanic | driver | viewer |
|---|---|---|---|---|---|---|
| `order.read`, `route.read`, `exception.read`, `pod.read` | R | R | R | - | own | R |
| `customer.read` | R | R | R | - | - | R |
| `order.write`, `order.cancel`, `order.import`, `customer.write` | R | R | R | - | - | - |
| `route.plan`, `route.dispatch` | R | R | R | - | - | - |
| `route.execute` (start and complete a route, report a problem on it) | R | R | R | - | R | - |
| `stop.record`, `pod.upload` | R | R | - | - | R | - |
| `exception.resolve` | R | R | R | - | - | - |
| `shift.read`, `driver.read` | R | R | R | R | - | R |
| `shift.write` | R | R | R | - | - | - |
| `driver.write` | R | R | - | - | - | - |
| `vehicle.read`, `maintenance.read` | R | R | R | R | - | R |
| `vehicle.write`, `maintenance.write` | R | R | - | R | - | - |
| `report.read`, `export.csv` | R | R | R | - | - | R |
| `audit.read` | R | R | - | - | - | - |
| `user.admin` | R | - | - | - | - | - |

Depth slice D6 adds a 28th, `note.write`. Planning rules and depots are seeded and shown
read-only (a decision: no rules or depots form in this version).

Enforcement (COMMON 1.6): `var permissions = map[string][]string{...}`; routes are registered only
through `s.read(permission, h)`, `s.write(permission, h)` and `s.upload(permission, maxBytes, h)`;
`TestEveryWriteNeedsItsPermission` walks the route table. Per-record rules, checked in the handler:

- **Driver scope.** A driver holds the read permissions only for records of routes whose
  `driver_id` is the user's `driver_id`: other routes, their stops, orders and files answer 404.
  `stop.record` on another driver's stop is 404. A driver may record only while the route is `out`.
- **Depot scope.** `c.requireDepot(depotID)` in `http.go` (F1): a dispatcher with rows in
  `user_depots` reads everything but may change only records whose `depot_id` is in the list:
  otherwise 403 `forbidden` with the message "This record belongs to depot Bergen. You dispatch
  for Oslo, Kristiansand." A user without rows dispatches for all depots. Every write slice has
  the Done-when line "a dispatcher of another depot gets 403 with the depot message".
- A deactivated user's session stops at once (COMMON 1.5).

What a forbidden user sees: navigation entries without the read permission are not built; a
write control without the permission is shown `ariaDisabled` with a tooltip naming the permission
(or the depot rule); an address the role may not open shows the No access page (`StatusPage`
kind `forbidden`) naming the permission. A driver has only `/my-route`, order detail of own
stops, settings and sign out in the navigation; the customer register, the boards and the day plan answer a driver 403,
since they show more than the own route. A record of another depot is shown with a sentence that names the depot, and
without the actions the server would refuse. A mechanic has Maintenance, Vehicles, Drivers
(read), Schedule (read) and settings; opening `/` as a mechanic or a driver goes to the landing
page of the table above (the dashboard endpoints need `report.read`, which they do not hold).

## 3. Domain model

Migration 1 stays as committed. Three migrations are added, each with the next free number at
the time (B3 added none, so they are 2, 3 and 4): **`infra`** (F1) creates the infrastructure tables other than
users and sessions; **`auth`** (F2) rebuilds `users` and `sessions`; **`domain`** (F3) drops
every domain table of migration 1 and creates the tables below. Because foreign keys
are on, `domain` first runs `DELETE FROM` on `sessions`, `preferences`, `user_depots`,
`notifications`, `saved_views`, `idempotency`, `audit_log`, then `users`, then drops the old
domain tables children first (stops, proof files, exceptions, maintenance, routes, orders, shifts,
vehicles, drivers, depots). With no users left, `--demo` seeds again on the next start. Reason for
the drop: the data is synthetic and regenerated by the seed, `stops.order_id UNIQUE` cannot be
removed in SQLite without a rebuild, and nine tables change shape. The README says so. Later
migrations only add (D1 and D6 each add one). There is no `--reseed` flag (COMMON 1.2: startup
never resets the database); the README says "delete `data/fleet.sqlite*` to seed again".

Every editable table has `version INTEGER NOT NULL DEFAULT 1`, `created_at`, `updated_at` (not
repeated below). Types: ids `INTEGER PRIMARY KEY`; `*_at` UTC RFC 3339 text; `*_on` local date
`YYYY-MM-DD`; `*_min` minutes; `*_minor` øre (NOK only in this app; money tables still carry
`currency TEXT NOT NULL DEFAULT 'NOK'`); booleans `INTEGER` 0/1.

Infrastructure (`infra`, and `auth` for the first two lines):

- `users(id, email UNIQUE, name, role, password, active, driver_id NULL)`; `user_depots(user_id, depot_id, PRIMARY KEY(user_id, depot_id))`
- `sessions(token_hash PRIMARY KEY, user_id, created_at, expires_at)`; `preferences(user_id PRIMARY KEY, json, ui)` (`json` is the COMMON 1.14 object; `ui` is Fleet's own text, at most 2 KiB: last depot, sidebar state)
- `idempotency` and `audit_log` exactly as COMMON 1.8 and 1.9; `saved_views(user_id, list, json, updated_at, PRIMARY KEY(user_id, list))`
- `notifications(id, user_id, kind, entity, entity_id, title, body, at, read_at NULL)`, index `(user_id, read_at, id)`
- `planning_rules(id CHECK(id=1), max_continuous_drive_min 270, break_min 45, max_daily_drive_min 540, max_weekly_drive_min 3360, max_fortnight_drive_min 5400, max_shift_min 780, min_rest_min 660, max_week_work_min 2880, loading_min 30, service_base_min 6, service_per_50kg_min 1, on_time_tolerance_min 0, late_reason_min 15, long_wait_min 30, speed_near_kmh 22, speed_mid_kmh 35, speed_far_kmh 60, detour_percent 130, range_percent 85, max_attempts 3, on_time_target_percent 95, exception_urgent_min 15, exception_failed_min 30, version)`
- `meta(key PRIMARY KEY, value)`: `seed_version`, `seed_today`, `rolled_to`, `demo`

Domain (`domain`):

| Table | Columns (beyond id, version, timestamps) | Indexes |
|---|---|---|
| `depots` | `code UNIQUE` (OSL...), `name`, `city`, `opens_min` 300, `closes_min` 1320, `cutoff_min` 900 (planning for the next day closes), `loading_bays` (2-4; OSL 3, BGO 2) | - |
| `areas` | `depot_id`, `code`, `name`, `kind` (urban, regional), `postal_from`, `postal_to`, `cx_m`, `cy_m`, `radius_m`, `residential` | `(depot_id)` |
| `customers` | `number UNIQUE` (`C-00412`), `name`, `org_no` (valid mod-11, for `MaskedInput.norwegianOrganisationNumber`), `segment` (pharmacy, building, grocery, retail, webshop, public), `contact`, `phone`, `email`, `service_class` (standard, priority), `invoice_ref`, `note`, `active` | `(name)`, `(active, name)` |
| `addresses` | `customer_id` (the shipper it belongs to), `kind` (site = a business location kept on the customer; recipient = a consumer address made by an order or an import), `label`, `street`, `postal_code`, `city`, `depot_id`, `area_id`, `x_m`, `y_m` (metres from the depot), `service_min` NULL, `access_note`, `active` | `(customer_id, kind)`, `(depot_id, area_id)`, `(customer_id, postal_code, street)` |
| `drivers` | `employee_no UNIQUE`, `name`, `phone`, `depot_id`, `licence` (B, C1, C, CE), `licence_expires_on`, `cold_chain`, `contract_min_week` 2250, `hourly_minor`, `active` | `(depot_id, active)`, `(name)` |
| `driver_absences` | `driver_id`, `from_on`, `to_on`, `kind` (vacation, sick, training), `note` | `(driver_id, from_on)`, `(from_on)` |
| `vehicles` | `plate UNIQUE`, `depot_id`, `kind` (cargo_bike, van, electric_van, box_truck, truck, reefer_van, reefer_truck), `model`, `capacity_g`, `capacity_l`, `min_licence`, `cooled`, `regulated` (1 for box_truck, truck, reefer_truck: over 3.5 t, driving-time rules apply), `range_km NULL` (electric vans, 180-260), `tail_lift`, `status` (in_service, workshop, retired), `odometer_km`, `km_minor` (cost per km), `day_minor` (fixed cost per day), `registered_on` | `(depot_id, status)` |
| `shifts` | `driver_id`, `depot_id`, `vehicle_id NULL`, `starts_at`, `ends_at`, `kind` (regular, standby, overtime), `status` (planned, confirmed, worked, cancelled), `break_min`, `note` | `(starts_at)`, `(driver_id, starts_at)`, `(depot_id, starts_at)` |
| `routes` | `code UNIQUE` (`OSL-261214-03`), `depot_id`, `planned_on`, `driver_id NULL`, `vehicle_id NULL`, `shift_id NULL`, `status`, `departs_at`, `planned_end_at`, `planned_km_x10`, `planned_drive_min`, `planned_service_min`, `planned_wait_min`, `planned_break_min`, `peak_g`, `peak_l`, `hard_violations`, `late_stops`, `stops_total`, `stops_done`, `published_at`, `started_at`, `completed_at`, `actual_km_x10`, `driver_seen_version` (D2), `note` | `(planned_on, depot_id)`, `(driver_id, planned_on)`, `(vehicle_id, planned_on)`, `(status, planned_on)` |
| `orders` | `number UNIQUE` (`NF-104211`), `customer_id`, `customer_name` (copied, kept in step on rename), `address_id`, `city`, `postal_code` (copied from the address, kept in step), `recipient_name`, `recipient_phone`, `language` (nb, en; of the recipient's messages), `depot_id`, `service` (delivery, pickup), `status`, `due_on`, `window_from_min`, `window_to_min`, `priority` (normal, express, critical), `weight_g`, `volume_l`, `parcels`, `cooled`, `needs_tail_lift`, `pod_required`, `delivery_code NULL` (four digits as text; NULL when the order needs no code, section 5.5), `cod_minor`, `price_minor`, `reference`, `instructions`, `attempts`, `route_id NULL` (current), `delivered_at NULL`, `import_id NULL`, `standing_id NULL`, `created_by` | `(due_on, id)`, `(depot_id, due_on, status)`, `(status, due_on, id)`, `(customer_id, due_on)`, `(route_id)`, `(customer_name, id)` |
| `stops` | `route_id`, `order_id`, `attempt`, `seq`, `status` (pending, arrived, delivered, partial, failed, skipped), `day`, `depot_id`, `customer_id`, `driver_id`, `area_id` (all five copied, for reports without joins), `leg_m`, `leg_drive_min`, `planned_arrival_at`, `planned_departure_at`, `eta_at`, `arrived_at`, `completed_at`, `on_time NULL`, `late_min`, `late_reason`, `failure_reason`, `parcels_done`, `recipient`, `cod_collected_minor`, `note`; `UNIQUE(order_id, attempt)` | `(route_id, seq)`, `(order_id)`, `(day, depot_id, customer_id, driver_id, area_id, status, on_time, late_min, attempt)` (covers the reports) |
| `daily_stats` | `day`, `depot_id`, `stops`, `windowed`, `on_time`, `late_min_sum`, `failed`, `delivered`, `first_attempt_ok`, `routes`, `km_x10`; `PRIMARY KEY(day, depot_id)` | - |
| `order_events` | `order_id`, `stop_id NULL`, `at`, `kind`, `actor`, `detail` | `(order_id, at)` |
| `order_messages` | `order_id`, `at`, `channel` (sms, email), `template` (planned, outForDelivery, delayed, failed, delivered), `recipient`, `body`, `cause` | `(order_id, at)` |
| `pod_blobs` | `sha256 PRIMARY KEY`, `content_type`, `size`, `data BLOB` | - |
| `pod_files` | `stop_id`, `order_id`, `kind` (photo, document), `filename`, `sha256` (to `pod_blobs`), `uploaded_by`, `at`; `UNIQUE(stop_id, sha256)` | `(stop_id)`, `(order_id)` |
| `exceptions` | `number UNIQUE` (`EX-007311`), `kind`, `severity` (low, medium, high), `status` (open, acknowledged, resolved), `order_id NULL`, `stop_id NULL`, `route_id NULL`, `vehicle_id NULL`, `driver_id NULL`, `depot_id`, `opened_at`, `due_at`, `assigned_to NULL`, `resolved_at`, `resolved_by`, `resolution`, `note` | `(status, due_at)`, `(depot_id, status)`, `(order_id)`, `(route_id)` |
| `maintenance_plans` | `vehicle_id`, `title`, `kind` (service, cooling_unit, tachograph, tyres, inspection), `basis` (interval, calendar), `every_days NULL`, `every_km NULL` (interval), `rrule NULL`, `start_on` (calendar), `lead_days` 14, `last_done_on`, `last_done_km`, `next_due_on`, `next_due_km NULL`, `active` | `(vehicle_id)`, `(active, next_due_on)` |
| `maintenance_plan_dates` | `plan_id`, `due_on`, `PRIMARY KEY(plan_id, due_on)` (calendar plans only) | - |
| `work_orders` | `number UNIQUE` (`WO-02117`), `vehicle_id`, `plan_id NULL`, `kind` (planned, repair, inspection), `title`, `status` (open, scheduled, in_progress, done, cancelled), `due_on`, `from_on NULL`, `to_on NULL` (the days the vehicle is in the workshop), `odometer_km`, `workshop`, `labour_minor`, `parts_minor`, `currency`, `note`, `completed_at` | `(vehicle_id, from_on)`, `(status, due_on)` |
| `work_order_lines` | `work_order_id`, `pos`, `description`, `qty_x100`, `unit_minor` | `(work_order_id, pos)` |
| `imports` | `filename`, `customer_id` (the shipper), `status` (parsed, committed, discarded), `rows`, `problems`, `new_addresses`, `created_by`, `committed_at` | `(created_by, id)` |
| `import_rows` | `import_id`, `line`, `json` (the fields as text), `problems` (JSON object field to message), `order_id NULL` | `(import_id, line)` |
| `standing_orders` | `customer_id`, `address_id`, `rrule`, `start_on`, `window_from_min`, `window_to_min`, `weight_g`, `volume_l`, `parcels`, `cooled`, `price_minor`, `active`, `generated_to_on` | `(customer_id)`, `(active)` |
| `standing_order_dates` | `standing_id`, `due_on`, `order_id NULL`, `PRIMARY KEY(standing_id, due_on)` | - |

Added by depth slices in their own migrations: D1 `vehicle_checks(route_id, vehicle_id, driver_id,
at, odometer_km, items, defects, severity)` and `route_closeouts(route_id UNIQUE, at, odometer_km,
cod_expected_minor, cod_handed_minor, returned_parcels, note, closed_by)`; D6 `notes(entity,
entity_id, parent_id NULL, author_id, body, at)`.

State machines (the server refuses every other move with 409 and the code given):

- **Order** (`orderState`): `new` -> `planned` (put on a route) -> `new` (taken off);
  `planned` -> `dispatched` (its route leaves `loading`) -> `out` (route starts) -> `delivered` |
  `failed`; `failed` -> `new` (new attempt: `attempts + 1`, a new date and window) | `returned`;
  `new` | `planned` -> `on_hold` -> `new`; `new` | `planned` | `on_hold` | `failed` -> `cancelled`.
  `delivered`, `returned`, `cancelled` are final. An order put on a route that is already beyond
  `published` takes that route's order state at once (`dispatched` or `out`).
  Editing: in `new` and `on_hold` every field. In `planned`: weight, volume, parcels, window,
  cooled, tail lift, instructions and recipient may change (the route is recomputed; a new hard
  violation on a published route is 422 on that field naming the rule); `dueOn`, `addressId` and
  `depotId` are 422 on the field: "Take the order off route OSL-261215-03 first". After `planned`:
  refused (`orderLocked`).
- **Route** (`routeState`): `draft` -> `published` (needs driver, vehicle, 1+ stops, no hard
  violation: else `notFeasible`) -> `loading` (needs a free loading bay: count of `loading` routes
  of the depot and day below `loading_bays`, else `baysFull`; needs the driver's shift that day
  `confirmed`, else `shiftNotConfirmed`) -> `out` (only today or earlier; `route.execute`: the
  driver of the route or a dispatcher; D1 adds: needs today's vehicle check, else `checkMissing`)
  -> `completed` (no `pending` or `arrived` stop, else `stopsOpen`; D1 adds: needs the close-out,
  else `closeoutMissing`); `published` -> `draft`; `draft` | `published` -> `cancelled` (stops
  removed, orders back to `new`). The stop sequence may change in `draft`, `published` and
  (pending stops only) `loading` and `out`. A pickup order may be added while the route is
  `draft`, `published`, `loading` or `out`; a delivery only until the route leaves `loading`
  (the goods must be on board): else 422 naming the order.
- **Stop**: `pending` -> `arrived` -> `delivered` | `partial` | `failed`; `pending` -> `skipped`.
  Stops must be recorded in sequence unless the dispatcher has resequenced (`outOfSequence`).
  One row per attempt, and the row moves with the order: putting a pending stop on another route
  (split, move, rescue, board, day plan, `PUT stops` in draft or published) updates the same
  row's `route_id` and `seq`. `skipped` is written only when a pending stop is taken off a route
  that is `out` with no target route; in the same transaction the order goes back to `new` with
  `attempts + 1`. A new stop row always takes `attempt = orders.attempts`. `partial` (some
  parcels delivered, section 5.4) keeps the order `out` until the dispatcher resolves the rest: a
  new attempt (`new`), a return (`returned`) or a hold (`on_hold`), as after a failed stop.
- **Exception**: `open` -> `acknowledged` -> `resolved`; `open` -> `resolved`. Resolved needs a
  `resolution` code from the kind's list (section 5.4). At most one open exception per kind and
  record.
- **Work order**: `open` -> `scheduled` (needs `from_on`, `to_on`) -> `in_progress` -> `done`
  (needs `odometer_km` not below the vehicle's; updates the plan's `last_done_*` and next due);
  any but `done` -> `cancelled`. **Shift**: `planned` -> `confirmed` -> `worked`; `planned` |
  `confirmed` -> `cancelled`.

Invariants (`checkInvariants(db) []string` in `invariants.go`, F6; each has a Go test; run on the
small seed, on the full seed, and after 300 ticker steps): stop `seq` of a route is 1..n without
gaps; an order's stops have attempts 1..n without repeats; an order has at most one stop that is
`pending` or `arrived`, and `orders.route_id` names that stop's route; no driver and no vehicle is
on two routes of one day that are not `cancelled`; a route beyond `draft` had no hard violation
when it was published; `peak_g <= capacity_g` and `peak_l <= capacity_l` on routes beyond `draft`;
a `delivered` order has `delivered_at` and a `delivered` stop; `cod_collected_minor = cod_minor`
on a delivered stop of an order with cash on delivery; every open exception points at a record
that exists; `routes.stops_total` and `stops_done` equal the counts; a `daily_stats` row equals
the count over that day's stops.

Numbers, time and money rules:

- One zone: Europe/Oslo. The server loads it with `time.LoadLocation` and the file imports
  `_ "time/tzdata"` (Windows has no zone database). A local date plus minutes of the day becomes
  an instant on the server only, in one helper `localInstant(day, min)`. `GET /api/session`
  returns `zone: { offset, eras: [{ start, offset }] }` (minutes, the arguments of
  `Time.customZone`) for the years the seed covers plus two; the client never uses `Time.here`.
  The API sends instants as Unix milliseconds, dates as `YYYY-MM-DD`, windows as minutes of the day.
- **The clock.** `c.now()` everywhere. Flag `--clock <RFC 3339>` (the name all ten applications
  use for this; accepted only with `--demo`) pins the instant the server starts at; the clock
  then runs at real speed from it, and the ticker advances from it. With `--demo` and no
  `--clock`, the clock starts at 10:30 Europe/Oslo of the real date: the demo always opens
  on a working morning, with the real date, whatever the hour. Without `--demo` it is the real
  clock. `GET /api/session` and `GET /api/changes` return `now` (Unix ms); the client keeps
  `Settings.withNow` from it (section 7) and never reads the browser's clock for "today".
- Weight is whole grams, volume whole litres, distance whole metres on legs and tenths of a
  kilometre on totals, durations whole minutes. The client formats with `Format.decimal` (kg with
  one decimal, km with one decimal) and `Format.duration` (milliseconds).
- Money is NOK øre with `Money.minorDecoder Money.nok`, shown with `Table.money` / `Stat.money`.
- Geometry (no outside service), all in `geometry.go`: an address has `x_m`, `y_m` relative to
  its depot at (0, 0). `distance(a, b) = round(detour_percent * sqrt(dx*dx + dy*dy) / 100)`
  metres. Speed by leg length: under 2 000 m `speed_near_kmh`, under 10 000 m `speed_mid_kmh`,
  else `speed_far_kmh`. `driveMin = ceil(distance * 60 / (speed * 1000))`, at least 1. Integer
  arithmetic except the square root (`math.Sqrt`, rounded). One function `leg(a, b, rules)`.
- **Where an address is.** `placeAddress(db, depotID, postalCode, street) (areaID, x, y, error)`:
  the area is the depot's area whose postal range holds the code, else a field error on
  `postalCode` ("Nordfrakt does not deliver to 9990 from Oslo"); the position is the area's
  centre plus an offset inside `radius_m` computed from a SHA-256 of the lower-cased street text,
  so the same street always lands on the same spot. Used by the seed, the customer form (F21),
  the order form's new recipient address (F9) and the import (F30). No address is ever stored
  without `area_id`, `x_m`, `y_m`.

Seed (`seedDemo(store, today, size)`, COMMON 1.4; fixed generator `rand.NewPCG(20260101, 7)`):

| Table | full | small |
|---|---|---|
| depots / areas | 6 / 39 (30 urban, 9 regional) | 2 (OSL, BGO) / 7 (6 urban, 1 regional) |
| users / drivers / vehicles | 9 / 84 / 64 | 9 / 12 / 10 |
| customers / addresses | 2 400 / about 19 800 (7 800 site, 12 000 recipient) | 40 / 130 |
| routes | about 8 600 | at most 95 |
| orders | about 101 000 | about 570 |
| stops (largest) | about 105 000 | at most 600 |
| order_events (last 90 days only) | about 70 000 | 400 |
| order_messages (last 30 days only) | about 30 000 | 200 |
| shifts (26 weeks back to 14 days ahead) / absences | about 11 000 / 1 100 | 150 / 10 |
| exceptions | about 5 500 (about 30 open) | 40 (10 open) |
| pod_blobs / pod_files | 8 / about 30 000 | 8 / 60 |
| daily_stats | about 4 300 | 60 |
| maintenance plans / plan dates / work orders / lines | 250 / 600 / 1 100 / 3 300 | 16 / 20 / 20 / 50 |
| audit_log (last 60 days) / notifications | about 25 000 / 300 | 200 / 20 |

Full: about 420 000 rows, 24 months back to 14 days ahead; budget 15 s and 80 MB, measured by the
orchestrator after F4. If either is passed, cut in this order: `order_events` to 45 days,
`order_messages` to 14 days, history to 18 months (never below 75 000 stops). Small: 21 days back
to 7 days ahead, under 1 s. Vehicles by depot: OSL 20, BGO 12, TRD 10, SVG 9, KRS 7, TOS 6, each
depot with at least 2 cooled vehicles, 2 regulated trucks and 1 electric van. Drivers: OSL 26,
BGO 16, TRD 13, SVG 12, KRS 9, TOS 8. Work orders are 8-9 per vehicle and year.

How it stays realistic:

- Volume per day = growth (0.4 two years ago, linear to 1.0 today) x weekday factor (Mon 1.10,
  Tue-Thu 1.00, Fri 1.15, Sat 0.35, Sun 0) x season (20 Nov-23 Dec 1.3, July 0.7, Easter week 0.6)
  x depot share (OSL 7, BGO 4, TRD 3, SVG 3, KRS 2, TOS 2 routes on a factor-1.0 day; one of each
  depot's routes, two in OSL, is a regional truck route with 5-8 stops and 6-8.5 hours of
  driving; town routes have 12-17 stops). The history never plans more routes on a depot day
  than (vehicles in service that day - 1); the overflow moves to the next working day.
- **The days around today do not follow the weekday.** The weekday and season factors apply to
  days before `today - 2` only. `today - 2` to `today + 3` are always seeded as working days at
  factor 1.0, and today and tomorrow in OSL and BGO are the fixtures below. So the demo and the
  tests work on a Sunday (Go test: the small seed with a Sunday as today has the fixture routes).
- Customers are Pareto: the top 5 % have 45 % of the orders; pharmacies have morning windows and
  `pod_required` and a `delivery_code` (as has every order with cash on delivery: about 9 % of
  all orders; the code is drawn from the seed's generator), building suppliers heavy goods
  (200-900 kg, `needs_tail_lift` over 300 kg),
  grocers `cooled`, web shops recipient addresses in residential areas, afternoon windows and
  most of the failed deliveries.
- Outcomes: 3.5 % failed (6 % in residential areas, 5 % on Fridays), 6 % late (11 % in the
  December peak and in Tromsø from November to March) with a `late_reason`, 0.4 % damaged or
  refused. Each failure and damage has its exception; all but the last three days' are resolved
  with a believable resolution and delay. Late deliveries are not exceptions (section 5.4).
- History before `today - 2` is written arithmetically (planned and actual times from the window
  and a seeded delay), not through the planning engine, to keep the seed fast. Routes from
  `today - 2` to `today + 3` are assigned by area (one or two areas per route), their stops
  ordered by window start then distance from the depot, and their times, totals and violations
  come from `computeSchedule` (F6), so what the planner shows agrees with what is stored. The
  seed never calls `suggestRoutes` or `proposal`: later slices must not change seeded rows.
- Today is staged as it stands at 10:30 (the demo clock's start): see the fixtures. Days after
  tomorrow have unplanned orders only. Shifts of today to `today + 2` are `confirmed` except the
  fixture ones; later ones `planned`.
- Every delivered `pod_required` order of the whole history has a `pod_files` row and a recipient
  name. The 8 blobs are small PNG pictures drawn by the seed with Go's `image` and `image/png`
  (320 x 240: a door, a parcel on a step, a label, each in two tints; about 3 KiB each); many
  file rows share one blob, so 30 000 rows cost under 2 MB.
- `daily_stats` is written for every seeded day and depot from the stops.
- Calendar maintenance plans are seeded with exactly these rule texts, and their dates are
  computed in Go by month arithmetic from a `start_on` on day 1-28: `FREQ=YEARLY` (tyres: start
  15 October and a second plan starting 1 May; 1 November and 15 May in TRD and TOS) and
  `FREQ=YEARLY;INTERVAL=2` (inspection). Interval plans (service, cooling unit, tachograph) have
  `every_days` and `every_km` and no rule text. An elm-test (F26) proves `Recurrence.fromRRule`
  reads both texts and that `occurrences` gives the dates the seed wrote.
- Names: Norwegian and international people and companies with `æøå` where natural (Bjørn,
  Åse, "Fjordbygg AS", "Apotek Sjøsiden"); streets and postal codes that fit the city; text in
  English. Demo drivers Ola and Kari have a route every seeded day.

Fixtures (in both sizes, by stable identity, listed in the README; `TestSeedFixtures` finds each;
`TestDemoPreconditions` seeds seven consecutive `today` values and asserts every demo step's
precondition):

| Identity | What it is for |
|---|---|
| `OSL-<today>-01` | `out`, Ola's, vehicle a cooled van: 9 stops, 3 delivered; the next stop is `pending` with `pod_required`, cash on delivery 1 250,00 and delivery code `4821` (written by the fixture, not drawn); the stop after it is a plain delivery without a code (demo step 6, J7, J8) |
| `OSL-<today>-02` to `-04` | `out`; `-02` has a remaining stop whose `eta_at` is 25 minutes past its window, with an open `lateRisk` |
| `OSL-<today>-05` | `completed` |
| `OSL-<today>-06`, `-07` | `loading` (OSL has 3 bays, so one is free) |
| `OSL-<today>-08` to `-10` | `published`, shifts `confirmed`; `-08` is Kari's (demo step 5, J5) |
| `OSL-<today>-11` | `published`, its driver's shift today is `planned` (the `shiftNotConfirmed` refusal) |
| `OSL-<today>-12` | `draft`, no driver |
| BGO today | 2 `out`, 1 `published`, 1 `completed`, 1 `loading` (BGO has 2 bays) |
| `OSL-<tomorrow>-01`, `-02` | `published` |
| `OSL-<tomorrow>-03` | `draft` with two stops whose windows close at 09:00 placed last, so it has 2+ late stops |
| `OSL-<tomorrow>-04` | `draft`, regional truck route with `dailyDriving` (9 h 40 min of driving) and a planned break |
| `OSL-<tomorrow>-09` | `draft` on truck `TR 20001`, 38 stops in order-number order (not optimised); a Go test asserts the proposal has fewer kilometres (J4) |
| OSL tomorrow, unplanned | 45+ orders, among them `NF-100004` (900 kg, building, needs a tail lift) and `NF-100005` (`cooled`, 40 kg) |
| Vehicle `EL 10002` | electric van, 800 kg, not cooled, range 200 km, OSL, no route tomorrow (J2) |
| Vehicle `EL 10001` | interval service plan overdue by 12 days; no route tomorrow (J10, demo step 9) |
| Driver `9001` Fredrik Ledig | OSL, licence C, cold chain, no shift and no route from today to `today + 7` |
| Driver 3 Jonas Lie, driver 4 | Jonas has a `confirmed` shift today ending 22:00 and none tomorrow; driver 4 has a `planned` shift tomorrow 06:00-14:00 (moving it to Jonas breaks the rest rule: J9, demo step 7) |
| `NF-100003` | `failed` today, its `failedDelivery` exception is past due (demo step 2) |
| `NF-100006` | `failed` with 3 failed attempts: "New attempt" is refused, "Return to sender" is offered |
| `NF-100007` | delivered on the oldest seeded day, with proof, a recipient name and 4+ tracking entries |

Edge cases (COMMON 1.4), also in the README: customer `C-00001` has a name of 120 characters;
`C-00002` "Åse's Blomster & Hagesenter"; `C-00003` has every optional field empty; `C-00004` has
220 orders and 12 addresses (the record with 200+ child rows); order `NF-100001` has
`price_minor = 0`; `NF-100002` has reference `=SUM(A1:A9)`; `NF-100003` is the overdue record;
driver 9's licence expires in 5 days; user `former@fleet.test` is deactivated. A customer may
have at most 30 site addresses (422 on `addresses`), so the address rows of the form stay small.

## 4. Screens

29 routed screens in the core plan, 31 with the depth slices. Every list is a `ServerList` with
the query in the address; every screen has the states of COMMON 2.4; every page gets `Context`
(COMMON 1.15). "Std detail" = `PageHeader` (breadcrumbs, badges, actions by permission) + `Tabs` +
`RemoteView` + `DescriptionList` + record trail as `AuditLog`. "Std form" = `Form` + `Form.Spec`
+ `FormLayout` + `Submission` + `LeaveGuard`, 422 to fields, 409 to the state alert. The last
column names the slice that builds the screen.

| # | Route | Name | Built from (beyond the standard parts) | Slice |
|---|---|---|---|---|
| 1 | `/sign-in` | Sign in | `Overlay.host`, `Card`, `FormLayout`, `TextInput`, `PasswordInput`, `ListItem` (demo users) | F5 |
| 2 | `/` | Operations today | `Stat.remote`, `Chart.lineRemote`, `donutRemote`, `comboRemote`, `gaugeRemote`, `Alert.stale`, `ListItem`, `Select` (depot) | F16 |
| 3 | `/orders` | Orders | `ServerList`, `FilterBar`, `SavedViews`, `Table.bulkActions`, `Modal`, `Link` | F5, F22 |
| 4 | `/orders/new`, `/orders/:id/edit` | Order form | Std form, `Select.serverSearch` (customer), `Form.timePicker`, `Form.moneyInput`, `Form.switch`, `ConflictResolver` | F9 |
| 5 | `/orders/:id` | Order | Std detail, `Timeline`, `StateMachine` (diagram only), `Table` (attempts), `Menu`, `ConfirmDialog` | F8 |
| 6 | `/orders/import` | Import orders | `Stepper`, `UploadQueue`, `DataGrid`, `Alert`, `Progress` | F30 |
| 7 | `/customers` | Customers | `ServerList`, `FilterBar` | F21 |
| 8 | `/customers/:id` | Customer | Std detail, `Table` (addresses, orders), `Stat`, `Chart.barRemote` | F21 |
| 9 | `/customers/new`, `/customers/:id/edit` | Customer form | Std form with `Spec.rows` (site addresses), `Form.maskedInput` | F21 |
| 10 | `/plan/:date` | Day plan | `Calendar`, `Select`, `Card`, `Progress`, `Chart.bar` (stacked, horizontal), `Table` (pool), `SplitButton`, `Modal`, `Transfer`, `Compare` | F15 |
| 11 | `/routes/:id/sequence` | Sequence editor | `Splitter`, `Sortable`, `History`, `Compare`, `Diff`, `Table`, `Alert`, `Chart.scatter`, `Chart.meter` | F11, F12 |
| 12 | `/routes` | Routes | `ServerList`, `FilterBar` | F10 |
| 13 | `/routes/:id` | Route | Std detail, `Table` (stops, client mode with footers), `StateMachine`, `Chart.scatter`, `Stat.row` | F10 |
| 14 | `/dispatch/:date` | Dispatch board | `Kanban` (two boards in `Tabs`), `Drawer`, `ContextMenu`, `Select` | F17 |
| 15 | `/exceptions`, `/exceptions/:id` | Exception queue | `WorkQueue`, `SegmentedControl`, `Radio`, `DatePicker`, `TimePicker`, `Select`, `TextArea` | F14 |
| 16 | `/schedule` | Shift schedule | `TimeGrid` with `resources`, `Calendar`, `Pagination`, `Drawer`, `ConfirmDialog` (D4: `ToggleGroup`, `Table`) | F24 |
| 17 | `/drivers` | Drivers | `ServerList`, `Avatar` | F23 |
| 18 | `/drivers/:id` | Driver | Std detail, `Chart.meter`, `Table`, `Calendar` (absences), `Modal` | F23 |
| 19 | `/drivers/new`, `/drivers/:id/edit` | Driver form | Std form, `Validate.norwegianPhone` | F23 |
| 20 | `/vehicles` | Vehicles | `ServerList`, `Badge` | F5, F25 |
| 21 | `/vehicles/:id` | Vehicle | Std detail, `Table` (plans, work orders), `Stat`, `Chart.barRemote` | F25 |
| 22 | `/vehicles/new`, `/vehicles/:id/edit` | Vehicle form | Std form, `Form.numberInput`, `Form.switch` | F25 |
| 23 | `/maintenance` | Maintenance | `Stat.remote`, `Tabs`, `Table`, `ServerList`, `Drawer` + `NumberInput` / `RecurrencePicker` (plan) | F26, F27 |
| 24 | `/work-orders/:id`, `/work-orders/new`, `/work-orders/:id/edit` | Work order | Std detail + Std form with `Spec.rows` (lines), `Money.sum` | F27 |
| 25 | `/reports/on-time` | On-time report | `DateRangePicker`, `SegmentedControl`, `Chart.lineRemote`, `Table` (footers), `Link` | F28 |
| 26 | `/reports/failures` | Failed deliveries | `DateRangePicker`, `Chart.barRemote`, `Chart.heatmapRemote`, `Table` (footers) | F28 |
| 27 | `/my-route`, `/my-route/stops/:id` | Run sheet (driver) | `ListItem`, `Card`, `Button` (large), `UploadQueue`, `Radio`, `MoneyInput`, `NumberInput`, `PinInput` (delivery code), `ConfirmDialog` | F13 |
| 28 | `/audit` | Audit log | `ServerList`, `Drawer`, `Diff` | F29 |
| 29 | `/admin/users`, `/admin/roles`, `/admin/rules` | Administration | `Table`, `Modal`, `PermissionMatrix`, `MultiSelect`, `DescriptionList` | F29 |
| 30 | `/reports/utilisation` | Utilisation and cost | `DateRangePicker`, `Chart.barRemote`, `Table.money` | D5 |
| 31 | `/my-route/check`, `/my-route/close-out` | Vehicle check and close-out | `CheckboxGroup`, `NumberInput`, `TextArea`, `MoneyInput` | D1 |

Also routed, small: `/settings` (F5, completed in F31), `/search` (F32),
`/print/delivery-note/:orderId` (F8), `/print/run-sheet/:routeId` (F10),
`/print/run-sheets/:date/:depot` (F15), Not found and No access (F5).

Rules for every screen: a link to a server file (CSV export, proof file, template) is
`Link.view [...] (Link.internal url)` on an address under `/api/`, and Main loads such an address
with `Browser.Navigation.load` (section 7), so the browser downloads it and the page stays.
`Link.download` is not used for this: it puts the content in the link and asks the server
nothing. A "Print" control is `Button.view [ Button.href (Link.internal printUrl), Button.newTab ]`.

Notes per screen:

2. **Operations today.** Six tiles (orders due today, on-time rate today with change against the
   same weekday last week, routes out / total, open exceptions past due, unplanned for tomorrow,
   vehicles in workshop), each its own `Remote` and retry, from `/dashboard/tiles`. Charts:
   on-time rate 30 days (`Chart.lineRemote` with the dates in `Chart.byDate`), orders today by
   status (donut, `onSelect` opens the list filtered), stops per hour planned against done
   (combo), on-time today against the target (`Chart.gaugeRemote` with `thresholds` at the
   target and 5 points under it). A second tile row: on-time this week against the target,
   first-attempt rate 30 days, cost per stop this month (`Stat.money`). A list of the five routes
   most at risk (late-risk stops, minutes behind), each a link to the route. Depot picker narrows
   all. Empty depot day: "No routes today in Tromsø" with a link to the plan. A dispatcher nods
   at: the rate is by stops with a time window, not by orders, and the tile says "214 of 231 stops".
3. **Orders.** Columns: number, customer, due date and window, status, priority, weight, city,
   depot, so that the status is read at 1280 px without scrolling sideways. Sortable: number, customer, due date, status. Without a date filter the server
   answers the orders due in the last 90 days or later (6.2), and the screen says so in a line
   under the toolbar, built from the answer's `windowDays` and `windowFrom`: "1 204 orders due
   since 14 Sep 2026 (the last 90 days and ahead). All dates". The count in that line is the
   answer's `total`; "All dates" puts `window=all` in the address and the line then reads "101 233
   orders, all dates"; with a date filter the line is the plain count. The routes list (screen
   12) has the same line. Quick filters
   "Unplanned", "Due today", "Failed", "On hold". Saved views with layout (F22). Bulk on the
   selection or on all matching (F22): set due date, set priority, put on hold, cancel
   (`ConfirmDialog` with the count and `typeToConfirm` above 50), export. Row menu: open, edit,
   duplicate. Empty: "No orders match" with clear; first use: "Create an order or import a CSV
   file". Keys: `n` new, `/` search, Enter opens the focused row.
4. **Order form.** Sections: customer and address (address `Select` of the chosen customer's
   site addresses, or "New recipient address": name, phone, street, postal code, placed by the
   server with `placeAddress`); service and goods; date and window (two `Spec.time` with a
   `Spec.check` "to is after from", at least 30 minutes); money (price, cash on delivery);
   requirements (cooled, tail lift, proof required, delivery code required: a `Form.switch`,
   switched on when the chosen customer is a pharmacy or cash on delivery is above zero, and
   free to change; the server draws the code, the form never shows or takes one); notes.
   Choosing a customer preselects the address and window of that customer's latest order. Server-only rules land on fields: postal
   code outside the depot's areas, due date in the past, window outside the depot's opening
   hours, weight above the largest active vehicle of the depot, the planned-order rules of
   section 3. The 409 path shows `ConflictResolver` (base, yours, theirs as text) and never
   drops the draft. "Duplicate" on the order page opens this form filled in for the next day.
5. **Order.** Tabs: Overview (facts, goods, money, recipient, current route and stop with
   planned and estimated arrival; "Delivery code 4821" for a person with `order.write`, who may
   read it to a recipient on the phone, and "Delivery code required" without the digits for
   everyone else), Tracking (`Timeline`, newest first, with actor: built by the
   server from the order's and stops' timestamps merged with `order_events`, so an order of any
   age has a history), Attempts (one row per stop with outcome, reason, late minutes, link to
   the route), Proof (files with name, size, who and when; images shown; download), Messages
   (heading "Messages to the recipient (demo: recorded, not sent)": time, channel, text),
   Exceptions, History (`AuditLog` with `Diff`; a sentence for a role without `audit.read`). `StateMachine` draws the order's states with the
   current one marked, without `onTransition`: several order moves follow the route or need
   input, so the actions are buttons in the `PageHeader`: edit, duplicate, hold, release, cancel,
   new attempt, print delivery note. Hold and release show a toast with `Toast.action` "Undo".
6. **Import orders.** Section 5.6.
8. **Customer.** Tiles: orders in 90 days, on-time rate, failed rate, revenue (`Stat.money`);
   orders per week for 26 weeks (bar); site addresses with usage counts; recipient addresses as a
   paged table; orders; standing orders (D3).
10. **Day plan.** Section 5.1. Header: date (previous, next, `Calendar` in a `Popover` with a
    count marker per day of unplanned orders), depot. Left: route cards for the day (code,
    driver, vehicle, status badge, stops, two load bars: `Progress.view` with `value`, `tone`
    by `Load.tone` and `valueText` "640 of 800 kg", and the same for litres; kilometres, end
    time, violation and lateness badges), and above the cards one `Chart.bar` (`stacked`,
    `horizontal`; categories = route codes; series = driving, service, waiting, break minutes;
    the value axis ends at `max_shift_min`; `onSelect` opens the route): it answers "which route
    has room". Right: the unplanned pool as a client-mode `Table` with selection and `footerSum`
    on weight. Actions: Build draft routes, Publish all feasible, New route, Add selected to a
    route, Move stops (on a card), Print all run sheets. Empty pool: "Everything due this day is
    planned." Forbidden for another depot: cards are read-only with the depot rule in the tooltip.
11. **Sequence editor.** Section 5.1. A `Splitter`: stops as a `Sortable` list (each item:
    sequence, customer, city, window, planned arrival, slack or late badge, weight), beside the
    feasibility panel (totals, load, driving time against the limit as `Chart.meter` for a
    regulated vehicle, the violation list, the schematic). Undo and redo (`History.controls`,
    Mod+Z). Unsaved changes are guarded by `LeaveGuard`.
13. **Route.** Stops table with planned, estimated and actual arrival, on-time badge, footers
    for weight and counts; tiles for kilometres, driving, service, waiting and break time;
    `StateMachine` with `onTransition`, given a machine built by `RouteState.machine status can`
    that holds only the moves the person has the permission for: an event opens the
    `ConfirmDialog` for that move and never posts directly; violations as an `Alert` list;
    other actions in the header (edit driver and vehicle, sequence, move stops, cancel, print run
    sheet); schematic; trail. D2 adds "not yet seen by the driver"; D1 adds the close-out card.
14. **Dispatch board.** Section 5.2.
15. **Exception queue.** Section 5.4.
16. **Shift schedule.** Section 5.3.
18. **Driver.** Licence and expiry (a warning badge inside 30 days), hours this week and the
    four-week average against the contract (`Chart.meter` with thresholds); for a driver with
    licence C1 or higher, driving minutes this week against 56 hours, else the text "Not subject
    to driving-time rules"; shifts and routes; absences marked on a `Calendar`; on-time rate;
    action "Register absence" (section 5.3).
21. **Vehicle.** Tabs: Overview (capacity, range, tail lift, licence needed, costs), Maintenance
    (plans with next due by time and by distance, whichever comes first, and the reason), Work
    orders, Use (kilometres and load per week as a bar chart, days in the workshop), History.
23. **Maintenance.** Section 5.6. The mechanic's landing page.
25-26. **Reports.** A period (presets 30 days, quarter, year), a depot and a grouping; the chart
    and the table come from one answer, so they agree; the table's footer equals the headline
    tile; `Chart.onSelect` drills into the orders list with the same filter; server CSV export.
    On-time: grouping day, week, month, customer, driver, area; late minutes by `late_reason`.
    Failed deliveries: headline first-attempt rate (orders delivered on attempt 1 / orders
    delivered or failed); failures by reason (bar); failure rate by area and weekday (heat map,
    areas x 6 weekdays); table by customer or area with attempts per delivered order.
27. **Run sheet.** Sections 5.4 and 5.5, the driver's side: built for 390 px, always comfortable
    density, large buttons, one stop per screen, works with keys too. A stop shows the access
    note first, then instructions, parcels and weight, cash to collect, recipient and the phone
    number as `Link.external "tel:..."` (plain text when that returns `Nothing`). On an order
    with a delivery code the Delivered outcome shows a `PinInput` of four digits ("Code from the
    recipient"); Deliver is disabled until `PinInput.isComplete`.
28. **Audit log.** Filters: entity, user, action, period, text; a row opens a `Drawer` with the
    `Diff` of `detail.changes`. Export.
29. **Administration.** Users: create, change role, depots (`MultiSelect`), link to a driver,
    deactivate, set a new password. Roles: the table of section 2 as a read-only
    `PermissionMatrix` (no `onChange`), with a note that roles are fixed in this version. Rules:
    the planning rules with the legal source of each limit in a hint, and the depots with
    opening hours, cut-off and loading bays, as `DescriptionList`s (read-only by decision).

## 5. Signature features

### 5.1 Route building with live feasibility (screens 10, 11)

Behaviour: the dispatcher composes a route from the day's unplanned orders and orders the stops.
After every change the route is recomputed by the server and shown: arrival and departure per
stop, slack before the window closes or minutes late, waiting, the legal break, load profile,
totals, and a list of violations, each naming a rule and the stop.

Server rule, `computeSchedule(in PlanInput) Plan` in `plan.go` (pure, no database;
`loadPlanInput(db, routeID)` gathers the input, including the driver's other driving minutes of
the ISO week and of the fortnight): start at `departs_at` (default: shift start + `loading_min`,
else 07:00). For each stop in order: `leg` from the previous point; on a `regulated` vehicle, if
driving minutes since the last break plus this leg exceed `max_continuous_drive_min`, add a break
of `break_min` before the leg; arrival = time + drive; if arrival is before the window opens, wait
until it opens; service = the address's `service_min` (else `service_base_min`) +
`service_per_50kg_min` per started 50 kg, at most 30; late = `max(0, arrival - window end -
on_time_tolerance_min)`. Last leg back to the depot. Load: starts as the sum of delivery weights
and volumes, a delivery lowers it and a pickup raises it; the peak counts. Violations:

| Code | Kind | When |
|---|---|---|
| `capacityWeight`, `capacityVolume` | hard | peak above the vehicle's capacity |
| `licence` | hard | driver's licence rank (B < C1 < C < CE) below the vehicle's `min_licence`, or expired on the day |
| `coldChain` | hard | a `cooled` order on a vehicle that is not `cooled`, or a driver without `cold_chain` |
| `tailLift` | hard | an order with `needs_tail_lift` on a vehicle without `tail_lift` |
| `range` | hard | planned kilometres above `range_percent` of the vehicle's `range_km` |
| `dailyDriving` | hard | regulated vehicle: driving minutes above `max_daily_drive_min` |
| `weeklyDriving` | hard | regulated vehicle: this route plus the driver's other regulated routes above `max_weekly_drive_min` in the ISO week or `max_fortnight_drive_min` in two weeks |
| `shiftLength` | hard | departure to return above `max_shift_min`, or outside the linked shift by more than 15 minutes (every vehicle) |
| `vehicleUnavailable` | hard | vehicle `workshop` or `retired`, or a work order with `from_on <= day <= to_on` that is not cancelled |
| `driverUnavailable` | hard | driver inactive or absent that day |
| `doubleBooked` | hard | driver or vehicle on another route of the day that is not cancelled |
| `late` | soft | a stop arrives after its window (per stop, with minutes) |
| `longWait` | soft | waiting at a stop above `long_wait_min` |
| `depotClosed` | soft | return after the depot closes |

Why the driving rules are limited to regulated vehicles: the EU rules (4.5 hours then 45 minutes,
9 hours a day, 56 hours a week, 90 in two weeks) apply above 3.5 tonnes. A town van drives 2-3
hours a day and never meets them; the seeded regional truck routes do, so breaks and
`dailyDriving` are visible in the demo (fixture `OSL-<tomorrow>-04`).

A draft may be saved with hard violations; publishing is refused (`notFeasible`). Writes:

- `PUT /api/routes/{id}/stops` takes the whole sequence (`orderIds`), so reorder, add and remove
  in the editor are one idempotent call.
- `POST /api/routes/{id}/stops/insert { version, orderId, position? }`: one order onto a route.
  Without `position` the server uses `insertBest(route, order)` (F12): the position after the
  recorded stops with the lowest added lateness, then the fewest added minutes. The answer
  carries `{ route, position, addedMin, lateStops }`.
- `POST /api/routes/{id}/stops/remove { version, orderId }`: off the route (the stop rule of
  section 3 decides between deleting the pending row and `skipped`).
- `POST /api/routes/{id}/split { version, orderIds, toRouteId }`: pending stops to another route
  of the same depot and day, each at its best position; one transaction, both routes recomputed,
  refused with the rule when the target would get a hard violation.
- `GET /api/routes/{id}/preview?orders=..&driver=..&vehicle=..` computes without writing; with
  `&moveTo=<routeId>&moved=..` it answers both routes before and after.
- `GET /api/routes/{id}/proposal` returns a better order: recorded stops stay; the rest start as
  nearest-neighbour from the last fixed point and are improved by 2-opt (at most 2 000 swaps, at
  most 60 stops) on the objective `1000 x late minutes + driving minutes + 100 000 per hard
  violation`; deterministic.
- `POST /api/plan/{date}/suggest { depotId }` builds draft routes: unplanned orders sorted by
  angle around the depot (regional areas each form their own group), filled into the available
  vehicles (largest first; cooled orders into cooled vehicles, tail-lift orders into vehicles
  with one, regional groups into regulated trucks, electric vans only inside their range) until
  weight, volume or 16 stops is reached, a driver with a fitting licence and a shift that day
  attached, then each route ordered as in `proposal`. It answers the routes and what stayed
  unplanned with a reason per order.
- `POST /api/plan/{date}/publish { depotId }` publishes every draft of the day without a hard
  violation and answers `{ published: [code], skipped: [{ code, reason }] }`.

UI and why it is feasible: `Sortable` (`reorder`, `moveButtons`, keyboard) holds the order;
`History.record` after each reorder, add and remove gives undo; the client calls `preview` after
each change with a generation counter and draws the answer (`Remote.refresh` keeps the old plan
visible); the proposal is shown in a `Modal` with `Compare` (kilometres, driving, late stops,
end time; `onlyDifferences`) and a `Diff.lines` of the two stop orders; adding is a row action in
the pool `Table`; removing is a button on the item. No drag between the pool and the route
(`Sortable` is one list): stated in FINDINGS. A 409 on save (someone else changed the route)
shows an `Alert` with "Load theirs" and "Save mine over theirs" (which sends the new version).

Moving stops between two routes (`Ui/MoveStops.elm`, F12; opened from a route card in the day
plan and from the route page; reused unchanged as the rescue dialog in D2): a `Modal` with a
target route `Select` (free capacity and slack in `withMeta`), a `Transfer` of this route's
pending stops, and under it a `Compare` of both routes before and after (stops, kilometres, end
time, late stops, load percent) from the two-route `preview`; Confirm sends `split`.

The schematic (`Ui/Schematic.elm`, F10; used by screens 11 and 13): `Chart.scatter` with the
stops at their `x_m`, `y_m` in kilometres. The server returns `extentKm` (the largest |x| or |y|
of the depot's areas the route touches, rounded up to 5) and the chart sets `xMin = yMin =
-extent`, `xMax = yMax = extent` and equal `width` and `height`, so distances are not distorted.
Series: Depot, Done, Remaining, Late (`pointTone Danger`), and Path: small points interpolated
along each straight leg (spacing = route length / 220, so the whole chart stays under 300
points), which draws the route as a dotted trail. `pointLabel` (sequence and customer) is read in
the tooltip and the chart's data table, not on the canvas, so the order is read from the list
beside it. (`Chart.joined` draws the line since F10); pure function `Schematic.points` has
an elm-test (point cap, leg end points exact).

### 5.2 Dispatch board (screen 14)

Board A "Routes by status" for one day and depot: columns Draft, Published, Loading, Out,
Completed. A card is a route (code, driver, plate, stops done / total, minutes ahead or behind,
load percent, late-risk badge). The Loading column has `Kanban.withLimit (Kanban.limit
depot.loading_bays)`. With a limit the board itself keeps a card out of a full column: the keys
pass over it and the "Move to" panel does not offer it, so `baysFull` is reached through the API
only (Go test, and the browser case asks the API directly). A move is a status change:
`Kanban.move` gives source and target, the client applies it with `applyMove` (an `Err` is shown
with `Kanban.problemText`), posts `/api/routes/{id}/status` and shows `Kanban.saves`; a refusal
the board cannot foresee (`notFeasible`, `shiftNotConfirmed`, `stopsOpen`, `checkMissing`, or a
move the state machine does not have) puts the columns back and shows the server's message in a
toast and on the card. `onOpen` opens a `Drawer` with the route summary and its actions. The
board refreshes on `/api/changes`, so it is also the live view of the day (there is no separate
live page).

Board B "Today's unassigned" answers the job the day plan does not: placing same-day work on
routes that are already moving. Columns: Unassigned (the day's unplanned and skipped orders) and
one per route of the day that can still take work (draft to out), the column title carrying free
capacity and slack as text ("OSL-03 - 412 kg free - 25 min slack"). A card is an order. Each
move is one request: Unassigned to a route is `stops/insert` without a position; route to route
is `split` with one order; route to Unassigned is `stops/remove`. The server places the stop
with `insertBest`, the columns are redrawn from the answer, and the toast says "Inserted as stop
7, +6 min, 0 late" with Undo (`Toast.action`, calls `stops/remove`). A refusal names the rule
(hard violation, or a delivery onto a route that has left loading). A help line says: "A stop is
placed where it adds least lateness. Reorder in the sequence editor."

`Kanban` has no drag gesture: cards move with the "Move to" panel and the keyboard, which is also
what the demo shows; "drag to assign" from the domain brief is delivered as "move to assign".
Columns show 50 cards then "Show 50 more"; a depot day has at most 19 routes.

### 5.3 Shift schedule with working-time rules (screen 16)

`TimeGrid` with drivers as `resources`, `TimeGrid.day` and `slotMinutes 30`, `hours { from = 5,
to = 23 }`, eight drivers per page (`Pagination`) inside one depot, so 8 x 36 = 288 cells.
The page opens on the depot of the dispatcher.
Events: shifts (`detail` = vehicle plate and route code; `tone` by kind; `tentative` while
`planned`), absences as `locked` `AllDay` events. `resourceWorkingHours` shades the hours outside
each driver's usual day. The grid gets the application's settings, whose `now` and zone come
from the server (section 7), so the now line and today are right.

Gestures (`TimeGrid.change`): move in time or to another driver and resize are drawn `pending`
and saved at once; a refusal drops the draft (the event springs back) and shows the rule in a
toast. A create gesture (`changeEvent` is `Nothing`; a mouse click on an empty slot is already
one, of a single slot) is not saved: it is drawn `pending` and opens the shift `Drawer` with the
start from the gesture and the end = start + 8 hours (or the dragged length when over 2 hours);
Save posts, Cancel drops the draft. Keyboard create is Enter, Shift+Down to extend, Enter
(`website/TIMEGRID.md`, the keyboard section: on the lane's reading list). A `Calendar` beside
the grid picks the day and marks days with unconfirmed shifts. "Confirm shifts" confirms every
planned shift of the depot from the shown day to 6 days after (`POST /api/shifts/confirm`) and
reports how many were confirmed and which were skipped and why: without it the first move to
Loading of a day fails on `shiftNotConfirmed`.

Server rules on create and change (`shifts.go`, one function `checkShift`), each a 422 on
`startsAt`/`endsAt`/`driverId`/`vehicleId` with its message: ends after it starts and is at most
`max_shift_min`; no overlap with another shift of the driver that is not cancelled; at least
`min_rest_min` between two shifts of the driver (`restTooShort`); not inside an absence; planned
minutes of the ISO week at most `max_week_work_min` (`weekTooLong`); the vehicle is not on
another overlapping shift or another driver's open route, not in the workshop that day and fits the driver's licence; a `worked`
shift cannot change. A shift with an open route has the route's vehicle: it follows the route
(`shift_vehicle.go`), and a change of the shift alone is refused. The grid never decides: it only reports the gesture.

Absences (F23): "Register absence" on the driver page opens a `Modal` with `Calendar.initRange`,
kind and note. Before saving, `GET /api/absences/impact` lists what is hit, and the
`ConfirmDialog` shows it in `consequences` ("2 shifts are cancelled", "Route OSL-261215-03 loses
its driver"). Saving cancels the shifts, takes the driver off draft routes, and opens
`driverAbsent` for each published or loading route.

Depth slice D4 adds: a "Week" view, a client-mode `Table` with one row per driver, seven `custom`
day columns ("07:00-15:30", an absence badge, or empty), a column "hours / contract" with a tone,
and a `footer` per day of shifts against routes planned ("12 of 14 covered"); a cell opens the
day grid at that driver. A "By vehicle" view: resources are vehicles, events are the day's routes
(`departs_at` to `planned_end_at`, title = code, detail = driver and stops, tone by status) and
workshop days as `locked` all-day events; moving a route to another vehicle column sends
`PUT /api/routes/{id}` with the new `vehicleId` and springs back with the rule on refusal.
"Copy last week" with a list of what was skipped and why. A single driver's week on the grid is
not built: the Week table replaces it.

### 5.4 Execution, late risk and exceptions (screens 15, 27)

Driver side: `/my-route` shows today's route with the next stop on top. Arrive
(`POST /api/stops/{id}/arrive`), then one outcome (`POST /api/stops/{id}/complete`):

- Delivered. A pickup stop is marked as one and asks for the parcels collected; the driver counts what is there, so it has
  no "partly" (its results are Collected and Not collected).
- Partly delivered (`partial`): needs `parcelsDone` below the order's `parcels` and a reason
  (`damaged` or `refused`); opens an exception of that kind for the rest. Cash on delivery is
  asked for here too and may be less than the amount, since the parcels delivered may be paid for.
- Failed: needs a reason (`nobodyHome`, `refused`, `wrongAddress`, `damaged`, `noAccess`,
  `other` + note).

A stop completed more than `late_reason_min` after its window asks the driver for a late reason
(`traffic`, `previousStop`, `loading`, `weather`, `other`; `previousStop` when none is given). A
late delivery is a fact on the stop and a row in the on-time report, not a task in the queue:
nobody should have to close ten of them a day by typing a note. Every recording recomputes the
route from the actual departure: `eta_at` of the remaining stops moves (`reproject` in
`plan.go`, F13), and a remaining stop whose estimate passes its window opens `lateRisk` once.
Each recording recomputes the day's `daily_stats` row.

Exceptions are opened by `openException(db, kind, refs, now)` in `exceptions.go` (F7), in the
same transaction as their cause. It gives the number, the severity and `due_at` by this table
and keeps at most one open per kind and record:

| Kind | Severity | Opened when | `due_at` |
|---|---|---|---|
| `failedDelivery` | high for `critical`, `express` or `cooled` orders, else medium | a stop fails (other reasons than the two below) | the depot's cut-off that day (`cutoff_min`), or now + `exception_failed_min` when the order is `cooled` or `critical` or the cut-off has passed |
| `addressProblem` | medium | a stop fails with `wrongAddress` | as `failedDelivery` |
| `damaged`, `refused` | medium | a stop fails or is partly delivered with that reason | as `failedDelivery` |
| `lateRisk` | medium | a remaining stop's estimate passes its window | the stop's window end |
| `vehicleBreakdown` | high | reported on a route that is out (D2; D1: an unsafe defect at the vehicle check) | now + `exception_urgent_min` |
| `driverAbsent` | high | an absence is entered for a driver with a published or loading route | now + `exception_urgent_min` when the route is today, else today's cut-off |
| `vehicleUnavailable` | medium | a work order is scheduled over a day on which the vehicle has a published route | today's cut-off |
| `missingProof` | low | a proof file is deleted after the stop was completed | end of the next working day |
| `parcelsMissing` | medium | a pickup is recorded with fewer parcels collected than ordered | as `failedDelivery` |
| `cashDifference` (D1) | medium | cash handed in differs from cash collected | the next day's cut-off |

Dispatcher side: a `WorkQueue` of open exceptions for the user's depots, most urgent first
(past due, then severity, then `due_at`); the title carries severity and kind as text ("High -
Failed delivery - NF-104211") because queue rows are plain strings. The detail pane shows the
order, stop and route facts, the recipient's phone, the clock ("due in 12 min" / "18 min over")
and the resolutions of the kind:

| Kind | Resolutions (each is one request that also resolves the exception) |
|---|---|
| `failedDelivery`, `refused`, `damaged`, `addressProblem` | `newAttempt` (date + window; order back to `new`, `attempts + 1`; refused with the reason when `max_attempts` stops of the order are recorded, failed or partly delivered, and the form then preselects the next one; the same choices are open for the rest of a partial delivery), `returnToSender` (order `returned`), `hold` (order `on_hold` with a note) |
| `lateRisk` | `resequence` (a link to the sequence editor; the exception resolves itself when the stop's estimate is back inside its window, and also when the driver reaches the stop or the stop leaves the route, since there is then nothing to decide), `moveStop` (to another route of the day that can take it: `split` with one order), `informRecipient` (shows the generated delay message, records it in `order_messages`) |
| `vehicleBreakdown`, `driverAbsent`, `vehicleUnavailable` | `reassign` (another driver and/or vehicle on the route, checked by the engine; on a route that is out it applies to the remaining stops), `cancelRoute` (draft or published only); D2 adds `rescue` (the Move stops dialog) |
| `missingProof`, `cashDifference`, `parcelsMissing` | `noted` (note required), `credit` (note + amount; recorded on the order event) |

After a resolution the queue selects the next item (`WorkQueue.setSelected`). "Acknowledge all
shown" above the queue acknowledges the low and medium items of the current filter in one
request. Keys: the queue's own j/k, arrows, Home and End move inside the list; the application
adds `a` acknowledge and `r`, which moves to the resolutions without carrying one out, on this page. Feasible because the queue, its keys
and the pane are `WorkQueue`; the forms inside the pane are the app's.

Messages to the recipient (`recipient.go`, F7): `recordMessage(db, order, template, now)` writes
one `order_messages` row in the order's `language` in the transaction of its cause: route
published (`planned`: "arrives tomorrow 08:00-12:00"), route out (`outForDelivery` with the
estimate rounded to a 30-minute band; on an order with a delivery code both of these end "Your
code is 4821. Give it to the driver."), estimate moved by more than 15 minutes since the last
message (`delayed`, at most one per stop per 30 minutes), `failed` (with the new attempt when
there is one), `delivered` (with the recipient's name). Templates are Go constants in both
languages. Nothing is sent; the order's Messages tab and the README say so.

Depth D2 adds: "Report a problem" on the run sheet (breakdown, accident, cannot continue; note)
and on the route page for the dispatcher, opening `vehicleBreakdown`; the `rescue` resolution;
when a route that is out changes, an `Alert` on the run sheet "Your route changed: stop 7 is now
before stop 5" until the driver presses Seen; a recording that fails on the network is kept as
"waiting to send" with its Idempotency-Key and sent again on the next successful request.

### 5.5 Proof of delivery (screens 5, 27; print)

A stop accepts up to four files (JPEG, PNG or PDF, at most 5 MiB each), sent as multipart with
`Http.track` progress, cancel and retry, one Idempotency-Key per file (`website/RECIPES.md`
recipe 9). Multipart does not fit the JSON rule of COMMON 1.8 (a hash of the raw body fails: a
browser writes a new boundary on every attempt), so uploads go through COMMON 1.8's wrapper
`s.upload(permission, maxBytes, handler)`: it accepts `multipart/form-data`, reads the single
part `file`, and uses SHA-256(file bytes + file name + the other form fields) as the body hash,
so a retry with the same key replays and a different file with the same key is 422. The server
checks the content by its first bytes, stores the bytes once in `pod_blobs` and a row in
`pod_files`, and refuses the same content twice on one stop. Rules on Deliver, in one
transaction: an order with `pod_required` needs at least one file and a recipient name
(`podRequired`, 409); an order with `cod_minor > 0` needs `codCollectedMinor` equal to it (422 on
that field); an order with a `delivery_code` needs `deliveryCode` equal to it on `delivered`
and `partial` (422 on `deliveryCode`: "The code does not match. Ask the recipient to read it
again, or call dispatch"; each refusal writes an order event `codeRefused`; a failed outcome
needs no code); delivered sets `on_time` and `late_min` against the window. A driver may delete a
file until the stop is completed; afterwards only a manager may, which opens `missingProof`. The
order's Proof tab lists the files (name, size with `Format.bytes`, who, when), shows images with
a plain `Html.img` on `/api/files/{id}` (the documented way) and links downloads.
`/print/delivery-note/:orderId` prints the note with recipient, time, outcome, cash collected and
the file list; `/print/run-sheet/:id` prints the loading list in reverse stop order (last stop
loaded first), which is how a van is loaded, with recipient and phone per stop;
`/print/run-sheets/:date/:depot` prints all the day's run sheets with a page break per route
(`.print-row`, `.print-page` in `print.css`). No signature pad exists in Klar: a typed recipient
name plus a photo is the proof.

The delivery code is the second proof, for goods that must reach the right person (medicines,
cash on delivery). The server draws four digits (`crypto/rand`; the seed uses its own generator)
when an order is created or edited with `codeRequired`, stores them in `orders.delivery_code`
and writes them into the recipient's `planned` and `outForDelivery` messages (5.4). The driver
never receives the code: `GET /api/my/route` and the print views carry only `codeRequired`. On
the stop screen the driver types what the recipient reads out into a `PinInput`
(`PinInput.init "stop-code" |> PinInput.setLength 4`, kind `digits`, so a phone shows the number
keyboard and a pasted code fills the boxes); the server compares on Deliver. After a 422 the page
shows the server's message with `PinInput.error`, empties the boxes with `PinInput.clear` and
puts focus back in the first with `Klar.focus "stop-code"`. A recipient who has lost the message
calls dispatch, or the driver does: the order page shows the code to a person with
`order.write`. There is no lock after wrong tries (a stated simplification; the refusals are in
the order's Tracking).

### 5.6 Maintenance by time or distance, and CSV import (screens 23, 24, 6)

Maintenance plans are of two kinds, because workshops measure service from the last service, and
only a few duties from the calendar:

- **Interval plans** (service, cooling unit, tachograph): `every_days` and/or `every_km` since
  the last completed work. `next_due_on = last_done_on + every_days`, `next_due_km =
  last_done_km + every_km`, computed in Go; whichever comes first is due, and the list says which
  and how far ("in 9 days" / "1 240 km left" / "overdue 12 days"). A service done late moves the
  next one later; a service done early moves it earlier. The form is two `NumberInput`s.
- **Calendar plans** (tyre change on two fixed dates a year, periodic inspection): a
  `RecurrencePicker`, stored as `Recurrence.toRRule`. `Klar.Recurrence` has no Go twin, so on save
  the client sends the rule text and the dates of the next 5 years (`Recurrence.between`, at most
  60); the server stores both and validates the dates (ascending, not before `start_on`).
  `next_due_on` is the first stored date after `last_done_on`. The form asks for the first day;
  the choices of the picker follow it. The Due tab warns when a plan has
  fewer than 3 dates left ("Open and save the plan to extend it").

`/maintenance` has a tile row (`Stat.remote`: overdue plans, due in 14 days, vehicles in the
workshop today, work orders in progress; each `onClick` filters the table) and tabs Due (plans
inside `lead_days` or 1 500 km, and overdue) and Work orders (`ServerList`); D6 adds a Calendar
tab (`Calendar.setMonths 2` with `count` markers per due day and `dot` for booked workshop days).
A work order has cost lines (`Spec.rows`: description, quantity, unit price; totals with
`Money.sum`), and when it is `scheduled` its days take the vehicle out of planning
(`vehicleUnavailable` in 5.1; published routes of those days with that vehicle open the
`vehicleUnavailable` exception). Completing it with the odometer moves the plan forward. Cancelling
asks first. "New work order" is on this page and on the vehicle.
Completing a route adds its kilometres to the vehicle's odometer (the planned kilometres until
D1, then end odometer minus start odometer), which is what makes distance plans come due.

Depth D1 (route start and close-out) connects the driver and the workshop: before `out`, the
driver ticks a vehicle check of 8 items, types the odometer and may describe a defect; a defect
marked "not safe to drive" refuses the start, opens `vehicleBreakdown` and creates a repair work
order the mechanic sees. At return the close-out takes the odometer, the cash handed in against
the cash collected, and a tick per failed parcel brought back; a cash difference opens
`cashDifference`.

Import (F30): step 1 choose the shipper (customer) and a file (`UploadQueue`, `.csv`, at most
2 MiB, 2 000 rows; a template is downloadable in a `;` Norwegian and a `,` English variant by
the request's language). The server parses it: separator `,` or `;` detected, UTF-8 with or
without byte order mark, header names in English or Norwegian; weight in kilograms with a comma
or a dot as the decimal sign; dates as `YYYY-MM-DD` or `DD.MM.YYYY`; times as `HH:MM` or `HH.MM`;
a value such as `1.234` for a weight is refused as unclear with a message that says how to write
it (the same rule as Klar's number field). Rows carry recipient name, phone, street, postal
code, date, window, goods. An address that matches one of the shipper's (street + postal code)
is used; an unknown one is placed with `placeAddress` and created as a `recipient` address at
commit; a postal code outside the depot's areas is a row problem. Every row is validated with
the rules of the order form (one function `validateOrder`). Step 2 shows counts ("183 valid, 17
with problems, 61 new addresses") and the rows: a `DataGrid` over the rows with problems (text,
number, date and choice columns; weight is a number column in kg; paste from a spreadsheet
works) and a read-only `Table` of the valid ones; saving the grid re-validates
(`PUT /api/imports/{id}/rows`) and the problem text per cell is shown in a column. Step 3
commits: all valid rows become orders in one transaction; committing twice is impossible (status
+ Idempotency-Key); rows with problems can be downloaded as a CSV for the customer. The batch
list shows who imported what and links to the orders (`import=<id>` filter).

Standing orders (D3): repeating deliveries for contract customers ("every Monday and Thursday"),
the second use of `RecurrencePicker` and of `Recurrence.describe`. The client sends the rule
text and 26 weeks of dates; `generate` creates the orders of the next 14 days once per date and
notifies the dispatcher when a standing order has under 4 weeks of dates left.

## 6. Server

File layout per COMMON 1.2. Domain files: `orders.go`, `order_actions.go`, `orders_bulk.go`,
`customers.go`, `geometry.go`, `plan.go` (schedule, violations, reproject), `optimise.go`
(proposal, insertBest, suggest), `routes.go`, `route_stops.go`, `route_status.go`, `board.go`,
`stops.go`, `pod.go`, `recipient.go`, `exceptions.go`, `resolutions.go`, `shifts.go`,
`drivers.go`, `vehicles.go`, `maintenance.go`, `workorders.go`, `imports.go`, `reports.go`,
`dashboard.go`, `stats.go` (`daily_stats`), `admin.go`, `search.go`, `notifications.go`,
`views.go`, `invariants.go`, `seed_*.go`, `ticker.go`, `dayroll.go`; depth: `closeout.go`,
`standing.go`, `notes.go`.

### 6.1 Routes

All under `/api`. "Idem." = needs an Idempotency-Key (every write does; listed for clarity).
Lists follow COMMON 1.12; `export.csv` follows 1.18 and needs `export.csv` plus the list's read
permission. Every write on a record with a depot calls `c.requireDepot`. The last column names
the slice that builds the route.

| Method and path | Permission | Idem. | Validates / does | Slice |
|---|---|---|---|---|
| `POST /session`, `DELETE /session`, `GET /session`, `GET /demo-users`, `GET /health` | COMMON 1.5, 1.7 | - | `GET /session` adds `zone`, `now`, `driverId`, `depotIds`, `ui` | F1, F2 |
| `PUT /preferences`, `PUT /preferences/ui`, `PUT /session/password` | any signed-in | yes | the COMMON 1.14 object; `ui` text of at most 2 KiB; password: current and new (10+ characters), ends the user's other sessions | F2 |
| `GET /rules`, `GET /depots`, `GET /areas?depot=` | any signed-in | - | the planning rules row; small reference lists | F2, F4 |
| `GET /changes?since=` | any signed-in | - | COMMON 1.17, plus `now` | F19 |
| `GET /orders`, `GET /orders/export.csv` (F5) | `order.read` | - | sorts `number, customer, dueOn, status`; filters `status, depot, priority, service, customer, planned` (yes/no), `cooled, code` (yes/no), `import, from, to, window` (`all`), `q`; the default window of 6.2 (`windowDays`, `windowFrom` in the answer); `q` that matches `^NF-?\d+` is a prefix search on `number` and is not windowed, any other text is a LIKE on `customer_name`, `reference`, `postal_code` | F1, F3, F8 |
| `GET /orders/{id}` | `order.read` | - | order, address, recipient, current stop, attempts, tracking (merged, 100), files, messages (50), exceptions, trail; `codeRequired` for everyone, `deliveryCode` only with `order.write` (and the code inside a message body is masked as `****` without it) | F3, F8 |
| `POST /orders` | `order.write` | yes | the rules of screen 4; `addressId` or `newAddress { street, postalCode, label? }` placed by `placeAddress`; `codeRequired` draws `delivery_code`; number from `nextNumber`; event `created` | F9 |
| `PUT /orders/{id}` | `order.write` | yes | `version`; the editing rules of section 3; recomputes its route; `codeRequired` switched on draws a code, switched off clears it, unchanged keeps the code | F9 |
| `POST /orders/{id}/hold`, `/release`, `/cancel`, `/reattempt` | `order.write` (`order.cancel` for cancel) | yes | state machine; `reattempt` takes `dueOn`, `windowFromMin`, `windowToMin` and is refused at `max_attempts` recorded stops; open for a failed order and for the rest of a partial delivery | F8 |
| `POST /orders/bulk` | `order.write` | yes | `{ target: { ids } or { filter, except }, action: setDueOn or setPriority or hold or cancel, value }`; at most 5 000 orders; answers `{ changed, skipped: [{ id, number, reason }] }`; a planned order is skipped from `setDueOn` with reason `plannedOnRoute` | F22 |
| `POST /imports` (upload), `GET /imports`, `GET /imports/{id}`, `PUT /imports/{id}/rows`, `POST /imports/{id}/commit`, `POST /imports/{id}/discard`, `GET /imports/{id}/problems.csv`, `GET /imports/template.csv` | `order.import` | yes on writes | 5.6 | F30 |
| `GET /customers`, `GET /customers/export.csv`, `GET /customers/{id}`, `GET /customers/{id}/stats`, `POST /customers`, `PUT /customers/{id}`, `POST /customers/{id}/deactivate` | `customer.read` / `customer.write` | yes on writes | name required and unique among active; `org_no` check digit; site addresses saved with the customer as rows (`addresses.0.postalCode`), at most 30, each placed by `placeAddress`; an address in use cannot be removed (deactivated instead); `stats`: the four tiles and 26 weekly order counts | F21 |
| `GET /customers/search?q=`, `GET /addresses?customer=&kind=` | `customer.read` | - | at most 25, for `Select.serverSearch`; the search answer carries the customer's latest address and window | F4 |
| `GET /routes`, `GET /routes/export.csv` | `route.read` | - | sorts `code, day, status, stops, km`; filters `status, depot, driver, vehicle, from, to, violations` (yes/no), `window` (`all`), `q` (code prefix, not windowed); the default window of 6.2 on `planned_on` | F4, F10 |
| `GET /routes/{id}` | `route.read` | - | route, plan (stops with times, totals, violations), schematic points and `extentKm`, trail | F4, F7 |
| `POST /routes` | `route.plan` | yes | `depotId, plannedOn, driverId?, vehicleId?, departsAt?`; code from the depot, day and a counter | F7 |
| `PUT /routes/{id}` | `route.plan` | yes | `version`; driver, vehicle, departure, note; recomputes; refused beyond `published` except through the `reassign` resolution | F7 |
| `PUT /routes/{id}/stops` | `route.plan` | yes | `{ version, orderIds }`; every order is `new` or already on this route, same depot and day, and fits the delivery/pickup rule of section 3 (or 422 naming the order); recorded stops keep their place | F7 |
| `POST /routes/{id}/stops/insert`, `/stops/remove` | `route.plan` | yes | 5.1; `insert` with `position` from F7, without it (best position) from F12 | F7, F12 |
| `GET /routes/{id}/preview` | `route.plan` | - | 5.1; nothing is written; the two-route form from F12 | F7, F12 |
| `GET /routes/{id}/proposal`, `POST /routes/{id}/split` | `route.plan` | yes on split | 5.1 | F12 |
| `POST /routes/{id}/status` | `route.dispatch` (`route.execute` for `out`, `completed`) | yes | `{ to, version }`; the route state machine; a driver only on the own route | F7 |
| `DELETE /routes/{id}` | `route.plan` | yes | an empty draft only | F7 |
| `GET /plan/{date}?depot=` | `route.read` | - | the day's routes with totals, violations and minutes by kind, the unplanned orders (at most 500), free drivers and vehicles with the reason when one does not fit | F7 |
| `GET /plan/counts?depot=&from=&to=` | `route.read` | - | `[{ day, unplanned, routes }]`, at most 62 days | F15 |
| `POST /plan/{date}/suggest`, `POST /plan/{date}/publish` | `route.plan` | yes | `{ depotId }`; 5.1 | F15 |
| `GET /plan/{date}/run-sheets?depot=` | `route.read` | - | every route of the day with its stops, for the print page | F15 |
| `GET /board/{date}?depot=` | `route.read` | - | the two boards' columns | F17 |
| `GET /my/route?date=` | `route.execute` (driver) | - | the driver's route and stops with recipient, phone, access note, `codeRequired` (never the code); 404 when none | F13 |
| `POST /stops/{id}/arrive`, `POST /stops/{id}/complete` | `stop.record` | yes | 5.4, 5.5; `{ version, outcome, reason?, lateReason?, parcelsDone?, recipient?, note?, codCollectedMinor?, deliveryCode? }` | F13 |
| `POST /stops/{id}/files` (upload, 6 MiB), `DELETE /files/{id}` | `pod.upload` | yes | 5.5 | F13 |
| `GET /files/{id}` | `pod.read` | - | the bytes with their content type; `Content-Disposition: inline` for images | F13 |
| `GET /exceptions`, `GET /exceptions/export.csv`, `GET /exceptions/{id}` | `exception.read` | - | sorts `due, opened, severity, kind, status`; filters `status, kind, severity, depot, assigned, from, to, q` | F14 |
| `POST /exceptions/{id}/acknowledge`, `/assign`, `/resolve`, `POST /exceptions/acknowledge` | `exception.resolve` | yes | `resolve`: `{ version, resolution, note?, ...parameters of the resolution }`; the resolution's effect and the status change are one transaction; the last one takes `{ ids }` and skips high severity | F14 |
| `GET /shifts?from=&to=&depot=&driver=`, `GET /absences?from=&to=&depot=`, `GET /absences/impact?driver=&from=&to=` | `shift.read` | - | a range of at most 45 days, at most 2 000 rows, not paged; `impact`: shifts and routes an absence would hit | F23, F24 |
| `POST /absences`, `DELETE /absences/{id}` | `shift.write` | yes | 5.3 | F23 |
| `POST /shifts`, `PUT /shifts/{id}`, `DELETE /shifts/{id}`, `POST /shifts/{id}/status`, `POST /shifts/confirm` | `shift.write` | yes | 5.3; `confirm`: `{ depotId, from, to }`, answers `{ confirmed, skipped: [{ id, reason }] }` | F24 |
| `GET /drivers`, `GET /drivers/export.csv`, `GET /drivers/{id}`, `POST /drivers`, `PUT /drivers/{id}`, `POST /drivers/{id}/deactivate` | `driver.read` / `driver.write` | yes on writes | employee number unique; phone; licence and expiry; a driver with a route that is not completed cannot be deactivated; detail carries the hours summary | F23 |
| `GET /vehicles`, `GET /vehicles/export.csv`, `GET /vehicles/{id}`, `GET /vehicles/{id}/use?from=&to=`, `POST /vehicles`, `PUT /vehicles/{id}`, `POST /vehicles/{id}/retire` | `vehicle.read` / `vehicle.write` | yes on writes | plate unique; capacities above zero; odometer never goes down; retire refused with future routes; `use`: per week kilometres, load percent, workshop days; the export arrives in F5 | F1, F5, F25 |
| `GET /maintenance/tiles`, `GET /maintenance/due`, `GET /maintenance/plans?vehicle=`, `POST /maintenance/plans`, `PUT /maintenance/plans/{id}` | `maintenance.read` / `maintenance.write` | yes on writes | 5.6; an interval plan needs `everyDays` or `everyKm`; a calendar plan needs the rule text and 1-60 ascending dates | F26 |
| `GET /work-orders`, `GET /work-orders/{id}`, `POST /work-orders`, `PUT /work-orders/{id}`, `POST /work-orders/{id}/status` | `maintenance.read` / `maintenance.write` | yes on writes | lines as rows (`lines.0.unitMinor`); state machine; `to_on >= from_on`; scheduling opens `vehicleUnavailable` where a published route is hit | F27 |
| `GET /dashboard/tiles`, `/dashboard/on-time`, `/dashboard/status`, `/dashboard/hourly`, `/dashboard/at-risk`, `/dashboard/manager` (all `?depot=`) | `report.read` | - | one endpoint per tile group, so each fails alone; they read `daily_stats` and today's routes and stops | F1, F16 |
| `GET /reports/on-time`, `/reports/on-time/export.csv`, `/reports/failures`, `/reports/failures/export.csv` | `report.read` | - | `from, to` (at most 750 days), `depot`, `group`; answers `{ summary, series, rows }`; day, week and month groupings read `daily_stats`, the others the covering index on `stops` | F28 |
| `GET /search?q=` | any signed-in | - | orders, customers, routes, drivers, vehicles: 8 each, by permission and scope | F1, F32 |
| `GET /notifications`, `POST /notifications/read` | any signed-in | yes on write | own rows only | F20 |
| `GET /views/{list}`, `PUT /views/{list}` | any signed-in | yes on write | the JSON of `SavedViews.encode`, at most 64 KiB | F22 |
| `GET /audit`, `GET /audit/export.csv` | `audit.read` | - | COMMON 1.9 | F1, F29 |
| `GET /users`, `POST /users`, `PUT /users/{id}`, `POST /users/{id}/deactivate`, `/reactivate`, `/password` | `user.admin` | yes | email unique; role known; a driver role needs `driverId`; the last active admin cannot be deactivated or demoted | F29 |
| `GET /roles` | `user.admin` | - | roles, permissions and the grants of section 2 | F29 |
| D1: `GET /my/route/check`, `POST /my/route/check`, `POST /routes/{id}/closeout` | `route.execute` | yes on writes | 5.6; own route for a driver | D1 |
| D2: `POST /my/route/problem`, `POST /routes/{id}/problem`, `POST /my/route/seen` | `route.execute` | yes | a route that is out; `{ kind, note }` opens `vehicleBreakdown`; `seen` sets `driver_seen_version` | D2 |
| D3: `GET /standing-orders?customer=`, `POST /standing-orders`, `PUT /standing-orders/{id}`, `POST /standing-orders/{id}/generate` | `order.read` / `order.write` | yes on writes | rule text + dates from the client; `generate` accepts only dates the client sent | D3 |
| D4: `POST /shifts/copy-week` | `shift.write` | yes | `{ depotId, fromWeek, toWeek }`; answers created and skipped with reasons | D4 |
| D5: `GET /reports/utilisation`, `/reports/utilisation/export.csv` | `report.read` | - | as the other reports | D5 |
| D6: `GET /maintenance/calendar?from=&to=`, `GET /notes?entity=&id=`, `POST /notes` | `maintenance.read`; the entity's read permission / `note.write` | yes on write | markers per day; notes on an exception or an order, a note on an exception notifies its assignee | D6 |

### 6.2 Lists, errors, conflicts

- A `ServerList.Request` maps to SQL through `Api.listUrl` and `list.go` exactly as COMMON 1.12:
  `request.query.page`/`pageSize` to `page`/`pageSize`, the first sort to `sort`/`dir` (column
  ids are the sort keys above), `query.search` to `q`, and the filter bar's rule to the
  parameters above with `Rule.valuesOf`. Filter fields are declared with `Rule.bareField` and
  `withOperators` limited to `Is`/`IsAnyOf` for choices and `Between`/`OnOrAfter`/`OnOrBefore`
  for the date. Why the orders list is fast on 100 000 rows: every sort key has an index that
  ends in `id`; the list never joins for filtering (`customer_name`, `city`, `postal_code` are on
  the order row); without a date filter it covers a window; a number search is a prefix on the
  unique index. The routes list follows the same rules.
- **The default window** (orders and routes; a stated difference from COMMON 1.12). A request
  with none of `from`, `to`, `window=all` and no number search is answered for the main date
  (`due_on`, `planned_on`) on or after `today - 90`, and the answer says so: `{ items, total,
  page, pageSize, windowDays: 90, windowFrom: "2026-09-14" }`. `total` counts the rows inside
  the window, so it is the number the screen shows. With `from` or `to`, with `window=all`, or
  for a number search, nothing is cut and the answer has `windowDays: 0` and no `windowFrom`.
  The export follows the same rule as the list it belongs to, so its row count equals `total`.
  The client never hides the window: the line of screen 3's note is drawn from these two fields
  (`Ui.windowLine`), and "All dates" is a link that adds `window=all` to the address. Every
  other list answers all its rows and sends `windowDays: 0`.
- Errors: the Problem of COMMON 1.11. State refusals are 409 with these codes and a message in
  both languages: `orderLocked`, `notFeasible`, `baysFull`, `shiftNotConfirmed`, `stopsOpen`,
  `wrongState`, `podRequired`, `outOfSequence`, `alreadyCommitted`, `maxAttempts`; D1 adds
  `checkMissing`, `closeoutMissing`. Field problems from the working-time and planning rules are
  422 on the field that the person can change.
- Optimistic concurrency (COMMON 1.10) on orders, customers, routes (header and sequence share
  one version), stops, shifts, drivers, vehicles, plans, work orders, exceptions, users.
  `ConflictResolver` is used on the order form (the showcase); the other forms show the conflict
  alert with "Load the latest" and keep the draft in the fields; the sequence editor has its own
  alert (5.1); a TimeGrid gesture that conflicts springs back and refetches.
- Transactions: every rule in section 3 and 5 is checked inside the write transaction through
  the `DB` interface; `PUT /routes/{id}/stops`, `split`, resolutions, import commit and bulk are
  each one transaction.
- Wrappers: `s.read`, `s.write` (JSON, COMMON 1.8) and `s.upload` (multipart, 5.5). The route
  table marks each route `read`, `write` or `upload`, so `TestEveryWriteNeedsItsPermission` and
  `TestIdempotencyKeyRequired` send the right body to each.

### 6.3 Live activity

`simulateStep(db, now, rng)` (COMMON 1.17, `ticker.go`, F19) does one of, by weight, calling
`stops.go`'s and `route_status.go`'s own functions: record the next stop of a route that is out
when its estimate is not more than 20 minutes ahead of `now` (94 % delivered with a seeded
delay, 4 % failed with a reason, 2 % arrive only); send a published route to loading and out
when its departure time has passed, a bay is free and its shift is confirmed; complete a route
whose stops are all recorded; a new order for today (express pickup or delivery) or the next
three days. A step that finds nothing due creates an order, so every step changes something. It
never touches a record a person changed in the last 10 minutes. A delivery it records on an
order with a delivery code passes the order's own code, so the handler's rule holds for it too.

The day roll (`dayroll.go`, F20): `rollForward(db, now)` runs at startup with `--simulate` and
again when the ticker sees the local date change. For each day after `meta.rolled_to` up to
yesterday it completes the routes with the seed's outcome rates. For the new today it stages
the day as the seed does at 10:30: tomorrow's published routes of yesterday are today's; those
whose departure has passed go out and their stops due before `now` are recorded. It then
extends each driver's shifts to `today + 14` from the pattern of the driver's last four weeks
and confirms those inside 2 days; plans tomorrow for a depot that has no route yet
(`suggestRoutes`, publish all feasible); tops up unplanned orders for the next 7 days; resolves
as System, with a believable resolution, exceptions that are more than 2 hours past due in a
depot where no person has acted in the last 10 minutes, keeping at most 6 open per depot; and
keeps the fixture conditions of section 3 true for OSL (a free bay, a published route with a
planned shift, a draft with late stops tomorrow). Until F20 is built, a database seeded on an
earlier day shows that day's data: the README says to delete the file.

Clients learn through `GET /api/changes?since=` every 10 s (entities `order`, `route`, `stop`,
`exception`, `workOrder`, `shift`, `notification`); pages refresh with `Remote.refresh` /
`ServerList.refresh`. Notifications are written for: an exception opened in the user's depots, a
route published for a driver, an import committed, a work order due, a calendar plan or standing
order running out of dates.

### 6.4 Exports, print, budgets

Server CSV on orders, routes, customers, drivers, vehicles, exceptions, audit, the reports and
import problems. Print: delivery note, run sheet, the day's run sheets (COMMON 1.19). Budgets:
COMMON 2.6, plus `GET /plan/{date}` and `GET /board/{date}` under 150 ms, `preview` and
`proposal` under 100 ms for 40 stops, `suggest` under 1 s for 300 orders, report endpoints over
24 months under 300 ms. What makes the reports hold: `daily_stats` (4 300 rows) for the time
groupings and the dashboard; one covering index on `stops` for the customer, driver and area
groupings, so no report joins `stops` to another table. `TestOnTimeReportEqualsRows` compares
both paths with a plain count over `stops`.

## 7. Cross-cutting

COMMON 1.13-1.17 and 2.3-2.8 apply as written. Specific to Fleet:

- **Main's model** (F5): `{ session : Checking | SignedOut | SignedIn User, page : Page, shell,
  settings, ... }` with `page` outside the session. On a 401 only `session` changes, so a form
  draft or a search text is still there after signing in again. `UrlRequested (Internal url)`
  whose path starts with `/api/` is `Browser.Navigation.load (Url.toString url)` (downloads);
  every other internal address is `pushUrl`. After sign-in the person lands on the address they
  asked for, else on `Route.landing role` (the table in section 2).
- **Clock on the client.** `Settings.withNow` is set from `now` in the session answer and in
  every `/api/changes` answer; between answers `Time.every 60000` adds the elapsed time to the
  last server instant. `Settings.withZone` is built from the session's `zone`. `Calendar.setToday`
  and "today" in routes (`/plan/:date` default, `/dispatch/:date`) come from these settings.
- **Languages.** Copy modules: `Copy.elm` (navigation, actions, statuses, codes), `Copy/Orders`,
  `Copy/Planning`, `Copy/Dispatch`, `Copy/Fleet`, `Copy/Reports`, `Copy/Admin`. Every status,
  kind, violation code, failure reason, late reason, resolution and audit action has a text
  function (`violation : Locale -> String -> String`), and an unknown code falls back to the code
  itself so the route sweep can find it. Norwegian domain words: ordre, rute, stopp, sjåfør,
  kjøretøy, skift, avvik, leveringsbevis, kjøre- og hviletid, verkstedordre. Weights and
  distances use `Format.decimal` so the decimal comma follows the language.
- **Preferences.** `{locale, mode, density}` exactly as COMMON 1.14 in `preferences.json`.
  Fleet's own choices (last depot, sidebar state) are a second text in `preferences.ui`, saved
  with `PUT /api/preferences/ui` and returned as `ui` in the session answer.
- **Keyboard.** Global: `g` then `o` orders, `g p` plan (tomorrow), `g d` dispatch (today),
  `g e` exceptions, `g s` schedule, `g r` reports; `n` new order; `/` focuses the list search;
  Mod+K palette; `?` help; `[` and `]` previous and next day on the day screens. Sequence
  editor: Mod+Z, Mod+Shift+Z, Mod+S save. Exception queue: `a` and `r` (not `inInputs`). These
  are one `Shortcut` list given to `AppShell.shortcuts`, `Shortcut.subscription` and
  `ShortcutHelp`. Keys that a component handles itself are not registered again: `WorkQueue`'s
  j/k, arrows, Home and End and `TimeGrid`'s keys are described in the help as text.
- **Command palette.** Sections: Go to (every navigation entry the role has), Create (order,
  customer, route for tomorrow, shift, work order), Actions (switch language, mode, density;
  pause live updates), and a `CommandPalette.remote` section from `/api/search` (ticketed,
  fetched when `query` changes and is 2+ characters).
- **Saved views** on orders (with layout), routes and exceptions; stored through `/api/views`.
  Seeded views for the dispatcher: "Unplanned tomorrow", "Failed this week", "Express today".
- **Undo.** Sequence editor (`History`); `Toast.action` "Undo" after hold, release, and a stop
  inserted or removed on the board and in the day plan (it calls the opposite endpoint). A bulk
  change is not undoable; its confirm dialog says so and its result lists what was skipped.
- **Notifications.** A bell in `AppShell.actions` wrapped in `Indicator.count` (the unread
  number on the button's corner, with an `Indicator.ariaLabel`), opening a `Drawer` with
  `NotificationCenter` (`onOpen` navigates, `onRead`, `onReadAll`).
- **Unsaved changes.** `LeaveGuard` on every form, the sequence editor and the import grid.
- **Session and errors.** 401 anywhere: sign-in, then back to the same address with drafts
  kept. 403: toast with the server's message; 404 on a record: the Not found page inside the
  shell; 409: as 6.2; 422: fields; 500 and offline: the component's failure state with retry,
  old rows kept; a banner (`Alert.banner`) while `/api/changes` fails three times in a row
  ("Live updates paused").
- **Accessibility and width.** COMMON 2.8. The run sheet is designed at 390 px first; the day
  plan, sequence editor, boards and the schedule have a floor of 1 024 px and below it show an
  `Alert` "This screen needs a wider window" above a read-only list of the same data (never a
  broken layout). Every `Table`, `Tabs`, `TimeGrid`, `Kanban`, `Sortable` and chart has an
  `ariaLabel`; every component gets `settings`.

Where Fleet differs from COMMON, and why: (1) multipart uploads use `s.upload` with a hash of the
file (5.5), which is COMMON 1.8's rule now; (2) the demo clock: the flag is COMMON 1.2's `--clock`, the
one name the ten applications share, and Fleet's own addition is that `--demo` without `--clock`
starts at 10:30 local (section 3), so the demo opens on a working morning; Go tests keep
COMMON's date and use the instant 2026-12-13 10:30 Europe/Oslo, a Sunday, which is the case the
seed rule exists for; browser tests start the server with `--clock 2026-12-13T10:30:00+01:00`,
so they do not depend on the day or the hour they run; (3) `preferences` has a second column
`ui`; (4) the orders list (101 000 rows) and the routes list answer the last 90 days and ahead
unless a date filter, `window=all` or a number search is given; the answer carries `windowDays`
and `windowFrom`, the screen prints them next to the count, and `total` is the count inside the
window (6.2), so common case C4's "the count on screen equals the API's `total`" holds and the
case also asserts that the window line is on screen; (5) there is no rules or depots form.

## 8. Klar coverage

| Module | Where |
|---|---|
| `Klar`, `Settings`, `Locale`, `Theme`, `Layout`, `Card`, `Text`, `Icon`, `Icon.Logistics` | everywhere; look every icon name up in `ai/icons.md` first |
| `AppShell`, `SideNav`, `PageHeader`, `Breadcrumbs`, `Tabs`, `Menu`, `Link`, `Avatar` | frame, detail pages; `Link.internal` for server files, `Link.external` for `tel:` |
| `CommandPalette`, `Shortcut`, `ShortcutHelp`, `Kbd`, `Toast`, `Tooltip`, `Popover` | frame; `Toast.action` for undo |
| `Remote`, `RemoteView`, `EmptyState`, `ErrorState`, `StatusPage`, `Alert`, `Skeleton`, `Progress`, `Badge`, `Tag` | all screens; `Progress` with `value`, `tone` and `valueText` for load bars (not `segments`: it fills whole steps only) |
| `ServerList`, `Table`, `FilterBar`, `Rule`, `SavedViews`, `Pagination` | lists 3, 7, 12, 17, 20, 28, work orders; `Pagination` pages the schedule's drivers |
| `Form`, `Form.Spec`, `Form.Layout`, `Form.Submission`, `Form.Check`, `Validate`, `LeaveGuard`, `ConflictResolver` | forms 4, 9, 19, 22, 24 |
| `TextInput`, `TextArea`, `NumberInput`, `PasswordInput`, `Checkbox`, `Switch`, `Radio`, `SegmentedControl`, `MaskedInput`, `Select`, `MultiSelect`, `Ids` | forms, filters, run sheet (`CheckboxGroup`, `ToggleGroup` in D1, D4) |
| `PinInput`, `Indicator` | the delivery code on the run sheet (F13): four digits checked by the server, the only use of `PinInput` in a required slice of the ten applications; the unread count on the bell (F20). Both are in `elm.json` and have `ai/modules/Klar.PinInput.md` / `Klar.Indicator.md`; the lines of `KLAR-CAPABILITIES.md` that say they have no source file are out of date |
| `Money`, `MoneyInput` | prices, cash on delivery, work order lines, cost per stop |
| `Date`, `DatePicker`, `DateRangePicker`, `TimePicker`, `Calendar` | windows, reports, day plan, schedule, absences |
| `TimeGrid` | shift schedule: resources with labour rules that refuse a drop (rest, overlap, weekly hours, absence); Northstar is the main showcase of the module |
| `Kanban` | dispatch boards: a board of routes, not of work items, with the loading-bay limit and moves the server refuses; Tracker is the main showcase |
| **`Sortable`**, **`History`**, `Compare`, `Diff`, `Splitter`, `Transfer` | sequence editor, proposal, Move stops |
| **`UploadQueue`** | proof of delivery; import file |
| **`Recurrence`**, **`RecurrencePicker`** | calendar maintenance plans (F26); standing orders (D3) |
| `WorkQueue` | exception queue: a deadline clock per item and a fixed set of resolutions per kind; Helpdesk is the main showcase |
| `DataGrid`, `Stepper` | import corrections |
| `Stat`, `Chart` (line, bar stacked and horizontal, combo, donut, gauge, meter, heatmap, scatter) | dashboard, day plan, reports, schematic |
| `Timeline`, `AuditLog`, `StateMachine`, `DescriptionList`, `ListItem` | order, route, vehicle detail; run sheet; rules page |
| `Modal`, `Drawer`, `ConfirmDialog`, `ContextMenu`, `SplitButton`, `Button`, `Toolbar` | dialogs, board card menu, plan actions |
| `PermissionMatrix`, `NotificationCenter`, `Format`, `Search`, `Overlay` | admin, bell, formatting, palette highlight, sign-in |
| `CommentThread` | D6 only |

About 100 modules. The bold ones are those Fleet is the main showcase of among the ten
applications (`INDEX.md` 2.4): `Sortable` and `History` in the sequence editor, `UploadQueue`
for proof of delivery, `Recurrence` and `RecurrencePicker` for calendar plans. `TimeGrid`,
`Kanban` and `WorkQueue` are second uses with their own angle, stated in their rows, and each
keeps that angle so it does not repeat the main showcase.

Library gaps (each: what, the line for `HANDOFF-B.md`, the app-side fallback):

1. `Kanban` has no drag. Request: none (a documented decision). Fallback: "Move to" panel; the
   plan and README say "move", never "drag", for the boards.
2. No map and no line between scatter points; point labels are not drawn on the canvas.
   Request: `fleet: Chart.scatter cannot join a point series in order (a route through its
   stops) - a "connected" option on a point series, and visible point labels`. Fallback: the
   dotted trail of 5.1 and the ordered list beside it.
3. `WorkQueue` rows are plain strings. Request: `fleet: WorkQueue row cannot carry a tone or
   badge (severity, overdue)`. Fallback: severity and kind in the title text; the clock in the
   summary text.
4. `Recurrence` has no server twin. Request: none. Fallback: the client sends the rule text and
   the dates; the seed writes only the literal rule texts of section 3.
5. `UploadQueue` has no preview. Request: `fleet: no image preview for an uploaded file`.
   Fallback: plain `Html.img` on the stored file after upload (documented in `AI.md`).
6. No duration input. Fallback: `NumberInput` with `suffixText "min"`.
7. `TimeGrid` cannot show a horizontal driver timeline or more than about ten resources.
   Fallback: eight drivers per page with `Pagination`; D4's Week table for the whole depot.
8. `Sortable` is one list. Fallback: add from the pool by row action, remove by button,
   `Transfer` in the Move stops dialog.
9. `StateMachine` has no per-event disable and no permission input. Request: `fleet:
   StateMachine draws every transition out of the current state as a button - a way to disable
   one with a reason`. Fallback: the order page draws it without `onTransition`; the route page
   gives it a machine that holds only the permitted moves.
10. Browser test: `scripts/lib/browser.mjs` has no helper to give a file to a file input, to go
    offline or to emulate print media, but it returns `send`, so any CDP method is reachable.
    Order of fallbacks for the proof file: (1) `page.send('Runtime.evaluate', ...)` for the
    `objectId` of the queue's `input[type=file]`, then `page.send('DOM.setFileInputFiles',
    { objectId, files: [absPath] })` with a small PNG written to the temp directory; (2) only if
    the component has no input element in the DOM, upload through `api()` and say so under
    SHARED. `Network.emulateNetworkConditions` (C12) and `Emulation.setEmulatedMedia` (C15) the
    same way. Until `apps/testkit` exists these helpers sit at the top of `scripts/server.mjs`.

## 9. Tests

Go (target 110+ functions, coverage 70 %+; files `<area>_test.go` and `harness_test.go`). The
harness (F1): `TestMain` migrates and seeds the small seed once into a file in a temp directory,
checkpoints and closes it; `newServer(t)` copies that file into `t.TempDir()` and opens it;
`newEmptyServer(t)` is for the few tests that need no data; read-only tests call `t.Parallel()`;
`pbkdf2Rounds = 1000`; the clock is 2026-12-13 10:30 Europe/Oslo. This is what keeps `-short`
under 20 s with 110 tests.

- Foundation (F1, F2): `TestMigrateFreshAndTwice`, `TestMigrateFromSeededOldVersion` (seed at
  the version before `domain`, sign in once, migrate: success and an empty users table, F3),
  `TestHealth`, `TestSecurityHeaders`, `TestEveryRouteIsHit` (the route table against a set the
  tests fill), `TestEveryWriteNeedsItsPermission`, `TestIdempotencyReplay`,
  `TestIdempotencyReuseIs422`, `TestIdempotencyKeyRequired`, `TestUploadReplayAndReuse`,
  `TestFailedValidationStoresNothing`, `TestListInjection`, `TestUnknownSortIs422`,
  `TestSignInThrottle`, `TestDeactivatedUserLosesSession`, `TestMessagesInNorwegian`,
  `TestClockFlagPinsClock`, `TestOwnPasswordChange`, `TestDriverSeesOnlyOwn`,
  `TestDepotScopeRefusesOtherDepot`.
- Seed (F3, F4, F6): `TestSeedSmallIsDeterministic`, `TestSeedOnSundayHasRoutesToday`,
  `TestSeedFixtures`, `TestSeedEdgeCases`, `TestDemoPreconditions`, `TestSeedInvariants`,
  `TestSeedFullNumbers` (skipped with `-short`; also runs `checkInvariants`),
  `TestPlaceAddressIsDeterministic`, `TestAddressOutsideAreasIs422`, `TestLegIsSymmetricAndRounded`.
- Plan (F6, F12, F15): `TestScheduleWaitsForWindow`, `TestScheduleInsertsBreakForRegulated`,
  `TestScheduleNoBreakForVan`, `TestScheduleLateMinutes`, `TestLoadProfileWithPickup`,
  `TestViolationCapacity`, `TestViolationLicenceAndExpiry`, `TestViolationColdChain`,
  `TestViolationTailLift`, `TestViolationRange`, `TestViolationDailyDriving`,
  `TestViolationWeeklyDriving`, `TestViolationVehicleInWorkshop`, `TestViolationDoubleBooked`,
  `TestProposalNeverWorse`, `TestProposalKeepsRecordedStops`, `TestProposalIsDeterministic`,
  `TestProposalShorterOnFixtureRoute`, `TestInsertBestPosition`,
  `TestSuggestRespectsCapacityAndCooling`, `TestSuggestLeavesReason`, `TestPublishAllFeasible`.
- Orders (F8, F9, F21, F22): `TestOrderListFilters`, `TestOrderListDefaultWindow`
  (no date: `windowDays` 90, `windowFrom` = today - 90 and `total` equals a count over that
  window; `window=all`: `windowDays` 0 and the whole table; `from` given: `windowDays` 0),
  `TestOrderNumberPrefixSearch` (finds `NF-100007`, which lies outside the window), `TestOrderCreateRules`, `TestOrderNewRecipientAddress`,
  `TestOrderConflictHasCurrent`, `TestOrderLockedAfterDispatch`, `TestPlannedOrderDateRefused`,
  `TestOrderCodeDrawnAndHidden` (create with `codeRequired`: four digits in the detail for Dana,
  `codeRequired` without digits for Vera, `****` in her message bodies),
  `TestOrderStateMachine`, `TestReattemptRefusedAtMax`, `TestOrderTrackingMergesTimestamps`,
  `TestOrderBulkAllMatching`, `TestOrderExportMatchesTotal`, `TestExportGuardsFormula`,
  `TestCustomerRenameUpdatesOrders`, `TestCustomerAddressRows`, `TestCustomerStats`.
- Routes (F7, F12, F17): `TestRouteStopsReplaceSequence`, `TestRouteStopsRefusesForeignOrder`,
  `TestStopInsertAndRemove`, `TestSkipThenReplan`, `TestPickupJoinsRouteThatIsOut`,
  `TestDeliveryRefusedAfterLoading`, `TestPublishRefusedWhenNotFeasible`,
  `TestLoadingRefusedWhenBaysFull`, `TestLoadingNeedsConfirmedShift`,
  `TestCompleteRefusedWithOpenStops`, `TestDispatcherMayStartRoute`, `TestRouteSplit`,
  `TestRouteConflict`, `TestPublishWritesOneMessage`, `TestBoardColumns`.
- Execution (F13): `TestStopSequenceEnforced`, `TestDeliverNeedsProofWhenRequired`,
  `TestCashOnDeliveryMustMatch`, `TestDeliveryCodeMustMatch` (wrong code: 422 on `deliveryCode`,
  the stop still `arrived`, one `codeRefused` event; right code: delivered; a failed outcome
  needs none), `TestDriverNeverSeesCode` (no four-digit code of the route's orders anywhere in
  the bytes of `GET /my/route`), `TestPartialOpensException`, `TestFailOpensException`,
  `TestLateRiskOpensOnce`, `TestLateReasonRecorded`, `TestReprojectMovesEtas`,
  `TestEtaMoveWritesOneMessage`, `TestUploadRefusesWrongContent`, `TestUploadRefusesDuplicate`,
  `TestFileScopeForDriver`, `TestRouteCompletionAddsOdometer`, `TestStatsFollowStops`.
- Exceptions (F7, F14): `TestOpenExceptionOncePerRecord`, `TestExceptionDueByKind`,
  `TestResolveNewAttempt`, `TestThirdFailureOffersReturnOnly`, `TestResolveReturn`,
  `TestResolveMoveStopChecksTarget`, `TestResolveReassign`, `TestInformRecipientWritesMessage`,
  `TestResolutionMustFitKind`, `TestAcknowledgeAllSkipsHigh`.
- Drivers and shifts (F23, F24): `TestAbsenceImpact`, `TestAbsenceOpensDriverAbsent`,
  `TestDriverHoursSummary`, `TestShiftOverlapRefused`, `TestShiftRestRule`, `TestShiftWeekLimit`,
  `TestShiftAbsenceRefused`, `TestShiftVehicleRules`, `TestConfirmRange`.
- Maintenance (F25-F27): `TestVehicleRetireRefusedWithRoutes`, `TestVehicleUse`,
  `TestPlanDueFromLastDone`, `TestServiceDoneLateMovesNextDue`, `TestCalendarPlanDatesValidated`,
  `TestWorkOrderBlocksVehicle`, `TestWorkOrderOpensVehicleUnavailable`,
  `TestWorkOrderDoneMovesPlan`, `TestWorkOrderLineTotals`.
- Import (F30): `TestImportParsesSeparatorsAndBom`, `TestImportNorwegianHeaders` (with decimal
  comma, `14.12.2026`, `08.00`, and `1.234` refused), `TestImportRowProblems`,
  `TestImportCreatesAddresses`, `TestImportCommitOnce`, `TestImportFixThenCommit`.
- Reports, admin, live (F16, F19, F20, F28, F29): `TestDashboardTiles`,
  `TestOnTimeReportEqualsRows`, `TestFailureReportEqualsRows`, `TestLastAdminCannotBeDemoted`,
  `TestAuditFilters`, `TestSimulate300StepsKeepsInvariants`, `TestChangesSince`,
  `TestRollForwardThirtyDays` (invariants empty, at most 36 open exceptions, routes on every
  day, no route blocked by a missing shift, row growth per day under 600),
  `TestRollForwardKeepsDemoPreconditions`, `TestNotificationsOwnOnly`,
  `TestDefaultListsUseIndexes` and `TestListBudgets` (full seed, skipped with `-short`).
- Depth: D1 `TestStartNeedsVehicleCheck`, `TestDefectOpensWorkOrder`,
  `TestCloseoutCashDifference`; D2 `TestProblemOpensBreakdown`, `TestResolveRescue`; D3
  `TestStandingGenerateOnce`; D4 `TestCopyWeekReportsSkipped`; D5 `TestUtilisationReport`.

Elm (`apps/fleet/tests`, 22+ cases): `Route` round trip for every route; `Api.listUrl`;
`Api.toSubmission`; `Window.text` (minutes to "08:00-12:00", both languages); `Load.percent` and
`Load.tone` thresholds; `Slack.text` (ahead, late, waiting); `OrderState.actions status can`;
`RouteState.machine` (with every permission it equals the server's transition table; with
`route.read` only it has no transition out of the current state); `Sequence.accept generation`;
`Schematic.points` (cap, end points); `Clock.now` (server instant plus elapsed); `Hours.week`;
`Recurrence.fromRRule` on the two seeded rule texts with the expected dates;
`Form.Check.roundTrip` for the order, customer, driver, vehicle and work order forms.

Browser (`apps/fleet/scripts/browser.test.mjs`, the name COMMON 1.1 fixes; split by area past
600 lines: `browser-planning.test.mjs`, `browser-execution.test.mjs`): the 16 common cases C1-C16
of COMMON 4.3 (C2 on `/orders?status=failed` until the order page exists, then on an order; C4
on orders: the count on screen equals the API's `total`, the window line names the answer's
`windowFrom`, and after "All dates" the count equals the `total` of the request with
`window=all`; C5-C7 on the order form; C8 as Vera the viewer, as Ola the driver, as Mona the
mechanic (lands on Maintenance, `checkPage` clean, no 403 in the page's requests) and as Bjørn
on an Oslo record; C15 on the orders export (the address bar is unchanged after the click) and
the delivery note) plus:

- J1 Plan and publish: create an order for tomorrow, add it to a draft route in the day plan,
  press "Publish all feasible"; the API says the route is `published` and the order `planned`;
  the skipped list names the fixture draft with `dailyDriving`.
- J2 Capacity refusal: add `NF-100004` (900 kg) to a draft on `EL 10002` (800 kg); the violation
  names capacity, Publish is disabled with the reason; the API answers 409 `notFeasible`.
- J3 Reorder with keys: move stop 3 to position 1 with the keyboard; arrival times change; undo
  restores them; move again, save; the API's sequence equals the screen's.
- J4 Proposal: open "Propose order" on `OSL-<tomorrow>-09`; the comparison shows fewer
  kilometres; accept; the API's totals equal the proposal's.
- J5 Dispatch board: move a published route to Loading with "Move to"; with three routes in
  Loading the panel no longer offers Loading and `api()` POST status `loading` for another
  route answers 409 `baysFull`; move one loading route to Out, then move `OSL-<today>-11`
  (planned shift) to Loading: the card is back in Published and the toast shows the
  `shiftNotConfirmed` text; the API states agree.
- J6 Today's unassigned: move an order card from Unassigned to a route; the toast names the
  position; the route's stop count rises by one in the API; Undo takes it off; a chilled order
  to an uncooled van is refused with the rule.
- J7 Driver run at 390 px: Ola arrives at the next stop, adds a proof file, types a recipient
  and the cash amount; types `0000` in the code boxes and presses Deliver: the field shows the
  refusal, the boxes are empty and the API has the stop `arrived`; types `4821`, delivers; the
  API has the stop `delivered` with one file; delivering a proof-required stop without a file
  shows the rule; the next stop (no code) shows no code boxes.
- J8 Failed delivery to new attempt: Ola fails a stop; Dana sees the exception in the queue,
  resolves it with a new attempt tomorrow; the order is `new` with `attempts` 2; the exception
  is resolved; the order's Tracking shows both events and Messages has the `failed` text.
- J9 Shift rules: create a shift on the grid with keys (Enter, Shift+Down three times, Enter,
  then Save in the drawer); the API has one new shift; moving driver 4's 06:00 shift tomorrow to
  Jonas Lie is refused with the rest rule and the event is back.
- J10 Workshop blocks planning: Mona schedules a work order for `EL 10001` tomorrow; Dana sees
  `vehicleUnavailable` when she puts that vehicle on a draft, and cannot publish it.
- J11 Import: a 6-row `;` file with one bad row and two unknown addresses; the preview shows 5
  valid, 1 with a problem, 2 new addresses; fix the cell in the grid; commit; the orders total
  rose by 6 and a second commit is impossible.
- J12 Bulk on all matching: filter to a customer's unplanned orders, select all matching, set
  the due date; the API count with the new date equals the count shown.
- J13 Reports agree: the on-time report's headline, table footer and the API's summary are the
  same number for a 30-day period; the CSV has rows + 1 lines; the failures report's headline
  equals its table footer.
- J16 Move stops: in the day plan move two stops from one draft to another with the dialog; the
  comparison's totals equal the API's after confirming; both sequences are gap-free.
- Depth: J14 (D2) report a breakdown from the run sheet, resolve with rescue, the remaining
  stops are on the target route; J15 (D1) Ola reports an unsafe defect, the start is refused,
  Mona sees the repair work order; J17 (D3) "every Monday and Thursday" gives two orders next week.

Runs: C11 is the keys-only journey (sign in, orders, open, edit, save, palette, help); J3 and J9
are keyboard-driven on purpose. C9 + C10 together are the Norwegian and dark run; F31 adds a
sweep of all navigation routes in Norwegian + dark + compact asserting `checkPage` is clean.

## 10. Slices

S1 and S2 of the old plan are done (6899087), and so is its S3 (9a40ae7, run B3; section 0 says
what becomes of it). This plan's slices are F1-F34 (the core, in four stages) and D1-D6 (depth).
Each follows COMMON section 3 (read order, work order, documents, verify commands of 3.6 with
`<app>` = `fleet`, report; the report's first line reads `SLICE fleet F<n> <title>: ...` or
`SLICE fleet D<n> ...`). "Verify" names the Go tests to run with `-run` while working; the full `-short` run,
build, lint, format and the browser file are run at the end as COMMON 3.6 says, and from F5 on
also `(cd $APP && npm run test:elm 2>&1 | tail -30)`, as COMMON 3.6 lists it. Every slice
writes its texts in both languages, adds its routes to `Route.elm`, the navigation (by
permission), the route sweep C3 and `TestEveryRouteIsHit`, extends the browser file with the
cases it names, and keeps SPEC.md, README.md and FINDINGS.md in step. No slice may touch
anything outside `apps/fleet/` except its own line here. Target per slice: 1 200-2 000 new
lines; F3, F5, F13, F14 and F15 may reach 2 500 and are the ones most likely to need a second
run. A lane that sees it will not finish stops at a point where the app compiles and the tests
it has written pass, marks its line `[~]` with what is left, and the next Fleet lane finishes
that slice before any new one (`INDEX.md` 5.2).

Lane-runs, counted honestly. The core is 34 slices, two of them repair slices (F18, F33). With a
second run for about one slice in four that is about 42 lane-runs. `INDEX.md` 5.3 gives Fleet 44
if six lanes run every time (Mon 6, Tue 7, Wed 7, Thu 7, Fri 7, Sat 6, Sun 4); the realistic
figure is 25-35. So the core does not fit unless nearly every run goes well, and what gives way
is decided here, not by a lane on Saturday. The order of the list is by value: after stage A
(F1-F18) the demo script's steps 1-6 work end to end; stage B brings the breadth the common bar
asks for; stage C closes. The orchestrator applies these dated rules (all times local):

| When | Test | What the orchestrator does to this list |
|---|---|---|
| Thu 17 Dec 22:00 | F20 is done or running | nothing: the list stands |
| Thu 17 Dec 22:00 | F18 is done, F20 is not (three or more slices behind `INDEX.md` 5.3) | **merge level 1**: F23 becomes "F23 reduced", F25 and F26 become one slice "F25+26"; the text of both is under "Merged forms" after stage B. 34 required slices become 33 and two slices lose their second-run risk; screen 19 (driver form) and calendar maintenance plans are cut |
| Thu 17 Dec 22:00 | F18 is not done (six or more behind) | **merge level 2**: level 1, and F27 (work orders) is marked `[!] cut`; 32 required slices; screen 24, J10 and demo step 9 are cut |
| Fri 18 Dec 22:00 | F29 is not done | F30 (import) and F22's saved views are marked `[!] cut` unless one of them is running; from now on the Fleet lane takes F19, F24 and F29 before any other open slice, in that order (the common cases C16 and C8 and the shift schedule depend on them) |
| **Sat 19 Dec 06:00** | always | **F31 starts in the first run at or after this hour** (`INDEX.md` 5.4). Every slice of F19-F30 that is still `[ ]` is marked `[!] cut`; one that is `[~]` gets no further run and F31 removes its unfinished screen from the navigation. Only exception: if F19, F24 or F29 is still open, it gets the run before F31, one run each, and F31 starts no later than Sat 12:00 with whatever is then left written in the README as missing, not as cut |
| Sat 19 Dec 20:00 | always | every open D slice is marked `[!] cut`; the next lane takes F33 (the performance numbers of the Sat 22:00 quiet run go to it or to F34) |
| Sun 20 Dec 08:00 | always | the next lane takes F34, whatever F33 left; the last Fleet lane starts no later than Sun 18:00 |

Never merged or cut by these rules: F19 (live updates, C16), F24 (the shift schedule is a
signature feature; it has its own fallback inside the slice) and F29 (C8 in full, audit).
Depth slices are reached only after F32, so they are built only if Fleet is ahead on Saturday;
they are not a promise.

- [x] **S3 (old plan, run B3, lane L3)**: 9a40ae7. Order, route, vehicle and driver detail pages
  and the order and vehicle forms on migration 1's tables, 5 578 lines of Elm in all. F1 takes
  the seven pages out of the tree; F8, F9, F10, F23 and F25 port them (table in section 0).
- [x] **S4 (old plan, run B4)**: 449d7d1. Route board Kanban (migration 2: routes.version, 409 on a stale move), exceptions queue with resolve, audit log, command palette. F1 takes these screens out of the tree with the S3 pages; the board, exceptions, audit and palette slices port them.

### Stage A: the spine

- [x] F1 7b49ed1 (B12: signs in and shows orders and vehicles: browser C3 green alone) B5 563da97: frame + migration 3 + 20 Go tests + client cut to 5 screens; orchestrator saw go test -short ok (41.7 s), build, format, the src/Page and route greps, no Go file over 600. Left: "the app signs in and shows orders and vehicles" not yet seen in a browser (F5 brings the browser file; tick when seen) known (Go -short 130 s under load, over the 20 s aim; no browser file) **F1 Server frame** (sonnet; needs: nothing; `git status --short apps/fleet` must be empty
  when the lane starts, else it reports `blocked`)
  Goal: the request frame of COMMON 1.6-1.12, with only the handlers the client uses moved onto
  it, and B3's seven pages out of the tree.
  First step, client (about 15 minutes; do it before any Go): run `git log -3 -- apps/fleet`
  and `wc -l` on `server/*.go` and `src/**/*.elm`; if the newest commit is not 9a40ae7, list
  what it added in the report and treat its pages by the rule of section 0. Then delete
  `src/Page/Order.elm`, `OrderForm.elm`, `RouteDetail.elm`, `Vehicle.elm`, `VehicleForm.elm`,
  `Drivers.elm` and `Driver.elm`; take their constructors out of `Route.elm` (`OrderNew`,
  `OrderShow`, `OrderEdit`, `RouteShow`, `VehicleNew`, `VehicleShow`, `VehicleEdit`, `Drivers`,
  `DriverShow`) and follow the compiler through `Main.elm` (imports, model fields, messages,
  `update` and `view` branches, the Drivers navigation entry, row links and "New" buttons on
  the two lists). Do not tidy `Api.elm`, `Copy.elm` or `Ui.elm`: decoders, keys and helpers
  that are now unused stay until F5. The client then has five screens (sign-in, dashboard,
  orders list, vehicles list, settings) and calls three `/api/` paths besides the session and
  demo-user ones: `/orders`, `/vehicles` and `/dashboard` (checked at 9a40ae7 in `Main.elm`).
  Those handlers, and the three named under "Ported" below, move to the new frame; every other
  handler is deleted with its tests (`TestDetailShapesForScreens` among them).
  Server: migration `infra` (section 3, without users and sessions); `http.go` (flat `Problem`,
  `Ctx`, `s.read`, `s.write`, `s.upload`, `c.requireDepot`), `routes.go` (the table only, each
  row marked read, write or upload), `list.go` (`pageSize`, 422 on unknown sort and filter
  value), idempotency per user with a body hash, `audit.go`, the permission map of section 2;
  `harness_test.go` as section 9 describes. Ported: session, orders list and detail (the detail
  has no page until F8; it is kept because F3 rewrites it), vehicles list, dashboard tiles,
  search, audit list. Deleted now, rewritten later from this plan: order
  create, update, delete, assign and unassign; vehicle detail, create, update and delete; driver,
  route, stop, proof, exception, maintenance and shift handlers. Client, after the first step:
  decoders for the new error and list shapes (`items`, `pageSize`, the flat Problem), nothing
  else.
  Done when: `TestMigrateFreshAndTwice`, `TestEveryWriteNeedsItsPermission`,
  `TestIdempotencyReplay`, `TestIdempotencyReuseIs422`, `TestIdempotencyKeyRequired`,
  `TestUploadReplayAndReuse` (on a test-only upload route), `TestFailedValidationStoresNothing`,
  `TestListInjection`, `TestUnknownSortIs422` pass; the harness seeds once per test process;
  `go test ./server -short` passes; no Go file over 600 lines; `npm run build` passes and the
  app signs in and shows orders and vehicles; `ls src/Page` is empty or the directory is gone,
  `grep -c "Page\." src/Main.elm` is 0, and no remaining screen has a link or button that leads
  to a deleted route (`grep -n "OrderShow\|VehicleShow\|DriverShow\|RouteShow" src` is empty);
  the README's status paragraph says which screens exist now and that the others return in
  F8-F10, F23 and F25.
  Must not touch: the domain tables; the Elm structure beyond the removal above (no new module,
  no rewrite of `Main.elm`: that is F5); password and session storage (F2).

- [x] **F2 Sessions, preferences, languages, flags, clock** (sonnet; needs: F1) 9a7b440 (B8: -short ok 171 s on the committed F2 tree, run by the B8 lane before any F3 edit on my order; then ok 78 s with F3 by me) B6 committed 9a7b440 (orchestrator: gofmt fixed, build ok; its own -short run not done for time, the lane saw PASS in 381 s: tick after one orchestrator -short run) B6 lane: applied, two test bugs fixed, go vet clean, go test ./server -short PASS (all F2 tests), npm run build OK. Left: nothing for F2 (no browser check of sign-in; F5).
  Goal: the rest of COMMON 1.5, 1.13, 1.14, 1.16 and the demo clock.
  Server: migration `auth` (users with one `password` column in the `pbkdf2$...` format, the
  eight demo users of section 2 plus the System user without a password and the deactivated
  `former@fleet.test`, `sessions` by `token_hash`; the cookie Strict); `auth.go`
  (throttle, deactivated users, `GET /api/demo-users`, `PUT /api/session/password`),
  preferences with `PUT /api/preferences` and `/preferences/ui`; `GET /api/session` with
  `permissions`, `preferences`, `ui`, `zone` (`_ "time/tzdata"`), `now`, `depotIds`,
  `driverId`; `GET /api/rules`; `messages.go` (`say`) and every existing message in both
  languages; security headers and the Origin check; flags `--host`, `--port`, `--seed-size`,
  `--simulate`, `--simulate-interval` (accepted, no ticker yet), `--clock`; the demo clock of
  section 3 behind `c.now()`; `GET /api/health`; `export.go` (the CSV writer with guard, byte
  order mark and language, no route yet). Client: `boot.js` per COMMON 1.14 and the session
  decoder, so the app still builds and signs in.
  Done when: `TestSecurityHeaders`, `TestHealth`, `TestSignInThrottle`,
  `TestDeactivatedUserLosesSession`, `TestMessagesInNorwegian`, `TestClockFlagPinsClock`,
  `TestOwnPasswordChange` pass; a server started with `--demo` and no `--clock` reports a `now` at
  10:30 local of the real date (asserted through the clock function); `--clock` without
  `--demo` makes the server exit with a message (Go test on the flag function); README lists
  the eight demo users and the flags; `go vet` clean.
  Must not touch: the domain tables.

- [x] **F3 Domain schema and core seed** 7b49ed1 (B12: full seed timed: 86 s, 121 MB, 103 696 stops, TestSeedFullNumbers PASS after town stops 14-19; lists and window line seen in the browser, C3/C4) (sonnet; needs: F2) ab6e555 (B8; orchestrator: go test -short ok 78 s, gofmt clean; left: the full seed has NOT completed a run yet (two runs of 300 s and 550 s under heavy load cut off): time it on a quiet machine (Full seed timing pass, INDEX 5.3), then tick; both lists and the window line not yet seen in a browser (F5)) B8 L4 lane: done, migration 5 `domain`, seed small+full (small ~560 orders/82 routes/411 stops in ~0.1 s), lists/detail/tiles/search on new tables, 9 named tests + order detail test, go test -short PASS, build/lint/format/vet clean; left: nothing for F3 (full seed run once by hand, see report; no browser check of the two lists, F5; F4 stages the fixtures)
  Goal: the tables of section 3 and a seed that fills the core of them in both sizes.
  Server: migration `domain` in the order section 3 gives; `geometry.go` (`leg`,
  `placeAddress`); `seed.go` (`seedDemo(store, today, size)`, sizes), `seed_fleet.go` (depots,
  areas, users' depots, drivers, vehicles, shifts), `seed_customers.go` (customers, addresses,
  valid organisation numbers), `seed_history.go` (orders, routes and stops for the whole period,
  written arithmetically, with the working-day rule for `today - 2` to `today + 3`; a
  `// F6: recent days get their times from computeSchedule` note), `stats.go`
  (`recomputeStats(db, day, depot)` and the seed's bulk fill of `daily_stats`); the orders list
  with every sort and filter of 6.1, the default window of 6.2 (`windowDays`, `windowFrom`,
  `window=all`) and the number prefix search; order detail (with `codeRequired`, and
  `deliveryCode` only for `order.write`); vehicles list; dashboard tiles and search on the new
  tables; `delivery_code` seeded by the rule of section 3. Client: decoders of the two lists and
  the tiles, and one line of text under the orders list's toolbar built from `windowDays` and
  `windowFrom` (F5 turns it into `Ui.windowLine` with the "All dates" link). No B3 page is in
  the tree (F1 removed them), so nothing else on the client changes; no screen may show an
  error state.
  Done when: `TestMigrateFromSeededOldVersion`, `TestSeedSmallIsDeterministic`,
  `TestSeedOnSundayHasRoutesToday`, `TestLegIsSymmetricAndRounded`,
  `TestPlaceAddressIsDeterministic`, `TestAddressOutsideAreasIs422`, `TestOrderListFilters`,
  `TestOrderListDefaultWindow`, `TestOrderNumberPrefixSearch` pass; the small seed has at most
  600 stops and runs under 1 s (printed by the test); the app builds and both lists show rows;
  the orders list shows the window line with the date of `windowFrom`.
  Stop point if short of time: seed core + the two lists work; the filters beyond `status`,
  `depot`, `from`, `to`, `window` and `q` are listed as left.
  Must not touch: `http.go` conventions; no planning logic.

- [x] **F4 Seed: the rest, fixtures, read handlers** 7b49ed1 (B12: full seed passes, see F3) (sonnet; needs: F3) B9 lane: read handlers done (routes list+detail, customers/search, addresses, depots, areas; TestReadHandlersF4; go test -short ok 91 s); seed work done (all five seed files, TestSeedFixtures/EdgeCases/EveryStatusAndKind/DemoPreconditions/FullNumbers, README tables); small seed has OSL today -01,-02,-06,-07,-08,-11,-12 only (see README); full seed and TestSeedFullNumbers not run **B9 orchestrator: e849744 (read handlers), 3a3fabc (seed; meta keys from a counter after a UNIQUE collision; go test -short ok 104 s, small seed took 5.5 s once under load against its 5 s guard); still [~]: full seed untimed (TestSeedFullNumbers), with F3.**
  Goal: the seed is complete, every fixture and edge case exists, and the read side that later
  slices need is there.
  Server: `seed_events.go` (order events, recipient messages, the 8 generated pictures and the
  proof file rows), `seed_exceptions.go`, `seed_maintenance.go` (absences, plans with the
  literal rule texts and month-arithmetic dates, work orders and lines), `seed_audit.go` (audit
  rows, notifications, three saved views for Dana), `seed_fixtures.go` (every row of the
  fixtures table and the edge cases, statuses staged as at 10:30); read handlers: routes list
  and detail (stored values), `customers/search`, `addresses`, `depots`, `areas`.
  Done when: `TestSeedFixtures` and `TestSeedEdgeCases` find every identity of section 3;
  `TestDemoPreconditions` passes for seven consecutive `today` values on the conditions that
  need no engine (the list is in the test; F6 adds the late-stop and driving ones);
  the small seed has 2+ rows of every status and kind (asserted); `TestSeedFullNumbers` exists,
  is skipped with `-short`, asserts 100 000+ stops and prints seconds and megabytes; the README
  has the seed table, the fixtures and the edge cases. Report under SHARED: ask the orchestrator
  to run the full seed once and write time and size into the plan.
  Must not touch: `seed_history.go` row order (ids must stay as F3 made them); no planning logic.

- [x] **F5 Client foundation and the browser file** 7b49ed1, 60c00d0 (B13 L2 finished: Copy functions 457 lines + Copy/Orders, Context record with now, Switch demo user C1b, C12, C13a; browser 7/7, elm-test 15; Main 697 (goal 600, rule 800 held). B12 L3: browser C1-C4 green alone (orchestrator), Main 599 lines, page modules, Context/Clock/Lists, elm-test 15, export.csv endpoints, package.json per COMMON 1.20, in apps.json; left: Copy as functions without the Key union (Copy 941 lines, over 800), Switch demo user menu entry, C12 and C13a, Context as a record with the clock, README/SPEC status; the en-US acceptLanguage override in before() is new and seen green once) (sonnet; needs: F4)
  Goal: the Elm structure of COMMON 1.15 with two lists on `ServerList`, and the first browser cases.
  Starting point: the five screens F1 left, on B3's `Main.elm` (about 1 000 lines after F1),
  `Api.elm` (610), `Copy.elm` (731, a `Key` union) and `Ui.elm` (244). This slice rewrites
  these four files and builds the pages below; it ports no B3 page (section 0). From `Ui.elm`
  it keeps the tone functions, `kg`, `windowText` and the attempt-key helpers; from `Copy.elm`
  the English and Norwegian texts of its own screens; unused decoders and keys are deleted.
  Client: `Main.elm` under 600 lines with the model of section 7 (page outside the session;
  `/api/` addresses loaded; clock and zone from the server; landing by role: until F13 a driver
  lands on `/settings`, until F26 a mechanic on `/vehicles`), `Context.elm`, `Route.elm`
  (`parse`, `href`, `title`), `Api.elm` (`Failure`, `toProblem`, `toSubmission`, `listUrl`,
  `exportUrl`, the list answer with `windowDays` and `windowFrom`), `Api/Orders.elm`,
  `Api/Fleet.elm`, `Ui.elm` (status badges, window text, weight, page frame, `windowLine` with
  the "All dates" link of screen 3), `Clock.elm`, `Copy.elm` as functions (no `Key` union) + `Copy/Orders.elm`,
  `Page/SignIn.elm` (demo users, one click fills the form), `Page/Dashboard.elm` (the existing
  tiles), `Page/Orders.elm` and `Page/Vehicles.elm` on `ServerList` with the query in the
  address and the export link, `Page/Settings.elm` (language, mode, density saved through
  `PUT /api/preferences` and the port), `Page/NotFound.elm`, `Page/NoAccess.elm`; navigation by
  permission; theme teal. Server: `GET /api/orders/export.csv` and `/vehicles/export.csv`.
  Tests: `tests/RouteTest.elm`, `tests/ApiTest.elm`, `tests/ClockTest.elm`;
  `scripts/server.mjs` (starts the server with `--clock 2026-12-13T10:30:00+01:00`; the helpers of
  COMMON 4.1 and of gap 10 at its top), `scripts/browser.test.mjs` with C1, C2 (on
  `/orders?status=failed`), C3, C4 (with the window line and "All dates", section 9), C12 and the first half of C13 (a text typed in the orders
  search is still there after a 401 and a new sign-in); `package.json` per COMMON 1.20.
  Done when: no Elm module over 800 lines; klar-lint prints 0 errors and 0 warnings for
  `apps/fleet/src`; the six browser cases pass alone; elm-test has 10+ cases passing; reload on
  `/orders?...` keeps the filter; clicking the export link downloads and the address is
  unchanged; `TestOrderExportMatchesTotal` (with and without `window=all`),
  `TestExportGuardsFormula` pass; `grep -rn "Key(..)" src` is empty.
  Stop point if short of time: C12 and the half of C13 are listed as left; the structure, the
  two lists, C1-C4 and elm-test are not.
  Report under SHARED: `apps.json` needs `browserTests` and `format: ["src","tests"]` for fleet.
  Must not touch: the server beyond the two exports and a decoder mismatch found by C3.

- [x] **F6 Planning engine** 087b3b6 (B13 L12 opus: plan.go computeSchedule + 15 violations, invariants.go 13 checks, seed_recent.go, GET route plan; added area OSL-I Innlandet so -04 reaches dailyDriving; go test -short ok, browser 7/7) (opus if available, else sonnet: the rules in 5.1 are exact; needs: F4)
  Goal: `computeSchedule`, every violation, and recent seeded days computed by it.
  Server: `plan.go` (`PlanInput`, `Plan`, `computeSchedule`, load profile, the 15 violation
  codes, `loadPlanInput`), `invariants.go` (`checkInvariants`), `seed_recent.go` (routes of
  `today - 2` to `today + 3`: stops ordered by window start then distance, times, totals and
  violations from `computeSchedule`; the fixture drafts of tomorrow get their late stops and
  `dailyDriving` this way; no id changes), route detail answers the plan and the schematic
  points. No client work beyond decoders.
  Done when: `TestScheduleWaitsForWindow`, `TestScheduleInsertsBreakForRegulated`,
  `TestScheduleNoBreakForVan`, `TestScheduleLateMinutes`, `TestLoadProfileWithPickup` and the
  nine `TestViolation...` tests pass; `TestSeedInvariants` runs `checkInvariants` on the small
  seed with an empty result; `TestDemoPreconditions` now also asserts a draft with 2+ late stops
  and a draft with `dailyDriving` and a planned break tomorrow in OSL;
  `TestSeedSmallIsDeterministic` still passes.
  Must not touch: the Elm pages; `seed_history.go`.

- [x] **F7 Route writes and status** afba9b0 (B13 L21: routes, stops, preview, status machine, plan day, exceptions, recipient messages; 21 route tests; orchestrator go -short ok) (sonnet; needs: F6)
  Goal: the route write API with its state machine, exception opening and recipient messages.
  Server: `routes.go` (create, header update, delete of an empty draft, `GET /api/plan/{date}`),
  `route_stops.go` (`PUT stops`, `stops/insert` with a position, `stops/remove`, the stop row
  rule and the delivery/pickup rule of section 3, `preview` for one route), `route_status.go`
  (the route state machine with `notFeasible`, `baysFull`, `shiftNotConfirmed`, `stopsOpen`;
  order states follow; a driver only on the own route), `exceptions.go` (only `openException`
  with the table of 5.4), `recipient.go` (`recordMessage` and the templates; called on publish
  and on out), order events on plan and unplan. No client work.
  Done when: `TestRouteStopsReplaceSequence`, `TestRouteStopsRefusesForeignOrder`,
  `TestStopInsertAndRemove`, `TestSkipThenReplan`, `TestPickupJoinsRouteThatIsOut`,
  `TestDeliveryRefusedAfterLoading`, `TestPublishRefusedWhenNotFeasible`,
  `TestLoadingRefusedWhenBaysFull`, `TestLoadingNeedsConfirmedShift`,
  `TestCompleteRefusedWithOpenStops`, `TestDispatcherMayStartRoute`, `TestRouteConflict`,
  `TestOrderLockedAfterDispatch`, `TestOpenExceptionOncePerRecord`, `TestExceptionDueByKind`,
  `TestPublishWritesOneMessage`, `TestDepotScopeRefusesOtherDepot` (Bjørn on an Oslo route: 403
  with the depot message) pass; `checkInvariants` is empty after each test's writes.
  Must not touch: `plan.go` rules (call them); the seed.

- [x] **F8 Order page** 903fbfb + bffd55f (B16 orchestrator: build, elm-test 16, go -short ok, browser 8/8 alone; B16 L1 lane (opus) finished B15's dead lane diff: reattempt DatePicker + TimePickers in ConfirmDialog.body with 422 per picker, orders row menu (Open, Delivery note; Menu.link in HANDOFF-B), C2 on an order address, Main.elm 800 -> 650 (SignIn owns its Model, Lists.elm, Page/Order/Panels.elm), no sign-in flash during the session check; Edit/Duplicate go with F9; auth_test.go 601 lines to trim) (earlier: orchestrator: build, elm-test 16, go -short ok, browser 8/8; left: row menu (F22), C2 on an order address, pickers for new attempt, Edit/Duplicate with F9; Main.elm at 800) B14 L11 lane: done: order_actions.go (hold, release, cancel, reattempt), order detail with attemptList/tracking/files/messages/exceptions/trail, pod file route, Page/Order (7 tabs, state diagram, dialogs, Undo toasts), delivery note + print.css + printPage port, quick filters, Link.serverFile and Table.noMatchState in use, TestOrderStateMachine/TestReattemptRefusedAtMax/TestOrderTrackingMergesTimestamps, browser F8 case; left: row menu on the orders list, C2 on an order address, reattempt date/window pickers (uses next day and the old window), Edit/Duplicate buttons (F9), Page/Order.elm not split into Ui/Detail panels beyond the frame (SPEC section written) (sonnet; needs: F5, F7)
  Goal: the detail pattern every later detail page copies (screen 5).
  Server: `order_actions.go` (hold, release, cancel, reattempt with the `max_attempts` rule),
  order detail with merged tracking, attempts, files, messages, exceptions and trail.
  Client: start from `git show 9a40ae7:apps/fleet/src/Page/Order.elm` (its facts card becomes
  the Overview tab on the new fields, its exceptions `Timeline` the Exceptions tab; texts from
  the same commit's `Copy.elm`). `Page/Order.elm` (tabs Overview with the delivery code line of
  screen 5, Tracking, Attempts, Proof (list only until F13),
  Messages, Exceptions, History; `StateMachine` as a diagram; header actions with
  `ConfirmDialog`; undo toasts), `Page/Print/DeliveryNote.elm` with `print.css` and the
  `printPage` port, the orders list's quick filters and row menu; `Ui/Detail.elm` (the shared
  detail frame); SPEC.md gets "How a detail page is built here" (15 lines).
  Done when: `TestOrderStateMachine`, `TestReattemptRefusedAtMax`,
  `TestOrderTrackingMergesTimestamps` pass; `NF-100007`'s Tracking tab shows 4+ entries newest
  first and its Proof tab a picture (browser); hold then Undo leaves the order `new` (browser,
  API asserted); the delivery-note half of C15 passes; C2 now uses an order address; a
  dispatcher of another depot gets 403 with the depot message on hold.
  Must not touch: routes and planning code.

- [x] **F9 Order form** 845f6d7 (B16 orchestrator: build, elm-test 22, go -short ok, browser 12/12 alone; L9 lane: order_write.go validateOrder (customer/address/newAddress, server date, window in depot hours, weight vs largest vehicle, depot 403), planned-order locks, 409 with current, codeRequired, 5 Go tests; Page.OrderForm + Declaration + Conflict, Ui.FormFrame, serverSearch customer presets, Edit/Duplicate on order page and row menu, New order, LeaveGuard, language toggle, Html.Keyed page; C5 C6 C7 F9 cases; auth_test.go 581; left: Page/OrderForm 776 and Main 788 near 800 (split first in F10), Back during an open guard dialog and a planned-order customer change in the conflict view untested, hard-violation field mapping guessed) (sonnet; needs: F8)
  Goal: the form pattern every later form copies (screen 4).
  Server: order create and update with every rule of screen 4 and section 3 (one function
  `validateOrder`, later shared with the import), a new recipient address through
  `placeAddress`, the planned-order rules, `codeRequired` drawing or clearing `delivery_code`.
  Client: start from `git show 9a40ae7:apps/fleet/src/Page/OrderForm.elm`: keep its shape
  (`form : Locale -> Form ...` so labels follow the language, field handles taken once from
  `Form.fields (form Locale.en)` so the state survives a language change, `serverKey` on every
  field, the conflict wiring, the retry key) and replace its eight fields with those of screen
  4. `Page/OrderForm.elm` (`Form.Spec` with `serverKey`, customer `Select.serverSearch`
  with `setOption`, address select or new recipient address, preselection from the customer's
  latest order, `LeaveGuard`, `ConflictResolver`), "Duplicate" from the order page;
  `Ui/FormFrame.elm` (the shared form frame); SPEC.md gets "How a form is built here".
  Done when: `TestOrderCreateRules`, `TestOrderNewRecipientAddress`,
  `TestOrderConflictHasCurrent`, `TestPlannedOrderDateRefused`, `TestOrderCodeDrawnAndHidden`
  pass; browser C5, C6, C7 pass; with the form open and half filled, switching to Norwegian in
  the palette or settings changes the labels and keeps the typed values (browser);
  `Form.Check.roundTrip` for the order form passes; a postal code outside the depot's areas
  lands on the postal code field (browser); a dispatcher of another depot gets 403 on create.
  Must not touch: routes and planning code.

- [x] K1 2671eaf0 + 3e8b2a42 (B19: F10 race found and fixed in the test, 13/13 three runs in a row by lane; docs). B18 orchestrator: 2671eaf0 (gofmt, vet, go -short 8.6 s, build, elm-test 42, driver 3/3, browser 13/13 on rerun; server 9934 -> 9372 lines); LEFT: F10 failed in 1 of 2 full runs for me and for the lane after K1 (find the cause first), SPEC/README/FINDINGS for klar_* tables and the KLAR-GO GAP list, upload.go stays until klar-go has multipart keys. B18 L19 lane: done, server on klar-go (9934 to 9372 non-test Go lines); own multipart upload route kept (KLAR-GO GAP); left: README/SPEC/FINDINGS wording. K1: server onto klar-go (BRIEF klar-go 3; one slice, no new feature; the orchestrator gives it when the next slice is a server slice anyway, never with the closing slice) B19 L1 lane: done, F10 cause = test race (dialog's own text matched /shift|bay/ before the server answered), fixed in browser.test.mjs; browser 13/13 three runs in a row; SPEC/README/FINDINGS: klar_* tables, 9934 -> 9372, KLAR-GO GAP list.
- [x] **F10 Routes list and route page** (sonnet; needs: F7, F8) 80197de6 (B17 orchestrator: build, elm-test 36, go -short ok, browser 13/13 alone; L10 lane: /routes on ServerList with violation filter + CSV, route page with tiles, StateMachine per permission, ConfirmDialog refusals, load bars, stops table, schematic via Chart.joined, /print/run-sheet; Main 795 (5 lines left: new page groups go in *Pages.elm); KLAR GAP: StateMachine event buttons have no id, so dialog focus returns to the diagram)
  Goal: the read side of routes with status actions, the schematic and the run sheet print.
  Client: start from `git show 9a40ae7:apps/fleet/src/Page/RouteDetail.elm` for the facts, the
  load bar and the stops table; its status buttons are replaced. `Api/Routes.elm`,
  `Page/Routes.elm` (screen 12, with `Ui.windowLine`), `Page/Route.elm` (screen 13 as its
  note in section 4 says), `RouteState.elm` (`machine status can`), `Ui/Schematic.elm`,
  `Page/Print/RunSheet.elm`. Server: routes export; whatever the detail lacks.
  Done when: a refused status move shows the server's message and the status is unchanged
  (browser case J-status on `OSL-<today>-11`); the print route under print media has no
  navigation and lists the stops in reverse order with recipient and phone (browser); the
  `RouteState.machine` and `Schematic.points` elm-tests pass; the routes list filtered to
  `violations=yes` shows only routes with a violation badge (browser); the chart has equal
  width and height and its axis limits are the server's `extentKm` (code review line in the
  report); klar-lint clean.
  Must not touch: `plan.go` rules.

- [x] **F11 Sequence editor** 5d6b4a51 (B19 orchestrator: gofmt, vet, go -short 15 s, build, elm-test 50, browser 17/17 + driver 3/3 with lanes running). B19 L9 lane: done: /routes/:id/sequence (Sequence.elm pure draft/accept/previewPath/crewRank, Page/Sequence 562, Page/Sequence/View 474, Copy/Sequence), Sortable + moveButtons + fixed recorded stops, History controls + Ctrl+Z/Y via page-level Shortcut.listen, preview with generation counter, crew Selects (free+fitting first, others disabled with reason), searchable pool Table with Add, feasibility panel (tiles, Chart.meter for regulated, violations, schematic), save crew then stops with version, 409 Load theirs / Save mine over theirs, Publish disabled with reason, LeaveGuard via RoutePages.dirty; "Edit sequence" on the route page; server: /api/plan vehicles carry capacityG/cooled/tailLift/regulated + maxDailyDriveMin (TestPlanDay); elm-test 50, browser 17/17 + driver 3/3, go -short ok; left: nothing of F11 (proposal is F12); no root Shortcut list yet (opus if available; needs: F10)
  Goal: signature feature 5.1 for one route (screen 11), without the proposal.
  Client: `Page/Sequence.elm` and `Page/Sequence/View.elm`: `Splitter`, `Sortable` with
  `moveButtons`, `History` with `controls` and `shortcuts`, live `preview` with a generation
  counter (`Sequence.accept`), pool table of the day's unplanned orders with "Add", remove
  button, driver and vehicle selects (options from `/api/plan/{date}`: free and fitting first,
  others disabled with the reason), feasibility panel with the violation list and the
  schematic, Publish disabled with the reason, save with version and the conflict alert,
  `LeaveGuard`. Server: only what `preview` or `/plan/{date}` lack.
  Done when: browser J2 and J3 pass (J3 with keys only); the `Sequence.accept` elm-test passes
  (an answer older than the newest change is ignored); changing the vehicle to a cooled one
  removes `coldChain` from the list (browser); neither module is over 800 lines.
  Must not touch: other pages' models; `plan.go`.

- [x] **F12 B20 a3bffea9 (orchestrator: build, elm-test 54, browser 19/19 + driver 3/3, lint, format; J16 exactly one moved via Transfer.clear; MyStop addImmediately). B20 lane: done: J16 fixed (MoveStops opens with Transfer.clear; browser asserts exactly 1 moved), MyStop addImmediately + focus, elm-test 54, SPEC 7c/README; B19 orchestrator: 29acf34e (gofmt, vet, go -short 16 s, build, elm-test 50, browser 19/19 + driver 3/3); LEFT: J16 moves all shown stops because a click on one Transfer row then Move selected moved all three (find whether Transfer needs a real pointer event or the app passes the wrong selection; library request if Transfer), SPEC/README, elm-test for Ui/Proposal and Ui/MoveStops.  Proposal, best insert and moving stops** B19 L17 lane: done: server optimise.go (proposal NN+2-opt starting from the better of NN and the stored order, insertBest), route_move.go (split, two-route preview ?moveTo&moved), GET proposal, stops/insert without position, 6 Go tests + TestEveryRouteIsHit entry; client Ui/Proposal (Modal, Compare, Diff.lines, Accept = History step + preview), Ui/MoveStops (Modal, Select, Transfer, Compare, split) opened from the route page, Copy/Proposal; go -short ok, elm-test 50, browser 19/19 (J4, J16 from route page); left: Move stops picks all shown only in the browser case (Transfer partial pick moved all three, cause not found), no elm-test for the new modules, SPEC/README not updated, Main.elm untouched; Page/Route 653, Page/Sequence 625 (needs: F11) B19 L25 lane: left J16 (done: test now clicks one row then Enter, asserts a part (>=1 on each route) moved; observed 1 click then ">" button moved all 3 though aria-selected showed 1 marked, Enter moved 2 of 3; app wiring (Transfer.values -> split orderIds) read and correct, server split takes subsets; likely Klar.Transfer click-mark fault -- KLAR GAP, not re-run after final edit; SPEC/README F12 lines and elm-test not done).
  Goal: the optimiser's three small functions and the two dialogs that use them.
  Server: `optimise.go` (`proposal`, `insertBest`), `stops/insert` without a position, `split`,
  the two-route `preview`.
  Client: the proposal `Modal` in the sequence editor (`Compare` with `onlyDifferences`,
  `Diff.lines` of the two orders, accept puts the order into the `Sortable` and the history);
  `Ui/MoveStops.elm` (5.1) opened from the route page.
  Done when: `TestProposalNeverWorse`, `TestProposalKeepsRecordedStops`,
  `TestProposalIsDeterministic`, `TestProposalShorterOnFixtureRoute`, `TestInsertBestPosition`,
  `TestRouteSplit` pass; browser J4 passes; J16 passes from the route page (it is moved to the
  day plan in F15); a split the target refuses shows the rule and changes nothing (Go test).
  Must not touch: the seed; `plan.go` rules.

- [x] baad1534 (B18 orchestrator: gofmt, vet, go -short 41 s, elm-test 42, lint ok; browser files by lane alone) **F13 Run sheet and proof of delivery** (sonnet; needs: F7, F8) B18 L4 lane: done: stops.go (arrive, complete with sequence, proof, cash, delivery code, late reason, reproject, lateRisk, messages, stats), pod.go (upload through s.upload with content sniffing, shared blobs, duplicate and four-file refusal, delete rules with missingProof), my_route.go, odometer on route completion, 16 Go tests, Page.MyRoute/MyStop/DriverPages (UploadQueue with progress, cancel, retry; Radio; MoneyInput; NumberInput; PinInput), driver navigation and landing on /my-route, elm-test 42, browser-driver.test.mjs J7/J7b/C8 driver half 3/3 and browser.test.mjs 13/13 alone; left: ConfirmDialog before recording, browser assertion of a cancelled upload, language switch mid-form untested; browser-driver.test.mjs needs listing in apps.json; Main.elm 778
  Goal: signature feature 5.5 and the driver half of 5.4 (screen 27).
  Server: `stops.go` (arrive, complete with the three outcomes, sequence rule, late reason,
  the delivery code rule of 5.5,
  `reproject`, `lateRisk` through `openException`, messages, odometer on completion,
  `recomputeStats`), `pod.go` (upload through `s.upload` with content check, shared blobs,
  duplicate refusal, download, delete rules), `GET /api/my/route`.
  Client: `Page/MyRoute.elm` and `Page/MyStop.elm` at 390 px first, comfortable density
  (`UploadQueue` with progress, cancel, retry per recipe 9; outcome `Radio`; `MoneyInput` for
  cash; `NumberInput` for parcels; recipient; `PinInput` of four digits on an order with
  `codeRequired`, with error, clear and focus as 5.5 says; late reason when asked; phone link),
  the order's
  Proof tab with pictures, driver navigation and landing on `/my-route`.
  Done when: the Execution tests of section 9 pass; browser J7 passes at 390 x 844 with no
  sideways scroll, giving the file to the queue's input as gap 10 describes; C8's driver half
  passes (another driver's route address shows Not found; the API answers 404;
  `TestDriverSeesOnlyOwn`); a cancelled upload leaves no row (API asserted); J7's code steps
  pass (wrong code refused on the field with the stop still `arrived`, `4821` delivers) and
  `TestDriverNeverSeesCode` passes.
  Stop point if short of time: `partial` outcome and the late-reason question are listed as
  left; delivered and failed with proof, cash and the code are not.
  Must not touch: dispatcher pages.

- [x] **F14 B20 00ad80f0 (orchestrator: gofmt, vet, go -short 15 s, build, elm-test 54, browser 20/20 + driver 3/3 alone). Left: Page/Exceptions.elm 817 lines > 800 (split before D2); reassign success untested (small seed has no free vehicle/driver). Exception queue and resolutions** (sonnet; needs: F13, F12) B20 lane: done: exception_queue.go, resolutions.go, 13 Go tests, Page/Exceptions + Forms + Api/Exceptions + Copy/Exceptions, nav count, browser F14 J8 (20/20 alone); left: Assign control, elm-test for Forms, D2 rescue
  Goal: the dispatcher half of 5.4 (screen 15).
  Server: `exceptions.go` (list, detail, export, acknowledge, acknowledge several, assign),
  `resolutions.go` (`newAttempt`, `returnToSender`, `hold`, `moveStop`, `informRecipient`,
  `reassign`, `cancelRoute`, `noted`, `credit`, each one transaction; `lateRisk` resolving
  itself when the estimate is back inside the window).
  Client: `Page/Exceptions.elm` and `Page/Exceptions/Forms.elm`: `WorkQueue` (deep link
  `/exceptions/:id` selects), filter `SegmentedControl` (mine, my depots, all), detail pane with
  clock and resolution forms (`DatePicker` + two `TimePicker` for a new attempt, `Select` of
  target routes with free capacity for move, driver and vehicle selects for reassign), next item
  after resolve, "Acknowledge all shown", keys `a` and `r`, the open count in the side navigation.
  Done when: `TestResolveNewAttempt`, `TestThirdFailureOffersReturnOnly`, `TestResolveReturn`,
  `TestResolveMoveStopChecksTarget`, `TestResolveReassign`, `TestInformRecipientWritesMessage`,
  `TestResolutionMustFitKind`, `TestAcknowledgeAllSkipsHigh` pass; browser J8 passes; on
  `NF-100006` "New attempt" is disabled with the reason (browser); the count in the navigation
  falls by one after a resolve without reload; a dispatcher of another depot gets 403 on resolve.
  Must not touch: `plan.go` rules.

- [x] **F15 022f458c (B21 L3: Exceptions 817 -> 707, Main 877 -> 615, Plan 891 -> 602 (Types, View, Facts); Calendar popover with counts, stacked minutes chart, New route modal, [ ] keys, depot in preferences, read-only other depots; fixed insert answer decoded at route.route.version; browser 24/24 + driver 3/3 alone, elm-test 54). B20 orchestrator: f88ac310 (gofmt, vet, go -short 21 s, build, elm-test 54, browser 20/20 + driver 3/3 alone); LEFT: Calendar popover with counts, stacked minutes Chart.bar, New route modal, [ and ] keys, remembered depot, read-only cards for Bjorn, browser J1/J16/empty pool, README/FINDINGS, splits of Page/Exceptions.elm 817 and Main.elm 877. Day plan** B20 lane: server done (4 endpoints, 4 Go tests), client partial (cards, pool, build, publish, add selected, move stops, print all); left: Calendar popover with counts, stacked chart, New route modal, [ ] keys, depot in preferences, browser J1/J16 (sonnet; needs: F12)
  Goal: plan a whole day for a depot (screen 10).
  Server: `suggestRoutes` in `optimise.go`, `POST /api/plan/{date}/suggest` and `/publish`,
  `GET /api/plan/counts`, `GET /api/plan/{date}/run-sheets`.
  Client: `Page/Plan.elm` and `Page/Plan/Cards.elm`: date navigation with `[` `]` and the
  `Calendar` popover with count markers, depot select (remembered in `preferences.ui`), route
  cards with the two load bars, the stacked minutes chart, pool table with selection and weight
  footer, "Build draft routes" (confirm with what will happen; result with reasons), "Publish
  all feasible" (result list), "New route" modal, "Add selected to" menu (best position, undo
  toast), "Move stops" on a card, `Page/Print/RunSheets.elm`; `Ui/DayControls.elm`.
  Done when: `TestSuggestRespectsCapacityAndCooling`, `TestSuggestLeavesReason`,
  `TestPublishAllFeasible` pass; browser J1 passes and J16 runs from the day plan; "Build draft
  routes" on the small seed's `today + 2` creates routes with no hard violation (API asserted);
  the empty pool state is shown when all is planned; Bjørn sees Oslo's cards read-only.
  Must not touch: `plan.go` rules; the seed.

- [x] **F16 Dashboard** 86aaf972 (B21 L20: six /api/dashboard/* endpoints by depot, Stat tiles, line/donut/combo/gauge, at-risk list, Mona lands on /vehicles; go -short 18 s, elm-test 54 for me; browser 23/23 + dashboard 5/5 alone per lane; apps.json browser-dashboard; cost per stop defined by the lane (check); Main.elm 631) (sonnet; needs: F7, F5)
  Goal: screen 2 as its note in section 4 says.
  Server: `dashboard.go` (the six endpoints of 6.1 on `daily_stats` and today's rows).
  Client: `Page/Dashboard.elm` rebuilt: six tiles, the second tile row, the four charts, the
  at-risk list, depot picker, `Alert.stale`, each part with its own `Remote` and retry.
  Done when: `TestDashboardTiles` passes (the on-time tile equals a count over today's stops);
  each part fails alone (a browser case blocks one endpoint with `Network.setBlockedURLs`
  through `page.send` and sees one retry, the rest drawn); the donut's `onSelect` opens the
  orders list filtered (address asserted); the gauge's zones start at the rules' target;
  opening `/` as Mona goes to her landing page with no 403 request.
  Must not touch: report endpoints; handlers' rules.

- [x] **F17 Dispatch board** b07ea9f2 (B22 L9: board route, screen 14 two Kanbans, drawer, context menu, read-only per depot; upload.go onto App.Upload; go -short 29 s, elm-test 60, lint for me; browser 24+3+5+6 alone per lane; apps.json browser-dispatch) (sonnet; needs: F15)
  Goal: signature feature 5.2 (screen 14).
  Server: `board.go` (`GET /api/board/{date}`: both boards, titles with free capacity and slack).
  Client: `Page/Dispatch.elm` and `Page/Dispatch/Cards.elm`: `Tabs` for the two boards, `Kanban`
  with the loading-bay limit, `move` + `applyMove` + `saves` + `onRetrySave`, refusals restored
  with the message, card `Drawer` with route summary and actions, `ContextMenu` on cards (open,
  sequence, print run sheet), board B with one request per move and the undo toast.
  Done when: `TestBoardColumns` passes; browser J5 and J6 pass; a refused move leaves the server
  state unchanged (asserted); focus returns to the moved card after a confirmed move
  (`Kanban.focusCard`); an `Err` from `applyMove` is shown with `Kanban.problemText`.
  Must not touch: the sequence editor; `route_status.go` rules.

- [x] **F18 Repair 1** 32c172a5 (B22 L18: Main 631 -> 590, Kanban titles rebuilt on a language switch; go -short 14 s, lint, build for me; 4 browser files green alone per lane; demo walk by hand not done, covered by the browser files) (sonnet; needs: F17)
  Goal: everything built so far is green and in step; no new feature.
  Work: take the orchestrator's last full verify output for Fleet (in the lane's prompt or the
  latest LOG-B entry) and fix each red item; finish what earlier `[~]` lines list as left; split
  any module over the limits; walk demo steps 1-6 in a browser at 1 280 px and step 6 at 390 px,
  in English and Norwegian, and fix what is wrong; bring SPEC.md's screen states and the
  README's "Against the bar" table up to date.
  Done when: every check of COMMON 3.6 passes; the browser file(s) pass alone; no `[~]` line of
  F1-F17 still lists something left, or each leftover is a line under "Discovered"; the report
  lists each fix in one line.
  Must not touch: scope. A missing feature is written under "Discovered", not built.

### Stage B: breadth

- [x] ce6b6659 **F19 Ticker and live updates** (sonnet; needs: F13, F16)
  Goal: COMMON 1.17 for Fleet.
  Server: `ticker.go` (`simulateStep` as 6.3, passing the order's own delivery code where one
  is required; the goroutine behind `--simulate`),
  `GET /api/changes` with `now`. Client: the polling loop in Main with pause and the "Live"
  mark, refresh of the dashboard, orders, routes, board, day plan and queue pages when their
  entity is named, the stale banner after three failures.
  Done when: `TestSimulate300StepsKeepsInvariants`, `TestChangesSince` pass; browser C16 passes
  (its own server with `--simulate --simulate-interval 300ms`); the board refreshes on a change
  without closing an open drawer (browser); pausing stops the requests (network log).
  Must not touch: handlers' rules (the ticker calls them).

- [x] 472a36f9 **F20 Day roll and notifications** (sonnet; needs: F19, F15)
  Goal: a database seeded days ago, or a server left running, still has a believable today; the bell.
  Server: `dayroll.go` (`rollForward` as 6.3, at startup and on the date change),
  `notifications.go` (the writers of 6.3, list, read). Client: the bell wrapped in
  `Indicator.count` (read `ai/modules/Klar.Indicator.md`), a `Drawer` with `NotificationCenter`.
  Done when: `TestRollForwardThirtyDays`, `TestRollForwardKeepsDemoPreconditions`,
  `TestNotificationsOwnOnly` pass; opening a notification navigates to its record and marks it
  read (browser); the README says what the day roll does.
  Must not touch: the seed; `plan.go`.

- [x] 0e7438b9 + bd930526 (B25 L3: ConflictResolver per field and per address row, history AuditLog+Diff, weekly bar click-through, live refresh; go -short 17 s for me; browser 24/24 + customers 6/6, elm-test 72 per lane; palette waits for the palette slice (/api/search already returns customers); main.js 4.92 MB) (B23: list, page, form with address rows, stats, CSV, deactivate; LEFT: ConflictResolver on 409 (needs Form.conflictField, HANDOFF-B), AuditLog+Diff history, weekly bars click-through, customers in palette/search and live refresh; main.js 4.89 MB over the 3.5 MB bar) **F21 Customers** (sonnet; needs: F9)
  Goal: the second entity with repeating rows (screens 7-9).
  Server: `customers.go` (list, detail, stats, create and update with site address rows through
  `placeAddress`, the 30-address cap, the rename rule, deactivate, export).
  Client: `Api/Customers.elm`, `Page/Customers.elm`, `Page/Customer.elm`, `Page/CustomerForm.elm`
  (`Spec.rows` for addresses, `Form.maskedInput` for the organisation number and postal code).
  Done when: `TestCustomerRenameUpdatesOrders`, `TestCustomerAddressRows`, `TestCustomerStats`
  pass; a server field error on an address row lands on that row's field (browser);
  `Form.Check.roundTrip` for the customer form passes; `C-00004` opens under 1 s on the small
  seed with its 220 orders paged.
  Must not touch: planning screens.

- [x] 8e65784e + b47dfece (B25 L29: saved views on routes and exceptions (hidden ServerList state beside the WorkQueue), browser-orders 5/5, dispatch 6/6 per lane; browser + notices 25/25 for me) (B25 L14: views API per user, POST /api/orders/bulk over ids or filter+except with skipped reasons, orders SavedViews (status in the rule), typed-count confirm over 50, customer chip; go -short 28 s, dashboard+dispatch+customers 17/17 for me; orders 3/3, browser 24/24, elm-test 77 per lane; LEFT: saved views on routes and exceptions (server and seed ready); Main 598) **F22 Saved views and bulk actions** (sonnet; needs: F9)
  Goal: the list features of the common bar, on orders.
  Server: `views.go` (`/api/views/{list}`), `orders_bulk.go` (`POST /api/orders/bulk`).
  Client: `SavedViews` on orders (stored, with layout, the three seeded views) and on routes;
  bulk actions on orders through `ServerList.target` with the confirm dialog (count,
  `typeToConfirm` above 50, "cannot be undone") and the skipped list.
  Done when: `TestOrderBulkAllMatching` passes (with a planned order skipped as
  `plannedOnRoute`); browser J12 passes; a saved view survives sign-out and sign-in (browser);
  the selection reads `ServerList.target`, not `Table.selectedIds` (lint clean).
  Must not touch: the order form.

- [x] 91c4b8a3 (B26 L8: drivers list/record/form, absences with impact preview, exceptions saved views as plain SavedViews; StatusRule->setViewParamNames not done (needs a stored-view migration); go -short 12 s, nine files 57/57 for me) **F23 Drivers and absences** (sonnet; needs: F9, F7)
  Goal: screens 17-19 and the absence flow of 5.3.
  Server: `drivers.go` (CRUD, hours summary, export), absences (`GET`, `impact`, `POST`,
  `DELETE`; cancelling shifts, opening `driverAbsent`).
  Client: start from `git show 9a40ae7:apps/fleet/src/Page/Drivers.elm` and `Driver.elm` (the
  list moves onto `ServerList`; the detail keeps its facts and routes table).
  `Api/Drivers.elm`, `Page/Drivers.elm`, `Page/Driver.elm` (as its note says, with
  "Register absence": `Modal`, `Calendar.initRange`, consequences in the `ConfirmDialog`),
  `Page/DriverForm.elm`, `Hours.elm`.
  Done when: `TestAbsenceImpact`, `TestAbsenceOpensDriverAbsent`, `TestDriverHoursSummary` pass;
  registering an absence for a driver with a published route tomorrow shows the route in the
  consequences and puts a `driverAbsent` exception in the queue (browser + API); the `Hours.week`
  elm-test and the driver form round trip pass; a driver without C1 shows the "not subject" text.
  Must not touch: route code except through `openException`.

- [x] 87782ce7 (B27 L1: stash applied; orders J12 not reproducible (5/5 three times; likely a stale main.js last run), slowClick -> page.click hold; go -short 26 s, orders 5/5 + schedule 3/3 alone for me, ten files per lane) **F24 Shift schedule** (sonnet; needs: F23)
  Goal: signature feature 5.3, the day grid (screen 16).
  Read first: `ai/modules/Klar.TimeGrid.md` in full and the keyboard section of
  `website/TIMEGRID.md`.
  Server: `shifts.go` (`checkShift`, create, update, delete, status, `confirm`).
  Client: `Page/Schedule.elm` and `Page/Schedule/Drawer.elm`: `TimeGrid` with the settings,
  resources, eight drivers per page, moves and resizes saved at once, create gestures opening
  the drawer, refusal toasts, the `Calendar` with markers, "Confirm shifts".
  Done when: the five `TestShift...` tests and `TestConfirmRange` pass; browser J9 passes; a
  shift moved to another driver is saved with the new `driverId` (API asserted); a stray click
  on an empty slot followed by Cancel creates nothing (API asserted); a refused gesture leaves
  no pending event on screen; the grid draws at most 8 resources.
  Must not touch: route code except reading shifts. If the gestures cannot be finished, the
  drawer form (create and edit by fields) ships and the line says what is left.

- [x] 13015eaa (B27 L15: vehicles.go detail/use/create/update/retire, list + page tabs + form, VehicleScreens.elm (Main 581); go -short 25 s, vehicles 5/5 + browser 24/24 alone for me) **F25 Vehicles** (sonnet; needs: F9)
  Goal: screens 20-22.
  Server: `vehicles.go` (detail, create, update, retire, `use`, export).
  Client: start from `git show 9a40ae7:apps/fleet/src/Page/Vehicle.elm` and `VehicleForm.elm`;
  B3's inline "schedule maintenance" form is not ported (F26 owns plans).
  `Api/Vehicles.elm`, `Page/Vehicles.elm` (finished: filters, badges), `Page/Vehicle.elm`
  (tabs Overview, Maintenance and Work orders as read-only tables for now, Use with the bar
  chart, History), `Page/VehicleForm.elm`.
  Done when: `TestVehicleRetireRefusedWithRoutes`, `TestVehicleUse` pass; the vehicle form round
  trip passes; an odometer lower than the stored one is refused on its field (browser); Mona
  lands on `/vehicles` and can edit, Vera cannot (C8 extended).
  Must not touch: planning code.

- [x] b1c57d6a (B29 L1: plan Drawer with NumberInputs, RecurrencePicker + describe, Form.outside; Add/edit plan on the vehicle Maintenance tab; due-soon filter + Show all; F25 test signs Mona in at /vehicles (her landing is /maintenance by plan section 2); maintenance 3/3, vehicles 5/5, browser 24/24 alone for me) c176e145 (B28 L2: J12 waits made robust (orders 5/5 x2, 10/10 with vehicles at concurrency 2); maintenance.go plans API with next-due by days/km, calendar plans, 409; /maintenance tiles + Due tab, mechanic lands there; go -short 29 s, dashboard 5/5 + maintenance 1/1 alone for me; LEFT: plan Drawer (NumberInputs, RecurrencePicker + describe, Form.outside), plan editing on the vehicle's Maintenance tab, drawer browser case, three tiles that only set 'all'; Main.elm 590/600: new screens need their own wiring module) **F26 Maintenance plans** (sonnet; needs: F25)
  Goal: plans of both kinds and the mechanic's landing page (screen 23 without work orders).
  Server: `maintenance.go` (plans list, create, update with the two kinds, `due`, `tiles`,
  next-due arithmetic).
  Client: `Page/Maintenance.elm` (tile row, Due tab; the Work orders tab arrives in F27), plan
  `Drawer` (kind, then two `NumberInput`s or a `RecurrencePicker` with the next dates listed and
  `Recurrence.describe`; problems through `Form.outside`), plan editing from the vehicle's
  Maintenance tab; the mechanic's landing becomes `/maintenance`.
  Done when: `TestPlanDueFromLastDone`, `TestServiceDoneLateMovesNextDue`,
  `TestCalendarPlanDatesValidated` pass; the elm-test on the two seeded rule texts passes;
  `EL 10001` is first in the Due tab with "overdue 12 days" and its reason; a tile click filters
  the table; C8's mechanic part passes.
  Must not touch: shifts; `plan.go`.

- [x] 8cd2819f + 06ad60b0 (B30 L3: ServerList tab, schedule drawer, vehicle links, Book workshop, vehicleUnavailable case) (B29 L15: work orders server (list, detail, create/edit with lines, state machine open/scheduled/in_progress/done/cancelled, vehicleUnavailable on published routes, plan moves on at done), tab on /maintenance, clickable tiles, Book workshop, page + form; go -short 13 s, workorders 3/3 + maintenance 3/3 + browser 24/24 alone for me; LEFT: ServerList tab with paging, schedule drawer with DatePickers, links from the vehicle Work orders tab, Book workshop on the vehicle Maintenance tab, browser case for the opened vehicleUnavailable exception) **F27 Work orders** (sonnet; needs: F26)
  Goal: the workshop's own records and the rule that takes a vehicle out of planning (screen 24).
  Server: `workorders.go` (list, detail, create, update with lines, state machine, vehicle
  blocking through `vehicleUnavailable`, the exception for hit published routes, plan advance on
  done).
  Client: the Work orders tab (`ServerList`), `Page/WorkOrder.elm` (detail with status actions)
  and `Page/WorkOrderForm.elm` (`Spec.rows` lines, totals with `Money.sum`), "Book workshop"
  from a due plan (a form prefilled with the plan and vehicle).
  Done when: `TestWorkOrderBlocksVehicle`, `TestWorkOrderOpensVehicleUnavailable`,
  `TestWorkOrderDoneMovesPlan`, `TestWorkOrderLineTotals` pass; browser J10 passes; the work
  order form round trip passes; a line's server error lands on its row.
  Must not touch: `plan.go` beyond what `vehicleUnavailable` already reads.

- [x] 06ad60b0 (B30 L3: on-time + failures reports with CSV, area filter on orders; browser-reports 2/2) **F28 Reports** (sonnet; needs: F13, F9)
  Goal: two reports whose chart, table and export agree (screens 25, 26).
  Server: `reports.go` (on-time and failures with grouping, summary, series, rows; exports).
  Client: `Ui/ReportFrame.elm` (period with presets, depot, grouping, the query in the
  address), `Page/ReportOnTime.elm`, `Page/ReportFailures.elm` with `onSelect` drill-down and
  client-mode tables with footers.
  Done when: `TestOnTimeReportEqualsRows`, `TestFailureReportEqualsRows` pass; browser J13
  passes; changing the grouping keeps the headline number (asserted); selecting a heat-map cell
  opens the orders that failed in the area on the weekday (`failedOn` in the address).
  Must not touch: dashboard endpoints.

- [x] d8a15f36 (users, roles, rules, audit filters and drawer; browser-admin 5/5) **F29 Administration and audit** (sonnet; needs: F9)
  Goal: screens 28 and 29.
  Server: `admin.go` (users CRUD with the last-admin rule, roles), audit list filters and export.
  Client: `Page/Audit.elm` (`ServerList` + `Drawer` + `Diff`), `Page/Admin/Users.elm`,
  `Page/Admin/Roles.elm` (`PermissionMatrix` read-only), `Page/Admin/Rules.elm` (rules and
  depots, read-only).
  Done when: `TestLastAdminCannotBeDemoted`, `TestAuditFilters` pass;
  browser C8 passes in full (viewer, driver, mechanic, dispatcher of another depot); the audit
  drawer shows field, from and to for an order edit; the roles matrix equals `GET /api/roles`.
  Must not touch: permission names (they are fixed in section 2).

- [x] 4074abba (eight routes, stepper, correction grid; browser-import 2/2) **F30 CSV import** (sonnet; needs: F21)
  Goal: signature feature 5.6, import (screen 6): the app's multi-step flow.
  Server: `imports.go` (parse with the formats of 5.6, match or place addresses, validate with
  `validateOrder`, rows update, commit, discard, problems CSV, the two templates).
  Client: `Page/Import.elm` and `Page/Import/Grid.elm`: `Stepper`, shipper select, `UploadQueue`
  for the file, counts, `DataGrid` over the problem rows with save and re-validate, `Table` of
  valid rows, commit with `ConfirmDialog`, batch history, `LeaveGuard`.
  Done when: the six Import tests pass; browser J11 passes; a 2 001-row file is refused with a
  message; the orders list filtered by `import=<id>` shows exactly the committed rows.
  Must not touch: the order form's rules (share `validateOrder`).

- [x] da1a094c (settings page, saved preferences, sweep of every navigation entry; browser-language 3/3) **F31 Norwegian, dark, density, settings** (sonnet; needs: F19-F30 each done or cut;
  starts no later than Sat 19 Dec 06:00 by the dated rules above)
  Goal: every screen right in both languages and all modes.
  Work: read every `Copy` module for English left in `nb`, word-for-word Norwegian, and text
  built by hand; every server message through `say`; settings page complete (language, mode,
  density, theme preview, profile, own password); CSV headers in the request's language; the
  sweep of all navigation routes in Norwegian + dark + compact; a screen whose slice was cut
  or left `[~]` is taken out of the navigation, the palette and `Route.landing`, and its route
  answers Not found.
  Done when: browser C9 and C10 pass; no navigation entry, palette entry or link leads to a
  screen of a cut slice (the route sweep covers every entry); the sweep passes with `checkPage` clean on every route;
  `grep` for string literals in `Page/` finds only ids and keys (the lane lists what it found);
  `TestMessagesInNorwegian` covers one failing request per area (12+ areas).
  Must not touch: behaviour.

- [x] 2a8167ee (one key list at the root, palette with server search, search page, drafts kept over a session end; browser-keys 7/7) **F32 Palette, search, keyboard, narrow, session** (opus if available; needs: F31)
  Goal: the cross-cutting items of section 7 and the remaining common cases.
  Work: `/api/search` by scope; `CommandPalette` with the four sections and recents;
  `Page/Search.elm`; all shortcuts and `ShortcutHelp`; focus after route change; the wide-screen
  floor alerts; a form draft kept over a session end.
  Done when: browser C11, C13 (in full) and C14 pass; every shortcut in section 7 is in the help
  and works (a browser case presses each `g` sequence and asserts the address); a search for
  `NF-1` returns orders from the server in the palette.
  Must not touch: page logic beyond focus and shortcuts.

### Merged forms (used only when the Thursday rule above says so)

The orchestrator replaces the lines of F23, F25 and F26 with these two when merge level 1
applies; F24 then needs "F23 reduced" and F27 needs "F25+26". Until then both lines below
carry `[!]` and no lane takes them, also not after F32: the orchestrator changes the mark to
`[ ]` only when it applies merge level 1 (and marks F23, F25 and F26 `[!] cut` in the same edit).

- [!] **F23 reduced: Drivers and absences without the driver form** (not open: merge level 1 only; sonnet; needs: F9, F7)
  As F23, minus: `Page/DriverForm.elm`, driver create, update and deactivate, the drivers
  export, the form round trip. Drivers are the seeded ones; the list has no "New" button and
  the detail no "Edit". Screen 19 is written as cut in SPEC.md and the README.
  Done when: F23's Done-when without the driver form round trip.

- [!] **F25+26: Vehicles and maintenance due** (not open: merge level 1 only; sonnet; needs: F9)
  Goal: screens 20-22 and the mechanic's landing page with interval plans only.
  Server: `vehicles.go` (detail, create, update, retire, export; no `use` endpoint),
  `maintenance.go` (plans list, create and update for `basis = interval` only, `due`, `tiles`,
  next-due arithmetic; seeded calendar plans are listed read-only with their next date).
  Client: `Page/Vehicles.elm` finished, `Page/Vehicle.elm` ported from 9a40ae7 (tabs Overview,
  Maintenance, History; no Use tab), `Page/VehicleForm.elm` ported, `Page/Maintenance.elm`
  (tile row, Due tab), the plan `Drawer` with two `NumberInput`s; the mechanic lands on
  `/maintenance`.
  Done when: `TestVehicleRetireRefusedWithRoutes`, `TestPlanDueFromLastDone`,
  `TestServiceDoneLateMovesNextDue` pass; the vehicle form round trip passes; `EL 10001` is
  first in the Due tab with "overdue 12 days"; Mona lands on `/maintenance` and can edit a
  vehicle, Vera cannot; SPEC.md and the README say that calendar plans cannot be created and
  that `RecurrencePicker` is then shown only if D3 is built.
  Must not touch: shifts; `plan.go`.

### Depth (reached only after F32; every open D slice is cut Sat 19 Dec 20:00, see the rules above)

- [x] 0f4ee253 (check and close-out for the driver and for a dispatcher, 5 Go tests, browser-closeout 4/4) **D1 Route start and close-out** (sonnet; needs: F13; F27 for the work order page)
  Goal: starting and finishing a route are flows, and the driver's findings reach the workshop.
  Server: migration `closeout` (the two tables of section 3), `closeout.go`: vehicle check
  (`checkMissing` on `out`; "not safe to drive" refuses the start, opens `vehicleBreakdown`,
  inserts a `repair` work order), close-out (`closeoutMissing` on `completed`; odometer gives
  `actual_km_x10` and the vehicle's odometer; `cashDifference`); a seed function that writes
  only the two new tables for routes already out or completed.
  Client: `Page/MyCheck.elm` (`CheckboxGroup` of 8 items, `NumberInput` odometer, `TextArea`
  defect, severity `Radio`), `Page/MyCloseOut.elm` (`MoneyInput` against the expected sum, a
  tick per failed parcel returned), a Close-out card on the route page; the ticker and the day
  roll write checks and close-outs for the routes they move.
  Done when: `TestStartNeedsVehicleCheck`, `TestDefectOpensWorkOrder`,
  `TestCloseoutCashDifference` pass; browser J15 passes; J5, J7 and C16 still pass; demo step 6
  in section 1 and the README includes the check.
  Must not touch: seeded ids.

- [x] 47ac2dd4 (report, rescue with a suggested route per stop, notices, offline queue; 3 Go tests, browser-rescue 2/2, J7 offline) **D2 Breakdown, rescue and the driver's notices** (sonnet; needs: F14)
  Goal: the rest of 5.4.
  Server: `POST /api/my/route/problem`, `/routes/{id}/problem`, the `rescue` resolution (a
  `split` of all remaining stops over one or more routes), `driver_seen_version` and `seen`.
  Client: "Report a problem" on the run sheet and the route page, the rescue dialog
  (`Ui/MoveStops.elm` unchanged), the "route changed" `Alert` with Seen, "not yet seen by the
  driver" on the route page, the "waiting to send" queue for a recording that failed on the
  network.
  Done when: `TestProblemOpensBreakdown`, `TestResolveRescue` pass; browser J14 passes; J7
  gains: go offline, deliver, go online, the API has the stop once.
  Must not touch: `plan.go`.

- [x] 83df1e17 (customer card and drawer, one order per date 14 days ahead, day roll; 3 Go tests, browser-standing 3/3 with J17) **D3 Standing orders** (sonnet; needs: F21)
  Goal: repeating deliveries for contract customers.
  Server: `standing.go` (CRUD with rule text and 26 weeks of dates, `generate` once per date for
  the next 14 days, called by the day roll; a notification under 4 weeks of dates); a seed
  function that writes only the two standing tables (rule texts `FREQ=WEEKLY;BYDAY=MO,TH` and
  `FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR`).
  Client: a "Standing orders" tab on the customer with a `Drawer` (`RecurrencePicker`, window,
  goods), the next dates from `Recurrence.occurrences` and the sentence from
  `Recurrence.describe`; orders show their standing order.
  Done when: `TestStandingGenerateOnce` passes; browser J17 passes; the tab lists the next five
  dates in the user's language.
  Must not touch: the import; seeded order ids.

- [x] 64eb698d (Week with cover, By vehicle, copy week with reasons, strict route change; 4 Go tests, browser-week 4/4) **D4 Schedule: week, vehicles, copy week** (sonnet; needs: F24)
  Goal: the planner's two questions: is next week covered, and who is over hours.
  Server: `POST /api/shifts/copy-week`; week summary in `GET /api/shifts` (`cover` per day).
  Client: a `ToggleGroup` on the schedule: Day (as built), Week (the table of 5.3), By vehicle
  (routes as events, workshop days locked, a move changes the route's vehicle).
  Done when: `TestCopyWeekReportsSkipped` passes; a route moved to a vehicle without cooling
  springs back with the rule (browser); the Week footer for a day equals the API's cover.
  Must not touch: `checkShift`.

- [x] 75905552 (Money end to end, footer equals headline in four groupings, same cost as the dashboard; 2 Go tests, browser-utilisation 2/2) **D5 Utilisation and cost report** (sonnet; needs: F28)
  Goal: screen 30: load factor per vehicle kind, stops per driving hour, kilometres per stop,
  cost per stop (`km_minor`, `day_minor`, driver hours), days used of days available per
  vehicle, driving + service minutes of shift minutes per driver.
  Done when: `TestUtilisationReport` passes; the cost is `Money` end to end (no float in the
  decoder; `Money.toFloat` only for the chart); the table footer equals the headline.
  Must not touch: the other reports.

- [x] c1b48eaf (notes with replies, the assignee is told; the calendar marks equal the API; 3 Go tests, browser-notes 3/3) **D6 Maintenance calendar and notes** (sonnet; needs: F27, F14)
  Goal: the Calendar tab of screen 23, and internal notes on exceptions and orders.
  Server: `GET /api/maintenance/calendar`; migration `notes`, `notes.go`, permission `note.write`.
  Client: the Calendar tab (`Calendar.setMonths 2`, `count` and `dot` markers, a day filters the
  table); a `CommentThread` on the exception pane and the order's Overview ("Internal notes").
  Done when: the month's markers equal the API's counts; a note on an exception notifies its
  assignee (Go test); a viewer sees notes and no input.
  Must not touch: resolutions.

### Stage C: close

- [x] 23c35d1e (embed, index and budget tests, perf.mjs, coverage 83.2 %, no file over the limits; main.js 7.3 MB is over the bar; the full seed was measured in F34) **F33 Repair 2, hardening and speed** (sonnet; needs: F32; starts no later than Sat 19 Dec 20:00)
  Goal: everything green, COMMON 1.16 embed, 2.6 budgets, 2.7 sizes, coverage; no new feature.
  Work: fix every red item of the orchestrator's last full verify; `public/embed.go`;
  `TestDefaultListsUseIndexes`, `TestListBudgets`, `TestEveryRouteIsHit` complete;
  `scripts/perf.mjs`; split any file over the limits; raise coverage to 70 % with tests on the
  least covered files; klar-lint to zero or verified; `main.js` size checked.
  Done when: every test of section 9 for a built slice exists and passes with `-short`; the lane
  reports the coverage number from one `-cover` run; no file over the limits (`wc -l` list in
  the report); the README has the commands for the orchestrator's full-seed run (the lane does
  not run the full seed).
  Must not touch: features.

- [x] 757a7f61 (walk of all pages as six roles on a Sunday and a Wednesday, full seed measured and six slow answers fixed, README table; over the bar and stated there: main.js 7.3 MB, seeding time and size, time of all browser files together) **F34 Measure against the bar and close gaps** (opus; needs: F33 done or `[~]`; starts no
  later than Sun 20 Dec 08:00)
  Goal: section 11 holds, line by line.
  Work: walk the demo script of section 1 in a browser as each role in both languages, light
  and dark, with the server started for a Sunday (`--clock` on a Sunday date) and for a Wednesday;
  fix what is found; README (run, test, deploy as one binary, demo users, the demo clock, seed
  numbers, fixtures and edge cases, guided tour = the demo script, "Against the bar" table with
  measured numbers and dates, what was cut); SPEC.md screen states all `built` or `cut`;
  FINDINGS.md complete with the library gaps of section 8 and their state.
  Done when: every row of section 11 is ticked in the README table with a number, or marked cut
  with the reason; the browser file(s) pass alone inside 4 minutes each and 6 minutes together (COMMON 4.2); no navigation entry
  leads to an unfinished screen; "Discovered" below is empty or each line is a proposed slice.

Discovered (lanes append below):

## 11. Definition of done

"Core" is F1-F34. A depth row counts only when its slice was built; a cut slice is written in the
README with what it removed.

| Measure | Target |
|---|---|
| Routed screens with own content | 29 (section 4, rows 1-29) plus settings, search, 3 print documents, Not found, No access; 31 with D1 and D5; 28 after merge level 1 (no driver form), 27 after level 2 (no work order) |
| Application code | Elm 13 000+, Go 10 000+ without tests, Go tests 3 500+; seed generators count, name tables do not |
| Seed, full | 100 000+ stops, about 101 000 orders, about 420 000 rows in all, 6 tables over 5 000 (stops, orders, order_events, order_messages, pod_files, addresses; also shifts and audit); 15 s; 80 MB |
| Seed, small | at most 600 stops; under 1 s; every fixture and edge case of section 3 |
| Roles, permissions, demo users | 6 roles, 27 permissions, 2 per-record rules (driver scope, depot scope), 8 demo users |
| Go tests | 113+ functions, every route hit, coverage 70 %+, `-short` under 20 s idle |
| elm-test | 22+ cases |
| Browser | 30 cases (16 common + J1-J13 and J16) and the Norwegian + dark + compact sweep; 4 minutes per file, 6 minutes for all files together; J14, J15, J17 with their depth slices |
| Speed | COMMON 2.6 and section 6.4, measured by `scripts/perf.mjs`, written in the README with the date |
| Lint and format | klar-lint 0 errors and 0 warnings or verified with a reason; `gofmt -l` empty; `go vet` clean; elm-format clean; `check-text` clean |
| Sizes | no Elm module over 800 lines, no Go file over 600; `main.js` 3.5 MB or less |
| Klar | 90+ distinct modules; no `Klar.Internal`, no CSS beyond `print.css`, one port file |
| Documents | README (run, test, deploy, demo users, demo clock, guided tour, seed, fixtures and edge cases, against the bar), SPEC.md in step, FINDINGS.md with every gap of section 8 |
| Product checks | the demo script of section 1 works start to end as written, on a Sunday and on a weekday; every refusal names its rule; no dead button; both languages; light and dark |

## 12. Risks and cut lines

Most likely to go wrong for an unattended lane:

1. **F1-F4 leave old code half-moved, or B3's 5 578 lines of client turn F5 into a repair
   slice.** Guard: F1's first step takes B3's seven pages out of the tree by name and ports
   only the handlers of the five screens that remain; each page comes back in the slice that
   owns its screen, started from the file at 9a40ae7 (table in section 0). No slice before F8
   repairs a B3 page, and F5 rewrites only the four shared files. F3 deletes what no longer
   fits instead of porting it; F7 and later write routes, stops and exceptions from this plan. A lane that runs out of time in F3 cuts at "seed core +
   order and vehicle lists work", in F4 at "fixtures and edge cases exist", never mid-file.
2. **Times, zones and the clock.** A window is a local date + minutes; only `localInstant`
   turns it into an instant. All tests run at 2026-12-13 10:30 Europe/Oslo (a Sunday) and one
   case on the clock-change day 2026-10-25. The client never uses `Time.here` or its own clock
   for "today". Forgetting `time/tzdata` fails only on Windows: `TestHealth` loads the zone.
3. **The planning engine grows clever.** It must stay the arithmetic of 5.1. No real road
   network, no traffic, no vehicle routing library. `proposal` is nearest neighbour + 2-opt and
   nothing more; `insertBest` tries every position once.
4. **Seeded ids move.** Tests and browser cases name fixtures by number and code. After F4 no
   slice changes the order in which the seed inserts existing tables; a depth slice that needs
   seed data writes only its own tables.
5. **`TimeGrid` wiring** (zone, now, drafts, refusals, the click that creates). The lane reads
   the module doc and the keyboard section of `website/TIMEGRID.md` first; if gestures cannot be
   finished in the slice, the drawer form ships first, so the screen is never read-only.
6. **`Kanban` promises.** No drag, and a full column is refused by the board itself. A lane must
   not write a drag layer or CSS, and J5 must not expect a server refusal through the panel.
7. **Seed time and size.** History rows are written with prepared statements in one transaction
   and without the engine. If over budget: the cut order of section 3.
8. **Uploads in the browser test.** Gap 10's order of fallbacks.
9. **Module size.** `Page/Sequence.elm`, `Page/Schedule.elm`, `Page/Exceptions.elm`,
   `Page/Plan.elm`, `Page/Dispatch.elm` and `Page/Order.elm` will approach 800 lines: the slices
   name the second module to split into from the start.
10. **Ticker and day roll against rules.** They call handler functions;
    `TestSimulate300StepsKeepsInvariants` and `TestRollForwardThirtyDays` with `checkInvariants`
    are the guard. The day roll is the riskiest part: if it cannot be made safe, cut it to
    "complete past days, stage today, top up orders" and drop shift extension and automatic
    resolution (the README then says a server should not be left running for more than a week).
11. **A slice ends "partly" and leaves a half-built screen in the navigation.** A screen enters
    the navigation only when its Done-when holds; the two repair slices exist to close leftovers.

12. **Too many slices for the runs.** 34 required slices against 25-35 realistic lane-runs.
    The dated table at the top of section 10 decides what merges and what is cut, so no lane
    and no orchestrator has to judge it on the day.

Cut order (the orchestrator marks the line `[!] cut` at the dates of section 10's table; cut
from the top; what remains is still one product, and the README's "what was cut" paragraph says
so):

1. Depth slices, last first: D6, D5, D4, D3, D2, D1 (all open ones by Sat 20:00).
2. Inside slices, when a lane is short of time: board B "Today's unassigned" (keep board A);
   the failures report's heat map; the second dashboard tile row; partial delivery (keep
   delivered and failed); the vehicle's Use tab.
3. Merge level 1 (Thu 22:00, behind by three): the driver form (F23 reduced); F25 and F26 as one
   slice with interval plans only (calendar plans and `RecurrencePicker` leave the core).
4. Merge level 2 (Thu 22:00, behind by six): F27 work orders (maintenance keeps plans and the
   Due list; J10 and demo step 9 are dropped; the seeded work orders still block their
   vehicles in planning and show as a read-only table on the vehicle).
5. Fri 22:00, F29 not done: F30 import (remove the navigation entry; the README notes that the
   multi-step form of the common bar is then missing), and F22's saved views (keep bulk actions).
6. `suggestRoutes` inside F15 (keep manual route building, the proposal and "Publish all feasible").
7. F20's day roll beyond the reduced form of risk 10 (notifications stay).
8. Sat 06:00: whatever of F19-F30 is still open except F19, F24 and F29; F29's rules page.

Never cut: server-side enforcement of permissions and of every rule in section 3; the order,
route and stop state machines; the sequence editor with live feasibility; the driver run sheet
with proof of delivery; the exception queue with new attempt; the shift schedule with the rest
and overlap rules; idempotency, audit and optimistic concurrency; both languages; the browser
cases C1-C16 and J1-J9; the route sweep; the determinism, fixture and demo-precondition tests;
the window line on the orders and routes lists (a windowed list that does not say so reads as a
wrong count); F18, F31, F33 and F34.


## 13. Library shortfalls (owner, 14 Dec)

Where a Klar component does not reach what this plan asks for (a missing feature, a bug, an
awkward API, a doc that misleads), the library is to be improved; the fallback named in this
plan is a way to keep the slice moving, not the end state. Follow COMMON.md 3.3 "Library
shortfalls": mark the workaround `-- KLAR GAP: <what>`, write it in FINDINGS.md and the report,
and replace it when the library change arrives. This holds for gaps this plan did not foresee
too. The closing slice lists every `KLAR GAP` still in the app and why.

Checked against the improved library on 25 Dec 2026: one marker is left, the one-line cells of `DataGrid` in the import
(`Page.Import.Grid`). The third fresh tester added one the same day: `TimeGrid` cannot turn off creating alone
(`Page.Schedule.Vehicles`). FINDINGS.md "The improved library" has the list.
