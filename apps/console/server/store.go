package main

import (
	"database/sql"
	"fmt"
	"os"
	"path/filepath"
	"time"

	_ "modernc.org/sqlite"
)

// Store owns the SQLite handle. Writes run in one transaction opened with
// `_txlock=immediate`, so writers queue instead of failing with SQLITE_BUSY.
type Store struct{ db *sql.DB }

// DB is what both *sql.DB and *sql.Tx offer; handlers use it so one function serves both.
type DB interface {
	Exec(string, ...any) (sql.Result, error)
	Query(string, ...any) (*sql.Rows, error)
	QueryRow(string, ...any) *sql.Row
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
// Indexes of the big tables are created by the seeder of their area, after the bulk
// insert (see seedIndexes); the migration holds primary keys and unique constraints.
var migrations = []migration{
	{1, "core schema", `
CREATE TABLE tenants(
  id INTEGER PRIMARY KEY, slug TEXT NOT NULL UNIQUE, name TEXT NOT NULL,
  org_number TEXT NOT NULL DEFAULT '', vat_id TEXT NOT NULL DEFAULT '', country TEXT NOT NULL,
  address_line TEXT NOT NULL DEFAULT '', postal_code TEXT NOT NULL DEFAULT '', city TEXT NOT NULL DEFAULT '',
  region TEXT NOT NULL CHECK(region IN ('eu','us')), industry TEXT NOT NULL DEFAULT '',
  status TEXT NOT NULL CHECK(status IN ('trial','active','suspended','cancelled','pendingDeletion')),
  plan_key TEXT NOT NULL, currency TEXT NOT NULL, seats INTEGER NOT NULL DEFAULT 1,
  mrr_nok_minor INTEGER NOT NULL DEFAULT 0, tags TEXT NOT NULL DEFAULT '',
  billing_email TEXT NOT NULL DEFAULT '', timezone TEXT NOT NULL DEFAULT 'Europe/Oslo', theme TEXT,
  support_access_until TEXT, credit_balance_minor INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL, last_activity_at TEXT NOT NULL, trial_ends_at TEXT, trial_extensions INTEGER NOT NULL DEFAULT 0,
  suspended_at TEXT, suspended_cause TEXT CHECK(suspended_cause IN ('manual','dunning')),
  suspended_reason TEXT NOT NULL DEFAULT '', suspended_by_name TEXT NOT NULL DEFAULT '',
  closed_at TEXT, delete_after TEXT, version INTEGER NOT NULL DEFAULT 1);
CREATE TABLE roles(
  id INTEGER PRIMARY KEY, tenant_id INTEGER REFERENCES tenants(id), key TEXT NOT NULL, name TEXT NOT NULL,
  description TEXT NOT NULL DEFAULT '', base_role_id INTEGER REFERENCES roles(id), version INTEGER NOT NULL DEFAULT 1,
  UNIQUE(tenant_id, key));
CREATE TABLE role_permissions(
  role_id INTEGER NOT NULL REFERENCES roles(id), permission TEXT NOT NULL,
  access TEXT NOT NULL CHECK(access IN ('granted','denied')), PRIMARY KEY(role_id, permission));
CREATE TABLE users(
  id INTEGER PRIMARY KEY, kind TEXT NOT NULL CHECK(kind IN ('staff','member')),
  tenant_id INTEGER REFERENCES tenants(id), staff_role TEXT, role_id INTEGER REFERENCES roles(id),
  email TEXT NOT NULL UNIQUE COLLATE NOCASE, name TEXT NOT NULL, password_hash TEXT NOT NULL DEFAULT '',
  active INTEGER NOT NULL DEFAULT 1, mfa TEXT NOT NULL DEFAULT 'none' CHECK(mfa IN ('none','totp')),
  last_seen_at TEXT, created_at TEXT NOT NULL, version INTEGER NOT NULL DEFAULT 1);
CREATE TABLE sessions(
  token_hash TEXT PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users(id), created_at TEXT NOT NULL,
  expires_at TEXT NOT NULL, last_seen_at TEXT NOT NULL, ip TEXT NOT NULL DEFAULT '',
  user_agent TEXT NOT NULL DEFAULT '', impersonation_id INTEGER);
CREATE INDEX sessions_user ON sessions(user_id);
CREATE TABLE preferences(user_id INTEGER PRIMARY KEY REFERENCES users(id), json TEXT NOT NULL);
CREATE TABLE idempotency(
  user_id INTEGER NOT NULL, key TEXT NOT NULL, method TEXT NOT NULL, path TEXT NOT NULL, body_hash TEXT NOT NULL,
  status INTEGER NOT NULL, body TEXT NOT NULL, at TEXT NOT NULL, PRIMARY KEY(user_id, key));
CREATE TABLE saved_views(
  user_id INTEGER NOT NULL, list TEXT NOT NULL, json TEXT NOT NULL, PRIMARY KEY(user_id, list));
CREATE TABLE audit_log(
  id INTEGER PRIMARY KEY, at TEXT NOT NULL, user_id INTEGER, user_name TEXT NOT NULL,
  action TEXT NOT NULL, entity TEXT NOT NULL, entity_id INTEGER, summary TEXT NOT NULL DEFAULT '',
  detail TEXT NOT NULL DEFAULT '', idempotency_key TEXT NOT NULL DEFAULT '', tenant_id INTEGER,
  actor_kind TEXT NOT NULL DEFAULT 'user' CHECK(actor_kind IN ('user','staff','apiKey','system')),
  ip TEXT NOT NULL DEFAULT '', user_agent TEXT NOT NULL DEFAULT '',
  on_behalf_of_id INTEGER, on_behalf_of_name TEXT NOT NULL DEFAULT '');
CREATE TABLE invitations(
  id INTEGER PRIMARY KEY, tenant_id INTEGER NOT NULL REFERENCES tenants(id), email TEXT NOT NULL,
  role_id INTEGER NOT NULL REFERENCES roles(id),
  status TEXT NOT NULL CHECK(status IN ('pending','accepted','expired','revoked')),
  token_hash TEXT NOT NULL UNIQUE, invited_by INTEGER REFERENCES users(id), invited_by_name TEXT NOT NULL DEFAULT '',
  created_at TEXT NOT NULL, expires_at TEXT NOT NULL, accepted_at TEXT, revoked_at TEXT, revoked_by INTEGER,
  sent_count INTEGER NOT NULL DEFAULT 1);
CREATE UNIQUE INDEX invitations_pending ON invitations(tenant_id, email) WHERE status='pending';
CREATE TABLE plans(
  id INTEGER PRIMARY KEY, key TEXT NOT NULL UNIQUE, name TEXT NOT NULL, rank INTEGER NOT NULL,
  description TEXT NOT NULL DEFAULT '', public INTEGER NOT NULL DEFAULT 1, archived_at TEXT,
  features TEXT NOT NULL DEFAULT '[]', version INTEGER NOT NULL DEFAULT 1);
CREATE TABLE plan_prices(
  plan_id INTEGER NOT NULL REFERENCES plans(id), version INTEGER NOT NULL, currency TEXT NOT NULL,
  monthly_minor INTEGER NOT NULL, annual_minor INTEGER NOT NULL, seat_minor INTEGER NOT NULL,
  effective_from TEXT NOT NULL, PRIMARY KEY(plan_id, version, currency));
CREATE TABLE plan_limits(
  plan_id INTEGER NOT NULL REFERENCES plans(id), metric TEXT NOT NULL, included INTEGER NOT NULL,
  hard_cap INTEGER NOT NULL DEFAULT 0 CHECK(hard_cap IN (0,1)), PRIMARY KEY(plan_id, metric));
CREATE TABLE fx_rates(
  month TEXT NOT NULL, currency TEXT NOT NULL, nok_num INTEGER NOT NULL, nok_den INTEGER NOT NULL,
  PRIMARY KEY(month, currency));
CREATE TABLE platform_settings(id INTEGER PRIMARY KEY CHECK(id = 1), json TEXT NOT NULL, version INTEGER NOT NULL DEFAULT 1);
CREATE TABLE number_series(name TEXT PRIMARY KEY, next INTEGER NOT NULL);
`},
	{2, "impersonations", `
CREATE TABLE impersonations(
  id INTEGER PRIMARY KEY, staff_id INTEGER NOT NULL REFERENCES users(id), member_id INTEGER NOT NULL REFERENCES users(id),
  tenant_id INTEGER NOT NULL REFERENCES tenants(id), reason TEXT NOT NULL,
  mode TEXT NOT NULL CHECK(mode IN ('read','write')), started_at TEXT NOT NULL, ends_at TEXT NOT NULL, ended_at TEXT,
  end_reason TEXT CHECK(end_reason IN ('stopped','expired','signedOut','accessRevoked')), writes INTEGER NOT NULL DEFAULT 0);
`},
	{3, "notifications", `
CREATE TABLE notifications(
  id INTEGER PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users(id), kind TEXT NOT NULL, params TEXT NOT NULL DEFAULT '{}',
  entity TEXT NOT NULL DEFAULT '', entity_id INTEGER, tenant_id INTEGER, at TEXT NOT NULL, read_at TEXT);
CREATE INDEX notifications_user ON notifications(user_id, at);
`},
}

// lastSchema is the version the health route reports.
func lastSchema() int { return migrations[len(migrations)-1].version }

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
		if _, err := tx.Exec(`INSERT INTO schema_migrations(version,name,applied_at) VALUES(?,?,?)`, m.version, m.name, stamp(time.Now())); err != nil {
			_ = tx.Rollback()
			return err
		}
		if err := tx.Commit(); err != nil {
			return err
		}
	}
	return nil
}

// stamp is the one writer of a stored moment: UTC RFC 3339 text.
func stamp(t time.Time) string { return t.UTC().Format(time.RFC3339) }

// nextNumber returns the next value of a named series, formatted `<prefix>-<year>-<n>`
// when year is not empty, else `<prefix>-<n>`. It is gapless inside the caller's transaction.
func nextNumber(db DB, name, prefix, year string, width int) (string, error) {
	if _, err := db.Exec(`INSERT INTO number_series(name,next) VALUES(?,2) ON CONFLICT(name) DO UPDATE SET next=next+1`, name); err != nil {
		return "", err
	}
	var next int
	if err := db.QueryRow(`SELECT next FROM number_series WHERE name=?`, name).Scan(&next); err != nil {
		return "", err
	}
	n := next - 1
	if year != "" {
		return fmt.Sprintf("%s-%s-%0*d", prefix, year, width, n), nil
	}
	return fmt.Sprintf("%s-%0*d", prefix, width, n), nil
}

// sweepIdempotency deletes answers older than 24 hours.
func (s *Store) sweepIdempotency(now time.Time) error {
	_, err := s.db.Exec(`DELETE FROM idempotency WHERE at < ?`, stamp(now.Add(-24*time.Hour)))
	return err
}
