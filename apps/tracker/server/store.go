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

// DB is what both *sql.DB and *sql.Tx offer; handlers use it so they work inside a transaction.
type DB interface {
	Exec(string, ...any) (sql.Result, error)
	Query(string, ...any) (*sql.Rows, error)
	QueryRow(string, ...any) *sql.Row
}

type Store struct{ db *sql.DB }

// migrations are applied in order and recorded in schema_migrations. Never edit an applied one;
// append a new migration instead.
var migrations = []string{
	// 1: identity
	`CREATE TABLE workspaces(id INTEGER PRIMARY KEY, name TEXT NOT NULL);
CREATE TABLE users(id INTEGER PRIMARY KEY, workspace INTEGER NOT NULL REFERENCES workspaces(id), email TEXT NOT NULL UNIQUE, name TEXT NOT NULL, role TEXT NOT NULL CHECK(role IN('viewer','member','admin')), salt TEXT NOT NULL DEFAULT '', password_hash TEXT NOT NULL DEFAULT '', active INTEGER NOT NULL DEFAULT 1);
CREATE TABLE sessions(token_hash TEXT PRIMARY KEY, user INTEGER NOT NULL REFERENCES users(id), created_at TEXT NOT NULL, expires_at TEXT NOT NULL);
CREATE TABLE preferences(user INTEGER PRIMARY KEY REFERENCES users(id), locale TEXT NOT NULL DEFAULT 'en', theme TEXT NOT NULL DEFAULT 'light', density TEXT NOT NULL DEFAULT 'comfortable');`,
	// 2: projects and issues
	`CREATE TABLE projects(id INTEGER PRIMARY KEY, workspace INTEGER NOT NULL REFERENCES workspaces(id), key TEXT NOT NULL UNIQUE, name TEXT NOT NULL, description TEXT NOT NULL DEFAULT '', lead INTEGER REFERENCES users(id), next_number INTEGER NOT NULL DEFAULT 1, archived INTEGER NOT NULL DEFAULT 0, created_at TEXT NOT NULL);
CREATE TABLE project_members(project INTEGER NOT NULL REFERENCES projects(id), user INTEGER NOT NULL REFERENCES users(id), PRIMARY KEY(project,user));
CREATE TABLE workflow_statuses(project INTEGER NOT NULL REFERENCES projects(id), key TEXT NOT NULL, name TEXT NOT NULL, category TEXT NOT NULL CHECK(category IN('todo','doing','done')), position INTEGER NOT NULL, PRIMARY KEY(project,key));
CREATE TABLE sprints(id INTEGER PRIMARY KEY, project INTEGER NOT NULL REFERENCES projects(id), name TEXT NOT NULL, goal TEXT NOT NULL DEFAULT '', state TEXT NOT NULL CHECK(state IN('planned','active','closed')), start_date TEXT NOT NULL, end_date TEXT NOT NULL, capacity INTEGER NOT NULL DEFAULT 0, created_at TEXT NOT NULL);
CREATE UNIQUE INDEX sprints_one_active ON sprints(project) WHERE state='active';
CREATE TABLE labels(id INTEGER PRIMARY KEY, project INTEGER NOT NULL REFERENCES projects(id), name TEXT NOT NULL, color TEXT NOT NULL, UNIQUE(project,name));
CREATE TABLE issues(id INTEGER PRIMARY KEY, project INTEGER NOT NULL REFERENCES projects(id), number INTEGER NOT NULL, type TEXT NOT NULL CHECK(type IN('epic','story','task','bug')), title TEXT NOT NULL, description TEXT NOT NULL DEFAULT '', status TEXT NOT NULL, priority INTEGER NOT NULL CHECK(priority BETWEEN 1 AND 4), estimate INTEGER NOT NULL DEFAULT 0, assignee INTEGER REFERENCES users(id), reporter INTEGER NOT NULL REFERENCES users(id), sprint INTEGER REFERENCES sprints(id), parent INTEGER REFERENCES issues(id), start_date TEXT NOT NULL DEFAULT '', due_date TEXT NOT NULL DEFAULT '', version INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL, updated_at TEXT NOT NULL, UNIQUE(project,number));
CREATE INDEX issues_project_status ON issues(project,status);
CREATE INDEX issues_assignee ON issues(assignee,status);
CREATE INDEX issues_sprint ON issues(sprint);
CREATE INDEX issues_parent ON issues(parent);
CREATE INDEX issues_updated ON issues(updated_at);
CREATE TABLE issue_labels(issue INTEGER NOT NULL REFERENCES issues(id) ON DELETE CASCADE, label INTEGER NOT NULL REFERENCES labels(id), PRIMARY KEY(issue,label));
CREATE INDEX issue_labels_label ON issue_labels(label);`,
	// 3: discussion, history, views
	`CREATE TABLE comments(id INTEGER PRIMARY KEY, issue INTEGER NOT NULL REFERENCES issues(id) ON DELETE CASCADE, author INTEGER NOT NULL REFERENCES users(id), body TEXT NOT NULL, created_at TEXT NOT NULL);
CREATE INDEX comments_issue ON comments(issue,id);
CREATE TABLE activity(id INTEGER PRIMARY KEY, issue INTEGER NOT NULL REFERENCES issues(id) ON DELETE CASCADE, actor INTEGER NOT NULL REFERENCES users(id), kind TEXT NOT NULL, field TEXT NOT NULL DEFAULT '', old_value TEXT NOT NULL DEFAULT '', new_value TEXT NOT NULL DEFAULT '', at TEXT NOT NULL);
CREATE INDEX activity_issue ON activity(issue,id);
CREATE INDEX activity_at ON activity(at);
CREATE TABLE saved_views(id INTEGER PRIMARY KEY, user INTEGER NOT NULL REFERENCES users(id), project INTEGER REFERENCES projects(id), name TEXT NOT NULL, filters TEXT NOT NULL CHECK(json_valid(filters)), shared INTEGER NOT NULL DEFAULT 0, created_at TEXT NOT NULL);`,
	// 4: audit and idempotency
	`CREATE TABLE audit(id INTEGER PRIMARY KEY, at TEXT NOT NULL, user INTEGER, method TEXT NOT NULL, path TEXT NOT NULL, action TEXT NOT NULL, entity TEXT NOT NULL, entity_id INTEGER NOT NULL DEFAULT 0, summary TEXT NOT NULL, idempotency_key TEXT NOT NULL DEFAULT '');
CREATE INDEX audit_at ON audit(id);
CREATE INDEX audit_entity ON audit(entity,entity_id);
CREATE TABLE idempotency(user INTEGER NOT NULL, key TEXT NOT NULL, method TEXT NOT NULL, path TEXT NOT NULL, request_hash TEXT NOT NULL, status INTEGER NOT NULL, body TEXT NOT NULL, at TEXT NOT NULL, PRIMARY KEY(user,key));`,
	// 5: five roles, people's profile columns, preferences as one JSON object, audit_log, meta.
	// The old role column (viewer, member, admin) is copied into the new one and dropped.
	`ALTER TABLE users ADD COLUMN title TEXT NOT NULL DEFAULT '';
ALTER TABLE users ADD COLUMN color TEXT NOT NULL DEFAULT '';
ALTER TABLE users ADD COLUMN version INTEGER NOT NULL DEFAULT 1;
ALTER TABLE users ADD COLUMN deactivated_at TEXT;
ALTER TABLE users ADD COLUMN access TEXT NOT NULL DEFAULT 'member' CHECK(access IN('guest','viewer','member','lead','admin'));
UPDATE users SET access=CASE role WHEN 'admin' THEN 'admin' WHEN 'viewer' THEN 'viewer' ELSE 'member' END;
ALTER TABLE users DROP COLUMN role;
ALTER TABLE users RENAME COLUMN access TO role;
ALTER TABLE preferences ADD COLUMN json TEXT NOT NULL DEFAULT '{}';
UPDATE preferences SET json=json_object('locale',locale,'mode',theme,'density',density);
ALTER TABLE audit RENAME TO audit_log;
ALTER TABLE audit_log ADD COLUMN user_name TEXT NOT NULL DEFAULT '';
ALTER TABLE audit_log ADD COLUMN detail TEXT NOT NULL DEFAULT '';
UPDATE audit_log SET user_name=COALESCE((SELECT name FROM users WHERE users.id=audit_log.user),'');
CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);`,
	// 6: the password in one column, pbkdf2$<rounds>$<salt hex>$<key hex>. The old salt was used
	// as the bytes of its own text, so its hex is what the new format stores; old hashes still verify.
	`UPDATE users SET password_hash='pbkdf2$'||substr(password_hash,1,instr(password_hash,'$')-1)||'$'||lower(hex(salt))||'$'||substr(password_hash,instr(password_hash,'$')+1) WHERE password_hash<>'' AND password_hash NOT LIKE 'pbkdf2$%';
ALTER TABLE users DROP COLUMN salt;`,
}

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
	if err = s.migrate(); err != nil {
		db.Close()
		return nil, err
	}
	return s, nil
}

func (s *Store) migrate() error {
	if _, err := s.db.Exec(`CREATE TABLE IF NOT EXISTS schema_migrations(version INTEGER PRIMARY KEY, applied_at TEXT NOT NULL)`); err != nil {
		return err
	}
	var current int
	if err := s.db.QueryRow(`SELECT COALESCE(MAX(version),0) FROM schema_migrations`).Scan(&current); err != nil {
		return err
	}
	for i := current; i < len(migrations); i++ {
		tx, err := s.db.Begin()
		if err != nil {
			return err
		}
		if _, err = tx.Exec(migrations[i]); err != nil {
			tx.Rollback()
			return fmt.Errorf("migration %d: %w", i+1, err)
		}
		if _, err = tx.Exec(`INSERT INTO schema_migrations VALUES(?,?)`, i+1, stamp(realNow())); err != nil {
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

// realNow is the default clock: main replaces it with the --clock one under --demo, tests with a fixed one.
func realNow() time.Time { return time.Now() }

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
