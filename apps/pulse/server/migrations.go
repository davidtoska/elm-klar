package main

import klar "github.com/davidtoska/elm-klar/klar-go"

// migrations only grows at the end. Never edit one that is committed: a change to a table is a
// new migration. Each slice adds its own (catalogue, telemetry, logs, alerting, ...).
var migrations = []klar.Migration{
	{Version: 1, Name: "foundation", SQL: `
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
	{Version: 2, Name: "catalogue", SQL: `
CREATE TABLE services(id INTEGER PRIMARY KEY, key TEXT NOT NULL UNIQUE, name TEXT NOT NULL,
  kind TEXT NOT NULL CHECK(kind IN('service','datastore','queue','external')),
  tier INTEGER NOT NULL CHECK(tier BETWEEN 1 AND 3), team_id INTEGER NOT NULL REFERENCES teams(id),
  description TEXT NOT NULL DEFAULT '', runbook_url TEXT NOT NULL DEFAULT '', repo TEXT NOT NULL DEFAULT '',
  language TEXT NOT NULL DEFAULT '', policy_id INTEGER, version INTEGER NOT NULL DEFAULT 1, archived_at TEXT);
CREATE INDEX services_team ON services(team_id);
CREATE INDEX services_name ON services(name);
CREATE TABLE service_tags(service_id INTEGER NOT NULL REFERENCES services(id), tag TEXT NOT NULL,
  PRIMARY KEY(service_id, tag));
CREATE INDEX service_tags_tag ON service_tags(tag);
CREATE TABLE service_status(service_id INTEGER PRIMARY KEY REFERENCES services(id),
  status TEXT NOT NULL CHECK(status IN('operational','degraded','outage','maintenance')), since TEXT NOT NULL);
CREATE INDEX service_status_status ON service_status(status);
CREATE TABLE service_dependencies(service_id INTEGER NOT NULL REFERENCES services(id),
  depends_on_id INTEGER NOT NULL REFERENCES services(id), mode TEXT NOT NULL CHECK(mode IN('sync','async')),
  critical INTEGER NOT NULL DEFAULT 0, PRIMARY KEY(service_id, depends_on_id), CHECK(service_id <> depends_on_id));
CREATE INDEX service_dependencies_on ON service_dependencies(depends_on_id);
CREATE TABLE hosts(id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE, service_id INTEGER NOT NULL REFERENCES services(id),
  region TEXT NOT NULL, zone TEXT NOT NULL);
CREATE INDEX hosts_service ON hosts(service_id);
CREATE TABLE deploys(id INTEGER PRIMARY KEY, service_id INTEGER NOT NULL REFERENCES services(id), version_tag TEXT NOT NULL,
  commit_sha TEXT NOT NULL, author_id INTEGER NOT NULL REFERENCES users(id), at TEXT NOT NULL,
  status TEXT NOT NULL CHECK(status IN('succeeded','rolled_back')), note TEXT NOT NULL DEFAULT '',
  rolled_back_at TEXT, rolled_back_by INTEGER REFERENCES users(id));
CREATE INDEX deploys_service_at ON deploys(service_id, at);
CREATE INDEX deploys_at ON deploys(at, id);`},
	{Version: 3, Name: "telemetry", SQL: `
CREATE TABLE metric_series(id INTEGER PRIMARY KEY, service_id INTEGER NOT NULL REFERENCES services(id),
  metric TEXT NOT NULL, unit TEXT NOT NULL, UNIQUE(service_id, metric));
CREATE TABLE metric_points(series_id INTEGER NOT NULL, tier INTEGER NOT NULL CHECK(tier IN(60,3600)), ts INTEGER NOT NULL,
  value REAL NOT NULL, peak REAL NOT NULL, PRIMARY KEY(series_id, tier, ts)) WITHOUT ROWID;
CREATE TABLE fault_episodes(id INTEGER PRIMARY KEY, service_id INTEGER NOT NULL REFERENCES services(id),
  kind TEXT NOT NULL CHECK(kind IN('latency','errors','outage','saturation')),
  cause TEXT NOT NULL CHECK(cause IN('deploy','capacity','dependency','external','injected')),
  magnitude REAL NOT NULL, started_at TEXT NOT NULL, planned_end TEXT NOT NULL, ended_at TEXT,
  deploy_id INTEGER REFERENCES deploys(id), injected_by INTEGER REFERENCES users(id), scenario TEXT);
CREATE INDEX fault_episodes_started ON fault_episodes(started_at);
CREATE INDEX fault_episodes_ended ON fault_episodes(ended_at);
CREATE INDEX fault_episodes_service ON fault_episodes(service_id, started_at);`},
	{Version: 4, Name: "logs", SQL: `
CREATE TABLE logs(id INTEGER PRIMARY KEY, ts INTEGER NOT NULL, service_id INTEGER NOT NULL, host_id INTEGER NOT NULL,
  level INTEGER NOT NULL CHECK(level BETWEEN 1 AND 5), template_id INTEGER NOT NULL, message TEXT NOT NULL,
  trace_id INTEGER, status INTEGER, duration_ms INTEGER, fingerprint INTEGER);
CREATE INDEX logs_ts ON logs(ts);
CREATE INDEX logs_service ON logs(service_id);
CREATE INDEX logs_level ON logs(level) WHERE level >= 3;
CREATE INDEX logs_trace ON logs(trace_id) WHERE trace_id IS NOT NULL;
CREATE INDEX logs_fingerprint ON logs(fingerprint) WHERE fingerprint IS NOT NULL;
CREATE TABLE log_rollup(bucket INTEGER NOT NULL, service_id INTEGER NOT NULL, level INTEGER NOT NULL, n INTEGER NOT NULL,
  PRIMARY KEY(bucket, service_id, level)) WITHOUT ROWID;`},
	{Version: 5, Name: "alerting", SQL: `
CREATE TABLE alert_rules(id INTEGER PRIMARY KEY, name TEXT NOT NULL, description TEXT NOT NULL DEFAULT '',
  team_id INTEGER NOT NULL REFERENCES teams(id), level TEXT NOT NULL CHECK(level IN('critical','warning','info')),
  scope_json TEXT NOT NULL CHECK(json_valid(scope_json)), condition_json TEXT NOT NULL CHECK(json_valid(condition_json)),
  agg TEXT NOT NULL CHECK(agg IN('avg','max','min','last')), window_minutes INTEGER NOT NULL CHECK(window_minutes IN(1,5,15,60)),
  for_minutes INTEGER NOT NULL CHECK(for_minutes BETWEEN 0 AND 60), recover_minutes INTEGER NOT NULL DEFAULT 5 CHECK(recover_minutes BETWEEN 0 AND 30),
  no_data TEXT NOT NULL DEFAULT 'ok' CHECK(no_data IN('ok','alert')), action TEXT NOT NULL CHECK(action IN('none','notify','page')),
  incident_severity TEXT CHECK(incident_severity IN('sev1','sev2','sev3','sev4')), runbook_md TEXT NOT NULL DEFAULT '',
  enabled INTEGER NOT NULL DEFAULT 1, version INTEGER NOT NULL DEFAULT 1, created_by INTEGER NOT NULL REFERENCES users(id),
  created_at TEXT NOT NULL, updated_at TEXT NOT NULL);
CREATE INDEX alert_rules_team ON alert_rules(team_id);
CREATE INDEX alert_rules_enabled ON alert_rules(enabled);
CREATE INDEX alert_rules_name ON alert_rules(name);
CREATE TABLE alert_states(rule_id INTEGER NOT NULL REFERENCES alert_rules(id), service_id INTEGER NOT NULL REFERENCES services(id),
  state TEXT NOT NULL CHECK(state IN('ok','pending','firing','silenced')), since TEXT NOT NULL, clear_since TEXT,
  values_json TEXT NOT NULL DEFAULT '{}', PRIMARY KEY(rule_id, service_id)) WITHOUT ROWID;
CREATE INDEX alert_states_state ON alert_states(state);
CREATE TABLE alert_events(id INTEGER PRIMARY KEY, rule_id INTEGER NOT NULL REFERENCES alert_rules(id),
  service_id INTEGER NOT NULL REFERENCES services(id), from_state TEXT NOT NULL, to_state TEXT NOT NULL, at TEXT NOT NULL,
  values_json TEXT NOT NULL DEFAULT '{}', incident_id INTEGER, acked_by INTEGER REFERENCES users(id), acked_at TEXT);
CREATE INDEX alert_events_at ON alert_events(at, id);
CREATE INDEX alert_events_rule ON alert_events(rule_id, at);
CREATE INDEX alert_events_service ON alert_events(service_id, at);
CREATE INDEX alert_events_ack ON alert_events(to_state, acked_at);
CREATE TABLE silences(id INTEGER PRIMARY KEY, name TEXT NOT NULL, scope_json TEXT NOT NULL CHECK(json_valid(scope_json)),
  rule_id INTEGER REFERENCES alert_rules(id), starts_at TEXT NOT NULL, ends_at TEXT NOT NULL, reason TEXT NOT NULL DEFAULT '',
  on_status_page INTEGER NOT NULL DEFAULT 0, status_post_id INTEGER, created_by INTEGER NOT NULL REFERENCES users(id),
  version INTEGER NOT NULL DEFAULT 1);
CREATE INDEX silences_ends ON silences(ends_at);`},
	// Sessions, idempotency keys and the audit trail are kept by klar-go from here on. Every row
	// moves over: nobody is signed out, a retried change still replays, no audit row is lost.
	{Version: 6, Name: "klar_tables", SQL: `
INSERT INTO klar_sessions(token_hash,user_id,created_at,expires_at)
  SELECT token_hash,user_id,created_at,expires_at FROM sessions;
INSERT INTO klar_idempotency(user_id,key,method,path,body_hash,status,body,at)
  SELECT user_id,key,method,path,body_hash,status,body,at FROM idempotency;
INSERT INTO klar_audit(id,at,user_id,user_name,action,entity,entity_id,summary,detail,idempotency_key)
  SELECT id,at,user_id,user_name,action,entity,CASE WHEN entity_id='' THEN 0 ELSE entity_id END,summary,detail,idempotency_key FROM audit_log;
DROP TABLE audit_log;
DROP TABLE idempotency;
DROP TABLE sessions;
`},
	{Version: 7, Name: "oncall", SQL: `
CREATE TABLE schedules(id INTEGER PRIMARY KEY, name TEXT NOT NULL, team_id INTEGER NOT NULL REFERENCES teams(id),
  time_zone TEXT NOT NULL, description TEXT NOT NULL DEFAULT '', version INTEGER NOT NULL DEFAULT 1);
CREATE INDEX schedules_team ON schedules(team_id);
CREATE TABLE schedule_layers(id INTEGER PRIMARY KEY, schedule_id INTEGER NOT NULL REFERENCES schedules(id) ON DELETE CASCADE,
  position INTEGER NOT NULL, name TEXT NOT NULL, rrule TEXT NOT NULL, period_days INTEGER NOT NULL CHECK(period_days >= 1),
  handoff_minute INTEGER NOT NULL CHECK(handoff_minute BETWEEN 0 AND 1439), starts_on TEXT NOT NULL, ends_on TEXT,
  restrict_from INTEGER, restrict_to INTEGER, UNIQUE(schedule_id, position));
CREATE TABLE layer_members(layer_id INTEGER NOT NULL REFERENCES schedule_layers(id) ON DELETE CASCADE, position INTEGER NOT NULL,
  user_id INTEGER NOT NULL REFERENCES users(id), PRIMARY KEY(layer_id, position));
CREATE INDEX layer_members_user ON layer_members(user_id);
CREATE TABLE overrides(id INTEGER PRIMARY KEY, schedule_id INTEGER NOT NULL REFERENCES schedules(id) ON DELETE CASCADE,
  user_id INTEGER NOT NULL REFERENCES users(id), starts_at TEXT NOT NULL, ends_at TEXT NOT NULL, reason TEXT NOT NULL DEFAULT '',
  created_by INTEGER NOT NULL REFERENCES users(id), version INTEGER NOT NULL DEFAULT 1);
CREATE INDEX overrides_schedule ON overrides(schedule_id, starts_at);
CREATE INDEX overrides_user ON overrides(user_id);
CREATE TABLE escalation_policies(id INTEGER PRIMARY KEY, name TEXT NOT NULL, team_id INTEGER NOT NULL REFERENCES teams(id),
  "repeat" INTEGER NOT NULL DEFAULT 0 CHECK("repeat" BETWEEN 0 AND 5), version INTEGER NOT NULL DEFAULT 1);
CREATE INDEX escalation_policies_team ON escalation_policies(team_id);
CREATE TABLE escalation_levels(policy_id INTEGER NOT NULL REFERENCES escalation_policies(id) ON DELETE CASCADE,
  position INTEGER NOT NULL, delay_minutes INTEGER NOT NULL CHECK(delay_minutes BETWEEN 1 AND 120),
  target_kind TEXT NOT NULL CHECK(target_kind IN('schedule','user')),
  schedule_id INTEGER REFERENCES schedules(id), user_id INTEGER REFERENCES users(id), PRIMARY KEY(policy_id, position));`},
}
