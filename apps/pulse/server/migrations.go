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
	// escalation_level counts the steps taken, not the position: step k pages level ((k-1) mod n)+1 of
	// the policy's n levels, and a policy with "repeat" r stops after n*(r+1) steps.
	{Version: 8, Name: "incidents", SQL: `
CREATE TABLE incidents(id INTEGER PRIMARY KEY, number INTEGER NOT NULL UNIQUE, title TEXT NOT NULL,
  severity TEXT NOT NULL CHECK(severity IN('sev1','sev2','sev3','sev4')),
  status TEXT NOT NULL CHECK(status IN('triggered','acknowledged','mitigated','resolved')),
  service_id INTEGER NOT NULL REFERENCES services(id), policy_id INTEGER REFERENCES escalation_policies(id),
  commander_id INTEGER REFERENCES users(id), comms_id INTEGER REFERENCES users(id),
  summary_md TEXT NOT NULL DEFAULT '', source TEXT NOT NULL CHECK(source IN('alert','manual')),
  customer_impact INTEGER NOT NULL DEFAULT 0, opened_at TEXT NOT NULL, acked_at TEXT, acked_by INTEGER REFERENCES users(id),
  mitigated_at TEXT, resolved_at TEXT, escalation_level INTEGER NOT NULL DEFAULT 0, next_escalation_at TEXT,
  episode_id INTEGER REFERENCES fault_episodes(id), merged_into_id INTEGER REFERENCES incidents(id),
  version INTEGER NOT NULL DEFAULT 1);
CREATE INDEX incidents_status ON incidents(status, opened_at);
CREATE INDEX incidents_opened ON incidents(opened_at, id);
CREATE INDEX incidents_service ON incidents(service_id, opened_at);
CREATE INDEX incidents_severity ON incidents(severity);
CREATE TABLE incident_services(incident_id INTEGER NOT NULL REFERENCES incidents(id) ON DELETE CASCADE,
  service_id INTEGER NOT NULL REFERENCES services(id), PRIMARY KEY(incident_id, service_id));
CREATE INDEX incident_services_service ON incident_services(service_id);
CREATE TABLE incident_alerts(incident_id INTEGER NOT NULL REFERENCES incidents(id) ON DELETE CASCADE,
  alert_event_id INTEGER NOT NULL REFERENCES alert_events(id), PRIMARY KEY(incident_id, alert_event_id));
CREATE TABLE incident_events(id INTEGER PRIMARY KEY, incident_id INTEGER NOT NULL REFERENCES incidents(id) ON DELETE CASCADE,
  at TEXT NOT NULL, kind TEXT NOT NULL CHECK(kind IN('opened','alert','recovered','page','ack','escalate','severity','status','note','update','assign','deploy','rollback','merge','reopen')),
  actor_id INTEGER REFERENCES users(id), body_md TEXT NOT NULL DEFAULT '', data_json TEXT NOT NULL DEFAULT '{}' CHECK(json_valid(data_json)),
  is_public INTEGER NOT NULL DEFAULT 0);
CREATE INDEX incident_events_incident ON incident_events(incident_id, at, id);
CREATE TABLE pages(id INTEGER PRIMARY KEY, incident_id INTEGER NOT NULL REFERENCES incidents(id) ON DELETE CASCADE,
  user_id INTEGER NOT NULL REFERENCES users(id), level INTEGER NOT NULL, channel TEXT NOT NULL CHECK(channel IN('push','sms','phone')),
  sent_at TEXT NOT NULL, acked_at TEXT, result TEXT NOT NULL DEFAULT 'sent');
CREATE INDEX pages_user ON pages(user_id, acked_at);
CREATE INDEX pages_incident ON pages(incident_id);`},
	// The public status page (plan 3.1, 5.6): components fed by posts, a post by updates. Everything
	// in status_updates.body_md is public text; the internal timeline stays in incident_events.
	{Version: 9, Name: "statuspage", SQL: `
CREATE TABLE status_page(id INTEGER PRIMARY KEY CHECK(id = 1), title TEXT NOT NULL, intro_md TEXT NOT NULL DEFAULT '',
  version INTEGER NOT NULL DEFAULT 1);
CREATE TABLE status_components(id INTEGER PRIMARY KEY, position INTEGER NOT NULL, group_name TEXT NOT NULL,
  name TEXT NOT NULL UNIQUE, description TEXT NOT NULL DEFAULT '', version INTEGER NOT NULL DEFAULT 1);
CREATE TABLE status_component_services(component_id INTEGER NOT NULL REFERENCES status_components(id) ON DELETE CASCADE,
  service_id INTEGER NOT NULL REFERENCES services(id), PRIMARY KEY(component_id, service_id));
CREATE INDEX status_component_services_service ON status_component_services(service_id);
CREATE TABLE status_posts(id INTEGER PRIMARY KEY, incident_id INTEGER REFERENCES incidents(id),
  kind TEXT NOT NULL CHECK(kind IN('incident','maintenance')), title TEXT NOT NULL,
  state TEXT NOT NULL CHECK(state IN('investigating','identified','monitoring','resolved','scheduled','in_progress','completed')),
  impact TEXT NOT NULL CHECK(impact IN('none','degraded','partial','major')),
  starts_at TEXT NOT NULL, ends_at TEXT, created_by INTEGER NOT NULL REFERENCES users(id), version INTEGER NOT NULL DEFAULT 1);
CREATE INDEX status_posts_incident ON status_posts(incident_id);
CREATE INDEX status_posts_state ON status_posts(state, starts_at);
CREATE INDEX status_posts_starts ON status_posts(starts_at);
CREATE TABLE status_post_components(post_id INTEGER NOT NULL REFERENCES status_posts(id) ON DELETE CASCADE,
  component_id INTEGER NOT NULL REFERENCES status_components(id) ON DELETE CASCADE, PRIMARY KEY(post_id, component_id));
CREATE INDEX status_post_components_component ON status_post_components(component_id);
CREATE TABLE status_updates(id INTEGER PRIMARY KEY, post_id INTEGER NOT NULL REFERENCES status_posts(id) ON DELETE CASCADE,
  at TEXT NOT NULL, state TEXT NOT NULL, body_md TEXT NOT NULL, author_id INTEGER NOT NULL REFERENCES users(id));
CREATE INDEX status_updates_post ON status_updates(post_id, at, id);`},
	{Version: 10, Name: "slos", SQL: `
CREATE TABLE slos(id INTEGER PRIMARY KEY, name TEXT NOT NULL, service_id INTEGER NOT NULL REFERENCES services(id),
  sli TEXT NOT NULL CHECK(sli IN('availability','latency')), latency_ms INTEGER,
  target_ppm INTEGER NOT NULL CHECK(target_ppm BETWEEN 900000 AND 999990),
  window_days INTEGER NOT NULL CHECK(window_days IN(7,28,30)), version INTEGER NOT NULL DEFAULT 1);
CREATE INDEX slos_service ON slos(service_id);`},
	{Version: 11, Name: "postmortems", SQL: `
CREATE TABLE postmortems(id INTEGER PRIMARY KEY, incident_id INTEGER NOT NULL UNIQUE REFERENCES incidents(id),
  status TEXT NOT NULL CHECK(status IN('draft','in_review','published')), body_md TEXT NOT NULL,
  root_cause TEXT NOT NULL CHECK(root_cause IN('deploy','capacity','dependency','config','external','unknown')),
  author_id INTEGER NOT NULL REFERENCES users(id), published_at TEXT, version INTEGER NOT NULL DEFAULT 1);
CREATE INDEX postmortems_status ON postmortems(status);
CREATE TABLE postmortem_reviews(postmortem_id INTEGER NOT NULL REFERENCES postmortems(id) ON DELETE CASCADE,
  user_id INTEGER NOT NULL REFERENCES users(id), decision TEXT NOT NULL CHECK(decision IN('pending','approved','rejected')),
  comment TEXT NOT NULL DEFAULT '', at TEXT NOT NULL, PRIMARY KEY(postmortem_id, user_id));
CREATE INDEX postmortem_reviews_user ON postmortem_reviews(user_id, decision);
CREATE TABLE postmortem_comments(id INTEGER PRIMARY KEY, postmortem_id INTEGER NOT NULL REFERENCES postmortems(id) ON DELETE CASCADE,
  parent_id INTEGER REFERENCES postmortem_comments(id), author_id INTEGER NOT NULL REFERENCES users(id),
  body_md TEXT NOT NULL, at TEXT NOT NULL, resolved INTEGER NOT NULL DEFAULT 0);
CREATE INDEX postmortem_comments_postmortem ON postmortem_comments(postmortem_id, at, id);
CREATE TABLE action_items(id INTEGER PRIMARY KEY, postmortem_id INTEGER NOT NULL REFERENCES postmortems(id),
  incident_id INTEGER NOT NULL REFERENCES incidents(id), title TEXT NOT NULL, owner_id INTEGER NOT NULL REFERENCES users(id),
  due TEXT NOT NULL, priority TEXT NOT NULL CHECK(priority IN('high','medium','low')),
  status TEXT NOT NULL CHECK(status IN('open','done','wontfix')), reason TEXT, done_at TEXT, version INTEGER NOT NULL DEFAULT 1);
CREATE INDEX action_items_status ON action_items(status, due);
CREATE INDEX action_items_due ON action_items(due, id);
CREATE INDEX action_items_owner ON action_items(owner_id);
CREATE INDEX action_items_postmortem ON action_items(postmortem_id);`},
	{Version: 12, Name: "dashboards", SQL: `
CREATE TABLE dashboards(id INTEGER PRIMARY KEY, title TEXT NOT NULL, description TEXT NOT NULL DEFAULT '',
  team_id INTEGER NOT NULL REFERENCES teams(id), owner_id INTEGER NOT NULL REFERENCES users(id), version INTEGER NOT NULL DEFAULT 1);
CREATE INDEX dashboards_team ON dashboards(team_id);
CREATE TABLE dashboard_stars(user_id INTEGER NOT NULL REFERENCES users(id),
  dashboard_id INTEGER NOT NULL REFERENCES dashboards(id) ON DELETE CASCADE, PRIMARY KEY(user_id, dashboard_id));
CREATE INDEX dashboard_stars_dashboard ON dashboard_stars(dashboard_id);
CREATE TABLE panels(id INTEGER PRIMARY KEY, dashboard_id INTEGER NOT NULL REFERENCES dashboards(id) ON DELETE CASCADE,
  position INTEGER NOT NULL, title TEXT NOT NULL,
  kind TEXT NOT NULL CHECK(kind IN('line','area','bar','stat','gauge','heatmap','top')),
  metric TEXT NOT NULL, agg TEXT NOT NULL CHECK(agg IN('sum','avg','max','min')), scope_json TEXT NOT NULL DEFAULT 'null',
  group_by TEXT NOT NULL CHECK(group_by IN('service','team','tier','kind','none')), span INTEGER NOT NULL CHECK(span BETWEEN 1 AND 3));
CREATE INDEX panels_dashboard ON panels(dashboard_id, position);`},
	{Version: 13, Name: "errors", SQL: `
CREATE TABLE error_templates(id INTEGER PRIMARY KEY, line_template INTEGER NOT NULL, language TEXT NOT NULL,
  title TEXT NOT NULL, culprit TEXT NOT NULL, frames_json TEXT NOT NULL, UNIQUE(line_template, language));
CREATE TABLE error_groups(id INTEGER PRIMARY KEY, fingerprint INTEGER NOT NULL UNIQUE, service_id INTEGER NOT NULL REFERENCES services(id),
  template_id INTEGER NOT NULL REFERENCES error_templates(id), title TEXT NOT NULL, culprit TEXT NOT NULL,
  level TEXT NOT NULL CHECK(level IN('error','fatal')), first_seen INTEGER NOT NULL, first_seen_deploy_id INTEGER REFERENCES deploys(id),
  status TEXT NOT NULL CHECK(status IN('unresolved','resolved','ignored')), assignee_id INTEGER REFERENCES users(id),
  resolved_at TEXT, resolved_next INTEGER NOT NULL DEFAULT 0, resolved_deploy_id INTEGER REFERENCES deploys(id), version INTEGER NOT NULL DEFAULT 1);
CREATE INDEX error_groups_status ON error_groups(status);
CREATE INDEX error_groups_service ON error_groups(service_id);
CREATE INDEX error_groups_assignee ON error_groups(assignee_id);
CREATE TABLE error_group_counters(group_id INTEGER PRIMARY KEY REFERENCES error_groups(id) ON DELETE CASCADE, events INTEGER NOT NULL,
  last_seen INTEGER NOT NULL, regressed INTEGER NOT NULL DEFAULT 0, regressed_at INTEGER, regressed_deploy_id INTEGER REFERENCES deploys(id));
CREATE INDEX error_group_counters_last ON error_group_counters(last_seen);
DROP INDEX logs_fingerprint;
CREATE INDEX logs_fingerprint ON logs(fingerprint, ts) WHERE fingerprint IS NOT NULL;`},
	// What the alerts of the service already were when a scenario was run: the newest alert event, and the
	// rules (a JSON list of ids) that were pending. The simulator's chain is about what came after.
	{Version: 14, Name: "episode-before", SQL: `
ALTER TABLE fault_episodes ADD COLUMN event_before INTEGER NOT NULL DEFAULT 0;
ALTER TABLE fault_episodes ADD COLUMN pending_before TEXT NOT NULL DEFAULT '[]' CHECK(json_valid(pending_before));`},
	{Version: 15, Name: "preferences, saved views and notifications kept by klar-go", SQL: personalSQL},
}

// personalSQL moves what each person keeps into the tables of klar-go. Only JSON that no client could
// read is left behind, also one view of a list: the old client skipped it, and the new one refuses the whole
// list for it. The rows of saved_views without a user were the seed's shared views, which are
// constants of the client now. A notice from before this keeps its finished sentence, as the params
// title and body; no new kind uses those names, so the client can tell. The notices are written again in
// the order they came, since the id is the order of klar-go's inbox and a part of the seed that was
// added later gave an old notice a high id. Nothing refers to a notice by its id.
const personalSQL = `
INSERT INTO klar_preferences(user_id,json) SELECT user_id,json FROM preferences
  WHERE CASE WHEN json_valid(json) THEN json_type(json)='object' AND json<>'{}' ELSE 0 END;
DROP TABLE preferences;
INSERT INTO klar_saved_views(user_id,list,views) SELECT user_id,list,(
    SELECT json_group_array(json(value)) FROM (SELECT value FROM json_each(saved_views.json)
      WHERE CASE WHEN type='object' THEN json_type(value,'$.rule')='object' AND json_type(value,'$.name')='text'
        AND trim(json_extract(value,'$.name'),char(9,10,13,32))<>'' AND NOT (ifnull(json_type(value,'$.v'),'')='integer' AND json_extract(value,'$.v')>1) ELSE 0 END ORDER BY key))
  FROM saved_views
  WHERE user_id IS NOT NULL AND CASE WHEN json_valid(json) THEN json_type(json)='array' ELSE 0 END;
DROP TABLE saved_views;
INSERT INTO klar_notifications(user_id,at,kind,params,entity,entity_id,read_at,dismissed_at)
  SELECT user_id,at,kind,json_object('title',title,'body',body),entity,CAST(entity_id AS INTEGER),read_at,dismissed_at
  FROM notifications ORDER BY at,id;
DROP TABLE notifications;
`
