package main

import (
	"crypto/rand"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"time"

	_ "modernc.org/sqlite"
)

// DB is what both *sql.DB and *sql.Tx offer; handlers use it so one function serves the pool
// and a transaction.
type DB interface {
	Exec(string, ...any) (sql.Result, error)
	Query(string, ...any) (*sql.Rows, error)
	QueryRow(string, ...any) *sql.Row
}

type Store struct{ db *sql.DB }

func openStore(path string) (*Store, error) {
	if dir := filepath.Dir(path); dir != "." {
		if err := os.MkdirAll(dir, 0o700); err != nil {
			return nil, err
		}
	}
	db, err := sql.Open("sqlite", "file:"+filepath.ToSlash(path)+"?_pragma=busy_timeout(5000)&_pragma=foreign_keys(1)&_pragma=journal_mode(WAL)&_pragma=synchronous(NORMAL)&_txlock=immediate")
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(4)
	s := &Store{db}
	if err = s.migrate(time.Now()); err != nil {
		db.Close()
		return nil, err
	}
	return s, nil
}

// migrate applies the migrations that are not recorded yet, each in its own transaction.
func (s *Store) migrate(at time.Time) error {
	if _, err := s.db.Exec(`CREATE TABLE IF NOT EXISTS schema_migrations(version INTEGER PRIMARY KEY, name TEXT NOT NULL, applied_at TEXT NOT NULL)`); err != nil {
		return err
	}
	var current int
	if err := s.db.QueryRow(`SELECT COALESCE(MAX(version),0) FROM schema_migrations`).Scan(&current); err != nil {
		return err
	}
	for _, m := range migrations {
		if m.version <= current {
			continue
		}
		tx, err := s.db.Begin()
		if err != nil {
			return err
		}
		if _, err = tx.Exec(m.sql); err != nil {
			tx.Rollback()
			return fmt.Errorf("migration %d %s: %w", m.version, m.name, err)
		}
		if _, err = tx.Exec(`INSERT INTO schema_migrations(version,name,applied_at) VALUES(?,?,?)`, m.version, m.name, stamp(at)); err != nil {
			tx.Rollback()
			return err
		}
		if err = tx.Commit(); err != nil {
			return err
		}
	}
	return nil
}

func (s *Store) schemaVersion() int {
	var v int
	_ = s.db.QueryRow(`SELECT COALESCE(MAX(version),0) FROM schema_migrations`).Scan(&v)
	return v
}

// stamp is the one writer of a stored moment: UTC RFC 3339 text.
func stamp(t time.Time) string { return t.UTC().Format(time.RFC3339) }

// millis is the one writer of a moment in an answer: Unix milliseconds.
func millis(t time.Time) int64 { return t.UnixMilli() }

// parseStamp reads a stored moment; a text that does not read gives the zero time.
func parseStamp(s string) time.Time {
	t, err := time.Parse(time.RFC3339, s)
	if err != nil {
		return time.Time{}
	}
	return t
}

// stampMillis turns a stored moment into milliseconds for an answer.
func stampMillis(s string) int64 { return millis(parseStamp(s)) }

// nextNumber hands out the next integer of a named sequence (incident numbers start at 1000).
func nextNumber(db DB, name string, first int64) (int64, error) {
	if _, err := db.Exec(`INSERT OR IGNORE INTO sequences(name,next) VALUES(?,?)`, name, first); err != nil {
		return 0, err
	}
	var n int64
	if err := db.QueryRow(`UPDATE sequences SET next=next+1 WHERE name=? RETURNING next-1`, name).Scan(&n); err != nil {
		return 0, err
	}
	return n, nil
}

func randomToken() string {
	var b [32]byte
	if _, err := rand.Read(b[:]); err != nil {
		panic(err)
	}
	return hex.EncodeToString(b[:])
}

func hashToken(token string) string {
	sum := sha256.Sum256([]byte(token))
	return hex.EncodeToString(sum[:])
}

// placeholders returns "?,?,?" for n values.
func placeholders(n int) string {
	if n <= 0 {
		return ""
	}
	return strings.TrimSuffix(strings.Repeat("?,", n), ",")
}
