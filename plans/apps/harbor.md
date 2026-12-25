# Harbor: build plan

Plan task TB16. Written Mon 14 Dec 2026 from `elm-klar-auto-b` at `0da9e0c` (work tree clean for
`apps/harbor`; revised the same night after two reviews and the cross-app review in `INDEX.md`). Read with `COMMON.md` and
`KLAR-CAPABILITIES.md` in this folder: their rules hold unless a line below says "differs from
COMMON". Paths are relative to `apps/harbor/` unless they start with another directory. `P` means
the API prefix `/api/v1/scope/{org}/{actor}`.

## 0. State today

Measured (`wc -l`, blank lines included):

| | Today | Note |
|---|---|---|
| Go, `server/*.go` | 4 951 lines, of which 784 tests | 21 test functions; `commands.go` 951, `http.go` 855, `server_test.go` 784, `execution.go` 684 are over the 600 limit |
| Elm, `src/*.elm` | 2 167 lines | `Main.elm` 1 703 (limit 800), `Api.elm` 217, `Copy.elm` 150, `WorkflowEditor.elm` 97; 31 Klar modules imported |
| Browser | `scripts/browser.test.mjs`, 192 lines, 4 long cases | sign-in/validation/drafts/390 px portal; lost acknowledgement + offline refresh; workflow builder; role change removes content |
| elm-test | none | `elm.json` has no test dependencies; `package.json` has no `test:elm` or `test:browser` |
| Seed, per organisation (two organisations) | 30 customers, 12 suppliers, 250 products, 3 warehouses, 100 draft orders, 1 000 movements, 120 tasks, 150 documents, 8 workflow drafts | names are "Regional customer 07", "Workplace kit 113"; all dates fixed in Oct/Nov 2026 |
| Screens | sign-in (persona picker, no password); dashboard and "reports" (record counts per kind); ONE generic list (title, status); ONE generic record page (facts, sections, server-described action forms); the workflow builder inside that page | fragment routes `#/{org}/{kind}/{record}` |
| Catalogue | 88 `action(...)` entries in `server/catalog.go` | role and state guards per action; all texts English |
| Documents | `SPEC.md` 1 135 lines (product and evaluation contract), `COVERAGE.md`, `FINDINGS.md`, `ACCOUNTING.json`, `README.md`, `AGENTS.md` | |

What is strong and is kept as it is: the command engine (`Store.execute`: one transaction holds
the membership recheck, the revision check, the business effect, version snapshot, audit row and the
stored outcome keyed by command id), the 88 named business actions, the stock ledger with
reservations and holds, exact-revision approvals, lost acknowledgement reconciliation
(`GET P/commands/{id}`), server drafts, scoped customer and supplier projections, staged file
upload, transfers that are available nowhere while in transit, the return flow (request, authorize,
receive, inspect, credit), the Go tests for journeys J01 and J02 of the SPEC.

Honest gap list against COMMON section 2:

1. The client is a generic record browser. A person types money as minor units ("200000"), dates as
   `YYYY-MM-DD` text, instants as RFC 3339 text and picks products from the first 100 options. No
   `ServerList`, `Form`, `DataGrid`, `Chart`, `CommandPalette`, `ShortcutHelp`, saved views, bulk
   bar, dark-mode switch, print, audit screen, Not found or No access page.
2. Lists search with `instr(lower(title))`, sort on four keys, have no typed columns and no filters
   besides status.
3. The seed is a learning fixture (about 2 000 rows per organisation), not a company with a history.
4. Product gaps a distributor would stop at: a purchase and a supplier invoice hold ONE product
   (`commands.go` line 599, `execution.go` line 225); an order exists only through an accepted
   quotation; there is no credit check, no VAT, no pick list, no receiving by line; returns,
   credits and customer invoices have actions but no screen.
5. Sign-in has no password; roles are checked per action but there is no permission list the client
   can read; the server speaks English only; `time.Now()` is called everywhere; one open SQLite
   connection; no health route, ticker, `--seed-size`, embedded files; 20 business predicates use
   `json_extract` over a whole kind.
6. 21 Go tests, 4 browser cases, 0 elm-test cases; four Go files and `Main.elm` over the size limits.

What the unattended job is doing: nothing in `apps/harbor` (no uncommitted change at 02:00).
`apps/testkit/` does not exist yet. `Settings.encodePreferences`, `Rule.valuesOf` and
`Date.posixFromIso` are in this tree now (section 8).

`SPEC.md`: kept as the long-term product and evaluation contract (sections 1-27 stay). H7 adds a
section "0 Build status" at the top (screen list with states, role table, pointer to this plan) as
COMMON 3.4 asks. Changed: the fixed fixture clock (26 Oct 2026) becomes dates relative to `today`;
persona-only sign-in becomes email and password with the demo-user list filling the form; the
generic record page becomes a fallback for the long-tail kinds. Dropped from this build (the text
stays, `COVERAGE.md` marks them "out of scope for the December build"): the stress profile
(1 000 000 orders), sections 23-25 (builder, human and operator trials), live AI providers, the
assistant chat, dedicated screens for processes and knowledge (the workflow builder stays where it
is today, on the generic page), fault ids F06, F19, F22-F24 as browser evidence.

Two things the owner must be told (H3 writes both into the README status paragraph and the lane
report's DEVIATIONS): the old learning database `data/harbor.sqlite` is left untouched and no longer
used (the new default is `data/harbor-v2.sqlite`); SPEC sections 23-25 are not part of this build.

## 1. Product

Harbor is the order-to-cash and supply workspace of a business-to-business distributor: request and
quotation, order entry, credit control, stock allocation, purchasing, receiving, picking and
delivery, installation scheduling, invoicing, three-way match, returns and credit notes, with
approvals and a full history. The seed holds **Harbor Supply AS** (Oslo; workplace equipment: desks,
chairs, docks, screens, meeting-room and storage products; 8 warehouses; NOK base currency, some
customers and suppliers in EUR; VAT-registered) and a second, small organisation **Cove Equipment
AS** that exists to prove isolation.

Measured against: Odoo (Sales, Inventory, Purchase), ERPNext, Microsoft Dynamics 365 Business
Central, NetSuite, Cin7 Core / Unleashed, and in Norway Visma.net Logistics and Tripletex Logistikk.
What those do well and Harbor must also do:

1. Order entry in a line grid: price from the customer's price list, discount, VAT, margin and
   availability per line while typing; a repeat order keyed in under a minute.
2. Availability that does not over-promise: stock and incoming supply are counted once across the
   lines of a document and across other open orders (section 5 A).
3. A document chain that can be followed from any document: request, quotation, order, purchase,
   receipt, shipment, invoice, return, credit note.
4. Stock that always reconciles: on hand is the sum of a ledger; reserved, held, available and
   incoming per product and warehouse; batches can be quarantined.
5. Shortage to replenishment: reorder points, a suggestion list, one purchase per supplier with
   many lines, supplier offers compared on landed cost and date.
6. Approvals by rule (amount, discount, margin) with separation of duties, and a credit limit that
   actually stops an order.
7. Warehouse line work: receive by purchase line and pick by pick line, with keyboard and scanner.
8. Three-way match of purchase, receipt and supplier invoice per line, with tolerances.
9. Reports whose numbers open the documents behind them, and agree with them.

Five-minute demo (full seed, `--demo --simulate`; the flagship chain is pinned so the ticker never
touches it, section 6). With `--demo` the user menu has "Switch demo user", so no password is typed
after the first sign-in. Steps name the slice that makes them possible; the README tour (H36) keeps
only the steps whose slice is built.

1. Sign in as Morgan (sales). The dashboard shows order intake against shipments for 26 weeks, on
   time in full this month, orders at risk (definition in screen 2), "quotations waiting for me".
   (H22)
2. Ctrl+K, type "beacon", Enter: Beacon Offices. Open request "Twelve locations", press "Prepare
   quotation". In the line grid type quantity 10 on twelve site lines (fill down with Ctrl+D),
   discount 5. Totals read net NOK 228 000,00, VAT 25 % 57 000,00, to pay 285 000,00, margin 30,0 %.
   Availability reads "8 lines in stock, 4 lines short (40 units), earliest" and a date. (H13, H24)
3. "Request review": the approval panel lists one step (Commercial review, Noor). Switch to Noor,
   approve on the quotation (or in My work with `a`, H26). Switch to Morgan, Send. Switch to Riley
   (customer portal, phone width): the offer shows the exact revision with VAT; Accept. One order
   exists; 80 units are reserved, 40 are short. (H14, H15)
4. Switch to Lin (procurement), Replenishment: Dock Pro kit is short 40 for that order. Select it
   and two more suggestions of the same supplier, "Create purchases": ONE purchase with three lines.
   It needs Taylor's approval and, being over NOK 250 000, Priya's too; both approve, Lin places
   it. (H17; with H30 Lin first compares three supplier offers in a request for offers and awards
   one.)
5. Switch to Sam (warehouse), Receiving: the purchase's lines; type or scan the EAN, receive 40 of
   Dock Pro with 5 damaged and a photo: a quarantined batch appears, the stock ledger shows both
   movements, the order's shortage is now 5. (H18)
6. Sam opens the delivery board for Oslo, opens a delivery, picks by pick line (batch chosen first
   in, first out), confirms, dispatches. The delivery note prints with batch numbers. (H19)
7. Switch to Priya (finance), Invoice matching: a supplier invoice with a 3,1 % price variance on
   one of six lines sits in the queue with ordered, received and invoiced per line; she disputes
   it. The Receivables report shows what is overdue per customer and opens the invoices. (H20, H23)
8. Switch to Ellis (auditor), Audit log, filter on the order: every step above, who and when, with
   before and after values. Settings: Norwegian, dark, compact: everything follows. (H25, H7)
9. With the extension slices: Alex schedules an unscheduled installation from the backlog; 08:00
   is refused ("Site access is 09:00-16:00"), 09:00 is saved (H29). Morgan keys a repeat order for
   a customer over its credit limit; it goes on credit hold until Priya releases it (H27). Jamie
   receives a return, restocks 8 and scraps 2, and Priya issues the credit note (H31).

## 2. Roles and permissions

Twelve role codes (kept from today's server) in five groups. Demo passwords follow COMMON 1.5:
`harbor-<role>-1` (Ingrid: `harbor-warehouse-2`). Emails are `<first name>@harborsupply.example`
(Riley `riley@beaconoffices.example`, Casey `casey@suppliernorth.example`). Cove Equipment's people
are `<first name>@cove.example`; only its administrator (`dana@cove.example`, `harbor-admin-2`) is a
demo user. The organisation `Select` on the sign-in page is preselected to Harbor Supply.

| Demo user | Role code | Scope | Typical work |
|---|---|---|---|
| Morgan | `sales` | all customers | requests, quotations, orders |
| Noor | `commercial` | approval limit NOK 750 000 | commercial approvals, customers, price changes |
| Lin | `procurement` | | replenishment, purchases, suppliers, requests for offers |
| Sam | `warehouse` | warehouses Oslo, Drammen | receiving, picking, counts, transfers |
| Ingrid | `warehouse` | warehouse Bergen | same, other warehouse (proves the scope rule) |
| Alex | `planner` | | schedule, projects, shipment planning, stock allocation |
| Jamie | `quality` | | holds, returns, incidents, count approval |
| Priya | `finance` | no approval limit | invoices, matching, credits, credit holds, purchase approval |
| Taylor | `manager` | approval limit NOK 5 000 000 | second approvals, reassignment, policies (read) |
| Ellis | `auditor` | read-only | audit log, reports, every internal list |
| Drew | `admin` | | people, roles, policies, integrations |
| Riley | `customer` | customer Beacon Offices | portal: offers, orders, deliveries, returns, invoices |
| Casey | `supplier` | supplier Supplier North | portal: requests for offers, purchases |
| Kai | `sales`, deactivated | | cannot sign in (C8, edge case) |

`approval_limit`: NULL means no limit, 0 means "may not approve", any other value is NOK minor
units. A thirteenth role code `system` exists for the ticker only (section 6): empty password hash,
not in this table, not in the members list, the permission matrix or the demo users.

Named permissions. One per action, `<kind>.<action>`, generated from `catalog.go` (88 today, about
130 at the end). Sixteen are written by hand, in `permissions.go`:

| Permission | Roles that hold it |
|---|---|
| `sales.read` (customers, requests, quotations, orders) | sales, commercial, procurement, warehouse, planner, quality, finance, manager, auditor; customer (own records, sent or later) |
| `supply.read` (suppliers, purchases, requests for offers; the prices on a purchase belong to it) | procurement, warehouse, planner, quality, finance, manager, auditor; supplier (own records) |
| `replenishment.read` (stock against demand, every supplier's offer) | procurement, warehouse, planner, quality, finance, manager, auditor; never a supplier |
| `stock.read` (levels, batches, ledger, counts) | sales, commercial, procurement, warehouse, planner, quality, finance, manager, auditor |
| `delivery.read` (shipments, schedule, work items) | sales, commercial, procurement, warehouse, planner, quality, finance, manager, auditor; customer (own) |
| `finance.read` (invoices, credits, payments, matching) | sales, commercial, finance, manager, auditor; customer (own customer invoices) |
| `quality.read` (returns, incidents) | sales, warehouse, planner, quality, finance, manager, auditor; customer (own returns) |
| `margin.read` (the cost of a product, the value of stock, margin, supplier on sales documents) | sales, commercial, procurement, finance, manager, auditor |
| `reports.read` | every internal role except admin |
| `audit.read` (audit log, policies read-only) | manager, auditor, admin |
| `admin.people` | admin |
| `admin.policies` (edit policies and matching settings) | admin |
| `admin.integrations` | admin |
| `export.csv` | every internal role |
| `workflow.edit` | admin, manager |
| `comments.write` | every internal role except auditor and admin; customer |

What that gives each role (the action rows come from the catalogue's `Roles`):

| May | sales | commercial | procurement | warehouse | planner | quality | finance | manager | auditor | admin | customer | supplier |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| See customers, quotations, orders | yes | yes | yes | orders only, no prices | yes | yes | yes | yes | yes | no | own, sent or later | no |
| See cost and margin | yes | yes | yes | no | no | no | yes | yes | yes | no | no | no |
| Edit quotations, enter and amend orders | yes | no | no | no | change proposal | no | no | no | no | no | accept, ask for a change, request return | no |
| Approve quotation, price change | no | yes, to limit | no | no | planning step | no | no | yes | no | no | no | no |
| Release a credit hold, issue credit notes | no | no | no | no | no | no | yes | release only | no | no | no | no |
| Purchases: create, place, award offers | no | no | yes | no | no | no | no | no | no | no | no | offer, acknowledge, delay |
| Approve purchase | no | no | no | no | no | no | over NOK 250 000 | yes | no | no | no | no |
| Stock: receive, pick, transfer, count | no | no | no | own warehouses | no | adjust | no | no | no | no | no | no |
| Move or release a reservation (`stock.allocate`) | no | no | no | no | yes | no | no | yes | no | no | no | no |
| Hold, release, inspect returns, approve count variance | no | no | no | no | no | yes | no | yes (count) | no | no | no | no |
| Schedule and reassign work | no | no | no | no | yes | no | no | yes | no | no | no | no |
| Invoices: issue, match, settle | no | no | no | no | no | no | yes | no | no | no | own invoices, read | no |
| Reports | sales | sales | supply | stock, delivery | delivery | quality | all | all | all | no | no | no |
| Audit log | no | no | no | no | no | no | no | yes | yes | yes | no | no |
| People, policies, integrations | no | no | no | no | no | no | no | policies read | policies read | yes | no | no |

Server enforcement (existing, extended). Every route is registered through `s.read(permission, h)`
or `s.write(permission, h)` in `routes.go`. The command route `POST P/{kind}/{id}/commands` (and
`POST P/{kind}`) is registered as `s.write("command", h)`: for that name the wrapper reads the kind
and the action from the request, looks the entry up in the catalogue and requires
`<kind>.<action>`, before the handler runs. `TestEveryWriteNeedsItsPermission` therefore walks the
catalogue (every kind and action: a role that is not in the action's `Roles` gets 403 and no audit
row and no stored outcome) plus the write routes that are not commands. `Store.execute` rechecks the
membership inside the write transaction and then the action's roles and states.

Per-record rules, each with a Go test: (1) organisation: every query carries `org=?`; (2) customer
and supplier scope through `scopeSQL` / `canRead`, answering 404 for a record outside the scope;
(3) warehouse scope: a `warehouse` member with a non-empty `warehouses` list may post stock,
receipt, pick, transfer and count commands only for those warehouses (403 `forbidden`, the message
names the warehouse), and stock lists are filtered to them (built in H16); (4) separation of duties:
the preparer of a quotation, purchase, credit, count or price change cannot be a seat in its
approval; (5) approval limit: a seat whose `approval_limit` is not NULL and is below the document
total in NOK is not eligible; (6) `admin` grants no business approval. `projected` keeps removing
cost, margin, supplier and internal notes and internal comments for external roles and `warehouse`.

A forbidden user sees: no navigation entry for a screen without its read permission; a disabled
button with a tooltip naming the permission for an action they can see but not take
(`Button.ariaDisabled`, `Tooltip`); `StatusPage.forbidden` inside the shell on a typed address, with
the permission name and a link home; a record outside the scope shows Not found (the server does not
confirm that it exists).

## 3. Domain model

Differs from COMMON: Harbor keeps its document store. Business documents are rows of `records`
with a JSON `data` column, a `revision` (not `version`) and a snapshot per revision. This plan adds
(a) typed projection columns on `records` for lists, written in ONE function `project(r)` called by
`insertRecord` and `saveRecord`, and (b) typed side tables for volume and reporting, rebuilt for the
touched keys at the end of every command.

Database files. The old learning database is not migrated: the default `--db` becomes
`data/harbor-v2.sqlite`. Start-up rule: an empty file (no tables) is migrated; a file whose
`sqlite_master` has a table `records` and no table `meta` is the learning database, and the server
stops with a message that names `data/harbor-v2.sqlite` (it never resets or deletes anything); any
other file is migrated forward. The migration table keeps its name
`migrations(version, name, applied_at)`. A later slice that needs a table adds a migration at the
end of the list (COMMON 1.3).

Tables (SQLite; `org` is on every table and first in every index). "Slice" says which slice creates
the table.

| Table | Columns that matter | Indexes | Slice |
|---|---|---|---|
| `meta` | `key` PK, `value` (fixture name, seed size, seed date) | | H3 |
| `organizations` | `id` PK, `name`, `org_number`, `base_currency`, `zone` (IANA) | | exists; H3 |
| `memberships` | `org`, `actor`, `name`, `email`, `title`, `role`, `scope` (customer or supplier record id), `warehouses` (comma list, empty = all), `approval_limit` (NOK minor units; NULL = no limit, 0 = may not approve), `password_hash` (`pbkdf2$...`, empty = cannot sign in), `active`; PK `(org, actor)` | unique `(org, email)` | H3 |
| `sessions` | `token` (SHA-256) PK, `org`, `actor`, `expires` | | H3 |
| `preferences` | `org`, `actor`, `json` (COMMON 1.14); PK `(org, actor)` | | H3 |
| `views` | `org`, `actor`, `list`, `json` (`SavedViews.encode`); PK `(org, actor, list)`; `actor = ''` holds the shared views | | H24 |
| `counters` | `org`, `kind`, `next`; `nextNumber(tx, org, kind)` gives `ORD-104233` | | H4 |
| `records` | existing: `id` PK, `org`, `kind`, `title`, `status`, `revision`, `customer`, `supplier`, `parent`, `created_by`, `updated`, `data`; new: `number`, `date` (the kind's main date), `amount` (net, minor units of `currency`), `amount_nok` (the same in NOK at the month's rate), `currency`, `owner`, `warehouse`, `product`, `category` (category path, products only), `flags` (state tokens, see below), `search` (lower-case number, title, party name, SKU), `created` | `(org,kind,date,id)`, `(org,kind,status,date,id)`, `(org,kind,number)`, `(org,parent)`, partial on non-empty value: `(org,kind,customer,date)`, `(org,kind,supplier,date)`, `(org,kind,owner,status)`, `(org,kind,product)`, `(org,kind,warehouse,status)`, `(org,kind,category)` | H4 |
| `versions` | `record`, `revision`, `snapshot`; written for live changes only (the seed writes none); read by the revisions routes (section 6) | PK | exists |
| `commands` | `org`, `actor`, `id`, `hash`, `outcome`, `at`; PK `(org, actor, id)`; rows older than 24 h removed at start and by the ticker | | exists |
| `audit` | existing + `actor_name`, `kind`, `number`, `detail` (JSON `{"changes":[{"field","from","to"}]}`), `origin` (`human`, `system`, `import`) | `(org,id)`, `(org,record,id)`, `(org,actor,id)`; kind and action filters run inside the `(org,id)` range | H4 |
| `order_lines` | `org`, `order_id`, `line`, `position`, `product`, `site`, `quantity`, `reserved`, `delivered`, `price`, `discount_bp`, `net`, `vat_bp`, `cost`, `due`, `status`; PK `(order_id, line)`; rebuilt for one order by `project` | `(org,product,due)`, `(org,due)` | H4 |
| `purchase_lines` | `org`, `purchase_id`, `line`, `product`, `quantity`, `received`, `invoiced`, `cost`, `due`; PK `(purchase_id, line)`; rebuilt for one purchase by `project` (a purchase without `lines` in its data projects as one line from its `product`, `quantity`, `received`, `cost`) | `(org,product,due)` | H4 |
| `movements` | `id` INTEGER PK, `org`, `batch`, `product`, `warehouse`, `record` (source document), `kind` (`opening`, `receipt`, `shipment`, `transfer-out`, `transfer-in`, `adjustment`, `count`, `return`, `split`), `quantity` (signed), `unit_cost`, `reason`, `actor`, `at` | `(org,batch,id)`, `(org,product,warehouse,id)`, `(org,at,id)`, `(org,kind,id)` | H4 |
| `reservations` | existing: `id`, `org`, `batch`, `order_id`, `quantity`; unique `(batch, order_id)`; new column `line` | `(org,order_id)` | exists; H4 |
| `stock_levels` | `org`, `product`, `warehouse`, `on_hand`, `held`, `reserved`, `incoming`, `value` (minor units, moving average); PK; rebuilt by `recomputeLevels(tx, org, product, warehouse)` | `(org,warehouse)` | H4 |
| `reorder` | `org`, `product`, `warehouse`, `point`, `quantity`, `supplier`; PK. A pair without a row is never suggested | | H4 |
| `categories` | `id`, `org`, `parent`, `name_en`, `name_nb`, `path`, `position`; three levels, about 90 rows | `(org,parent)` | H4 |
| `prices` | `org`, `list` (price-list record id), `product`, `price`, `currency`, `valid_from`; PK `(org,list,product,valid_from)` | | H4 |
| `rates` | `org`, `currency`, `month` (`YYYY-MM`), `rate_ppm` (NOK per unit x 1 000 000); frozen, illustrative | PK | H4 |
| `lanes` | `org`, `from_warehouse`, `to_warehouse`, `transit_days` | PK | H4 |
| `resources` | `id`, `org`, `name`, `kind` (`team`, `van`), `warehouse`, `hours` (JSON: weekday, from, to minutes) | | H4 |
| `booking_slots` | `org`, `booking` (record id) PK, `work_item`, `resource`, `start_ms`, `end_ms`, `active`; written by `project` for kind `bookings` | `(org,resource,start_ms)` | H4 |
| `comments` | `id` INTEGER PK, `org`, `record`, `visibility` (`internal`, `shared`), `parent`, `author`, `author_name`, `body`, `at` | `(org,record,id)` | H26 |
| `price_versions` | `id`, `org`, `list`, `valid_from`, `status` (`draft`, `in review`, `approved`, `published`), `created_by`; draft prices live in `prices` with a `version` column | | H37 |
| `drafts`, `files` | as today | | exists |

Projection per kind (`project`), also the columns of the list screens:

| Kind | `number` | `date` | `amount` | `owner` | `warehouse` / `product` | `flags` state tokens |
|---|---|---|---|---|---|---|
| customers | `C-10412` | created | credit limit | account manager | default warehouse | `segment:public`, `hold`, `vat:exempt` |
| products | the SKU | created | standard price | preferred supplier | - / itself; `category` = path | `discontinued` |
| suppliers | `S-2041` | created | | buyer | | `currency:EUR` |
| price-lists | `PL-01` | valid from | | | | `default` |
| requests | `REQ-` | wanted date | estimate | sales owner | product | `portal`, `pinned` |
| quotations | `QUO-` | valid until | net total | preparer | | `needs:commercial`, `needs:manager`, `pinned` |
| orders | `ORD-` | earliest promised date | net total | sales owner | ship-from warehouse | `fin:invoiced`, `exc:shortage`, `exc:delay`, `exc:hold`, `exc:credit`, `exc:failed`, `rush`, `pinned` |
| purchases | `PO-` | expected date | cost total incl. shipping | requester | destination / product when one line | `overlimit`, `pinned` |
| rfqs, offers | `RFQ-`, `OFF-` | answer by / valid until | offer total | buyer | product | `awarded` |
| stock (batches) | `LOT-` | received date | value | | warehouse / product | `damaged` |
| transfers | `TRF-` | expected arrival | | | destination / product | |
| shipments | `SHP-` (and `data.delivery` = `DEL-` group, section 5 F) | planned delivery date | | | warehouse / product | `failed`, `short` |
| invoices | `INV-` or supplier reference | due date | net total | | | `dir:customer` or `dir:supplier`, `var:price`, `var:quantity`, `var:charge`, `dup` |
| credits | `CN-` | issued | net total | | | |
| returns, incidents, work-items, projects, counts, bookings, documents | `RMA-`, `INC-`, `TASK-`, `PRJ-`, `CNT-`, `BKG-`, `DOC-` | due / start | | owner or resource | warehouse | `blocked` |

`flags` is stored with a leading and a trailing space (` exc:shortage rush `) and holds state only.
Time-dependent facts are never stored; lists, tiles and reports compute them in SQL from `date`,
`status` and the request's `today`:

- `late` = `date < :today AND status IN (<the kind's open states>)` (orders, purchases, shipments)
- `overdue` = the same for invoices (`issued`, `matched`, `partially settled`, `disputed`), work
  items and returns
- `expiring` = `date BETWEEN :today AND :today + 7` for quotations in `approved` or `sent`

`TestTimeFlagsFollowTheClock` moves the clock two days forward and sees the overdue count of the
invoice list and of the dashboard tile grow, with no write in between.

Anchor records the new seed must keep (the 21 existing Go tests and the 4 browser cases use them;
H5 reads `server_test.go` and `scripts/browser.test.mjs` first and adds any id this list missed):

| Anchor | Must hold |
|---|---|
| `harbor-customer-beacon` "Beacon Offices" | sites `site-01` .. `site-12`, each `quantity` 10, access "Weekdays 09:00-16:00", `site-12` without a contact; credit limit NOK 2 000 000; price list standard |
| `harbor-product-dock` "Dock Pro kit" | standard price 200 000 (minor units), cost 133 000 (so 5 % discount gives margin 30,0 %), VAT 25 % |
| `harbor-batch-000` in `harbor-warehouse-0` | 80 units of `harbor-product-dock` available, no other stock of it anywhere, no open purchase of it |
| `harbor-request-beacon` | status `received`, 120 units, price 200 000, discount 500 bp, twelve sites; wanted date `workday(today, +13)`; flag `pinned` |
| `harbor-supplier-north`, `harbor-supplier-west`, `harbor-warehouse-0`, `harbor-warehouse-1`, `harbor-product-002` | exist with the fields the tests read |
| `harbor-order-000`, `harbor-order-001`, `harbor-work-000`, `harbor-work-004` | exist in the states the tests start from |
| resources `installation-a`, `installation-b`; membership `harbor-membership-alex` and the other demo actors by their short names (`morgan`, `noor`, ...) | exist |
| J01 arithmetic | the flagship quotation total is 22 800 000 minor units net |

Invariants (each is a Go test and a line of `checkInvariants(db) []string`, which the seed test and
the ticker test both call):

- L1 `stock_levels.on_hand` = sum of `movements.quantity` per product and warehouse; `held` = the
  same sum over batches whose status is `quarantined` or `pending inspection`; `reserved` = sum of
  `reservations`; `incoming` = open `purchase_lines` quantity not yet received plus the quantity of
  transfers `in transit` to the warehouse. A transfer in transit is on hand in no warehouse.
- L2 no batch has a negative balance; reserved on a batch never exceeds its balance; a quarantined
  batch has no reservation that a shipment can consume.
- L3 for every order line `0 <= delivered <= quantity` and `reserved <= quantity - delivered`;
  `orders.amount` = sum of `order_lines.net`;
  `net = round_half_away(quantity * price * (10000 - discount_bp) / 10000)`.
- L4 an accepted quotation revision is never changed again; an order names its quotation revision
  (an order keyed in directly names none).
- L5 a posted movement, payment or credit is never updated or deleted (corrections are new rows).
- L6 no two active bookings of one resource overlap; `end_ms > start_ms`.
- L7 an invoice's settled amount never exceeds its total; credits on an invoice never exceed it; a
  duplicate supplier reference is never `matched` or `settled`.
- L8 every approval decision was made by a seat of its step, never by the preparer.
- L9 for every purchase line `0 <= received` and `invoiced <= received`; `purchases.amount` = sum of
  `quantity * cost` over its lines plus shipping.

State machines (server-enforced through the `States` of each action; the existing ones are kept):
quotation `draft -> in review -> approved -> sent -> accepted`, with `rejected` (back to edit),
`declined` (by the customer, with a reason code), `expired` (valid-until passed, set by the ticker
or at start), `superseded` (new revision). Order: three separate dimensions, never merged in the
UI: fulfilment `draft, confirmed, fulfilling, fulfilled, closed, on hold, cancelled`; financial
`not invoiced, invoiced, partially settled, settled, credited`; exception `none, shortage, supplier
delay, quality hold, credit hold, delivery failed, change pending`. Purchase `draft -> awaiting
approval -> approved -> placed -> acknowledged -> partially received -> received`, with `delayed`,
`cancelled remainder`. Batch `pending inspection -> available -> exhausted`, `quarantined`,
`rejected`. Transfer `in transit -> received`. Shipment `planned -> picking -> packed -> dispatched
-> delivered` (`picking` is new and optional: `pack` stays allowed from `planned`, so the old tests
hold), `delivery failed -> (reschedule) -> dispatched`. Invoice `issued -> matched -> partially
settled -> settled`, `disputed`, `credited`. Return `requested -> authorized -> received ->
inspected -> resolved`. Count (H38) `open -> counted -> approved`, `recount`, `cancelled`.

Money, VAT, numbers, time:

- Integer minor units and a currency code everywhere; NOK and EUR (two decimals). Line net is
  rounded half away from zero, totals sum rounded lines (SPEC 6.4). `amount` on a document is net.
- VAT: a product has `vatBp` (2500 by default; the seed has a few 1500 and 0 products), a customer
  has `vatExempt` with a reason (the EUR export customers). Lines stay net. A document's VAT is
  computed per rate group: `vat(rate) = round_half_away(sum of net of the lines with that rate *
  rate / 10000)`; gross = net + sum of VAT. Quotation, order, customer invoice and credit note show
  net, VAT per rate and gross; printed documents show the seller's organisation number followed by
  "MVA". The README says: illustrative rates, not tax advice.
- A cross-currency comparison converts with the `rates` row of the document's month and shows both
  amounts; documents never reprice. `amount_nok` is what lists sort by, and what reports, the
  dashboard, credit exposure and approval limits use.
- Discount is stored in basis points and shown as a percentage with two decimals. Quantities are
  whole units.
- Dates of delivery are date-only. Moments are UTC RFC 3339 text on the wire and in `data` (a
  stated deviation from the Unix milliseconds most other plans send, section 6), read in
  Elm with `Date.posixFromIso` and written with `Date.posixToIso`; `booking_slots` also keeps
  milliseconds for range queries. The organisation's zone is Europe/Oslo (`time/tzdata` is already
  imported); `GET /api/v1/session` returns its offset changes for the surrounding 18 months so the
  client builds `Time.customZone`.
- Working days: `holidays.go` has the Norwegian public holidays for 2025-2027 (computed from Easter:
  20 Apr 2025, 5 Apr 2026, 28 Mar 2027) and `workday(d, n)`. Promised dates, due dates and bookings
  in the seed fall on working days.
- A site's access window is `{accessDays:[1..5], accessFrom:540, accessTo:960}` (ISO weekdays,
  minutes in the organisation zone). The existing `edit-site` action keeps its `access` text field
  and parses "Weekdays HH:MM-HH:MM" and "HH-HH" (hyphen or en dash) into that structure, 422
  otherwise; an absent window means no restriction.
- No handler calls `time.Now()`: a package variable `clock func() time.Time` is read through
  `o.now()` / `s.now()` and set by tests.

Seed: `seedDemo(store, today, size)` with `rand.NewPCG(20260101, 7)`, one transaction, prepared
statements, written directly in final states (not through `execute`, which would take minutes), then
`recomputeLevels` for all pairs and `checkInvariants` (must return nothing). The old `s.seed()`
stays as a wrapper `seedDemo(s, clock(), smallSeed)` so the old tests call what they call today.
The generator builds each chain by construction: purchase lines, then their receipts (a batch and
a `receipt` movement per receipt), then orders, then picks that consume batches first in, first out
(one `shipment` movement per batch touched), then the invoice. No movement is invented to reach a
number.

| Rows | small | full (Harbor Supply) | How it stays real |
|---|---|---|---|
| products | 120 | 3 000 | 9 categories x 3 levels; names from parts ("Fjord sit-stand desk 160x80, oak"); SKU `DSK-1608-OAK`; valid EAN-13; 6 % discontinued with a substitute; ABC class from 12-month movement value |
| customers (sites inside) | 40 | 1 200 (about 2 600 sites) | Norwegian company and municipality names, valid organisation numbers (mod 11), 60 in EUR and VAT-exempt; top 40 customers carry 55 % of revenue; 3 % over their credit limit |
| suppliers | 12 | 90 | lead time 3-35 days, 25 in EUR, on-time rate 70-99 %, minimum order quantities |
| orders / `order_lines` | 150 / 450 | 10 500 / 36 000 | 24 months before `today` and 4 weeks after; peak Aug-Oct, dip in July and late December; working days 07-17; one order with 250 lines; 4 % keyed in without a quotation |
| quotations, requests | 60, 40 | 2 500, 1 000 | 22 % of quotations rejected, declined or expired, each with a reason code |
| purchases / `purchase_lines` | 45 / 150 | 2 400 / 9 600 | about 4 lines per purchase, sized from reorder quantities; 8 % delayed; 12 % of lines received in two parts |
| batches | 260 | 16 500 | one opening batch per stocked product-warehouse pair (6 000) and one per receipt (10 500) |
| `movements` | 600 at most | 70 000+ (never under 60 000) | opening 6 000; receipts 10 500; shipment picks about 48 000 (34 000 shipped lines x 1,4 batches); transfers out and in 2 400; count adjustments about 4 000 (24 months of monthly counts); returns and damage splits about 700. The largest table |
| shipments | 160 | 13 500 | one or two per order line group (30 % of orders ship in two deliveries); 93 % on time; failed deliveries 1,5 % |
| invoices | 180 | 12 300 (10 000 customer, 2 300 supplier) | terms 14/30/45 days; 4 % of open customer invoices overdue today; payment records for the last 90 days only (older invoices carry settled amount and date) |
| returns, credits, incidents | 10, 6, 12 | 250, 180, 120 | every credit points at an invoice and never exceeds it |
| rfqs, offers | 6, 18 | 300, 900 | three offers per request for offers; one is cheapest but late in 30 % |
| work items, projects, bookings | 60, 12, 40 | 1 800, 350, 1 200 | bookings from 8 weeks back to 4 weeks ahead, 4 teams and 6 vans; 25 installations not yet booked |
| `audit` | 600 | 30 000 | the last 90 days of state changes |
| `prices`, `stock_levels`, `reorder`, documents | 300, 200, 150, 20 | 9 000, 6 000, 5 000, 120 | three price lists (standard, public sector, partner EUR) |
| Cove Equipment (second organisation) | as small | as small | same generator, other seed stream; display numbers overlap on purpose |
| Total | about 4 000 | about 240 000 | |

Budgets: full seed 15 s and database 80 MB on an idle machine (COMMON 2.2). The document store is
heavier per row than a typed table, so the estimate before tuning is 80-95 MB. The lane writes
`TestSeedFullSizeAndTime` and reports row counts; it does not run it (COMMON 3.6). The orchestrator
runs it on an idle machine and, if over, applies these cuts in order and runs again: (1) seeded
batch, shipment and invoice records keep in `data` only what is not in a column; (2) `audit` to
15 000; (3) quotations to 1 500; (4) orders to 9 000 with everything that follows them. Movements
never go under 60 000 (the bar is 50 000).

Open pipeline written in mid-states so every queue has work on any day ("today" lists are filled
for the next working day when `today` is a weekend or holiday): 40 quotations in review, 30 sent,
180 open orders (25 with a shortage, 9 late, 6 on quality hold, 4 on credit hold), 60 purchases
awaiting approval or placed (12 due for receiving today), 35 deliveries per working day planned for
this week, 45 supplier invoices to match (12 with a variance, 3 with an unordered freight line, 2
duplicates), 15 open returns, 25 unscheduled installations. Three flagship-shaped requests stay at
`received` and are pinned with their customers' later documents: Beacon Offices (120 Dock Pro kits,
twelve sites, missing contact at site 12, 80 in stock), Fjordbyen kommune (60 sit-stand desks, six
schools) and Nordlys Eiendom AS (90 task chairs, nine sites). Edge cases of COMMON 1.4, each named
in the README: customer "Ålesund Sjømat & Utstyr AS", customer "O'Neill & Sønner AS", a
120-character product name, a customer with every optional field empty, a zero-amount sample order,
an invoice overdue today, a request titled `=SUM(A1) please quote`, the deactivated user Kai, the
250-line order. Seed text is English; company names and addresses are Norwegian.

## 4. Screens

Fragment routes (differs from COMMON 1.15: kept, SPEC 9.3). Every route below starts with
`#/{org}`; `Route.elm` gives `parse`, `href`, `title` and a round-trip test. One row is one screen.
Rows 1-37 are the core (built by H1-H25), 38-51 the extension (H26-H32), 52-55 the tail (H37-H42).
A screen whose slice has not run is absent from the navigation and its kind stays on the generic
record page.

| # | Route | Name | Purpose | Klar modules | Slice |
|---|---|---|---|---|---|
| 1 | `#/sign-in` | Sign in | email, password, organisation; demo users | `Overlay`, `Settings.scope`, `Card`, `Form.Layout`, `Form.Submission`, `TextInput`, `PasswordInput`, `Select`, `ListItem`, `Alert` | H3, H7 |
| 2 | `/home` | Dashboard | the day for this role | `Stat`, `Chart` (combo, gauge, bar, line, stacked), `Card`, `ListItem`, `Alert.stale`, `Layout.grid` | H22 |
| 3 | `/customers` | Customers | find and segment customers | `ServerList`, `FilterBar`, `PageHeader` | H10 |
| 4 | `/customers/{id}` | Customer | account, sites, credit, documents | `PageHeader`, `Breadcrumbs`, `Tabs`, `DescriptionList`, `Table`, `Stat`, `Progress`, `Chart.sparkline`, `AuditLog`, `Diff` | H10 |
| 5 | `/customers/new`, `/customers/{id}/edit` | Customer form | create and edit with sites | `Form`, `Form.Spec` (`rows`, `masked`), `MaskedInput`, `MoneyInput`, `LeaveGuard`, `ConflictResolver` | H10 |
| 6 | `/quotations` | Quotations | pipeline with saved views | `ServerList`, `SavedViews`, `FilterBar` | H13 |
| 7 | `/quotations/{id}` | Quotation workspace | line grid, totals with VAT, availability, approval, revisions | `DataGrid`, `Select` (server search), `Form`, `Form.Layout`, `Stat`, `Tooltip`, `ApprovalFlow`, `Diff`, `Tabs`, `SplitButton`, `ConfirmDialog` | H13, H14 |
| 8 | `/orders` | Orders | open and historical orders, bulk work | `ServerList`, `SavedViews`, `Table` selection, `BulkBar`, `ConfirmDialog` | H12 (bulk in H19, H20) |
| 9 | `/orders/{id}` | Order workspace | three states, lines with availability, document chain, money | `PageHeader`, `Badge`, `Stepper`, `Table` (`groupBy`, `footerSum`, `virtual`), `StateMachine`, `Timeline`, `Tabs`, `Drawer`, `Stat` | H12 |
| 10 | `/stock` | Stock levels | on hand, held, reserved, available, incoming | `ServerList`, `FilterBar`, `Progress`, `Tooltip` | H16 |
| 11 | `/stock/batches/{id}` | Batch | ledger, reservations, hold | `DescriptionList`, `Table`, `Timeline`, `Form`, `ConfirmDialog` | H16 |
| 12 | `/stock/movements` | Stock ledger | every movement, by scrolling | `ServerList.initScrolling`, `FilterBar`, `DateRangePicker`, `Stat` | H16 |
| 13 | `/replenishment` | Replenishment | shortages and reorder suggestions to purchases | `Table` (client mode, `groupBy`, `footerSum`, selection), `Popover`, `ConfirmDialog` | H17 |
| 14 | `/purchases` | Purchases | list by state, expected date, late | `ServerList`, `FilterBar` | H17 |
| 15 | `/purchases/{id}` | Purchase | lines, approval, placement, receipts, match state | `PageHeader`, `ApprovalFlow`, `Stepper`, `Table`, `Tabs` | H17 |
| 16 | `/receiving` | Receiving desk | expected today; receive by line with scan, damage and evidence | `Splitter`, `ListItem`, `DataGrid`, `TextInput`, `Autocomplete`, `UploadQueue`, `Toast`, `Form` | H18 |
| 17 | `/shipments` | Deliveries | list of shipments | `ServerList`, `FilterBar` | H19 |
| 18 | `/shipments/board` | Delivery board | one warehouse and day, by state | `Kanban`, `ContextMenu`, `Drawer`, `DatePicker`, `Select` | H19 |
| 19 | `/shipments/{id}` | Shipment | pick lines, scan, events, evidence | `Tabs`, `Table`, `DataGrid`, `TextInput`, `Timeline`, `ConfirmDialog`, `Progress` | H19 |
| 20 | `/shipments/pick` | Pick list | all pick lines of a warehouse and day in bin order | `Table` (client, `groupBy`), `DatePicker`, `Select` | H19 |
| 21 | `/invoices` | Invoices | customer and supplier invoices | `ServerList`, `Tabs`, `FilterBar` | H20 |
| 22 | `/invoices/{id}` | Invoice | lines, VAT, settlements, match facts | `DescriptionList`, `Table`, `Timeline`, `MoneyInput`, `Form` | H20 |
| 23 | `/matching` | Invoice matching | three-way match queue | `WorkQueue`, `Compare`, `Table` (`rowTone`, `footerSum`), `Form` | H20 |
| 24 | `/requests` | Requests | intake list | `ServerList`, `FilterBar` | H15 |
| 25 | `/requests/{id}` | Request | original text, facts, prepare quotation | `Markdown`, `DescriptionList`, `Alert` | H15 |
| 26 | `/portal` | Portal home | what waits for this customer (or supplier, H40) | `CardList`, `EmptyState` | H15 |
| 27 | `/portal/offers/{id}` | Portal offer | the exact revision, accept or ask for a change | `Table`, `Diff`, `Form`, `ConfirmDialog`, `Alert` | H15 |
| 28 | `/portal/orders/{id}` | Portal order | tracking per site | `Timeline`, `Table`, `Progress`, `Badge` | H15 |
| 29 | `/reports/sales` | Sales report | revenue, margin, conversion | `DateRangePicker`, `Chart` (`dates`, bar), `Table` footers, `SegmentedControl`, `Table.exportCsv` | H23 |
| 30 | `/reports/delivery` | Delivery report | on time in full, late by reason | `DateRangePicker`, `Chart`, `Table` | H23 |
| 31 | `/reports/receivables` | Receivables report | aged receivables by customer | `Chart` (`stacked`), `Table` (`groupBy`, `footerSum`) | H23 |
| 32 | `/search` | Search | full results behind the palette | `SearchInput`, `ListItem`, `Tabs` | H24 |
| 33 | `/audit` | Audit log | who did what, with the change | `ServerList`, `Drawer`, `Diff`, `AuditLog` | H25 |
| 34 | `/admin/people` | People and roles | members, scopes, limits, the permission matrix | `Table`, `Modal`, `Form`, `Transfer`, `PermissionMatrix`, `Avatar`, `ConfirmDialog` | H25 |
| 35 | `/settings` | Settings | language, mode, density, theme, profile | `Tabs`, `SegmentedControl`, `Radio`, `Select` | H7 |
| 36 | `#/print/{doc}/{id}` | Print documents | quotation, delivery note, pick list (H19); invoice and credit note (H31); purchase order (H30) | `Text`, `DescriptionList`, `Table` | H19 |
| 37 | any unknown or forbidden address | Not found, No access | edges | `StatusPage` | H7 |
| 38 | `/work` | My work | approvals, tasks, exceptions, one by one | `WorkQueue`, `ApprovalFlow`, `DescriptionList`, `SplitButton`, `Shortcut`, `Badge` | H26 |
| 39 | `/orders/new` | Order entry | key in an order without a quotation | `Form`, `DataGrid`, `Select`, `Stat`, `Alert` | H27 |
| 40 | `/products` | Catalogue | category tree and product list | `Splitter`, `Tree`, `ServerList`, `Tag` | H28 |
| 41 | `/products/{id}` | Product | stock per warehouse, prices, demand and supply, substitutes | `Tabs`, `Table`, `Chart.line`, `Tag` | H28 |
| 42 | `/products/new`, `/products/{id}/edit` | Product form | create and edit | `Form`, `TreeSelect`, `MaskedInput` (`ean13`), `TagInput`, `NumberInput` | H28 |
| 43 | `/schedule` | Schedule | teams and vans by day and week, with the backlog | `Splitter`, `TimeGrid`, `Calendar`, `SegmentedControl`, `MultiSelect`, `ListItem`, `Stat`, `DateTimePicker`, `ConfirmDialog` | H29 |
| 44 | `/suppliers` | Suppliers | performance list | `ServerList`, `FilterBar` | H30 |
| 45 | `/suppliers/{id}`, `/suppliers/new`, `/suppliers/{id}/edit` | Supplier | on-time history, lead time, documents; form | `Tabs`, `Chart.line`, `Table`, `Form` | H30 |
| 46 | `/rfqs`, `/rfqs/{id}` | Requests for offers | invite suppliers, compare offers, award | `ServerList`, `Table`, `Compare`, `MultiSelect`, `ConfirmDialog` | H30 |
| 47 | `/returns` | Returns | list by state | `ServerList`, `FilterBar` | H31 |
| 48 | `/returns/{id}`, `/returns/new` | Return | steps, lines with disposition, credit note; new return in three steps | `Stepper`, `Table`, `Form` (`Spec.step`, `Spec.rows`), `Select`, `ConfirmDialog` | H31 |
| 49 | `/incidents`, `/incidents/{id}` | Incidents | a quality problem, its hold and what it affects | `ServerList`, `DescriptionList`, `Table`, `Alert` | H31 |
| 50 | `/admin/policies` | Approval policies | rules that add approval steps | `RuleBuilder`, `Rule`, `Sortable`, `Switch`, `Modal`, `Table` | H32 |
| 51 | `/admin/integrations` | Integrations and matching settings | outbox list with its messages; match tolerances | `ServerList`, `Drawer`, `DescriptionList`, `Form`, `NumberInput`, `MoneyInput` | H32 |
| 52 | `/prices/{list}` | Price list | edit prices in a grid, adjust by rule, approve | `DataGrid`, `Tabs`, `Toolbar`, `Modal`, `Table`, `Alert`, `ApprovalFlow` | H37 |
| 53 | `/stock/counts`, `/stock/counts/{id}` | Cycle counts | blind count sheet, variance approval | `ServerList`, `DataGrid`, `Table` (`groupBy`), `Stat`, `ApprovalFlow` | H38 |
| 54 | `/orders/{id}/recovery` | Recovery plan | a disrupted order: options, approvals, customer | `Compare`, `AiReview`, `ApprovalFlow`, `Alert`, `Stat` | H41 |
| 55 | `/imports/prices` | Price import | upload, map, validate, review, commit | `Form` steps (`Spec.step`), `FileDrop`, `Stepper`, `Table` (`virtual`), `Progress`, `Radio` | H42 |

The kinds that keep the generic record page (`Page/Record.elm`, with typed action dialogs after
H11): attachments, bulk-jobs, credits and payments (linked from the invoice page), connectors,
documents, projects, work-items, workflow definitions and runs (with today's builder), notifications,
and every kind above until its slice has run. They are reached from links on other pages, not from
the navigation, and do not count as screens.

Customer and supplier roles get the same shell with a short navigation: Home, Orders, Deliveries,
Returns, Invoices for a customer; Home, Purchases for a supplier. The portal pages (26-28) are their
own pages, built for 390 px; the lists reuse the internal list pages with `Context.can` hiding
internal columns.

Per screen. States follow COMMON 2.4 on every screen (skeleton, empty with an action, failure with
retry and kept rows, forbidden as in section 2); only what is specific is written here.

1. **Sign in.** One card: organisation `Select` (preselected), email, password; with `--demo` a
   list of the demo users (name, role, what they do) whose press fills the three fields. Wrong
   password: message on the form, email kept. Enter submits once (`PasswordInput.onEnter` only).
2. **Dashboard.** Four tiles and two or three charts per role, from this table. Every tile is a
   link to the list it counts, with that filter in the address, and `TestDashboardTilesMatchLists`
   asserts tile = the list's `total`. Each tile has its own `Remote` and retry; `Alert.stale` once.

   | Role | Tiles (each opens its list) | Charts |
   |---|---|---|
   | sales, commercial | open order value; orders at risk; quotations waiting for me; on time in full, 30 days | order intake and shipped value per week (`Chart.combo` on `Chart.dates`, 26 weeks); on time in full (`gauge` with `thresholds`); late deliveries by reason (`bar`, `onSelect` opens the orders) |
   | warehouse | receipts expected today; picks due today; lines short-picked this week; deliveries failed to rebook | picks confirmed per hour today against the day's planned lines (`bar`); receipts per day, 14 days (`line`) |
   | procurement | products below reorder point; purchases late; awaiting supplier acknowledgement; open shortage value | supplier on-time rate, 12 weeks (`line`); purchase value by supplier, 90 days (`bar`) |
   | finance | supplier invoices to match; receivables overdue (NOK); disputes; orders on credit hold | aged receivables (`stacked` bar by bucket); cash in per week, 12 weeks (`bar`) |
   | planner | unscheduled installations; bookings this week; team utilisation %; failed deliveries to rebook | booked hours per team this week (`bar`); deliveries planned per day, 14 days (`line`) |
   | quality | batches on hold; orders affected by holds; open returns; returns awaiting inspection | returns by reason, 90 days (`bar`); holds opened and released per week (`line`) |
   | manager, auditor | approvals waiting (manager: for me); margin this month against last; on time in full; orders at risk | the sales charts |
   | admin | active members; sign-ins today; outbox messages failed; policies enabled | sign-ins per day, 14 days (`line`) |

   "At risk" = an open order (confirmed, fulfilling or on hold) that has an exception flag, or is
   late, or has a line with `reserved + delivered < quantity` due within 14 days. The at-risk tile's
   list shows why per order (short 40 by 6 Jan, supplier delay). Empty organisation: "No orders
   yet" with "New quotation".
3. **Customers.** Columns: number, name, segment, city, account manager, open orders, balance due,
   last order. The last three are computed for the 25 rows of the page only (correlated subqueries
   over `(org,kind,customer,date)`) and are not sortable. Filters: segment, account manager, on
   hold, has overdue (an `EXISTS` on invoices). CSV export. Empty search offers "Clear filters" and
   "New customer".
4. **Customer.** Header: number as the title, name as subtitle, `Badge` for hold. Tabs: Overview
   (facts, credit limit against exposure as `Progress`, 12-month revenue sparkline), Sites (table
   with access window), Orders, Invoices, History (`AuditLog` with `Diff`). Actions by permission:
   Edit, New quotation, New order (H27), Put on hold. Expert nod: exposure = confirmed orders not
   yet invoiced + unpaid invoices, gross, in NOK, shown against the limit.
5. **Customer form.** `Form.Spec`: name, organisation number (`MaskedInput`
   `norwegianOrganisationNumber`), segment, price list, payment terms, credit limit (`money`), VAT
   exempt with reason, document language, default warehouse, and `Spec.rows` of sites (name,
   address, postal code mask, contact, access days and hours). Server rules land on fields:
   duplicate organisation number, a site without a contact when the customer has open quotations.
   409 opens `ConflictResolver`. `LeaveGuard` on a dirty draft.
6. **Quotations.** Saved views: "Mine, in draft", "Waiting for approval", "Expiring this week",
   "Lost last 90 days" (stored in the model until H24 stores them per user; shared ones locked).
   Columns: number, customer, net total, margin % (only with `margin.read`), valid until, state,
   preparer, lost reason.
7. **Quotation workspace.** Left: header form (customer, valid until, payment terms, note). Centre:
   "Add product" (`Select.serverSearch`, 25 hits, shows SKU, price, available) and the line grid:
   product (read-only), site (`Grid.choice` of the customer's sites), quantity (`Grid.whole`,
   `Grid.range 1 100000`), unit price (`Grid.money`), discount %, wanted date; paste from a
   spreadsheet works. Under the grid, per line: where the price came from ("Public sector list,
   valid from 1 Oct") as a `Tooltip` on the line's info button. Right: totals (net, VAT per rate,
   gross, cost, margin amount and %, by `Money.sum`), availability summary, approval panel.
   Problems: section 5 A (the error summary above the grid). Buttons: Save (`Mod+S`), Request
   review, and after approval Send; `SplitButton` "Save and request review". Tab "Revisions": pick
   two revisions, `Diff.fields`. A sent or accepted revision is read-only with "New revision".
   Reject and decline ask for a reason code. Expert nod: changing a line after approval sets the
   state back to draft and says so before saving; a line under cost + 8 % is listed as a warning
   and is a fact the approval policy can use.
8. **Orders.** Columns: number, customer, promised, net total, fulfilment, financial, exception.
   Quick filters: At risk, Late, Shortage, Credit hold, To invoice. Bulk (selection, or all matching
   through `ServerList.target`): "Release to warehouse" (H19) and "Create invoices" (H20), section
   7. No bulk action exists before H19; the selection column appears with it.
9. **Order workspace.** Header with three badges (never one merged state). A `Stepper`
   (`nonLinear`, `onSelect`) as the document chain: Quotation, Order, Purchases, Deliveries,
   Invoices, each with its count in `withDescription` ("3 purchases"); pressing a step selects the
   tab that lists those documents as links. Lines table in client mode: `groupBy` site, columns
   ordered, reserved, shipped, delivered, availability (in stock / incoming by date / short n), net;
   `footerSum`. Side: `StateMachine` of the fulfilment state with the allowed actions. Tabs: Lines,
   Stock and reservations, Deliveries, Money (net, VAT, gross; quoted margin against current margin
   with the lines whose cost changed and the purchase that changed it), History. Over 100 lines the
   table uses `Table.virtual`. Expert nod: "why is this line late" opens a drawer with the
   reservation, the purchase line and the supplier's promised date.
10. **Stock levels.** One row per product and warehouse (`stock_levels` joined to the product
    record and `reorder`). Available = on hand - held - reserved, drawn as a number and a small
    `Progress` against the reorder point; rows below the point are toned. Filters: warehouse,
    category, below point, has held. CSV export of all matching. A `warehouse` member sees only the
    member's warehouses.
11. **Batch.** Facts, status, the ledger of the batch (running balance), reservations by order, and
    the actions hold, split hold, release, adjust as typed `Form.Spec` dialogs. A hold shows what
    it affects before confirming: n reservations, m planned shipments.
12. **Stock ledger.** 70 000+ rows by scrolling (`ServerList.initScrolling`, blocks of 200).
    Filters: date range, warehouse, product (server search), kind, actor. The sum of the filtered
    quantity is a server number drawn above the table. CSV export.
13. **Replenishment.** Suggestions computed by the server (section 5 B): product, warehouse,
    available, open demand, incoming, reorder point, projected, suggested quantity, preferred
    supplier, cost. Client table, `groupBy` supplier, `footerSum` of cost, selectable. "Create
    purchases" shows in a `ConfirmDialog` how many purchases will be made (one per supplier,
    destination warehouse and currency) with their totals, then creates them in one command.
    Empty: "Nothing is below its reorder point".
14. **Purchases.** Columns: number, supplier, lines, expected, cost total, state, late. Filters:
    state, supplier, warehouse, late.
15. **Purchase.** Lines table (product, ordered, received, invoiced, cost, due; `footerSum`),
    approval panel, a `Stepper` of the purchase's states, tabs Receipts, Invoices, History. "Preview
    order" opens the print route (H30).
16. **Receiving desk.** Left: purchases and incoming transfers expected today and this week for my
    warehouses (late ones first). Right: the chosen purchase's open lines in a `DataGrid` (expected,
    received now, damaged, bin as text; `Grid.whole`, `Grid.range`), a scan field above it
    (`TextInput.onEnter`: an EAN-13 or SKU typed or wedge-scanned adds 1 to "received now" of that
    line; an unknown code or one over the open quantity is reported in an `Alert` and counted), a
    bin `Autocomplete` for the whole receipt, a note and evidence files (`UploadQueue`, required
    when any damaged quantity is over zero). Receiving more than ordered above the tolerance needs a
    manager's reason. After posting, focus returns to the list and the next purchase is selected.
17. **Deliveries.** Columns: number, delivery group, order, customer, site, planned date, state.
    Filters: warehouse, state, late, failed.
18. **Delivery board.** `Kanban`: columns planned, picking, packed, dispatched, delivered for one
    warehouse and day; one card per delivery group (order, site, day) with its line count. "Move
    to" runs the transition on every shipment of the group in one command and the server may refuse
    (held batch, short pick) with the reason on the card; WIP limit on "picking". No drag (Kanban
    has none): the "Move to" panel and a `ContextMenu`.
19. **Shipment.** Tab Pick: pick lines (bin, product, batch chosen by the server first in first
    out, to pick, picked) in a `DataGrid` with `picked` as the one editable column, and the same
    scan field as screen 16. "Confirm pick" with a short quantity asks in a `ConfirmDialog`:
    backorder the rest (the shipment is split and the rest stays planned) or wait (nothing is
    posted). Tabs Events (`Timeline`), Evidence, History. Buttons Print delivery note, Print pick
    list.
20. **Pick list.** All pick lines of the planned and picking shipments of one warehouse and day,
    grouped by bin aisle, with order and delivery group; opens the shipment; prints.
21. **Invoices.** Tabs by direction. Columns: number or reference, party, due, net, open amount,
    state, variance. Filters: state, overdue, has variance.
22. **Invoice.** Lines with VAT split, settlements, credits, and for a supplier invoice the match
    facts. Record settlement is a typed form (`MoneyInput`, never over the open amount).
23. **Invoice matching.** `WorkQueue` of supplier invoices not matched. Detail pane: a header
    `Compare` (purchase, receipts, invoice: supplier, currency, totals, reference) and a client
    `Table` of lines: ordered, received, invoiced before, this invoice, unit price on the purchase,
    unit price on the invoice, variance amount, variance %; `rowTone` on variance lines;
    `footerSum`. Unordered charges (freight) are listed under the lines. Buttons Match, Dispute
    (reason), Accept variance, Void duplicate, each a typed form. After a decision the queue selects
    the next invoice.
24. **Requests.** List with status, customer, wanted date, source (portal or internal).
25. **Request.** The original text (`Markdown`), the facts, and "Prepare quotation", which creates
    the quotation with one line per site and opens the workspace.
26. **Portal home.** `CardList`: offers awaiting you, orders in progress, deliveries this week,
    invoices due. Empty: "Nothing is waiting for you".
27. **Portal offer.** The exact revision the customer was sent: lines, net, VAT, to pay, valid
    until; a `Diff` against the previous revision when there is one. Accept (a `ConfirmDialog`
    naming the total) or "Ask for a change" (a typed text; the quotation returns to draft with the
    comment). Never cost, margin or supplier.
28. **Portal order.** Per site: ordered, delivered, outstanding, promised date, and a `Timeline` of
    the deliveries. Links to delivery notes and invoices.
29. **Sales report.** Revenue and margin by week (`dates` axis), by category and by customer;
    quotation conversion by month and lost value by reason (`bar`; a bar opens the quotations
    behind it). The table under each chart has the same rows and a footer equal to the headline.
30. **Delivery report.** On time in full by week, late by reason, supplier on-time ranking; a bar
    opens the orders behind it.
31. **Receivables report.** Buckets not due, 1-30, 31-60, 61-90, over 90 days as a stacked bar; a
    client table grouped by customer with a `footerSum` per bucket that equals the finance tile;
    a row opens the invoice list filtered by customer and overdue; CSV export.
32. **Search.** `SearchInput`, results grouped by kind (tabs with counts), the page behind the
    palette.
33. **Audit log.** Server list over `audit`: time, person, action, record number, summary. Filters:
    person, kind, action, date range, origin. A row opens a `Drawer` with `Diff` of the change and
    a link to the record. CSV export. External roles never get this route.
34. **People and roles.** Table (name, email, role, scope, limit, state), invite in a `Modal`,
    change role, warehouses through `Transfer`, deactivate with `ConfirmDialog`; the
    `PermissionMatrix` of 12 roles by the permissions, read-only (`locked`: "roles are defined by
    the application").
35. **Settings.** Language, mode, density, theme (`Theme.all`), profile; applied at once and saved.
36. **Print documents.** One frame `Page/Print.elm` (COMMON 1.19). Documents for a counterpart
    print in the counterpart's language (the customer's or supplier's `language`, default nb), not
    the user's. Quotation and invoice show net, VAT per rate, gross, payment terms, due date and
    the seller's organisation number with "MVA".
37. **Not found, No access.** `StatusPage` inside the shell.
38. **My work.** `WorkQueue`: approvals for my seat, tasks I own, exceptions of my role, credit
    holds for finance. The summary text carries type, number, amount and age. Detail pane: the
    facts, the `ApprovalFlow`, buttons. Keys: `j`/`k` move, `a` approve, `r` reject (opens the
    reason dialog), `o` open the record; after a decision `WorkQueue.setSelected` moves on. An item
    another person finished meanwhile shows "Already decided by Noor 10:42" instead of failing.
    "Approve selected" is offered only for items of one kind under my limit.
39. **Order entry.** The same line part as the quotation (`Page/Lines.elm`): customer, site,
    products, quantity, price from the list, discount, date, availability, totals with VAT. Also
    reached by "Copy to new order" on an order (lines copied, prices resolved again). Confirm runs
    the credit rule (section 5 G): over the limit or customer on hold, the order is saved on credit
    hold and says so. On a confirmed order "Amend lines" opens the same grid.
40. **Catalogue.** `Splitter`: category `Tree` with counts on the left, product list on the right
    filtered by the chosen branch; filters: status, supplier, below reorder point. Deep link keeps
    the category.
41. **Product.** Tabs: Overview (facts, tags, substitutes), Stock (per warehouse: on hand, held,
    reserved, available, incoming, reorder point; footer sums), Prices (per list, with history),
    Demand and supply (open order lines and open purchase lines by date; 12-month movement
    `Chart.line`), History.
42. **Product form.** `TreeSelect` for the category, the `ean13` mask, VAT rate, pack size, tags,
    reorder point and quantity per warehouse (`Spec.rows`).
43. **Schedule.** Section 5 D. `Splitter`: left "To schedule" (work items without an active
    booking: order, site, city, estimated hours, earliest date, access window), right the `TimeGrid`
    with resources as columns in day and work-week spans (month span read-only), a mini `Calendar`
    with a dot on days that have bookings, a `MultiSelect` of at most 8 resources, and a `Stat.row`
    of booked hours against working hours per shown resource.
44. **Suppliers.** Columns: number, name, currency, lead days, on-time %, open purchases.
45. **Supplier.** A 12-month on-time `Chart.line`, lead time as a number with its range, price
    history per product, purchases, documents; the form (name, currency, lead days, minimum order,
    contact).
46. **Requests for offers.** Created from a shortage or a suggestion; invite 2-5 suppliers; offers
    table (price, currency, minimum quantity, lead date, validity, landed cost in NOK); `Compare`
    with `onlyDifferences`; "Award" creates the purchase lines. A late offer is marked and cannot be
    awarded without the order-change path.
47. **Returns.** Columns: number, customer, order, requested, state, age.
48. **Return.** `Stepper` (requested, authorized, received, inspected, resolved); lines with a
    disposition per line (restock, scrap, replace, credit); "Create credit note" (typed form, never
    over the invoice, finance approval over NOK 25 000). "New return" is a three-step form: order
    and delivery, lines and reasons, review.
49. **Incidents.** List and page: the problem, the batches it holds, the reservations and
    shipments affected (the hold view of screen 11), actions resolve and release.
50. **Approval policies.** Section 5 C.
51. **Integrations and matching settings.** The outbox as a server list; a row opens a `Drawer`
    with the message (`DescriptionList`; raw JSON was no text for a person). A form for the match tolerances (percent, amount, freight).
52. **Price list.** Section 5 H.
53. **Cycle counts.** Section 5 I.
54. **Recovery plan.** For an order with an exception: the facts, the options side by side in
    `Compare` (wait for the supplier, other supplier, transfer, split delivery; each with date,
    extra cost, margin after), two seeded wrong proposals as `AiReview` that cannot be applied
    (a discontinued substitute, a held batch), then "Propose change", which starts the existing
    order-change approvals and ends with the customer's acceptance in the portal. A banner says
    "Rule-based proposals, no model is called".
55. **Price import.** Five steps: upload (`FileDrop`), map columns and number format, validate (row
    errors in a table), review the plan in a client `Table` with `virtual` (before, after,
    change %; rows can be excluded with a checkbox column of the table's selection), commit.

## 5. Signature features

Core: A, B, C (server and panel), E, F, G (credit part in H27). Extension: D, the editor of C, the
offer comparison of B. Tail: H, I.

**A. Line grid with availability that is counted once, VAT and margin.** Behaviour: screens 7, 9
and 39. Data: `prices` (resolution: the customer's list at the document date, else standard; the
price and the name of the list are copied to the line and never change afterwards), `stock_levels`,
`purchase_lines`, transfers in transit, `order_lines` of other orders, `lanes`.

Server rule `availability(tx, org, document, lines, today)`, time-phased and cumulative:

1. For each (product, warehouse) in the document build the supply: `free now` = on hand - held -
   reserved (reservations of this document's own order are shown as `reserved` and are not asked
   for again); then supply events = open purchase lines (quantity - received) by expected date and
   transfers in transit by arrival date.
2. Other demand = open order lines of other orders, their unreserved remainder (quantity -
   delivered - reserved), by due date. Demand due on or before a date consumes supply before this
   document does, stock first, then events in date order. (An earlier promise wins.)
3. Sort the document's lines by (product, warehouse, wanted date, position) and keep a running
   remainder per (product, warehouse). Each line takes `inStock = min(quantity, free now left)`,
   then `incoming` from the events dated on or before its wanted date that still have quantity
   left, in date order; what is left is `short`.
4. For a line with `short > 0`: `earliest` = the first date at which later events cover it, else
   `workday(today, preferred supplier's lead days)`; `transfer` = another warehouse whose free
   stock covers the short quantity with `today + transit_days <= wanted date`, as advice.

Answer per line: `{inStock, incoming:[{quantity, date, purchase}], transfer, short, earliest}`; the
document summary is the sum ("8 lines in stock, 4 lines short (40 units), earliest 12 Jan"). The
flagship: twelve lines of 10 against 80 free gives lines 1-8 in stock and lines 9-12 short 10 each.
One grouped query per table for the whole document, not one per line. Budget: 250 lines in 150 ms.

`POST P/quotations/{id}/commands` action `set-lines` takes the whole line list as JSON in one
field, validates all lines and reports `lines.<n>.<field>` problems at once: an unknown or
discontinued product, a site that is not the customer's, a wanted date in the past, a net unit
price under cost (refused; a price under cost + 8 % is accepted and sets the fact `underFloor`).
New rows carry client ids `new-<n>` that the server replaces.

Problems on a grid, the one pattern for every `DataGrid` in Harbor (screens 7, 16, 19, 39, 52, 53):
`DataGrid` marks only its own checks on a cell (`Grid.required`, `Grid.whole`, `Grid.range`; these
cover empty, fractional and out-of-range values such as quantity 0). Everything else (below cost,
discontinued product, a 422 from the server) is drawn by the app as a `FormLayout.errorSummary`
above the grid with one entry per problem ("Line 4, Unit price: below cost 1 330,00"); pressing an
entry focuses the cell with `Klar.focus (Grid.cellId ...)`. Save is refused while `Grid.problems`
or the app's list is non-empty; what was typed is kept. Totals are computed by the app from the
rows with `Grid.changes` applied and drawn as a `Stat` row.

Two people on one grid (H27): on 409 for `set-lines` or `amend-lines` the grid is left untouched,
the app fetches `current` and shows an `Alert` above the grid with two buttons: "Reapply my changes
on the current version" (pure function `Lines.replay : List Change -> List Line -> { lines, both
}`: my changed cells are put onto the fresh rows by row id; a cell both changed keeps theirs and is
listed in the error summary with my value to confirm; a row they removed is listed) and "Discard
mine". A `Drawer` shows their change as `Diff.fields`.

Feasible: DataGrid edits typed cells with paste, fill and undo; rows are added by the app's own
button, which is the documented way (KLAR-CAPABILITIES 2.9).

**B. Shortage to replenishment, purchases with many lines, offers compared.** Behaviour: screens
13-15 and 46. Data: `stock_levels`, `reorder`, `order_lines`, `purchase_lines`, `rfqs`, `offers`.

Suggestion rule, per (product, warehouse) that has a `reorder` row: `projected` = available +
incoming - open unreserved demand due within the preferred supplier's lead days. A row is suggested
only when `projected < point`. Quantity = `max(reorder.quantity, point - projected)`, rounded up to
the supplier's minimum. At most 2 000 rows, most negative `projected - point` first.

A purchase holds lines: `data.lines = [{id, product, quantity, received, invoiced, cost, due}]`.
`create-purchases` groups the selected suggestions by supplier, destination warehouse and currency
into ONE draft per group, all or nothing. The existing single-product `purchase` action on an order
keeps working and makes a one-line purchase; a one-line purchase also keeps the old top-level keys
`product`, `quantity`, `received`, `cost` in `data`, so the J01 and J02 tests read what they read
today. `receive` without a `line` field means the only line (422 on a purchase with several).

Requests for offers (H30): `rfqs.create` from a shortage or a suggestion with 2-5 invited
suppliers; an offer is eligible only if the product is active, quantity >= the supplier's minimum
and its date <= the need date (else it is marked late and needs the order-change path); landed cost
= unit price x quantity + shipping, converted with the month's rate, both amounts shown; `award`
creates or extends the draft purchase of that supplier with the lines. UI: client `Table` with
`groupBy` and footers, `Compare` with `onlyDifferences`. Feasible: client mode, plain records.

**C. Approval policies as rules.** Behaviour: an administrator writes "a quotation needs the
manager when discount is over 15 % or margin under 12 % or total over NOK 500 000" in a
`RuleBuilder`; documents then show their steps and who can decide. Data: kind `policies`
(`target`: quotation, purchase, credit, count, price change; `rule`: the JSON of `Rule.encode` over
`Rule.settled`; `role`; `quorum` any or all; `position`; `enabled`), approval state inside the
document (`steps` with seats and decisions).

Facts. Klar sends every operand as text the way `String.fromFloat` writes it ("15", "500000"). Go
parses number operands with `strconv.ParseFloat` and compares them with these derived values; text
and choice compare case-insensitively. The same table is the `Rule.Field` list in
`Page/Policies.elm` and the constant `policyFacts` in `policies.go`, with a Go test per unit.

| Target | Field id | Rule kind | Value and unit |
|---|---|---|---|
| quotation, price change | `total` | number | net total in NOK major units (converted with the month's rate) |
| quotation | `discount` | number | percent: the highest line discount of the document |
| quotation, price change | `margin` | number | percent of net over the whole document: (net - cost) / net x 100 |
| quotation | `underFloor` | bool | a line is priced under cost + 8 % |
| quotation | `segment` | choice | the customer's segment code |
| quotation | `customerOnHold` | bool | |
| quotation | `lines` | number | number of lines |
| purchase | `total` | number | cost total incl. shipping in NOK major units |
| purchase | `supplier` | choice | supplier id |
| purchase | `late` | bool | a line's due date is after the need date of its order |
| credit | `total` | number | net in NOK major units |
| price change | `decrease` | number | percent: the largest price decrease in the version |

Server rule: at "request review" evaluate the enabled policies of the target in order with
`evalRule(rule, facts, today)` (operators `is`, `isNot`, `lt`, `lte`, `gt`, `gte`, `between`,
`notBetween`, `anyOf`, `noneOf`, `empty`, `notEmpty`, `true`, `false`, `contains`; any other
operator is a 422 when the policy is saved); each match adds a step whose seats are the active
members of the role whose limit allows the total, minus the preparer; a step with no seat is a 422
"nobody can approve this" at submit. `approve` is accepted only from a seat of the current step and
only for the revision it shows. Seeded policies: every quotation: commercial (reproduces today's
behaviour, so the J01 and J02 tests stay green); every purchase: manager; purchase total over
250 000: finance; quotation discount over 15 or margin under 12 or total over 500 000: manager;
credit total over 25 000: manager. UI: `ApprovalFlow` on documents (role pools become seats, quorum
`any`), built in H14; the editor (H32) is a `RuleBuilder` with `Rule.withOperators` limiting each
field to the Go list, `matchCount` from a server count ("would have applied to 212 of 2 500
quotations"), `Sortable` for the order. Feasible: the rule JSON format is documented in
`ai/modules/Klar.Rule.md` ("JSON and servers").

**D. Schedule: place unscheduled work, drag to reschedule, conflict rules.** Behaviour: screen 43.
Data: `bookings` records and `booking_slots`, `resources` with working hours, site access windows,
shipments' planned delivery dates, `holidays.go`. Server rule (actions `book`, `rebook`, `unbook`
on a work item; `start` and `end` are RFC 3339 with offset, written by `Date.posixToIso`): no
overlap with an active booking of the resource; inside the resource's working hours and not on a
public holiday unless the actor is a manager and gives a reason; inside the site's access days and
hours; an installation not before the planned delivery of its goods; at least 30 minutes. The old
booking is kept as `superseded`. Every refusal of `book` and `rebook` is 422 with code
`bookingConflict` and a message naming the other booking or the window (today `book` answers 409
`capacity`: the one assertion `mustError(t, e, "capacity")` in
`TestCapacityDependencyAndExplicitOffsets` changes to `bookingConflict` and its status to 422). UI:
`TimeGrid.change` gives the gesture. A move or resize (`changeEvent` = `Just id`): the app shows the
event `pending`, sends `rebook`, and on refusal drops the draft (the event returns) and shows the
reason in a `Toast`. A create gesture (`changeEvent` = `Nothing`): with a backlog item selected the
app sends `book` for it with that resource and time; with none selected it opens the "Schedule work
item" dialog (work item `Select`, resource, `DateTimePicker`) prefilled with the resource and time.
The keyboard path is "Schedule..." on a backlog item, the same dialog. The clock-change rule belongs
to the dialog only (a TimeGrid gesture yields moments): a local time that does not exist on the
spring change is refused by the form; the ambiguous autumn hour asks which one.
`resourceWorkingHours` shades off-hours; the zone is built with `Time.customZone` from the
session's offsets. Feasible: this is the documented TimeGrid flow; at 30 minute slots and 8
resources a work week draws about 1 900 cells, under the 3 000 guidance.

**E. Three-way match per line.** Behaviour: screen 23. Data: supplier invoices with
`data.lines = [{purchaseLine, quantity, price}]` and `data.charges = [{label, amount}]` (the old
single `quantity` and `price` fields are read as one line of a one-line purchase), `purchase_lines`,
receipts, the settings record `matching` (`pricePercentBp` 200, `amountMinor` 50 000,
`freightMinor` 150 000). Server rule (action `match`): currency must equal the purchase's; per
line, quantity invoiced <= received and not yet invoiced (an invoice may cover part of what was
received; the purchase line stays open for the rest); unit price within the percent tolerance and
the whole invoice within the amount tolerance; charges with no purchase line are accepted up to
the freight tolerance; a reference already used by the supplier is a duplicate and can only be
voided. Inside tolerance: `matched`. Outside: `disputed` with reason codes per line
(`priceVariance`, `quantityOverReceived`, `currencyMismatch`, `duplicateReference`,
`missingReceipt`, `unorderedCharge`); "Accept variance" needs `finance` and, over five times the
tolerance, a manager step. Settlement appends payments up to the open amount. VAT is shown
separately and is not part of the comparison. Feasible: the rules exist in `execution.go` today
except lines, tolerances and reason codes.

**F. Warehouse line work: receive and pick by line, with a scanner.** Behaviour: screens 16, 18,
19, 20. Receiving: action `receive-lines` on a purchase with
`lines = [{line, received, damaged, bin}]`: one usable batch and, when damaged > 0, one quarantined
batch per line, their `receipt` movements, the purchase line's `received`, all in one transaction;
evidence required when any damaged > 0; received over the open quantity by more than 2 % (at least
1 unit) needs a manager's reason; incoming transfers are received from the same desk with the
existing transfer `receive`. Picking: shipments stay one order line each (the existing engine is
not rewritten). "Release to warehouse" on an order creates a shipment for every fully reserved,
not yet planned line through the existing planning rule and gives the shipments of one order, site
and day the same `data.delivery` number (`DEL-`), which is what the board card, the delivery note
and the customer see. `start-pick` moves `planned -> picking` and returns the pick lines: the
reserved batches of the line, oldest received first, with bin. `pack` gains an optional field
`picks = [{batch, quantity}]`; a sum below the shipment quantity is a short pick and needs
`short = backorder` (the shipment's quantity becomes the picked sum, a new planned shipment holds
the rest, the order flag `short` is set) or is refused with `shortPick`. A board move is
`POST P/deliveries/{number}/commands`: the same per-shipment operation for every shipment of the
group in one `execute` transaction, all or nothing, the refusal names the line. Scan: `GET
P/scan?code=` resolves an EAN-13 or SKU to a product id; the client adds 1 to the matching line.
Feasible: `DataGrid` with one editable column, `TextInput.onEnter` (a wedge scanner types and
presses Enter), `Kanban` with "Move to".

**G. Credit control, order entry and amendment.** Behaviour: screens 39 and 9. Server rule at
`confirm` of an order (also when an accepted quotation creates the order): exposure = gross open
amount of the customer's unpaid invoices + gross value of its confirmed, not yet invoiced order
lines, in NOK; when exposure + this order's gross is over the credit limit (0 = no limit), or the
customer is on hold, the order becomes `on hold` with exception `credit hold`, nothing is reserved,
and finance gets a My work item. `orders.release-credit` (finance, manager; reason required)
confirms it and reserves. `orders.create-direct` creates a draft order without a quotation (same
price resolution and line rules as `set-lines`). `orders.amend-lines` on a draft or confirmed order
changes quantity, date, site, adds or cancels a line, refused for any line with a planned or later
shipment; reservations are rebalanced in the same transaction (a decrease releases, an increase
reserves or marks the line short), the credit rule runs again when the total grows. Feasible: the
same `Page/Lines.elm` part as the quotation.

**H. Price list: adjust by rule, review, approve, publish (tail, H37).** Behaviour: screen 52. A
`DataGrid` of one category's prices at a time (tabs by top category, at most 500 rows); Save sends
only `Grid.changes` through `set-prices` into a DRAFT price version with a future `valid_from`.
"Adjust..." is a dialog (scope: this category or the whole list; percent or amount; rounding to
whole kroner, to 5, to 10) that the SERVER applies to the draft version (`adjust`), because a
`DataGrid` has no function that sets cells from outside; the grid then reloads. "Request approval"
runs the price-change policies (seeded: a decrease over 10 % or a price under cost + 8 % needs
commercial); the review is a client `Table` grouped by category with old, new, change %, margin
after and footers. A version whose date has come is published at start and by the ticker. Existing
quotations keep their snapshot: an `Alert` says so. A price under cost is refused on save and shown
in the error summary (pattern of A).

**I. Blind cycle count with variance approval (tail, H38).** Behaviour: screen 53. Data: kind
`counts` (`warehouse`, scope, `lines`: batch, bin, expected at snapshot, counted). Server rule:
creating a count freezes `expected`; `enter` stores counted values: each save of the sheet is a NEW
command id carrying only the changed lines (`Grid.changes`: batch, counted) and the count's
revision; an id is reused only to retry an unanswered request with the identical body; `submit`
computes variance = counted - (expected + movements posted on the batch since the snapshot); lines
with |variance| >= 5 units or value >= NOK 2 000 need approval by `quality` or `manager` (not the
counter); `approve` posts one `count` movement per non-zero line and nothing else, in one
transaction; `recount` reopens chosen lines. `projected` hides `expected` from the `warehouse` role
while the count is open. UI: `DataGrid` with one editable column, review `Table` with `groupBy` bin
and footers; 300 lines per count.

## 6. Server

Kept from today (differs from COMMON, as COMMON section 7 allows): prefix `/api/v1`, the scoped
prefix `P` (a mismatch of organisation or actor is 401 `sessionChanged`), the command protocol
(`{id, action, revision, fields}`; `id` is the idempotency key, 8-160 characters, there is no
`Idempotency-Key` header), `revision` as the JSON name, the header `X-Harbor-Request: 1` on writes,
`GET P/commands/{id}`, drafts, and moments as UTC RFC 3339 text in JSON (six of the other plans
send Unix milliseconds in fields ending `At`; Harbor keeps text because every command field,
snapshot and stored outcome already holds it and the old tests assert it; the client reads it in
one place, `Date.posixFromIso`, section 3). Taken from COMMON: route table and permissions (1.6, 1.7), health,
flags (`--host`, `--port` default 8084, `--db`, `--public`, `--demo`, `--seed-size`, `--simulate`,
`--simulate-interval`), error body and camelCase codes (1.11), list contract and builder (1.12),
`say` (1.13), preferences (1.14), headers and embed (1.16), ticker and changes (1.17), CSV (1.18),
print (1.19), store settings of 1.2 (`_txlock=immediate`, 4 connections).

Error codes (H2). Rule: every code becomes lowerCamelCase mechanically (`duplicate_invoice` becomes
`duplicateInvoice`, `stock_unavailable` becomes `stockUnavailable`, and so on for every `fail(...)`
in `server/`). Special cases: `session_required` and `session_expired` become `unauthenticated`;
`key_reused` (409) becomes `idempotencyKeyReused` (422); `csrf` becomes `forbidden`; `storage`
becomes `internal`; `outdated` becomes `conflict` and carries `current`; `scope_changed` and
`session_changed` become `sessionChanged`. The `mustError` strings in the old tests and the code
strings in `Main.elm` (line 483) and `Api.elm` are updated in the same slice; that counts as the
tests "passing under their old names". The one status assertion for a reused key changes from 409
to 422.

Routes. "Idem." = idempotent by command id. The slice column says where the route is built; H2
moves today's routes into the table unchanged.

| Method | Path | Permission | Idem. | Validates / answers | Slice |
|---|---|---|---|---|---|
| GET | `/api/health` | none | - | `{"status":"ok","app":"harbor","schema":n}` | H2 |
| GET | `/api/v1/demo-users` | none, `--demo` only | - | name, email, role, organisation | H3 |
| POST | `/api/v1/session` | none | no | `{email, password, org}`; 401 `badCredentials`; 429 after five failures a minute | H3 |
| POST | `/api/v1/demo-session` | signed in, `--demo` only | no | `{email}` of a demo user of the same organisation: a new session as that user (the "Switch demo user" menu); 404 without `--demo` | H3 |
| GET | `/api/v1/session` | signed in | - | actor, `permissions`, `preferences`, organisations, `zone {name, offsets}` | H3 |
| DELETE | `/api/v1/session` | signed in | yes | ends the session | exists |
| PUT | `P/preferences` | signed in | yes | the nine tokens of COMMON 1.14 | H3 |
| GET | `P/commands/{id}` | signed in | - | stored outcome or 404 `notCommitted` | exists |
| GET, POST | `P/drafts` | the action's permission | yes | as today | exists |
| GET | `P/{kind}` for customers, requests, quotations, orders, products, suppliers, price-lists, purchases, rfqs, offers, shipments, invoices, credits, returns, incidents, transfers, work-items, projects, documents, counts, policies, notifications, outbox, members | the area's read | - | list contract of COMMON 1.12; `items` are typed rows from the projection columns (until H9 this route is today's generic list, registered in H2 unchanged; H9 switches the one decoder in `Api/Records.elm` from `rows` to `items`) | H9 |
| GET | `P/stock-levels`, `P/batches`, `P/movements`, `P/audit` | `stock.read` / `audit.read` | - | typed lists over `stock_levels` joined to the product record, `records` kind stock, `movements`, `audit`; `movements` is the scrolling list: it takes a block as `offset`, `limit` (see "Scrolling list" below) and also answers `sum` | H9 (audit filters H25) |
| GET | `P/lookup/{kind}?q=&ids=` | the kind's read | - | 25 options (id, label, description); `ids` resolves labels | H9 |
| GET | `P/{list}/export.csv` for orders, customers, invoices, stock-levels, movements, audit | list read + `export.csv` | - | COMMON 1.18; audit row `export.csv` | H9 (orders, movements), H10, H16, H20, H25 |
| GET | `P/{kind}/{id}` | read, scope | - | `{record, actions, related, history, view}`; `view` is the typed block of the kind (order: lines with availability, chain counts, reservations, money; quotation: lines, totals with VAT, approval; purchase: lines; batch: ledger; invoice: match facts; customer: exposure) | exists; `view` per slice |
| GET | `P/{kind}/{id}/revisions`, `P/{kind}/{id}/revisions/{n}` | read, scope | - | revision numbers with actor and time; one snapshot (projected for the actor) from `versions` | H14 |
| POST | `P/{kind}` | `command` -> `<kind>.create` | yes | create command | exists |
| POST | `P/{kind}/{id}/commands` | `command` -> `<kind>.<action>` | yes | revision, role, state, fields; 409 `conflict` with `current`, 409 `transition`, 422 with `fields` | exists |
| GET | `P/availability?product=&warehouse=&quantity=&date=&document=` | `sales.read` | - | rule A for one more line of a document (the add-product row) | H12 |
| GET | `P/portal` | role customer or supplier | - | the cards of the portal home, scoped | H15 (supplier H40) |
| GET | `P/replenishment` | `supply.read` | - | suggestions, at most 2 000 | H17 |
| POST | `P/replenishment/commands` | `purchases.create` | yes | action `create-purchases`, `fields.lines` JSON; grouped; all or nothing | H17 |
| GET | `P/receiving?warehouse=&from=&to=` | `stock.read`, warehouse scope | - | purchases with open lines and transfers in transit expected in the range | H18 |
| GET | `P/scan?code=` | `stock.read` | - | product id, SKU, name for an EAN-13 or SKU; 404 `notFound` | H18 |
| GET | `P/shipments/board?warehouse=&date=` | `delivery.read` | - | delivery groups by state with line counts | H19 |
| GET | `P/shipments/pick?warehouse=&date=` | `delivery.read` | - | pick lines in bin order | H19 |
| POST | `P/deliveries/{number}/commands` | `command` -> `shipments.<action>` | yes | the action on every shipment of the group, all or nothing | H19 |
| POST | the existing bulk-job routes (paths as today) | the action's permission | yes | plans `release-to-warehouse` (H19), `create-invoices` (H20), `place-purchases` (H30), `approve` (H26); the answer lists a result and reason per record | H19 |
| GET, PUT | `P/settings/matching` | `finance.read` / `admin.policies` | yes | the three tolerances, bounded (0-10 %, 0-10 000 NOK, 0-50 000 NOK) | H20 (PUT and form H32) |
| GET | `P/changes?since=` | signed in | - | `{latest, kinds:[...]}` from `audit`, scoped | H21 |
| GET | `P/dashboard/{tile}` | by tile | - | one tile or chart of the table in screen 2 | H22 |
| GET | `P/reports/{sales,delivery,receivables}?from=&to=&group=` | `reports.read` | - | series and table rows from one query, so they agree | H23 |
| GET | `P/search?q=` | signed in | - | up to 8 hits per kind the role may read | H24 |
| GET, PUT | `P/views/{list}` | signed in | yes | saved views JSON per user plus shared | H24 |
| GET | `P/permissions` | `admin.people` | - | roles, permissions and the matrix | H25 |
| GET | `P/work` | signed in | - | queue items for the actor: approvals for a seat, owned tasks, the role's exceptions | H26 |
| GET, POST | `P/{kind}/{id}/comments` | read of the record; shared comments also for the customer | POST yes | `{visibility, parent, body}`; external roles never receive `internal` | H26 |
| GET | `P/categories` | `sales.read` | - | the tree with product counts | H28 |
| GET | `P/products/{id}/offers` | `supply.read` | - | the suppliers' last offers and lead times for a product | H30 |
| GET | `P/bookings?from=&to=&resources=`, `P/bookings/backlog` | `delivery.read` | - | slots in a range (at most 42 days), the resources with hours, utilisation; work items without an active booking | H29 |
| GET | `P/policies/count?target=&rule=` | `admin.policies` | - | how many documents of the last 12 months match a rule | H32 |
| GET | `P/price-lists/{id}/prices?category=&version=` | `sales.read` | - | at most 500 rows of one category | H37 |
| GET | `P/orders/{id}/recovery` | `sales.read` | - | the options with date, extra cost, margin after | H41 |
| POST, GET | `P/files/{record}/stage`, `P/files/{id}` | as today | by upload id | 25 MiB; attachment disposition | exists |

New actions added to the catalogue (existing ones stay), by slice: H10 customers `create` (full
fields), `edit`, `set-sites`, `hold`, `release`; H13 quotations `create`, `edit-header`,
`set-lines`, `new-revision`; H14 quotations `decline` and reason codes on `reject`; H15 quotations
`ask-change`; H17 purchases `set-lines` (draft), replenishment `create-purchases`; H18 purchases
`receive-lines`; H19 orders `release`, shipments `start-pick`, `picks` and `short` on `pack`; H20
invoices `dispute`, `accept-variance`, `void-duplicate`, lines on the supplier invoice `create`;
H21 the six ticker actions get the role `system`; H25 memberships `invite`, `set-limit`,
`set-warehouses`, notifications `read-all`; H27 orders `create-direct`, `amend-lines`,
`release-credit`, `copy`; H28 products `create`, `edit`, `discontinue`, `set-substitutes`,
`set-reorder`; H29 work-items `rebook`, `unbook`; H30 suppliers `create`, `edit`, rfqs `create`,
`invite`, `award`; H31 returns `set-dispositions`, credits `create` (from an invoice), incidents
`create`, `resolve`; H32 policies `create`, `edit`, `enable`, `disable`, `reorder`; H37 price-lists
`set-prices`, `adjust`, `request-approval`, `approve`; H38 counts `create`, `enter`, `submit`,
`approve`, `recount`, `cancel`; H39 reservations `move`, `release` (`stock.allocate`); H40
purchases `report-delay` with a date; H42 imports `exclude-rows`, mapping fields on `create`.

Field types (H11). `Field` gets `type` (`text`, `multiline`, `markdown`, `integer`, `quantity`,
`money`, `percentBp`, `date`, `dateTime`, `choice`, `lookup`, `json`), `currency`, `lookupKind`,
`min`, `max`. The type is declared per field in `catalog.go` (no inference from the key);
`TestEveryFieldHasADeclaredType` fails for a field without one. The wire values do not change
(money is still an integer string of minor units), so the existing Go tests stay as they are; only
the client's controls change. Which actions get their own form: every action that appears in the
demo or in a browser journey has a typed `Form.Spec` form in its page (receive, hold and split
hold, approve and reject with reason, request review, dispute, accept variance, record settlement,
rebook, transfer, credit note). `Ui/ActionForm.elm` renders the remaining long tail from the
server's field descriptions and says so in its module comment and in the README.

Lists: `list.go` holds COMMON's `listSpec` and `paged`. Every list starts from
`scopeSQL(actor) AND kind=?`, so scope and organisation cannot be forgotten. `Api.listUrl` maps a
`ServerList.Request` (`offset`, `limit`, `query.sort`, `query.search`, the rule's simple values
through `Rule.valuesOf`) to `page`, `pageSize`, `sort`, `dir`, `q`, `from`, `to` and filters; sort
keys are the column ids: `number`, `title`, `date`, `amount` (sorts by `amount_nok`), `status`,
`updated`, `owner` (per list a subset). `q` is `search LIKE ? ESCAPE '\'` inside the `(org, kind)`
range. State filters use `instr(flags, ' exc:shortage ') > 0`; time filters (`late`, `overdue`,
`expiring`) are the SQL expressions of section 3 with the request's `today`. Stock levels: `from`
is `stock_levels JOIN records p ON p.id = product LEFT JOIN reorder`, search on `p.search`, category
on `p.category`. Unknown sort, filter value or date: 422 with the parameter in `fields`.

Scrolling list (the stock ledger, screen 12). `ServerList.initScrolling` asks for blocks, and Pulse's
log explorer needs the same contract. COMMON 1.12 names the block parameters. Rule: Harbor uses
those names, the same as Pulse: `offset` and `limit` (the fields of `ServerList.Request`), and the answer is
COMMON's scrolling shape `{items, total, offset, limit}` plus Harbor's own `sum` (the filtered quantity). The names are written
in two places only, `scrollParams` in `server/list.go` and `Api.scrollUrl` in `src/Api.elm`, so a
rename is one edit on each side and `TestLedgerBlocksAreStable` reads them through `scrollParams`.
The lane of H9 reads COMMON 1.12 first and reports under DEVIATIONS which names it used.

Validation: all problems of a command at once (today the first one returns: `required`, `positive`
and friends collect into a `problems` value, H11); row problems as `lines.<n>.<field>`. The client
maps them with `Api.toSubmission`; forms on `Klar.Form` use `Spec.serverKey`, grids use the error
summary of section 5 A, the long-tail dialogs put the message on the control with that key and the
rest in the summary.

Concurrency: `revision` on every record; a stale revision is 409 `conflict` with `current`
(projected for the actor). `ConflictResolver` on the customer form and the quotation header; the
line grids replay (section 5 A); action dialogs show "This record changed" with the current values
and "Reopen with the current revision" (today's behaviour, kept).

Existing queries (H4): every predicate `json_extract(data,'$.product' | '$.warehouse' |
'$.resource' | '$.reference' | '$.owner' | '$.line')` in non-test Go (20 today, in `commands.go`,
`execution.go`, `http.go`, `preparation.go`) is rewritten to the projection column (`product`,
`warehouse`, `owner`, `number` for a reference), to `booking_slots`, or to `parent` plus a column;
the lane lists the rewritten call sites in its report.

Simulated activity (`ticker.go`, `--simulate`, H21): each step is one command through `execute` as
the seeded member `system`. `system` is a role code outside section 2's table; it is added to the
`Roles` of exactly six actions, and for it `scopeSQL` and `canRead` apply the organisation only.
Audit rows carry `origin = system` and `actor_name = "System"`. Command id =
`sim-<unix milliseconds of now>-<step counter, six digits>` (unique across restarts, over 8
characters). Steps: a portal request arrives (25 %), a supplier acknowledges a placed purchase
(15 %), a dispatched shipment is delivered (25 %), a customer payment settles an invoice (20 %), a
sent quotation is accepted (10 %), a supplier reports a delay (5 %). It also expires quotations
past their date, publishes price versions whose date has come (H37) and removes old `commands`
rows. It never touches a record with the flag `pinned` (the three flagship chains; a record created
from a pinned parent inherits the flag in `project`) or one changed by a person in the last 10
minutes. The client polls `P/changes` every 10 s while visible (COMMON 1.17); a notification row is
written for the owner of an affected record.

Export, print: CSV as COMMON 1.18 (streamed; today's export builds a string in memory and has five
columns: replaced). Print documents: screen 36. Price import (H42): CSV up to 20 000 rows, mapping
and decimal format chosen by the user, ambiguous numbers such as `1,234` are row errors, commit is
all or nothing against the captured revisions (existing rule).

Budgets: COMMON 2.6, and for Harbor: order workspace with 250 lines 800 ms to drawn rows;
`availability` for 250 lines 150 ms; a ledger block of 200 rows 100 ms; `P/replenishment` 300 ms;
`P/changes` 10 ms; any command, including `set-lines` with 250 lines and a reservation on the full
seed, 400 ms.

## 7. Cross-cutting

- Languages: `Copy.elm` and `Copy/<Area>.elm` as functions (COMMON 1.13); today's `Copy.label`
  dictionary and the `t model "..."` helper are replaced in H7. Server: `say(en, nb)`. Action
  labels, descriptions and field hints come from the server catalogue: from H11 a catalogue entry
  holds both languages side by side (`text("Approve quotation", "Godkjenn tilbud")`) and every new
  entry must have both; the 88 old entries are translated in H33, and a Go test then refuses an
  empty Norwegian text. Status, role, kind and audit action codes are translated in the client.
- Theme `Theme.ocean` (no other app uses it, INDEX 4.1). Mode, density and locale
  in `Settings`, stored per user (`preferences`, with `Settings.encodePreferences` and
  `Settings.preferencesDecoder`) and in `localStorage` key `harbor.preferences` through the one
  port of COMMON 1.14; `boot.js` passes `seed`, `language`, `preferences`.
- Demo help, only with `--demo`: the user menu (`Menu` with a `submenu`) has "Switch demo user"
  listing the 14 demo users; choosing one posts to `/api/v1/demo-session` and keeps the current
  address when the new role may open it, else goes home. H36 adds the demo-only action "Start the
  tour again" on the Beacon customer page: it creates a fresh, pinned copy of the Beacon request
  through `execute` (the startup never resets data).
- Keyboard: `Mod+K` palette; `?` help; `g` then `h` home, `w` my work, `o` orders, `q` quotations,
  `c` customers, `p` products, `s` stock, `d` deliveries, `i` invoices; `n` new (on a list);
  `/` focus the list search; `Mod+S` save in workspaces; `j`, `k`, `a`, `r`, `o` in queues; `e` edit
  on a detail page. All in one `Shortcut` list shown by `ShortcutHelp`. A shortcut whose screen is
  not built is not in the list.
- Command palette: navigation to every screen the role has, create commands (quotation, customer,
  order, purchase, return), "Switch to Norwegian / dark / compact", "Sign out", and a
  `CommandPalette.remote` section per kind from `P/search`, fetched when the query changes, with a
  ticket. Recent records kept in the model (last 8).
- Saved views on quotations, orders, invoices and stock levels, stored through `P/views/{list}`
  (`SavedViews.encode` JSON; `ServerList` gives `save`); shared views are seeded and locked.
- Bulk work, one mechanism (the existing bulk-job plan: prepare, confirm, run, per-record result):
  Orders "Release to warehouse" (creates shipments for fully reserved lines; per-record reasons
  such as credit hold or shortage); Orders view "To invoice": "Create invoices" (the existing
  `invoice` action for every fulfilled, not invoiced order); Purchases "Place" for approved ones
  (H30); My work "Approve selected" for one kind under my limit (H26). The `ConfirmDialog` lists
  counts and the total in NOK (`consequences`); the result is a client `Table` with `rowTone` and
  "Retry failed".
- Discussion (H26): order and quotation workspaces get a tab with two `CommentThread`s, "Internal"
  and "Shared with customer"; the shared one is visible and writable on the portal offer and
  portal order pages. The first shared post in a session asks in a `ConfirmDialog` that names the
  customer. A new shared comment is a notification for the record's owner. The seed has 2-6
  comments on each of the 180 open orders.
- Notifications (H21): a bell button in `AppShell.actions` wrapped in `Indicator.count` with the
  unread number (`Indicator.settings`, `Indicator.max 99`, an `Indicator.ariaLabel` in the user's
  language; nothing is drawn at zero), a `Popover` holding `NotificationCenter`; read state on the
  server; `Toast` for results of my own actions only.
- Audit: screen 33 and a History tab on every record page (`AuditLog` + `Diff`).
- Unsaved changes: `LeaveGuard` wired with `AppShell.follow` for forms, workspaces and action
  dialogs with input (today's guard, kept); sign-out is refused while a draft is dirty (kept).
  Server drafts ("Save draft", "Recover saved draft") stay on action dialogs.
- Accessibility: COMMON 2.8 on every route; every action possible without dragging (TimeGrid and
  DataGrid have keys, Kanban has "Move to"); status never by colour alone; target WCAG 2.1 AA.
- Floor width 390 px for the portal pages, My work, an approval, receiving and picking; 1024 px for
  everything else; DataGrid and TimeGrid screens other than receiving and picking say at their top
  below 700 px that a wider screen is needed for editing and still show the read-only summary.
- Errors: 401 ends the session in the model, remembers the route and keeps drafts (the existing
  `authenticationFailure` path); 401 `sessionChanged` clears cached content; 403 `StatusPage` or a
  message on the action; 404 Not found inside the shell; 409 section 6; 422 on fields; 429 and 5xx
  with retry and the input kept; no network: the failure with retry, old rows kept; a write whose
  answer was lost shows "Outcome unknown" with "Check outcome" (`GET P/commands/{id}`) and "Send
  again" (same id), never a new id.

## 8. Klar coverage

Every module below names the screens (numbers of section 4) that use it. A module no screen uses is
not listed.

| Klar module | Where in Harbor |
|---|---|
| `Klar`, `Settings`, `Locale`, `Theme`, `Layout`, `Card`, `Text`, `Icon`, `Icon.Logistics`, `Icon.Business`, `Button`, `Link`, `Format`, `Remote`, `RemoteView`, `Ids` | every screen |
| `AppShell`, `SideNav`, `Menu` (user menu with the demo-user `submenu`), `Avatar` (user menu, 34), `Kbd`, `Tooltip`, `PageHeader`, `Breadcrumbs` | the frame and every detail page |
| `Tabs` | 4, 7, 9, 15, 19, 21, 32, 35, 41, 45 |
| `Stepper` | 9 (document chain), 15, 48, 55 |
| `SplitButton` | 7, 38 |
| `ServerList`, `FilterBar`, `Rule` | 3, 6, 8, 10, 12, 14, 17, 21, 24, 33, 40, 44, 46, 47, 49, 51, 53 |
| `SavedViews` | 6, 8, 10, 21 |
| `BulkBar` | 8, 14 |
| `Table` (client `groupBy`, `footerSum`, `rowTone`, `virtual`, `exportCsv`, selection) | 4, 9, 13, 15, 20, 23, 29-31, 34, 41, 46, 48, 52, 55 |
| `DataGrid` | 7, 16, 19, 39, 52, 53: document lines with server availability, fill-down and totals |
| `Form`, `Form.Spec`, `Form.Layout`, `Form.Submission`, `Form.Check` (elm-test) | 1, 5, 7 (header), 11, 22, 23, 39, 42, 45, 48, 51, 55; the typed action forms |
| `Field`, `TextInput`, `TextArea`, `NumberInput`, `QuantityInput`, `DatePicker`, `DateTimePicker`, `Checkbox` | the long-tail action dialogs (`Ui/ActionForm.elm`) and the typed forms |
| `PasswordInput` | 1 |
| `SearchInput` | 32 |
| `MaskedInput` | 5 (organisation number, postal code), 42 (`ean13`) |
| `Money`, `MoneyInput` | every amount; 5, 22, 51 and the action forms |
| `Select` | 1, 7 and 39 (product search on the server), 18, 20, 35, 43, 48 |
| `MultiSelect` | 43, 46 |
| `Autocomplete` | 16 (bin) |
| `TreeSelect`, `TagInput`, `Tag` | 42; 40, 41 |
| `Radio`, `SegmentedControl` | 35, 55; 29, 35, 43 |
| `Switch`, `Sortable`, `RuleBuilder`, `Modal`, `Toolbar` | 50; `Modal` also 34, 52; `Toolbar` 52 |
| `Transfer`, `PermissionMatrix` | 34 |
| `Date`, `DateRangePicker` | 12, 29, 30, 33 |
| `Calendar`, `TimeGrid` | 43 |
| `Tree`, `Splitter` | 40; 16, 40, 43 |
| `ListItem`, `CardList` | 1, 2, 16, 32, 43; 26 |
| `WorkQueue` | 23, 38: mixed kinds with approve-selected under my limit |
| `Kanban`, `ContextMenu` | 18 |
| `Overlay`, `Drawer`, `ConfirmDialog`, `Toast`, `Popover`, `LeaveGuard` | overlays on 7, 9, 13, 18, 33, 51; notifications; every form |
| `CommandPalette`, `ShortcutHelp`, `Shortcut` | the frame (H24); 38 |
| `Alert`, `Badge`, `Progress`, `Skeleton`, `Spinner`, `EmptyState`, `ErrorState`, `StatusPage` | states and feedback; 37 |
| `Indicator`, `NotificationCenter` | the bell in the frame: `Indicator.count` with the unread number around the bell button, `NotificationCenter` in its `Popover` (H21) |
| `Stat`, `Chart` | 2, 4, 7, 9, 12, 29-31, 41, 43, 45 |
| `Timeline`, `DescriptionList`, `StateMachine` | 9, 11, 19, 22, 28; 4, 11, 22, 25, 49; 9 |
| `ApprovalFlow` | 7, 15, 38, 52, 53, 54 |
| `AuditLog`, `Diff` | 4, 33 and every History tab; 7 (revisions), 27 |
| `Compare` | 23, 46, 54 |
| `ConflictResolver` | 5, 7 (header) |
| `CommentThread` | 7, 9, 27, 28 (H26) |
| `Markdown` | 25 |
| `UploadQueue` | 16, 19 (evidence) |
| `FileDrop`, `AiReview` | 55; 54 (tail) |
| `Workflow`, `Workflow.Codec`, `WorkflowBuilder`, `History`, `Menubar` | today's process editor on the generic record page (kept as it is, not a counted screen) |

Among the ten apps (INDEX 2.4) Harbor is the main showcase of `ApprovalFlow` (steps derived from
amount, discount and margin rules on an exact revision), `BulkBar` (bulk work with a per-record
result), `Stepper` as a document chain, `QuantityInput`, and the command lifecycle (lost
acknowledgement, drafts, 409). It is a second user, with its own aspect, of two modules whose main
showcase is elsewhere: `DataGrid` (main: Campus; Ledger shows voucher entry) as document lines with
server availability, fill-down and totals; `WorkQueue` (main: Helpdesk) as a queue of mixed kinds
with approve-selected under my limit. It also makes heavy use of `Table.groupBy` with footers and
of `Compare`. H36 counts the distinct modules imported and writes the number into the README (the
core alone names over 80; COMMON sets no floor for it).

Library gaps. Each has a fallback, so no slice waits for the library. The lane writes the request
into its report (COMMON 3.7 "LIBRARY"); the orchestrator copies it to `HANDOFF-B.md`.

| Need | Request for HANDOFF-B.md | Fallback in the app |
|---|---|---|
| Problems set by the application on a grid cell | harbor: DataGrid: an attribute that marks cells with problems from the server or from a business rule (`lines.<n>.<field>`) | the error summary above the grid whose entries focus the cell (section 5 A) |
| Set cell values from outside a grid | harbor: DataGrid: apply values to a range from the application (for "adjust by 4 %") | the server applies the adjustment to the draft and the grid reloads (5 H) |
| Product lookup inside a grid cell | harbor: a DataGrid column that searches on the server (or a custom cell editor) | "Add product" `Select.serverSearch` above the grid adds a row; the product column is read-only |
| Totals under a DataGrid | harbor: DataGrid footers (sum of a money or number column over current values) | the app computes from the rows with `Grid.changes` applied and draws a `Stat` row |
| DataGrid inside `Klar.Form` | harbor: a `Form` binding for DataGrid problems | `Form.outside` for the grid's problems |
| A date and time column in `Table` | (already on track A's list: `Table.dateTime`) | a text column showing `Format.dateTime` in the organisation zone; the server sorts |
| A link or count per `Stepper` step | harbor: Stepper steps as links with a count (document chain) | `nonLinear` + `onSelect` selects a tab; the count is in `withDescription` |
| Role pools in `ApprovalFlow` | harbor: an approver that is a role ("any manager") | the server resolves seats; quorum `any` |
| Status chips in `WorkQueue` rows | harbor: a badge or tone per WorkQueue row | type, amount and age in the summary text; badges in the detail pane |
| Carry a TimeGrid move into the next week | (on track A's list) | "Schedule..." dialog with a `DateTimePicker` |
| Kanban drag | none asked (a decision of the library) | "Move to" panel; never promise drag in texts |
| Paste in a browser test | harbor: a clipboard helper in `scripts/lib/browser.mjs` | J2 dispatches a `paste` ClipboardEvent itself (section 9) |
| Print | harbor: note which Klar parts print badly | own print route and `print.css` (COMMON 1.19) |

Already in this tree (use directly, no substitute): `Settings.encodePreferences` /
`preferencesDecoder`, `Rule.valuesOf`, `Date.posixFromIso` / `posixToIso`.

## 9. Tests

Go. Files under 600 lines: `harness_test.go`, `foundation_test.go`, `sales_test.go`,
`policy_test.go`, `supply_test.go`, `stock_test.go`, `delivery_test.go`, `finance_test.go`,
`admin_test.go`, `list_test.go`, `seed_test.go`, `live_test.go`, `process_test.go` (today's
workflow and AI tests). The 21 existing tests keep their names.

Harness (H1), so that `go test ./server -short` stays under 20 s on an idle machine with 120+
tests: `harness_test.go` seeds the small fixture ONCE per test process into a template file
(`sync.Once`; journal mode DELETE and a checkpoint so the file is whole), and `newStore(t)` copies
that file into `t.TempDir()` and opens it. `testStore(t)` of today becomes a call to `newStore`.
The full-seed tests share one full-seed template the same way and start with
`if testing.Short() { t.Skip() }`. `pbkdf2Rounds = 1000` in tests. A lane never runs the full-seed
tests (COMMON 3.6): it writes them and reports "not run"; the orchestrator runs them.

New tests by name, with the slice that writes them:

- H1: `TestHarnessCopiesTemplate`.
- H2: `TestHealth`, `TestSecurityHeaders`, `TestOriginMismatchRefused`, `TestUnknownApiPathIsJson404`,
  `TestEveryWriteNeedsItsPermission`, `TestErrorCodesAreCamelCase`.
- H3: `TestMigrateFreshAndAgain`, `TestRefusesLearningDatabase`, `TestSignInWrongPasswordAndThrottle`,
  `TestDeactivatedUserSessionStops`, `TestPreferencesTokens`, `TestReadPermissionsByRole`,
  `TestDemoSwitchOnlyWithDemoFlag`.
- H4: `TestStockLevelsEqualLedger`, `TestProjectionMatchesData`, `TestOrderLinesFollowOrder`,
  `TestPurchaseLinesFollowPurchase`, `TestNumbersFromCounters`, `TestAuditDetailHasChanges`,
  `TestTimeFlagsFollowTheClock`.
- H5: `TestSeedDeterministic`, `TestSeedInvariantsSmall`, `TestSeedAnchors`.
- H8: `TestSeedEdgeCases`, `TestSeedQueuesHaveWork`, `TestSeedDatesAreWorkingDays`,
  `TestSeedSecondOrganisationIsolated`, `TestSeedFullSizeAndTime` (full).
- H9: `TestListContractOrders`, `TestListRejectsUnknownSortAndFilter`, `TestListInjection`,
  `TestListScopeCustomerSeesOwnOnly`, `TestSearchColumn`, `TestLookupOptionsAndIds`,
  `TestExportMatchesTotalAndGuardsFormulas`.
- H10: `TestCustomerDuplicateOrganisationNumber`, `TestCustomerConflictReturnsCurrent`,
  `TestSiteAccessParsesOldText`, `TestCustomerExposure`.
- H11: `TestEveryFieldHasADeclaredType`, `TestAllProblemsReportedAtOnce`,
  `TestNewCatalogueEntriesHaveBothLanguages`.
- H12: `TestAvailabilityIsCumulativeAcrossLinesAndOrders` (includes "12 lines x 10 with 80 free
  gives 8 lines in stock, 4 short" and "an incoming purchase line is promised once"),
  `TestAvailabilityIncomingTransferShort`, `TestOrderViewChainAndReservations`.
- H13: `TestPriceResolutionByListAndDate`, `TestSetLinesReportsEveryBadLine`,
  `TestLineRoundingHalfAwayFromZero`, `TestVatPerRateGroup`, `TestDiscontinuedProductRefusedOnLine`,
  `TestApprovedQuotationEditReturnsToDraft`, `TestAcceptedRevisionIsImmutable`.
- H14: `TestRuleEvaluatorOperators`, `TestPolicyFactsUnits`, `TestPolicyAddsManagerStepOverDiscount`,
  `TestPreparerIsNeverASeat`, `TestApprovalLimitExcludesSeat`, `TestNoSeatIsRefusedAtSubmit`,
  `TestRejectNeedsReasonCode`, `TestRevisionsListAndSnapshot`.
- H15: `TestPortalNeverReturnsCostMarginSupplier` (every portal answer), `TestPortalAcceptExactRevision`,
  `TestPortalAskForChangeReturnsToDraft`.
- H16: `TestWarehouseScopeRefusesOtherWarehouse`, `TestHoldShowsAffectedReservations`,
  `TestLedgerBlocksAreStable`, `TestLedgerFilteredSum`.
- H17: `TestReplenishmentSuggestionQuantity` (above the point: no row; exactly at the point: no
  row; below: the quantity; minimum rounding; no `reorder` row: never), `TestCreatePurchasesGroupsBySupplier`,
  `TestCreatePurchasesAllOrNothing`, `TestPurchaseOverLimitNeedsFinance`, `TestOneLinePurchaseKeepsOldKeys`.
- H18: `TestReceiveLinesPostsBatchesPerLine`, `TestOverReceiptNeedsManagerReason`,
  `TestDamagedNeedsEvidence`, `TestScanResolvesEanAndSku`, `TestReceivingListScopedToWarehouses`.
- H19: `TestReleaseCreatesShipmentsForReservedLines`, `TestPickLinesFirstInFirstOut`,
  `TestShortPickBackordersOrRefuses`, `TestDeliveryGroupMoveIsAllOrNothing`, `TestHeldBatchRefusesPack`.
- H20: `TestMatchWithinTolerance`, `TestMatchPriceVarianceDisputes`, `TestMatchPartialInvoice`,
  `TestUnorderedFreightWithinTolerance`, `TestAcceptVarianceNeedsManagerWhenLarge`, `TestVoidDuplicate`,
  `TestSettlementNeverExceedsTotal`, `TestCreateInvoicesBulk`.
- H21: `TestSimulate300StepsKeepsInvariants` (150 steps, a new ticker on the same database, 150
  more: no step is rejected, `checkInvariants` is empty), `TestTickerSkipsPinnedAndRecent`,
  `TestSystemCannotSignInOrDoOtherActions`, `TestChangesSince`, `TestNotificationsForOwner`.
- H22: `TestDashboardTilesMatchLists`, `TestDashboardTilesByRole`, `TestAtRiskDefinition`.
- H23: `TestReportSalesChartEqualsTable`, `TestReportReceivablesEqualsOpenInvoices`,
  `TestReportDeliveryOnTimeInFull`.
- H24: `TestSearchScope` (Riley finds no supplier and no other customer), `TestSavedViewsPerUserAndShared`.
- H25: `TestInviteAndDeactivate`, `TestPermissionsMatrixEndpoint`, `TestAuditListFilters`,
  `TestAuditExportCsv`.
- H26: `TestWorkItemsForActor`, `TestAlreadyDecidedItem`, `TestInternalCommentsHiddenFromExternal`,
  `TestSharedCommentNotifiesOwner`.
- H27: `TestConfirmOverCreditLimitHolds`, `TestReleaseCreditReserves`,
  `TestAmendLinesRebalancesReservations`, `TestAmendRefusedForShippedLine`, `TestCopyOrderUsesCurrentPrices`.
- H28: `TestCategoryTreeCounts`, `TestProductEditAndDiscontinue`, `TestProductViewStockPerWarehouse`.
- H29: `TestRebookRefusesOverlap`, `TestRebookRefusesOutsideAccessWindow`, `TestRebookBeforeDeliveryRefused`,
  `TestBookingOnHolidayNeedsManagerReason`, `TestSupersededBookingKept`, `TestBacklogListsUnbookedWork`.
- H30: `TestOfferLandedCostWithRate`, `TestAwardCreatesPurchaseLines`, `TestLateOfferNeedsChangePath`,
  `TestSupplierOnTimeByMonth`.
- H31: `TestReturnDispositionsPostMovements`, `TestCreditNeverExceedsInvoice`,
  `TestCreditOverLimitNeedsApproval`, `TestIncidentHoldListsAffected`.
- H32: `TestUnknownOperatorRefusedOnSave`, `TestPolicyCountEndpoint`, `TestMatchingSettingsBounds`.
- H33: `TestNorwegianMessages`, `TestCatalogueHasBothLanguages`.
- H35: `TestEveryRouteIsHitByATest`, and full-seed: `TestDefaultListsUseIndexes`, `TestListBudgets`,
  `TestCommandBudgetOnFullSeed` (runs the J01 commands on the full seed; any command over 400 ms
  fails).
- Tail: H37 `TestSetPricesBelowCostRefused`, `TestAdjustWritesDraftVersion`,
  `TestPriceDecreaseNeedsApproval`, `TestPublishOnDate`; H38 `TestBlindCountHidesExpected`,
  `TestCountEnterTwice`, `TestCountVarianceUsesMovementsSinceSnapshot`,
  `TestCountApprovalPostsOneMovementPerLine`, `TestCounterCannotApproveOwnCount`; H39
  `TestTransferCountsAsIncomingOnly`, `TestMoveReservationKeepsBatchInvariants`; H40
  `TestSupplierPortalScope`, `TestDelayRaisesOrderException`; H41 `TestRecoveryOptions`,
  `TestWrongProposalCannotBeApplied`; H42 `TestImportMappingAndAmbiguousNumbers`.

Count: 21 existing + 108 through H25 = 129 at the end of the core; + 29 in H26-H32 and 6 in the
closing slices = 164; + 16 in the tail = 180.

Elm (`tests/`; H7 copies the test-dependencies block of `apps/calendar/elm.json` into `elm.json`,
no install). Cases, with the slice: `Route` round trip for every route and `Api.listUrl`,
`Api.toSubmission` (H7, 10 cases); `Form.Check.roundTrip` for the customer form (H10); `ActionForm`
wire encoding of money, date and quantity (H11, 4 cases); the availability label and summary
(H12, 3); `Lines.net`, totals and VAT against the server's fixture numbers (22 800 000 net,
5 700 000 VAT, 28 500 000 gross for the flagship), percent/basis-point conversion (H13, 6);
`Zone` built from offsets on both clock changes (H7, 2); quoted against current margin with the
flagship numbers (H12, 1); `Lines.replay` (H27, 4); `Scan` (H18, 3); the print language choice (H19, 1);
`Form.Check.roundTrip` for the product and supplier forms (H28, H30). 30+ cases at the end of the
core.

Browser. Files: `scripts/browser.test.mjs` (the common cases), and from 600 lines
`browser-sales.test.mjs`, `browser-supply.test.mjs`, `browser-admin.test.mjs`; all on
`scripts/lib/browser.mjs`. H7 writes `scripts/lib-harbor.mjs` with: the COMMON 4.1 helpers (kept
there until `apps/testkit/app.mjs` exists; then imported from it); `harborSignIn(page, url, user)`
(the organisation is preselected, so it fills email and password); `command(url, cookie, actor,
kind, id, action, fields)`, which reads the record for its revision and sends the command envelope
with the header `X-Harbor-Request: 1` and a fresh id of 12+ characters; `getApi(url, cookie, path)`
with the scoped prefix. `package.json` gets `test:elm`, `test:browser` and `verify` as COMMON 1.20
(`--test-concurrency=1`). The lane reports the browser files for `apps.json` under SHARED.

The 16 common cases C1-C16 of COMMON 4.3, with: C4 on Customers then Orders, C5 and C6 on the
customer form, C7 on "Request review", C8 as Ellis and as Riley, C14 as Riley on the portal pages,
C15 orders CSV and the delivery note, C16 with the ticker. The four cases of today are kept,
rewritten on the helpers, as J13-J16. Journeys (each ends in an assertion on what the API holds):

- J1 Quote to order (H14, H15): Morgan fills 12 lines in the grid (fill down), sees 228 000,00 net
  and 285 000,00 to pay, "8 lines in stock, 4 lines short"; requests review; Noor approves on the
  quotation; Morgan sends; Riley accepts on the portal page; the API shows one order, 80 reserved.
- J2 Grid entry and errors (H13): add three empty rows with "Add line"; focus the first new cell;
  dispatch a `paste` ClipboardEvent with a `DataTransfer` holding three TSV rows through
  `page.evaluate` (if the grid does not take it: type the rows and use Mod+D, and record that in
  FINDINGS); one row has quantity 0: the cell is marked by the grid, Save is disabled, the typed
  value is kept; one price is under cost: the error summary lists "Line 2, Unit price" and its
  press focuses that cell; fixed, saved, the API has the lines.
- J3 Two people on one grid (H27): Morgan edits two cells; the API changes a third as Noor; Save
  shows the alert; "Reapply" saves; the API has all three changes.
- J4 Replenishment (H17): Lin selects three suggestions of two suppliers, creates purchases: two
  purchases, one with two lines; the footer sum equals the API's totals; Taylor approves both and
  Priya the one over NOK 250 000; Lin places them; one outbox row each.
- J5 Receive by line (H18): Sam types an EAN into the scan field twice, edits "received now" to 40
  and damaged to 5, attaches a file, posts; a quarantined batch exists; stock levels show held 5;
  the ledger has both rows; the purchase line shows received 40.
- J6 Warehouse scope (H16; repeated on the desk in H18): Ingrid opens an Oslo purchase's `receive`
  dialog: the button is disabled with the reason; the API answers 403 naming the warehouse.
- J7 Pick and dispatch (H19): Sam releases an order from the Orders list ("Release to warehouse"),
  moves the delivery planned to picking on the board, enters picked quantities, confirms a short
  pick with backorder, moves picking to packed to dispatched; a delivery with a held batch is
  refused with its reason on the card; the API shows two shipments for the short line.
- J8 Three-way match (H20): Priya matches one invoice inside tolerance, disputes one with a price
  variance on one line (the line is toned and named), voids a duplicate; the queue moves to the
  next item each time.
- J9 Report drill-down (H23): the late-deliveries bar opens the order list; the count on screen
  equals the bar's value and the API's total; the receivables footer equals the finance tile.
- J10 A tile fails alone (H22): one tile's request is failed on purpose: only that tile shows a
  failure and retry works; each role's dashboard shows four tiles (three roles checked).
- J11 Create invoices in bulk (H20): Priya selects all in "To invoice", confirms the count and
  total; the result table shows one refused order with its reason; the API has the invoices.
- J12 Audit trail (H25): Ellis filters the audit log by a seeded order's number, opens a row:
  the diff shows before and after; Morgan gets No access on the same address.
- J13 Drafts and raw input (today's case 1, on the typed controls from H11). J14 Lost
  acknowledgement and offline refresh (today's case 2). J15 Process editor (today's case 3). J16
  Changed permissions remove content (today's case 4).
- J17 My work with keys (H26): Noor approves two items with `a`; an item decided by another user
  through the API shows "Already decided"; a shared comment appears on Riley's portal page.
- J18 Repeat order and credit hold (H27): Morgan copies an order of a customer near its limit,
  confirms: credit hold is shown; Priya releases it from My work; the API shows reservations.
- J19 Schedule (H29): Alex selects a backlog item and places it with the keyboard path (list
  shrinks by one, utilisation changes), moves a booking with the keyboard into a free slot (the
  API shows the new time), then into an occupied one (refused, event back, message shown).
- J20 Offers (H30): Lin opens a request for offers with three offers; the cheapest is marked late
  and cannot be awarded; awarding another creates a purchase with the line.
- J21 Return to credit (H31): Riley requests a return of 10 on the portal; Jamie authorizes,
  Sam receives, Jamie sets restock 8 and scrap 2; Priya creates the credit note; the invoice shows
  credited and the credit never exceeds it.
- J22 Policy (H32): Drew adds "discount over 20 % needs manager" and sees the match count; Morgan's
  25 % quotation shows two steps; Noor's approval leaves it in review; Taylor's approves it.
- J0 The tour (H36): the demo of section 1 on the small seed with the demo-user switch, asserting
  names, states and the 228 000,00 / 285 000,00 chain only (not full-seed counts).
- Tail: J23 price adjust and approval (H37), J24 blind count (H38), J25 transfer and move a
  reservation (H39), J26 supplier portal (H40), J27 recovery (H41), J28 price import (H42).

Runs: C11 is the keyboard-only run (sign in, palette to an order, open a quotation, edit a line in
the grid, save; from H19 it includes a scan; from H26 My work and approve). C9 and C10 together make
the Norwegian and dark run: after switching, J1's first half is repeated in Norwegian and dark,
asserting "228 000,00", a Norwegian server message and a dark page background.

Count: C1-C16 and J1, J2, J4-J16 = 31 cases at the end of the core; J0 with the closing = 32; J3
and J17-J22 with the extension = 39.

## 10. Slices

Marks as COMMON 3.5. One lane works on Harbor per run (COMMON: a lane owns the app directory), so
the order is strict: a lane takes the first `[ ]` whose needs are `[x]` or `[~]`. Every slice is
sized for one lane-run: 2-3 screens or one server area, about 1 000-1 900 new lines with tests.
Verification for every slice: the commands of COMMON 3.6 with `<app>` = `harbor`, plus the `-run`
pattern named in the slice while working, and from H7 on (when `tests/` exists) also
`(cd $APP && npm run test:elm 2>&1 | tail -30)`, as COMMON 3.6 lists it (the script is
COMMON 1.20's, added to `package.json` by H7; never `npx`). Every slice that adds a screen adds its browser cases,
both languages for every new text, the SPEC "0 Build status" row, the README "Against the bar"
numbers and the navigation entry. No slice edits anything outside `apps/harbor/` (COMMON 3.8). A
lane never runs a full-seed test. Models: sonnet unless marked.

Tiers. Core: H1-H25 (foundation H1-H9, the flagship chain H10-H20, bar completion H21-H25).
Extension: H26-H32, in value order. Closing: H33-H36. Tail: H37-H42, optional, in order. The
closing rule: when four lane-runs are left for Harbor (the orchestrator decides; at the latest
Saturday 19 Dec 14:00, INDEX 5.4: the four slices share the remaining run starts with nine other
apps, one of them may need a second run, and H35 needs a quiet machine), the next slices are H33, H34, H35, H36
whatever is still open before them; slices not reached stay `[ ]` and their screens stay out of the
navigation. After H32 the orchestrator, not the lane, says whether the next slice is a tail slice
or H33: it names the slice in the lane's task. H42 is the last tail slice and is taken only when
every other slice of this plan is `[x]` (it is the fifth CSV import among the ten apps, INDEX 3.3).

### Foundation

- [x] **H1 Server file split and test harness.** f206ae8 (B12 L10: four oversize files split, six test files, template-copy harness + TestHarnessCopiesTemplate, async Node helper on a free port; orchestrator: go vet, go test -short ok 8.5 s, browser 3/4 under load with the permissions case green alone (known flaky, T603)) Goal: the Go files are under 600 lines and tests
  are cheap, with no behaviour change. Needs: nothing. Server: move code, unchanged, into
  `http.go`, `auth.go`, `audit.go`, `records.go` (store helpers), `sales.go`, `purchasing.go`,
  `stock.go`, `delivery.go`, `finance.go`, `work.go`, `process.go`, `assistant.go`, `imports.go`,
  `files.go`, `admin.go`, `catalog_sales.go`, `catalog_supply.go`, `catalog_other.go`; split
  `server_test.go` into the files of section 9; `harness_test.go` with the template copy
  (section 9) and `testStore` calling it. Client: none. Files: `server/*`. Done when: the 21 tests
  pass with unchanged assertions; `TestHarnessCopiesTemplate` passes; no Go file over 600 lines;
  `gofmt -l` prints nothing; the four browser cases pass unchanged; the report gives the seconds of
  `go test -short` before and after (the orchestrator measures the 20 s bar on an idle machine). Run: whole `-short` (it is the point of the slice). Must not:
  change a rule, a route, a code string, the schema, or reformat logic it moves.
- [x] **H2 Route table, health, flags, clock, headers, error codes.** 23c08c8 (orchestrator: go test -short ok, browser 4/4; demo-session moves to H3 as the lane notes) B13 L9 lane: done, 8 new Go tests, 4 browser cases green; left: nothing known (demo-session stays in H3). Goal: the server follows
  COMMON's shell. Needs: H1. Server: `routes.go` with the table and `s.read` / `s.write`, reads
  registered with the permission `signedIn`, the command routes as `command` (section 2);
  `permissions.go` generating `<kind>.<action>` from the catalogue; `GET /api/health`; flags of
  COMMON 1.2 (`--addr` removed); the `clock` variable instead of `time.Now()`; store opened as
  COMMON 1.2; the six headers and the Origin check; JSON 404 for unknown `/api/` paths; error codes
  by the rule of section 6, with the `mustError` strings updated. Client: the renamed codes in
  `Api.elm` and `Main.elm` (line 483) only. Files: `server/*`, `scripts/run.mjs`,
  `scripts/server.mjs` (`--port`), `src/Api.elm`, `src/Main.elm`, README. Done when: the six H2
  tests of section 9 pass; the 21 old tests pass (only code strings and the one 409-to-422 status
  changed; the report lists each changed assertion); `grep -c "time.Now()" server/*.go` counts only
  `main.go` and the `clock` line; `TestConcurrentReservationsNeverOverallocate` passes with
  `-count=20` (if not: keep one connection and say so in the README); the four browser cases pass.
  Run: `-run 'TestHealth|TestSecurity|TestOrigin|TestUnknownApi|TestEveryWrite|TestErrorCodes'`.
  Must not: change a business rule or the schema.
- [x] **H3 Schema v2 A: the new database, real sign-in, permissions, preferences.** B13 L23 lane: done, 7 new Go tests, 4 browser cases updated and green; left: Ingrid and Kai in the seed (H5), client menu "Switch demo user" (H7). Needs: H2. 123d595 (orchestrator: go ok, browser 4/4; every Done-when held; Ingrid/Kai seed goes to H5, the client demo-switch menu to H7)
  Server: the migration list (`migrations(version, name, applied_at)`), `meta`, default `--db
  data/harbor-v2.sqlite`, the start-up rule of section 3; `memberships` columns, hashed session
  tokens, PBKDF2 sign-in by email (COMMON 1.5), throttle, `GET /api/v1/demo-users`,
  `POST /api/v1/demo-session`; the session answer with `permissions`, `preferences`, `zone`;
  `PUT P/preferences`; the fourteen hand-written permissions and the area read permission on every
  GET route. The old seed still runs (demo users get emails and passwords). Client: sign-in form
  with organisation, email and password; the demo user list fills it. Files: `server/store.go`,
  `server/migrations.go`, `server/auth.go`, `server/permissions.go`, tests, `src/Main.elm`,
  `src/Api.elm`, the browser file (sign-in steps), README (status paragraph with the two owner
  notes of section 0). Done when: the seven H3 tests pass; the 21 old tests pass; a wrong password
  in the browser shows the message and keeps the email; an empty file migrates and a copy of a
  learning database is refused with the message (both in tests, with temp files). Run:
  `-run 'TestMigrate|TestRefuses|TestSignIn|TestDeactivated|TestPreferences|TestReadPermissions|TestDemoSwitch'`.
  Must not: touch `data/harbor.sqlite`, add projection columns (H4).
- [x] **H4 Schema v2 B: projection columns, line tables, ledger columns, levels.** 5b8df00 + 27ca97b (B15 orchestrator: verify green: build, go test full 7.2 s, browser 4/4) (orchestrator: go -short ok, build, browser 4/4; left: remaining json_extract reads without a planned column, SPEC/FINDINGS, README bar numbers) B14 L14 lane: done, 8 new Go tests (7 H4 + backfill + transfer-incoming), 4 browser cases green. B15 L6 lane: done, last listed-key json_extract (`$.line` in sales.go) replaced by Go sum over parent rows, README bar table, SPEC status, FINDINGS row; go -short, vet, build, browser 4/4 green. Needs: H3.
  Server: migrations for the new `records` columns and indexes, `order_lines`, `purchase_lines`,
  `counters`, the `movements` columns, `stock_levels`, `reorder`, `categories`, `prices`, `rates`,
  `lanes`, `resources`, `booking_slots`, the `audit` columns; `project(r)` in `insertRecord` /
  `saveRecord` (also the line tables, `booking_slots`, `amount_nok`, the state flags);
  `nextNumber`; `recomputeLevels` for the pairs an operation touched (`o.touch`); audit `detail`
  with changes (diff of `data` keys before and after); the SQL helpers for `late`, `overdue`,
  `expiring`; the `json_extract` predicates rewritten (section 6). Client: none. Files:
  `server/migrations.go`, `server/project.go`, `server/levels.go`, `server/audit.go`, the files
  with rewritten queries, tests. Done when: the seven H4 tests pass; the 21 old tests pass;
  `grep -c "json_extract" server/*.go` (non-test) counts only expressions that are not one of the
  listed keys, each named in the report; the four browser cases pass. Run:
  `-run 'TestStockLevels|TestProjection|TestOrderLines|TestPurchaseLines|TestNumbers|TestAuditDetail|TestTimeFlags'`.
  Must not: write the new seed (H5), change what an action does.
- [x] **H5 Seed core with the anchors.** a10fb9e (B16 orchestrator: build, go vet, go -short ok, browser 4/4 alone, server.exe untouched; L11 lane: seedDemo(store, today, size) small/full with --seed-size, 7 seed_*.go files, holidays.go (Easter, workday), invariants.go (L1-L3, L6, L7, L9), TestSeedDeterministic/InvariantsSmall/Anchors/TestWorkdays, old tests moved to relative deadlines; left: seed time 1.2-2.0 s for two orgs under load (bar < 1 s), full size not run (15 s / 80 MB bars), largest-table rule applied to typed tables only (records ~1,250 per org), resources key should become (org, id), L4/L5/L8 skipped until versions/approvals are seeded) Goal: the new generator replaces the fixture and nothing
  that exists breaks. Needs: H4. Read first: `server/server_test.go` and its split files, and
  `scripts/browser.test.mjs`, for every id, quantity and text they use. Server: `seedDemo(store,
  today, size)` with `smallSeed` (and `fullSeed` numbers as written in section 3, tuned in H8);
  `seed.go`, `seed_names.go` (name parts; a data table), `seed_catalog.go`, `seed_parties.go`,
  `seed_supply.go` (purchases with lines, receipts, batches), `seed_sales.go` (quotations, orders,
  shipments with first-in-first-out picks, invoices), `seed_stock.go` (opening balances, levels);
  `holidays.go`; `checkInvariants`; `--seed-size`; `s.seed()` kept as the wrapper; every anchor of
  section 3. Tests use `today = 2026-12-13`; fixed dates in old tests become `day(n)` helpers.
  Client: none. Done when: `TestSeedDeterministic`, `TestSeedInvariantsSmall`, `TestSeedAnchors`
  pass; all 21 old tests pass on the new seed; the four browser cases pass on it; the small seed
  has at most 600 rows in its largest table and seeds in under 1 s in the harness. Run:
  `-run 'TestSeed'`, then the whole `-short`. Must not: seed through `execute`, write `versions`
  rows in the seed, hash a password per person, build the open pipeline or the edge cases (H8).
- [x] K1 9d4539c2, 7d0d2186, f5f0de0d, e6b50c03, 5b6aa201 (B22 L1 opus, five steps, each green for me: gofmt, vet, go -short, build, lint; browser 11/11 per lane. Server 12488 -> 12273 lines. On klar-go: passwords, Problem, klar.Open + migrations, sessions + sign-in + Ctx.SignOut, Tenant {org}/{actor}, router, Idempotency-Key = command id, App.Upload 25 MiB, Config.Files, klar_audit (migrations 5, 6), lists on Ctx.Page/All 50/100. KLAR-GO GAP left: the scrolled ledger block (offset/limit + sum, over Ctx.Filter). Next: embed klar.List in Harbor's List, lookup onto Ctx.Filter, retire the Server type): server onto klar-go (BRIEF klar-go 3; one slice, no new feature; the orchestrator gives it when the next slice is a server slice anyway, never with the closing slice) [B21: klar-go lane found Harbor needs NO non-cookie auth (X-Harbor-Request = CSRF lock, replaced by klar-go SameSite/Origin; scope prefix {org}/{actor} checked in Config.Tenant; X-Harbor-Fault via c.R). Real K1 blockers: command id in the body must become the Idempotency-Key (and GET commands/{id} on klar_idempotency), 25 MiB multipart uploads vs the 1 MiB cap (same gap as Fleet), org-aware sign-in (Credentials gets email only: keep sign-in as an app route calling c.SignIn), /api/v1 prefix and klar error codes. Needs a klar-go multipart lane first.]
- [x] **H6 Client split, no new behaviour (opus).** 712ba0bf (B17 orchestrator: build, browser 4/4 alone; L7 Opus lane: Main 1780 -> 586, 14 modules, klar-lint 0 errors / same 29 warnings moved; pages without state take a config record, Context comes in H7). Goal: `Main.elm` is split along COMMON 1.15 and
  the app does exactly what it does today. Needs: H3. Client: `Main.elm` (under 600 lines),
  `Api.elm` (transport, `Failure`, `toProblem`, scoped paths, the write header), `Api/Records.elm`
  (today's record, action, detail types), `Command.elm` (the submit lifecycle: pending, lost
  acknowledgement, reconcile, same-id retry, late acknowledgement never overwrites newer input,
  drafts), `Ui.elm`, `Ui/ActionForm.elm` (today's editor, still text fields), `Page/SignIn.elm`,
  `Page/Home.elm`, `Page/List.elm`, `Page/Record.elm`, `Page/Process.elm`. Files: `src/**`. Done
  when: no Elm module over 800 lines; the build passes; klar-lint reports no new finding against
  the count before the slice (both counts in the report); the four browser cases pass with their
  assertions unchanged. Must not: add a screen, a route, a text or a behaviour; touch the server.
- [x] **H7 Client foundation: routes, context, settings, copy, test kit.** b1dda2b5 (B17 orchestrator: build, elm-test 20, go -short ok, browser 11/11 alone on a quiet machine (J14 and Switch demo user each failed once under load: watch); browser file and tests/ now in apps.json; L16 lane: Route per org, Context, Zone, Settings, NotFound/NoAccess, Copy in both languages, Switch demo user, klar-lint 0 warnings) Needs: H6. Client:
  `Route.elm` (fragment routes; every built screen and the generic kinds), `Context.elm`,
  `Api.toSubmission` and `Api.listUrl`, `Zone.elm` (offsets to `Time.customZone`),
  `Page/Settings.elm` (language, mode, density, theme; saved to the server and `localStorage`
  through the port), `Page/NotFound.elm`, `Page/NoAccess.elm`; navigation in six areas built from
  `Context.can`; the user menu with "Switch demo user"; `Copy.elm` + `Copy/Shell.elm` as functions
  in both languages; `public/boot.js`, `public/index.html`, `public/print.css` per COMMON;
  `elm.json` test dependencies, `tests/RouteTest.elm`, `tests/ApiTest.elm`, `tests/ZoneTest.elm`;
  `package.json` per COMMON 1.20; `scripts/lib-harbor.mjs` (section 9); the browser file rewritten
  on the helpers: C1, C2, C3, C10, C13 and J13-J16. SPEC "0 Build status" added. Done when:
  klar-lint 0 errors 0 warnings; 12 elm-test cases pass; J13-J16 pass (same assertions as today's
  four); C1-C3, C10, C13 pass; the document title changes with the route; an unknown address shows
  Not found and `#/harbor/audit` as Morgan shows No access; switching the demo user to Noor keeps
  the address. Must not: add other screens, change server rules.
- [x] **H8 Seed: a company with a history.** B19 orchestrator: d95344d0 (lean record documents, plan cut 1): TestSeedFullSizeAndTime PASS with six lanes running (seed under 15 s, file under 80 MB, every floor, invariants empty); go -short 17 s, browser 11/11. B18 orchestrator: fd9b6b16 + 66a83301 (gofmt, vet, go -short 22 s, browser 11/11): full seed 306 s -> 5.7 s, floors and invariants hold, 116 -> 94 MB; LEFT: 80 MB bar (plan cut 1: lean record data with readers on the columns).  ffdb94a1 (B16 orchestrator: gofmt, go vet, go -short ok, browser 4/4 alone; L20 lane: seed_pipeline.go (quotations in review/sent, open orders with reservations, shortage/late/quality/credit exceptions, planned deliveries on working days, purchases awaiting approval/placed, supplier invoices to match with variances and duplicates, open returns, installation work), Fjordbyen and Nordlys flagship requests, seed_edges.go (named edge cases, 250-line order), 5 tests incl. TestSeedQueuesHaveWork on Saturday and 25 Dec; left: seasonality/skews of section 3, Cove on its own stream, fullSeed tuning, Norwegian name tables, full-size run (TestSeedFullSizeAndTime written, not run), 35 deliveries per working day, reservations.line not written) Needs: H5. Server: the open pipeline in mid-states, B17 L5 lane: customer skew (top thirtieth carries 55 %), 3 % low credit limits, reservations.line written, 35 planned deliveries per working day over five days (TestSeedSkewsAndDeliveryWeek); go -short ok 30.8 s (orchestrator), browser 4/4 (lane). Left: the orchestrator`s idle-machine run of TestSeedFullSizeAndTime and tuning fullSeed from its row counts; then tick. B18 L1 lane: seed 305 s -> 12.7 s full (shared machine, GOMAXPROCS=4): prepared statements, projection computed in Go (projectedValues shared with project), secondary indexes dropped and rebuilt inside the seed transaction, set-based recomputeAllLevels (TestLevelsRebuildAllMatchesPairs), cached holidays and pools, no correlated NOT EXISTS; volumes: buffer stock in 2nd/3rd warehouse, 1 200 transfers, monthly counts, 1-6 sale lines, 2-6 purchase lines, audit chains per document (cap 30 000 full, 600 small); L6 overlap fixed (bookings counted from a working day); full run: movements 63 112, order_lines 32 132, audit 16 224, stock_levels 5 709, invariants empty; -short ok 17.4 s, browser 11/11. Left: 116 MB vs the 80 MB bar (records table 52 MB alone; needs a leaner record row: plan cut 1 with app code reading columns, or fewer columns/indexes). B18 L13 lane: 116 -> 94 MB (still over 80; seed 5.7 s): migration 4 drops indexes no query uses (records_query, the six partial records_kind_customer/supplier/owner/product/warehouse/category which SQLite never picks for `x=?`, movements_kind; EXPLAIN checked, records_customer kept for portals), searchText dedupes number/party already in the title, the full seed ends with VACUUM into 16 KB pages (rollback journal, then WAL again), quotations 2 500 -> 1 500 (plan cut 3); row floors hold (movements 63 079, order_lines 32 122, audit 16 130). Left ~14 MB: records 46 MB of content (orders data 7.7, shipments 6.3, stock 3.2, invoices 2.1 MB) and movements 18 MB with indexes; plan cut 4 (orders 9 000) saves 8 MB but breaks the audit (14 000 < 15 000) and order_lines floors, so it needs a leaner data JSON (cut 1 with column readers, shipments lines/allocations) instead. B19 L5 lane: done: plan cut 1, lean record documents (server/lean.go): the seed leaves out of `data` the keys the row holds (number, reference, sku, category, price, warehouse, product, currency, total, due, owner, order/receipt/purchase = parent, customer, supplier), order and purchase lines (order_lines, purchase_lines) and delivered shipments' lines and allocations (order lines, dispatch movements via movements_at), named in key `~`; getRecord/recordsWhere put them back (API shape unchanged, saves write whole), audit 'before' and order shortage read through getRecord/columns; default ledger reasons stored empty (movementReason). TestLeanSeedReadsAsWhole (every small-seed record reads identical to a whole seed, data -48 %). Full run 2 (shared machine, GOMAXPROCS=4, post-pass variant): size check passed, records 46 -> 29 MB, top-30 objects 76.6 MB (~77.6 MB file), floors met (movements 63 079, order_lines 32 122, audit 16 130, stock_levels 5 702), invariants empty, but 21.6 s of which the post-pass lean phase was 9.5 s; leaning then moved into seedRecord at insert (profile: leanData 12 % of a medium seed, the 9.5 s phase gone), not re-run at full size (two-run limit). go -short ok 13.5 s, browser 11/11. Left: the orchestrator's idle full run to confirm time < 15 s and the MB, then tick.
  the three pinned flagship requests, the edge cases, Cove Equipment on its own seed stream,
  seasonality and the skews of section 3, working-day dates, `fullSeed` numbers, the Norwegian
  name tables. Client: none. Done when: `TestSeedEdgeCases`, `TestSeedQueuesHaveWork` (every queue
  count of section 3 is over zero on a Saturday and on 25 December as `today`),
  `TestSeedDatesAreWorkingDays`, `TestSeedSecondOrganisationIsolated` pass; the earlier seed tests
  and the 21 old tests pass; `TestSeedFullSizeAndTime` is written (asserts the row floors, 15 s,
  80 MB, `checkInvariants` empty) and reported "not run"; the README lists each edge case by name.
  Run: `-run 'TestSeed'`. Must not: invent movements to reach a number (section 3), run the full
  seed.
- [x] **H9 dea65529 + b7105308 (B19: warehouse scope with TestStockListsScopedToWarehouses, SPEC 0.1; go -short 30 s, browser 10/11 under load (C3 sweep 23 s timeout), C3 green alone; price-lists/counts/policies lists come with their kinds, audit filters are H25). B19 orchestrator: dea65529 (gofmt, vet, go -short 23 s, build, elm-test 20, browser 11/11); LEFT: warehouse scoping of stock-levels/batches/movements for sam and ingrid, SPEC; price-lists/counts/policies lists come with their kinds.  B19 L19 lane: done, list.go (List/Page as klar-go, paged and scrolled), typed lists, stock-levels, batches, movements (offset/limit, sum), audit, lookup, export.csv for six kinds plus ledger lists, 7 H9 tests + TestLedgerBlocksAreStable, short suite, elm build/test, browser 11 pass; B19 L24 lane: done, warehouse scope (scopeWarehouses in list.go) on stock-levels, batches, movements and the two exports, TestStockListsScopedToWarehouses, SPEC 0.1 list contract, short suite green; left: kinds beyond resourceKinds (price-lists, counts, policies), audit filters (H25). Lists, lookup, export.** Needs: H7, H8. Server: `listSpec` + `paged` in `list.go`; the
  typed list routes of section 6 (one `listSpec` per kind from the projection table; stock levels,
  batches, movements as the scrolling list of section 6 with `scrollParams` and `sum`, audit);
  filters incl. the state flags and the time expressions; `P/lookup/{kind}`; streamed `export.csv`
  for orders and movements (`export.go`). Read first: COMMON 1.12 for the block parameter names
  (`offset`, `limit` if it names none). Client: `Api/Records.elm` reads `items` (the generic list
  page keeps working); `Api.scrollUrl` with the same names.
  Done when: the seven H9 tests pass; every typed list answers page 1 on the small seed with the
  contract of COMMON 1.12 (one table-driven test walks them); the C3 sweep still passes. Run:
  `-run 'TestList|TestSearch|TestLookup|TestExport'`. Must not: build list screens (H10 on).

### The flagship chain

- [x] 58bc0d3b + 1080a50a (B25 L5 opus: Customer page with tabs + AuditLog/Diff, CustomerForm with masks, rows, LeaveGuard, ConflictResolver on account fields, idempotent Try again; Main 792 -> 580; browser 17/17, go vet + go -short 15 s for me; elm-test 23 per lane; sites not merged per row in the resolver yet) (B23: server rules, exposure, customers list, credit card; LEFT: Page/Customer.elm tabs + AuditLog/Diff, Page/CustomerForm.elm Form.Spec/masks/LeaveGuard/ConflictResolver, Api/Sales.elm, Form.Check.roundTrip, browser C6, README bar numbers; Main.elm 792) **H10 The pattern: customers.** Goal: one list, detail and form done completely, for later
  slices to copy. Needs: H9. Server: customer actions `create`, `edit`, `set-sites`, `hold`,
  `release` with all rules (organisation number unique and valid, the site access structure and
  the `edit-site` text parser, exposure in the detail `view`); `P/customers/export.csv`. Client:
  `Api/Sales.elm`, `Page/Customers.elm` (`ServerList`, filters, query in the address with the loop
  guard, CSV link, empty state), `Page/Customer.elm` (tabs, `AuditLog` + `Diff` history),
  `Page/CustomerForm.elm` (`Form.Spec` with `rows` and masks, `LeaveGuard`, `ConflictResolver`),
  `Copy/Sales.elm`. Tests: the four H10 tests, `Form.Check.roundTrip`; browser C4 (on customers for
  now), C5, C6, C8, C12. Done when: those pass; the address carries search, sort, filter and page
  and survives reload; the count on screen equals the API total; the README has a "How a list,
  detail and form are built here" section of at most 40 lines naming the files to copy. Run:
  `-run 'TestCustomer|TestSiteAccess'`. Must not: generalise into a framework: later pages copy.
- [x] 92bfbeef (B25 L13 opus: Field type/currency/lookupKind on all 88 actions, checkFields reports every problem, Ui/TypedField.elm, text(en, nb) catalogue; go -short 13 s, browser 18/18 for me (fixed J13b's error filter to allow the sign-in 401 like the other cases); elm-test 27 per lane; quantity is NumberInput (KLAR GAP QuantityInput), min/max not filled yet) **H11 Typed action dialogs.** Goal: no person types minor units or ISO text again. Needs:
  H10. Server: `Field.type` declared for every field of the 88 actions (section 6); `text(en, nb)`
  for catalogue entries (old entries keep an empty Norwegian text until H33; every new one has
  both); validation collects all problems of a command. Client: `Ui/ActionForm.elm` with a control
  per type (`MoneyInput`, `DatePicker`, `DateTimePicker`, `NumberInput`, `QuantityInput`, `Select`
  with `P/lookup` server search, `TextArea`), wire encoding unchanged, server problems on the
  control with that key. Tests: the three H11 tests; elm-test for the wire encoding (4 cases);
  browser J13 updated to the new controls. Done when: those pass; the purchase `receive` dialog
  shows a quantity input and a warehouse select with a label; a dialog with two bad fields shows
  both messages at once. Run: `-run 'TestEveryField|TestAllProblems|TestNewCatalogue'`. Must not:
  change a command's wire format.
- [x] 662a2883 + 53ca1445 (B25 L30: Orders SavedViews (quick as a rule, in the model only until H24), History tab, why-late Drawer, StateMachine panel; browser 21/21, go -short 10 s for me; left for later: transfers in transit as supply, server-stored views (H24)) (B25 L22 opus: allocate (rule A), P/availability, order view with chain, quick filters + CSV, Page/Orders.elm, Page/Order.elm with tabs and Stepper; go -short 11 s, browser 20/20 for me; elm-test 31 per lane; LEFT: saved views on orders, History tab, why-late drawer, StateMachine side panel, transfers in transit as supply) **H12 Orders: list and workspace.** Needs: H11. Server: `availability` (section 5 A) and
  `P/availability`; the order detail `view` (lines with availability, chain counts, reservations,
  money with quoted and current margin); the order list's quick filters. Client: `Page/Orders.elm`
  (saved views kept in the model for now, quick filters, CSV link), `Page/Order.elm` (screen 9),
  `Availability.elm` (pure: labels and the summary), `Copy/Sales.elm`. Tests: the three H12 tests;
  elm-test (4 cases); browser: C4 moves to orders; C3's sweep opens the 250-line order and sees its
  last line after scrolling. Done when: those pass; the Beacon order of the J01 test shows three
  separate state badges and "80 reserved, 40 short"; the chain stepper's "Purchases" step selects
  the tab that lists them. Run: `-run 'TestAvailability|TestOrderView'`. Must not: add order entry
  or amendment (H27), bulk actions (H19).
- [x] c7916477 + 131b1c0d (B26 L10 + L22 opus; go -short 25 s, two files 26/26 for me; serverSearch add product, Tooltip sources, Mod+S, SplitButton, New quotation, margin %: prices/VAT/set-lines/edit-header/new-revision/create/view + 7 Go tests, Page/Quotations, Page/Quotation, Page/Lines, Lines + 6 elm-test, browser J2/C7/flagship/list in new browser-sales.test.mjs; go -short 13 s, browser 21/21 + 4/4 for me; left: "Add product" server search (Add line copies the last product), price-source Tooltip, Mod+S, SplitButton, margin column on the list, setViewParamNames on Orders/Quotations) **H13 Quotation workspace.** Goal: signature A on the quotation. Needs: H12. Server: `prices`
  resolution with the list's name on the line, VAT (section 3), quotation `create`, `edit-header`,
  `set-lines`, `new-revision`, the quotation `view` (lines, totals, availability), the under-floor
  warning. Client: `Page/Quotations.elm`, `Page/Quotation.elm`, `Page/Lines.elm` (the grid part:
  add product, grid, error summary, totals; written to be reused by H27), `Lines.elm` (pure
  arithmetic). Tests: the seven H13 tests; elm-test for `Lines` (6 cases); browser J2, C7 on
  "Save". Done when: those pass; the flagship numbers read 228 000,00 net, 57 000,00 VAT,
  285 000,00 to pay and 30,0 % in English and with Norwegian formatting in Norwegian; editing an
  approved quotation says it returns to draft before saving. Run:
  `-run 'TestPrice|TestSetLines|TestLineRounding|TestVat|TestDiscontinued|TestApprovedQuotation|TestAcceptedRevision'`.
  Must not: build approvals (H14) or the conflict replay (H27).
- [x] c7916477 + 74e98f4c (B27 L3: policies, evalRule, seats, ApprovalFlow panel, Revisions tab, Save SplitButton Mod+S; go -short 18 s, approval 2/2 + sales 5/5 alone for me) **H14 Approval steps, revisions, lost reasons.** Goal: the server half of signature C and
  its panel. Needs: H13. Server: the `policies` kind with the seeded policies, `policyFacts`,
  `evalRule`, steps and seats; `reject` and `decline` with a reason code (price, delivery date,
  chose competitor, no decision, other + text); the revisions routes. Client: the approval panel
  with `ApprovalFlow` on the quotation (approve and reject as typed forms), the Revisions tab
  (`Diff.fields`), the lost-reason column and saved view on the quotations list. Tests: the eight
  H14 tests; browser J1 up to "sent" (asserting the API state), C7 on "Request review". Done when:
  those pass; a 20 % discount quotation shows two steps with the names of the people who can
  decide; the preparer's Approve button is disabled with the reason. Run:
  `-run 'TestRule|TestPolic|TestPreparer|TestApprovalLimit|TestNoSeat|TestReject|TestRevisions'`.
  Must not: build the policy editor (H32).
- [x] ed508af3 (B27 L10: P/portal, portal-offer, portal-order projections, ask-change, Requests/Request/Portal pages; order Timeline not drawn (no events in the projection); go -short 13 s, portal 3/3 + browser 21/21 alone for me) **H15 Requests and the customer portal.** Needs: H14. Server: `P/portal`; quotation
  `ask-change`; the portal projections (never cost, margin, supplier, internal notes). Client:
  `Page/Requests.elm`, `Page/Request.elm` ("Prepare quotation"), `Page/Portal.elm` (home),
  `Page/PortalOffer.elm`, `Page/PortalOrder.elm`, the short portal navigation, `Copy/Portal.elm`.
  Tests: the three H15 tests; browser: J1 completed (Riley accepts at 390 px; one order, 80
  reserved), C14 as Riley. Done when: those pass; no portal answer contains the keys `cost`,
  `margin`, `supplier` or `notes` (the test walks every portal route as Riley); "Ask for a change"
  returns the quotation to draft with the text visible to Morgan. Run: `-run 'TestPortal'`. Must
  not: build the supplier portal (H40) or the comment threads (H26).
- [x] 64eb242e (B27 L16: checkWarehouseScope 403, batch view with affected counts, StockLevels/Batch/Ledger pages; J6 on the batch page (purchase receive comes with H17/H18); go -short 13 s, stock 3/3 alone for me, elm-test 39) **H16 Stock: levels, batches, ledger, warehouse scope.** Needs: H11. Server: the warehouse
  scope in `execute` for stock, receive, shipment, transfer and count actions (403 `forbidden`
  naming the warehouse) and in the stock lists; the batch `view` with running balance and the
  reservations and shipments a hold affects; the ledger's filtered `sum`;
  `P/stock-levels/export.csv`. Client: `Api/Stock.elm`, `Page/StockLevels.elm`, `Page/Batch.elm`
  (hold, split hold, release, adjust as typed `Form.Spec` dialogs), `Page/Ledger.elm`
  (`ServerList.initScrolling`), `Copy/Stock.elm`. Tests: the four H16 tests; browser: J6 (on the
  purchase `receive` dialog), a ledger check inside C4's pattern (scroll loads a second block, the
  filter sum equals the API), C15's CSV half on stock levels. Done when: those pass; holding a
  batch shows the affected count before confirming and the levels row changes without reload.
  Run: `-run 'TestWarehouseScope|TestHold|TestLedger'`.
- [x] 955289d7 (B28 L6: DataGrid line editing with set-lines, Lines/Receipts/Invoices/History tabs, J4 asserts Dock Pro not suggested (seed already skipped it); go -short 15 s, elm-test 42, supply 4/4 alone for me) 3e0f0230 (B27 L22: P/replenishment + create-purchases, purchase set-lines/submit/approve with policies, Replenishment/Purchases/Purchase pages; go -short 10 s, supply 2/2 alone for me; LEFT: in-page editing of a draft purchase's lines (server set-lines done), Receipts/Invoices/History tabs, seed reorder rows skip product 0 so Dock Pro is not suggested) **H17 Purchases with lines, and replenishment.** Goal: signature B without the offers. Needs:
  H14, H16. Server: purchases with `lines` (section 5 B; the one-line compatibility), purchase
  `set-lines` on a draft, `P/replenishment`, `create-purchases`, the purchase `view`. Client:
  `Api/Supply.elm`, `Page/Replenishment.elm`, `Page/Purchases.elm`, `Page/Purchase.elm` (lines,
  approval panel, states), `Copy/Supply.elm`. Tests: the five H17 tests; browser J4. Done when:
  those pass; the J01 and J02 Go tests pass unchanged; the footer sum of the selected suggestions
  equals the created purchases' totals; a suggestion list with nothing below its point shows the
  empty state (asserted with a product-filter that has none). Run:
  `-run 'TestReplenishment|TestCreatePurchases|TestPurchaseOver|TestOneLinePurchase'`. Must not:
  build suppliers or requests for offers (H30).
- [x] 98275ec8 (B29 L7: receiving desk screen 16, receive-lines with quarantined damaged batch, evidence, over-receipt reason, P/receiving + P/scan, DataGrid.onRemove here and in the H17 line editor; go -short 32 s, receiving 3/3, browser 21/21 alone for me) **H18 Receiving desk.** Goal: signature F, the receiving half. Needs: H17. Server:
  `receive-lines`, the over-receipt tolerance, evidence required when damaged, `P/receiving`,
  `P/scan`. Client: `Page/Receiving.elm` (screen 16), `Scan.elm` (pure: apply a code to lines,
  count unknown and over-quantity codes). Tests: the five H18 tests; elm-test for `Scan` (3 cases);
  browser J5, J6 repeated on the desk. Done when: those pass; after posting, focus is on the list
  and the next purchase is selected; at 390 px the desk has no sideways scroll outside the grid's
  own container. Run: `-run 'TestReceive|TestOverReceipt|TestDamaged|TestScan'`.
- [x] a7f8dd63 (after d5860f93 and 0986469b; the pick quantities are a Table, not a DataGrid) **H19 Deliveries: list, board, picking, print.** Goal: signature F, the picking half. Needs:
  H16, H12. Read first: the shipment functions in `server/delivery.go`. Server: order `release`
  and the bulk plan `release-to-warehouse`, the `delivery` group number, `start-pick`, `picks` and
  `short` on `pack`, `P/shipments/board`, `P/shipments/pick`, `P/deliveries/{number}/commands`.
  Client: `Api/Delivery.elm`, `Page/Shipments.elm`, `Page/ShipmentBoard.elm` (`Kanban`,
  `ContextMenu`), `Page/Shipment.elm` (pick grid, scan), `Page/PickList.elm`, `Page/Print.elm`
  (quotation, delivery note, pick list; the counterpart's language), the bulk bar on Orders. Tests:
  the five H19 tests; elm-test for the print language; browser J7, C15's print half. Done when:
  those pass; the old shipment tests pass unchanged; the delivery note under print media has no
  navigation and shows the batch numbers; a board move of a group with a held batch changes no
  shipment. Run: `-run 'TestRelease|TestPick|TestShortPick|TestDeliveryGroup|TestHeldBatch'`. Must
  not: rewrite the per-shipment actions.
- [x] 94e738b3 (after 0986469b) **H20 Invoices and the three-way match.** Goal: signature E. Needs: H18. Server: supplier
  invoice lines and charges, the `matching` settings record and `GET P/settings/matching`, the
  per-line match with reason codes, `dispute`, `accept-variance`, `void-duplicate`, the invoice
  `view`, the bulk plan `create-invoices`, `P/invoices/export.csv`. Client: `Api/Finance.elm`,
  `Page/Invoices.elm`, `Page/Invoice.elm`, `Page/Matching.elm` (`WorkQueue`, header `Compare`,
  line table), the "To invoice" bulk action on Orders, `Copy/Finance.elm`. Tests: the eight H20
  tests; browser J8, J11. Done when: those pass; the old invoice tests pass (their code strings as
  renamed in H2); after each decision the queue selects the next invoice and focus is in the detail
  pane; a six-line invoice with one variance tones exactly that line. Run:
  `-run 'TestMatch|TestUnordered|TestAcceptVariance|TestVoid|TestSettlement|TestCreateInvoices'`.

### Bar completion

- [x] e88dbeec **H21 Live company and notifications.** Needs: H20. Server: `ticker.go` and `simulateStep`,
  the `system` member and role, the `pinned` rule, `P/changes`, notification rows. Client: polling
  in `Main` (visible tab only), the "Live" mark with pause, the bell with `Indicator.count`,
  `Popover` + `NotificationCenter`, refresh of the open page by kind with `Remote.refresh` /
  `ServerList.refresh`. Tests: the five H21 tests; browser C16. Done when: those pass; a refresh
  from polling never moves focus or closes a dialog (C16 holds a dialog open across two polls);
  300 steps leave the three flagship chains unchanged; the bell shows the unread number the
  API gives and one fewer after a notification is opened. Run:
  `-run 'TestSimulate|TestTicker|TestSystem|TestChanges|TestNotifications'`.
- [x] 0a04c449 **H22 Dashboards by role.** Needs: H21. Server: `P/dashboard/{tile}` for every tile and chart
  of the table in screen 2 (one function per tile in `dashboard.go` and `dashboard_charts.go`,
  each using the same `listSpec` filter as the list it opens). Client: `Api/Reports.elm`,
  `Page/Home.elm` rebuilt (the role picks its row of the table), `Copy/Reports.elm`. Tests: the
  three H22 tests (`TestDashboardTilesMatchLists` walks every tile of every role); browser J10.
  Done when: those pass; every tile is a link whose list shows the tile's number as its total; no
  role has fewer than four tiles and two charts. Run: `-run 'TestDashboard|TestAtRisk'`. Must not:
  add a tile that has no list.
- [x] 27f0a4bd **H23 Reports: sales, delivery, receivables.** Needs: H22. Server: the three report routes
  (one query each for series and rows). Client: `Page/ReportSales.elm`, `Page/ReportDelivery.elm`,
  `Page/ReportReceivables.elm`. Tests: the three H23 tests; browser J9. Done when: those pass; each
  report's footer equals its headline to the minor unit; the receivables total equals the sum of
  open customer invoices and the exposure rule uses the same query.
  Run: `-run 'TestReport'`.
- [x] 67d1e13b **H24 Search, palette, shortcuts, saved views.** Needs: H12. Server: `P/search`,
  `P/views/{list}` with seeded shared views. Client: `CommandPalette` with remote sections and
  recents, `ShortcutHelp`, the shortcut list of section 7, `Page/Search.elm`, saved views wired to
  the server on the four lists (stock levels and invoices only if built). Tests: the two H24
  tests; browser C11. Done when: those pass; typing in a field never triggers a global shortcut;
  the palette lists only screens the role has. Run: `-run 'TestSearch|TestSavedViews'`.
- [x] **H25 40d65df9 Administration: people, permission matrix, audit log.** Needs: H24. Server: membership
  `invite`, `set-limit`, `set-warehouses`, `P/permissions`, the audit list's filters,
  `P/audit/export.csv`. Client: `Api/Admin.elm`, `Page/People.elm` (table, `Modal`, `Transfer`,
  `PermissionMatrix`), `Page/Audit.elm`, `Copy/Admin.elm`. Tests: the four H25 tests; browser J12,
  C8 extended (Ellis, Riley). Done when: those pass; deactivating a member ends that member's
  session at once (asserted through a second API session); the matrix shows 12 roles and no
  `system`. Run: `-run 'TestInvite|TestPermissionsMatrix|TestAudit'`.

### Extension

- [x] **H26 64096ae0 My work and discussion.** Needs: H25. Server: `P/work`, the bulk plan `approve`, the
  `comments` table and routes, the seeded comments, the notification for a shared comment. Client:
  `Page/Work.elm` (`WorkQueue`, keys, "Already decided"), the Discussion tab on the order and
  quotation workspaces and on the two portal pages (`CommentThread`). Tests: the four H26 tests;
  browser J17, C11 extended to My work. Done when: those pass; Riley's API never returns an
  internal comment; the first shared post asks for confirmation naming the customer. Run:
  `-run 'TestWork|TestAlreadyDecided|TestInternalComments|TestSharedComment'`.
- [x] **H27 cee3f6a9 Order entry, amendment, credit hold.** (No `Page/OrderNew.elm`: the short form is on the
  order list and the lines are entered on the draft; J3 uses two sessions of Morgan, since only
  sales may write lines.) Goal: signature G. Needs: H26. Server:
  `create-direct`, `copy`, `amend-lines`, the credit rule at `confirm`, `release-credit`, the
  `exc:credit` flag and the finance work item. Client: `Page/OrderNew.elm` (reusing
  `Page/Lines.elm`), "Copy to new order" and "Amend lines" on the order, the credit-hold banner and
  release form, `Lines.replay` with the conflict alert on both grids. Tests: the five H27 tests;
  elm-test for `Lines.replay` (4 cases); browser J18, J3. Done when: those pass; the J01 test still
  passes (Beacon is under its limit); a repeat order from "Copy to new order" is confirmed with
  five presses or fewer after the page opens (the browser case counts them). Run:
  `-run 'TestConfirmOverCredit|TestReleaseCredit|TestAmend|TestCopyOrder'`.
- [x] **H28 aab349ec Catalogue.** Needs: H12. Server: `P/categories`, product `create`, `edit`,
  `discontinue`, `set-substitutes`, `set-reorder`, the product `view` (stock per warehouse, prices
  with history, open demand and supply, 12-month movements). Client: `Api/Catalog.elm`,
  `Page/Products.elm` (`Splitter` + `Tree`), `Page/Product.elm`, `Page/ProductForm.elm`. Tests: the
  three H28 tests, `Form.Check.roundTrip`; browser: inside C4's pattern a catalogue check (choose a
  category, the count equals the API, the deep link keeps it) and C5's pattern on the product
  form. Done when: those pass; a discontinued product cannot be added to a quotation and the error
  summary says why. Run: `-run 'TestCategory|TestProduct'`.
- [x] **H29 069ab694 Schedule (opus).** (Built with `P/schedule` and `P/schedule/backlog` in place of `P/bookings...`, which is the generic list of the kind; the backlog holds installations and work whose booking was cancelled, not all work items.) Goal: signature D. Needs: H19. Server: `P/bookings`,
  `P/bookings/backlog`, `book` with the new rules, `rebook`, `unbook`, the holiday rule,
  utilisation. Client: `Page/Schedule.elm` (screen 43: backlog, `TimeGrid` with resources, spans,
  pending drafts, create gesture, refusal handling, mini `Calendar`, resource `MultiSelect`,
  utilisation), the "Schedule..." dialog with the clock-change rule. Tests: the six H29 tests
  (and the changed `capacity` assertion); elm-test for the dialog's clock-change check (2 cases);
  browser J19. Done when: those pass; a refused move leaves the API unchanged and the event back
  in place; the grid shows 09:00 for a 09:00 Oslo booking on both sides of the March clock change.
  Fallback if a gesture cannot be driven in the browser test: assert through the keyboard path
  only and record it in FINDINGS. Run: `-run 'TestRebook|TestBooking|TestSuperseded|TestBacklog'`.
- [x] **H30 b09a67eb Suppliers and requests for offers.** (One request record with an `invited` list, not one per supplier; the request the order command `rfq` makes is still read.) Goal: the rest of signature B. Needs: H17. Server:
  supplier `create`, `edit`, the supplier `view` (on-time by month, lead time), rfqs `create`,
  `invite`, `award`, landed cost, `P/products/{id}/offers`, the bulk plan `place-purchases`.
  Client: `Page/Suppliers.elm`, `Page/Supplier.elm`, `Page/SupplierForm.elm`, `Page/Rfqs.elm`,
  `Page/Rfq.elm` (`Compare`), the purchase order print document and "Preview order". Tests: the
  four H30 tests, `Form.Check.roundTrip`; browser J20. Done when: those pass; the cheapest late
  offer cannot be awarded and says why; awarding adds lines to that supplier's draft purchase.
  Run: `-run 'TestOffer|TestAward|TestLateOffer|TestSupplierOnTime'`.
- [x] **H31 941510d5 Returns, credit notes, incidents.** Needs: H20. Server: return `set-dispositions`
  (restock posts a `return` movement into a `pending inspection` batch, scrap posts none and
  closes the quantity, replace adds an order line, credit prepares the credit note), credits
  `create` from an invoice with the credit policy step, incidents `create`, `resolve` with the
  hold view. Client: `Page/Returns.elm`, `Page/Return.elm`, `Page/ReturnNew.elm` (three `Spec.step`
  steps with `Spec.rows`), `Page/Incidents.elm`, `Page/Incident.elm`, "Create credit note" on the
  invoice, the invoice and credit note print documents. Tests: the four H31 tests; browser J21.
  Done when: those pass; the existing return tests pass; Jamie's navigation has Returns,
  Incidents, Stock and her dashboard; a credit over the invoice is refused on its field. Run:
  `-run 'TestReturn|TestCredit|TestIncident'`.
- [x] **H32 c9a09775 Approval policy editor and settings.** Goal: the UI half of signature C. Needs: H25.
  (Ledger's tail slice S28, bank rules, has the same shape: conditions, an outcome, a priority
  order with `Sortable`. H32 is kept because its server half, H14, is core and already enforced;
  the editor only makes the seeded policies editable.)
  Server: policy `create`, `edit`, `enable`, `disable`, `reorder`, `P/policies/count`,
  `PUT P/settings/matching`, the outbox list. Client: `Page/Policies.elm` (`RuleBuilder` with the
  fields of the facts table, `Rule.withOperators`, `matchCount`, `Sortable`, `Rule.describe` in the
  list), `Page/Integrations.elm` (outbox list with a drawer of named fields, the matching tolerance
  form). Tests: the three H32 tests; browser J22. Done when: those pass; a rule with an operator
  outside the Go list cannot be built in the UI; Taylor sees the policies read-only. Run:
  `-run 'TestUnknownOperator|TestPolicyCount|TestMatchingSettings'`.

### Closing

- [x] **H33 6099192a Norwegian everywhere.** Needs: the core. Server: both languages for the 88 old
  catalogue entries and every message. Client: read every `Copy` module for word-for-word English
  and fix it. Browser: C9, and J1's first half in Norwegian and dark. Done when:
  `TestNorwegianMessages` and `TestCatalogueHasBothLanguages` pass; C9 passes; `grep` finds no
  string literal with a space inside `Page/` views outside `Copy` (the lane reports the grep it
  used). Run: `-run 'TestNorwegian|TestCatalogue'`.
  Built with one string that carries both languages through the domain code (`server/language.go`) and is
  resolved in the answer. What the grep still finds in `Page/` are state codes, CSS lengths and field ids.
- [x] **H34 77c558ee Dark, density, keyboard, accessibility.** Needs: H33. Work: C10 on ten routes, C11
  extended to the grid, receiving and the board; `checkPage` clean on all built routes in dark
  and compact; 200 % zoom and 390 px sweep; focus after every route change and after every dialog;
  fix what the sweep finds. Done when: C3 passes in four combinations (light/dark x
  normal/compact); the lane lists every fix and every Klar finding in FINDINGS.md.
  The sweep is `scripts/browser-quality.test.mjs`; the fixes and findings are under "H34 notes" in FINDINGS.md.
- [x] **H35 e020ac93 Performance and hardening.** Needs: H34. Work: `scripts/perf.mjs` (COMMON 2.6 plus the
  budgets of section 6), `TestDefaultListsUseIndexes`, `TestListBudgets`,
  `TestCommandBudgetOnFullSeed`, `TestEveryRouteIsHitByATest`, embedded static files (COMMON 1.16),
  body limits. The lane writes the three full-seed tests and reports them "not run"; the
  orchestrator runs them and `perf.mjs` on an idle machine, with coverage, and files what fails as
  a line under "Discovered". Done when: `TestEveryRouteIsHitByATest` passes; `go vet` is clean;
  `go build` output runs from another directory with only the database beside it (one manual run,
  in the report); the README has the table ready for the measured numbers.
  Run on a machine with other builds, not idle: the three full-seed tests and perf.mjs passed there; the numbers are in the README.
- [x] **H36 c0bf6bea Measure against the bar and close gaps (opus).** Needs: H35. Work: fill section 11's
  table with measured numbers; every "partial" in SPEC "0 Build status" is finished or removed
  from the navigation; "Start the tour again" (section 7); README guided tour (the demo of section
  1, only the steps whose slice is built, with exact names and numbers from the seed), demo users,
  deploy paragraph; `COVERAGE.md` rewritten against this plan; `FINDINGS.md` final;
  `ACCOUNTING.json` regenerated (`node scripts/accounting.mjs`); the distinct Klar module count;
  browser J0. Done when: J0 passes; section 11 holds or each miss is listed with its reason at the
  top of the README.
  Done: J0 in `browser-tour`; misses at the top of the README (main.js, the short tests never timed idle, H42).

### Tail (optional, in this order, only before the closing rule applies; H42 only when H37-H41 are done)

- [x] **H37 b3184578 Price lists.** Signature H. Needs: H28. Server: `price_versions`, `set-prices`,
  `adjust`, `request-approval`, `approve`, publish at start and in the ticker,
  `P/price-lists/{id}/prices`. Client: `Page/PriceList.elm`. Tests: the four H37 tests; browser
  J23 (edit two cells and adjust +4 % on a category, request approval, Noor approves, an old
  quotation keeps its price). Done when: those pass.
  Built as a record kind `price-changes` with `price_change_lines` in place of `price_versions`, so
  number, history, approval and My work come as for every other record; published at start and every
  minute. Pages: `#/price-lists/{id}` and `#/price-changes/{id}`.
- [x] **H38 6ae1ae1d Cycle counts.** Signature I. Needs: H16. Server: the `counts` kind and its six actions.
  Client: `Page/Counts.elm`, `Page/Count.elm`. Tests: the five H38 tests; browser J24. Done when:
  those pass; Sam never sees an expected quantity on an open count (asserted on the page text and
  on the API answer).
  Built with the lines in `count_lines`, not on the record, so no generic answer can show them; the
  ledger is read up to the moment a line was counted. Blind until posted, also in a recount.
- [x] **H39 503f4175 Transfers and allocation.** Needs: H18, H28. Server: reservations `move` and `release`
  (reason required, one transaction, both orders' flags recomputed, an audit row on both), the
  automatic allocation order (promise date, then order date) stated in the product `view`. Client:
  a typed "Transfer" form on a stock-level row and the product Stock tab (from, to, quantity,
  transit days and arrival date from `lanes`); "Release" and "Move reservation to..." on the
  product's Demand and supply tab. Tests: the two H39 tests; browser J25. Done when: those pass;
  `checkInvariants` is empty after a move.
  Built as `products.transfer`, `orders.release-reservation` and `orders.move-reservation` (the last
  two planner and manager), with one dialog "Release or move" on the product.
- [x] **H40 14e2e1c1 Supplier portal.** Needs: H30, H15. Server: `P/portal` for the supplier role,
  `report-delay` with a new date (raises the order exception `supplier delay` and a work item for
  the buyer). Client: the supplier's portal home, answer a request for offers (money and date
  form), acknowledge a purchase, report a delay. Tests: the two H40 tests; browser J26. Done when:
  those pass; no supplier portal answer contains another supplier's record or the keys `margin`
  or `notes` (`TestSupplierPortalScope` walks every portal route as the supplier user); a
  reported delay shows on the order as the exception `supplier delay` and as a work item for
  the buyer (asserted through the API).
  Built on the addresses staff use (`/rfqs/{id}`, `/purchases/{id}`): a supplier gets its own page there.
  `delay` stays for the buyer and the simulator, `report-delay` is the supplier's.
- [x] **H41 95923b27 Recovery plan.** Needs: H30, H27. Server: `P/orders/{id}/recovery`, the two seeded
  wrong proposals. Client: `Page/Recovery.elm`. Tests: the two H41 tests and the existing AI
  tests; browser J27. Done when: those pass; the banner "no model is called" is on the screen.
  Built with one plan per order line; the suggestions are worked out on reading, and a rejection is kept as
  a `proposals` record. Options that cannot be done are listed under the comparison with the reason.
- [x] **H42 816e44b1 Price import.** Last of the plan: Fleet F30 is the main CSV import among the ten apps,
  so this one adds least. Needs: H37, and H38-H41 `[x]`. Server: mapping, number format, `exclude-rows`, a
  20 000-row test. Client: `Page/ImportPrices.elm` (five `Form` steps). Tests:
  `TestImportMappingAndAmbiguousNumbers`; browser J28. Done when: those pass; the 20 000-row
  test is skipped with `-short` and reported "not run"; an excluded row is not in the API
  after the import; an ambiguous number (`1.234`) is refused on its row until the number
  format is chosen.
  Done: J28 in `browser-import`; `TestImportMappingAndAmbiguousNumbers`; the 20 000-row test ran green (2 s to check, 8 s to commit) and is skipped with `-short`. The approval policies of a price change hold for an import too.

### Discovered

(lanes add lines here: a gap found, as a proposed slice)

## 11. Definition of done

Measured at three points: the end of the core (H1-H25 and the closing slices), with the extension
(H26-H32), and with the tail.

| | Bar (COMMON 2.2) | Core + closing | With the extension | With the tail |
|---|---|---|---|---|
| Routed screens (rows of section 4) | 24+ | 37 | 51 | 55 |
| Application code | 18 000+ | 24 000+: Elm 12 000+, Go 8 500+, Go tests 3 500+ (seed name tables not counted) | 31 000+ | 35 000+ |
| Seed | 50 000+ largest, 120 000+ total | `movements` 70 000+ (never under 60 000), about 240 000 rows, 15 s, 80 MB; small seed about 4 000 rows, at most 600 in the largest table, under 1 s | the same | the same |
| Roles, permissions, demo users | 4+, 12+, 6+ | 12 roles (and `system`), 16 hand-written + 100+ action permissions, 14 demo users (and one in Cove), six per-record rules | the same | the same |
| Go tests | 60+, 70 % coverage, every route hit | 135 (129 + 6 closing) | 164 | 180 |
| `go test -short`, idle machine | 20 s | 20 s, by the template harness | the same | the same |
| elm-test | 15+ | 30+ | 40+ | 40+ |
| Browser cases | 22+ | 32: C1-C16, J0, J1, J2, J4-J16; in four files, each under 4 minutes alone and the four together under 6 (COMMON 4.2) | 39 | 45 |
| Forms on `Klar.Form` | 4, one with rows, one multi-step | customer (rows), quotation header, settlement and the typed action forms | + product, supplier, order entry, new return (multi-step) | + price import (multi-step) |
| Languages | both, server too | both; action catalogue in both (H33) | | |
| Speed | COMMON 2.6 | plus the Harbor budgets of section 6 | | |
| Lint and limits | klar-lint 0/0, 800/600 lines, `main.js` 3.5 MB | the same (if `main.js` passes 3.5 MB, report it; do not drop screens for it) | | |
| Measured 24 Dec 2026, H1-H42 | | screens 55; Elm 51 590, Go 23 478, Go tests 9 754 lines; 220 Go tests, 83 % after H36; seed 198 000 rows, `movements` 63 079, 6.6 s; elm-test 74; browser 116 cases in 30 files; 102 Klar modules | | misses: `main.js` 8.0 MB; `go test -short` 26-51 s under load, never timed idle |
| Documents | README, SPEC, FINDINGS | README with demo users, guided tour, "Against the bar", deploy, the two owner notes; SPEC "0 Build status"; FINDINGS; COVERAGE against this plan; ACCOUNTING regenerated | | |

The multi-step form of the bar (COMMON 2.3 item 5) arrives with H31; if the extension stops before
it, the README names that miss.

And the product checks: nobody types minor units, ISO dates or record ids anywhere; every list has
typed columns; a document's availability never promises the same unit twice
(`TestAvailabilityIsCumulativeAcrossLinesAndOrders`); a purchase holds several lines;
`checkInvariants` returns nothing after the seed and after 300 ticker steps; every dashboard tile
equals the total of the list it opens; the flagship journey (J1, J4, J5, J7, J8) runs start to end
in the browser.

## 12. Risks and cut lines

Capacity, stated plainly: the core and the closing are 29 lane-runs, the extension 7 more, the tail
6 more. The expected capacity is 25-35 lane-runs, so the core and closing are likely, most of the
extension is possible, and the tail is there only if runs are left over. The order is by value, so
stopping after any slice from H20 on leaves a coherent product. Nothing from the old plan's
processes, knowledge and assistant screens is built.

Most likely to go wrong for an unattended lane:

1. **H1 breaks dense Go while moving it.** The files are written compactly and the rules are
   subtle. Guard: H1 changes no rule and no string; the 21 tests must pass before and after; a
   lane that cannot get them green stops, reports, and leaves the tree compiling.
2. **The new seed breaks the old tests** (they depend on ids, quantities and texts). Guard: the
   anchor table of section 3, `TestSeedAnchors`, and H5's rule to read the tests first; H5 builds
   no pipeline and no edge cases, so its only job is "same behaviour on a generated seed".
3. **The seed generator writes an inconsistent history.** Guard: `checkInvariants` in the seed test
   from the first run; chains built by construction (section 3); no invented movements.
4. **Database size or seed time over budget.** Guard: the lane does not tune by guessing; the
   orchestrator measures and applies the stated cuts in order.
5. **Four connections and immediate transactions change the concurrency test.** Guard: H2 runs it
   with `-count=20`; if it fails, keep one connection and say so in the README.
6. **The Main.elm split loses the command lifecycle** (lost acknowledgement, late acknowledgement,
   drafts). Guard: H6 is an opus slice with no new behaviour, gated by today's four browser cases
   unchanged.
7. **Purchases with lines break the J01 and J02 tests.** Guard: the one-line compatibility of
   section 5 B and `TestOneLinePurchaseKeepsOldKeys`; H17's Done-when names the old tests.
8. **Picking by line turns into a rewrite of the shipment engine.** Guard: shipments stay one order
   line each; the delivery group is only a number; H19 must not change the per-shipment actions.
9. **DataGrid as a document editor** (row identity for new rows, product column, problems from the
   server). Guard: client ids `new-<n>`; the product is chosen outside the grid; the one problem
   pattern of section 5 A, built once in `Page/Lines.elm` and copied.
10. **Gestures and paste in a browser test** (TimeGrid, DataGrid). Guard: the keyboard paths and
    the fallbacks named in H29 and J2.
11. **Lanes copying the generic page instead of building typed screens.** Guard: H10 is the pattern
    and the README names the files to copy.
12. **The ticker disturbs a demo or a test.** Guard: the `pinned` flag; tests and browser cases run
    without `--simulate` except C16.
13. **Go tests slow down as they grow.** Guard: the template harness of H1; `-run` while working.

Cut order inside the tiers if a slice must shrink (each cut leaves a coherent product; a cut screen
leaves the navigation): (1) the tail, last first; (2) H32's integrations page, then the policy
editor (policies stay seeded and enforced); (3) H31's incidents, then returns (the actions stay on
the generic page); (4) H30's requests for offers (purchases still work), then the supplier pages;
(5) H29 the schedule (bookings stay on the generic page); (6) H28 the catalogue screens (products
are reached through lookups and stay on the generic page); (7) H27's amendment, then order entry;
(8) H26's discussion, then My work (approvals stay on the documents); (9) in the core: the pick
list screen, the delivery report, saved views on three of the four lists.

Never cut: the reconciliation invariants and their tests; server-side permissions and the six
per-record rules; cumulative availability; purchases with lines; the flagship chain quotation,
approval, order, purchase, receipt, delivery, invoice in the browser; typed inputs (no minor
units); both languages; C1-C16; the audit trail on every command; lost-acknowledgement recovery;
"no placeholder" (COMMON 2.4).


## 13. Library shortfalls (owner, 14 Dec)

Where a Klar component does not reach what this plan asks for (a missing feature, a bug, an
awkward API, a doc that misleads), the library is to be improved; the fallback named in this
plan is a way to keep the slice moving, not the end state. Follow COMMON.md 3.3 "Library
shortfalls": mark the workaround `-- KLAR GAP: <what>`, write it in FINDINGS.md and the report,
and replace it when the library change arrives. This holds for gaps this plan did not foresee
too. The closing slice lists every `KLAR GAP` still in the app and why.
