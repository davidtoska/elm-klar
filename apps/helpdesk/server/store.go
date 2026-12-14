package main

import (
	"database/sql"
	"fmt"
	"os"
	"path/filepath"
	"strings"

	_ "modernc.org/sqlite"
)

// Store owns the SQLite database. All access is through database/sql.
type Store struct{ db *sql.DB }

// DB is what handlers use: the connection pool for reads, a transaction for writes.
type DB interface {
	Exec(string, ...any) (sql.Result, error)
	Query(string, ...any) (*sql.Rows, error)
	QueryRow(string, ...any) *sql.Row
}

func openStore(path string) (*Store, error) {
	if err := os.MkdirAll(filepath.Dir(path), 0700); err != nil {
		return nil, err
	}
	db, err := sql.Open("sqlite", path+"?_pragma=busy_timeout(5000)&_pragma=foreign_keys(1)&_pragma=journal_mode(WAL)&_pragma=synchronous(NORMAL)&_txlock=immediate")
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(4)
	s := &Store{db: db}
	if err = s.migrate(); err != nil {
		db.Close()
		return nil, err
	}
	return s, nil
}

// migration is one numbered step of the schema.
type migration struct {
	version int
	name    string
	sql     string
}

// migrations are applied in order, each in its own transaction, and never edited
// once released: a change is a new entry at the end.
var migrations = []migration{
	{1, "core tables", `CREATE TABLE users(
	  id INTEGER PRIMARY KEY, email TEXT NOT NULL UNIQUE, name TEXT NOT NULL,
	  role TEXT NOT NULL CHECK(role IN ('agent','lead','admin')),
	  password_hash TEXT NOT NULL, active INTEGER NOT NULL DEFAULT 1,
	  language TEXT NOT NULL DEFAULT 'en', theme TEXT NOT NULL DEFAULT 'system',
	  created_at TEXT NOT NULL);
	CREATE TABLE sessions(token TEXT PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users(id), created_at TEXT NOT NULL, expires TEXT NOT NULL);
	CREATE TABLE queues(id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE, description TEXT NOT NULL DEFAULT '');
	CREATE TABLE tags(id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE, color TEXT NOT NULL DEFAULT 'neutral');
	CREATE TABLE organisations(id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE, plan TEXT NOT NULL, domain TEXT NOT NULL);
	CREATE TABLE customers(id INTEGER PRIMARY KEY, org_id INTEGER NOT NULL REFERENCES organisations(id), name TEXT NOT NULL, email TEXT NOT NULL UNIQUE, phone TEXT NOT NULL DEFAULT '', language TEXT NOT NULL DEFAULT 'en', created_at TEXT NOT NULL);
	CREATE TABLE sla_policies(priority TEXT PRIMARY KEY, first_response_minutes INTEGER NOT NULL, resolution_minutes INTEGER NOT NULL);
	CREATE TABLE tickets(
	  id INTEGER PRIMARY KEY, subject TEXT NOT NULL,
	  status TEXT NOT NULL CHECK(status IN ('new','open','pending','solved','closed')),
	  priority TEXT NOT NULL CHECK(priority IN ('low','normal','high','urgent')),
	  queue_id INTEGER NOT NULL REFERENCES queues(id), assignee_id INTEGER REFERENCES users(id),
	  customer_id INTEGER NOT NULL REFERENCES customers(id), channel TEXT NOT NULL,
	  created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
	  first_response_due TEXT NOT NULL, resolution_due TEXT NOT NULL,
	  first_responded_at TEXT, resolved_at TEXT,
	  revision INTEGER NOT NULL DEFAULT 1,
	  csat INTEGER CHECK(csat BETWEEN 1 AND 5), csat_comment TEXT NOT NULL DEFAULT '');
	CREATE TABLE ticket_tags(ticket_id INTEGER NOT NULL REFERENCES tickets(id), tag_id INTEGER NOT NULL REFERENCES tags(id), PRIMARY KEY(ticket_id, tag_id));
	CREATE TABLE messages(
	  id INTEGER PRIMARY KEY, ticket_id INTEGER NOT NULL REFERENCES tickets(id),
	  author_kind TEXT NOT NULL CHECK(author_kind IN ('customer','agent','system')),
	  author_id INTEGER, author_name TEXT NOT NULL, internal INTEGER NOT NULL DEFAULT 0,
	  body TEXT NOT NULL, created_at TEXT NOT NULL);
	CREATE TABLE macros(
	  id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE, body TEXT NOT NULL,
	  set_status TEXT NOT NULL DEFAULT '', set_priority TEXT NOT NULL DEFAULT '',
	  add_tag_id INTEGER REFERENCES tags(id), assign_to_me INTEGER NOT NULL DEFAULT 0,
	  internal INTEGER NOT NULL DEFAULT 0, updated_at TEXT NOT NULL);
	CREATE TABLE saved_views(
	  id INTEGER PRIMARY KEY, owner_id INTEGER NOT NULL REFERENCES users(id),
	  name TEXT NOT NULL, query TEXT NOT NULL, shared INTEGER NOT NULL DEFAULT 0, created_at TEXT NOT NULL);
	CREATE TABLE audit(
	  id INTEGER PRIMARY KEY, at TEXT NOT NULL, actor_id INTEGER, actor_name TEXT NOT NULL,
	  action TEXT NOT NULL, entity TEXT NOT NULL, entity_id INTEGER NOT NULL DEFAULT 0, detail TEXT NOT NULL DEFAULT '');
	CREATE TABLE idempotency(key TEXT PRIMARY KEY, scope TEXT NOT NULL, status INTEGER NOT NULL, body TEXT NOT NULL, created_at TEXT NOT NULL);`},
	{2, "indexes for the list screens", `CREATE INDEX tickets_status ON tickets(status, created_at);
	CREATE INDEX tickets_assignee ON tickets(assignee_id, status);
	CREATE INDEX tickets_queue ON tickets(queue_id, status);
	CREATE INDEX tickets_customer ON tickets(customer_id);
	CREATE INDEX tickets_created ON tickets(created_at);
	CREATE INDEX tickets_updated ON tickets(updated_at);
	CREATE INDEX messages_ticket ON messages(ticket_id, id);
	CREATE INDEX customers_org ON customers(org_id);
	CREATE INDEX audit_entity ON audit(entity, entity_id);
	CREATE INDEX audit_at ON audit(at);
	CREATE INDEX sessions_user ON sessions(user_id);`},
	{3, "contract: versions, audit_log, per-user idempotency, hashed sessions, preferences", `
	ALTER TABLE tickets RENAME COLUMN revision TO version;
	ALTER TABLE users ADD COLUMN version INTEGER NOT NULL DEFAULT 1;
	CREATE TABLE preferences(user_id INTEGER PRIMARY KEY REFERENCES users(id), json TEXT NOT NULL);
	INSERT INTO preferences(user_id, json) SELECT id, json_object('locale', language, 'mode', theme, 'density', 'normal') FROM users;
	ALTER TABLE users DROP COLUMN language;
	ALTER TABLE users DROP COLUMN theme;
	ALTER TABLE audit RENAME TO audit_log;
	ALTER TABLE audit_log RENAME COLUMN actor_id TO user_id;
	ALTER TABLE audit_log RENAME COLUMN actor_name TO user_name;
	ALTER TABLE audit_log ADD COLUMN summary TEXT NOT NULL DEFAULT '';
	ALTER TABLE audit_log ADD COLUMN idempotency_key TEXT NOT NULL DEFAULT '';
	UPDATE audit_log SET summary = detail, detail = '';
	UPDATE audit_log SET action = 'auth.login' WHERE action = 'session.create';
	UPDATE audit_log SET action = 'auth.logout' WHERE action = 'session.delete';
	UPDATE audit_log SET action = 'auth.failed' WHERE action = 'session.failed';
	UPDATE audit_log SET user_name = 'System' WHERE user_name = 'system';
	DROP INDEX audit_at;
	CREATE INDEX audit_log_at ON audit_log(at, id);
	CREATE INDEX audit_log_user ON audit_log(user_id);
	DROP TABLE idempotency;
	CREATE TABLE idempotency(user_id INTEGER NOT NULL, key TEXT NOT NULL, method TEXT NOT NULL, path TEXT NOT NULL,
	  body_hash TEXT NOT NULL, status INTEGER NOT NULL, body TEXT NOT NULL, at TEXT NOT NULL, PRIMARY KEY(user_id, key));
	CREATE INDEX idempotency_at ON idempotency(at);
	DROP TABLE sessions;
	CREATE TABLE sessions(token_hash TEXT PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users(id), created_at TEXT NOT NULL, expires_at TEXT NOT NULL);
	CREATE INDEX sessions_user ON sessions(user_id);`},
}

func (s *Store) migrate() error {
	if _, err := s.db.Exec(`CREATE TABLE IF NOT EXISTS schema_migrations(version INTEGER PRIMARY KEY, name TEXT NOT NULL DEFAULT '', applied_at TEXT NOT NULL)`); err != nil {
		return err
	}
	// A database made before the name column existed: add it and name the applied versions.
	var hasName int
	if err := s.db.QueryRow(`SELECT COUNT(*) FROM pragma_table_info('schema_migrations') WHERE name='name'`).Scan(&hasName); err != nil {
		return err
	}
	if hasName == 0 {
		if _, err := s.db.Exec(`ALTER TABLE schema_migrations ADD COLUMN name TEXT NOT NULL DEFAULT ''`); err != nil {
			return err
		}
		for _, m := range migrations {
			if _, err := s.db.Exec(`UPDATE schema_migrations SET name=? WHERE version=?`, m.name, m.version); err != nil {
				return err
			}
		}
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
			return fmt.Errorf("migration %d: %w", m.version, err)
		}
		if _, err = tx.Exec(`INSERT INTO schema_migrations(version, name, applied_at) VALUES(?, ?, datetime('now'))`, m.version, m.name); err != nil {
			tx.Rollback()
			return err
		}
		if err = tx.Commit(); err != nil {
			return err
		}
	}
	return nil
}

func (s *Store) empty() (bool, error) {
	var n int
	err := s.db.QueryRow(`SELECT COUNT(*) FROM users`).Scan(&n)
	return n == 0, err
}

// placeholders returns "?,?,?" for n values.
func placeholders(n int) string {
	return strings.TrimSuffix(strings.Repeat("?,", n), ",")
}
