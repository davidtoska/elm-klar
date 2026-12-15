package main

import (
	"database/sql"
	"path/filepath"
	"testing"

	_ "modernc.org/sqlite"
)

func schemaVersion(t *testing.T, db *sql.DB) int {
	t.Helper()
	var v int
	if err := db.QueryRow(`SELECT MAX(version) FROM schema_migrations`).Scan(&v); err != nil {
		t.Fatal(err)
	}
	return v
}

// TestMigrations: a fresh database reaches the last version, opening it again changes
// nothing, and a database made by the code that predates the migration table's name
// column (version 2, with rows) is recognised and keeps its rows.
func TestMigrations(t *testing.T) {
	t.Run("fresh", func(t *testing.T) {
		s, err := openStore(filepath.Join(t.TempDir(), "m.sqlite"))
		if err != nil {
			t.Fatal(err)
		}
		defer s.db.Close()
		if v := schemaVersion(t, s.db); v != len(migrations) {
			t.Fatalf("schema version %d, want %d", v, len(migrations))
		}
		for i, m := range migrations {
			if m.version != i+1 || m.name == "" {
				t.Fatalf("migration %d has version %d and name %q", i+1, m.version, m.name)
			}
		}
	})
	t.Run("reopen", func(t *testing.T) {
		path := filepath.Join(t.TempDir(), "m.sqlite")
		s, err := openStore(path)
		if err != nil {
			t.Fatal(err)
		}
		var before int
		s.db.QueryRow(`SELECT COUNT(*) FROM schema_migrations`).Scan(&before)
		s.db.Close()
		if s, err = openStore(path); err != nil {
			t.Fatal(err)
		}
		defer s.db.Close()
		var after int
		s.db.QueryRow(`SELECT COUNT(*) FROM schema_migrations`).Scan(&after)
		if before != after || before != len(migrations) {
			t.Fatalf("migration rows %d then %d, want %d both times", before, after, len(migrations))
		}
	})
	t.Run("version 2 database from the committed code", func(t *testing.T) {
		path := filepath.Join(t.TempDir(), "old.sqlite")
		raw, err := sql.Open("sqlite", path+"?_pragma=foreign_keys(1)")
		if err != nil {
			t.Fatal(err)
		}
		// The layout the committed code wrote: no name column.
		steps := []string{
			`CREATE TABLE schema_migrations(version INTEGER PRIMARY KEY, applied_at TEXT NOT NULL)`,
			migrations[0].sql, migrations[1].sql,
			`INSERT INTO schema_migrations(version, applied_at) VALUES(1, 'x'),(2, 'x')`,
			`INSERT INTO organisations(id,name,plan,domain) VALUES(1,'Old AS','team','old.no')`,
			`INSERT INTO customers(id,org_id,name,email,created_at) VALUES(1,1,'Old Customer','c@old.no','2026-01-01T00:00:00Z')`,
			`INSERT INTO queues(id,name) VALUES(1,'Billing')`,
			`INSERT INTO users(id,email,name,role,password_hash,created_at) VALUES(1,'u@old.no','Old User','agent','h','2026-01-01T00:00:00Z')`,
			`INSERT INTO sessions(token,user_id,created_at,expires) VALUES('tok',1,'2026-01-01T00:00:00Z','2099-01-01T00:00:00Z')`,
			`INSERT INTO tickets(id,subject,status,priority,queue_id,customer_id,channel,created_at,updated_at,first_response_due,resolution_due)
			 VALUES(1,'Old ticket','open','normal',1,1,'email','2026-01-01T00:00:00Z','2026-01-01T00:00:00Z','2026-01-02T00:00:00Z','2026-01-03T00:00:00Z')`,
		}
		for _, q := range steps {
			if _, err = raw.Exec(q); err != nil {
				t.Fatalf("%v\n%s", err, q)
			}
		}
		raw.Close()
		s, err := openStore(path)
		if err != nil {
			t.Fatal(err)
		}
		defer s.db.Close()
		if v := schemaVersion(t, s.db); v != len(migrations) {
			t.Fatalf("schema version %d, want %d", v, len(migrations))
		}
		var names int
		s.db.QueryRow(`SELECT COUNT(*) FROM schema_migrations WHERE name <> ''`).Scan(&names)
		if names != len(migrations) {
			t.Fatalf("%d applied versions carry a name, want %d", names, len(migrations))
		}
		var plan string
		var orgID int
		s.db.QueryRow(`SELECT plan FROM organisations WHERE id=1`).Scan(&plan)
		s.db.QueryRow(`SELECT org_id FROM tickets WHERE id=1`).Scan(&orgID)
		if plan != "standard" || orgID != 1 {
			t.Fatalf("after migration 4 the old organisation has plan %q and its ticket org_id %d, want standard and 1", plan, orgID)
		}
		var roleName string
		var members int
		s.db.QueryRow(`SELECT role_name FROM users WHERE id=1`).Scan(&roleName)
		s.db.QueryRow(`SELECT COUNT(*) FROM queue_members WHERE user_id=1`).Scan(&members)
		if roleName != "agent" || members != 1 {
			t.Fatalf("after migration 5 the old user has role_name %q and %d queue memberships, want agent and 1", roleName, members)
		}
		for table, want := range map[string]int{"users": 1, "sessions": 0, "preferences": 1, "tickets": 1, "customers": 1, "ticket_events": 0} {
			var n int
			s.db.QueryRow(`SELECT COUNT(*) FROM ` + table).Scan(&n)
			if n != want {
				t.Fatalf("%s has %d rows after opening, want %d", table, n, want)
			}
		}
	})
}
