package klar

import (
	"database/sql"
	"fmt"
	"os"
	"path/filepath"
	"time"

	_ "modernc.org/sqlite"
)

// DB is what both the database and a transaction offer. A handler uses [Ctx.DB], which is
// the transaction in a change, so one function serves both.
type DB interface {
	Exec(query string, args ...any) (sql.Result, error)
	Query(query string, args ...any) (*sql.Rows, error)
	QueryRow(query string, args ...any) *sql.Row
}

// Migration is one step of the application's schema. The list only grows at the end:
// versions rise from 1 and a migration that has been released is never edited. Each one
// runs once, in its own transaction.
type Migration struct {
	Version int
	Name    string
	SQL     string
}

// ownTables are the tables of the package. They are made before the application's
// migrations, so a migration may read or fill them.
const ownTables = `
CREATE TABLE IF NOT EXISTS schema_migrations(version INTEGER PRIMARY KEY, name TEXT NOT NULL, applied_at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS klar_sessions(
  token_hash TEXT PRIMARY KEY, user_id INTEGER NOT NULL, created_at TEXT NOT NULL, expires_at TEXT NOT NULL);
CREATE INDEX IF NOT EXISTS klar_sessions_user ON klar_sessions(user_id);
CREATE TABLE IF NOT EXISTS klar_idempotency(
  user_id INTEGER NOT NULL, key TEXT NOT NULL, method TEXT NOT NULL, path TEXT NOT NULL,
  body_hash TEXT NOT NULL, status INTEGER NOT NULL, body TEXT NOT NULL, at TEXT NOT NULL,
  PRIMARY KEY(user_id, key));
CREATE INDEX IF NOT EXISTS klar_idempotency_at ON klar_idempotency(at);
CREATE TABLE IF NOT EXISTS klar_audit(
  id INTEGER PRIMARY KEY, at TEXT NOT NULL, user_id INTEGER, user_name TEXT NOT NULL DEFAULT '',
  action TEXT NOT NULL, entity TEXT NOT NULL DEFAULT '', entity_id INTEGER NOT NULL DEFAULT 0,
  summary TEXT NOT NULL DEFAULT '', detail TEXT NOT NULL DEFAULT '{}', idempotency_key TEXT NOT NULL DEFAULT '');
CREATE INDEX IF NOT EXISTS klar_audit_at ON klar_audit(at, id);
CREATE INDEX IF NOT EXISTS klar_audit_entity ON klar_audit(entity, entity_id);
CREATE INDEX IF NOT EXISTS klar_audit_user ON klar_audit(user_id);
`

func openDB(path string) (*sql.DB, error) {
	if path == "" {
		return nil, fmt.Errorf("klar: Config.Database is empty")
	}
	if dir := filepath.Dir(path); dir != "." {
		if err := os.MkdirAll(dir, 0o700); err != nil {
			return nil, err
		}
	}
	// WAL with a busy timeout lets readers go on while one request writes; a transaction
	// takes the write lock when it begins, so two changes never deadlock half way.
	dsn := "file:" + filepath.ToSlash(path) + "?_pragma=busy_timeout(5000)&_pragma=foreign_keys(1)&_pragma=journal_mode(WAL)&_pragma=synchronous(NORMAL)&_txlock=immediate"
	db, err := sql.Open("sqlite", dsn)
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(4)
	if _, err = db.Exec(ownTables); err != nil {
		db.Close()
		return nil, err
	}
	return db, nil
}

func migrate(db *sql.DB, migrations []Migration, at time.Time) error {
	for i, m := range migrations {
		if m.Version != i+1 {
			return fmt.Errorf("klar: migration %q has version %d, expected %d: versions rise from 1 with no gaps", m.Name, m.Version, i+1)
		}
	}
	var current int
	if err := db.QueryRow(`SELECT COALESCE(MAX(version),0) FROM schema_migrations`).Scan(&current); err != nil {
		return err
	}
	if current > len(migrations) {
		return fmt.Errorf("klar: the database is at schema %d, but this build knows only %d: it was made by a newer build", current, len(migrations))
	}
	for _, m := range migrations[current:] {
		tx, err := db.Begin()
		if err != nil {
			return err
		}
		if _, err = tx.Exec(m.SQL); err != nil {
			tx.Rollback()
			return fmt.Errorf("klar: migration %d %s: %w", m.Version, m.Name, err)
		}
		if _, err = tx.Exec(`INSERT INTO schema_migrations(version,name,applied_at) VALUES(?,?,?)`, m.Version, m.Name, stamp(at)); err != nil {
			tx.Rollback()
			return err
		}
		if err = tx.Commit(); err != nil {
			return err
		}
	}
	return nil
}

// stamp is the one writer of a stored moment: UTC RFC 3339 text, which sorts as time.
func stamp(t time.Time) string { return t.UTC().Format(time.RFC3339) }
