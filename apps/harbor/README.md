# Harbor

The operations of a supplier of workplace goods, from the customer's request to the paid invoice:
quotations with approval, orders with reservations, purchases, a receiving desk, picking and
delivery, invoices with a three-way match, returns, price lists, cycle counts, scheduling, reports
and portals for customers and suppliers. Elm and Klar in the browser, Go and SQLite on the server,
Norwegian and English. Everything is invented; the company can act by itself (`--simulate`).

Screens: [SPEC.md](SPEC.md) section 0. Tests per slice: [COVERAGE.md](COVERAGE.md). What was learned:
[FINDINGS.md](FINDINGS.md).

## Start

```sh
npm start            # in apps/harbor: builds, then http://127.0.0.1:8084
```

"Run" below has the flags, and "Demo identities and data" the people. The password of a demo user is
`harbor-<role>-1`: `morgan@harborsupply.example` with `harbor-sales-1`. After the first sign-in the
menu at the top right has **Switch demo user**, so no more passwords are typed.

## Guided tour (five minutes)

`scripts/browser-tour.test.mjs` presses these steps on the small seed. Amounts are in kroner.

1. Sign in as **Morgan** (sales). Home shows her open orders, the orders at risk and the quotations
   that wait; each number opens the list it counts.
2. Press Ctrl+K, type `beacon`, press Enter: **Beacon Offices**. Choose *Edit site*, *Location 12*,
   and type a contact and an access time. (Leave it out, and step 4 refuses with "Add a site contact".)
3. Open *Requests*, **REQ-1042 Twelve locations**, *Prepare quotation*, discount 5. The grid has ten
   Dock Pro kits for each of twelve sites: net **228,000.00**, VAT 57,000.00, to pay **285,000.00**,
   margin 30.0 %. Eight lines are in stock, four are short ten units each.
4. *Request review*. Switch to **Noor** (commercial): *Approve*. Switch to **Morgan**: *Send*.
5. Switch to **Riley** (the customer): the portal has the offer. *Accept*. There is one order now, with
   80 of the 120 kits reserved.
6. Switch to **Lin** (procurement), open the order, *Purchase shortage*: Supplier North, 40 units at
   1400, a day about two weeks ahead. *Request review*; switch to **Taylor** (manager): *Approve*;
   switch to **Lin**: *Place*.
7. Switch to **Sam** (warehouse), *Receiving*: pick that purchase, type 40 received and 5 damaged, add a
   file as evidence, *Post receipt*. The five go to quarantine. Open the order and *Allocate available
   stock*: 115 are reserved and five are still short. *Delivery board* shows the day's deliveries.
8. Switch to **Priya** (finance): *Invoice matching* has supplier invoices beside what was ordered and
   received; *Receivables report* has what is overdue per customer.
9. Switch to **Ellis** (auditor), *Audit log*, search for the order's number and then the purchase's:
   who did each step, with the values before and after.
10. Switch to **Morgan**, open Beacon Offices, *Start the tour again*: a new copy of the request. What
    was done before stays, also the reservations.

More to look at: Alex books an installation in *Schedule*, where the site's access hours are held;
Jamie decides on a return line by line; an order with something missing has a *Recovery plan*.

## Against the bar (COMMON 2.2), 24 Dec 2026, after H42

| | Measured | Bar |
|---|---|---|
| Screens with an address of their own | 55, all of the plan | 24+ |
| Elm | 54 139 lines in 179 modules | 8 000+ |
| Go | 25 188 lines and 11 208 lines of tests | 6 000+ / 2 000+ |
| Go tests | 267; 83 % of the statements with `-short` (measured after H36); every route is asked for | 60+, 70 % |
| `go test -short` | 26 to 51 s while other builds ran | 20 s on an idle machine |
| elm-test | 108 | 15+ |
| Browser cases | 160 in 33 files | 22+ |
| Seed, full | about 198 000 rows, `movements` 63 079, 6.6 s, under 80 MB | 120 000+, largest 50 000+, 15 s |
| Roles and demo users | 12 roles, 16 hand-written permissions and one per action, 13 demo users in Harbor Supply and one in Cove | 4+, 12+, 6+ |
| Forms on `Klar.Form` | 13, four of them with rows, a new return in three steps, the price import in five | 4, one with rows, one with steps |
| Klar modules imported | 104 | no floor |
| klar-lint | 0 errors, 0 warnings; no Elm module over 800 lines, no Go file over 600 | the same |
| `main.js` | 8.0 MB optimized, not minified | 3.5 MB |

What does not hold, and why:

- `main.js` is over 3.5 MB. Most of it is Klar, of which the app imports 104 modules; no screen was
  dropped for it.
- `go test -short` was never timed on an idle machine; 20 s is not shown.
- The seed has 198 000 rows against the plan's own guess of 240 000 (the bar is 120 000).

## Deploy

The binary carries the client. Build the client first, then one file:

```sh
npm run build && go build -o harbor ./server
./harbor --demo --db harbor-v2.sqlite --seed-size full
```

It needs nothing beside it but its database, which it makes and seeds when the file is new. It refuses
any address but loopback and any start without `--demo`: the sign-in is a demo. Behind a proxy it would
need a real sign-in first.

## For the owner

- The old learning database `data/harbor.sqlite` is left as it was and is no longer used; the app
  writes `data/harbor-v2.sqlite`. Delete the old file when you like.
- SPEC sections 23 to 25 (trials with independent builders, people and AI operators) are not part of
  this build, and nothing here claims their results.

# Notes per slice

## Two testers with every role (25 Dec 2026)

What they found is in FINDINGS.md, "Two testers"; what it changed for the reader of the code:

- `server/naming.go`: a record made in the app is titled with its own number and the customer, not with the title of the paper before it. Sites are named, never shown as `site-01`.
- `server/approvals.go`: returning a quotation, purchase, credit or price change writes who and why on the step, tells the one who prepared it, and gives the page `returned`.
- `server/orderchanges.go`: a new delivery day is in the queue, the bell and the portal of those who decide it; one open change per order line.
- `server/offered.go`: an action the person cannot carry out now is not offered (approving one's own credit, moving a booking that does not exist).
- `server/lookups.go`: a field that names a record searches (`P/lookup/{kind}`); its warehouses are the person's own.
- `server/facts.go`, `server/auditwords.go`: dates, amounts, people and approvals in words on the generic page and in the audit log. The stored trail is not rewritten.
- `server/costs.go`: what something costs to buy, and a margin, leaves the server only for a role with `margin.read`: in data, lines, views and history. A purchase keeps its prices.
- `server/requests.go` (`shareOut`): any quantity becomes a draft quotation. What does not divide goes to the first sites, and the line editor changes it.
- `server/approvals.go` (`tellPreparer`, `tellCustomer`): the preparer hears when a customer asks for a change or declines; the customer hears of an invoice, and finds it on the order and in the menu.
- `server/customerwords.go`: every action of a customer has a name, a help text and an answer in the customer's words; a test finds an action that lacks them.
- `Page/Shipment.elm`: every step from picking to delivery is on the page. The day of the delivery board is in its address (`?date=`).
- After a save that removes its own button, the focus goes to the result or the next step (`Klar.focus`).
- A refused command (403) stays in the form. Only a 401, or a 403 that says the access was taken away, ends the session (`Api.endsSession`).

Tests: `server/roles_test.go`, `server/recheck_test.go`, `server/finalround_test.go` and `server/lastfindings_test.go` (one case per finding of the server), `browser-focus`, `browser-lastround`, and cases in the browser files named after what they press.

The last round (harbor-f1):

- My work follows the next step: an inspected return is with finance until it is credited, an authorized return with the warehouse until it is received, an approved purchase with procurement until it is placed.
- `server/stock.go` (`markShortage`): every order that lacks goods says shortage, also one made from a quotation.
- A person in a ledger, a history or on a customer page has a name (`actorName`, `Api.Records.personOf`); what the seed and the simulation did is by "The system".
- `Page/Process.elm`: the action of a step stands in its `state` as `{"action": "..."}`, and the builder keeps `state`, `inputKey` and `outputKey`. `publish` refuses a state that is no JSON object and a decision with fewer than two named exits. The seeded drafts can be published.
- A refusal on the receiving page and on the line editors takes the focus, and a posted receipt gives it to the next purchase in the list.

The check after it (harbor-f2):

- Payment terms: a customer without any has the standard 30 days (`termsOf`, `server/customers.go`), and the page says so. A typed 0 is due at once, on the quotation, the order and the invoice. Migration 12 gives open papers of a customer without terms the 30 days they were invoiced with.
- The session says `languageChosen`. A person who never chose a language reads the browser's, whoever used the tab before (`Preferences.withUser`).
- A new product, and a new price or cost on an old one, is refused below cost as in a price change (`belowCost`).
- `server/summary.go`: the sentences the application writes in the trail are translated when they are read. A person's own reason is shown as written.
- A save button that a good save switches off is `Button.ariaDisabled`, so it keeps the focus.
- A toast goes with its page (`Pages.withoutToasts`).

The third look (harbor-f3):

- A pick counts a scan of the batch number itself, beside the SKU and the EAN (`Page/Shipment.elm`).
- The buttons of the action form are `Button.ariaDisabled` while a command runs: a refusal that names no field leaves the focus on the button. The policy, limits and booking forms give it to the first field that is wrong (`focusWrong`), and a message that is closed gives it to the page.
- A delay needs a day after the promised one that has not passed, whoever registers it (`laterDay`, `server/supplierportal.go`); the form starts without a day. A supplier's confirmation and a new try at a delivery refuse a day that has passed.
- `Api.Stock.free`: nothing of a batch on hold is available.
- A sentence with a count is made with `Copy.counted` in the client and `oneOrMany` or `unitsOf` on the server.
- Steps, actions and fields of a process or a suggestion have words in `server/language.go`. They are put in when the page is read, not in the stored nodes: those travel as JSON inside JSON, where the marks of `say` would be escaped twice.

The closing check (harbor-g0, harbor-g1):

- `src/Unsaved.elm` (`giveUp`) is the one place where typed work is dropped: after "Leave", when another page is entered and when another person signs in. A page that can hold unsaved input tells the guard with `LeaveGuard.setDirty` in the branch of its own messages (`App.marked` for the lines of an order, a quotation and a draft purchase, `"pick"` for a pick, `DeskForms.isDirty` for the screens of `Desk`) and is given up in `giveUp` or `DeskForms.leave`.
- The question is the last of `AppShell.overlays`, so it lies over a dialog that is open.
- The actions of an order, a quotation and a draft purchase wait while its lines are unsaved: the buttons are off, and "Discard changes" stands beside Save. A new revision with the same lines (somebody approved or returned the document) is no conflict with what is typed (`Page.LineRow.sameLines`).
- Sign out and Switch demo user are off while anything is unsaved, also what is counted at the receiving desk, which keeps it when the person looks at another page.
- `server/offered.go`: goods in another warehouse than the person's own are not theirs to pick, pack or receive, so the action is not offered. A batch shows its actions off, with the reason. A delivery is offered while a line has something no delivery is planned for, and its form starts with that quantity when there is one such line.

- The page of a purchase has one way to receive (harbor-g2): the form `receive` when it has one line, else a link that opens it at the receiving desk, `#/harbor/receiving?chosen={id}`. The desk keeps the chosen delivery in its address, and `GET P/receiving?chosen=` lists it also when it comes later than the two weeks. `receive` is not offered for several lines, and `receive-lines` not for a purchase without a warehouse. The quantity a purchase orders and lacks is counted on its lines (`purchaseSums`).
- The booking dialog is unsaved when something in it is changed, not when it is open (`ScheduleForm.isDirty`).

Tests: `server/offeredwork_test.go`, `server/purchasereceive_test.go`, `tests/LineRowTest.elm`, `tests/StatusTest.elm`, `tests/ScheduleFormTest.elm`, `scripts/browser-unsaved.test.mjs`, `scripts/browser-receiving.test.mjs`.

## Speed and hardening (H35)

`node scripts/perf.mjs` starts Harbor on a full-seed database of its own, asks for every list, tile, chart and report over HTTP and measures pages in a headless browser (`--small` only shows that the script works, `--no-fail` prints and exits 0). Measured 24 Dec 2026, full seed, median of seven, on a developer machine that also ran other builds:

| What | Budget | Slowest measured |
|---|---|---|
| Server start on an existing database | 2 s | 0.12 s |
| A list, page 1 | 100 ms | 56 ms (invoices, 10 884 rows) |
| A list, last page | 250 ms | 197 ms (batches) |
| A list, with a search | 250 ms | 83 ms (batches) |
| Stock ledger, a block of 200 rows | 100 ms | 20 ms |
| Dashboard tiles, charts and reports | 300 ms | 116 ms (sales report, one year) |
| Replenishment suggestions | 300 ms | 68 ms |
| "What changed" of the live updates | 10 ms | 2 ms |
| Sign in pressed to dashboard drawn | 1.5 s | 0.65 s |
| Route change to a list with its rows drawn | 500 ms | 179 ms (orders) |
| Quotation workspace with 250 lines drawn | 800 ms | 381 ms |

Go tests at the full seed, skipped by `-short` (`server/budget_test.go`): `TestListBudgets` (each list 500 ms), `TestDefaultListsUseIndexes` (`EXPLAIN QUERY PLAN` of every list's default page), `TestCommandBudgetOnFullSeed` (journey J01 and a quotation of 250 lines through to the reserved order: each command 400 ms, the availability of 250 lines 150 ms). They want an idle machine: accepting the 250 lines takes about 300 ms and passed 400 ms when other builds ran.

`TestEveryRouteIsHitByATest` runs last in the package and names every registered route no test asked for over HTTP; `TestReadRoutesByRoleOverHTTP` holds the reads for a role that may, one that may not and a caller who is not signed in. The binary carries the client (`public/embed.go`): built with `go build -o harbor ./server`, it runs from any folder with only its database beside it. Bodies are at most 1 MiB, files 25 MiB; every answer has the security headers.

## Status (H34, dark, density, keyboard, accessibility)

`scripts/browser-quality.test.mjs` (10) sweeps the app: every page of the manager's menu in light and dark, normal and compact, with a record of each kind and the forms; the administrator, a customer, a supplier and a buyer; all of it on a phone (390 px) and at 200 % zoom (640 px wide). On each page `checkPage` (one `h1`, one `main`, names, no double id, no sideways scroll) and `lowContrast` (WCAG AA, measured on what is painted) must find nothing. It also follows the focus over page changes, forms and overlays, and uses the receiving desk and the delivery board with keys alone. What the sweep found and what was changed is in [FINDINGS.md](FINDINGS.md).

## H33, both languages everywhere

Server: `server/language.go`. A message is written once with both languages, `say("English.", "Norsk.")` or `sayf` with arguments, and travels through the domain code as one string. The answer picks the reader's language on the way out: the one saved in the person's preferences, else the browser's. So refusals, field problems, acknowledgements, facts, sections, work items and the whole action catalogue are in Norwegian for a Norwegian reader, and logic never compares a translated text. `TestEveryMessageIsInBothLanguages` reads the source and fails for a new message in one language.
Client: every text is a function in `src/Copy.elm` or `src/Copy/`; `Copy/Status.elm` names the record states, `Copy/Failure.elm` what the client says when no answer came, `Date/Text.elm` writes days and moments as the language does (2027-01-25, 25.01.2027). `public/boot.js` keeps `<html lang>` in step.
What people typed and the demo data (task names, notes, names of policies) stay in the language they were written in.
Tests: `-run 'TestSay|TestNorwegian|TestCatalogue|TestEveryMessage|TestAnswersCarry'`, `scripts/browser-norwegian.test.mjs` (2: C9, and the first half of J1 in Norwegian and dark).

## H41, recovery plan

Server: `server/recovery.go`. `P/orders/{id}/recovery?line=` (`sales.read`, not for customers and suppliers) works out for one line with something missing: wait (the day of what is bought for the order, else the next supply), another supplier (the newest valid offers, lead time and landed cost over the cost price), a transfer (a warehouse with enough free units, days of the lane) and a split delivery. Each has its day, units in time and late, extra cost and margin after in NOK; the amounts are null without `margin.read`. Two suggestions are wrong on purpose (a discontinued substitute, a held batch): `orders.review-recovery` (sales, planner, manager) keeps a rejection with its reason as a `proposals` record and refuses every approval; one approval among rejections stops them all. No model is called. A later day goes through the existing `orders.change` and its approvals.
Client: `src/Page/Recovery.elm` at `#/{org}/orders/{id}/recovery`, opened from an order with something missing.
Tests: `-run 'TestRecoveryOptions|TestWrongProposalCannotBeApplied'`, `scripts/browser-recovery.test.mjs` (2: J27, the warehouse in Norwegian on a phone).

## Status (H40, supplier portal)

Server: `server/supplierportal.go`. `P/portal` answers a supplier too (requests to answer, purchases to confirm, purchases to deliver, offers given), `P/portal-request/{id}` and `P/portal-purchase/{id}` are written field by field: only the supplier's own offers, no name of another supplier, nothing about the order or the approval. A request that is over says "closed", not who won. `purchases.report-delay` (supplier) wants a day after the promised one and a reason; the order it serves gets the exception `supplier delay` (an order on hold keeps its own reason), the buyer gets one task per purchase and a notification. `purchases.delay` stays for the buyer and the simulator. The staff route of a purchase no longer gives a supplier the approval, the order or the requester.
Client: `src/Page/Vendor.elm` and `src/Page/VendorForms.elm` (offer in the supplier's own currency, confirm, report a delay), the home in `src/Page/Portal.elm`; `src/Dialog.elm` is the form in a dialog that all three use. The addresses are the ones of staff (`/rfqs/{id}`, `/purchases/{id}`).
Tests: `-run 'TestSupplierPortalScope|TestDelayRaisesOrderException'`, `scripts/browser-supplier.test.mjs` (2: J26, Norwegian with the refused roles).

## Status (H39, transfers and allocation)

Server: `server/allocation.go`. `products.transfer` (warehouse, from its own warehouses) takes free goods of the oldest batches and makes one transfer with `batches`, `shipped` and `expected` (the days of the lane, working days); `P/products/{id}/transfer-options` has the choices. A transfer on the way is supply on its day in the availability of an order. `orders.release-reservation` and `orders.move-reservation` (planner, manager) need a reason, change both orders in one transaction, work out `unallocated` and the shortage again and write one audit row on each. Units a planned delivery counts on stay, an order on hold neither gives nor gets, and an order gets at most what it waits for. The product's view has `claims` (who gets the free stock: earliest promised day, then the order made first) and `free`.
Client: `src/Page/TransferForm.elm` (from a row of the stock levels and the product's Stock tab), `src/Page/ReservationForm.elm` (the product's Demand and supply tab), `src/Api/Allocation.elm`. The catalogue's screens moved from `src/Desk.elm` to the nested model `src/Catalogue.elm`.
Tests: `-run 'Transfer|MoveReservation'`, `scripts/browser-allocation.test.mjs` (3: J25 in two parts, the warehouse in Norwegian with the refused roles).

## Status (H38, cycle counts)

Server: `server/counts.go`, lines in `count_lines` (migration 10). `create` freezes what the ledger says of a warehouse or an aisle (at most 300 batches; a batch in another open count is left out), `enter` saves the changed lines (problems `lines.<n>.counted`), `submit` works out the differences, `recount` opens chosen lines, `approve` posts one `count` movement per line with a difference, all or nothing, `cancel`. A difference is what was counted minus what the ledger said at the moment the line was counted, so goods that leave afterwards are no difference. Five units or NOK 2 000 needs quality or a manager who did not count the line; under that the warehouse posts it. A warehouse member works only in its own warehouses, and gets neither `expected`, `variance` nor `value` until the count is posted (blind also during a recount). Stock pages still show the ledger's on-hand to the warehouse: the count is blind, the store is not closed. Units reserved for orders stop an approval that would leave fewer.

Client: `src/Page/Counts.elm`, `src/Page/Count.elm`, `src/Api/Counts.elm`, in the nested model `src/Quality.elm`. My work has the open counts for the warehouse and the counted ones for quality and managers.
Tests: `-run 'TestCount|TestBlind'`, `scripts/browser-counts.test.mjs` (2: J24, an old count and the roles in Norwegian; `HARBOR_SHOTS=<directory>` writes pictures).

## Status (H37, price lists)

Server: `server/pricing.go`. A price change is a record of its own (kind `price-changes`, parent the price list, number `PCH-`) and its lines are in `price_change_lines` (migration 9). Actions: `create`, `change-prices` on the list, `set-prices`, `adjust` (a category or the whole list; percent in basis points or an amount in minor units; rounding), `request-approval`, `approve`, `reject`, `withdraw`. A price below cost is refused with `lines.<n>.price` and nothing is written. The policy target `price change` has a seeded policy (decrease over 10 % or margin under 7.5 %: commercial). An approved change is published on its day: at start and every minute by `publishDuePrices`; quotations and orders keep their price. `GET P/price-lists/{id}/prices`, `GET P/price-changes/{id}/prices?category=` or `?changed=true`. Cost and margin need `margin.read`: warehouse, delivery and external contacts get no page.

Client: `src/Pricing.elm` (nested model of the two pages), `src/Page/PriceList.elm`, `src/Page/PriceChange.elm` (one `DataGrid` per category, typed prices kept while another category is open, review by category), `src/Page/AdjustForm.elm`.
Tests: `-run 'TestSetPrices|TestAdjust|TestPrice|TestPublish'`, `scripts/browser-prices.test.mjs` (2: J23, the roles and Norwegian; `HARBOR_SHOTS=<directory>` writes pictures).

## Status (H31, returns, credit notes, incidents)

Server: `server/returns.go` (a return holds lines; `create` from an order, `authorize`, `reject`, `receive` into quarantined batches, `set-dispositions` with restock, scrap, replace and credit per line, `credit`), `server/credits.go` (credit notes on a customer invoice, net, at most what is not credited yet, with the approval policies of the target `credit`), `server/incidents.go` (hold and release batches, resolve only when nothing is held). `GET P/orders/{id}/returnable`. A replacement is an order line with full discount, so the order's total and invoice stay. A credit note that waits for approval counts against what may still be credited, not against what is open. Client: `Quality.elm` (the nested model), `Page/Returns|Return|ReturnForm|InspectForm|Incidents|Incident.elm`, "Create credit note" on the invoice, the printed invoice and credit note.
Tests: `-run 'TestReturn|TestLookupOfDelivered|TestSeededReturn|TestCredit|TestIncident'`, `scripts/browser-returns.test.mjs` (3: J21, an incident with a hold, Norwegian and the roles; `HARBOR_SHOTS=<directory>` writes pictures).

## Status (H30, suppliers and requests for offers)

Server: `server/suppliers.go` (the form's rules, the list columns, the page's measures from the same query as the delivery report) and `server/sourcing.go` (one request asks two to five suppliers; `offerRefusal` is the one answer to "can this offer be awarded" for the page, the form and the command; an award goes into the newest draft purchase of the supplier for the same warehouse, currency and order, or a new one). `GET P/products/{id}/offers`, `POST P/purchases/bulk/place`. The older request on an order (one record per supplier) is still read. Client: `Sourcing.elm` (the nested model), `Listing.elm` (the shared model of a list page), `Page/Suppliers|Supplier|SupplierForm|Rfqs|Rfq|RfqForm.elm`; the replenishment list and an order that is short link to a filled request. "Preview order" on a purchase opens `print/purchase-order/{id}`.
Tests: `-run 'TestOffer|TestAward|TestLateOffer|TestSupplier|TestBulkPlace'`, elm-test `SupplierFormTest` (2), `scripts/browser-sourcing.test.mjs` (5: J20, a new request, the supplier's answer, suppliers with a 409 and the placement of picked purchases, sales and the warehouse).

## Status (H32, approval policies, outbox)

Server: `server/policyedit.go` has the policy commands `create`, `edit`, `enable`, `disable` and `reorder`, `GET P/policies/rules`, `GET P/policies/count?target=&rule=` (documents of the last twelve months the rule would have caught) and `GET`/`PUT P/settings/matching` (percent, amount and freight, with bounds and a revision). Quotations and purchases must each keep one enabled policy without conditions, so no document is without a step. Client: `Page/Policies.elm` (the list per kind of document), `Page/PolicyForm.elm` (the editor), `Page/Integrations.elm` (outbox and limits), `Api/Policies.elm` (its `fields` is the client's copy of the server's facts).
Tests: `-run 'TestUnknownOperator|TestPolicyC|TestMatchingSettings'`, elm-test `PoliciesTest` (3), `scripts/browser-policies.test.mjs` (3: J22, the order and the readers, the outbox with the limits).

## Status (H29, schedule)

Server: `server/schedule.go` has the booking rules and the two reads; the "unscheduled" tile of the home page and the backlog share one condition (`backlogSQL`). Client: `Page/Schedule.elm` (updates), `Page/ScheduleModel.elm`, `Page/ScheduleView.elm`, `Page/ScheduleForm.elm` (the dialog), `LocalMoment.elm` (a wall-clock time that is skipped or comes twice). The seed books its appointments at 08:00 and 11:30 Oslo time; before, half of them were outside the teams' hours.
Tests: `-run 'TestRebook|TestBooking|TestSuperseded|TestBacklog'`, elm-test `LocalMomentTest` (3), `scripts/browser-schedule.test.mjs` (3: J19 by keyboard, the clock change, holiday with cancel and a new booking by a gesture, the auditor in Norwegian at 390 px).

## Status (H28, catalogue)

Server: `server/products.go` (create, edit, discontinue, substitutes, reorder points), `server/productview.go` (`GET P/categories`, the list's columns and its `branch`, `supplier` and `quick=below` filters, the product page's `view`). A product's own `ean` is now the code the receiving and picking scan reads; without one it is made from the SKU, as before. Client: `Page/Products.elm`, `Page/Product.elm`, `Page/ProductForm.elm`, `Api/Catalog.elm`, `Copy/Catalog.elm`, wired through `Desk`.
Tests: `-run 'TestCategory|TestProduct'`, elm-test `ProductFormTest` (2), `scripts/browser-catalogue.test.mjs` (4: tree and deep link, the empty form and a taken SKU, a 409 with the merge, discontinue).

## Status (H27, order entry, amendment, credit hold)

Server (`server/orderentry.go`): order commands `create`, `copy`, `amend-lines`, `confirm` and `release-credit`. An accepted quotation meets the same credit rule as `confirm`. The order detail carries `view.edit` (the lines for the grid) while they can be changed. Client: `Page/Lines.elm` serves the quotation and the order; a line can now be removed; when somebody else saved first the typed values stay, the alert lists what they changed, and "Reapply my changes" merges the two (`Lines.replay`). The key of a save now names the document and its revision: before, the first save of a second document in one session could be refused as a reused key. Tests: `-run 'TestConfirmOverCredit|TestReleaseCredit|TestAmend|TestCopyOrder'`, four `Lines.replay` cases in `tests/LinesTest.elm`, `scripts/browser-orders.test.mjs` (J18, J3, order entry).

## Status (H26, My work and discussions)

Server: `GET P/work` (`server/worklist.go`: approvals the person has a seat for, their own tasks, the exceptions of their role and the next step that is theirs (credit an inspected return, receive an authorized one, place an approved purchase), counted with the same filters as the lists; at most 25 per source, `more` says there were others), `GET P/work-outcome/{id}` (who decided a record last), `POST P/{quotations,purchases}/bulk/approve` (each record for itself, with the revision the person saw), `GET` and `POST P/{orders,quotations}/{id}/comments` (`server/discussion.go`, migration 8 `comments`, permission `comments.write`). An external contact receives shared comments only and writes shared ones only. A shared comment tells the record's owner. A purchase that waits for approval can now also be returned to its requester (`purchases.reject`). Client: `Page/Work.elm` (`g w`; `a` approve, `r` return with a reason, `o` open, `x` tick for "Approve selected"), `Page/Discussion.elm` on the order, the quotation and the two portal pages, `Api/Work.elm`, `Copy/Work.elm`. Seeded offers in review now always have a person who can approve them. Tests: `-run 'TestWork|TestAlreadyDecided|TestPurchaseReturned|TestInternalComments|TestSharedComment'` and `scripts/browser-work.test.mjs` (J17).

## Status (H25, people, permission matrix, audit log)

Server: `server/people.go`: the memberships commands `create`, `change-role`, `set-limit` (whole minor units, `none` for no limit), `set-warehouses`, `revoke` (ends every session at once) and `restore`; `GET P/permissions` (twelve roles, built from the tables `can` reads), `GET P/people/options`, `GET P/audit-filters` and `GET P/audit-entries/{id}`. A new approver starts at 0, so nobody approves anything before a limit is set. The audit detail names what changed inside a long list of lines or sites (`sites.site-12.contact`) instead of counting characters. Client: `Page/People.elm` with the one form declaration `Page/PersonForm.elm`, `Page/Audit.elm`, `Api/Admin.elm`, `Copy/Admin.elm`. Tests: `TestInviteAndDeactivate`, `TestRoleAndLimitRules`, `TestPermissionsMatrixEndpoint`, `TestAuditListFilters`, `TestAuditExportCsv`, `scripts/browser-admin.test.mjs` (J12, C8).

## Status (H24, search, palette, shortcuts, saved views)

Server: `GET P/search?q=` (up to eight hits a kind with the number there are; `kind` and `id` name one record), `GET`/`PUT P/views/{quotations,orders,invoices,stock-levels}` (`server/search.go`, migration 7 `saved_views`): the organisation's shared views are seeded and nobody can change them, the person's own are replaced as a whole. Client: `Palette.elm` (palette, shortcut help and the list of shortcuts, all built from the person's permissions), `Page/Search.elm`, `Views.elm` (what a `ServerList` page needs to keep its views on the server: only the person's own are sent, and nothing before they have been read). Keys: `Ctrl+K` palette, `?` help, `g` then `h o q c p s d i`, `/` search this list, `n` new, `e` edit, `Ctrl+S` save the lines of a quotation; `g w` comes with My work (H26). Sign out moved to the account menu, where the narrow top bar has room for it. When another person signs in on the page, every list, search and recent record of the last one is dropped, and so is an answer the last one asked for (`scripts/browser-persons.test.mjs`). Tests: `TestSearchScope`, `TestSavedViewsPerUserAndShared`, `scripts/browser-keyboard.test.mjs` (C11).

## Status (H23, reports)

Server: `GET P/reports/{sales,delivery,receivables}` with `from`, `to` and `group`, and `receivables.csv` (`server/reports.go`; `reports.read`, and `finance.read` for the receivables). Each report's chart and table are one set of rows, and each row carries the list it was counted from (`quick=placed`, `createdFrom`, `lostReason` and `quick=promised` are new list filters). Client: `Page/Reports.elm` (state, period and grouping in the address) with `Page/ReportSales.elm`, `ReportDelivery.elm` and `ReportReceivables.elm`. Tests: the four `TestReport...` and `scripts/browser-reports.test.mjs` (J9).

## Status (H22, dashboards by role)

Server: `GET P/dashboard` (the row of the person's role), `GET P/dashboard/{tile}` and `GET P/dashboard-charts/{chart}` (`server/dashboard.go`, `dashboard_charts.go`; a tile outside the role's row answers 403, and external roles have no row), the named filters of every list in `quickfilters.go`, the late reason of an order in `delivery.go`, and one receivables query in `receivables.go` shared with the credit exposure. The seed gives completed orders a late reason, returns a cause and a date, and the last two weeks their sign-ins. Client: `Page/Home.elm` with `Api/Reports.elm` and `Copy/Reports.elm`, wired in `Desk.elm`; `Narrowed.elm` holds the parameters a link may set on a list and the note above its rows; the generic list passes the address' query to the server. Tests: `TestDashboardTilesMatchLists` (every tile and every bar of every role against its list), `TestDashboardTilesByRole`, `TestAtRiskDefinition`, `TestLateReasonIsKept`, and `scripts/browser-home.test.mjs` (J10).

## Status (H21, the live company and notifications)

Start the server with `--simulate` (and `--simulate-interval 10s`; 45 s by default) and customers and suppliers act by themselves: requests arrive, purchases are confirmed or delayed, deliveries arrive, invoices are paid, quotations are accepted or expire. `server/ticker.go` runs each event as one ordinary command of the member `system`, which holds exactly six actions and cannot sign in; it never touches a pinned record (the flagship chains and what grows out of them) or one that changed in the last ten minutes. `server/notifications.go` tells the owner of the record. The client's half is `Live.elm`.
Lists were read once per address before this slice; they are now read again on every visit and after a change elsewhere.
Tests: `-run 'TestSimulate|TestTicker|TestSystem|TestChanges|TestNotifications'` (5), `scripts/browser-live.test.mjs` (3: a dialog and its focus across two polls, the bell, a change from another session with pause and resume).

## Status (H20, invoices and the three-way match)

Server: `server/matching.go` (tolerances, the match per line and per charge, dispute, accept variance, void duplicate, the invoice view) and `server/finance.go` (invoice from an order, supplier invoice with lines and charges, settlement up to the open gross amount). Client: `Page/Invoices.elm`, `Page/Invoice.elm`, `Page/Matching.elm`, `Page/InvoiceParts.elm`; the new back-office screens are one nested model in `Desk.elm`, so `Main` has one message for them all.
Tests: `-run 'TestMatch|TestUnordered|TestAcceptVariance|TestVoid|TestSettlement|TestCreateInvoices|TestActionLabels'`, elm-test `FinanceTests` (4), `scripts/browser-finance.test.mjs` (3: the queue, the invoice page, the list with roles).

## Status (H19, picking and the delivery board)

The last parts: the scan field of the shipment page (`Scan.pick`, elm-test in `ScanTest`; the product's codes come with the shipment) and the menu of a board card (`ContextMenu`: the next step, the order, the shipments). A picked quantity is typed in a `Table`; a `DataGrid` was not worth it for one editable column. A shipment that is not part of a delivery group shows its own `SHP-` number on the board.

Server (done, `server/picking.go`): order action `release` ("Release to warehouse": a planned shipment for every fully reserved line that has none; shipments of one order, site and day share `data.delivery`, a `DEL-` number); shipment `start-pick` (planned to picking, keeps the pick lines: reserved batches oldest first, with bin); `pack` from planned or picking with optional `picks` [{batch, quantity}] and `short=backorder` (below the quantity: 409 `shortPick`; with backorder the shipment keeps the picked sum, a new planned shipment holds the rest and the order flag `short` is set); a held reserved batch refuses `pack` with 409 `heldBatch`. Routes: `GET P/shipments/board?warehouse=&date=`, `GET P/shipments/pick?warehouse=&date=`, `GET P/deliveries/{number}` (delivery note: batch numbers, customer language), `POST P/deliveries/{number}/commands` (all or nothing; a shipment without a number is its own group, named by its id). Tests: `-run 'TestRelease|TestPick|TestShortPick|TestDeliveryGroup|TestHeldBatch|TestDeliveryNote'`.
Client (B30, finishes the H19 slice but for the scan and the context menu): `#/harbor/shipments` (`Page/Shipments.elm`: `ServerList` with a state filter, a row opens the shipment), `#/harbor/shipments/{id}` (`Page/Shipment.elm`: facts, pick lines oldest batch first with a held batch marked, a quantity per batch, Start picking, Confirm picked quantity; a quantity below the order shows the short-pick notice and a backorder box), `#/harbor/shipments/board` (`Page/ShipmentBoard.elm`: `Kanban` with the next-step Move to, `DatePicker` and warehouse `Select`, the day's pick list below with its print link), Orders bulk bar (`Page/Orders.elm`: select rows, "Release to warehouse" opens a `ConfirmDialog`, the answer names every order, released or refused with the reason; server `POST P/orders/bulk/release`, `server/bulkrelease.go`, savepoint per order), prints `#/harbor/print/{delivery-note, pick-list or quotation}/{id}` (`Page/Print.elm`, `Api/Print.elm`, `PrintText.elm`; the counterpart's language; no shell, so a page prints without navigation and with whole tables; no Print button, the browser's own print does it, DECISIONS run 42), Also from H20 (partly): `#/harbor/invoices` (`Page/Invoices.elm`, `Copy/Finance.elm`) and Create invoices in the Orders bulk bar for finance and managers (`server/bulkorders.go`, the same route family as release). Browser `scripts/browser-delivery.test.mjs` (J7 both halves, C15 print half, J11 first part). Elm limits: `App.elm` is 872 lines (over 800), split it before the next page is added. Left: the barcode scan field on the shipment page (needs `Scan`, H18 has it for receiving), `ContextMenu` on board cards, a pick `DataGrid` (the page uses a `Table` with one input per batch).

## Status (H18, the receiving desk)

`#/harbor/receiving` (screen 16): left, the purchases and transfers expected in the next two weeks for the person's warehouses, late ones first
(`GET P/receiving?warehouse=&from=&to=&chosen=`, `stock.read`, warehouse scope); right, the chosen purchase's open lines in a `DataGrid` (received now, damaged,
bin; a row not received now leaves with `onRemove`), a scan field (`Scan.elm`: an EAN-13 or SKU adds 1 to a line; unknown codes and codes over the open
quantity are reported and counted), a bin for the whole receipt, a note, evidence files (`UploadQueue`, staged on the purchase at once) and "Post receipt".
One command, `receive-lines` (`lines = [{line, received, damaged, bin}]`, `evidence`, `reason`, `warehouse`): a usable batch per line and a quarantined
batch for damaged units with their `receipt` movements, the purchase lines' `received`, the staged files attached, all in one transaction. Damaged units need
evidence (422 `evidence`); receiving more than the open quantity plus 2 % (at least 1 unit) needs a reason (422 `lines.N.received`; the purchase is flagged
`overReceipt` and invariant L9 allows it). `GET P/scan?code=` resolves an EAN-13 or SKU (Harbor products have no printed EAN: it is derived from the SKU,
`eanOf`). After posting a toast says so, the list reloads and the next purchase is selected with focus on it. An incoming transfer is received from the same
desk with the existing transfer `receive`. Seed: the placed open purchases are spread over Oslo, Drammen and Bergen so Sam and Ingrid have work.
Tests: `-run 'TestReceive|TestOverReceipt|TestDamaged|TestScan'`, elm-test `ScanTest` (3), `scripts/browser-receiving.test.mjs` (J5, 390 px, J6 on the desk, from the page of a purchase, the address).

## Status (H17, purchases with lines and replenishment)

`#/harbor/replenishment` lists what is projected below its reorder point; selected rows become draft purchases (one per supplier,
warehouse and currency) in one command, `POST P/replenishment/commands` (`create-purchases`, all or nothing, `purchases.create` = procurement).
Purchases hold `lines`; a one-line purchase keeps `product`, `quantity`, `received`, `cost`. `set-lines` replaces the lines of a draft; `submit`
and `approve` run the purchase policies (manager; finance over NOK 250 000) with seats, the preparer excluded. `receive` is for a purchase with
one line; several are received at the desk (H18). Tests: `-run 'TestReplenishment|TestCreatePurchases|TestPurchaseOver|TestOneLinePurchase'`,
`scripts/browser-supply.test.mjs` (2 cases: J4, empty state).

## Status (H16, stock: levels, batches, ledger, warehouse scope)

Stock levels (`#/harbor/stock`), the batch page (`#/harbor/stock/{id}`) and the stock ledger (`#/harbor/movements`, scrolling with the
server sum of its filter) are screens. A batch shows what a hold affects before the hold dialog is confirmed; hold, release and
count are the server's typed dialogs. A warehouse member's commands outside their warehouses are refused (403 naming the warehouse) and
their buttons are disabled with the reason. Tests: `-run 'TestWarehouseScope|TestHold|TestLedger'`,
`scripts/browser-stock.test.mjs` (3 cases: J6, hold with affected count, ledger scroll and sum with the CSV).

## Status (H15, requests and the customer portal)

Staff have a Requests list (`#/harbor/requests?status=&search=`, `ServerList` with a status filter) and a
Request page (`#/harbor/requests/{id}`: the original text as Markdown, the facts, "Prepare quotation" is the
server's `quote` action, or a link to the quotation already prepared; `view` from `requestView`). A customer
signs in to the portal (`#/harbor/portal`): offers to answer and orders on their way as cards, the offer page
(`portal/offers/{id}`: the exact revision, lines, totals with VAT, a `Diff.fields` of what changed since the
revision before it, Accept and "Ask for a change" as the server's typed forms) and the order page
(`portal/orders/{id}`: progress and shipments per delivery site). The server answers `GET P/portal`,
`P/portal-offer/{id}` and `P/portal-order/{id}` from hand-built projections (`server/portal.go`): never `cost`,
`margin`, `supplier`, `notes` or the approval block. The quotation action `ask-change` (customer, from sent)
returns the offer to draft and stores the text, which Morgan reads in an alert on the quotation. A supplier gets an
empty portal until H40. Tests: `-run TestPortal` (3), `scripts/browser-portal.test.mjs` (3 cases: J1 completed at
390 px with one order and 80 reserved, ask-change, the requests screens).

## Status (H13, quotation workspace)

Quotations have their own list (`#/harbor/quotations?quick=`: mine in draft, waiting for approval,
expiring this week, lost) and workspace (`#/harbor/quotations/{id}`). The line part
(`src/Page/Lines.elm`, written to be reused by order entry in H27) is a `DataGrid` with
"Add product" (`Select.serverSearch` over `P/lookup/products`; the price comes from the customer's list on Save), a pasted TSV block, the grid's own checks (quantity 1-100 000), the
server's problems on their cells and in an error summary whose entries focus the cell, and Save as
ONE `set-lines` command (two fast presses send one), also by Mod+S; the Save `SplitButton` has "Save and request review" (saves, then opens the server's `submit` form). Each saved line's price source ("Public sector list, valid from ...") is a tooltip on its info button. The list has "New quotation" (the `create` action) and a margin % column for roles with `margin.read` (`marginBp` in the list rows). Totals are computed in the client by
`src/Lines.elm` with the server's rules: a line's net rounds half away from zero, VAT is rounded once
per rate group, gross = net + VAT (`tests/LinesTest.elm`: the flagship reads 228 000,00 net,
57 000,00 VAT, 285 000,00 to pay, 30,0 % margin). Server (`server/quotations.go`): `resolvePrice`
(the customer's list at the date, else Standard; the list's name and date are copied to the line),
`set-lines` (every bad line at once as `lines.<n>.<field>`: unknown or discontinued product, a site
that is not the customer's, a wanted date in the past, a net unit price under cost; under cost + 8 %
is accepted and sets the fact `underFloor`), `edit-header`, `new-revision` (a sent offer is
superseded by a draft copy), `create`, and the quotation `view` (lines, totals with VAT per rate,
availability). Any change after review returns the quotation to draft, and the page says so before
saving. A sent or accepted revision cannot change. Illustrative VAT rates, not tax advice.
Started H14: `reject` and `decline` take a reason code (price, delivery date, chose competitor, no decision, other with text) kept as `lostReason` and shown in a list column; `GET P/{kind}/{id}/revisions` (revision, state, actor, action, time) and `/revisions/{n}` (one snapshot, projected; scoped prefix only). Not yet: policies, approval steps and seats, the approval panel, the Revisions tab.

## Status (H12, orders)

Orders have their own list (`#/harbor/orders?quick=&search=&sort=&page=`, quick filters At risk,
Late, Shortage, Credit hold, To invoice; CSV with the same filter) and workspace
(`#/harbor/orders/{id}`): three state badges (fulfilment, financial, exception), the availability
summary ("80 reserved, 40 short" and "8 lines in stock, 4 lines short (40 units), earliest ..."), the
document chain as a `Stepper` whose steps select the tab that lists those documents, the lines grouped
by site with sums and each line's availability, and Money (net, VAT, to pay, quoted margin against
the margin at today's cost). Availability is signature A (`server/orders.go`): `allocate` counts
free stock and open purchase lines once across the document's lines and other open orders (an earlier
due date wins), then gives the earliest date and transfer advice; `GET P/availability` answers it
for one more line. `src/Availability.elm` words it (`tests/AvailabilityTest.elm`). Not yet: saved
views on Orders, a History tab and the "why is this line late" drawer on the workspace.

## Status (H11, typed action dialogs)

Every field of the action catalogue declares its type in `server/catalog.go` (`.is("quantity")`,
`.money("")`, `.lookup("warehouses")`; `TestEveryFieldHasADeclaredType`), and the action dialogs
draw a control per type (`src/Ui/TypedField.elm`): `MoneyInput`, `DatePicker`, `DateTimePicker`,
`NumberInput` for integers, quantities and percentages, a `Select` with server search on
`P/lookup/{kind}` for lookups. The wire values did not change: money is integer minor units, a
date `YYYY-MM-DD`, an instant RFC 3339, a discount basis points (`tests/TypedFieldTest.elm`). A
command's fields are checked all at once (`checkFields`: required and type), so a dialog with two
bad fields shows both messages. Catalogue entries are built with
`entry(id, text(en, nb), text(en, nb), ...)`, with every label, description and hint in both languages.
`Ui/ActionForm.elm` still draws every dialog from the server's descriptions; the typed
`Form.Spec` forms per page (receive, hold, transfer, ...) come with those pages.

## Status (H10, customers)

Customers have their own three screens, the pattern later kinds copy: the list
(`#/harbor/customers`), the customer page (`#/harbor/customers/{id}`: tabs Account, Delivery
sites, History) and the form (`#/harbor/customers/new`, `#/harbor/customers/{id}/edit`). Creating a
customer needs a valid, unused organisation number. Main was split (B25): `App.elm` holds the model,
the messages and the session helpers, `View.elm` the shell and the screen switch.

### How a list, detail and form are built here

- Server: one file per area (`server/customers.go`): the actions and their fields
  (`customerActions`, `customerFields`), the rules as `invalid(field, text)` so a problem lands on
  its field (`sites.<n>.<field>` for a row), the list's computed columns (`customerRows`), the
  typed detail block (`customerView`, in `view`). Tests: `server/customers_test.go`.
- Sending: `src/Transport.elm` is the only module that knows `elm/http`; `Klar.Api` reads every answer to a
  `Remote.Problem`. `src/Api.elm` has what is Harbor's own: the scoped paths, a command with its id in the
  body, and `endsSession`. `Api.repeatable` is for a command the person may press again after a lost answer: its
  id is made of the wish (`src/Wish.elm`) and of what is sent. A press that sets a state (notifications read,
  preferences, views, a draft, a group on the delivery board) has a new id each time, and the server looks first.
- Api: `src/Api/Sales.elm`: the typed `Customer` read from the detail answer (`customerOf`),
  `getCustomer`, and `send` for one command (`create`, `edit`, `set-sites`; the command id is the
  Idempotency-Key). History rows carry their field changes (`Api.Records.Event`).
- List: `src/Page/Customers.elm`. `ServerList` with `setParamNames` and `setDefaultSort`; `enter`
  gives every address to `fromQueryString` (the library's loop guard); `follow` turns a step
  into requests and the query the address carries. CSV: `P/customers/export.csv`.
- Detail: `src/Page/Customer.elm`. Its model is the open tab; the record is Main's `detail`.
  Edit links to the form; the other actions of the role open the action editor (`Command`).
  History is an `AuditLog`, each entry with a `Diff.fields` of its changes.
- Form: `src/Page/CustomerForm.elm`. One `Form.Spec` (masks for the organisation number and the
  postcodes, money for the limit, sites as `rows` with a hidden `id`), `fill` (tested with
  `Form.Check.roundTrip` in `tests/CustomerFormTest.elm`), save = one command with the
  account and its sites, so a refused site saves nothing; a 422 lands on its field; a lost answer
  keeps the command id, so Try again gets the first outcome back; a 409 fetches the record and shows a `ConflictResolver`
  (`fieldWith` for the numbers) whose choices go into the draft.
- Main: a `Screen` constructor (`src/Screen.elm`), a field in `App.Model`, one Msg; the form is
  made once per visit (`customerForm = Nothing` on entering a route) and its `isDirty` feeds the
  `LeaveGuard` key `customer-form`. Routes: `Route.Edit` for `/edit`, `Item "customers" "new"`.
- The second copy: `Page/Orders.elm` (list, `quick` parameter) and `Page/Order.elm` (a detail page that
  asks for its own `GET P/orders/{id}` to read the typed `view`; Main's `orderDid`/`ordersDid` in `App.elm`).
- Texts: `src/Copy/Sales.elm`, one function per text, English and Norwegian.
- Browser: C4, C12, C5, C6, the tabs case and C8 in `scripts/browser.test.mjs`; form inputs are
  found by their label (`fieldId`), ids `customer-save`, `customer-edit`, `customer-conflict-card`.

## Status (K1, server on klar-go)

The server runs on `klar-go` (`../../klar-go`, `go.mod` `replace`): `klar.Open` opens and migrates
the database (the old `migrations` table is kept as `migrations_before_klar`), keeps the sessions
(`klar_sessions`, cookie `harbor_session`, PBKDF2 of the package), serves the built client and the
security headers, and runs every route (`server/routes.go`, `registerRoutes`) with its permission.
API shape now:

- Every change (POST, PUT, DELETE) needs an `Idempotency-Key` header; a repeat with the same key and
  body gets the first answer back and changes nothing (`klar_idempotency`). A business command's
  key is its command `id` (`{id, action, revision, fields}`; a different `id` is a 422);
  `GET P/commands/{id}` reads the stored answer. A staged upload's key is its `uploadID` (25 MiB).
- There is no `X-Harbor-Request` header any more: the cookie is `SameSite=Strict` and a change
  from another origin is a 403.
- Sign-in stays Harbor's own route, `POST /api/v1/session` with `{email, password, org}`, which
  calls `Ctx.SignIn`; the package's `POST /api/session` signs nobody in. Sign-out
  (`DELETE /api/v1/session`) ends the request's own session (`Ctx.SignOut`).
- The scoped prefix `/api/v1/scope/{org}/{actor}/` is checked in `Config.Tenant` (401
  `sessionChanged`); the tenant is the organisation's rowid.
- The audit trail is `klar_audit` (migration 5 copied every old row; migration 6 dropped the
  bridge view): organisation in `tenant_id`, person in `user_id` and `user_name`, record in
  `entity`/`entity_id`, Harbor's own fields (org, actor, command, revision, origin, number) in
  `detail` beside `changes`. The tables `audit`, `sessions` and `commands` are gone.
- Paged lists run through `Ctx.Page` (`pageSize` 50 when absent, at most 100) and exports
  through `Ctx.All`. The scrolling ledger (`P/movements`, offset/limit with a sum) takes its
  conditions from `Ctx.Filter` and runs its own block query (`// KLAR-GO GAP`: `Ctx.Page` has no
  offset and limit).

## Status (H9, lists, lookup, export)

Every list answers COMMON 1.12: `{items,total,page,pageSize}` for `P/{kind}`, `P/stock-levels`,
`P/batches`, `P/audit`; `P/movements` scrolls with `offset` and `limit` (`scrollParams` in
`server/list.go`, `Api.scrollUrl`) and answers `{items,total,offset,limit,sum}`. Parameters: `q`,
`sort`, `dir`, `from`, `to` and the list's filters (`status`, `owner`, `customer`, `supplier`,
`warehouse`, `product`, `category`, `parent`, `currency`, `flag`, and the time switches `late`,
`overdue`, `expiring` for the kinds that have them); an unknown name or value is 422 with the
parameter in `fields`. `server/list.go` has `List` and `Page` with klar-go's field and method names, so
the move to klar-go (K1) swaps the type. `P/lookup/{kind}?q=&ids=` answers 25 options.
`P/{list}/export.csv` (orders, customers, invoices, requests, quotations, purchases, stock-levels,
movements, audit) streams every matching row, audited as `export.csv`. Tests:
`-run 'TestList|TestSearch|TestLookup|TestExport|TestLedger'`. The client reads `items`; the old
`P/exports` route stays for the generic list's button until H10.

## Status (H7, client foundation)

H7 gives the client its foundation: `Route.elm` (typed fragment routes, `parse`/`href`/`title`,
round-trip tested), `Context.elm` (settings, language, the signed-in person with the permission
names of the session, `can`), `Zone.elm` (the organisation's clock changes as `Time.customZone`),
`Page/Settings` (language, mode, density, saved per person on the server and in `localStorage`
under `harbor.preferences` through the one port), `Page/NotFound` and `Page/NoAccess`, a
navigation built from `can`, the account menu with "Switch demo user" (`--demo` only), `Copy.elm`
and `Copy/Shell.elm` as functions in both languages, `public/boot.js`, `print.css`, and the test
kit: `npm run test:elm` (`tests/`), `scripts/lib-harbor.mjs` and the browser file with C1, C2, C3,
C10, C13 and J13-J16. The document title is `<page> - Harbor`. `#/harbor/audit` needs `audit.read` (screen H25).

## Status (H4, schema v2 B)

H4 (migration 3 "projection") adds typed columns to `records` (number, date, amount, amount_nok,
currency, owner, warehouse, product, category, flags, search, created), the line tables
`order_lines` and `purchase_lines`, `counters`, a ledger with product, warehouse, kind and unit
cost, `stock_levels` (rebuilt for the touched pairs before each command commits), `booking_slots`,
audit columns (actor name, kind, number, `detail` with the field diff) and the empty tables
`reorder`, `categories`, `prices`, `rates`, `lanes`, `resources` (filled by H5). `project(r)` in
`server/project.go` is the only writer of those columns; an older v2 file is backfilled when opened.

Every `json_extract` on the listed keys (`product`, `warehouse`, `resource`, `reference`, `owner`,
`line`) is gone from non-test Go. What remains reads other keys of `data` (`quantity`, `amount`,
`direction`, `visibility`, `order`, `cost`, `due`, `received`) and the historic migration 2 to 3
backfill; they get columns when the screen that needs them is built.

## Status (H3, schema v2 A)

Sign-in is real: email, password and organisation (PBKDF2-SHA256, hashed session
tokens, five failures a minute give 429). The demo users listed on the sign-in page
fill the address; passwords are `harbor-<role>-1` (Cove Equipment's administrator,
`drew@cove.example`, is `harbor-admin-2`; its other people cannot sign in).
`GET /api/v1/session` answers with `permissions`, `preferences` and `zone`;
`PUT .../preferences` takes locale, mode and density. `POST /api/v1/demo-session`
(only with `--demo`) switches the signed-in user to another demo user of the same
organisation; the menu entry that uses it arrives with H7. Read routes need the
area permission (`sales.read`, `supply.read`, `stock.read`, ...).

Two notes for the owner: the old learning database `data/harbor.sqlite` is left
untouched and no longer used (the new default is `data/harbor-v2.sqlite`; the server
refuses a learning file with a message and never changes it); SPEC sections 23-25 are
not part of this build.

## Run

Install the repository's pinned Elm tools with `npm install` at the repository
root. Install Go 1.26 or set `KLAR_GO` to its executable. The repository's existing
bundled Go toolchain is also recognized.

```sh
# From the repository root:
npm run harbor

# Or, from apps/harbor:
npm start
```

Open **http://127.0.0.1:8084**. To use another port:

```sh
npm run build
node scripts/run.mjs --port 8085
```

Root `npm start` also starts Harbor and prints its link at `/harbor-app/` on the
website. Each app has a separate loopback origin and its own session cookie.

The only directly required Go package is `modernc.org/sqlite`, pinned to the same
version as the other repository apps. Its Go transitive dependencies are recorded
in `go.mod` and `go.sum`. The Elm application uses only official `elm/*` packages
plus Klar through `../../src`. No new npm dependency, application Node server,
frontend JavaScript framework, ORM, CSS framework or external AI SDK is used.

## Demo identities and data

Choose Harbor Supply or Cove Equipment, then a demo user to fill the address, and type the demo password. Authentication is
an explicit synthetic demo facility. The server requires `--demo`, binds only to
a loopback IP, issues an HttpOnly SameSite=Strict cookie, checks the mutation
header and Origin, and rechecks current membership inside business transactions.
This is not production identity integration.

| Persona | Responsibility |
| --- | --- |
| Morgan | Requests, quotations and customer records |
| Noor | Independent commercial review |
| Riley | Scoped customer offer acceptance and delivery feedback |
| Lin | Supplier offers and purchasing |
| Taylor | Independent purchase approval and escalation |
| Casey | Supplier North's own requests, offers and purchases |
| Sam | Receiving, allocation, transfers, picking and delivery |
| Alex | Projects, tasks, bookings and workflow authoring |
| Jamie | Quality holds, return inspection and incidents |
| Priya | Invoice matching, credits and simulated settlement |
| Ellis | Read-only investigation |
| Drew | Membership, role and connector administration |

Sessions are checked on every read and write. Browser requests carry the expected
organization and actor, so a cookie changed in another tab cannot silently switch
an existing workspace. External views exclude draft offers/orders, supplier
competition, internal notes and internal navigation. Sign out and the
switch of demo user are disabled until unsaved input is saved or discarded.

SQLite lives at `data/harbor-v2.sqlite` (migrations table `migrations(version, name, applied_at)`). Normal startup seeds only an empty database
and never resets an existing one. To start a separate disposable learning dataset,
pass a **new** path with `--db data/my-experiment.sqlite`. Tests create independent
temporary databases and clean up only their own temporary directories.

The seed (H5, `server/seed*.go`) is a company with a history, written directly in final
states in one transaction: no command, no `versions` row, one password hash per distinct
password. `--seed-size small` (default) or `full` picks the size; dates follow the
server clock (`today`), promised and due dates fall on Norwegian working days
(`holidays.go`). Two organizations from two random streams: Harbor Supply AS and Cove
Equipment AS. The small size has per organization: 8 warehouses, 90 categories, 120
products (with EAN-13 and ABC class), 40 customers (Beacon Offices has the twelve sites),
12 suppliers, 3 price lists with 300 prices, 45 purchases with lines, receipts and
batches, 150 orders (100 delivered with first-in-first-out picks, 18 cancelled, 20
drafts), shipments, customer and supplier invoices, 60 quotations, 40 requests, 10
returns with credits, 60 tasks, 40 bookings and about 500 ledger movements; the largest
typed table is `movements`. `checkInvariants` (`invariants.go`) holds L1-L9 of the SPEC
and is run by the seed test. Twelve personas plus Ingrid (Bergen) are demo users; Kai is
deactivated. H8 adds the open pipeline in mid-states (quotations in review and sent, open orders with reservations, shortages, late, quality and credit holds, planned deliveries, purchases awaiting approval or placed, supplier invoices to match with variances, a freight line and duplicates, open returns, unscheduled installations; the small seed uses a twelfth of the full counts, at least one of each), the three pinned flagship requests (Beacon Offices, Fjordbyen kommune, Nordlys Eiendom AS) and these edge cases, by name: customer Ålesund Sjømat & Utstyr AS; customer O'Neill & Sønner AS; a product name of 120 characters; a customer with every optional field empty; a zero-amount sample order; an invoice overdue today; a request titled =SUM(A1) please quote; the deactivated user Kai; the long order (250 lines in the full seed, 60 in the small one). The history has a seasonal order intake (peak August to October, dip in July and after 20 December), the first thirtieth of the customers (the top 40 of 1 200 in the full seed) carry 55 % of the documents, 3 % of the customers have a credit limit below what they buy, reservations name their order line, and the planned deliveries are even over the five working days from today (35 a day in the full seed, 2 in the small one). Cove Equipment is drawn from its own random stream. The full size (`TestSeedFullSizeAndTime`: 15 s, 80 MB, row floors, empty `checkInvariants`) logs its phases and the largest tables: the history also holds buffer stock in a second (and for a third of the products a third) warehouse, 1 200 transfers to the home warehouses (a few still in transit), monthly cycle counts per warehouse with their count movements, and the audit of the last 90 days follows each document through its states. The seed writes in one transaction with prepared statements, computes the projection in Go (`projectedValues`, the same function `project` uses), drops the secondary indexes while it writes and builds them again before it commits, and rebuilds `stock_levels` with one set-based statement. Measured on 16 Dec 2026 with other work on the machine: 12.7 s and every floor met, but 116 MB (records 52 MB, its indexes about 30 MB, movements 19 MB with indexes); 80 MB needs a leaner record row, not fewer rows. B18 dropped unused indexes and vacuums into 16 KB pages (94 MB, 5.7 s). B19 stores the seed's record documents lean (`server/lean.go`): keys the row already holds (number, reference, SKU, category, price, warehouse, product, currency, total, due, owner, the parent as order/receipt/purchase, customer, supplier), the lines of orders and purchases (from `order_lines`, `purchase_lines`), and the lines and allocations of delivered shipments (from the order's lines and the dispatch movements) are left out of `data` and named in its key `~`; `getRecord` and `recordsWhere` put them back, so the API and every reader see the same document, and a record the app saves is written whole. Default ledger reasons are stored empty and read back with `movementReason`. `TestLeanSeedReadsAsWhole` reads every record of a lean small seed against a whole one. Full seed after B19 (shared machine): records 29 MB, database about 77.6 MB, every floor met, empty `checkInvariants`.

## Connected work

- Supplier requests retain the original offers. Selection checks minimum quantity,
  shipping charges, product status and delivery constraints. Cross-currency
  comparison uses the explicitly named illustrative EUR/NOK rate.
- Order changes have separate commercial, planning and customer decisions against
  the target revision. The original promise remains in history.
- Receipts append stock movements; damaged units enter a separate held batch.
  Partial holds move affected reservations. Transfers become available at their
  destination only after receipt. Stock counts append adjustments.
- Returns trace to delivered quantities. Inspection and a finance credit are
  separate decisions. Duplicate supplier invoice references cannot be matched or
  paid. Received quantities cap supplier invoice matching.
- The deterministic assistant prepares suggestions with target/evidence revisions.
  Incorrect product/total, missing evidence and outdated evidence fixtures cannot
  apply. Only internal planning notes are an enabled AI mutation in this version.
- The visual process editor supports ordered nodes, branches and bounded returns.
  Published definitions are immutable; runs retain their definition snapshot.
  Human review roles, wait deadlines, pause/resume/cancel and five allowlisted
  bindings are server enforced. Progress is explicit, transactionally durable
  advancement; there is no autonomous background worker.
- Price imports (`#/harbor/imports/prices`, five steps) take a CSV file of at most 20 000
  rows, ask for the columns and the number format, refuse a price that can be read in two
  ways, let a person leave rows out, and change the rest in one transaction. The approval
  policies of a price change hold here too: another person then commits. Bulk reassignment captures exact
  task IDs and revisions, retains per-target failures and never reapplies successful
  assignments. Exports capture an authorized query in one SQLite transaction.
- Files up to 25 MiB are staged, then explicitly attached. Stopping at staging
  cannot silently attach a file. Downloads always use attachment disposition;
  uploaded HTML is not executed.

## Verification

```sh
npm run verify                  # optimized Elm build, Go tests, Chromium workflows
node scripts/accounting.mjs    # source buckets, hashes and optimized bundle size
```

Browser tests use the repository's existing dependency-free Chromium driver. They
exercise real mouse/key input, dirty navigation, raw input preservation, draft
recovery, locale switching, a 390px portal, a dropped committed response,
reconciliation and failed refresh with focus preserved. Expected deliberately
injected HTTP/network failures are distinguished from unexpected console errors.
Screenshots are written to ignored `screenshots/` for inspection.

The machine-readable implemented service contract is at `/api/v1/contract`.
Business commands use `{ id, action, revision, fields }`. `id` identifies the
logical operation; identical retries replay its stored outcome, and changed content
under the same key is rejected. `/api/v1/commands/{id}` resolves a missing reply.

Server shell (H2). Flags: `--host` (loopback only, default 127.0.0.1), `--port` (default 8084,
`0` picks a free port), `--db`, `--public` (a directory; empty serves the files embedded from
`public/embed.go`, so run `npm run build` before `go build`), `--demo` (required), `--clock
<RFC 3339>` (with `--demo`; the clock starts there and runs on; use a fresh `--db`). `--addr` is
gone. `GET /api/health` answers `{"status":"ok","app":"harbor","schema":n}` without a session.
Every route is in the table in `server/routes.go` with a permission; commands need
`<kind>.<action>` from the catalogue (`server/permissions.go`) and a role without it gets 403
before anything is written. An unknown `/api/` path is a JSON 404. Error codes are lowerCamelCase
(`unauthenticated`, `forbidden`, `conflict` with `current`, `idempotencyKeyReused` as 422,
`sessionChanged`, `internal`). The store opens with `_txlock=immediate` and four connections.
Record details expose the permitted current action schemas; clients never choose
authority by sending a role flag.

## Layout

```text
src/                 Elm client (COMMON 1.15 layout since H6): Main (shell, session,
                     dispatch), Api (transport) and Api/Records, Command (submit
                     lifecycle, drafts, reconcile), Route, Preferences, Ui and
                     Ui/ActionForm, Page/SignIn, Home, List, Record, Process
server/              Go HTTP, authorization, transactions, domain rules and tests
public/              HTML entry point and mounting script; compiled Elm is ignored
scripts/             build/run/test tooling, browser checks and code accounting
SPEC.md              product and independent evaluation destination
COVERAGE.md          implementation and verification limits by requirement
FINDINGS.md          observed consumer gaps and application tradeoffs
ACCOUNTING.json      reproducible source counts and reference hashes
```
