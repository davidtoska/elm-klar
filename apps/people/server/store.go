package main

import (
	"database/sql"
	"os"
	"path/filepath"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// DB is what handlers read and write through: the database for reads, the
// transaction of the request for writes.
type DB = klar.DB

// migrations are applied in order by klar.Open, each in its own transaction, and
// recorded in schema_migrations. Never edit an applied migration; append a new one.
// Versions 1 to 6 are the ones the owner's database already has (they were kept in
// a table called migrations until version 7: see adoptOldMigrations).
var migrations = []klar.Migration{
	{Version: 1, Name: "organisation", SQL: `CREATE TABLE departments(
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
	CREATE INDEX history_employee ON history(employee_id, id);`},
	{Version: 2, Name: "accounts_leave_reviews_onboarding", SQL: `CREATE TABLE users(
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
	CREATE INDEX onboarding_employee ON onboarding_tasks(employee_id, id);`},
	{Version: 3, Name: "audit_idempotency_preferences", SQL: `CREATE TABLE audit(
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
		density TEXT NOT NULL DEFAULT 'comfortable');`},
	{Version: 4, Name: "roles_sessions_audit_log", SQL: migration4()},
	{Version: 5, Name: "organisation_records_field_access", SQL: migration5()},
	{Version: 6, Name: "leave_types_policies_ledger", SQL: migration6()},
	// Sessions and the audit trail are kept by klar-go from here on. An audit row keeps
	// its id; its user_id was an employee id and is now the id of that employee's user
	// (0 when there is none, as for the seed's own row).
	{Version: 7, Name: "klar_tables", SQL: `
INSERT INTO klar_sessions(token_hash,user_id,created_at,expires_at)
  SELECT token_hash,user_id,created_at,expires_at FROM sessions;
INSERT INTO klar_audit(id,at,user_id,user_name,action,entity,entity_id,summary,detail,idempotency_key)
  SELECT a.id,a.at,COALESCE((SELECT u.id FROM users u WHERE u.employee_id=a.user_id),0),a.user_name,a.action,a.entity,a.entity_id,a.summary,
    CASE WHEN a.detail='' THEN '{}' ELSE a.detail END,a.idempotency_key FROM audit_log a;
DROP TABLE audit_log;
DROP TABLE sessions;
DROP TABLE idempotency;
`},
	// S9b: a decision by a holder of leave.override is final for its step (override), and
	// roll-forward marks the approver it added to an overdue step (escalated).
	{Version: 8, Name: "approvals_override_escalated", SQL: `
ALTER TABLE approval_approvers ADD COLUMN override INTEGER NOT NULL DEFAULT 0;
ALTER TABLE approval_approvers ADD COLUMN escalated INTEGER NOT NULL DEFAULT 0;
`},
	// S17: checklist templates, runs, steps and tasks.
	{Version: 9, Name: "checklists", SQL: migration9()},
	// S19: review cycles, forms, ratings and results replace the old reviews table.
	{Version: 10, Name: "reviews", SQL: migration10},
	// S25: indexes for the balances list and the absence report at the full seed.
	{Version: 11, Name: "performance", SQL: migration11},
	// S18b: documents.
	{Version: 12, Name: "documents", SQL: migration12},
	{Version: 13, Name: "goals", SQL: migration13},
	{Version: 14, Name: "sick follow-up", SQL: migration14},
	{Version: 15, Name: "proposals", SQL: migration15},
	{Version: 16, Name: "pay round", SQL: migration16}}

// adoptOldMigrations moves the versions the owner's database recorded in its own
// migrations table into schema_migrations, so klar.Open runs only what is new.
// KLAR-GO GAP: klar.Open knows no database that was migrated before klar-go; this is the
// smallest step that keeps People's numbering (1 to 6) and its data.
func adoptOldMigrations(path string) error {
	if _, err := os.Stat(path); err != nil {
		return nil // a new database has nothing to adopt
	}
	db, err := sql.Open("sqlite", "file:"+filepath.ToSlash(path)+"?_pragma=busy_timeout(5000)&_pragma=journal_mode(WAL)")
	if err != nil {
		return err
	}
	defer db.Close()
	if count(db, `SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name='migrations'`) == 0 {
		return nil
	}
	tx, err := db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if _, err = tx.Exec(`CREATE TABLE IF NOT EXISTS schema_migrations(version INTEGER PRIMARY KEY, name TEXT NOT NULL, applied_at TEXT NOT NULL)`); err != nil {
		return err
	}
	for _, m := range migrations {
		if _, err = tx.Exec(`INSERT OR IGNORE INTO schema_migrations(version,name,applied_at) SELECT version,?,at FROM migrations WHERE version=?`, m.Name, m.Version); err != nil {
			return err
		}
	}
	if _, err = tx.Exec(`DROP TABLE migrations`); err != nil {
		return err
	}
	return tx.Commit()
}

func count(db DB, query string, args ...any) int {
	var n int
	if err := db.QueryRow(query, args...).Scan(&n); err != nil {
		return 0
	}
	return n
}
