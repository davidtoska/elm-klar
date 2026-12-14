package main

import (
	"database/sql"
	"fmt"
	"time"
)

// A migration is SQL plus an optional Go backfill that runs in the same transaction.
// The version of an entry is its position at commit time: version 1 is the legacy
// CREATE TABLE IF NOT EXISTS functions (store.go, connections.go, workplace.go), the
// first entry here is version 2. The list only grows at the end; a committed entry is
// never edited. Every added column has a DEFAULT.
type migration struct {
	name  string
	sql   string
	after func(tx *sql.Tx) error
}

var migrations = []migration{
	{name: "foundation", sql: `
CREATE TABLE audit_log(
 id INTEGER PRIMARY KEY AUTOINCREMENT,
 at INTEGER NOT NULL,
 user_id TEXT NOT NULL DEFAULT '',
 user_name TEXT NOT NULL DEFAULT '',
 action TEXT NOT NULL,
 entity TEXT NOT NULL DEFAULT '',
 entity_id TEXT NOT NULL DEFAULT '',
 summary TEXT NOT NULL DEFAULT '',
 detail TEXT NOT NULL DEFAULT '{}',
 idempotency_key TEXT NOT NULL DEFAULT '');
CREATE INDEX audit_log_at ON audit_log(at,id);
CREATE INDEX audit_log_entity ON audit_log(entity,entity_id);
CREATE INDEX audit_log_user ON audit_log(user_id);
CREATE TABLE api_idempotency(
 user_id TEXT NOT NULL,
 key TEXT NOT NULL,
 method TEXT NOT NULL,
 path TEXT NOT NULL,
 body_hash TEXT NOT NULL,
 status INTEGER NOT NULL,
 body TEXT NOT NULL,
 at INTEGER NOT NULL,
 PRIMARY KEY(user_id,key));
CREATE INDEX api_idempotency_at ON api_idempotency(at);
CREATE TABLE saved_views(
 owner_email TEXT NOT NULL,
 list TEXT NOT NULL,
 json TEXT NOT NULL DEFAULT '{}',
 PRIMARY KEY(owner_email,list));`},
	{name: "user settings", sql: `
CREATE TABLE user_settings(
 email TEXT PRIMARY KEY,
 json TEXT NOT NULL DEFAULT '{}',
 preferences TEXT NOT NULL DEFAULT '{}',
 version INTEGER NOT NULL DEFAULT 1);`},
}

// schemaVersion is the number of the last migration (health reports it).
var schemaVersion = 1 + len(migrations)

// migrate runs after the legacy CREATE functions. Opening an already migrated database
// changes nothing.
func (s *store) migrate() error {
	if _, err := s.db.Exec(`CREATE TABLE IF NOT EXISTS schema_migrations(version INTEGER PRIMARY KEY, name TEXT NOT NULL, applied_at TEXT NOT NULL)`); err != nil {
		return err
	}
	stamp := func() string { return time.Now().UTC().Format(time.RFC3339) }
	if _, err := s.db.Exec("INSERT OR IGNORE INTO schema_migrations(version,name,applied_at) VALUES(1,'legacy tables',?)", stamp()); err != nil {
		return err
	}
	for i, m := range migrations {
		version := i + 2
		var done int
		if err := s.db.QueryRow("SELECT COUNT(*) FROM schema_migrations WHERE version=?", version).Scan(&done); err != nil {
			return err
		}
		if done > 0 {
			continue
		}
		tx, err := s.db.Begin()
		if err != nil {
			return err
		}
		if _, err = tx.Exec(m.sql); err == nil && m.after != nil {
			err = m.after(tx)
		}
		if err == nil {
			_, err = tx.Exec("INSERT INTO schema_migrations(version,name,applied_at) VALUES(?,?,?)", version, m.name, stamp())
		}
		if err != nil {
			tx.Rollback()
			return fmt.Errorf("migration %d (%s): %w", version, m.name, err)
		}
		if err = tx.Commit(); err != nil {
			return err
		}
	}
	// Idempotency answers live 24 hours (COMMON 1.8).
	_, err := s.db.Exec("DELETE FROM api_idempotency WHERE at < ?", time.Now().Add(-24*time.Hour).UnixMilli())
	return err
}
