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
// nothing, and a database made before klar-go (schema 7 with its own sessions, idempotency
// and audit_log tables) keeps every audit row in klar_audit.
func TestMigrations(t *testing.T) {
	t.Parallel()
	t.Run("fresh", func(t *testing.T) {
		s := openStore(t, filepath.Join(t.TempDir(), "m.sqlite"))
		if v := schemaVersion(t, s.db); v != len(migrations) {
			t.Fatalf("schema version %d, want %d", v, len(migrations))
		}
		for i, m := range migrations {
			if m.Version != i+1 || m.Name == "" {
				t.Fatalf("migration %d has version %d and name %q", i+1, m.Version, m.Name)
			}
		}
		for _, gone := range []string{"sessions", "idempotency", "audit_log"} {
			var n int
			s.db.QueryRow(`SELECT COUNT(*) FROM sqlite_master WHERE name=?`, gone).Scan(&n)
			if n != 0 {
				t.Fatalf("table %s is still there after the klar_tables migration", gone)
			}
		}
	})
	t.Run("reopen", func(t *testing.T) {
		path := filepath.Join(t.TempDir(), "m.sqlite")
		s, err := newServer(path, realClock, false, nil)
		if err != nil {
			t.Fatal(err)
		}
		var before int
		s.store.db.QueryRow(`SELECT COUNT(*) FROM schema_migrations`).Scan(&before)
		s.app.Close()
		if s, err = newServer(path, realClock, false, nil); err != nil {
			t.Fatal(err)
		}
		defer s.app.Close()
		var after int
		s.store.db.QueryRow(`SELECT COUNT(*) FROM schema_migrations`).Scan(&after)
		if before != after || before != len(migrations) {
			t.Fatalf("migration rows %d then %d, want %d both times", before, after, len(migrations))
		}
	})
	t.Run("a database from before klar-go keeps its audit trail", func(t *testing.T) {
		path := filepath.Join(t.TempDir(), "old.sqlite")
		raw, err := sql.Open("sqlite", "file:"+filepath.ToSlash(path)+"?_pragma=foreign_keys(1)")
		if err != nil {
			t.Fatal(err)
		}
		steps := []string{`CREATE TABLE schema_migrations(version INTEGER PRIMARY KEY, name TEXT NOT NULL DEFAULT '', applied_at TEXT NOT NULL)`}
		for _, m := range migrations[:7] {
			steps = append(steps, m.SQL, `INSERT INTO schema_migrations(version,name,applied_at) VALUES(`+string(rune('0'+m.Version))+`,'old','x')`)
		}
		steps = append(steps,
			`INSERT INTO users(id,email,name,role,role_name,password_hash,created_at) VALUES(1,'u@old.no','Old User','agent','agent','h','2026-01-01T00:00:00Z')`,
			`INSERT INTO sessions(token_hash,user_id,created_at,expires_at) VALUES('tok',1,'2026-01-01T00:00:00Z','2099-01-01T00:00:00Z')`,
			`INSERT INTO audit_log(id,at,user_id,user_name,action,entity,entity_id,summary,detail,idempotency_key) VALUES
			  (41,'2026-01-02T00:00:00Z',1,'Old User','ticket.update','ticket',7,'Ticket updated','{"changes":[{"field":"status","from":"new","to":"open"}]}','k-1'),
			  (42,'2026-01-03T00:00:00Z',NULL,'System','ticket.slaBreached','ticket',7,'First response is overdue','','')`)
		for _, q := range steps {
			if _, err = raw.Exec(q); err != nil {
				t.Fatalf("%v\n%s", err, q)
			}
		}
		raw.Close()
		s := openStore(t, path)
		if v := schemaVersion(t, s.db); v != len(migrations) {
			t.Fatalf("schema version %d, want %d", v, len(migrations))
		}
		var n, withKey int
		var detail string
		s.db.QueryRow(`SELECT COUNT(*), COALESCE(SUM(idempotency_key='k-1'),0) FROM klar_audit WHERE id IN (41,42)`).Scan(&n, &withKey)
		s.db.QueryRow(`SELECT detail FROM klar_audit WHERE id=42`).Scan(&detail)
		if n != 2 || withKey != 1 || detail != "{}" {
			t.Fatalf("audit rows copied: %d, with their key: %d, empty detail became %q", n, withKey, detail)
		}
		var users int
		s.db.QueryRow(`SELECT COUNT(*) FROM users`).Scan(&users)
		if users != 1 {
			t.Fatalf("%d users after opening, want 1", users)
		}
	})
}
