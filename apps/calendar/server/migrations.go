package main

import (
	"database/sql"
	"fmt"
	"time"
)

// A migration is SQL plus an optional Go backfill that runs in the same transaction.
// The version of an entry is its position at commit time: version 1 is the legacy
// CREATE TABLE IF NOT EXISTS functions (store.go, connections.go, workplace.go), the
// first entry here is version 2. The list only grows at the end; a committed entry is
// never edited. Every added column has a DEFAULT.
type migration struct {
	name  string
	sql   string
	after func(tx *sql.Tx) error
}

var migrations = []migration{
	{name: "foundation", sql: `
CREATE TABLE audit_log(
 id INTEGER PRIMARY KEY AUTOINCREMENT,
 at INTEGER NOT NULL,
 user_id TEXT NOT NULL DEFAULT '',
 user_name TEXT NOT NULL DEFAULT '',
 action TEXT NOT NULL,
 entity TEXT NOT NULL DEFAULT '',
 entity_id TEXT NOT NULL DEFAULT '',
 summary TEXT NOT NULL DEFAULT '',
 detail TEXT NOT NULL DEFAULT '{}',
 idempotency_key TEXT NOT NULL DEFAULT '');
CREATE INDEX audit_log_at ON audit_log(at,id);
CREATE INDEX audit_log_entity ON audit_log(entity,entity_id);
CREATE INDEX audit_log_user ON audit_log(user_id);
CREATE TABLE api_idempotency(
 user_id TEXT NOT NULL,
 key TEXT NOT NULL,
 method TEXT NOT NULL,
 path TEXT NOT NULL,
 body_hash TEXT NOT NULL,
 status INTEGER NOT NULL,
 body TEXT NOT NULL,
 at INTEGER NOT NULL,
 PRIMARY KEY(user_id,key));
CREATE INDEX api_idempotency_at ON api_idempotency(at);
CREATE TABLE saved_views(
 owner_email TEXT NOT NULL,
 list TEXT NOT NULL,
 json TEXT NOT NULL DEFAULT '{}',
 PRIMARY KEY(owner_email,list));`},
	{name: "user settings", sql: `
CREATE TABLE user_settings(
 email TEXT PRIMARY KEY,
 json TEXT NOT NULL DEFAULT '{}',
 preferences TEXT NOT NULL DEFAULT '{}',
 version INTEGER NOT NULL DEFAULT 1);`},
	{name: "event columns", after: backfillEventColumns, sql: `
ALTER TABLE events ADD COLUMN start_utc INTEGER NOT NULL DEFAULT 0;
ALTER TABLE events ADD COLUMN end_utc INTEGER NOT NULL DEFAULT 0;
ALTER TABLE events ADD COLUMN all_day INTEGER NOT NULL DEFAULT 0;
ALTER TABLE events ADD COLUMN zone TEXT NOT NULL DEFAULT '';
ALTER TABLE events ADD COLUMN rrule TEXT NOT NULL DEFAULT '';
ALTER TABLE events ADD COLUMN until_utc INTEGER NOT NULL DEFAULT 0;
ALTER TABLE events ADD COLUMN series_id TEXT NOT NULL DEFAULT '';
ALTER TABLE events ADD COLUMN original_start_utc INTEGER NOT NULL DEFAULT 0;
ALTER TABLE events ADD COLUMN status TEXT NOT NULL DEFAULT 'confirmed';
ALTER TABLE events ADD COLUMN visibility TEXT NOT NULL DEFAULT 'default';
ALTER TABLE events ADD COLUMN transparent INTEGER NOT NULL DEFAULT 0;
ALTER TABLE events ADD COLUMN event_type TEXT NOT NULL DEFAULT 'default';
ALTER TABLE events ADD COLUMN summary TEXT NOT NULL DEFAULT '';
ALTER TABLE events ADD COLUMN location TEXT NOT NULL DEFAULT '';
ALTER TABLE events ADD COLUMN organizer TEXT NOT NULL DEFAULT '';
ALTER TABLE events ADD COLUMN attendee_count INTEGER NOT NULL DEFAULT 0;
ALTER TABLE events ADD COLUMN ical_uid TEXT NOT NULL DEFAULT '';
ALTER TABLE events ADD COLUMN updated_utc INTEGER NOT NULL DEFAULT 0;
ALTER TABLE events ADD COLUMN version INTEGER NOT NULL DEFAULT 0;
CREATE INDEX events_calendar_start ON events(calendar_id,start_utc);
CREATE INDEX events_calendar_until ON events(calendar_id,until_utc);
CREATE INDEX events_calendar_uid ON events(calendar_id,ical_uid);
CREATE INDEX events_calendar_series ON events(calendar_id,series_id);
CREATE INDEX events_organizer_start ON events(organizer,start_utc);
CREATE INDEX events_updated ON events(updated_utc,id);`},
	{name: "attendees", after: backfillAttendees, sql: `
CREATE TABLE event_attendees(
 calendar_id TEXT NOT NULL,
 event_id TEXT NOT NULL,
 email TEXT NOT NULL,
 response TEXT NOT NULL DEFAULT 'needsAction',
 is_resource INTEGER NOT NULL DEFAULT 0,
 is_organizer INTEGER NOT NULL DEFAULT 0,
 optional INTEGER NOT NULL DEFAULT 0,
 external INTEGER NOT NULL DEFAULT 0,
 comment TEXT NOT NULL DEFAULT '',
 PRIMARY KEY(calendar_id,event_id,email));
CREATE INDEX event_attendees_email ON event_attendees(email,calendar_id,event_id);
CREATE INDEX event_attendees_response ON event_attendees(email,response);`},
	{name: "occurrences", after: writeAllOccurrences, sql: `
CREATE TABLE occurrences(
 calendar_id TEXT NOT NULL,
 event_id TEXT NOT NULL,
 start_utc INTEGER NOT NULL,
 end_utc INTEGER NOT NULL,
 all_day INTEGER NOT NULL DEFAULT 0,
 local_date TEXT NOT NULL DEFAULT '',
 busy INTEGER NOT NULL DEFAULT 1);
CREATE UNIQUE INDEX occurrences_event_start ON occurrences(calendar_id,event_id,start_utc);
CREATE INDEX occurrences_calendar_start ON occurrences(calendar_id,start_utc);
CREATE INDEX occurrences_start ON occurrences(start_utc);
CREATE INDEX occurrences_calendar_end ON occurrences(calendar_id,end_utc);
CREATE TABLE occurrence_responses(
 calendar_id TEXT NOT NULL,
 event_id TEXT NOT NULL,
 original_start_utc INTEGER NOT NULL,
 email TEXT NOT NULL,
 response TEXT NOT NULL,
 comment TEXT NOT NULL DEFAULT '',
 PRIMARY KEY(calendar_id,event_id,original_start_utc,email));`},
	{name: "aggregate tables", after: backfillAggregateTables, sql: `
ALTER TABLE calendars ADD COLUMN kind TEXT NOT NULL DEFAULT 'team';
ALTER TABLE calendars ADD COLUMN owner_email TEXT NOT NULL DEFAULT '';
ALTER TABLE calendars ADD COLUMN summary TEXT NOT NULL DEFAULT '';
ALTER TABLE calendars ADD COLUMN zone TEXT NOT NULL DEFAULT '';
ALTER TABLE calendars ADD COLUMN country TEXT NOT NULL DEFAULT '';
CREATE INDEX calendars_kind ON calendars(kind);
CREATE TABLE calendar_acl(
 calendar_id TEXT NOT NULL,
 scope_type TEXT NOT NULL,
 scope_value TEXT NOT NULL DEFAULT '',
 role TEXT NOT NULL);
CREATE INDEX calendar_acl_scope ON calendar_acl(scope_value,calendar_id);
CREATE INDEX calendar_acl_calendar ON calendar_acl(calendar_id);
CREATE TRIGGER calendars_acl_cleanup AFTER DELETE ON calendars BEGIN DELETE FROM calendar_acl WHERE calendar_id=old.id; END;
ALTER TABLE sessions ADD COLUMN created_utc INTEGER NOT NULL DEFAULT 0;
INSERT OR REPLACE INTO metadata(key,value) VALUES('state_version',lower(hex(randomblob(8))));
CREATE TRIGGER state_users_insert AFTER INSERT ON users BEGIN UPDATE metadata SET value=lower(hex(randomblob(8))) WHERE key='state_version'; END;
CREATE TRIGGER state_users_update AFTER UPDATE ON users BEGIN UPDATE metadata SET value=lower(hex(randomblob(8))) WHERE key='state_version'; END;
CREATE TRIGGER state_users_delete AFTER DELETE ON users BEGIN UPDATE metadata SET value=lower(hex(randomblob(8))) WHERE key='state_version'; END;
CREATE TRIGGER state_calendars_insert AFTER INSERT ON calendars BEGIN UPDATE metadata SET value=lower(hex(randomblob(8))) WHERE key='state_version'; END;
CREATE TRIGGER state_calendars_update AFTER UPDATE ON calendars BEGIN UPDATE metadata SET value=lower(hex(randomblob(8))) WHERE key='state_version'; END;
CREATE TRIGGER state_calendars_delete AFTER DELETE ON calendars BEGIN UPDATE metadata SET value=lower(hex(randomblob(8))) WHERE key='state_version'; END;
CREATE TRIGGER state_preferences_insert AFTER INSERT ON preferences BEGIN UPDATE metadata SET value=lower(hex(randomblob(8))) WHERE key='state_version'; END;
CREATE TRIGGER state_preferences_update AFTER UPDATE ON preferences BEGIN UPDATE metadata SET value=lower(hex(randomblob(8))) WHERE key='state_version'; END;
CREATE TRIGGER state_preferences_delete AFTER DELETE ON preferences BEGIN UPDATE metadata SET value=lower(hex(randomblob(8))) WHERE key='state_version'; END;`},
	{name: "company", sql: `
CREATE TABLE sites(
 id TEXT PRIMARY KEY,
 name TEXT NOT NULL,
 city TEXT NOT NULL DEFAULT '',
 zone TEXT NOT NULL,
 country TEXT NOT NULL DEFAULT '',
 address TEXT NOT NULL DEFAULT '',
 version INTEGER NOT NULL DEFAULT 1);
CREATE TABLE resources(
 id TEXT PRIMARY KEY,
 name TEXT NOT NULL,
 site_id TEXT NOT NULL,
 floor INTEGER NOT NULL DEFAULT 0,
 capacity INTEGER NOT NULL DEFAULT 1,
 features TEXT NOT NULL DEFAULT '',
 policy TEXT NOT NULL DEFAULT 'open',
 departments TEXT NOT NULL DEFAULT '',
 max_minutes INTEGER NOT NULL DEFAULT 0,
 min_notice_minutes INTEGER NOT NULL DEFAULT 0,
 active INTEGER NOT NULL DEFAULT 1,
 version INTEGER NOT NULL DEFAULT 1);
CREATE UNIQUE INDEX resources_site_floor_name ON resources(site_id,floor,name);
CREATE INDEX resources_capacity ON resources(capacity);`},
	{name: "employee columns", sql: `
ALTER TABLE work_employees ADD COLUMN site_id TEXT NOT NULL DEFAULT '';
ALTER TABLE work_employees ADD COLUMN zone TEXT NOT NULL DEFAULT '';
ALTER TABLE work_employees ADD COLUMN title TEXT NOT NULL DEFAULT '';
ALTER TABLE work_employees ADD COLUMN manager_email TEXT NOT NULL DEFAULT '';
ALTER TABLE work_employees ADD COLUMN team TEXT NOT NULL DEFAULT '';
ALTER TABLE work_employees ADD COLUMN has_calendar INTEGER NOT NULL DEFAULT 0;
ALTER TABLE work_employees ADD COLUMN active INTEGER NOT NULL DEFAULT 1;
ALTER TABLE work_employees ADD COLUMN working_hours TEXT NOT NULL DEFAULT '{}';
ALTER TABLE work_employees ADD COLUMN version INTEGER NOT NULL DEFAULT 1;
CREATE INDEX work_employee_site ON work_employees(site_id,name);
CREATE INDEX work_employee_manager ON work_employees(manager_email);
CREATE INDEX work_employee_team ON work_employees(team);`},
	{name: "notification codes", sql: `
ALTER TABLE notifications ADD COLUMN code TEXT NOT NULL DEFAULT '';
ALTER TABLE notifications ADD COLUMN entity TEXT NOT NULL DEFAULT '';
ALTER TABLE notifications ADD COLUMN entity_id TEXT NOT NULL DEFAULT '';
ALTER TABLE notifications ADD COLUMN occurrence_start INTEGER NOT NULL DEFAULT 0;
ALTER TABLE notifications ADD COLUMN data TEXT NOT NULL DEFAULT '{}';
ALTER TABLE notifications ADD COLUMN cause TEXT NOT NULL DEFAULT '';
CREATE INDEX notification_cause ON notifications(cause);`},
	{name: "reminders", sql: `
CREATE UNIQUE INDEX notification_reminder ON notifications(recipient,code,entity_id,occurrence_start) WHERE code='event.reminder';`},
	{name: "organisation", sql: `
CREATE TABLE organisation(
 id INTEGER PRIMARY KEY CHECK(id=1),
 working_hours TEXT NOT NULL DEFAULT '{}',
 speedy INTEGER NOT NULL DEFAULT 0,
 version INTEGER NOT NULL DEFAULT 1);`},
	{name: "hashed sessions", after: hashSessions, sql: `
DELETE FROM google_oauth;
CREATE INDEX sessions_created ON sessions(created_utc);`},
	{name: "range indexes", sql: `
CREATE INDEX occurrences_long ON occurrences(start_utc) WHERE end_utc-start_utc>2764800;
DROP INDEX IF EXISTS occurrences_start;
CREATE INDEX occurrences_window ON occurrences(start_utc,calendar_id,event_id,end_utc,busy,all_day,local_date);
CREATE INDEX event_attendees_waiting ON event_attendees(email,calendar_id,event_id) WHERE is_resource=1 AND response='needsAction';
CREATE INDEX event_attendees_people ON event_attendees(calendar_id,event_id,email) WHERE is_resource=0;
CREATE INDEX work_employee_name ON work_employees(fold(name),email);
CREATE INDEX work_task_project_status ON work_tasks(project,status);`},
	{name: "booking", sql: `
CREATE TABLE booking_pages(
 id TEXT PRIMARY KEY, owner_email TEXT NOT NULL, slug TEXT NOT NULL UNIQUE, title TEXT NOT NULL, description TEXT NOT NULL DEFAULT '',
 location TEXT NOT NULL DEFAULT '', zone TEXT NOT NULL, room_id TEXT NOT NULL DEFAULT '', minutes INTEGER NOT NULL, step_minutes INTEGER NOT NULL,
 buffer_before INTEGER NOT NULL DEFAULT 0, buffer_after INTEGER NOT NULL DEFAULT 0, notice_minutes INTEGER NOT NULL DEFAULT 0,
 days_ahead INTEGER NOT NULL DEFAULT 30, daily_cap INTEGER NOT NULL DEFAULT 0, windows TEXT NOT NULL CHECK(json_valid(windows)),
 active INTEGER NOT NULL DEFAULT 1, created_utc INTEGER NOT NULL, version INTEGER NOT NULL DEFAULT 1);
CREATE INDEX booking_pages_owner ON booking_pages(owner_email);
CREATE TABLE bookings(
 id TEXT PRIMARY KEY, page_id TEXT NOT NULL REFERENCES booking_pages(id), calendar_id TEXT NOT NULL, event_id TEXT NOT NULL,
 guest_name TEXT NOT NULL, guest_email TEXT NOT NULL, guest_note TEXT NOT NULL DEFAULT '', guest_zone TEXT NOT NULL DEFAULT '',
 token_hash TEXT NOT NULL UNIQUE, created_utc INTEGER NOT NULL);
CREATE INDEX bookings_page ON bookings(page_id,created_utc);
CREATE INDEX bookings_event ON bookings(calendar_id,event_id);
CREATE TABLE booking_replay(
 slug TEXT NOT NULL, key TEXT NOT NULL, booking_id TEXT NOT NULL, body_hash TEXT NOT NULL, at INTEGER NOT NULL, PRIMARY KEY(slug,key));`},
	{name: "check-in", sql: `
ALTER TABLE occurrences ADD COLUMN checked_in_utc INTEGER NOT NULL DEFAULT 0;
ALTER TABLE occurrences ADD COLUMN released INTEGER NOT NULL DEFAULT 0;
CREATE INDEX occurrences_released ON occurrences(start_utc,calendar_id,event_id) WHERE released=1;`},
	{name: "delegates", sql: `
CREATE TABLE delegates(
 owner_email TEXT NOT NULL, delegate_email TEXT NOT NULL, prior_role TEXT NOT NULL DEFAULT '', created_utc INTEGER NOT NULL,
 PRIMARY KEY(owner_email,delegate_email));
CREATE INDEX delegates_acts ON delegates(delegate_email);`},
	{name: "feeds", sql: `
CREATE TABLE calendar_feeds(
 id TEXT PRIMARY KEY, calendar_id TEXT NOT NULL, owner_email TEXT NOT NULL, name TEXT NOT NULL, detail TEXT NOT NULL,
 token_hash TEXT NOT NULL UNIQUE, created_utc INTEGER NOT NULL, read_utc INTEGER NOT NULL DEFAULT 0);
CREATE INDEX calendar_feeds_calendar ON calendar_feeds(calendar_id,owner_email);
CREATE TRIGGER calendar_feeds_gone AFTER DELETE ON calendars BEGIN DELETE FROM calendar_feeds WHERE calendar_id=OLD.id; END;`},
	// Accounts that registered before the directory was told of their calendar and clock.
	{name: "calendars of accounts", sql: `
UPDATE work_employees SET has_calendar=1,
 zone=CASE zone WHEN '' THEN COALESCE((SELECT json_extract(u.record,'$.timeZone') FROM users u WHERE u.email=work_employees.email),'') ELSE zone END
WHERE email IN (SELECT email FROM users) AND (has_calendar=0 OR zone='');`},
}

// schemaVersion is the number of the last migration (health reports it).
var schemaVersion = 1 + len(migrations)

// migrate runs after the legacy CREATE functions. Opening an already migrated database
// changes nothing.
func (s *store) migrate() error {
	if _, err := s.db.Exec(`CREATE TABLE IF NOT EXISTS schema_migrations(version INTEGER PRIMARY KEY, name TEXT NOT NULL, applied_at TEXT NOT NULL)`); err != nil {
		return err
	}
	stamp := func() string { return time.Now().UTC().Format(time.RFC3339) }
	if _, err := s.db.Exec("INSERT OR IGNORE INTO schema_migrations(version,name,applied_at) VALUES(1,'legacy tables',?)", stamp()); err != nil {
		return err
	}
	for i, m := range migrations {
		version := i + 2
		var done int
		if err := s.db.QueryRow("SELECT COUNT(*) FROM schema_migrations WHERE version=?", version).Scan(&done); err != nil {
			return err
		}
		if done > 0 {
			continue
		}
		tx, err := s.db.Begin()
		if err != nil {
			return err
		}
		if _, err = tx.Exec(m.sql); err == nil && m.after != nil {
			err = m.after(tx)
		}
		if err == nil {
			_, err = tx.Exec("INSERT INTO schema_migrations(version,name,applied_at) VALUES(?,?,?)", version, m.name, stamp())
		}
		if err != nil {
			tx.Rollback()
			return fmt.Errorf("migration %d (%s): %w", version, m.name, err)
		}
		if err = tx.Commit(); err != nil {
			return err
		}
	}
	// Idempotency answers live 24 hours (COMMON 1.8).
	_, err := s.db.Exec("DELETE FROM api_idempotency WHERE at < ?", time.Now().Add(-24*time.Hour).UnixMilli())
	return err
}
