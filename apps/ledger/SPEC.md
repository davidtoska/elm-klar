# Ledger: specification

Rewritten in slice S3 (run B5, 14 Dec 2026) from the plan `.autobuild/apps/ledger.md`. The plan
is the source for slices; this file says what is built (the screen table) and what the product
is. Where the two differ, the plan wins and this file names the difference.

Ledger is the accounting and invoicing system of one company, **Fjordvik Handel AS** (a fictional
Bergen wholesaler of marine equipment). It is a consumer of Klar: the Elm client uses only
public `Klar.*` modules, the server is Go `net/http` with SQLite (`modernc.org/sqlite`). Base
currency is NOK. Amounts are integer minor units plus a currency code, never a float. All data is
synthetic and the seed text is English.

## 1. Product

Sales invoices and credit notes, a bank feed reconciled against them, a general ledger with
manual journal entries, the Norwegian VAT return per two-month term, monthly period close with a
second approver, and three statements (trial balance, profit and loss, balance sheet) with
drill-down to the voucher. The tail adds supplier bills, bank rules, reminders and a budget per
account. Kept from the first version: the double-entry rules, issue posts receivables, revenue and
VAT, a close needs a second person, the six journeys below.

Rules that hold today (server): an entry needs two or more lines and equal debit and credit; a
closed or closing period refuses postings; reversal posts a mirror entry; issuing assigns the
number and posts; a credit note takes back units of chosen lines of an issued or paid invoice, at most what is left of each; a payment may not
exceed the outstanding amount; a stale `revision` on an account, customer or draft invoice is 409.

Journeys: (1) post a foreign-currency entry and fix a validation error on a line; (2) draft,
issue and pay an invoice in parts; (3) match a bank line to an invoice; (4) request, approve and
then be refused a posting into the closed period; (5) reverse a wrong entry and read the audit
log; (6) read the dashboard, VAT and aged receivables as a viewer who cannot change anything.

## 2. Roles and permissions

Five roles (admin, controller, accountant, sales, auditor) and 30 named permissions in one Go map
(`server/permissions.go`), as in plan section 2 (built in S4, 14 Dec 2026). A route names the
permission it needs in the route table (`server/routes.go`); the client hides what the session's
permissions do not allow and the server decides (403 `forbidden`). Nine demo users, one of them
deactivated (README). `viewer` became `auditor` in migration 3.
A route the role may not open shows the No access page and names the permission. The address of a form (new, edit, credit note)
asks for the permission of its write, the others for the one that reads (`Navigation.requires`).

## 3. Domain model (built)

`users`, `sessions`, `audit_log`, `idempotency`, `counters`; `accounts` (tree), `periods`
(`open`, `closing`, `closed`), `journal_entries` and `journal_lines` (entry currency and
rate in ppm, base-currency amounts on the lines), `customers`, `invoices` and `invoice_lines`
(kind, status, VAT per line in basis points), `payments`, `bank_transactions`. The end-state
tables, migrations and invariants are in plan section 3; `revision` became `version` in S4 (migration 3).

S8 (migration 7, 2026-12-15): `accounts` gained `name_nb`, `vat_code` and `system_key` (12 system
accounts, unique; 409 `systemAccount` on deactivate or header); the chart has 112 accounts in two languages
(`server/seed_chart.go`); `vat_codes` (13 rows; the 13th, `7`, is input without deduction); `periods.fiscal_year`;
`journal_lines` gained `entry_date`, `vat_code`, `vat_base`, `generated`, `customer_id` (set on receivables
lines by the document postings); `period_balances` is kept by `postEntry`, which also creates a missing month
(`ensurePeriod`). `GET /api/meta` returns the chart, VAT codes, roles and today; `GET /api/accounts/tree?at=`
balances at a date; `GET /api/accounts/:id/lines` (+ `/export.csv`) takes only from, to, dir, customer, page,
pageSize (sort or q is 422) and answers opening, closing, debit, credit and a running balance per row.


## 4. Screens

State per screen: `built`, `partial: what is missing`, `planned (slice)`. Everything is `built` as of 24 December 2026 (S35).

| Route | Screen | State |
|---|---|---|
| `/sign-in` (any address while signed out) | Sign in | built (the nine demo users, a button each) |
| `/` | Dashboard | built (S18, 18 Dec): seven `Stat` tiles (cash, receivables with the overdue part, accounts payable with the overdue part (S27), VAT payable for the term that contains today with its due date, result this month against last with gross margin, bank lines to reconcile, invoiced this month), charts for revenue and costs by month (combo), receivables by age (bar, a click opens `/invoices?dueFrom=&dueTo=`), the eight-week cash forecast (combo) and costs by class (donut), a "For you" card; every tile and chart is its own request with its own retry (`GET /api/reports/dashboard/:tile`); a sales user gets receivables, My drafts and My overdue customers; an empty company gets an empty state with two actions. Left for later slices: the close status card (S21), payables (S27) |
| `/accounts` | Chart of accounts | built (2026-12-15, S9): `Splitter` with the `Tree` (filter finds by code or either name; typing a full code chooses it), the chosen account with facts, 12-month sparkline (`GET /api/accounts/:id/trend`) and the last ten postings; Enter or "Open ledger" opens the ledger |
| `/accounts/:id` | Account ledger | built (S9): opening, debit, credit and closing in a `Stat` row from the server; fixed order date then entry with one toggle; unsortable columns, no search; date range, counterparty and order in the address; running balance hidden with a counterparty; server CSV. Deviation: plain controls instead of `FilterBar` (three filters, none a rule) |
| `/accounts/new`, `/accounts/:id/edit` | Account form | built (S9): code, both names, kind, parent (`TreeSelect`, its problem through `Form.outside`), default VAT code, postable, active; system accounts lock code, kind, parent and say why; 409 resolver; leave guard |
| `/journal` | Journal | built (S10, 15 Dec: list with source and status filters and the search in the address, saved views, CSV export); row menu with Open and "Copy to new" (S11); no author or number-range control in the client yet (the server takes `author`, `numberFrom`, `numberTo`) |
| `/journal/:id` | Journal entry | built (S10, 15 Dec: `Page.JournalEntry`; lines in the entry currency with NOK beside them, generated VAT lines marked, reversal form with the four-eyes refusal shown; S16: a Bank line link to the reconciliation of the account when a bank match posted or linked the entry) |
| `/journal/new` | New journal entry | built (S11, 16 Dec: header form (date, memo, currency, rate from `/api/rates/on`) and the lines in a `DataGrid`: account code (text), account name (computed), memo, debit, credit (money in the entry currency), VAT code (choice); eight rows, four more when the last is used; paste; problems (unknown, header, inactive, control account, both sides, no amount) listed with a button that focuses the cell, the server's `lines.N.field` 422 on the cell; totals in the currency and NOK; "Balance on last line"; VAT preview (`Ledger.Vat`); "Example to paste"; `Mod+Enter`, `Mod+Shift+Enter` (post and new), `Mod+Shift+L`; copy to new through `?copy=ID`; `LeaveGuard`). Left: the 409 `vatTermFiled` (S20) |
| `/customers` | Customers | built (2026-12-15, S7): the active and overdue filters and the query in the address, saved views per user on the server (`SavedViews`), the server's CSV through `Link.serverFile`; planned: a filter bar for country and currency (the server takes both) |
| `/customers/:id` | Customer | built (2026-12-15, S7): tabs as routes (`?tab=invoices`, `statement`, `history`), four tiles, a bar chart of the revenue by month, the invoices, the statement of open items for a range of dates, a timeline of documents and changes, notes edited in place (`InlineEdit`), an `Alert` over the credit limit; `Copy.Customers`, no `Copy.Legacy` |
| `/customers/new`, `/customers/:id/edit` | Customer form | built (2026-12-15, S7): sections Company, Contact, Terms; the organisation number is a `MaskedInput` shown for Norway only (check digit on the client, unique on the server); the 409 `ConflictResolver`; `LeaveGuard` on a dirty form (wired in `Main`); `Check.roundTrip` in `tests/CustomerFormTest.elm` |
| `/invoices` | Invoices | built (2026-12-16, S12): four `Stat` tiles from `/api/invoices/summary` (each with its own retry), five filters and the list in the address, `Table.selectable` with the bulk "Issue drafts" (picked ids or "all matching" with the exceptions, `ConfirmDialog`, per-invoice result), CSV. "New invoice" button (S13). Left: SavedViews |
| `/invoices/:id` | Invoice | built (2026-12-16, S12): `Ledger.Actions` (Issue, Register payment, Credit in full, Print; a state-forbidden action is `aria-disabled` with a `Tooltip` reason, one without permission is not drawn), read-only `StateMachine` of the status, `ConfirmDialog` before issue listing the posting, payment `Modal` with date, amount and bank account (`bankAccountId`: active postable 19xx account, default 1920), credit card, VAT code per line, KID; `Copy.Invoice`, `Copy.Invoices` |
| `/invoices/new`, `/invoices/:id/edit` | Invoice editor | built (2026-12-16, S13; B19 L21 finished it: the new-customer `Modal` from the customer select, Delete draft with a `ConfirmDialog` on the invoice page, the totals as `Ledger.InvoiceTotals` held to the server by six shared vectors, J11; quantity stays whole, 2026-12-16): customer `Select.serverSearch`, dates (due follows the customer's terms until typed), currency and rate from `/api/rates/on`, lines as `Spec.rows` with a product `Select.serverSearch` (hits kept by search text) that fills description, unit, price, account and VAT code; account and VAT code columns only with `ledger.read`; side card with totals per VAT rate (and in NOK when foreign); the server's `warnings` as an `Alert`; 409 shows an `Alert` with Reload; `LeaveGuard`; Edit and "Copy to new draft" on the invoice page, "New invoice" on the list and the customer page. Left: the new-customer `Modal`, whole quantities only (no `quantity_milli`), `Ledger.Vat` not used for the side totals, Delete draft |
| `/print/invoice/:id` | Invoice print | built (2026-12-16, S12): no shell, light, in the customer's language, seller with `Org.nr. NO ... MVA` and Foretaksregisteret, KID, bank account, lines, VAT per code, total; `printPage` port, `public/print.css` |
| `/periods` | Periods | built (S21): status filter, request/approve/reject in a dialog, the label links to the workspace; the actions stay in view beside the columns that scroll |
| `/audit` | Audit log | built (S22): needs `audit.read`; row drawer with the field diff (`Diff.fields`), CSV export; filters kind of object (all 19 kinds, a `Select`), dates, search over user, action and detail; search, filters, sort and page in the address |
| `/settings` | Settings | built (language, mode, density, who is signed in; kept per user on the server and in localStorage) |
| any other address | Not found, inside the shell | built |
| a route the role may not open | No access, names the permission | built |
| `/bank` | Bank accounts | built (2026-12-16, S14): a card per bank account (1920, 1930, 1950) with the four figures of invariant 4c (ledger balance, statement balance, on statement not in ledger with its line count, in ledger not on statement), a Reconciles badge, a `Progress` of reconciled lines, the last import, and the list of imports (client `Table`, empty state with Import statement). Foreign-currency lines of the early seed are listed but not summed (the accounts are NOK). Each card has a Reconcile button (S15) |
| `/bank/import` | Statement import | built (2026-12-16, S14): `Stepper` of three steps. (1) bank account `Select` and `UploadQueue` (recipe 9: multipart, progress, cancel, retry with the same Idempotency-Key), three sample statements as links. (2) the guessed settings as `Select`s (character set, separator, header row, date format, decimal mark, nine columns); a change reads the file again (`guess` for the first three) and the first 50 rows show with a problem on their row. (3) counts and Import. An import that was left is taken up again at `/bank/import/:id` (Continue in the list of `/bank`, step 2) or discarded from that list. Needs `bank.import`; `bank.read` sees `/bank` only |
| `/bank/reconcile/:account` | Reconciliation | built (2026-12-16, S16 on S15): `Splitter` with the account's lines (`ListItem.keyedList`, oldest first, 50 at a time, amount right-aligned and the best suggestion as a `Badge`), the line card and its scored suggestions (score, invoices, what is posted), `SegmentedControl` Open / Matched / Ignored with Unmatch and Restore, `Progress`, "Accept n exact matches (sum)" in a `ConfirmDialog` and a toast with Undo (Undo all for the batch); keys `j k m 1-5 i u`. S16 adds `c` create an entry (modal: account, VAT code, memo; the amount is gross and the server splits the VAT), `s` split (rows of amount and account code or invoice number, the difference shown, refused unless the rows add up; the rest of an overpayment to 2900), `f` find an invoice by search (prefilled with the line's amount), transfers between two bank accounts (score 40, one entry, both lines matched, unmatch frees both), a button "Settle the invoice, keep the rest as an advance" for an overpayment, and foreign-currency invoices paid in NOK within 10 % of the day's rate (implied rate shown, difference to fx_gain/fx_loss). Deviation: the split rows are `TextInput`s, not a `DataGrid` (FINDINGS 42) |
| `/reports/trial-balance`, `/print/report/trial-balance` | Trial balance | built (S19, 17 Dec): client `Table` grouped by account class with opening, debit, credit, closing, footer sums, a "Balanced" badge or the difference, CSV export, date range in the address; every amount links to `/accounts/:id?from=&to=`; the print route is a shell-less plain table |
| `/reports/profit-loss` | Profit and loss | built (S19): sections revenue, cost of goods, payroll, other, financial; comparison none / previous period / same period last year (address `compare=`), change and change %, `Stat` row for revenue, gross profit, operating result, result; amounts of both columns link to the ledger of their own range. The comparison Budget (S24b, 17 Dec, `compare=budget`): for a range of whole months the server spreads each quarter over its months by largest remainder and the columns are Budget (linked to `/budget/:year`), change and change % with the word over or under; for any other range the choice is disabled and a caption says why (the server answers 422 on `compare`). Left: the bar chart by month |
| `/reports/balance-sheet` | Balance sheet | built (S19): assets, liabilities, equity at a date against a month end or a year earlier; equity holds the computed lines "Retained earnings, prior years" and "Result this year"; "Balanced" badge for assets = equity + liabilities |
| `/reports/vat` | VAT terms | built (S20, 17 Dec): the terms newest first with due date (10 Apr, 10 Jun, 31 Aug, 10 Oct, 10 Dec, 10 Feb), status badge and amount; the dashboard VAT tile links to the open term |
| `/reports/vat/:term` | VAT return | built (S20, 17 Dec): one row per VAT code with basis and tax (sales, purchases, reverse charge), `Stat` row with payable, movement on the VAT accounts and difference (0 = "Reconciles"), a code opens its lines below, "File return" in a `ConfirmDialog` with `typeToConfirm` (needs `vat.file`; term ended, earlier terms filed, difference 0); the page says nothing is sent to an authority. Score 75 in the match engine sets `paid_entry_id` (`TestSuggestVatPayment`). Print view `/print/vat/:term` built; the seed files and pays the earlier terms. Left: the drawer (lines show in a card). S32 (24 Dec, migration 23): `vat.file` may reopen a filed term for correction with a reason (`POST /api/vat/terms/:term/reopen`, audited as `vat.reopen`); the term takes coded postings again, is filed as revision n+1 and settles only the difference from the earlier revisions; the page lists the filed revisions and shows what changed in a `Diff` |
| `/periods/:id` | Close workspace | built (S21, 17 Dec): checklist in an `Accordion` (failing items with a count and a link, VAT term as a warning), `ApprovalFlow` (Prepared by, Controller seats, due the 15th), request, approve, reject, reopen (admin, typed reason) in one `ConfirmDialog`, locked banner and "Totals unchanged since close". Left: the dashboard "Close status" card |
| `/bank/rules` | Bank rules | built (S28, 24 Dec): `bank.read` opens it, `bankrule.manage` (accountant, controller, admin) changes it. The rules in the order they are tried (`Sortable` with move buttons, `PUT /api/bank/rules/order`), each as a sentence with its account, VAT code, hits and last hit. The `Drawer` form holds a `RuleBuilder` (counterparty, text, amount, bank account; two levels, no negation) that counts the open lines it fits. The first active rule that fits gives the workbench its score-50 suggestion, named on the card; payments always come first. "Apply to open lines" posts as one batch with Undo; a refused line stays open and is counted. A rule marked for it posts by itself when a statement is imported. After `c` in the workbench "Create rule from this" opens `/bank/rules?line=<id>` with the form filled in |
| `/reports/aged` | Aged balances | built (S29, 24 Dec): `ledger.read`; receivables or payables at any date, per customer or supplier in five buckets, read from the journal, so the total is the balance of account 1500 or 2400 on that day and the page says so. An amount opens the documents it is the sum of; chart and CSV |
| `/reminders` | Reminders | built (S29, 24 Dec): `invoice.read` opens it, `reminder.send` (sales, accountant, controller, admin) sends. The invoices at least 14 days late, with at least 14 days since the last reminder, fewer than three reminders and no hold, by the level of the next one; ticked ones (or all that match) go out in one run after a confirmation with the number and the fees (suggested by the company, at most its maximum). Each fee is an entry (receivables against 3950, no VAT) in the currency of the invoice. The page says no e-mail is sent and lists the letters to print. `?ids=` shows the invoices picked in the invoice list, ticked |
| `/print/reminder/:id`, `/print/statement/:customerId` | Letters | built (S29, 24 Dec): the reminder and the statement of account, in the language of the customer. The invoice page has a Reminders card: the letters, `Cancel reminder` (the latest one while its fee is open), `Hold reminders` until a date with a reason and `Release the hold` (`invoice.credit`) |
| `/invoices/:id/credit` | Credit note | built (S30, 24 Dec): `invoice.credit`; three steps (`Spec.step`): how many units of each line (all that remains to begin with; a line at 0 is left out; more than what remains is refused on that row), reason and date, and a review with the invoice before and after in a `Compare`. The invoice page has `Credit`, `Write off` (`invoice.credit`; bad debts and the VAT back, final), and a notice with `Pay back` when the customer is owed something and `Use the advance` when the customer has paid in advance (both `payment.register`) |
| `/products` | Products | built (S31, 24 Dec): `invoice.read` opens it; a `ServerList` filtered by kind and by active, searched on number and both names; `product.manage` (accountant, controller, admin) creates and edits in a `Drawer` (`POST /api/products`, `PUT /api/products/:id`: number unique without regard to case, price from 0, an active revenue account, a sales VAT code, version). A changed price applies to new lines; the lines of invoices keep their own copy. A 409 offers "Load their version" |
| `/admin/company` | Company | built (S31, 24 Dec): `company.manage` (admin); the seller on every invoice, invoice terms, the gross amount from which a bill needs two approvals, and the reminder fee with its maximum (S29) (`PUT /api/company`); a 409 opens a `ConflictResolver` over the eleven fields |
| `/admin/rates` | Exchange rates | built (S31, 24 Dec): `ledger.read`; the last 60 days of one currency as a line and a table, read-only; the page says the rates are synthetic |
| `/admin/users`, `/admin/roles` | Administration | built (S22): users table with a modal (create, edit), deactivate and activate in a ConfirmDialog (own account and last admin disabled with the reason); roles as a `PermissionMatrix` (admin column locked), saved with one PUT; when another administrator saved in between, their changes come into the table, the own ones stay unsaved on top, and a second Save keeps both. `/settings/profile`: name and own password (S22) |
| `/search`, `/notifications` | Search, notifications | built (S24, 17 Dec): `Page/Search.elm` (`?q=` in the address), `Frame.viewNotifications`; the palette, help, bell and Live mark are in `Frame.elm`. Recents are kept in memory only |
| `/budget`, `/budget/:year` | Budget | built (S24b, 17 Dec): one page per fiscal year (last, this, next) chosen with a `SegmentedControl`; two `Klar.Budget` sheets (Income, Costs) with Account, Q1-Q4 and the calculated Year (`Ledger.Budget.formula` adds the four quarters); `Stat` row with budgeted income, costs and result; "Fill from last year's actuals" and "Copy last year's budget" (`GET /api/budgets/:year/proposal`, nothing is written until Save); Save is `aria-disabled` with the sheet's own problem text while a line is incomplete; a refused line (`lines.N.account`) is listed by number, a stale version is an Alert with Reload; without `account.manage` the sheets are `Budget.readOnly`; a year without a budget shows "No budget for 2027 yet" with both fill buttons; `isDirty` feeds the `LeaveGuard`. Navigation: Reports group; palette through `Route.all` |
| `/suppliers` | Suppliers | built (S25, 17 Dec): `ServerList` (number, name, country, currency, bank account, postings, last posting) with search, sort and page in the address, the server's CSV; needs `supplier.read`; "New supplier" for `supplier.manage`. Filter bar (status, country; the rule lives in the address, old `?country=DE` addresses still open) and saved views per person (`/api/saved-views/suppliers`) like the customers'; the CSV link carries the filters. Left: figures from bills (S26) |
| `/suppliers/:id` | Supplier | built (S25, S26): facts (name, e-mail, org. no., address, bank account, IBAN, payment days, default account, default VAT code), two `Stat` tiles (postings, last posting), Edit. The bills and their timeline are cards |
| `/suppliers/new`, `/suppliers/:id/edit` | Supplier form | built (S25): sections Company, Contact, Payment; org. no. as `MaskedInput` for Norway (check digit and uniqueness on the server); bank account with MOD11 on the server (the error lands on the field); IBAN; currency, payment days, default VAT code, active; default expense account as a clearable `Select` (active postable expense accounts from `/api/accounts`); a 409 opens `ConflictResolver` with both versions (name, e-mail, bank account, country) as on the customer form. `isDirty` feeds the `LeaveGuard` |
| `/bills` | Bills | built (S26, S27): four `Stat` tiles from `GET /api/bills/summary` (awaiting my approval, only for `bill.approve`; accounts payable; overdue; due within a week), a `ServerList` with search, sort and page in the address, filters status (with the derived `paid`), awaiting (`?approver=me`) and due (`?due=overdue` or `week`), the server's CSV, and `SavedViews`: three fixed ones ("Awaiting my approval", "Due this week", "Approved, unpaid", opened with `?view=<name>`) and the person's own (`/api/saved-views/bills`). "Approve selected" (`bill.approve`) posts `POST /api/bills/bulk/approve` with ids or the list's query, at most 200; each bill is decided alone and a refused one is named with its reason. Needs `bill.read`; "New bill" for `bill.enter` |
| `/bills/new`, `/bills/:id/edit` | Bill form | built (S26): supplier (fills account and VAT code), supplier invoice number (duplicate per supplier lands on the field), dates, KID (MOD10 or MOD11), memo and up to 100 lines (expense account, input or reverse-charge VAT code, amount); saves a draft; `ConflictResolver` with the lines as one choice. Kroner only: a foreign bill is entered at its kroner amount with a reverse-charge code |
| `/bills/:id` | Bill | built (S26, S27): facts, lines, `ApprovalFlow` of the latest round, payments, history. Edit, Submit and Void (`bill.enter`; draft or rejected), Approve and Reject with a reason (`bill.approve`; unavailable with the reason for the author, for a controller at step 2 and for whoever gave step 1; the server answers 403 `sameUser`, `notYourStep`, `alreadyDecided`), Register payment (`payment.register`), Reverse with a reason (`journal.reverse`; not while it has payments). A bill of `company.bill_approval_threshold` (100 000 kr gross) or more needs a controller or administrator and then another administrator; the last approval posts it to accounts payable. `paid` is derived from the payments, so undoing a bank match makes the bill owed again |
| `/bills/pay`, `/bills/pay/:id` | Payment runs | built (S36, 24 Dec): `bill.read` opens them (auditor reads and has the file), `payment.register` (accountant, controller, admin) creates and cancels; sales has neither. Approved, unpaid bills in no open run are ticked (1 to 200; a supplier without an account number cannot be ticked), the dialog asks for a day (today to a year ahead) and a kroner account and warns when its balance does not cover this run and the earlier ones. A run posts nothing: each bill is paid when its bank line is matched, which is suggested with score 95, or by hand. The run counts the paid bills, gives the file `remittance.csv` (a plain CSV, not a bank format such as pain.001) and can be cancelled while nothing of it is paid. The bill page names the run. |

Navigation shows only built screens. Addresses are real paths (`/journal/12`), parsed with
`Url.Parser` in `src/Route.elm`; the Go server answers `index.html` for every path that is not
`/api/...` or a file. A list keeps its query in the address (`/journal?sort=-date&page=2`); the journal and the customer list also keep the filter bar's rule there (`rule=`), and an address of the old kind (`/journal?source=manual`) is read as the same filter.

## 5. Client layout

`Main` (flags, session, shell, dispatch), `Route`, `Context` (settings, user, permissions, key
seed, `meta`), `Navigation`, `Transport` (the one module that sends), `Api` (the file upload, a problem told
outside a form, the currencies and the VAT rates; keys and problems are `Klar.Api`'s)
with `Api.Session`, `Api.Accounts`, `Api.Journal`, `Api.Customers`, `Api.Invoices`, `Api.Reports`
and `Api.Json`, `Flags`, `Copy` and `Copy.Shell`, `Copy.Lists`, `Copy.Reports` (texts as
functions, COMMON 1.13), `Ui`, and `Page.*` one module per screen. The pages
import the types from `Api.<Area>`.

## 6. HTTP API (summary)

JSON under `/api`. Lists return `{items, total, page, pageSize}` and accept `page`, `pageSize`
(max 200), `sort`, `dir`, `q` and per-list filters. Errors return `{code, message, fields}`;
validation errors are 422 with a message per field name (`lines.1.debit` for a line field).
Sessions (`GET/POST/DELETE /api/session`, token stored as SHA-256, 12 hours, throttle of five wrong
passwords a minute), `GET /api/health`, `GET /api/demo-users` and `POST /api/demo-session` (the last
two only with `--demo`), the route table and the four wrappers are as COMMON 1.5-1.7 (S4).
Idempotency is klar-go's (`klar-go/write.go`, table `klar_idempotency`; per user, with a hash of the body). Lists (S5, COMMON 1.12):
an unknown `sort`, `dir`, `page`, `pageSize`, `from`, `to` or enum filter value (status, kind,
source, currency, entity, and the true/false filters) is a 422 naming the parameter. Messages
(COMMON 1.13): every message has a Norwegian text (`server/messages.go`; a Go test parses the
sources to hold it), chosen by the language stored with the person's preferences (klar-go reads them from
`klar_preferences`), else by `Accept-Language`: `Settings.locale` on every change (`Transport.send`), the browser's own header on a read.
Server flags: `--seed-size empty|small|full` and `--clock <RFC 3339>` (only with `--demo`), as in
the README; the seed runs on `stmtTx`, which prepares each statement text once.
Customers (S7, migration 6): columns `org_no`, `address`, `postal_code`, `city`, `contact_name`,
`phone`, `language` (`nb`/`en`, from the country), `credit_limit` (NOK minor units), `notes`. `GET /api/customers` filters: `country` and `currency` (several
values with commas), `active`, `overdue`, `q`; sorts include `overdue` and `lastInvoice`; rows carry
`outstanding`, `overdue` (NOK, due before today) and `lastInvoice`. `GET /api/customers/:id` adds
`avgDaysToPay`, `revenue12`, `byMonth` (12 months), `overLimit` and `trail`;
`GET /api/customers/:id/statement?from=&to=` lists open items with a running NOK balance;
`GET /api/customers/export.csv` takes the list's parameters, streams a UTF-8 file with a byte order
mark, guards cells that start with `=`, `+`, `-`, `@` and writes an `export.csv` audit row;
Journal posting rules (S10, 15 Dec, migration 8): `POST /api/journal` takes `vatCode` on a line; the amount is then

Credits (S30, migration 26): `POST /api/invoices/:id/credit-note {date, reason, lines?: [{lineId, quantity}]}` (no `lines`: all that remains; a line of a credit note points at the line it takes back, the last units take the exact rest); a paid invoice can be credited, and its `outstanding` is then negative until `POST .../refund {date, amount, bankAccountId}` (a negative payment of kind `refund`). `POST .../apply-advance {date, amount}` moves the customer's balance on the advance account to the invoice (NOK only). `POST .../write-off {date, reason}`: status `written_off`, entry source `writeoff`: bad debts, output VAT with code and basis, receivables. The invoice answers `creditNotes`, `customerAdvance`, and per line `creditedQuantity`, `creditedNet`, `creditedVat`.

Reminders and aged balances (S29, migration 25): what is owed on an invoice is one generated column, `outstanding = gross + fees - credited_amount - paid_amount`, and in NOK `base_claim - base_settled`; every list, tile, match and report reads those. The status follows from the amounts (`invoiceStatus`). `GET /api/reports/aged?side=&at=`, `/export.csv`; `GET /api/reminders/candidates`, `POST /api/reminders/runs`, `GET /api/reminders/runs/:id`, `GET /api/reminders/:id`, `POST /api/reminders/:id/cancel`; `POST /api/invoices/:id/hold`, `/release`. The due date of the invoice does not move; the date a letter asks for is `newDueDate` of the reminder.

gross, the server posts the net on the line and the tax on the code's VAT account as a generated line (same side),
and a reverse-charge code adds the input/output pair. A VAT code must exist and fit the account kind (output on
revenue, input and reverse on expense or asset). Accounts 1500 and 2400 (control accounts) are refused for manual
posting, on the line (`lines.N.accountId`). A reversal is dated on or after the entry, needs a reason, is refused with
403 `sameUser` for the entry's author unless the user is admin, and sets `reversed_by_id`. A line with a VAT code dated in a
filed term is refused with 409 `vatTermFiled` (S20). `exchange_rates` (currency, rate_date, rate_ppm, source) is filled by the seed
with one synthetic rate per currency and day; `GET /api/rates?currency=&from=&to=` and `GET /api/rates/on?currency=&date=`
(latest on or before; NOK is 1; 404 `noRate`). `GET /api/journal` filters: `source` (manual, opening, invoice,
credit_note, payment, bank, vat), `status`, `currency`, `accountId`, `author` (user id), `numberFrom`, `numberTo`
(`123` or `JE-000123`), `q` (number, memo, and an amount such as `1234.50`); `GET /api/journal/export.csv` takes the same.

`GET|PUT /api/saved-views/:list` (klar-go, table `klar_saved_views`) keeps `{views, default}` per user for journal, customers, suppliers and
bills; `default` is the key of a fixed view that the person made the default. `views` is `null` before the first save. The fixed views themselves are never stored.
Deviation: customer numbers stay `C-00001` (the plan says `K-000001`).
Preferences (S6, COMMON 1.14): klar-go's table `klar_preferences`; `GET /api/session`
(and sign-in, demo switch) returns `preferences` (null until saved); `PUT /api/preferences` takes
`{locale, mode, density}` with only the nine tokens (422 naming the field otherwise) and writes an
audit row `preferences.update`, which the log tells in words. Migration 29 moved the preferences, the saved views and
the notifications into the tables of klar-go, ids included, and dropped the app's own. The client applies them at every session start and saves them on every change on the
settings page, to the server and to `localStorage`.

## Patterns (S7: copy these files)

The customers are the reference for every later list, detail page and form. Copy the file,
rename the area, keep the shape.

- **A list**: `src/Page/Customers.elm` (a `ServerList` made before sign-in, `enter` reads the address,
  `follow` writes it back with `ListKit.written` against loops; the page's own filters are in the address
  and in `params`), `src/Page/ListKit.elm`, `src/Copy/Lists.elm` for the shared texts. Saved views:
  `SavedViews` next to the filters, `Rule.valuesOf` / `Rule.allOf` to go between the rule and the address,
  `src/Page/ListViews.elm` reads and saves them (`Klar.Api.views`, `saveViews`): the list is saved whole, never before it has
  been read, and is not read again while a save is on its way or has failed.
- **A CSV export**: the server route `server/export.go` (`writeCSV`, the same filters and sort as the list,
  the first cell of a row guarded against a formula) and `Link.serverFile` in the list's header
  (`Customers.exportUrl`). Test: `TestExportCsvRowsAndGuard`, and the browser case S7 customer page.
- **A detail page**: `src/Page/Customer.elm` and `src/Api/Customers.elm` (`Detail`, `Statement`). Tabs are
  routes: `Tabs.State`, `?tab=` in the address, `GoTo` on a change, `sync` when only the tab changed
  (`Pages.enter` keeps what is loaded). Tiles are `Stat`, a chart is `Chart.bar` with `categories`,
  a table is a client `Table` with `Table.remote`, history is a `Timeline` of audit rows and documents, a value
  edited in place is `InlineEdit` (the server replaces the whole record, so send it all: `Api.Customers.encode`).
  Give a `Card` and the `Table` inside it different ids.
- **A form**: `src/Page/CustomerForm.elm` (`Spec.define`, `Spec.masked` with `Spec.shownWhen`, sections with
  `FormLayout.section`, `Ui.formFrame`, the 409 `ConflictResolver`, `Ui.write` and `Klar.Api.settle`, which keep the Idempotency-Key,
  a press on Save ignored while one is on its way), `src/Copy/Customers.elm`. The form exports `form`, `fill`
  and `sample` so that a test can run `Check.roundTrip`.
- **The leave guard**: `Main` holds a `LeaveGuard.Guard Source Route` (`Source` is a union of the forms),
  `onUrlRequest = LinkClicked` asks the guard before `AppShell.follow`, the shell's address goes to
  `LeaveGuard.onUrlChange`, `setDirty` is set from `Pages.isDirty` after a page message, "Leave" closes the
  page (`Pages.close`) and follows the address. A form exposes `isDirty`; a new form adds a `Source` constructor.
- **Tests**: server `server/customers_test.go` (filters, conflict, org number, figures, statement, views);
  Elm `tests/CustomerFormTest.elm`; browser `scripts/browser.test.mjs` (S7 customers: filter in the
  address and the duplicate on its field; C6 conflict; C7 one write; S7 customer page: tabs, notes, leave
  guard, CSV and saved view; C3 sweeps the five customer addresses).
