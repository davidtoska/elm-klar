# Ledger: specification

Ledger is a demo application for a small company's accounting and invoicing. It is a
consumer of Klar: the Elm client uses only public `Klar.*` modules, the server is Go
`net/http` with SQLite (`modernc.org/sqlite`). Base currency is NOK. Amounts are integer
minor units plus a currency code; nothing is stored as a float.

## Users and roles

| Role | Can do |
| --- | --- |
| accountant | Post journal entries, maintain accounts and customers, draft and issue invoices and credit notes, register payments, reconcile bank transactions, request a period close |
| controller | Everything an accountant can, and approve or reject a period close (a different person than the requester), reverse journal entries, read the audit log |
| viewer | Read everything except the audit log |

Sign-in is by email and password (demo passwords are in the README, stored as PBKDF2 hashes).
A session is an HttpOnly cookie. Every request that changes data carries an
`Idempotency-Key` header, and every change writes an audit log row in the same transaction.

## Screens (client)

Built so far: 1, 3, 5, 17 (slice S1/S2) and, in slice S3, 4, 6, 7, 8 (list and detail), 9 and 11
(the invoice list is a plain server list; filters are slice S4). Not built: 2, 10 (filters), 12 to 16, 18.

1. Sign in
2. Dashboard: key figures, revenue against expenses by month (chart), receivables by age (chart), open periods
3. Chart of accounts: tree view and a paged table with search and kind filter
4. Account detail and edit (create/edit form with server errors)
5. Journal: paged, sorted, filtered list (date range, status, currency, text)
6. Journal entry detail: lines, status, reversal link, audit trail
7. New journal entry: multi-line form, balance indicator, currency and rate
8. Customers: list with search; customer detail with invoices
9. Customer form (create/edit)
10. Invoices and credit notes: list with filters (status, kind, customer, dates, overdue)
11. Invoice detail: lines, payments, issue, register payment, credit note
12. Invoice editor (draft)
13. Bank reconciliation: unmatched bank transactions matched to open invoices
14. Periods: close workflow (request, approve, reject)
15. Reports: VAT report, aged receivables, trial balance
16. Audit log (controller)
17. Settings: language (English, Norwegian), light/dark, about the signed-in user
18. Command palette / global search (keyboard `Ctrl+K`)

## Data model

- `users`, `sessions`, `audit_log`, `idempotency`, `counters` (number sequences)
- `accounts`: tree through `parent_id`; `kind` asset, liability, equity, revenue, expense; header accounts are not postable
- `periods`: one per month; `open`, `closing` (close requested), `closed`
- `journal_entries` and `journal_lines`: entry has a currency and a rate (ppm NOK per unit);
  a line has either a debit or a credit; debits equal credits; base-currency amounts are kept on the lines
- `customers`
- `invoices` and `invoice_lines`: kind `invoice` or `credit_note`; status draft, issued, paid, credited; VAT per line in basis points
- `payments`, `bank_transactions`: a bank transaction is matched to an invoice by reconciliation, which creates a payment and a journal entry

## Rules

- A journal entry needs at least two lines, each with exactly one positive side, and equal debit and credit totals.
- An entry date must fall in an open period. A closed or closing period rejects postings.
- Reversing an entry posts a mirror entry (controller only) and marks the original `reversed`.
- Issuing an invoice assigns its number and posts: debit receivables, credit revenue and output VAT.
- A credit note is a full reversal of an issued, unpaid invoice.
- A payment may not exceed the outstanding amount; a full payment sets the invoice `paid`.
- Closing a period needs a request from an accountant, then approval by a controller who is not the requester.
- Editing an account, customer or draft invoice carries a `revision`; a stale revision returns 409.

## Main journeys

1. Accountant signs in, posts a foreign-currency journal entry, fixes a validation error on the lines, and sees it in the journal.
2. Accountant drafts an invoice for a customer, issues it, registers a part payment, then the rest.
3. Accountant matches a bank transaction to an invoice in reconciliation.
4. Accountant requests the close of a period; controller approves it; posting into it is then refused.
5. Controller reverses a wrong entry and checks the audit log.
6. Anyone reads the VAT report, aged receivables and the dashboard; a viewer cannot change anything.

## HTTP API (summary)

JSON under `/api`. Lists return `{items, total, page, pageSize}` and accept `page`, `pageSize`
(max 200), `sort`, `dir` (asc, desc), `q` and per-list filters. Errors return
`{code, message, fields}`; validation errors are 422 with a message per field name
(`lines.1.debit` for a line field). See `server/http.go` for the route table.
