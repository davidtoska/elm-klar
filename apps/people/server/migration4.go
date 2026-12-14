package main

// migration4 is the refit of S3b (plan 3.1). Children are dropped before users
// because foreign keys are on; users, sessions and preferences keep their rows.
func migration4() string {
	return `
CREATE TABLE preferences_old AS SELECT user_id, json_object('locale',locale,'mode',theme,'density',density) AS json FROM preferences;
CREATE TABLE sessions_old AS SELECT token_hash, user_id, expires FROM sessions;
DROP TABLE sessions;
DROP TABLE preferences;
CREATE TABLE users_new(
	id INTEGER PRIMARY KEY,
	employee_id INTEGER NOT NULL UNIQUE REFERENCES employees(id),
	email TEXT NOT NULL UNIQUE COLLATE NOCASE,
	role TEXT NOT NULL,
	password_hash TEXT NOT NULL,
	active INTEGER NOT NULL DEFAULT 1 CHECK(active IN (0,1)),
	version INTEGER NOT NULL DEFAULT 1,
	last_sign_in_at TEXT NOT NULL DEFAULT '');
INSERT INTO users_new(id, employee_id, email, role, password_hash) SELECT id, employee_id, email, role, password_hash FROM users;
DROP TABLE users;
ALTER TABLE users_new RENAME TO users;
CREATE TABLE sessions(
	token_hash TEXT PRIMARY KEY,
	user_id INTEGER NOT NULL REFERENCES users(id),
	expires_at TEXT NOT NULL,
	created_at TEXT NOT NULL);
CREATE INDEX sessions_user ON sessions(user_id);
INSERT INTO sessions(token_hash, user_id, expires_at, created_at) SELECT token_hash, user_id, expires, expires FROM sessions_old;
DROP TABLE sessions_old;
CREATE TABLE preferences(user_id INTEGER PRIMARY KEY REFERENCES users(id), json TEXT NOT NULL);
INSERT INTO preferences(user_id, json) SELECT user_id, json FROM preferences_old;
DROP TABLE preferences_old;
DROP TABLE idempotency;
CREATE TABLE idempotency(
	user_id INTEGER NOT NULL,
	key TEXT NOT NULL,
	method TEXT NOT NULL,
	path TEXT NOT NULL,
	body_hash TEXT NOT NULL,
	status INTEGER NOT NULL,
	body TEXT NOT NULL,
	at TEXT NOT NULL,
	PRIMARY KEY(user_id, key));
CREATE INDEX idempotency_at ON idempotency(at);
ALTER TABLE audit RENAME TO audit_log;
ALTER TABLE audit_log RENAME COLUMN actor_id TO user_id;
ALTER TABLE audit_log RENAME COLUMN actor_name TO user_name;
ALTER TABLE audit_log ADD COLUMN detail TEXT NOT NULL DEFAULT '';
ALTER TABLE audit_log ADD COLUMN idempotency_key TEXT NOT NULL DEFAULT '';
CREATE INDEX audit_log_at ON audit_log(at, id);
CREATE TABLE role_permissions(
	role TEXT NOT NULL,
	permission TEXT NOT NULL,
	PRIMARY KEY(role, permission));
` + migration4Grants() + `
CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);
CREATE TABLE saved_views(
	id INTEGER PRIMARY KEY,
	user_id INTEGER NOT NULL REFERENCES users(id),
	list TEXT NOT NULL,
	name TEXT NOT NULL,
	json TEXT NOT NULL,
	is_shared INTEGER NOT NULL DEFAULT 0,
	is_default INTEGER NOT NULL DEFAULT 0,
	position INTEGER NOT NULL DEFAULT 0);
CREATE INDEX saved_views_user ON saved_views(user_id, list);`
}
