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
2. built (F16, 16 Dec 2026): Dashboard (Operations today): six tiles, a second row (week against target, first-attempt rate, cost per stop), on-time line, status donut (opens the orders list filtered), hourly combo, on-time gauge against the target, the five routes most at risk; depot picker; each part has its own endpoint, Remote and retry. A mechanic holds no report.read: the landing page is the vehicles list.
3. built (F22, 17 Dec 2026): Orders list. Saved views (`/api/saved-views/orders` of klar-go, per user, with query and column layout; the status is a condition of the list's rule so a view keeps it; seeded "Unplanned orders" for the dispatcher), bulk actions on the picked rows or all matching (`POST /api/orders/bulk`: due date, priority, hold, cancel; a confirm dialog with the count and consequences, the count typed above 50; the result lists each skipped order and why, e.g. `plannedOnRoute`, `otherDepot`), and a chip "Customer: name" when the list is narrowed to one customer. The exception queue has saved views of its own (item 12); routes have none in the client yet. Before: Orders list: server paging, sort, status filter, quick filters (Unplanned, Due today, Failed, On hold), text, a line saying the list shows the last 90 days with the "All dates" link, the query in the address, CSV export through `Link.serverFile`, the order number opens the order, a row menu with Open, Edit (while the order can be edited), Duplicate and Delivery note, and a "New order" button for people with `order.write` (F5, F8, F9; the other filters with F22).
4. built (F8, 15 Dec 2026): Order page `/orders/:id`: tabs Overview (facts, goods, requirements, money, route and stop, the delivery code line), Tracking, Attempts, Proof (pictures and downloads), Messages, Exceptions, History (audit trail, for those who may read the audit log); the order's state diagram; header actions by permission: put on hold and release (toast with Undo), cancel (confirm dialog) and new attempt (confirm dialog with a date picker and two time pickers, suggested as the next day and the order's window, refused fields shown on their picker), print delivery note (`/print/delivery-note/:id`, no shell, light mode). Edit (new, on hold, planned) and Duplicate (F9) open the order form.
5. built (F9, 15 Dec 2026): Order form `/orders/new`, `/orders/:id/edit`, `/orders/:id/duplicate` (new, edit, and a copy for the day after today): customer by server search (preselects the address, the window and, for a pharmacy, the delivery code of the customer's latest order), an address of the customer or a new recipient address, recipient, language of messages, due date, two time pickers, service, priority, weight in kg, volume, parcels, price and cash on delivery (`MoneyInput`), cooled, tail lift, proof required, delivery code required (switched on by a pharmacy or by cash on delivery above zero; the server draws the code, the form never takes one), reference, instructions. Server-only rules (postal code outside the depot's areas, due date in the past by the server's date, window outside the depot's hours, weight above the largest vehicle, the planned-order rules) land on their fields; a stale version shows the three-way conflict view and never drops the draft; a change of language keeps the typed values; leaving with unsaved changes asks first. The customer and the address are not part of the conflict comparison.
6. built: Route board: see 9c, the dispatch board (F17).
7. built (F10, 16 Dec 2026): Routes list `/routes` (server paging, sort by code, day, status, stops and kilometres, status filter, quick filters With rule violations, Today, Out and All, the window line with "All dates", the query in the address, CSV export for people with `export.csv`, a violation badge per route) and Route page `/routes/:id` (tiles for kilometres, driving, service, waiting, break and stops done; the state machine with only the moves the person's permissions allow, each move asking in a `ConfirmDialog` that shows the server's refusal in its own words and leaves the status as it was; the broken rules as alerts with the rule named; load against the vehicle's capacity; the stops as a client `Table` with planned, estimated and actual times, on-time badge and footers for count, weight and parcels; the schematic; the trail). Run sheet `/print/run-sheet/:id`: no shell, light mode, the stops in loading order (the last stop first) with recipient and phone. The header has "Edit sequence" for people with `route.plan` (F11). "Move stops" in the header is F12 (item 7c). Left: "not yet seen by the driver" (D2).
7c. built (F12, 16 Dec 2026): Proposal and moving stops. `Ui/Proposal` (a `Modal` on the sequence editor: `Compare` of the stored and the proposed plan with an only-differences switch, `Diff.lines` of the two order-number lists; Accept puts the order into the draft as one `History` step and asks the preview). `Ui/MoveStops` (a `Modal` opened from the route page: target `Select` with free weight and stops, a `Transfer` of the route's pending stops that opens with nothing chosen, a `Compare` of both routes before and after from `GET /api/routes/{id}/preview?moveTo&moved`; Confirm sends `POST /api/routes/{id}/split`, a refusal is shown in the server's words and changes nothing). Server: `GET /api/routes/{id}/proposal` (nearest neighbour then 2-opt, started from the better of it and the stored order, recorded stops stay), `stops/insert` without `position` takes the best position (`insertBest`). elm-test covers the pure paths and bodies and the diff text.
7b. built (F11, 16 Dec 2026): Sequence editor `/routes/:id/sequence` (`route.plan`; others see the No access page). The stops as a `Sortable` with move buttons and the keyboard (recorded stops are `fixed`), each with sequence, order, customer, city, window, weight, the planned arrival and a slack or late badge from the plan, and a remove button; beside it in a `Splitter` the feasibility panel: kilometres, driving, late stops, return time and peak load, driving time against the daily limit as `Chart.meter` for a regulated vehicle, the broken rules (hard as errors, soft as warnings, each with the name of its rule) and the schematic. Driver and vehicle `Select`s fed by `GET /api/plan/{date}`: free and fitting first, too small after them, taken or unavailable ones disabled with the reason. The day's unplanned orders (and the route's own stops the draft took off) as a searchable `Table` with "Add". Every change is a `History` step (undo and redo buttons, Ctrl+Z, Ctrl+Shift+Z, Ctrl+Y) and asks `GET /api/routes/{id}/preview` with a generation counter, so only the answer to the newest change is drawn (`Sequence.accept`). Save sends the crew (`PUT /api/routes/{id}`) when it changed, then the sequence (`PUT /api/routes/{id}/stops`), both with the loaded version; a 409 shows "Load theirs" and "Save mine over theirs" (which saves the draft with their version). Publish (drafts only) is disabled with the reason on the page: no `route.dispatch`, unsaved changes, no driver or vehicle, or the hard rules by name. Leaving with unsaved changes asks first (`LeaveGuard`). The two panes stand under each other below 700 px. Cut: dragging between the pool and the list (`Sortable` is one list, so adding is a row action).
8. built (F25, 17 Dec 2026): Vehicles list `/vehicles` (`vehicle.read`; search, sort, status select, kind and "Service due" quick buttons, plate links to the page, CSV export, New for `vehicle.write`). 9. built (F25): Vehicle `/vehicles/:id` with tabs Overview (tiles, facts), Maintenance (the plans with what each asks for and the next date and km; read-only until F26), Work orders (read-only until F27), Use (kilometres per week as `Chart.barRemote`, a table with load percent and workshop days from `GET /api/vehicles/{id}/use`) and History (audit trail); Retire asks in a `ConfirmDialog` and is refused by the server while a route that is not completed still needs the vehicle (409 `hasFutureRoutes`, the refusal shown in the dialog). Vehicle form `/vehicles/new`, `/vehicles/:id/edit` (`vehicle.write`): plate (unique), depot, kind, model, capacity in kg and litres, licence, cooled, tail lift, range (needed for an electric van), odometer (never lower than the stored one, refused on its field), costs per km and per day; `regulated` follows the kind. A stale version shows the conflict alert with "Take the latest". B3's inline "schedule maintenance" form is gone (F26 owns plans). Server: `vehicles.go` (detail with plans, work orders and trail, create, update, retire, use).
23. built (F26, 17 Dec 2026; the plan drawer after it, the Work orders tab in F27, the Calendar tab in D6): Maintenance `/maintenance` (`maintenance.read`, the mechanic's landing page): tile row (overdue, due soon, vehicles in the workshop today, work orders in progress; the overdue tile filters the table) and the Due tab (plans inside `lead_days` or 1 500 km, and the overdue ones, most overdue first, with "Overdue 12 days" / "In 9 days" / "1 240 km left"). The plan drawer creates and edits (`NumberInput`s for interval plans, `RecurrencePicker` with the next dates for calendar plans), here and on the vehicle's Maintenance tab. Server: `maintenance.go`: `GET /api/maintenance/tiles|due|plans`, `POST /api/maintenance/plans`, `PUT /api/maintenance/plans/{id}` for both kinds; sending `lastDoneOn`/`lastDoneKm` records work done and moves the next due date and km; a calendar plan needs the rule text, a start day and 1-60 ascending dates not before the start.
24. built (F27, 17 Dec 2026): Work orders. The Work orders tab on `/maintenance` (open orders as default; the workshop and in-progress tiles open it filtered; a `ServerList` over `GET /api/work-orders` with paging, search and sort, the quick filter as its own `filter` parameter; the tab's query is not written to the address), the order `/work-orders/:id` (facts, lines, and the status actions the server allows: schedule (a `Drawer` with two `DatePicker`s, filled from the order; a missing day lands on its field), start, mark done with the odometer, cancel) and the form `/work-orders/new`, `/work-orders/:id/edit` (`maintenance.write`; lines as `Spec.rows`, a line total on each and the `Money.sum` under them; a line problem lands on its row). "Book workshop" on a due plan (and on each plan of a vehicle's Maintenance tab; the vehicle's Work orders tab links each number to the order) opens the form with vehicle, plan and title (`?vehicle=&plan=&title=`). Server: `workorders.go`, `workorder_write.go`: `GET /api/work-orders` (q, status, kind, vehicle, filter=active|inProgress|workshop), `GET /{id}`, `POST`, `PUT /{id}`, `POST /{id}/status`; open -> scheduled (needs from/to, to >= from; opens `vehicleUnavailable` on the vehicle's published and loading routes inside the days) -> in_progress (vehicle to workshop) -> done (odometer not below the vehicle's; plan last-done and next due move; vehicle back in service) and any but done -> cancelled; done and cancelled orders are closed. Planning already refuses a vehicle over a scheduled order (`plan.go`).
25. built (F28, 17 Dec 2026): On-time report `/reports/on-time` (`report.read`; navigation for admin, manager, dispatcher, viewer): `DateRangePicker` with presets (30 days, quarter, year; at most 750 days), depot select, grouping `SegmentedControl` (day, week, month, customer, driver, area), four `Stat` tiles, a line (time groupings) or bar chart of the rate with the table below; the table footers equal the headline; late minutes by reason; selecting a day or a customer in the chart opens the orders list with the same filter; CSV link. The query (`from`, `to`, `depot`, `group`) is in the address: a control writes a new address and the page reads it back when entered.
26. built (F28): Failed deliveries `/reports/failures`: first-attempt rate as the headline, failure rate, delivered and failed tiles, failures by reason (bar), failure rate by area and Monday-Saturday (heat map; selecting a cell opens `/orders?failedOn=<area>,<weekday>,<from>,<to>`, the orders with a failed attempt in the cell, with a chip that says so), a table by area or customer whose footers (first-attempt rate, failure rate, attempts per delivery) equal the headline; CSV link. Server: `report_ontime.go`, `report_failures.go`: `GET /api/reports/on-time|failures` and `/export.csv` answer `{ summary, series, rows }` (+ `lateReasons`, `heat`); day, week and month read `daily_stats`, the other groupings `stops`; the headline always comes from the period, never from the rows. The orders list takes `area=<id>` (orders whose postal code lies in the area).
9b. built (F15, 16 Dec 2026): Day plan `/plan/:date?depot=` (screen 10 of the plan): previous, today and next links, depot select, route cards with the weight and volume bars, badges and "Move stops" (the F12 dialog) on drafts, the unplanned pool as a client `Table` with selection and a weight footer, "Build draft routes" (confirm, then a result with a reason per order left), "Publish all feasible" (result with published and skipped), "Add selected to route" (best position, one call per order, toast), "Print all run sheets" (`/print/run-sheets/:date/:depot`). Server: `POST /api/plan/{date}/suggest` and `/publish`, `GET /api/plan/counts` and `/run-sheets`. Also: a `Calendar` popover (`Ui/DayControls`) with a count of unplanned orders and a dot for routes on each day (`GET /api/plan/counts`), a stacked horizontal `Chart.bar` of planned minutes per route (driving, break, stops and waiting), the "New route" modal (`Ui/NewRoute`: a free vehicle and driver or neither, `POST /api/routes`), the keys `[` and `]` for the day before and after (through `AppShell.shortcuts`), the depot remembered in `preferences.ui` (`PUT /api/preferences/ui`, key `depot`, used when the address has no `?depot=`), and a depot that is not the dispatcher's own (Bjørn on Oslo) shown read-only: no Build, Publish, New route, Add or Move stops. Browser: J1, J16 from the day plan, the keys/calendar/remembered depot/empty pool case, Bjørn read-only.
9c. built (F17, 16 Dec 2026): Dispatch board `/dispatch/:date?depot=` (screen 14): two boards in `Tabs`. A "Routes by status" (Draft, Published, Loading, Out, Completed; the Loading column limited by the depot's bays): a move is `POST /api/routes/{id}/status` applied at once with `Kanban.move`/`applyMove`, the card marked saving by `saves`, put back with the server's message in a toast and on the card (`onRetrySave`) when refused, focus returned with `Kanban.focusCard`; `validateMove` offers only the state machine's moves; a card opens a `Drawer` with the route summary and links (open, sequence, print run sheet) and has a `ContextMenu` (right click or the context menu key). B "Today's unassigned": the day's new orders and one column per route that can still take work, titled with free capacity and slack (`GET /api/board/{date}`); each move is one request (`stops/insert` best position, `split` with one order, `stops/remove`), a toast says "Inserted NF-1 on OSL-3 as stop 7, +6 min, 0 late" with Undo (sent against the version the answer gave), a refusal names the rule (the field text of a 422). A person without `route.dispatch` (or on another depot) reads the board only. Browser: J5, J6, the drawer and menu, a cooled order on an uncooled van, Bjorn read-only, Norwegian and 390 px (`scripts/browser-dispatch.test.mjs`). (F18: the column titles are built again on a language switch, `Page.Dispatch.relocalise`, browser-asserted.) Left: the board does not yet refresh on `/api/changes` (F19); an `Err` from `applyMove` is shown with `Kanban.problemText` but no browser case can provoke it.
10. built (F23, 17 Dec 2026): Drivers `/drivers`, `/drivers/:id`, `/drivers/new`, `/drivers/:id/edit` (`driver.read`; the form and Deactivate need `driver.write`, Register absence `shift.write`; the navigation entry is shown to every staff role). List on `ServerList`: search over name, employee number and phone, sort, a status filter, quick licence buttons (B, C1, C, CE), the query in the address, the server CSV. Page: tiles (planned hours this week, four-week average, on-time rate over 90 days), `Chart.meter` of the week and of the four-week average against the contract (green to 90 percent, warning to 100, danger above), the driving minutes of the week against the 56 hour limit for a licence of C1 or higher and otherwise the text "Not subject to driving-time rules", facts with the licence expiry marked inside 30 days, the shifts of this and the next week, the routes, the absences marked on a `Calendar` with a Remove button each, and the history. "Register absence": a `Modal` with `Calendar.initRange`, kind and note; Continue asks `GET /api/absences/impact` and the `ConfirmDialog` lists the consequences (shifts cancelled, a draft route that loses its driver, a published or loading route that opens a `driverAbsent` exception); only its confirmation posts `POST /api/absences`. Form (screen 19, `Spec`): employee number (unique), name, phone (`Validate.norwegianPhone`), depot, licence, licence expiry, contract minutes, hourly rate, cold chain; a stale version (409) shows "Take the latest version" (the draft is replaced, there is no field-by-field merge). Server: `drivers.go`, `driver_write.go`, `absences.go`. Deactivate is refused with 409 `hasOpenRoutes`. Removing an absence does not bring back the shifts it cancelled.
11. built (F24, 17 Dec 2026; the week and by vehicle in D4): Shift schedule `/schedule` (`shift.read`; changes need `shift.write`, otherwise the grid is read-only). A `TimeGrid` of one day (05:00-23:00, 30-minute slots) with the active drivers of the chosen depot as resources, eight to a page (`Pagination`), shifts as events (title the kind, detail plate and route code, `tentative` while planned, tone by kind) and absences as locked all-day events. A move or resize is drawn `pending` and saved at once with `PUT /api/shifts/{id}`; a refusal drops the draft (the event springs back, with the focus) and the rule shows in a toast. A move with the keys past the first or last column goes to the day before or after and is saved there. A shift with an open route keeps the route's driver and vehicle, and hours that hold the route (15 minutes of slack, as `shiftLength`): anything else is refused with the route's code, as a delete is. When the route gets another vehicle the shift follows, and a shift without a route gives that vehicle up at those hours. A create gesture (click on an empty slot, or Enter, Shift+Down, Enter) draws a pending draft and opens the shift `Drawer` (driver, start, end, vehicle, kind, break; end = start + 8 hours unless dragged over 2 hours); Save posts, Cancel drops the draft, the server's rules land on the fields. An event opens the same drawer to edit or delete. A `Calendar` beside the grid picks the day and counts the unconfirmed shifts per day; previous, today and next buttons; "Confirm shifts" posts `POST /api/shifts/confirm` for the shown day and 6 after and toasts how many were confirmed and why others were skipped. Server: `shifts.go` (`checkShift`: end after start and at most `max_shift_min`; no overlap; `min_rest_min` rest; not inside an absence; ISO week at most `max_week_work_min`; vehicle in service, licence class, not on another shift, not on another driver's open route, not in a workshop that day; a worked or cancelled shift cannot change; a shift a route runs on cannot be cancelled or deleted). Every role may look at every depot. Cut: shading of usual hours (the server has no such data).
12. built (F14, 16 Dec 2026): Exception queue `/exceptions` and `/exceptions/:id` (staff roles with `exception.read`; a driver reads only the exceptions of the own route): a `WorkQueue` of the open and acknowledged exceptions, most urgent first, with a scope `SegmentedControl` (Mine = assigned to me, My depots, All), the deadline clock as a row fact ("59 min over"), search, Load more, CSV export, and the keys `a` (acknowledge) and `r` (resolve). The detail pane shows the order, recipient, stop and route, a `Radio` of the resolutions of the kind (an unavailable one says why: a third failure disables New attempt) and the fields of the chosen one (day and window pickers, note, target route, driver and vehicle selects, amount). After a resolution the queue selects the next item. "Acknowledge all shown" skips high severity, says how many it left and why, and answers when there is nothing it may acknowledge. The side navigation shows the count of unresolved exceptions of the person's depots and falls by one after a resolve without a reload. Server: `exception_queue.go` (list, detail, export, acknowledge, acknowledge several, assign), `resolutions.go` (newAttempt, returnToSender, hold, resequence, moveStop, informRecipient, reassign, cancelRoute, noted, credit, each one transaction; a late-risk exception resolves itself in `reproject` when the estimate is back in the window). Decisions: `depot=mine` and `assigned=me|none|id` are filter values of the list; moveStop offers only routes that have not left the depot (the goods of a stop on a route that is out are not on another vehicle; that is D2 rescue); a reassign is refused only when it adds a hard violation the route did not have. Left: the `assign` request exists but has no control in the pane.
13. built (F13, 16 Dec 2026): Run sheet `/my-route` and stop `/my-route/stops/:id` for a driver (landing page of the role, the only entry of the driver's navigation): the next stop on top with recipient, address, access note, instructions, window, goods, cash to collect, proof and code flags and the phone as a `tel:` link, later and recorded stops below; on a stop: Arrive, up to four proof files (`UploadQueue` with progress, cancel, retry, one Idempotency-Key per file; the explicit "Add files to queue" step is the library's), the outcome (delivered, partly delivered, not delivered) with the recipient's name, cash collected, the four-digit delivery code in a `PinInput` (a wrong code is refused on its own field, the boxes are emptied and focus is back in the first), parcels and reason for a partial delivery, the failure reason and note, and a late reason when the arrival was more than 15 minutes after the window. A result is not recorded over a file that is on its way or failed: a dialog names each one; the stop is recorded when all are stored, or at once with "Record without the files". The server (`stops.go`, `pod.go`, `my_route.go`) enforces sequence, proof, cash and code, opens the exceptions, records the messages, moves the estimates of the remaining stops (`reproject`) and recomputes the day's statistics. Cut: a `ConfirmDialog` before the result is recorded (one more press at every door; README). Not asserted in the browser: a language switch in the middle of the form, and cancelling an upload.
6. built (F30, 24 Dec 2026): Import orders `/orders/import` and `/orders/import/:id` (`order.import`: admin, manager, dispatcher of the shipper's depot). Choose the shipper and one CSV file (2 MB, 2 000 rows; `,` or `;`, with or without byte order mark, English or Norwegian headers, dates `2026-12-14` or `14.12.2026`, times `08:00` or `08.00`, decimal comma or dot). A number such as `1.234` is refused as unclear. Every row is checked with `checkOrder`, the rules of the order form, at upload, at each correction and at commit. Rows with problems are corrected in a `DataGrid`; an address the shipper does not have is created at commit. The commit is one transaction and happens once (409 `alreadyCommitted`); rows with problems stay behind and can be downloaded, corrected and uploaded again. `/orders?import=<id>` lists the orders of a batch.
14. built (F29, 24 Dec 2026): Audit log `/audit` (`audit.read`: admin, manager): newest first, filters user, action, record type and period (all in the address), search, CSV export with the same filters (`export.csv` as well), and a drawer per row (a press on the row, Enter, or its Show details) with field, old and new value and a link to the record.
15. built (F29): Administration (`user.admin`: admin). Users `/admin/users`: create, change name, email, role, depots (dispatcher) or driver (driver), set a password, deactivate and reactivate. The last active administrator can be neither demoted nor deactivated (409 `lastAdmin`), nobody deactivates their own account, and one driver has one active account. A changed role holds at once; a new password or a deactivation ends the person's sessions. Roles `/admin/roles`: the matrix of `GET /api/roles`, read-only. Rules `/admin/rules`: the planning limits with their legal source, and the depots, read-only.
The navigation is built from permissions: an entry shows only with its read permission, and a driver has the run sheet and settings. The seeded history ends at the clock: no order, publication or audit row is later than now.
15. built (F31): Settings `/settings`: the profile (name, email, role, depots; an administrator changes them), language (English, Norwegian), theme (light, dark, system), density, a preview of the choices, and the own password (current, new, repeated; at least 10 characters; the other sessions end). Language, theme and density are saved in the browser and on the server, one save at a time, so an older choice never lands after a newer one; a person who never chose gets what the page shows. History and notifications, stored in English, are shown in the reader's language (`Copy.Trail`, `Copy.Notices`).

17. built (D1, 24 Dec 2026): Vehicle check `/my-route/check` (the driver) and `/routes/:id/check` (a dispatcher, for a
    driver without a phone; `route.execute` and the depot rule). Eight items, the odometer, and a defect: none, minor, or
    not safe to drive. A route goes `out` only with a check of its vehicle from the same day (409 `checkMissing`). Every
    defect opens a `repair` work order (due today when unsafe, else in 7 days). An unsafe one also puts the vehicle in the
    workshop and opens `vehicleBreakdown`; the route needs another vehicle, with a check of its own, or the workshop's
    finished order. Close-out `/my-route/close-out` and `/routes/:id/close-out`: the odometer, the cash against what the
    stops collected, a tick per order with undelivered parcels, a note when the cash differs or a parcel is missing. It
    sets the driven kilometres and the vehicle's odometer; a cash difference opens `cashDifference`. A route completes only
    when it is closed out (409 `closeoutMissing`), and a route is closed out once. The route page shows both under "Check
    and close-out". The ticker, the day roll and the seed write them for simulated drivers.

18. built (D2, 24 Dec 2026): Breakdown and the driver's notices. "Report a problem" (the vehicle broke down, accident,
    cannot continue with a note) on the run sheet and on the page of a route that is out opens `vehicleBreakdown`; a second
    report adds to it. Resolution `rescue` ("Hand over the stops"): every remaining stop gets another route of the day, or
    goes back to the depot (the order is new again); the engine suggests the route with the least extra driving that breaks no
    hard rule, and refuses the whole rescue when a target would break one. In a rescue the vehicles meet, so a route that is out
    may take deliveries. When dispatch changes a route that is out, the run sheet shows "Your route changed" with each change
    until the driver presses Seen, and the route page says "Not yet seen by the driver"; a change that is undone disappears.
    An arrival or a result without a network is kept on the page with its Idempotency-Key and sent in order when the run sheet
    answers, every 15 seconds, or by "Send now"; a refused one says why. Closing the tab loses what is not sent.

22. built (D6, 24 Dec 2026): Internal notes on an exception (under its actions) and on an order (its Overview): who may read the
    record reads the notes, `note.write` (administrator, manager, dispatcher of the depot) adds one or answers one, and a note on
    an exception tells the person it is assigned to. A note is never changed or removed. Maintenance has a Calendar tab: two
    months, the number of plans due on a day, a dot on days with a vehicle in the workshop, and a table under it that a chosen
    day narrows.

21. built (D5, 24 Dec 2026): Utilisation and cost `/reports/utilisation` (plan screen 30, `report.read`): the period, the depot and
    a grouping by vehicle kind, vehicle, driver or depot, all in the address. Tiles: cost, cost per stop, load (the heaviest load
    of each route against its vehicle), stops per driving hour with kilometres per stop. A chart of the 20 highest costs per stop
    and a table with, by grouping, the days in use of the days the depot drove and the vehicle was not in the workshop, and the
    work of the shift (driving and service of the shift without its break). The footer equals the headline in every grouping.
    The cost of a route is the dashboard's: the vehicle's day and kilometres and the driver's paid minutes. CSV export.

20. built (D4, 24 Dec 2026): The schedule has three views (`SegmentedControl`): Day as before; Week, one row per driver with the
    planned hours against the contract (a warning over it), the shift or the absence of each day and, under each day, the routes
    that have a driver on duty; By vehicle, the vehicles of the depot as columns with the day's routes. A shift in the week opens
    its day at that driver. "Copy last week" (`shift.write`) plans the week before again at the same local time and lists every
    shift a rule stopped, with the rule. Moving a route to another vehicle (`route.plan`) is saved at once; one that breaks a
    hard rule springs back with the rule in words, for a draft too. A new event or a move in time only does nothing here, and a
    message says that the day plan is the place; so does a move past the first or last column, because a route keeps its day. A vehicle in the workshop has a locked event. A mechanic, who
    may not read routes, does not get By vehicle; a viewer changes nothing.

19. built (D3, 24 Dec 2026): Standing orders, a card on the customer page. Each one shows its rule as a sentence ("Weekly on
    Monday and Thursday"), the site, what a delivery holds, how many orders it has made and its next five dates in the person's
    language. With `order.write`: a drawer with the site, the `RecurrencePicker`, the window and the goods; Change, Stop and
    Start again. Saving makes one order for each date of the next 14 days; the day roll makes the next ones, and "Make the
    orders" shows when a date has none yet. A date never gets two orders, and a change leaves the orders that exist. An order
    says which rule it came from. Dispatchers hear when the dates run out within four weeks; saving gives 26 new weeks.
    A viewer reads the card without buttons; a driver gets no standing orders.

16. built (F32): Command palette, keys and search. `Mod+K` or the search field of the top bar opens the palette: hits of
    `GET /api/search` (from two characters), "Go to" (the navigation of the role), "Create", "Actions" (language, mode,
    density, live updates, help, sign out) and the last five records. Keys: `g` then `o` orders, `p` plan for tomorrow, `d`
    dispatch, `e` exceptions, `s` schedule, `r` reports; `n` new order; `/` the search of the list; `[` and `]` the day on the
    plan and the boards; `Mod+Z`, `Mod+Shift+Z`, `Mod+S` in the sequence editor; `a` and `r` in the exception queue; `?` the
    help. A key exists only for a role that may do it. Search page `/search?q=`: at most 8 hits of each kind. After a session
    end the same person finds an unsaved form as it was. Below 1024 px the planning screens show a notice.

## How a detail page is built here (F8, 15 Dec 2026)

- A detail page is a module of its own with its own `Model`, `Msg`, `init`, `update`, `view`, and `overlays`;
  Main keeps one `Maybe` of it, starts it afresh on every visit (`openOrder`) and maps its messages.
- The frame is `Ui.Detail.frame`: `PageHeader` with back link, title (the record's number), badges and the
  actions the person may make, over the body. Actions are filtered by the session's named permissions.
- The body is `Tabs`, each tab a lazy panel; a count on a tab says how many rows it holds. Lists inside a
  tab are a client `Table`, a `Timeline` or plain text; the first tab holds the facts as `DescriptionList`s in cards.
- The data is one `GET` answer decoded in `Api/<Entity>.elm` (instants as `Time.Posix`, from Unix milliseconds);
  every write is a `POST` with an Idempotency-Key from the page's `Klar.Api.Keys` (a retry of an unanswered write with the same body reuses
  the key) and the record's `version`, and answers the whole record, which replaces the model's copy.
  A body without a `version` can be the same twice and mean two things. A dialog or drawer with such a write takes new keys
  each time it is opened (`Klar.Api.newKeys`), so only a retry inside it is the same write. A button without a dialog that means
  "whatever there is to do now" ("Confirm shifts", "Copy last week", "Make the orders") takes a new key at every press
  (`Api.writeAnew`), and its handler on the server must be safe to run twice: one that finds everything as it is wanted answers as
  the first time, writes no row in the log and raises no version (`Ctx.asItIs`, `server/pressed_twice_test.go`).
- A move that is easy to take back (hold, release) runs at once and shows a toast with `Toast.action` "Undo";
  a move that is not (cancel, new attempt) opens a `ConfirmDialog` that shows the request's life (busy, failed
  with the server's message, closed on success). Dialog and toasts go to `AppShell.overlays` through `overlays`.
- A document to print is a route of its own (`/print/...`) drawn without the shell, in light mode, with the
  `printPage` port behind its button; `public/print.css` hides the button and keeps rows together.
- The delivery code (four digits) goes to the page only for people with `order.write`; the print page never shows it.

## How a form is built here (F9, 15 Dec 2026)

- The form is declared once, as constants, in `Page/<Entity>Form/Declaration.elm`: `Fields` (the handles), `Values`
  (what a valid form produces, filled by position), `form` (`Spec.define ... |> Spec.with ... |> Spec.checkFields`), `fields = Form.fields form`,
  `fill` (put a `Values` in, as loading a record does) and `encode` (the JSON the server takes). Every field has
  `Spec.label` with a function of the language, so the labels follow the language while the form is open and the typed
  values stay (the plan's `form : Locale -> Form` is not used: the library's own advice is `label`), and
  `Spec.serverKey` with the server's field name, so a 422 lands on its field. A rule over several fields is a
  `checkFields` function that takes the locale.
- The page (`Page/<Entity>Form.elm`) keeps one `Form.State`, the record it was loaded from (`base`, the common ancestor
  of the merge), the choices that come from the server (a `Select.serverSearch` fetches when `Form.query` changes) and
  the page's `Klar.Api.Keys` for the write (`Api.write`, `KlarApi.settle`): a retry of an unanswered save with the same body
  reuses its key; a second press while a save is in flight is ignored. Loading puts the record in with `Declaration.fill` and `Form.setOption` (so a searched choice shows its label),
  then `Form.markClean`.
- A 409 `conflict` loads the order as it is now and compares three versions field by field (`Page/<Entity>Form/Conflict.elm`:
  `ConflictResolver.fieldWith` on the form's own values, `resolvedValue` back into the form). A field only the other
  person changed comes into the draft; a field both changed needs a choice in the `ConflictResolver`. The customer and the
  address of an order are one field, because an address belongs to its customer. When nothing clashes there is no choice,
  only a notice; the person always saves again with the new version, and the focus is on Save after "Apply".
- The frame is `Ui.FormFrame`: header with title and back link, and the button row (save state, Cancel, primary button).
  The page draws `Form.summary` above the fields, `FormLayout.unsavedFlag` under them.
- Leaving with unsaved changes: Main keeps a `LeaveGuard` (target = address text); the page reports `Form.isDirty` after each of its
  messages; `LinkClicked`, `Go` and the browser's Back go through it. After a save the page's `Saved` message marks the
  form clean before Main opens the record, and Main shows the toast on the record's page (`flash`).
- Main draws the page inside `Html.Keyed.node`, keyed by the route's path: Elm reuses DOM nodes of an old page for a new
  one, and an input of the form that blurs while it is removed would send its message to the page that replaced it.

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
  named permission (28 permissions, six roles, `server/perms.go`). A depot-bound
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
  Europe/Oslo. Server messages are English and Norwegian by the language the person saved, else `Accept-Language`.

## Main journeys

1. Dispatcher creates an order, assigns it to a draft route (capacity is checked),
   moves the route to planned, then dispatched.
2. Driver signs in, sees today's route, starts it, records each stop; a late
   delivery, a failure or damage opens an exception automatically.
3. Dispatcher works the exception queue and resolves each item.
4. Manager reads on-time performance, schedules vehicle maintenance, reads the audit log.

## Server on klar-go (K1, 16 Dec 2026)

The server's frame is the `klar-go` package (`klar.Open`, `App.Route`, `Ctx`, lists, sessions, idempotency, audit). Decisions:

- Tables kept by klar-go in the application's database: `schema_migrations`, `klar_sessions` (the SHA-256 of the session token, user, created and expiry), `klar_idempotency` (per user and key, with a hash of the body, the stored status and answer, 24 hours) and `klar_audit` (id, at, user, user name, action, entity, entity id, summary, detail, idempotency key). The application only reads `klar_audit` (the audit screen, the order and route histories) and never writes the klar tables except through `Ctx.Audit`.
- Migration 6 `klar_tables` moves every row of the old `audit_log` into `klar_audit` (same ids) and drops `audit_log`, `sessions` and `idempotency`. Old sessions end (people sign in again); stored answers were at most 24 hours old.
- Passwords, roles (`perms.go`: 28 permissions over six roles, `User.Can`), the planning engine, the seed, the domain tables and every domain handler stay in the application.
- Non-test Go lines in `server/`: 9 934 before, 9 372 after (-562).

The application carries nothing in place of klar-go any more (25 Dec 2026): the upload is `App.Upload` with `Ctx.Parts`,
`Content-Language` is set by klar-go, the language a person saved wins over the browser's (klar-go reads it from `klar_preferences`),
`App.Serve` serves the App itself, a proof picture is a `klar.File` with `Inline`,
and the refused delivery code is kept with `Ctx.OnRefusal`.

7d. built (F21, 16-17 Dec 2026): Customers `/customers`, `/customers/:id`, `/customers/new`, `/customers/:id/edit` (`customer.read`; the form needs `customer.write`; the navigation entry is shown to admin, manager, dispatcher and viewer). List on `ServerList`: search over name, number, organisation number and contact, sort by number, name, segment and service class, a status filter (active, inactive) and quick segment buttons, the query in the address, the server CSV. Page: four tiles (orders in 90 days, on-time rate, failed rate, delivered revenue) and orders per week for 26 weeks, each loaded and retried on its own; facts; site addresses with the number of orders that use each; recipient addresses; the customer's orders 25 at a time (Previous, Next); the record's history. Form: name (unique among active customers), a masked organisation number (check digit), segment, service class, contact, billing, and up to 30 site addresses as `Spec.rows` (masked postal code, depot); the server places each address with `placeAddress`; a message for `addresses.2.postalCode` lands on the third row. Renaming copies the name to the customer's orders. An address that orders use is deactivated when removed, an unused one is deleted. Deactivate asks first and is refused with 409 `hasOpenOrders` while the customer has unfinished orders. A stale version (409) opens the three-way `ConflictResolver` (`Page.CustomerForm.Conflict`): one `fieldWith` per scalar field and one per stored address row keyed by its stored id (`addresses.<id>`), compared with `==`; changes of the other person that do not clash come into the draft at once (notice "The latest version is taken in"), a field both sides changed needs a choice, and `resolvedValue` plus `Form.fillRows` write the result back before the next save. The history is an `AuditLog` with a `Diff` of the changed fields (the audit `detail.changes`; shown to those with `audit.read`). A bar of the weekly chart opens `/orders?customer=<id>&from=<Monday>&to=<Sunday>`. The list and the page refresh on the live feed (`customer`, and `order` for the page). Left: standing orders (D3); customers in the command palette (the server's `/api/search` already returns them, the client has no palette yet).
