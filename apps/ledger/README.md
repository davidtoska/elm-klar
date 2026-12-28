# Ledger

A demo application for a small company's accounting and invoicing, built with Elm, Klar,
Go (`net/http`) and SQLite (`modernc.org/sqlite`). It is a consumer of Klar: the Elm
client imports only public `Klar.*` modules. The product description is in
[SPEC.md](SPEC.md); friction found in Klar is in [FINDINGS.md](FINDINGS.md).

## Run

From `apps/ledger` (Go 1.26+ or the repository's bundled Go, see `../../scripts/lib/go.mjs`):

```sh
npm run build          # elm make --optimize into public/main.js
node scripts/run.mjs   # go run ./server --demo, on http://127.0.0.1:8801
node scripts/run.mjs --port 0   # a free port; the address is printed on startup
```

Flags of the server (`go run ./server`): `--port` (default 8801, 0 picks one), `--host`
(loopback only), `--db` (default `data/ledger.sqlite`, never reset by startup), `--public`
(serve the client from this directory; without it the binary serves the files embedded by `public/embed.go`, so one file is the whole application), `--demo` (seed the demo company when the database has no users), and:

- `--seed-size empty|small|full` (default `full`): how much `--demo` seeds. `empty` holds the
  users, the chart and the periods and no documents (for the empty states); `small` is a
  twenty-fifth of `full` (the tests use it); `full` is the volume
  under "Demo data".
- `--clock 2026-12-13T09:00:00+01:00`: the server's clock starts at this RFC 3339 time and runs on
  from there; the seed's "today" is its day in Oslo. Refused without `--demo`. The browser tests
  pass a fixed clock so no case depends on the day it runs.
- `--simulate` (needs `--demo`; `npm start` gives it) makes one event per `--simulate-interval` (default 8 s): a customer pays an open invoice (60 %), a web-shop order is issued (20 %), a card purchase lands on the bank (15 %), the day's rates arrive (5 %); `ticker.go`.

## Test

```sh
npm test               # go test ./server (temporary databases; the tests of the full seed need one to two minutes, `-short` skips them)
node scripts/perf.mjs  # the budgets of "Against the bar" over HTTP on the full seed (--small, --no-fail)
npm run test:browser   # the 27 browser files one after the other (179 cases, about ten minutes); needs Chrome or Edge
                       # one alone: node --test scripts/browser-demo.test.mjs
npm run test:elm       # elm-test --offline: routes, decoders, every form (Check.roundTrip), VAT vectors, totals, texts of the log
npm run verify         # build + go test + elm-test + browser cases
```

## Demo users

Authentication is a demo facility: PBKDF2-SHA256 hashes, an HttpOnly SameSite=Strict cookie,
no production identity. The passwords below are synthetic.

| Email | Role | Password |
| --- | --- | --- |
| ingrid.admin@ledger.example | admin | `ledger-admin-1` |
| henrik.admin@ledger.example | admin | `ledger-admin-2` |
| kari.controller@ledger.example | controller | `ledger-controller-1` |
| jonas.controller@ledger.example | controller | `ledger-controller-2` |
| anna.accountant@ledger.example | accountant | `ledger-accountant-1` |
| ola.accountant@ledger.example | accountant | `ledger-accountant-2` |
| sara.sales@ledger.example | sales | `ledger-sales-1` |
| vera.auditor@ledger.example | auditor (read only) | `ledger-auditor-1` |
| rolf.former@ledger.example | accountant, deactivated (cannot sign in) | `ledger-accountant-3` |
| tone.former@ledger.example | sales, deactivated (cannot sign in) | `ledger-sales-2` |

With `--demo` the user menu has "Switch demo user": it signs in as another demo user without a
password (`POST /api/demo-session`). Without `--demo` that route and `GET /api/demo-users` do not exist.

## Guided tour

Five minutes, in the order `scripts/browser-demo.test.mjs` (J14) walks it in English and in Norwegian. Start with
`npm run build && go run ./server --demo --seed-size small --clock 2026-12-13T09:00:00+01:00 --db data/tour.sqlite` to see
the numbers named here (`npm start` runs the full company with simulated events, so its numbers move).

1. Sign in as Anna Berg (accountant). The dashboard shows cash, receivables with the overdue part, VAT payable for
   the open term, 14 bank lines to reconcile and a cash forecast of eight weeks.
2. Bank accounts, then Reconcile (or `g b`): "Accept 9 exact matches" names the count and the sum, and 5 lines are
   left. Leave "Bank charges" and press `j`: the next line pays two invoices, `m` accepts. For Telenor press `c`,
   account 6900, VAT code 1 (or `m`: a bank rule proposes it). The next equals a payment registered by hand: "In
   ledger"; `m` links it and posts nothing.
3. Journal, New journal entry (`g j`, `n`): copy "Example to paste" into the grid, choose EUR, remove the last
   credit, "Balance on last line", post with Mod+Enter. The entry page shows NOK beside EUR.
4. Invoices, New invoice for `C-00007` (Germany, EUR): two products, VAT code 52 "Export, zero-rated", a discount,
   issue. The number and the KID appear; the print view is in English, as the customer is.
5. Profit and loss: a revenue amount opens the account ledger of the period, a line opens the entry, the entry the
   invoice. Choose Budget as the comparison to read the variance per account.
6. VAT terms, 2026-T5: the return by code, the reconciliation box at 0, the lines behind code 3.
7. Periods, 2026-11: one item of the checklist fails (the bank charges). Book it to 7770 from the workbench, come
   back, request the close. As Kari Hansen (controller) approve it. An entry dated in November is now refused, and the
   message names the period.
8. Settings: Norwegian and dark. The invoice still prints light and in English.

Then try, as other roles: Sara Dahl (sales) sends reminders and sees no bank or journal; Vera Lund (auditor) reads
everything and changes nothing; Ingrid Solheim (admin) edits roles, users and the company.

## Deploy

`npm run build`, then `go build -o ledger ./server`: one file with the client inside. Run it as
`./ledger --db /path/ledger.sqlite` behind a proxy that ends TLS (it binds to a loopback address only). Without
`--demo` nothing is seeded and the demo routes do not exist. The database is one SQLite file in WAL mode: back it
up with `sqlite3 ledger.sqlite ".backup copy.sqlite"`. Migrations run at start. This is an example
application: it has not been certified for bookkeeping under any law.

**Before the first start on a database from before 27 December 2026, stop the server and copy the file** (`ledger.sqlite`, and the
`-wal` and `-shm` files beside it when they are there). Migration 29 moves the preferences, the saved views and the notifications into
klar-go's tables and drops the application's own; an older build cannot open the file afterwards.

## Demo data

`--demo` seeds an empty database deterministically (relative to the day it is run; S17). Every
document is posted through the cores the handlers call: invoices through `issueCore`, payments
through a bank line and `matchCore`, purchases, rent, salaries, bank fees and the opening balance as
bank lines matched with kind `entry`, transfers to the savings account as a transfer part. So every
seeded bank account reconciles to a difference of 0, and a month before last month holds no open
bank line. Small seed: 25 customers, 60 invoices (3 drafts, credit notes, EUR and USD invoices),
about 400 bank lines, about 1 400 journal lines. Full seed: 1 200 customers, 16 000 invoices, 24
months of purchases (600 a month) and payroll; `TestSeedFullVolumes` logs seconds and megabytes
and fails above 15 s / 80 MB (run it without `-short`). Costs follow each month's revenue: goods
about 65 %, payroll about 17 %, other operating cost about 10.5 %, result about 6 %. There is no
stock accounting: purchases are expensed on 4300. Customers have a payment habit (early, on time,
late, very late, chronic); 85 % of payments carry the KID, 10 % the invoice number, 5 % nothing.
Opening balance: 6 000 000 NOK (small), 30 000 000 NOK (full) paid in as share capital.
Edge cases: a complimentary invoice of 0 (100 % discount, paid on issue), an open invoice that fell due
yesterday, entry `JE-000240` (a payroll allocation of 240 lines, posted when the journal reaches that
number), two deactivated users. Partial indexes: `journal_lines(customer_id)`, `journal_lines(vat_code, entry_date)`,
`invoices(kid)`, `bank_transactions(kid)`. The seed's time and size are under "Against the bar". Full counts: 136 400 journal lines, 49 900
entries, 17 500 invoices, 38 900 invoice lines, 28 000 bank lines.
Delete `data/ledger.sqlite*` to start over.

State around today (both sizes): every month before last month is closed (a direct, checked
status change until S21), last month and this month are open, none is waiting for approval.
14 bank lines are open: last month's "Bank charges" of -350.00, then nine KID lines with exact
amounts, one line that pays both open invoices of `C-00005`, one Telenor line, one line equal to a
payment registered by hand yesterday, and one overpayment of 500.00. Three payments are
registered by hand (in the ledger, not on the statement).

Customer edge cases by number (seed text is English): `C-00001` has a 120-character name,
`C-00002` is "Bjørnsgård Sjømat & Fiskeri AS", `C-00003` "O'Brien Marine Ltd", `C-00004`
is `=SUM(A1:A9) Shipping AS` with no email or VAT number, so the CSV export shows the guard
(`'=SUM...`), `C-00005` has two open invoices that one bank line pays, `C-00006` holds an
advance (credit balance), `C-00007` is "Hansa Schiffsausrüstung GmbH" (Germany, EUR, English) and
`C-00008` pays in USD. A journal entry with the memo `=SUM(A1:A9) correction` exists. The
deactivated user is Rolf Moen.

## Against the bar

Measured on 24 December 2026 on a machine that other builds kept 35 to 70 % busy, so the times are
upper bounds. `node scripts/perf.mjs` prints the whole table.

| Measure | Bar | Now |
| --- | --- | --- |
| Go tests; coverage; `-short` | 142; 70 %; 20 s idle | 234; 78.6 % (S34); 21 to 45 s |
| Every API route called by a test | all | 165 of 165 answered, not only refused (`TestEveryRouteIsHitByATest`, `klartest.Hits`); each also as each of the five roles (`TestEveryRouteForEveryRole`) |
| elm-test; browser cases | 35; 37 | 218; 161 in 26 files (one of them a `todo` that waits for the library) |
| Lines of code | 30 000 | Elm 45 700, Go 24 500 of which 7 400 tests |
| Full seed | 15 s, 80 MB | 11 to 13 s with the machine half busy, up to 25 s when other builds fill it; 51.1 MB |
| Start on an existing database | 2 s | 0.15 s |
| Page 1 of any list; last page and search | 100 ms; 250 ms | 2 to 11 ms; 1 to 58 ms |
| Bank account ledger, page 1; suggestions for a line | 100 ms | 13 ms; 45 to 78 ms |
| Dashboard tiles | 300 ms | 1 to 57 ms, the close tile 157 ms |
| Reports | 150 ms | trial balance, profit and loss, balance sheet 9 ms; VAT terms 34 ms; aged balances 94 ms, 158 ms when other builds fill the machine |
| `main.js` | 3.5 MB | **6.7 MB** (1.07 MB with gzip); 4.4 MB of it is Klar |
| klar-lint; Elm module; Go file | 0; 800; 600 lines | 0 (2 checked by hand); 797; under 600 |

The seed took 107 to 124 s before S34 and 22 to 32 s after its first part, side by side with the 11 to 13 s of today. It
runs in the connection's own transaction (`seed_speed.go`): settings, sequences and period balances are remembered
in memory and written once, journal lines go in a hundred at a time, and the plain indexes of the seven largest
tables are built after the bulk. 1.17 million statements became 0.4 million. The cores are the ones the handlers call.
Migration 27 lets the reports read their amounts from an index alone; a statement reads the stored balances of the
periods that are over and the lines of the last one (`movementsThrough`, held to the lines by `TestMovementsEqualLines`), and the aged report joins lines and documents in Go (it is half the time of the SQL join).

## Client layout

`src/Main.elm` (session, shell, settings), `src/Pages.elm` (the list and detail pages and what each asked of Main), `src/Route.elm` (path routes),
`src/Context.elm`, `src/Navigation.elm`, `src/Page/*.elm` (one module per screen), `src/Transport.elm`
(the one module that sends; the library's `Klar.Api` makes the requests, reads the answers and keeps the
`Idempotency-Key`s), `src/Api.elm` (the upload, and a problem told outside a form) and `src/Api/*.elm` (types and decoders per area), `src/Copy.elm` and `src/Copy/*.elm`
(texts as functions, English and Norwegian), `src/Ui.elm` (helpers). Every form is a
`Klar.Form.Spec` form: client rules first, then the server's 422 messages put on the fields they name,
a 409 shows the server's version in a `ConflictResolver` (`Ledger.Merge`: a form lists each of its fields once in `parts`, and
an Elm test per form fails when one is missing), and a write that got no answer is retried
with the same Idempotency-Key as long as it is the same body to the same address (a press that sets a state, and a dialog that is opened again,
take new keys: `Ui.writeAnew`, `Klar.Api.newKeys`). Preferences (language, mode, density) are stored with
`Settings.encodePreferences` in `localStorage` (`ledger.preferences`, written through the `savePreferences` port) and per user on the server
(`PUT /api/preferences` of klar-go, returned by `GET /api/session`), so a new sign-in in another browser starts
in the person's language. A session that ends under the person's hands keeps the page and its draft for that person; for anybody else, and after a
sign-out or a demo switch, `Main` starts with empty pages and drops the answers that were asked for before.

## API shape

JSON under `/api`. Lists answer `{items, total, page, pageSize}` and accept `page`,
`pageSize` (at most 200), `sort`, `dir`, `q` and per-list filters (see `server/*.go`). An unknown
sort key, direction, page, date or filter value (`/api/invoices?status=void`) is a 422 that names
the parameter, never an empty list. Messages are in the language stored with the person's preferences;
before one is stored, `Accept-Language` decides (`nb`, `no`, `nn` are Norwegian, anything else English).
An entry keeps one text, `memo`. When the server wrote it ("Reversal of JE-000504: ..."), the answer carries the Norwegian
in `memoNb`; `server/memo.go` holds the words, also for the CSV files and for a search in Norwegian.
Every POST, PUT and DELETE (except sign-in) needs `Content-Type: application/json` and an
`Idempotency-Key`; a repeat with the same key and body returns the stored answer and writes
nothing. Every change writes a `klar_audit` row in the same transaction.
Errors are `{code, message, fields}` with a message per field name on 422.

## History

Notes of the slices, as they were written when each was built. Where they differ, the sections above and SPEC.md hold.

Status (slice S3, run B5): the client follows COMMON 1.13 and 1.15 for its frame. Addresses are
real paths (`/journal/12`, `/invoices?status=issued`), the four lists (accounts, journal,
customers, invoices) keep their query in the address and survive a reload, an unknown address shows
Not found inside the shell, and a route the role may not open shows No access. Built screens:
sign-in, dashboard, accounts, journal, customers, invoices (five filters), periods (close
workflow), audit log (controllers), settings, and the pages of run B3 (account, customer,
journal entry, new entry, invoice). Invoices (S12, run B18): the list has four tiles from
`/api/invoices/summary`, five filters in the address and the bulk "Issue drafts" over the rows
ticked or over "Select all N matching" (a confirmation, then a per-invoice result); the invoice
page draws its actions from `Ledger.Actions` (a disabled action stays focusable and a tooltip says
why), a read-only status diagram (`StateMachine`), a confirmation before issue that lists the
posting, and a payment modal with the bank account (`bankAccountId`, an active 19xx account; the
operating account 1920 by default); the print document is `/print/invoice/:id`. Browser cases for
invoices (issue, actions, payment, C4 on the list, tiles and bulk, print, J4 credit) are in
`scripts/browser-invoices.test.mjs`. The journal entry page is `Page.JournalEntry` since S10; the new entry is the `DataGrid` page `Page.JournalNew` since S11, with `Ledger.Vat` and `Ledger.Balance`. Customers (S7) are the reference: list with saved views and the server CSV, detail page
with tabs, tiles, chart, statement, history and notes in place, form with the leave guard. Browser cases
C1, C2, C3, C4, C6, C7, C9, C10 and C12 and the two S7 customer cases run in `scripts/browser.test.mjs`. SPEC.md says what is built.

Bank III (S16): parts of kind `entry` (account, VAT code, memo; gross, split by `expandVat`), `advance` (customer_advance 2900, the rest of an overpayment) and `transfer` (score 40; one entry between two bank accounts, both lines matched; unmatch reverses it and frees both), a foreign-currency invoice paid in NOK within 10 % of the day's rate (`payCoreFx`: the bank side is what arrived, the difference goes to fx_gain/fx_loss; suggestion carries `impliedRatePpm`), parts that name an invoice number or account code (`resolveTyped`), `q` on bank lines and invoices also finds an amount, `GET /api/journal/:id` names its bank line. Client: dialogs `c` `s` `f` in `Page.ReconcileDialog`, pure `Ledger.SplitParts`. Go: match_parts.go, 7 new tests (`match_parts_test.go`); `scripts/browser-parts.test.mjs` 1 case (J7).

Bank II (S15): `/bank/reconcile/:account`, the workbench. Migration 13: `bank_matches` (kinds `payment`, `existing`; one row backfilled for every legacy line with a payment) and `payments.reversed_entry_id`. `match.go` scores 100/95/90/85/80/70 (same currency only, 12-invoice bound); `matchCore` posts payments on the line's own bank account or links an existing entry (posts nothing); unmatch reverses the payment with a mirror entry dated like the original (needs an open period) and leaves the payment row marked; ignore/restore; accept-exact and batch undo. API: `GET /api/bank/transactions/:id`, `.../suggestions`, `GET /api/bank/exact?account=`, `POST .../match|unmatch|ignore|restore`, `POST /api/bank/transactions/accept-exact`, `POST /api/bank/batches/:id/undo`, `POST /api/bank/imports/:id/commit` with `acceptExact`; `GET /api/bank/transactions?suggest=1` adds the best badge per open line. The old one-step `.../reconcile` is gone. 12 Go tests, `scripts/browser-reconcile.test.mjs` 3 cases (J5).

Bank I (S14): `/bank` (accounts with the four figures of the bank identity, imports) and `/bank/import` (three steps: file, columns, review). Migration 12: `bank_accounts` (three NOK accounts), `bank_imports` (the staged file is kept until commit or discard; an import that was left waits in the list of `/bank` with Continue, which opens `/bank/import/:id`, and Discard), `bank_import_rows`, and on `bank_transactions` the columns account, import, KID, counterparty, fingerprint, status, version (earlier lines get the operating account, a `legacy-<id>` fingerprint and status `matched` where a payment is linked). API: `GET /api/bank/accounts`, `GET /api/bank/transactions` (account, status, direction, import, q), `GET /api/bank/imports`, `GET /api/bank/imports/:id`, `POST /api/bank/imports` (multipart `file` and `bankAccountId`, 5 MiB, 20 000 rows, `Upload`), `PUT .../mapping`, `POST .../commit`, `POST .../discard`, `GET /api/bank/sample.csv?variant=utf8|cp1252|iso`. `csvparse.go` guesses the character set (UTF-8 or Windows-1252), the preamble, separator, date format, decimal mark and columns; a duplicate is found by a fingerprint of account, date, amount, text, reference and the ordinal among equal lines of the file. `scripts/browser-bank.test.mjs` 3 cases (J6). `POST /api/bank/{id}/reconcile` moved to `/api/bank/transactions/{id}/reconcile`.

Invoice editor (S13, run B19): `/invoices/new` and `/invoices/:id/edit` (`Page.InvoiceEditor`, form in `Page.InvoiceForm`), products (`GET /api/products`, migration 11, 30 seeded at small and 320 at full), line discount, unit, product, account and VAT code on draft lines, the VAT default (the product's code for Norway, 52 outside), `warnings`, sales users edit only their own drafts (403 `notYours`) and cannot set account or VAT code. `scripts/browser-editor.test.mjs` 3 cases (J3, sales view, C6 on a draft). `Page.Invoice` split (`InvoiceParts`, `InvoiceForms`).

Bills (S26, S27): migration 21 `bills`, `bill_lines`, `bill_approvals`; migration 22 the approval threshold, KID and paid amount, `bill_payments` and the bank match kind `bill_payment`. `bills.go` (list, form, CSV, summary), `bill_approval.go` (rounds, steps, `POST /api/bills/:id/submit|approve|reject|void|reverse`, `POST /api/bills/bulk/approve`), `bill_payments.go` (`POST /:id/payments`, the bank match and its undo, suggestions: 90 for the KID, 60 for the amount and the supplier's name). In the small seed every second domestic goods purchase is a bill paid from its bank line, five bills are unpaid (one overdue) and six await approval, one at each step of two. The ticker lets a bill arrive now and then (at most eight wait).

Shell (S24): `Frame.elm` owns the command palette (Mod+K; navigation, actions, a remote section from `/api/search`, recents), the shortcut help (`?`, Mod+/), the `g` sequences, `/` and `n` on lists, the bell (`Indicator.count` with `aria-describedby`, `Popover` + `NotificationCenter`), the Live mark with pause, and the `/notifications` and `/search` pages; `Ledger/Chrome.elm` and `Ledger/Content.elm` draw the shell. On `/journal/new` only Mod keys are listened to. A session that ends keeps the page and its draft for the same person (C13). `scripts/browser-shell.test.mjs` 7 cases (C11, J12 x2, search page, C13, bell, Live pause).

After two testers with every role (25 Dec, FINDINGS.md has the lessons): a refusal outside a form shows its reasons (`Klar.Api.read`, `Api.explain`); a sales user is offered Edit, Delete and Issue on her own drafts only, and the server refuses issuing another person's draft (403 `notYours`); in the reconciliation `u` undoes the last thing done (a match, a batch or an ignored line), the keys are off without `bank.reconcile`, and at 390 px a tapped line brings its details into view; only the next period in turn is offered for closing (`next` in `GET /api/periods`); the company's invoice terms, a supplier's payment days and a customer's currency fill new documents; an address of a missing record shows one page with a way back (`PagesMissing.elm`). Go: `server/qa_test.go`, 8 tests; Elm: `tests/CopyTest.elm`; the browser cases carry the finding's id in their name or a comment.

Filters in the address: every filter and view of a page stands in its address, survives a reload and is left with Back (also `/bank/reconcile/1?status=matched`, `/periods?status=closed`, `/admin/rates?currency=USD`, `/customers/5?tab=statement&from=2026-12-01`). `Page.ListKit` has the helpers: `choice` reads a value a page knows, `newDays` and `showDays` tie a period field to its two days, of which one may stand alone, and `newPeriod` is `newDays` for a report, which needs both; a period turned around is never asked for. An answer for a period, a day or a side that is left behind is dropped. The print pages share `Page.PrintKit` (the button, and a table frame that scrolls on a phone and is gone on paper). Browser cases in `browser-filters` and `browser-narrow`.

Repair and catch-up 2 (RB, B26 L25): the journal and the customer list use the filter bar (`ServerList.viewFilterBar`, `viewSavedViews`): the filters are the bar's rule, kept in the address as `rule=` (an old address such as `/journal?source=manual` still opens the list with that filter on, `Page.ListFilters`), the server still takes one plain parameter per filter, and a saved view keeps the rule and the table query (the `ruleOf`/`filtersOf` copies and the page-owned filter controls are gone; views saved earlier with author or number parameters lose those). `Page.Invoices` asks again when a filter changes (it kept the old rows, as the journal did). An invoice for a customer outside Norway gets VAT code 52 on its lines in the editor (a product's own code no longer wins). A refused posting names the period ("The period 2026-11 is closed."). `scripts/browser-demo.test.mjs` walks steps 1-7 of the demo script in one run (the seed's German customer is `C-00007`, not `K-000007`; the `g` chords and `n` wait for S24, so the nav links and buttons are used); `browser-journal.test.mjs` and `browser-invoices.test.mjs` have the filter cases.

Budget per account (S24b, 17 Dec): migration 19 `budgets` (fiscal year, version) and `budget_lines` (four quarter amounts per postable income or cost account, NOK minor units, positive in the account's own direction). `GET /api/budgets/:year` (also `current`), `GET /api/budgets/:year/proposal?basis=actuals|budget` (writes nothing; actuals are rounded to whole 1 000 NOK), `PUT /api/budgets/:year` (`account.manage`; version, 409 `conflict` with the current budget, 422 `lines.N.account`, replaces the lines in one transaction, audited). `monthBudget` spreads a quarter over its months by largest remainder; `GET /api/reports/profit-loss?compare=budget` (and its CSV) needs whole months (422 on `compare`); the page therefore shows any other range with the comparison None. The seed (`budget.go`, last in `seedAll`) gives last year and this year a line per postable income and cost account (that year's actuals times 0.92-1.08 per account; this year's is last year's actuals times 1.06), next year none. The pages `/budget` and `/budget/:year` are `Page/Budget.elm` (two `Klar.Budget` sheets), `Ledger/Budget.elm` (pure, 8 elm-test cases), `Api/Budget.elm`, `Copy/Budget.elm`. Go: `TestBudgetPutReplacesAndBumpsVersion`, `TestBudgetStaleVersionIs409`, `TestBudgetRefusesBalanceSheetAccount`, `TestBudgetMonthsSumToQuarter`, `TestProfitLossAgainstBudget`; `scripts/browser-budget.test.mjs` 4 cases (T0, the empty year, Vera read-only). The plan names account 3000 in T0; 3000 is a header in this chart, so the cases use 3100.

Suppliers (S25, 17 Dec; second lane added the filter bar and saved views, the default-account `Select` and the `ConflictResolver`, browser-suppliers 5 cases; the supplier page has its bills and their history, no tabs): migration 20 `suppliers` and `journal_lines.supplier_id` with its partial index. `GET /api/suppliers` (search, sort, `country`, `active`), `/export.csv`, `GET /:id`, `POST` and `PUT /:id` (`supplier.manage`; version and 409 with the current record; bank account number MOD11 with weights 5 4 3 2 7 6 5 4 3 2, organisation number MOD11 and unique for Norway, default account an active expense or asset account, default VAT code a known one). The seed (`seed_suppliers.go`) has 12 suppliers at the small size and 400 at the full one; the first 22 are the vendors the seed already pays by bank line. Pages `/suppliers`, `/suppliers/:id`, `/suppliers/new`, `/suppliers/:id/edit`. Go: `TestSupplierBankAccountMod11`, `TestSuppliersListEditAndExport`; `scripts/browser-suppliers.test.mjs` 3 cases. Left: tabs on the supplier page.

VAT (S20): migration 14 `vat_returns` (a row only once a term is filed); `GET /api/vat/terms`, `/api/vat/terms/:term`, `/api/vat/terms/:term/lines?code=`, `POST /api/vat/terms/:term/file` (`vat.file`; the settlement entry is dated today, source `vat`, one line per VAT account against 2740; 409 `vatTermFiled` for a coded posting into a filed term); the pages are `/reports/vat` and `/reports/vat/:term`. Go: `vat_terms.go`, `vat_api.go`, `TestVatTermsAndDueDates`, `TestVatReturnEqualsVatAccounts`, `TestVatFileLocksTerm`, `TestVatSettlementIsDatedToday`, `TestVatReverseChargeNetsToZero`; `scripts/browser-vat.test.mjs` 2 cases (J9). The seed (`seed_vat.go`, before `closePeriods`) files every term before the last ended one, the settlement dated four days before the due date, and pays it through a matched bank line on the due date (`paid_entry_id` set); `/print/vat/:term` is the print document. `TestSeedFilesEarlierTerms`; `browser-vat` 3 cases.

Corrected VAT return (S32): migration 23 `vat_return_versions` (one row per filed revision: rows, payable, the amount it settled, its entry and payment), `vat_returns.revision` and `reopen_reason`; `POST /api/vat/terms/:term/reopen` (`vat.file`, reason required) and the same `/file` afterwards (`server/vat_correction.go`). A bank line pays a term when it equals what the unpaid revisions sum to. Reopening the accounting period is a separate right (`periods.reopen`): a late entry needs both.

Bank rules (S28): migration 24 `bank_rules`; `server/bank_rules.go` (the whitelist of the rule's JSON, `matches`, CRUD, `/order`, `/test`, `/draft?line=`), `bank_rules_apply.go` (a savepoint per line; `POST /api/bank/rules/apply` and the commit of an import), `seed_rules.go` (12 rules). Client `Page/BankRules.elm`, `Page/BankRuleForm.elm`. Go: `TestRuleShapeWhitelist`, `TestRuleCrudOrderAndRoles`, `TestRuleSuggestsAndCounts`, `TestRuleAutoApply`, `TestRuleRefusedPostingLeavesLineOpen`; `scripts/browser-rules.test.mjs` 4 cases (T2).

Payment runs (S36): migration 28 (`payment_runs`, `payment_run_items`); `server/payment_runs.go` (`GET /api/payment-runs`, `/payable`, `/{id}`, `/{id}/remittance.csv`; `POST /api/payment-runs`, `/{id}/cancel`), `paymentRunCore` shared with the seed (PR-000001 with two bills); client `Page/PaymentRuns.elm` and `Page/PaymentRun.elm`, held by `Page/Setup.elm`. Tests: `payment_runs_test.go`, `scripts/browser-payruns.test.mjs` (4 cases, five roles).

Reminders and aged balances (S29): migration 25 (`reminders`, `reminder_runs`, `invoices.fees`, `credited_amount`, `outstanding` and the hold, `company.reminder_fee` and `reminder_fee_max`); `server/reminders.go`, `server/aged.go`, `seed_reminders.go`. Client `Page/Reminders.elm`, `Page/Aged.elm`, `Page/SalesPrint.elm` (both letters), `Page/InvoiceReminders.elm` (the card of the invoice page). Go: `TestAgedEqualsControlAccount`, `TestReminderTimingAndFee`, `TestReminderCancel`, `TestHoldExcludesFromRun`; `scripts/browser-reminders.test.mjs` 5 cases (T3).

Languages, dark, narrow and keys (S33): `scripts/browser-language.test.mjs` opens every built route in Norwegian, dark and compact and fails on any English text of `src/Copy`; it refuses every form in Norwegian, pays an invoice in Norwegian and dark (J11), reconciles and closes with keys only (J12), and checks that six dialogs give the focus back. `scripts/browser-narrow.test.mjs` opens 42 routes at 390 px. `TestNorwegianMessages` has one refused request in each of sixteen places.

Credit notes by line, refunds, advances, write-offs (S30): migration 26 (`invoice_lines.credits_line_id`, `payments.kind`, status `written_off`); `server/credit.go`, and `settleCore` in `payments.go`, which every payment, refund and advance goes through. Client `Page/CreditNote.elm` (the three steps, held by `Page/Setup.elm`), `Page/InvoiceMoney.elm` (one modal with three forms). Go: `TestPartialCreditNote`, `TestCreditBeyondRemainingIs422`, `TestRefundAfterCreditOfPaidInvoice`, `TestApplyAdvance`, `TestWriteOffPostsLossAndVat`, `TestWrittenOffKeepsItsBankMatch`; `scripts/browser-credit.test.mjs` 4 cases (T4).

Products, company, rates (S31): `server/setup.go` (`POST/PUT /api/products`, `PUT /api/company`, all audited with the changed fields; `GET /api/company` and `/api/meta` now carry `billApprovalThreshold`), `GET /api/rates` stops at today. Client `Page/Products.elm`, `Page/Company.elm`, `Page/Rates.elm`; `Page/Setup.elm` holds them and the user and role pages as one page of `Pages`. Browser: `scripts/browser-setup.test.mjs`.

Live data (S23): migration 18 `notifications`, moved by migration 29 into klar-go's `klar_notifications`; `ticker.go` (`simulateStep`, run by `--simulate`; actor "System", a deactivated user made on first use; fresh invoices spared 10 minutes; at 20 open bank lines it issues an invoice instead), `notify.go` (who is told what, through `klar.Notify`; `GET /api/changes?since=`, which also says `unread` and `newestNotification`; klar-go serves the inbox itself: `GET /api/notifications`, `POST .../read` and `.../dismiss` with `{ids}`, own rows only; notifications from period close request/approve/reject, bank import commit, VAT filing, payments, card lines and a daily "became overdue" step), `search.go` (at most 10 hits per kind, kinds by permission, amounts match; bank lines added). Client: `Ledger/Live.elm` polls `/api/changes` every 10 s while the tab is visible and `Pages` refreshes the dashboard tiles and the invoice list (the Live mark of S24 pauses it). Go: `live_test.go`; `scripts/browser-live.test.mjs` 3 cases (C16 cash tile, focus in the search field, payment modal).
Administration (S22): migration 16 `role_permissions` (filled from the Go map; `roleHas` reads a cache that `PUT /api/roles` reloads, so a change takes effect on the next request); `GET/POST /api/users`, `PUT /api/users/:id`, `POST .../deactivate|activate|password` (`user.manage`; 409 `self`, `lastAdmin`; a save of a user names the `version` it was made from, a digest of name, email and role, and is a 409 with the current user when someone else saved in between, which the dialog settles field by field), `GET/PUT /api/roles` (`role.manage`; the admin keeps every permission; a save names the `version` it was made from, a digest of the matrix, and is a 409 with the current one when someone else saved in between), `PUT /api/session/profile`, `POST /api/session/password`, `GET /api/audit/export.csv`; audit rows carry `changes` (the customer edit writes field diffs). Go: `admin.go`, `TestUsersLastAdmin`, `TestRolePermissionsTakeEffect`, `TestOwnPasswordChange`, `TestOwnPasswordEndsTheOtherSessions`, `TestAuditListFilters`; a new password or a deactivation ends the person's sessions (the browser that changed its own password stays signed in); `scripts/browser-admin.test.mjs` (C8, roles, users, a user two people edit, profile, audit drawer). Dashboard: the "Close status" card (`GET /api/reports/dashboard/close`) and a "For you" close entry that links the period waiting for you.

Period close (S21): migration 15 (`close_snapshot`, `reopened_count`, `version`, `period_approvals`); `GET /api/periods/:id`, `/api/periods/:id/checklist`, `POST .../request-close|approve-close|reject-close|reopen` (`period_close.go`; checklist of bank lines, drafts, balance, suspense, receivables tie, earlier periods, VAT term as a warning; 409 `noApprover`, `checklistFailed`, `laterClosed`; four eyes and a seat in the pool for approve and reject); the seed closes through `closeCore` and writes the approvals; the pages are `/periods` (label links) and `/periods/:id` (`Page/Period.elm`: Accordion checklist, ApprovalFlow, totals at close). Six close tests in `period_close_test.go`, `browser-close.test.mjs` (J8). The journal entry page links its period.

Statements (S19): `GET /api/reports/trial-balance|profit-loss|balance-sheet` (each with `/export.csv`) read journal lines in base currency over a range (`from`, `to`; `at` and `compare=none|previous|lastYear|lastMonth`), the pages are `/reports/trial-balance`, `/reports/profit-loss`, `/reports/balance-sheet` and the print view `/print/report/trial-balance`; every amount links to the account ledger of the same range. Go: `statements.go`, `TestTrialBalanceBalances`, `TestProfitLossCompare`, `TestBalanceSheetEquation`, `TestDrillDownSumsAgree`; `scripts/browser-statements.test.mjs` 4 cases (J10, same period last year, Balanced in each seeded year and the print view, navigation by role). The journal entry page now links its source to the invoice.

Dashboard (S18): `/` shows six tiles, four charts and a "For you" card, each from its own endpoint `GET /api/reports/dashboard/:tile` (cash, receivables, vat, result, bank, invoiced, revenue-costs, aged, cash-forecast, cost-classes, for-you); `GET /api/invoices?dueFrom=&dueTo=` lists the open invoices of one bar of the aged chart. Go: `dashboard.go`, `TestDashboardTiles`, `TestCashForecast`, `TestDashboardOnEmptyCompany`; `scripts/browser-dashboard.test.mjs` 4 cases (tiles and a bar click, one tile failing alone, Sara, J13 empty company).
