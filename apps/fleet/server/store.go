package main

import (
	"database/sql"
	"fmt"
	"net/url"
	"path/filepath"
	"time"

	_ "modernc.org/sqlite"
)

// querier is what both *sql.DB and *sql.Tx offer; handlers read through it.
type querier interface {
	Exec(query string, args ...any) (sql.Result, error)
	Query(query string, args ...any) (*sql.Rows, error)
	QueryRow(query string, args ...any) *sql.Row
}

type Store struct {
	db *sql.DB
}

// migrations are applied in order, once each, and recorded in schema_migrations.
var migrations = []struct {
	version int
	name    string
	sql     string
}{
	{1, "core", `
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
	{2, "route version", `ALTER TABLE routes ADD COLUMN version INTEGER NOT NULL DEFAULT 1;`},
	// infra (F1): the infrastructure tables of plan section 3 other than users and sessions
	// (F2). idempotency and audit_log of migration 1 have another shape (no user in the key,
	// no body hash; a role column and no summary), so they are dropped and made again. Both
	// hold only synthetic and transient rows, and nothing references them.
	{3, "infra", `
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
	{4, "auth", `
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
	{5, "domain", domainSQL},
}

func openStore(path string) (*Store, error) { return openStoreUpTo(path, len(migrations)) }

// openStoreUpTo opens the database and migrates it to the given version (tests use an old one).
func openStoreUpTo(path string, max int) (*Store, error) {
	if path != ":memory:" {
		path = filepath.ToSlash(path)
	}
	query := url.Values{}
	query.Add("_pragma", "busy_timeout(10000)")
	query.Add("_pragma", "foreign_keys(1)")
	query.Add("_pragma", "journal_mode(WAL)")
	query.Add("_pragma", "synchronous(NORMAL)")
	query.Set("_txlock", "immediate")
	dsn := "file:" + path + "?" + query.Encode()
	db, err := sql.Open("sqlite", dsn)
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(8)
	s := &Store{db: db}
	if err := s.migrateUpTo(max); err != nil {
		db.Close()
		return nil, err
	}
	return s, nil
}

func (s *Store) migrate() error { return s.migrateUpTo(len(migrations)) }

// migrateUpTo applies the migrations up to and including version max.
func (s *Store) migrateUpTo(max int) error {
	if _, err := s.db.Exec("CREATE TABLE IF NOT EXISTS schema_migrations(version INTEGER PRIMARY KEY, name TEXT NOT NULL, applied_at TEXT NOT NULL)"); err != nil {
		return err
	}
	for _, m := range migrations {
		if m.version > max {
			break
		}
		var found int
		if err := s.db.QueryRow("SELECT COUNT(*) FROM schema_migrations WHERE version=?", m.version).Scan(&found); err != nil {
			return err
		}
		if found > 0 {
			continue
		}
		tx, err := s.db.Begin()
		if err != nil {
			return err
		}
		if _, err = tx.Exec(m.sql); err == nil {
			_, err = tx.Exec("INSERT INTO schema_migrations(version,name,applied_at) VALUES(?,?,?)", m.version, m.name, time.Now().UTC().Format(time.RFC3339))
		}
		if err != nil {
			tx.Rollback()
			return fmt.Errorf("migration %d (%s): %w", m.version, m.name, err)
		}
		if err = tx.Commit(); err != nil {
			return err
		}
	}
	return nil
}

// expireIdempotency deletes stored answers older than 24 hours (COMMON 1.8).
func (s *Store) expireIdempotency(now time.Time) {
	_, _ = s.db.Exec("DELETE FROM idempotency WHERE at < ?", now.UTC().Add(-24*time.Hour).Format(time.RFC3339Nano))
}

func (s *Store) count(table string) int {
	var n int
	_ = s.db.QueryRow("SELECT COUNT(*) FROM " + table).Scan(&n)
	return n
}
