package klar

import (
	"database/sql"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"sync"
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

// changeTx is the transaction of a change or a Run. It prepares the text of an Exec once
// and keeps the statement until the transaction ends (database/sql closes it then), which
// halves the time of a bulk change that runs one statement thousands of times. Query and
// QueryRow go straight to the transaction: their rows stay open while the caller reads
// them, and a second call with the same text would reset a shared statement under them.
type changeTx struct {
	*sql.Tx
	mu    sync.Mutex
	stmts map[string]*sql.Stmt
}

// maxStmts bounds the statements a changeTx keeps: a text built per call (an IN list)
// must not fill it.
const maxStmts = 64

func (t *changeTx) Exec(query string, args ...any) (sql.Result, error) {
	t.mu.Lock()
	st := t.stmts[query]
	if st == nil && len(t.stmts) < maxStmts {
		// A text that does not prepare gets its error from the plain Exec below.
		if made, err := t.Tx.Prepare(query); err == nil {
			if t.stmts == nil {
				t.stmts = map[string]*sql.Stmt{}
			}
			st, t.stmts[query] = made, made
		}
	}
	t.mu.Unlock()
	if st == nil {
		return t.Tx.Exec(query, args...)
	}
	return st.Exec(args...)
}

// Migration is one step of the application's schema. The list only grows at the end:
// versions rise from 1 and a migration that has been released is never edited. Each one
// runs once, in its own transaction.
//
// A database the application migrated before it used this package, with its own table
// migrations (a version column, and applied_at or at), is taken over on the first Open
// when its versions are exactly 1 to n and the build has at least n migrations: they
// count as run, the old table is renamed migrations_before_klar, and Open runs only what
// is new. So keep the old numbering and append. A table migrations of any other shape is
// left alone.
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
  token_hash TEXT PRIMARY KEY, user_id INTEGER NOT NULL, created_at TEXT NOT NULL, expires_at TEXT NOT NULL,
  last_seen_at TEXT, address TEXT NOT NULL DEFAULT '', second_factor_at TEXT);
CREATE INDEX IF NOT EXISTS klar_sessions_user ON klar_sessions(user_id);
CREATE TABLE IF NOT EXISTS klar_idempotency(
  user_id INTEGER NOT NULL, key TEXT NOT NULL, method TEXT NOT NULL, path TEXT NOT NULL,
  body_hash TEXT NOT NULL, status INTEGER NOT NULL, body TEXT NOT NULL, at TEXT NOT NULL,
  PRIMARY KEY(user_id, key));
CREATE INDEX IF NOT EXISTS klar_idempotency_at ON klar_idempotency(at);
CREATE TABLE IF NOT EXISTS klar_audit(
  id INTEGER PRIMARY KEY, at TEXT NOT NULL, user_id INTEGER, user_name TEXT NOT NULL DEFAULT '',
  action TEXT NOT NULL, entity TEXT NOT NULL DEFAULT '', entity_id INTEGER NOT NULL DEFAULT 0,
  summary TEXT NOT NULL DEFAULT '', detail TEXT NOT NULL DEFAULT '{}', idempotency_key TEXT NOT NULL DEFAULT '',
  tenant_id INTEGER);
CREATE INDEX IF NOT EXISTS klar_audit_at ON klar_audit(at, id);
CREATE INDEX IF NOT EXISTS klar_audit_entity ON klar_audit(entity, entity_id);
CREATE INDEX IF NOT EXISTS klar_audit_user ON klar_audit(user_id);
`

// laterColumns are the columns added to the package's tables after their first release,
// as table, column and declaration: a database made before gets them on Open, its rows
// kept (NULL or the default in the new column). klar_audit.tenant_id came with tenants
// (its index below); the klar_sessions columns with Config.SessionPolicy (a NULL
// last_seen_at reads as created_at).
var laterColumns = [][3]string{
	{"klar_audit", "tenant_id", "INTEGER"},
	{"klar_sessions", "last_seen_at", "TEXT"},
	{"klar_sessions", "address", "TEXT NOT NULL DEFAULT ''"},
	{"klar_sessions", "second_factor_at", "TEXT"},
}

// The index is not partial: with a partial index on the table, SQLite (built with STAT4)
// re-prepares every query with a bound "col=?" on klar_audit at each bind, which cost
// Ledger's seed 15-25 µs a lookup. The old partial index (klar_audit_tenant) is dropped.
const tenantIndex = `DROP INDEX IF EXISTS klar_audit_tenant;
CREATE INDEX IF NOT EXISTS klar_audit_tenant_at ON klar_audit(tenant_id, at, id)`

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
	// takes the write lock when it begins, so two changes never deadlock half way. The page
	// cache is 32 MB a connection (SQLite's own 2 MB made a count over 30 000 wide rows read
	// the file again each time), and all four connections stay open, or a burst would throw
	// away the caches it had just filled.
	dsn := "file:" + filepath.ToSlash(path) + "?_pragma=busy_timeout(5000)&_pragma=foreign_keys(1)&_pragma=journal_mode(WAL)&_pragma=synchronous(NORMAL)&_pragma=cache_size(-32768)&_txlock=immediate"
	db, err := sql.Open("sqlite", dsn)
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(4)
	db.SetMaxIdleConns(4)
	if _, err = db.Exec(ownTables); err != nil {
		db.Close()
		return nil, err
	}
	for _, c := range laterColumns {
		var has int
		if err = db.QueryRow(`SELECT count(*) FROM pragma_table_info(?) WHERE name=?`, c[0], c[1]).Scan(&has); err != nil {
			break
		}
		if has == 0 {
			// Another process may have added it between the check and here.
			if _, err = db.Exec(`ALTER TABLE ` + c[0] + ` ADD COLUMN ` + c[1] + ` ` + c[2]); err != nil {
				if !strings.Contains(err.Error(), "duplicate column name") {
					break
				}
				err = nil
			}
		}
	}
	if err == nil {
		_, err = db.Exec(tenantIndex)
	}
	if err != nil {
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
	if err := adopt(db, migrations, at); err != nil {
		return err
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

// adopt takes over a database that an application migrated before it used this package.
// It acts only when schema_migrations is empty, the application has migrations, and the
// database has a table migrations whose versions are exactly 1 to n with n no more than
// the application's count: then those versions move to schema_migrations (named from
// Config.Migrations, timed by the old applied_at or at column when it reads as a time,
// else by the clock) and the old table is renamed migrations_before_klar, all in one
// transaction. Any other table called migrations is the application's own and is left
// as it is. So Open runs only the migrations that are new.
func adopt(db *sql.DB, migrations []Migration, now time.Time) error {
	if len(migrations) == 0 {
		return nil
	}
	var mine, old, kept int
	if err := db.QueryRow(`SELECT count(*) FROM schema_migrations`).Scan(&mine); err != nil || mine > 0 {
		return err
	}
	if err := db.QueryRow(`SELECT count(*) FROM sqlite_master WHERE type='table' AND name='migrations'`).Scan(&old); err != nil || old == 0 {
		return err
	}
	if err := db.QueryRow(`SELECT count(*) FROM sqlite_master WHERE name='migrations_before_klar'`).Scan(&kept); err != nil || kept > 0 {
		return err
	}
	timeColumn, hasVersion := "", false
	rows, err := db.Query(`SELECT name FROM pragma_table_info('migrations')`)
	if err != nil {
		return err
	}
	for rows.Next() {
		var name string
		if err = rows.Scan(&name); err != nil {
			rows.Close()
			return err
		}
		switch strings.ToLower(name) {
		case "version":
			hasVersion = true
		case "applied_at":
			timeColumn = "applied_at"
		case "at":
			if timeColumn == "" {
				timeColumn = "at"
			}
		}
	}
	rows.Close()
	if err = rows.Err(); err != nil || !hasVersion {
		return err
	}
	at := "NULL"
	if timeColumn != "" {
		at = timeColumn
	}
	tx, err := db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	rows, err = tx.Query(`SELECT version,` + at + ` FROM migrations ORDER BY version`)
	if err != nil {
		return err
	}
	type done struct {
		version int
		at      string
	}
	var found []done
	for rows.Next() {
		var v, when any
		if err = rows.Scan(&v, &when); err != nil {
			rows.Close()
			return err
		}
		n, ok := v.(int64)
		if !ok || n != int64(len(found)+1) || n > int64(len(migrations)) {
			rows.Close()
			return nil // not a list of versions this application made: leave it alone
		}
		found = append(found, done{int(n), oldTime(when, now)})
	}
	rows.Close()
	if err = rows.Err(); err != nil || len(found) == 0 {
		return err
	}
	for _, d := range found {
		if _, err = tx.Exec(`INSERT INTO schema_migrations(version,name,applied_at) VALUES(?,?,?)`, d.version, migrations[d.version-1].Name, d.at); err != nil {
			return err
		}
	}
	if _, err = tx.Exec(`ALTER TABLE migrations RENAME TO migrations_before_klar`); err != nil {
		return err
	}
	return tx.Commit()
}

// oldTime reads the time an older runner stored: RFC 3339 (or SQLite's "YYYY-MM-DD
// HH:MM:SS") text, or Unix seconds. Anything else is the clock.
func oldTime(v any, now time.Time) string {
	switch t := v.(type) {
	case int64:
		if t > 0 {
			return stamp(time.Unix(t, 0))
		}
	case float64:
		if t > 0 {
			return stamp(time.Unix(int64(t), 0))
		}
	case time.Time:
		return stamp(t)
	case string, []byte:
		s := strings.TrimSpace(fmt.Sprint(t))
		if b, ok := t.([]byte); ok {
			s = strings.TrimSpace(string(b))
		}
		for _, layout := range []string{time.RFC3339Nano, "2006-01-02 15:04:05", "2006-01-02T15:04:05", "2006-01-02"} {
			if p, err := time.Parse(layout, s); err == nil {
				return stamp(p)
			}
		}
	}
	return stamp(now)
}

// stamp is the one writer of a stored moment: UTC RFC 3339 text, which sorts as time.
func stamp(t time.Time) string { return t.UTC().Format(time.RFC3339) }
