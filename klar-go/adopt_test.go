package klar

import (
	"database/sql"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// A database whose schema_migrations was made by the application's own runner, before klar.
func TestAdoptOwnSchemaMigrations(t *testing.T) {
	users := testMigrations[0].SQL + `INSERT INTO users(email,name,role,password_hash) VALUES('a@x','A','admin','');`
	orders := testMigrations[1].SQL + `INSERT INTO orders(number,customer) VALUES('O-1','Nordlys AS');`
	file := func(old string) string {
		path := filepath.Join(t.TempDir(), "old.sqlite")
		db, err := sql.Open("sqlite", "file:"+filepath.ToSlash(path))
		if err != nil {
			t.Fatal(err)
		}
		defer db.Close()
		if _, err = db.Exec(old); err != nil {
			t.Fatalf("%s: %v", old, err)
		}
		return path
	}
	open := func(path string, migrations []Migration) (*App[*user], error) {
		return Open(Config[*user]{
			Name: "m", Database: path, Migrations: migrations,
			Now:         func() time.Time { return time.Date(2026, 12, 15, 9, 0, 0, 0, time.UTC) },
			LoadUser:    func(DB, int64) (*user, error) { return nil, sql.ErrNoRows },
			Credentials: func(DB, string) (int64, string, error) { return 0, "", sql.ErrNoRows },
			Session:     func(*Ctx[*user]) (any, error) { return nil, nil },
		})
	}
	text := func(db *sql.DB, query string) (s string) {
		t.Helper()
		if err := db.QueryRow(query).Scan(&s); err != nil {
			t.Fatalf("%s: %v", query, err)
		}
		return s
	}
	const versions = `SELECT COALESCE(group_concat(version||' '||name||' '||applied_at, '; '),'') FROM (SELECT * FROM schema_migrations ORDER BY version)`
	const note = `ALTER TABLE orders ADD COLUMN note TEXT NOT NULL DEFAULT ''`

	for _, c := range []struct{ old, want string }{
		{`CREATE TABLE schema_migrations(version INTEGER PRIMARY KEY, applied_at TEXT NOT NULL); INSERT INTO schema_migrations VALUES(1,'2026-01-01T00:00:00Z');` + users,
			"1 users 2026-01-01T00:00:00Z; 2 orders 2026-12-15T09:00:00Z"},
		{`CREATE TABLE schema_migrations(version INTEGER PRIMARY KEY, applied_at TEXT NOT NULL); INSERT INTO schema_migrations VALUES(2,'2026-01-02 10:00:00'),(1,'2026-01-01T00:00:00Z');` + users + orders,
			"1 users 2026-01-01T00:00:00Z; 2 orders 2026-01-02T10:00:00Z"},
		{`CREATE TABLE schema_migrations(version INTEGER, applied_at DATETIME DEFAULT CURRENT_TIMESTAMP); INSERT INTO schema_migrations VALUES(1,'2026-01-01 10:00:00');` + users,
			"1 users 2026-01-01T10:00:00Z; 2 orders 2026-12-15T09:00:00Z"},
		{`CREATE TABLE schema_migrations(Version INTEGER PRIMARY KEY, at INTEGER); INSERT INTO schema_migrations VALUES(1,1767225600);` + users,
			"1 users 2026-01-01T00:00:00Z; 2 orders 2026-12-15T09:00:00Z"},
		{`CREATE TABLE schema_migrations(version INTEGER PRIMARY KEY); INSERT INTO schema_migrations VALUES(1);` + users,
			"1 users 2026-12-15T09:00:00Z; 2 orders 2026-12-15T09:00:00Z"},
		// The package's three column names, but not its types.
		{`CREATE TABLE schema_migrations(version BIGINT PRIMARY KEY, name VARCHAR(255), applied_at INTEGER); INSERT INTO schema_migrations VALUES(1,NULL,1767225600);` + users,
			"1 users 2026-01-01T00:00:00Z; 2 orders 2026-12-15T09:00:00Z"},
		{`CREATE TABLE schema_migrations(version INTEGER, name TEXT, applied_at TEXT, at TEXT); INSERT INTO schema_migrations VALUES(1,'old','2026-01-01T00:00:00Z','x');` + users,
			"1 users 2026-01-01T00:00:00Z; 2 orders 2026-12-15T09:00:00Z"},
		// The package's own shape, defaults and order aside: kept with its names.
		{`CREATE TABLE schema_migrations(applied_at TEXT NOT NULL, version INTEGER PRIMARY KEY, name TEXT NOT NULL DEFAULT ''); INSERT INTO schema_migrations VALUES('2026-01-01T00:00:00Z',1,'old');` + users,
			"1 old 2026-01-01T00:00:00Z; 2 orders 2026-12-15T09:00:00Z"},
		// Made and never filled: nothing has run.
		{`CREATE TABLE schema_migrations(version INTEGER PRIMARY KEY, applied_at TEXT);`,
			"1 users 2026-12-15T09:00:00Z; 2 orders 2026-12-15T09:00:00Z"},
	} {
		path := file(c.old)
		app, err := open(path, testMigrations)
		if err != nil {
			t.Fatalf("%s: %v", c.old, err)
		}
		if got := text(app.DB(), versions); got != c.want {
			t.Fatalf("%s:\n got %s\nwant %s", c.old, got, c.want)
		}
		if got := text(app.DB(), `SELECT count(*) FROM users`); got != "1" && strings.Contains(c.old, "users") {
			t.Fatalf("%s: %s users", c.old, got)
		}
		if got := text(app.DB(), `SELECT count(*) FROM orders`); got != "1" && strings.Contains(c.old, "O-1") {
			t.Fatalf("%s: %s orders", c.old, got)
		}
		app.Close()
		// A second Open finds klar's own table and runs only what is new.
		if app, err = open(path, append(append([]Migration{}, testMigrations...), Migration{Version: 3, Name: "note", SQL: note})); err != nil {
			t.Fatalf("%s: the second Open: %v", c.old, err)
		}
		if got := text(app.DB(), versions); got != c.want+"; 3 note 2026-12-15T09:00:00Z" {
			t.Fatalf("%s: the second Open: %s", c.old, got)
		}
		app.Close()
	}

	// Anything else is an error that says what is there, and nothing in it changes.
	for _, c := range []struct{ old, says string }{
		{`CREATE TABLE schema_migrations(version INTEGER PRIMARY KEY, applied_at TEXT); INSERT INTO schema_migrations VALUES(1,'x'),(3,'x');`, "version 3 where 2"},
		{`CREATE TABLE schema_migrations(version INTEGER PRIMARY KEY, applied_at TEXT); INSERT INTO schema_migrations VALUES(1,'x'),(2,'x'),(3,'x');`, "versions 1 to 3, but this build knows only 2"},
		{`CREATE TABLE schema_migrations(version INTEGER, applied_at TEXT); INSERT INTO schema_migrations VALUES(1,'x'),(1,'x');`, "version 1 where 2"},
		{`CREATE TABLE schema_migrations(version TEXT PRIMARY KEY, applied_at TEXT); INSERT INTO schema_migrations VALUES('20240101','x');`, `version "20240101" where 1`},
		{`CREATE TABLE schema_migrations(version INTEGER, applied_at TEXT); INSERT INTO schema_migrations VALUES(NULL,'x');`, "version NULL where 1"},
		{`CREATE TABLE schema_migrations(version INTEGER PRIMARY KEY, dirty INTEGER NOT NULL); INSERT INTO schema_migrations VALUES(1,0);`, "columns version, dirty"},
		// The same with all three of the package's columns.
		{`CREATE TABLE schema_migrations(version INTEGER PRIMARY KEY, name TEXT NOT NULL, applied_at TEXT NOT NULL); INSERT INTO schema_migrations VALUES(2,'orders','x');`, "version 2 where 1"},
		{`CREATE TABLE schema_migrations(version INTEGER PRIMARY KEY, name TEXT, applied_at TEXT, checksum TEXT); INSERT INTO schema_migrations VALUES(2,'orders','x','y');`, "columns version, name, applied_at, checksum"},
		{`CREATE TABLE schema_migrations(version INTEGER PRIMARY KEY, name TEXT, applied_at TEXT, checksum TEXT NOT NULL); INSERT INTO schema_migrations VALUES(1,'users','x','y');`, "columns version, name, applied_at, checksum"},
		{`CREATE TABLE schema_migrations(version TEXT PRIMARY KEY, name TEXT, applied_at TEXT); INSERT INTO schema_migrations VALUES('0001_init','init','x');`, `version "0001_init" where 1`},
		{`CREATE TABLE schema_migrations(filename TEXT, applied_at TEXT); INSERT INTO schema_migrations VALUES('1.sql','x');`, "columns filename, applied_at"},
	} {
		path := file(c.old + users)
		raw, _ := sql.Open("sqlite", "file:"+filepath.ToSlash(path))
		const state = `SELECT (SELECT sql FROM sqlite_master WHERE name='schema_migrations')||' '||(SELECT count(*) FROM schema_migrations)||' '||(SELECT count(*) FROM users)||' '||(SELECT count(*) FROM sqlite_master WHERE name='orders')`
		before := text(raw, state)
		raw.Close()
		if app, err := open(path, testMigrations); err == nil {
			app.Close()
			t.Errorf("%s: opened", c.old)
		} else if !strings.Contains(err.Error(), "schema_migrations") || !strings.Contains(err.Error(), c.says) {
			t.Errorf("%s: %v\nwant it to say %q", c.old, err, c.says)
		}
		raw, _ = sql.Open("sqlite", "file:"+filepath.ToSlash(path))
		if after := text(raw, state); after != before {
			t.Errorf("%s: changed from %s to %s", c.old, before, after)
		}
		raw.Close()
	}
}
