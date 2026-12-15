package main

import (
	"database/sql"
	"fmt"
	"os"
	"path/filepath"
	"time"

	_ "modernc.org/sqlite"
)

// Store owns the SQLite handle. Reads use the pool; every write runs in one
// transaction opened with `_txlock=immediate` so that writers queue instead of
// failing with SQLITE_BUSY while a reader upgrades.
type Store struct{ db *sql.DB }

// DB is what both *sql.DB and *sql.Tx offer; handlers use it so one function serves both.
type DB interface {
	Exec(string, ...any) (sql.Result, error)
	Query(string, ...any) (*sql.Rows, error)
	QueryRow(string, ...any) *sql.Row
}

// stmtTx is a transaction that prepares each statement text once and reuses it: the seed
// runs the same few INSERTs tens of thousands of times. It implements DB. The statements
// belong to the transaction and close with it.
type stmtTx struct {
	tx    *sql.Tx
	cache map[string]*sql.Stmt
}

func newStmtTx(tx *sql.Tx) *stmtTx { return &stmtTx{tx: tx, cache: map[string]*sql.Stmt{}} }

func (s *stmtTx) stmt(query string) (*sql.Stmt, error) {
	if st, ok := s.cache[query]; ok {
		return st, nil
	}
	st, err := s.tx.Prepare(query)
	if err != nil {
		return nil, err
	}
	s.cache[query] = st
	return st, nil
}

func (s *stmtTx) Exec(query string, args ...any) (sql.Result, error) {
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
		return s.tx.QueryRow(query, args...)
	}
	return st.QueryRow(args...)
}

func openStore(path string) (*Store, error) {
	if path != ":memory:" {
		if err := os.MkdirAll(filepath.Dir(path), 0700); err != nil {
			return nil, err
		}
	}
	db, err := sql.Open("sqlite", path+"?_pragma=busy_timeout(5000)&_pragma=foreign_keys(1)&_pragma=journal_mode(WAL)&_pragma=synchronous(NORMAL)&_txlock=immediate")
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(4)
	s := &Store{db: db}
	if err := s.migrate(); err != nil {
		_ = db.Close()
		return nil, err
	}
	return s, nil
}

type migration struct {
	version int
	name    string
	sql     string
}

// migrations only ever grow at the end. Each one runs once, in its own transaction.
var migrations = []migration{
	{1, "core schema", `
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
	{2, "search helpers", `
CREATE INDEX invoices_number ON invoices(number);
CREATE INDEX audit_log_user ON audit_log(user_id);
`},
	{3, "roles, users, hashed sessions, version", `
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
	{4, "idempotency per user with body hash, audit summary and key", `
DROP TABLE idempotency;
CREATE TABLE idempotency(
  user_id INTEGER NOT NULL, key TEXT NOT NULL, method TEXT NOT NULL, path TEXT NOT NULL,
  body_hash TEXT NOT NULL, status INTEGER NOT NULL, body TEXT NOT NULL, at TEXT NOT NULL,
  PRIMARY KEY(user_id, key));
ALTER TABLE audit_log ADD COLUMN summary TEXT NOT NULL DEFAULT '';
ALTER TABLE audit_log ADD COLUMN idempotency_key TEXT;
`},
	{5, "preferences per user", `
CREATE TABLE preferences(
  user_id INTEGER PRIMARY KEY REFERENCES users(id),
  json TEXT NOT NULL);
`},
	{6, "customer details and saved views", `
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
	{7, "ledger foundation: chart, VAT codes, period balances", foundationSQL()},
	{8, "journal: exchange rates and the reversal link", `
CREATE TABLE exchange_rates(
  currency TEXT NOT NULL, rate_date TEXT NOT NULL, rate_ppm INTEGER NOT NULL,
  source TEXT NOT NULL DEFAULT 'seed' CHECK(source IN ('seed','simulated')),
  PRIMARY KEY(currency, rate_date));
ALTER TABLE journal_entries ADD COLUMN reversed_by_id INTEGER REFERENCES journal_entries(id);
UPDATE journal_entries SET reversed_by_id=(SELECT r.id FROM journal_entries r WHERE r.reverses_id=journal_entries.id);
CREATE INDEX journal_entries_author ON journal_entries(created_by);
`},
}

func (s *Store) migrate() error {
	if _, err := s.db.Exec(`CREATE TABLE IF NOT EXISTS schema_migrations(version INTEGER PRIMARY KEY, name TEXT NOT NULL, applied_at TEXT NOT NULL)`); err != nil {
		return err
	}
	for _, m := range migrations {
		var found int
		if err := s.db.QueryRow(`SELECT COUNT(*) FROM schema_migrations WHERE version=?`, m.version).Scan(&found); err != nil {
			return err
		}
		if found > 0 {
			continue
		}
		tx, err := s.db.Begin()
		if err != nil {
			return err
		}
		if _, err := tx.Exec(m.sql); err != nil {
			_ = tx.Rollback()
			return fmt.Errorf("migration %d (%s): %w", m.version, m.name, err)
		}
		if _, err := tx.Exec(`INSERT INTO schema_migrations(version,name,applied_at) VALUES(?,?,?)`, m.version, m.name, now()); err != nil {
			_ = tx.Rollback()
			return err
		}
		if err := tx.Commit(); err != nil {
			return err
		}
	}
	return nil
}

func now() string { return time.Now().UTC().Format(time.RFC3339) }

// nextNumber returns the next value of a named sequence, formatted with a prefix.
func nextNumber(db DB, name, prefix string, width int) (string, error) {
	if _, err := db.Exec(`INSERT INTO counters(name,value) VALUES(?,1) ON CONFLICT(name) DO UPDATE SET value=value+1`, name); err != nil {
		return "", err
	}
	var v int
	if err := db.QueryRow(`SELECT value FROM counters WHERE name=?`, name).Scan(&v); err != nil {
		return "", err
	}
	return fmt.Sprintf("%s-%0*d", prefix, width, v), nil
}
