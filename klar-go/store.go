package klar

import (
	"database/sql"
	"fmt"
	"os"
	"path/filepath"
	"strconv"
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

// changeTx is the transaction of a change, a Run or Migration.After. It prepares the text of an Exec once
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
// After is for the step SQL cannot write, such as a new column whose values are computed in
// Go. It runs after SQL, which may then be "", in the same transaction: an error from either
// undoes both, and Open answers it. db.Exec keeps the statement of each query text, as in a
// change, so a loop writes ? and arguments. Nothing of the application is open yet: After has
// only db. Read the rows into a slice and close them before writing to the table they come from.
//
//	{Version: 7, Name: "search text", SQL: `ALTER TABLE orders ADD COLUMN search TEXT NOT NULL DEFAULT ''`,
//		After: func(db klar.DB) error {
//			orders, err := allOrders(db)
//			if err != nil {
//				return err
//			}
//			for _, o := range orders {
//				if _, err := db.Exec(`UPDATE orders SET search=? WHERE id=?`, searchText(o), o.ID); err != nil {
//					return err
//				}
//			}
//			return nil
//		}},
//
// A database the application migrated before it used this package, with its own table
// migrations (a version column, and applied_at or at), is taken over on the first Open
// when its versions are exactly 1 to n and the build has at least n migrations: they
// count as run, the old table is renamed migrations_before_klar, and Open runs only what
// is new. So keep the old numbering and append. A table migrations of any other shape is
// left alone.
//
// An old table that is already called schema_migrations is taken over by the same rule: it
// has a version column, no others than applied_at or at and name, and exactly the versions 1
// to n that the build knows. One in the package's own shape (version INTEGER PRIMARY KEY, name
// TEXT, applied_at TEXT) is used as it is; any other is rebuilt in that shape, with the
// versions and their times kept and the names of Config.Migrations. Since the package needs
// that name for its own table, anything else (a gap, a version that is not a whole number,
// more versions than the build has, a column the package does not know) is an error from Open
// that says what was found, and the table is left as it is.
type Migration struct {
	Version int
	Name    string
	SQL     string
	After   func(db DB) error
}

const schemaMigrations = `
CREATE TABLE IF NOT EXISTS schema_migrations(version INTEGER PRIMARY KEY, name TEXT NOT NULL, applied_at TEXT NOT NULL);
`

// ownTables are the tables of the package. They are made before the application's
// migrations, so a migration may read or fill them. The rowid at the end of the first two
// indexes of klar_notifications gives a user's notices in the order of their ids.
const ownTables = schemaMigrations + `CREATE TABLE IF NOT EXISTS klar_sessions(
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
CREATE TABLE IF NOT EXISTS klar_preferences(user_id INTEGER PRIMARY KEY, json TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS klar_saved_views(
  user_id INTEGER NOT NULL, list TEXT NOT NULL, views TEXT NOT NULL, default_view TEXT,
  PRIMARY KEY(user_id, list)) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS klar_notifications(
  id INTEGER PRIMARY KEY, user_id INTEGER NOT NULL, at TEXT NOT NULL, kind TEXT NOT NULL,
  params TEXT NOT NULL DEFAULT '{}', entity TEXT NOT NULL DEFAULT '', entity_id INTEGER NOT NULL DEFAULT 0,
  read_at TEXT, dismissed_at TEXT);
CREATE INDEX IF NOT EXISTS klar_notifications_user ON klar_notifications(user_id, dismissed_at);
CREATE INDEX IF NOT EXISTS klar_notifications_unread ON klar_notifications(user_id, dismissed_at, read_at);
CREATE INDEX IF NOT EXISTS klar_notifications_entity ON klar_notifications(entity, entity_id);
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
	if err := adoptOwn(db, migrations, at); err != nil {
		return err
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
		if m.After != nil {
			if err = m.After(&changeTx{Tx: tx}); err != nil {
				tx.Rollback()
				return fmt.Errorf("klar: migration %d %s: After: %w", m.Version, m.Name, err)
			}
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

// adoptOwn checks the table schema_migrations, which an application's own runner may have made
// before the package came (CREATE TABLE IF NOT EXISTS in ownTables leaves it as it is), and
// rebuilds it when it is not in the package's shape. The versions are read in either case: a
// gap would make migrate, which goes by the highest, skip a migration that never ran.
func adoptOwn(db *sql.DB, migrations []Migration, now time.Time) error {
	at, ours, err := oldShape(db)
	if err != nil {
		return err
	}
	if ours {
		_, err = oldVersions(db, at, now)
		return err
	}
	tx, err := db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	// Looked at again under the write lock: another process may have rebuilt it meanwhile.
	if at, ours, err = oldShape(tx); err != nil || ours {
		return err
	}
	times, err := oldVersions(tx, at, now)
	if err != nil {
		return err
	}
	if len(times) > len(migrations) {
		return fmt.Errorf("klar: the database has a table schema_migrations of its own with versions 1 to %d, but this build knows only %d: it was made by a newer build, or Config.Migrations does not hold the old migrations", len(times), len(migrations))
	}
	if _, err = tx.Exec(`DROP TABLE schema_migrations; ` + schemaMigrations); err != nil {
		return err
	}
	for i, t := range times {
		if _, err = tx.Exec(`INSERT INTO schema_migrations(version,name,applied_at) VALUES(?,?,?)`, i+1, migrations[i].Name, t); err != nil {
			return err
		}
	}
	return tx.Commit()
}

// oldVersions reads the times (the column at) of the versions in schema_migrations, version 1
// first. Versions that are not exactly the whole numbers 1 to n are an error.
func oldVersions(db DB, at string, now time.Time) ([]string, error) {
	rows, err := db.Query(`SELECT version,` + at + ` FROM schema_migrations ORDER BY version`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var times []string
	for rows.Next() {
		var v, when any
		if err = rows.Scan(&v, &when); err != nil {
			return nil, err
		}
		if n, ok := v.(int64); !ok || n != int64(len(times)+1) {
			found := fmt.Sprint(v)
			switch t := v.(type) {
			case nil:
				found = "NULL"
			case string:
				found = strconv.Quote(t)
			}
			return nil, fmt.Errorf("klar: the database has a table schema_migrations that cannot be taken over: it has version %s where %d was expected; its versions must be the whole numbers 1 to n with no gaps, as in Config.Migrations", found, len(times)+1)
		}
		times = append(times, oldTime(when, now))
	}
	return times, rows.Err()
}

// oldShape reads the columns of schema_migrations. at is the column that holds the time
// ("NULL" for none). ours is true for the package's own shape: its three columns and no other,
// with their types and key. The error says which columns stand in the way.
func oldShape(db DB) (at string, ours bool, err error) {
	rows, err := db.Query(`SELECT name,upper(type),pk FROM pragma_table_info('schema_migrations')`)
	if err != nil {
		return "", false, err
	}
	defer rows.Close()
	var columns []string
	has := map[string]bool{}
	known, same := true, 0
	for rows.Next() {
		var name, kind string
		var pk int
		if err = rows.Scan(&name, &kind, &pk); err != nil {
			return "", false, err
		}
		columns = append(columns, name)
		name = strings.ToLower(name)
		has[name] = true
		switch name {
		case "version":
			if kind == "INTEGER" && pk == 1 {
				same++
			}
		case "name", "applied_at":
			if kind == "TEXT" && pk == 0 {
				same++
			}
		case "at":
		default:
			known = false
		}
	}
	if err = rows.Err(); err != nil {
		return "", false, err
	}
	if !known || !has["version"] {
		return "", false, fmt.Errorf("klar: the database has a table schema_migrations of its own that cannot be taken over: it has the columns %s; the package takes over one with version, and applied_at or at, and keeps its own versions under that name, so rename the table before Open", strings.Join(columns, ", "))
	}
	at = "NULL"
	if has["applied_at"] {
		at = "applied_at"
	} else if has["at"] {
		at = "at"
	}
	return at, same == 3 && len(columns) == 3, nil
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
