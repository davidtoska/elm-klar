package main

import (
	"database/sql"
	"errors"
	"fmt"
	"os"
	"path/filepath"
)

// A migration is one SQL script run in its own transaction. The list only grows at the end: a
// committed migration is never edited, because a developer's database file already has it
// (COMMON 1.3). Version 1 is the schema of the learning build with `meta` added; version 2 is
// the identity of H3 (email, password, warehouses, approval limit, preferences as JSON, the
// organisation's zone).
type migration struct {
	version int
	name    string
	sql     string
}

var migrationList = []migration{
	{1, "baseline", `
CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);
CREATE TABLE organizations(id TEXT PRIMARY KEY, name TEXT NOT NULL);
CREATE TABLE memberships(org TEXT REFERENCES organizations(id), actor TEXT, name TEXT NOT NULL, role TEXT NOT NULL, scope TEXT NOT NULL DEFAULT '', active INTEGER NOT NULL DEFAULT 1, PRIMARY KEY(org,actor));
CREATE TABLE sessions(token TEXT PRIMARY KEY, org TEXT NOT NULL, actor TEXT NOT NULL, expires TEXT NOT NULL, FOREIGN KEY(org,actor) REFERENCES memberships(org,actor));
CREATE TABLE records(id TEXT PRIMARY KEY, org TEXT NOT NULL REFERENCES organizations(id), kind TEXT NOT NULL, title TEXT NOT NULL, status TEXT NOT NULL, revision INTEGER NOT NULL CHECK(revision>0), customer TEXT NOT NULL DEFAULT '', supplier TEXT NOT NULL DEFAULT '', parent TEXT NOT NULL DEFAULT '', created_by TEXT NOT NULL, updated TEXT NOT NULL, data TEXT NOT NULL CHECK(json_valid(data)));
CREATE INDEX records_query ON records(org,kind,status,title,id);
CREATE INDEX records_parent ON records(org,parent);
CREATE INDEX records_customer ON records(org,customer,kind);
CREATE TABLE versions(record TEXT REFERENCES records(id), revision INTEGER, snapshot TEXT NOT NULL, PRIMARY KEY(record,revision));
CREATE TABLE commands(org TEXT, actor TEXT, id TEXT, hash TEXT NOT NULL, outcome TEXT NOT NULL, at TEXT NOT NULL, PRIMARY KEY(org,actor,id));
CREATE TABLE audit(id INTEGER PRIMARY KEY, org TEXT NOT NULL, actor TEXT NOT NULL, command TEXT NOT NULL, action TEXT NOT NULL, record TEXT NOT NULL, revision INTEGER NOT NULL, at TEXT NOT NULL, origin TEXT NOT NULL, summary TEXT NOT NULL);
CREATE INDEX audit_record ON audit(org,record,id);
CREATE TABLE movements(id TEXT PRIMARY KEY, org TEXT NOT NULL, batch TEXT NOT NULL REFERENCES records(id), record TEXT NOT NULL REFERENCES records(id), quantity INTEGER NOT NULL, reason TEXT NOT NULL, at TEXT NOT NULL);
CREATE INDEX movements_batch ON movements(org,batch);
CREATE TABLE reservations(id TEXT PRIMARY KEY, org TEXT NOT NULL, batch TEXT NOT NULL REFERENCES records(id), order_id TEXT NOT NULL REFERENCES records(id), quantity INTEGER NOT NULL CHECK(quantity>=0), UNIQUE(batch,order_id));
CREATE TABLE drafts(org TEXT, actor TEXT, record TEXT, action TEXT, revision INTEGER NOT NULL, fields TEXT NOT NULL, updated TEXT NOT NULL, PRIMARY KEY(org,actor,record,action));
CREATE TABLE preferences(org TEXT, actor TEXT, locale TEXT NOT NULL, density TEXT NOT NULL, PRIMARY KEY(org,actor), FOREIGN KEY(org,actor) REFERENCES memberships(org,actor));
CREATE TABLE files(id TEXT PRIMARY KEY, org TEXT NOT NULL, record TEXT NOT NULL REFERENCES records(id), name TEXT NOT NULL, content_type TEXT NOT NULL, body BLOB NOT NULL, created_by TEXT NOT NULL, at TEXT NOT NULL);`},
	{2, "identity", `
ALTER TABLE organizations ADD COLUMN org_number TEXT NOT NULL DEFAULT '';
ALTER TABLE organizations ADD COLUMN base_currency TEXT NOT NULL DEFAULT 'NOK';
ALTER TABLE organizations ADD COLUMN zone TEXT NOT NULL DEFAULT 'Europe/Oslo';
ALTER TABLE memberships ADD COLUMN email TEXT NOT NULL DEFAULT '';
ALTER TABLE memberships ADD COLUMN title TEXT NOT NULL DEFAULT '';
ALTER TABLE memberships ADD COLUMN warehouses TEXT NOT NULL DEFAULT '';
ALTER TABLE memberships ADD COLUMN approval_limit INTEGER;
ALTER TABLE memberships ADD COLUMN password_hash TEXT NOT NULL DEFAULT '';
CREATE UNIQUE INDEX memberships_email ON memberships(org,email) WHERE email!='';
DROP TABLE preferences;
CREATE TABLE preferences(org TEXT, actor TEXT, json TEXT NOT NULL CHECK(json_valid(json)), PRIMARY KEY(org,actor), FOREIGN KEY(org,actor) REFERENCES memberships(org,actor));`},
}

// errLearningDatabase is returned for a file of the learning build. Nothing is changed in it.
var errLearningDatabase = errors.New("this file is the database of the learning build (it has records and no meta table); Harbor does not migrate it and never resets it: start with --db data/harbor-v2.sqlite")

// checkDatabaseFile reads sqlite_master of an existing file with a plain connection (no pragmas,
// so the file is not touched) and refuses the learning database.
func checkDatabaseFile(path string) error {
	if info, e := os.Stat(path); e != nil || info.Size() == 0 {
		return nil
	}
	db, e := sql.Open("sqlite", path)
	if e != nil {
		return e
	}
	defer db.Close()
	var records, meta int
	if e = db.QueryRow(`SELECT coalesce(sum(name='records'),0), coalesce(sum(name='meta'),0) FROM sqlite_master WHERE type='table'`).Scan(&records, &meta); e != nil {
		return e
	}
	if records > 0 && meta == 0 {
		return errLearningDatabase
	}
	return nil
}

func migrate(db *sql.DB) error {
	if _, e := db.Exec(`CREATE TABLE IF NOT EXISTS migrations(version INTEGER PRIMARY KEY, name TEXT NOT NULL, applied_at TEXT NOT NULL)`); e != nil {
		return e
	}
	for _, m := range migrationList {
		var applied int
		if e := db.QueryRow(`SELECT count(*) FROM migrations WHERE version=?`, m.version).Scan(&applied); e != nil {
			return e
		}
		if applied > 0 {
			continue
		}
		tx, e := db.Begin()
		if e != nil {
			return e
		}
		if _, e = tx.Exec(m.sql); e == nil {
			_, e = tx.Exec(`INSERT INTO migrations VALUES(?,?,?)`, m.version, m.name, now())
		}
		if e != nil {
			tx.Rollback()
			return fmt.Errorf("migration %d %s: %w", m.version, m.name, e)
		}
		if e = tx.Commit(); e != nil {
			return e
		}
	}
	return nil
}

func prepareDirectory(path string) error { return os.MkdirAll(filepath.Dir(path), 0700) }
