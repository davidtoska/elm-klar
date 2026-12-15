package main

import (
	"database/sql"
	"fmt"
	"os"
	"path/filepath"

	_ "modernc.org/sqlite"
)

// DB is what handlers read and write through: the database for reads, the
// transaction of the request for writes.
type DB interface {
	Exec(string, ...any) (sql.Result, error)
	Query(string, ...any) (*sql.Rows, error)
	QueryRow(string, ...any) *sql.Row
}

// migrations are applied in order, each in its own transaction, and recorded in
// the migrations table. Never edit an applied migration; append a new one.
var migrations = []string{
	// 1: organisation
	`CREATE TABLE departments(
		id INTEGER PRIMARY KEY,
		name TEXT NOT NULL UNIQUE,
		parent_id INTEGER REFERENCES departments(id),
		head_id INTEGER,
		cost_center TEXT NOT NULL DEFAULT '');
	CREATE TABLE employees(
		id INTEGER PRIMARY KEY,
		number TEXT NOT NULL UNIQUE,
		first_name TEXT NOT NULL,
		last_name TEXT NOT NULL,
		email TEXT NOT NULL UNIQUE COLLATE NOCASE,
		phone TEXT NOT NULL DEFAULT '',
		title TEXT NOT NULL,
		department_id INTEGER NOT NULL REFERENCES departments(id),
		manager_id INTEGER REFERENCES employees(id),
		status TEXT NOT NULL CHECK(status IN ('active','on_leave','terminated')),
		location TEXT NOT NULL,
		employment_type TEXT NOT NULL,
		hire_date TEXT NOT NULL,
		birth_date TEXT NOT NULL DEFAULT '',
		address TEXT NOT NULL DEFAULT '',
		salary INTEGER NOT NULL DEFAULT 0,
		currency TEXT NOT NULL DEFAULT 'NOK',
		bonus_percent INTEGER NOT NULL DEFAULT 0,
		emergency_name TEXT NOT NULL DEFAULT '',
		emergency_phone TEXT NOT NULL DEFAULT '',
		emergency_relation TEXT NOT NULL DEFAULT '',
		version INTEGER NOT NULL DEFAULT 1,
		updated_at TEXT NOT NULL);
	CREATE INDEX employees_name ON employees(last_name, first_name, id);
	CREATE INDEX employees_department ON employees(department_id, id);
	CREATE INDEX employees_manager ON employees(manager_id, id);
	CREATE INDEX employees_status ON employees(status, id);
	CREATE INDEX employees_hire ON employees(hire_date, id);
	CREATE TABLE history(
		id INTEGER PRIMARY KEY,
		employee_id INTEGER NOT NULL REFERENCES employees(id),
		at TEXT NOT NULL,
		actor TEXT NOT NULL,
		field TEXT NOT NULL,
		old_value TEXT NOT NULL,
		new_value TEXT NOT NULL);
	CREATE INDEX history_employee ON history(employee_id, id);`,
	// 2: accounts, leave, reviews, onboarding
	`CREATE TABLE users(
		id INTEGER PRIMARY KEY,
		employee_id INTEGER NOT NULL UNIQUE REFERENCES employees(id),
		email TEXT NOT NULL UNIQUE COLLATE NOCASE,
		role TEXT NOT NULL CHECK(role IN ('employee','manager','hr')),
		password_hash TEXT NOT NULL);
	CREATE TABLE sessions(
		token_hash TEXT PRIMARY KEY,
		user_id INTEGER NOT NULL REFERENCES users(id),
		expires TEXT NOT NULL);
	CREATE TABLE leave_requests(
		id INTEGER PRIMARY KEY,
		employee_id INTEGER NOT NULL REFERENCES employees(id),
		kind TEXT NOT NULL,
		start_date TEXT NOT NULL,
		end_date TEXT NOT NULL,
		days INTEGER NOT NULL,
		status TEXT NOT NULL CHECK(status IN ('pending','approved','rejected','cancelled')),
		reason TEXT NOT NULL DEFAULT '',
		created_at TEXT NOT NULL,
		decided_by INTEGER REFERENCES employees(id),
		decided_at TEXT NOT NULL DEFAULT '',
		decision_comment TEXT NOT NULL DEFAULT '');
	CREATE INDEX leave_employee ON leave_requests(employee_id, start_date);
	CREATE INDEX leave_status ON leave_requests(status, start_date);
	CREATE INDEX leave_range ON leave_requests(start_date, end_date);
	CREATE TABLE leave_days(
		request_id INTEGER NOT NULL REFERENCES leave_requests(id),
		employee_id INTEGER NOT NULL,
		day TEXT NOT NULL,
		PRIMARY KEY(request_id, day));
	CREATE INDEX leave_days_employee ON leave_days(employee_id, day);
	CREATE INDEX leave_days_day ON leave_days(day);
	CREATE TABLE reviews(
		id INTEGER PRIMARY KEY,
		employee_id INTEGER NOT NULL REFERENCES employees(id),
		reviewer_id INTEGER NOT NULL REFERENCES employees(id),
		period TEXT NOT NULL,
		rating INTEGER NOT NULL DEFAULT 0 CHECK(rating BETWEEN 0 AND 5),
		status TEXT NOT NULL CHECK(status IN ('draft','submitted')),
		summary TEXT NOT NULL DEFAULT '',
		updated_at TEXT NOT NULL);
	CREATE INDEX reviews_employee ON reviews(employee_id, period);
	CREATE INDEX reviews_reviewer ON reviews(reviewer_id, status);
	CREATE TABLE onboarding_tasks(
		id INTEGER PRIMARY KEY,
		employee_id INTEGER NOT NULL REFERENCES employees(id),
		title TEXT NOT NULL,
		due_date TEXT NOT NULL,
		done INTEGER NOT NULL DEFAULT 0,
		done_at TEXT NOT NULL DEFAULT '');
	CREATE INDEX onboarding_employee ON onboarding_tasks(employee_id, id);`,
	// 3: audit, idempotency, preferences
	`CREATE TABLE audit(
		id INTEGER PRIMARY KEY,
		at TEXT NOT NULL,
		actor_id INTEGER NOT NULL,
		actor_name TEXT NOT NULL,
		action TEXT NOT NULL,
		entity TEXT NOT NULL,
		entity_id INTEGER NOT NULL,
		summary TEXT NOT NULL);
	CREATE INDEX audit_entity ON audit(entity, entity_id, id);
	CREATE INDEX audit_actor ON audit(actor_id, id);
	CREATE TABLE idempotency(
		key TEXT PRIMARY KEY,
		scope TEXT NOT NULL,
		status INTEGER NOT NULL,
		body TEXT NOT NULL,
		at TEXT NOT NULL);
	CREATE TABLE preferences(
		user_id INTEGER PRIMARY KEY REFERENCES users(id),
		locale TEXT NOT NULL DEFAULT 'en',
		theme TEXT NOT NULL DEFAULT 'system',
		density TEXT NOT NULL DEFAULT 'comfortable');`,
	// 4: roles, hashed sessions, per-user idempotency, audit_log (migration4.go)
	migration4(),
	// 5: organisation, effective-dated records, field access (migration5.go)
	migration5(),
	// 6: leave types, policies, ledger, approval tables (migration6.go)
	migration6(),
}

func openDB(path string) (*sql.DB, error) {
	if path != ":memory:" {
		if err := os.MkdirAll(filepath.Dir(path), 0700); err != nil {
			return nil, err
		}
	}
	db, err := sql.Open("sqlite", path+"?_txlock=immediate&_pragma=busy_timeout(5000)&_pragma=foreign_keys(1)&_pragma=journal_mode(WAL)&_pragma=synchronous(NORMAL)")
	if err != nil {
		return nil, err
	}
	// Reads use the pool; a write handler uses only its own transaction, because a
	// second connection would wait for the first and the request would hang.
	db.SetMaxOpenConns(4)
	if err := migrate(db); err != nil {
		db.Close()
		return nil, err
	}
	return db, nil
}

func migrate(db *sql.DB) error {
	if _, err := db.Exec(`CREATE TABLE IF NOT EXISTS migrations(version INTEGER PRIMARY KEY, at TEXT NOT NULL)`); err != nil {
		return err
	}
	var applied int
	if err := db.QueryRow(`SELECT COALESCE(MAX(version),0) FROM migrations`).Scan(&applied); err != nil {
		return err
	}
	for i := applied; i < len(migrations); i++ {
		tx, err := db.Begin()
		if err != nil {
			return err
		}
		if _, err = tx.Exec(migrations[i]); err == nil {
			_, err = tx.Exec(`INSERT INTO migrations(version, at) VALUES(?, datetime('now'))`, i+1)
		}
		if err != nil {
			tx.Rollback()
			return fmt.Errorf("migration %d: %w", i+1, err)
		}
		if err = tx.Commit(); err != nil {
			return err
		}
	}
	return nil
}

func count(db DB, query string, args ...any) int {
	var n int
	if err := db.QueryRow(query, args...).Scan(&n); err != nil {
		return 0
	}
	return n
}
