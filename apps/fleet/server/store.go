package main

import (
	"database/sql"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// querier is what both *sql.DB and *sql.Tx offer; handlers read through it.
type querier = klar.DB

// Store is the database outside a request: seeding and tests.
type Store struct {
	db *sql.DB
}

// migrations are run by klar.Open, once each, and recorded in schema_migrations. The list
// only grows at the end; a committed migration is never edited or renumbered.
var migrations = []klar.Migration{
	{Version: 1, Name: "core", SQL: `
CREATE TABLE users(
  id INTEGER PRIMARY KEY, email TEXT NOT NULL UNIQUE, name TEXT NOT NULL, role TEXT NOT NULL,
  salt BLOB NOT NULL, hash BLOB NOT NULL, driver_id INTEGER, created_at TEXT NOT NULL);
CREATE TABLE sessions(
  token TEXT PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users(id),
  created_at TEXT NOT NULL, expires_at TEXT NOT NULL);
CREATE TABLE depots(
  id INTEGER PRIMARY KEY, code TEXT NOT NULL UNIQUE, name TEXT NOT NULL, city TEXT NOT NULL);
CREATE TABLE vehicles(
  id INTEGER PRIMARY KEY, plate TEXT NOT NULL UNIQUE, depot_id INTEGER NOT NULL REFERENCES depots(id),
  kind TEXT NOT NULL, capacity_kg INTEGER NOT NULL, status TEXT NOT NULL,
  odometer_km INTEGER NOT NULL, next_service_on TEXT NOT NULL, version INTEGER NOT NULL DEFAULT 1,
  created_at TEXT NOT NULL, updated_at TEXT NOT NULL);
CREATE INDEX vehicles_depot ON vehicles(depot_id);
CREATE INDEX vehicles_status ON vehicles(status);
CREATE TABLE maintenance(
  id INTEGER PRIMARY KEY, vehicle_id INTEGER NOT NULL REFERENCES vehicles(id),
  kind TEXT NOT NULL, due_on TEXT NOT NULL, done_on TEXT, note TEXT NOT NULL DEFAULT '');
CREATE INDEX maintenance_vehicle ON maintenance(vehicle_id);
CREATE TABLE drivers(
  id INTEGER PRIMARY KEY, name TEXT NOT NULL, licence TEXT NOT NULL, phone TEXT NOT NULL,
  depot_id INTEGER NOT NULL REFERENCES depots(id), active INTEGER NOT NULL DEFAULT 1);
CREATE INDEX drivers_depot ON drivers(depot_id);
CREATE TABLE routes(
  id INTEGER PRIMARY KEY, code TEXT NOT NULL UNIQUE, depot_id INTEGER NOT NULL REFERENCES depots(id),
  driver_id INTEGER NOT NULL REFERENCES drivers(id), vehicle_id INTEGER NOT NULL REFERENCES vehicles(id),
  planned_on TEXT NOT NULL, status TEXT NOT NULL, created_at TEXT NOT NULL);
CREATE INDEX routes_day ON routes(planned_on, depot_id);
CREATE INDEX routes_driver ON routes(driver_id, planned_on);
CREATE INDEX routes_vehicle ON routes(vehicle_id, planned_on);
CREATE TABLE shifts(
  id INTEGER PRIMARY KEY, driver_id INTEGER NOT NULL REFERENCES drivers(id),
  vehicle_id INTEGER NOT NULL REFERENCES vehicles(id), route_id INTEGER REFERENCES routes(id),
  starts_at TEXT NOT NULL, ends_at TEXT NOT NULL);
CREATE INDEX shifts_start ON shifts(starts_at);
CREATE TABLE orders(
  id INTEGER PRIMARY KEY, number TEXT NOT NULL UNIQUE, customer TEXT NOT NULL, address TEXT NOT NULL,
  city TEXT NOT NULL, depot_id INTEGER NOT NULL REFERENCES depots(id), status TEXT NOT NULL,
  window_start TEXT NOT NULL, window_end TEXT NOT NULL, weight_kg INTEGER NOT NULL,
  priority TEXT NOT NULL, version INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL, updated_at TEXT NOT NULL);
CREATE INDEX orders_status ON orders(status);
CREATE INDEX orders_depot ON orders(depot_id);
CREATE INDEX orders_window ON orders(window_start);
CREATE INDEX orders_customer ON orders(customer);
CREATE TABLE stops(
  id INTEGER PRIMARY KEY, order_id INTEGER NOT NULL UNIQUE REFERENCES orders(id),
  route_id INTEGER NOT NULL REFERENCES routes(id), seq INTEGER NOT NULL, status TEXT NOT NULL,
  completed_at TEXT, on_time INTEGER, note TEXT NOT NULL DEFAULT '');
CREATE INDEX stops_route ON stops(route_id, seq);
CREATE INDEX stops_done ON stops(completed_at);
CREATE TABLE exceptions(
  id INTEGER PRIMARY KEY, order_id INTEGER NOT NULL REFERENCES orders(id),
  stop_id INTEGER REFERENCES stops(id), kind TEXT NOT NULL, status TEXT NOT NULL,
  note TEXT NOT NULL DEFAULT '', resolution TEXT NOT NULL DEFAULT '', reported_by TEXT NOT NULL,
  created_at TEXT NOT NULL, resolved_at TEXT);
CREATE INDEX exceptions_status ON exceptions(status, kind);
CREATE INDEX exceptions_order ON exceptions(order_id);
CREATE TABLE pod_files(
  id INTEGER PRIMARY KEY, stop_id INTEGER NOT NULL REFERENCES stops(id), filename TEXT NOT NULL,
  content_type TEXT NOT NULL, size INTEGER NOT NULL, path TEXT NOT NULL, uploaded_by TEXT NOT NULL,
  created_at TEXT NOT NULL);
CREATE INDEX pod_stop ON pod_files(stop_id);
CREATE TABLE audit_log(
  id INTEGER PRIMARY KEY, at TEXT NOT NULL, user_id INTEGER, user_name TEXT NOT NULL, role TEXT NOT NULL,
  action TEXT NOT NULL, entity TEXT NOT NULL, entity_id INTEGER, detail TEXT NOT NULL DEFAULT '');
CREATE INDEX audit_at ON audit_log(at);
CREATE INDEX audit_entity ON audit_log(entity, entity_id);
CREATE TABLE idempotency(
  key TEXT PRIMARY KEY, scope TEXT NOT NULL, status INTEGER NOT NULL, body TEXT NOT NULL, at TEXT NOT NULL);
CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);
`},
	{Version: 2, Name: "route version", SQL: `ALTER TABLE routes ADD COLUMN version INTEGER NOT NULL DEFAULT 1;`},
	// infra (F1): the infrastructure tables of plan section 3 other than users and sessions
	// (F2). idempotency and audit_log of migration 1 have another shape (no user in the key,
	// no body hash; a role column and no summary), so they are dropped and made again. Both
	// hold only synthetic and transient rows, and nothing references them.
	{Version: 3, Name: "infra", SQL: `
DROP TABLE idempotency;
DROP TABLE audit_log;
CREATE TABLE idempotency(
  user_id INTEGER NOT NULL, key TEXT NOT NULL, method TEXT NOT NULL, path TEXT NOT NULL, body_hash TEXT NOT NULL,
  status INTEGER NOT NULL, body TEXT NOT NULL, at TEXT NOT NULL, PRIMARY KEY(user_id, key));
CREATE INDEX idempotency_at ON idempotency(at);
CREATE TABLE audit_log(
  id INTEGER PRIMARY KEY, at TEXT NOT NULL, user_id INTEGER, user_name TEXT NOT NULL, action TEXT NOT NULL,
  entity TEXT NOT NULL, entity_id INTEGER, summary TEXT NOT NULL DEFAULT '', detail TEXT NOT NULL DEFAULT '{}',
  idempotency_key TEXT NOT NULL DEFAULT '');
CREATE INDEX audit_at ON audit_log(at, id);
CREATE INDEX audit_entity ON audit_log(entity, entity_id);
CREATE INDEX audit_user ON audit_log(user_id);
CREATE TABLE user_depots(
  user_id INTEGER NOT NULL REFERENCES users(id), depot_id INTEGER NOT NULL REFERENCES depots(id),
  PRIMARY KEY(user_id, depot_id));
CREATE TABLE preferences(
  user_id INTEGER PRIMARY KEY REFERENCES users(id), json TEXT NOT NULL DEFAULT '{}', ui TEXT NOT NULL DEFAULT '');
CREATE TABLE saved_views(
  user_id INTEGER NOT NULL REFERENCES users(id), list TEXT NOT NULL, json TEXT NOT NULL, updated_at TEXT NOT NULL,
  PRIMARY KEY(user_id, list));
CREATE TABLE notifications(
  id INTEGER PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users(id), kind TEXT NOT NULL, entity TEXT NOT NULL,
  entity_id INTEGER NOT NULL, title TEXT NOT NULL, body TEXT NOT NULL DEFAULT '', at TEXT NOT NULL, read_at TEXT);
CREATE INDEX notifications_user ON notifications(user_id, read_at, id);
CREATE TABLE planning_rules(
  id INTEGER PRIMARY KEY CHECK(id = 1),
  max_continuous_drive_min INTEGER NOT NULL DEFAULT 270, break_min INTEGER NOT NULL DEFAULT 45,
  max_daily_drive_min INTEGER NOT NULL DEFAULT 540, max_weekly_drive_min INTEGER NOT NULL DEFAULT 3360,
  max_fortnight_drive_min INTEGER NOT NULL DEFAULT 5400, max_shift_min INTEGER NOT NULL DEFAULT 780,
  min_rest_min INTEGER NOT NULL DEFAULT 660, max_week_work_min INTEGER NOT NULL DEFAULT 2880,
  loading_min INTEGER NOT NULL DEFAULT 30, service_base_min INTEGER NOT NULL DEFAULT 6,
  service_per_50kg_min INTEGER NOT NULL DEFAULT 1, on_time_tolerance_min INTEGER NOT NULL DEFAULT 0,
  late_reason_min INTEGER NOT NULL DEFAULT 15, long_wait_min INTEGER NOT NULL DEFAULT 30,
  speed_near_kmh INTEGER NOT NULL DEFAULT 22, speed_mid_kmh INTEGER NOT NULL DEFAULT 35,
  speed_far_kmh INTEGER NOT NULL DEFAULT 60, detour_percent INTEGER NOT NULL DEFAULT 130,
  range_percent INTEGER NOT NULL DEFAULT 85, max_attempts INTEGER NOT NULL DEFAULT 3,
  on_time_target_percent INTEGER NOT NULL DEFAULT 95, exception_urgent_min INTEGER NOT NULL DEFAULT 15,
  exception_failed_min INTEGER NOT NULL DEFAULT 30, version INTEGER NOT NULL DEFAULT 1,
  created_at TEXT NOT NULL DEFAULT '', updated_at TEXT NOT NULL DEFAULT '');
INSERT INTO planning_rules(id) VALUES(1);
`},
	// auth (F2): users and sessions in their final shape. A user keeps its stored hash, now as
	// the one text column pbkdf2$<rounds>$<salt hex>$<key hex> (migration 1 used 60 000
	// rounds), and is active. Sessions held the token in clear, so they all end: the new table
	// stores only the SHA-256 of the token. Children of users are empty here (nothing wrote
	// them before F2), so the drop is safe with foreign keys on.
	{Version: 4, Name: "auth", SQL: `
DROP TABLE sessions;
CREATE TABLE users_new(
  id INTEGER PRIMARY KEY, email TEXT NOT NULL UNIQUE, name TEXT NOT NULL, role TEXT NOT NULL,
  password TEXT NOT NULL DEFAULT '', active INTEGER NOT NULL DEFAULT 1, driver_id INTEGER,
  version INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL, updated_at TEXT NOT NULL DEFAULT '');
INSERT INTO users_new(id,email,name,role,password,active,driver_id,version,created_at,updated_at)
  SELECT id,email,name,role,'pbkdf2$60000$'||lower(hex(salt))||'$'||lower(hex(hash)),1,driver_id,1,created_at,created_at FROM users;
DROP TABLE users;
ALTER TABLE users_new RENAME TO users;
CREATE TABLE sessions(
  token_hash TEXT PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users(id),
  created_at TEXT NOT NULL, expires_at TEXT NOT NULL);
CREATE INDEX sessions_user ON sessions(user_id);
`},
	{Version: 5, Name: "domain", SQL: domainSQL},
	// Sessions, idempotency keys and the audit trail are kept by klar-go (klar_sessions,
	// klar_idempotency, klar_audit) from here on. Every audit row moves over; the old sessions
	// end (their users sign in again) and the stored answers go (they are 24 hours old at most).
	{Version: 6, Name: "klar_tables", SQL: `
INSERT INTO klar_audit(id,at,user_id,user_name,action,entity,entity_id,summary,detail,idempotency_key)
  SELECT id,at,user_id,user_name,action,entity,COALESCE(entity_id,0),summary,detail,idempotency_key FROM audit_log;
DROP TABLE audit_log;
DROP TABLE sessions;
DROP TABLE idempotency;
`},
	{Version: 7, Name: "closeout", SQL: closeoutSQL},
	{Version: 8, Name: "driver_seen", SQL: noticeSQL},
	{Version: 9, Name: "notes", SQL: notesSQL},
	{Version: 10, Name: "speed", SQL: speedSQL},
	{Version: 11, Name: "late_risk", SQL: lateRiskSQL},
	{Version: 12, Name: "personal", SQL: personalSQL},
}

// personalSQL moves what each person keeps into the tables of klar-go. The interface text of
// PUT /api/preferences/ui gets a table of its own, first, since a person may have that and no
// preferences. Only text that no client could read is left behind (broken JSON, or JSON of another
// shape), also one view of a list: the old client skipped it, and the new one refuses the whole list for it. The notifications get new ids in the order they came: the id is the order of the inbox, and
// the old seed numbered them otherwise. Their English title and body stay as params, which the client
// still reads (Copy.Notices).
const personalSQL = `
CREATE TABLE user_ui(user_id INTEGER PRIMARY KEY, ui TEXT NOT NULL);
INSERT INTO user_ui(user_id,ui) SELECT user_id,ui FROM preferences WHERE ui<>'';
INSERT INTO klar_preferences(user_id,json) SELECT user_id,json FROM preferences
  WHERE CASE WHEN json_valid(json) THEN json_type(json)='object' AND json<>'{}' ELSE 0 END;
DROP TABLE preferences;
INSERT INTO klar_saved_views(user_id,list,views) SELECT user_id,list,(
    SELECT json_group_array(json(value)) FROM (SELECT value FROM json_each(saved_views.json)
      WHERE CASE WHEN type='object' THEN json_type(value,'$.rule')='object' AND json_type(value,'$.name')='text'
        AND trim(json_extract(value,'$.name'),char(9,10,13,32))<>'' AND NOT (ifnull(json_type(value,'$.v'),'')='integer' AND json_extract(value,'$.v')>1) ELSE 0 END ORDER BY key))
  FROM saved_views
  WHERE CASE WHEN json_valid(json) THEN json_type(json)='array' ELSE 0 END;
DROP TABLE saved_views;
INSERT INTO klar_notifications(user_id,at,kind,params,entity,entity_id,read_at)
  SELECT user_id,at,kind,json_object('title',title,'body',body),entity,entity_id,read_at FROM notifications ORDER BY at,id;
DROP TABLE notifications;
`

func (s *Store) count(table string) int {
	var n int
	_ = s.db.QueryRow("SELECT COUNT(*) FROM " + table).Scan(&n)
	return n
}
