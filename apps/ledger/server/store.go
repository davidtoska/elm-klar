package main

import (
	"context"
	"database/sql"
	"fmt"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Hot lookups write "col=+?" rather than "col=?": with a join, or a table that has a partial
// index "WHERE x IS NOT NULL", SQLite marks a bare "=?" as plan-relevant and re-prepares the
// statement at every bind (measured: 15-25 us a call in modernc). The unary plus keeps the index
// and the plan (S17 speed).
//
// stmtTx is a transaction that prepares each statement text once and reuses it: the seed
// runs the same few INSERTs tens of thousands of times. It implements DB. The statements
// belong to the transaction and close with it.
type stmtTx struct {
	tx    preparer
	cache map[string]*sql.Stmt
	facts *seedFacts // only the seed's
}

// preparer is a *sql.Tx, or the *sql.Conn the seed runs BEGIN on: database/sql starts a goroutine for
// every query of a Tx, which cost the full seed a third of its time.
type preparer interface {
	PrepareContext(ctx context.Context, query string) (*sql.Stmt, error)
	QueryRowContext(ctx context.Context, query string, args ...any) *sql.Row
}

func newStmtTx(tx preparer) *stmtTx { return &stmtTx{tx: tx, cache: map[string]*sql.Stmt{}} }

func (s *stmtTx) stmt(query string) (*sql.Stmt, error) {
	if st, ok := s.cache[query]; ok {
		return st, nil
	}
	st, err := s.tx.PrepareContext(context.Background(), query)
	if err != nil {
		return nil, err
	}
	s.cache[query] = st
	return st, nil
}

// close closes the statements: those prepared on a Conn do not close with a transaction.
func (s *stmtTx) close() {
	for _, st := range s.cache {
		_ = st.Close()
	}
}

func (s *stmtTx) Exec(query string, args ...any) (sql.Result, error) {
	if s.facts != nil && len(s.facts.known) > 0 && s.facts.changes(query) {
		clear(s.facts.known)
	}
	st, err := s.stmt(query)
	if err != nil {
		return nil, err
	}
	return st.Exec(args...)
}

func (s *stmtTx) Query(query string, args ...any) (*sql.Rows, error) {
	st, err := s.stmt(query)
	if err != nil {
		return nil, err
	}
	return st.Query(args...)
}

// QueryRow falls back to the plain transaction when the text does not prepare, so the
// error arrives from Scan as it would without the cache.
func (s *stmtTx) QueryRow(query string, args ...any) *sql.Row {
	st, err := s.stmt(query)
	if err != nil {
		return s.tx.QueryRowContext(context.Background(), query, args...)
	}
	return st.QueryRow(args...)
}

// migrations only ever grow at the end. Each one runs once, in its own transaction (klar.Open).
var migrations = []klar.Migration{
	{Version: 1, Name: "core schema", SQL: `
CREATE TABLE users(
  id INTEGER PRIMARY KEY, email TEXT NOT NULL UNIQUE, name TEXT NOT NULL,
  role TEXT NOT NULL CHECK(role IN ('accountant','controller','viewer')),
  salt BLOB NOT NULL, hash BLOB NOT NULL, active INTEGER NOT NULL DEFAULT 1);
CREATE TABLE sessions(
  token TEXT PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users(id), expires TEXT NOT NULL);
CREATE TABLE accounts(
  id INTEGER PRIMARY KEY, code TEXT NOT NULL UNIQUE, name TEXT NOT NULL,
  kind TEXT NOT NULL CHECK(kind IN ('asset','liability','equity','revenue','expense')),
  parent_id INTEGER REFERENCES accounts(id), postable INTEGER NOT NULL DEFAULT 1,
  active INTEGER NOT NULL DEFAULT 1, revision INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL);
CREATE INDEX accounts_parent ON accounts(parent_id);
CREATE TABLE periods(
  id INTEGER PRIMARY KEY, label TEXT NOT NULL UNIQUE, start_date TEXT NOT NULL, end_date TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'open' CHECK(status IN ('open','closing','closed')),
  requested_by INTEGER REFERENCES users(id), requested_at TEXT,
  closed_by INTEGER REFERENCES users(id), closed_at TEXT, note TEXT NOT NULL DEFAULT '');
CREATE TABLE journal_entries(
  id INTEGER PRIMARY KEY, number TEXT NOT NULL UNIQUE, entry_date TEXT NOT NULL,
  period_id INTEGER NOT NULL REFERENCES periods(id), memo TEXT NOT NULL,
  currency TEXT NOT NULL, rate_ppm INTEGER NOT NULL, total INTEGER NOT NULL, base_total INTEGER NOT NULL,
  line_count INTEGER NOT NULL,
  status TEXT NOT NULL DEFAULT 'posted' CHECK(status IN ('posted','reversed')),
  source TEXT NOT NULL DEFAULT 'manual', source_id INTEGER,
  reverses_id INTEGER REFERENCES journal_entries(id),
  created_by INTEGER NOT NULL REFERENCES users(id), created_at TEXT NOT NULL);
CREATE INDEX journal_entries_date ON journal_entries(entry_date, id);
CREATE INDEX journal_entries_period ON journal_entries(period_id);
CREATE INDEX journal_entries_source ON journal_entries(source, source_id);
CREATE TABLE journal_lines(
  id INTEGER PRIMARY KEY, entry_id INTEGER NOT NULL REFERENCES journal_entries(id), line_no INTEGER NOT NULL,
  account_id INTEGER NOT NULL REFERENCES accounts(id),
  debit INTEGER NOT NULL DEFAULT 0, credit INTEGER NOT NULL DEFAULT 0,
  base_debit INTEGER NOT NULL DEFAULT 0, base_credit INTEGER NOT NULL DEFAULT 0,
  memo TEXT NOT NULL DEFAULT '');
CREATE INDEX journal_lines_entry ON journal_lines(entry_id);
CREATE INDEX journal_lines_account ON journal_lines(account_id);
CREATE TABLE customers(
  id INTEGER PRIMARY KEY, number TEXT NOT NULL UNIQUE, name TEXT NOT NULL, email TEXT NOT NULL DEFAULT '',
  country TEXT NOT NULL DEFAULT 'NO', currency TEXT NOT NULL DEFAULT 'NOK', vat_no TEXT NOT NULL DEFAULT '',
  payment_days INTEGER NOT NULL DEFAULT 30, active INTEGER NOT NULL DEFAULT 1,
  revision INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL);
CREATE INDEX customers_name ON customers(name);
CREATE TABLE invoices(
  id INTEGER PRIMARY KEY, number TEXT UNIQUE, kind TEXT NOT NULL DEFAULT 'invoice' CHECK(kind IN ('invoice','credit_note')),
  customer_id INTEGER NOT NULL REFERENCES customers(id),
  issue_date TEXT NOT NULL, due_date TEXT NOT NULL, currency TEXT NOT NULL, rate_ppm INTEGER NOT NULL,
  status TEXT NOT NULL DEFAULT 'draft' CHECK(status IN ('draft','issued','paid','credited')),
  net INTEGER NOT NULL DEFAULT 0, vat INTEGER NOT NULL DEFAULT 0, gross INTEGER NOT NULL DEFAULT 0,
  paid_amount INTEGER NOT NULL DEFAULT 0, credit_of INTEGER REFERENCES invoices(id),
  entry_id INTEGER REFERENCES journal_entries(id), note TEXT NOT NULL DEFAULT '',
  revision INTEGER NOT NULL DEFAULT 1,
  created_by INTEGER NOT NULL REFERENCES users(id), created_at TEXT NOT NULL, updated_at TEXT NOT NULL);
CREATE INDEX invoices_customer ON invoices(customer_id);
CREATE INDEX invoices_issue ON invoices(issue_date, id);
CREATE INDEX invoices_status ON invoices(status, due_date);
CREATE TABLE invoice_lines(
  id INTEGER PRIMARY KEY, invoice_id INTEGER NOT NULL REFERENCES invoices(id), line_no INTEGER NOT NULL,
  description TEXT NOT NULL, quantity INTEGER NOT NULL, unit_price INTEGER NOT NULL, vat_bp INTEGER NOT NULL,
  net INTEGER NOT NULL, vat INTEGER NOT NULL);
CREATE INDEX invoice_lines_invoice ON invoice_lines(invoice_id);
CREATE TABLE bank_transactions(
  id INTEGER PRIMARY KEY, txn_date TEXT NOT NULL, description TEXT NOT NULL, reference TEXT NOT NULL DEFAULT '',
  amount INTEGER NOT NULL, currency TEXT NOT NULL, payment_id INTEGER);
CREATE INDEX bank_transactions_date ON bank_transactions(txn_date, id);
CREATE TABLE payments(
  id INTEGER PRIMARY KEY, invoice_id INTEGER NOT NULL REFERENCES invoices(id),
  pay_date TEXT NOT NULL, amount INTEGER NOT NULL, currency TEXT NOT NULL,
  bank_txn_id INTEGER REFERENCES bank_transactions(id), entry_id INTEGER REFERENCES journal_entries(id),
  created_by INTEGER NOT NULL REFERENCES users(id), created_at TEXT NOT NULL);
CREATE INDEX payments_invoice ON payments(invoice_id);
CREATE TABLE counters(name TEXT PRIMARY KEY, value INTEGER NOT NULL);
CREATE TABLE idempotency(
  key TEXT PRIMARY KEY, scope TEXT NOT NULL, status INTEGER NOT NULL, body TEXT NOT NULL, at TEXT NOT NULL);
CREATE TABLE audit_log(
  id INTEGER PRIMARY KEY, at TEXT NOT NULL, user_id INTEGER, user_name TEXT NOT NULL,
  action TEXT NOT NULL, entity TEXT NOT NULL, entity_id INTEGER, detail TEXT NOT NULL DEFAULT '');
CREATE INDEX audit_log_at ON audit_log(at, id);
CREATE INDEX audit_log_entity ON audit_log(entity, entity_id);
`},
	{Version: 2, Name: "search helpers", SQL: `
CREATE INDEX invoices_number ON invoices(number);
CREATE INDEX audit_log_user ON audit_log(user_id);
`},
	{Version: 3, Name: "roles, users, hashed sessions, version", SQL: `
ALTER TABLE users ADD COLUMN role2 TEXT NOT NULL DEFAULT 'auditor';
UPDATE users SET role2 = CASE role WHEN 'viewer' THEN 'auditor' ELSE role END;
ALTER TABLE users DROP COLUMN role;
ALTER TABLE users RENAME COLUMN role2 TO role;
ALTER TABLE users ADD COLUMN password TEXT NOT NULL DEFAULT '';
ALTER TABLE users ADD COLUMN version INTEGER NOT NULL DEFAULT 1;
ALTER TABLE users ADD COLUMN created_at TEXT NOT NULL DEFAULT '';
ALTER TABLE users ADD COLUMN last_login_at TEXT;
UPDATE users SET password = 'pbkdf2$100000$' || lower(hex(salt)) || '$' || lower(hex(hash)),
  created_at = strftime('%Y-%m-%dT%H:%M:%SZ', 'now');
ALTER TABLE users DROP COLUMN salt;
ALTER TABLE users DROP COLUMN hash;
DROP TABLE sessions;
CREATE TABLE sessions(
  token_hash TEXT PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users(id),
  created_at TEXT NOT NULL, expires_at TEXT NOT NULL);
CREATE INDEX sessions_user ON sessions(user_id);
ALTER TABLE accounts RENAME COLUMN revision TO version;
ALTER TABLE customers RENAME COLUMN revision TO version;
ALTER TABLE invoices RENAME COLUMN revision TO version;
`},
	{Version: 4, Name: "idempotency per user with body hash, audit summary and key", SQL: `
DROP TABLE idempotency;
CREATE TABLE idempotency(
  user_id INTEGER NOT NULL, key TEXT NOT NULL, method TEXT NOT NULL, path TEXT NOT NULL,
  body_hash TEXT NOT NULL, status INTEGER NOT NULL, body TEXT NOT NULL, at TEXT NOT NULL,
  PRIMARY KEY(user_id, key));
ALTER TABLE audit_log ADD COLUMN summary TEXT NOT NULL DEFAULT '';
ALTER TABLE audit_log ADD COLUMN idempotency_key TEXT;
`},
	{Version: 5, Name: "preferences per user", SQL: `
CREATE TABLE preferences(
  user_id INTEGER PRIMARY KEY REFERENCES users(id),
  json TEXT NOT NULL);
`},
	{Version: 6, Name: "customer details and saved views", SQL: `
ALTER TABLE customers ADD COLUMN org_no TEXT NOT NULL DEFAULT '';
ALTER TABLE customers ADD COLUMN address TEXT NOT NULL DEFAULT '';
ALTER TABLE customers ADD COLUMN postal_code TEXT NOT NULL DEFAULT '';
ALTER TABLE customers ADD COLUMN city TEXT NOT NULL DEFAULT '';
ALTER TABLE customers ADD COLUMN contact_name TEXT NOT NULL DEFAULT '';
ALTER TABLE customers ADD COLUMN phone TEXT NOT NULL DEFAULT '';
ALTER TABLE customers ADD COLUMN language TEXT NOT NULL DEFAULT 'nb';
ALTER TABLE customers ADD COLUMN credit_limit INTEGER NOT NULL DEFAULT 0;
ALTER TABLE customers ADD COLUMN notes TEXT NOT NULL DEFAULT '';
UPDATE customers SET language = CASE WHEN country='NO' THEN 'nb' ELSE 'en' END;
CREATE INDEX customers_org_no ON customers(org_no) WHERE org_no<>'';
CREATE INDEX invoices_customer_status ON invoices(customer_id, status, due_date);
CREATE TABLE saved_views(
  user_id INTEGER NOT NULL REFERENCES users(id), list TEXT NOT NULL, json TEXT NOT NULL, updated_at TEXT NOT NULL,
  PRIMARY KEY(user_id, list));
`},
	{Version: 7, Name: "ledger foundation: chart, VAT codes, period balances", SQL: foundationSQL()},
	{Version: 8, Name: "journal: exchange rates and the reversal link", SQL: `
CREATE TABLE exchange_rates(
  currency TEXT NOT NULL, rate_date TEXT NOT NULL, rate_ppm INTEGER NOT NULL,
  source TEXT NOT NULL DEFAULT 'seed' CHECK(source IN ('seed','simulated')),
  PRIMARY KEY(currency, rate_date));
ALTER TABLE journal_entries ADD COLUMN reversed_by_id INTEGER REFERENCES journal_entries(id);
UPDATE journal_entries SET reversed_by_id=(SELECT r.id FROM journal_entries r WHERE r.reverses_id=journal_entries.id);
CREATE INDEX journal_entries_author ON journal_entries(created_by);
`},
	// Sessions, idempotency keys and the audit trail are kept by klar-go from here on. Every
	// audit row moves over with its id and its time. The old detail text becomes the summary
	// (what the audit list shows as detail); a summary the old table held stays the summary
	// and the old detail text goes into the JSON detail.
	{Version: 9, Name: "klar_tables", SQL: `
INSERT INTO klar_audit(id,at,user_id,user_name,action,entity,entity_id,summary,detail,idempotency_key)
  SELECT id,at,user_id,user_name,action,entity,COALESCE(entity_id,0),
    CASE WHEN summary<>'' THEN summary ELSE detail END,
    CASE WHEN summary<>'' AND detail<>'' THEN json_object('detail',detail) ELSE '{}' END,
    COALESCE(idempotency_key,'') FROM audit_log;
DROP TABLE audit_log;
DROP TABLE sessions;
DROP TABLE idempotency;
`},
	{Version: 10, Name: "invoices: company, KID, base claim and settlement, VAT code and account per line", SQL: `
CREATE TABLE company(
  id INTEGER PRIMARY KEY CHECK(id=1), name TEXT NOT NULL, org_no TEXT NOT NULL DEFAULT '',
  vat_registered INTEGER NOT NULL DEFAULT 1, address TEXT NOT NULL DEFAULT '', postal_code TEXT NOT NULL DEFAULT '',
  city TEXT NOT NULL DEFAULT '', bank_account_no TEXT NOT NULL DEFAULT '', iban TEXT NOT NULL DEFAULT '',
  invoice_terms_days INTEGER NOT NULL DEFAULT 30, version INTEGER NOT NULL DEFAULT 1);
INSERT OR IGNORE INTO company(id,name,org_no,vat_registered,address,postal_code,city,bank_account_no,iban,invoice_terms_days)
  VALUES(1,'Fjordvik Handel AS','923456783',1,'Strandkaien 14','5013','Bergen','12345678903','NO7112345678903',30);
ALTER TABLE invoices ADD COLUMN kid TEXT NOT NULL DEFAULT '';
ALTER TABLE invoices ADD COLUMN base_claim INTEGER NOT NULL DEFAULT 0;
ALTER TABLE invoices ADD COLUMN base_settled INTEGER NOT NULL DEFAULT 0;
ALTER TABLE invoices ADD COLUMN sent_at TEXT;
ALTER TABLE invoice_lines ADD COLUMN account_id INTEGER REFERENCES accounts(id);
ALTER TABLE invoice_lines ADD COLUMN vat_code TEXT NOT NULL DEFAULT '';
ALTER TABLE payments ADD COLUMN rate_ppm INTEGER NOT NULL DEFAULT 1000000;
UPDATE invoice_lines SET vat_code = CASE vat_bp WHEN 2500 THEN '3' WHEN 1500 THEN '31' WHEN 1200 THEN '33' ELSE '5' END;
UPDATE invoice_lines SET account_id=(SELECT id FROM accounts WHERE code='3100');
UPDATE payments SET rate_ppm=(SELECT rate_ppm FROM invoices i WHERE i.id=payments.invoice_id);
CREATE INDEX invoices_kid ON invoices(kid) WHERE kid<>'';
CREATE INDEX invoices_gross ON invoices(gross);
` + invoiceBasesSQL},
	{Version: 11, Name: "products and invoice line detail", SQL: `
CREATE TABLE products(
  id INTEGER PRIMARY KEY, sku TEXT NOT NULL UNIQUE, name TEXT NOT NULL, name_nb TEXT NOT NULL DEFAULT '',
  unit TEXT NOT NULL DEFAULT 'pcs', unit_price INTEGER NOT NULL DEFAULT 0 CHECK(unit_price>=0),
  account_id INTEGER NOT NULL REFERENCES accounts(id), vat_code TEXT NOT NULL DEFAULT '3',
  kind TEXT NOT NULL DEFAULT 'service' CHECK(kind IN ('goods','service')),
  active INTEGER NOT NULL DEFAULT 1, version INTEGER NOT NULL DEFAULT 1);
CREATE INDEX products_name ON products(name COLLATE NOCASE);
ALTER TABLE invoice_lines ADD COLUMN unit TEXT NOT NULL DEFAULT '';
ALTER TABLE invoice_lines ADD COLUMN discount_bp INTEGER NOT NULL DEFAULT 0;
ALTER TABLE invoice_lines ADD COLUMN product_id INTEGER REFERENCES products(id);
`},
	{Version: 12, Name: "bank accounts, statement imports, bank line status and fingerprint", SQL: bankSQL},
	{Version: 13, Name: "bank matches and undone payments", SQL: matchSQL},
	{Version: 14, Name: "vat returns", SQL: vatSQL},
	{Version: 15, Name: "period close record", SQL: periodSQL},
	{Version: 16, Name: "role permissions", SQL: rolePermissionsSQL()},
	// loadInvoice asks for the credit note of an invoice; without this index that was a scan
	// of all invoices per call (two thirds of the full seed's time, S17). Not partial: an index
	// "WHERE x IS NOT NULL" makes SQLite re-prepare every "=?" query on the table at each bind.
	// Three indexes are dropped as prefixes of others (account_id of journal_lines_account_date,
	// customer_id of invoices_customer_status, number of the UNIQUE constraint's own index):
	// every journal line and invoice update maintained them for nothing.
	{Version: 17, Name: "credit note lookup index, redundant indexes dropped", SQL: `
CREATE INDEX invoices_credit_of ON invoices(credit_of);
DROP INDEX journal_lines_account;
DROP INDEX invoices_customer;
DROP INDEX invoices_number;
`},
	{Version: 18, Name: "notifications", SQL: notificationsSQL},
	{Version: 19, Name: "budgets", SQL: budgetSQL},
	{Version: 20, Name: "suppliers", SQL: suppliersSQL},
	{Version: 21, Name: "bills", SQL: billsSQL},
	{Version: 22, Name: "bills: two approval steps, payments, bank match kind", SQL: billPaymentsSQL},
	{Version: 23, Name: "vat return revisions", SQL: vatVersionsSQL},
	{Version: 24, Name: "bank rules", SQL: bankRulesSQL},
	{Version: 25, Name: "reminders and what is owed", SQL: remindersSQL},
	{Version: 26, Name: "partial credit notes, refunds and write-offs", SQL: creditsSQL},
	{Version: 27, Name: "indexes that answer the reports alone", SQL: reportIndexesSQL},
	{Version: 28, Name: "payment runs", SQL: paymentRunsSQL},
	{Version: 29, Name: "preferences, saved views and notifications kept by klar-go", SQL: personalSQL},
}

// personalSQL moves what each person keeps into the tables of klar-go. Only text that no client could
// read is left behind (broken JSON, or JSON of another shape); a broken notice keeps its row, and
// klar-go answers its params as {}. The ids of the notifications stay: they were given in the order
// the notices came, which is the order of the inbox.
const personalSQL = `
INSERT INTO klar_preferences(user_id,json) SELECT user_id,json FROM preferences
  WHERE CASE WHEN json_valid(json) THEN json_type(json)='object' AND json<>'{}' ELSE 0 END;
DROP TABLE preferences;
INSERT INTO klar_saved_views(user_id,list,views) SELECT user_id,list,json FROM saved_views
  WHERE CASE WHEN json_valid(json) THEN json_type(json)='array' ELSE 0 END;
DROP TABLE saved_views;
INSERT INTO klar_notifications(id,user_id,at,kind,params,entity,entity_id,read_at,dismissed_at)
  SELECT id,user_id,at,kind,params_json,entity,entity_id,read_at,dismissed_at FROM notifications;
DROP TABLE notifications;
`

// reportIndexesSQL puts the amounts into the two indexes the reports read, so a report never
// fetches the 136 000 lines one by one, and drops two indexes that a longer one covers (S34).
const reportIndexesSQL = `
DROP INDEX IF EXISTS journal_lines_account;
DROP INDEX IF EXISTS invoices_customer;
DROP INDEX IF EXISTS journal_lines_account_date;
DROP INDEX IF EXISTS journal_lines_vat;
DROP INDEX IF EXISTS journal_lines_entry;
CREATE INDEX journal_lines_account_date ON journal_lines(account_id, entry_date, id, base_debit, base_credit, entry_id, vat_code);
CREATE INDEX journal_lines_entry ON journal_lines(entry_id, account_id, entry_date, base_debit, base_credit);
CREATE INDEX journal_lines_vat ON journal_lines(entry_date, vat_code, generated, account_id, base_debit, base_credit, vat_base, entry_id) WHERE vat_code<>'';
CREATE INDEX journal_entries_reverses ON journal_entries(reverses_id, id) WHERE reverses_id IS NOT NULL;
DROP INDEX IF EXISTS bank_txn_status;
CREATE INDEX bank_txn_status ON bank_transactions(bank_account_id, status, txn_date, id, amount, currency);
CREATE INDEX invoices_open ON invoices(currency, outstanding) WHERE kind='invoice' AND status='issued';
CREATE INDEX bank_txn_state ON bank_transactions(status, txn_date, id);
DROP INDEX IF EXISTS customers_name;
CREATE INDEX customers_name ON customers(name COLLATE NOCASE, id);`

// invoiceBasesSQL fills base_claim and base_settled from what the invoice documents posted to
// receivables (invariant 4b of the plan). The migration and the seed run the same text, so a
// fresh and a migrated database agree.
const invoiceBasesSQL = `
UPDATE invoices SET
  base_claim=(SELECT COALESCE(SUM(jl.base_debit),0) FROM journal_lines jl
    WHERE jl.entry_id=invoices.entry_id AND jl.account_id=(SELECT id FROM accounts WHERE system_key='ar'))
WHERE kind='invoice' AND entry_id IS NOT NULL;
UPDATE invoices SET
  base_settled=(SELECT COALESCE(SUM(jl.base_credit),0) FROM payments p JOIN journal_lines jl ON jl.entry_id=p.entry_id
    WHERE p.invoice_id=invoices.id AND jl.account_id=(SELECT id FROM accounts WHERE system_key='ar'))
WHERE kind='invoice' AND entry_id IS NOT NULL;
UPDATE invoices SET base_settled=base_claim WHERE kind='invoice' AND status='credited';
`

func now() string { return time.Now().UTC().Format(time.RFC3339) }

// nextNumber returns the next value of a named sequence, formatted with a prefix.
func nextNumber(db DB, name, prefix string, width int) (string, error) {
	if f := factsOf(db); f != nil {
		last, err := lastNumber(db, name)
		if err != nil {
			return "", err
		}
		f.numbers[name] = last + 1
		return fmt.Sprintf("%s-%0*d", prefix, width, last+1), nil
	}
	var v int
	if err := db.QueryRow(`INSERT INTO counters(name,value) VALUES(?,1) ON CONFLICT(name) DO UPDATE SET value=value+1 RETURNING value`, name).Scan(&v); err != nil {
		return "", err
	}
	return fmt.Sprintf("%s-%0*d", prefix, width, v), nil
}
