package main

type migration struct {
	version int
	name    string
	sql     string
}

// migrations only grows at the end. Never edit one that is committed: a change to a table is a
// new migration. Each slice adds its own (catalogue, telemetry, logs, alerting, ...).
var migrations = []migration{
	{1, "foundation", `
CREATE TABLE users(id INTEGER PRIMARY KEY, email TEXT NOT NULL UNIQUE, name TEXT NOT NULL,
  role TEXT NOT NULL CHECK(role IN('admin','lead','engineer','comms','viewer')),
  title TEXT NOT NULL DEFAULT '', time_zone TEXT NOT NULL DEFAULT 'Europe/Oslo',
  active INTEGER NOT NULL DEFAULT 1, password_hash TEXT NOT NULL DEFAULT '',
  version INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL);
CREATE TABLE sessions(token_hash TEXT PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users(id),
  created_at TEXT NOT NULL, expires_at TEXT NOT NULL);
CREATE INDEX sessions_user ON sessions(user_id);
CREATE TABLE preferences(user_id INTEGER PRIMARY KEY REFERENCES users(id), json TEXT NOT NULL CHECK(json_valid(json)));
CREATE TABLE idempotency(user_id INTEGER NOT NULL, key TEXT NOT NULL, method TEXT NOT NULL, path TEXT NOT NULL,
  body_hash TEXT NOT NULL, status INTEGER NOT NULL, body TEXT NOT NULL, at TEXT NOT NULL, PRIMARY KEY(user_id, key));
CREATE TABLE audit_log(id INTEGER PRIMARY KEY, at TEXT NOT NULL, user_id INTEGER, user_name TEXT NOT NULL DEFAULT '',
  action TEXT NOT NULL, entity TEXT NOT NULL, entity_id TEXT NOT NULL DEFAULT '', summary TEXT NOT NULL,
  detail TEXT NOT NULL DEFAULT '{}', idempotency_key TEXT NOT NULL DEFAULT '');
CREATE INDEX audit_at ON audit_log(at, id);
CREATE INDEX audit_entity ON audit_log(entity, entity_id);
CREATE INDEX audit_user ON audit_log(user_id);
CREATE TABLE teams(id INTEGER PRIMARY KEY, key TEXT NOT NULL UNIQUE, name TEXT NOT NULL, color_hex TEXT NOT NULL,
  version INTEGER NOT NULL DEFAULT 1);
CREATE TABLE team_members(team_id INTEGER NOT NULL REFERENCES teams(id), user_id INTEGER NOT NULL REFERENCES users(id),
  is_lead INTEGER NOT NULL DEFAULT 0, PRIMARY KEY(team_id, user_id));
CREATE INDEX team_members_user ON team_members(user_id);
CREATE TABLE saved_views(user_id INTEGER REFERENCES users(id), list TEXT NOT NULL, json TEXT NOT NULL CHECK(json_valid(json)),
  updated_at TEXT NOT NULL, UNIQUE(user_id, list));
CREATE TABLE notifications(id INTEGER PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users(id), kind TEXT NOT NULL,
  title TEXT NOT NULL, body TEXT NOT NULL DEFAULT '', entity TEXT NOT NULL DEFAULT '', entity_id TEXT NOT NULL DEFAULT '',
  at TEXT NOT NULL, read_at TEXT, dismissed_at TEXT);
CREATE INDEX notifications_user ON notifications(user_id, dismissed_at, at);
CREATE TABLE sequences(name TEXT PRIMARY KEY, next INTEGER NOT NULL);`},
}
