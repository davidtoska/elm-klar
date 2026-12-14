package main

// migrations are applied in order and recorded in schema_migrations. Never edit an applied one;
// append a new migration instead.
var migrations = []string{
	// 1: identity
	`CREATE TABLE users(id INTEGER PRIMARY KEY, email TEXT NOT NULL UNIQUE, name TEXT NOT NULL, role TEXT NOT NULL CHECK(role IN('viewer','responder','admin')), team TEXT NOT NULL DEFAULT '', salt TEXT NOT NULL DEFAULT '', password_hash TEXT NOT NULL DEFAULT '', active INTEGER NOT NULL DEFAULT 1);
CREATE TABLE sessions(token_hash TEXT PRIMARY KEY, user INTEGER NOT NULL REFERENCES users(id), created_at TEXT NOT NULL, expires_at TEXT NOT NULL);
CREATE TABLE preferences(user INTEGER PRIMARY KEY REFERENCES users(id), locale TEXT NOT NULL DEFAULT 'en', theme TEXT NOT NULL DEFAULT 'light', density TEXT NOT NULL DEFAULT 'comfortable');`,
	// 2: services, metrics
	`CREATE TABLE services(id INTEGER PRIMARY KEY, key TEXT NOT NULL UNIQUE, name TEXT NOT NULL, tier INTEGER NOT NULL CHECK(tier BETWEEN 1 AND 3), team TEXT NOT NULL DEFAULT '', description TEXT NOT NULL DEFAULT '', active INTEGER NOT NULL DEFAULT 1);
CREATE TABLE metric_series(id INTEGER PRIMARY KEY, service INTEGER NOT NULL REFERENCES services(id), name TEXT NOT NULL, unit TEXT NOT NULL, UNIQUE(service,name));
CREATE TABLE metric_samples(series INTEGER NOT NULL REFERENCES metric_series(id), ts INTEGER NOT NULL, value REAL NOT NULL, PRIMARY KEY(series,ts)) WITHOUT ROWID;`,
	// 3: logs (ids grow with ts, so id order is time order)
	`CREATE TABLE log_lines(id INTEGER PRIMARY KEY, ts INTEGER NOT NULL, service INTEGER NOT NULL, level TEXT NOT NULL, host TEXT NOT NULL, message TEXT NOT NULL, trace_id TEXT NOT NULL DEFAULT '', status INTEGER NOT NULL DEFAULT 0, duration_ms INTEGER NOT NULL DEFAULT 0);
CREATE INDEX log_lines_ts ON log_lines(ts);
CREATE INDEX log_lines_service ON log_lines(service,ts);
CREATE INDEX log_lines_level ON log_lines(level,ts);`,
	// 4: alert rules
	`CREATE TABLE alert_rules(id INTEGER PRIMARY KEY, name TEXT NOT NULL, description TEXT NOT NULL DEFAULT '', severity TEXT NOT NULL CHECK(severity IN('info','warning','critical')), rule TEXT NOT NULL CHECK(json_valid(rule)), window_minutes INTEGER NOT NULL DEFAULT 5, enabled INTEGER NOT NULL DEFAULT 1, notify TEXT NOT NULL DEFAULT 'oncall', version INTEGER NOT NULL DEFAULT 1, created_by INTEGER REFERENCES users(id), created_at TEXT NOT NULL, updated_at TEXT NOT NULL);
CREATE UNIQUE INDEX alert_rules_name ON alert_rules(name);`,
	// 5: incidents and their timeline
	`CREATE TABLE incidents(id INTEGER PRIMARY KEY, title TEXT NOT NULL, summary TEXT NOT NULL DEFAULT '', severity TEXT NOT NULL CHECK(severity IN('sev1','sev2','sev3','sev4')), status TEXT NOT NULL CHECK(status IN('investigating','identified','monitoring','resolved')), service INTEGER REFERENCES services(id), commander INTEGER REFERENCES users(id), alert_rule INTEGER REFERENCES alert_rules(id), version INTEGER NOT NULL DEFAULT 1, started_at TEXT NOT NULL, resolved_at TEXT NOT NULL DEFAULT '', created_by INTEGER REFERENCES users(id), updated_at TEXT NOT NULL);
CREATE INDEX incidents_status ON incidents(status,started_at);
CREATE INDEX incidents_service ON incidents(service);
CREATE TABLE incident_events(id INTEGER PRIMARY KEY, incident INTEGER NOT NULL REFERENCES incidents(id) ON DELETE CASCADE, at TEXT NOT NULL, actor INTEGER REFERENCES users(id), kind TEXT NOT NULL CHECK(kind IN('opened','note','status','severity','assign','alert','update','resolved')), body TEXT NOT NULL DEFAULT '', old_value TEXT NOT NULL DEFAULT '', new_value TEXT NOT NULL DEFAULT '');
CREATE INDEX incident_events_incident ON incident_events(incident,id);`,
	// 6: on-call
	`CREATE TABLE oncall_shifts(id INTEGER PRIMARY KEY, user INTEGER NOT NULL REFERENCES users(id), layer TEXT NOT NULL CHECK(layer IN('primary','secondary')), start_at TEXT NOT NULL, end_at TEXT NOT NULL, note TEXT NOT NULL DEFAULT '', created_at TEXT NOT NULL, CHECK(start_at < end_at));
CREATE INDEX oncall_range ON oncall_shifts(start_at,end_at);`,
	// 7: status page
	`CREATE TABLE status_page(id INTEGER PRIMARY KEY CHECK(id=1), title TEXT NOT NULL, intro TEXT NOT NULL DEFAULT '', support_url TEXT NOT NULL DEFAULT '', published INTEGER NOT NULL DEFAULT 1, updated_at TEXT NOT NULL);
CREATE TABLE status_components(id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE, grp TEXT NOT NULL DEFAULT '', description TEXT NOT NULL DEFAULT '', status TEXT NOT NULL DEFAULT 'operational' CHECK(status IN('operational','degraded','partial_outage','major_outage','maintenance')), service INTEGER REFERENCES services(id), position INTEGER NOT NULL DEFAULT 0, updated_at TEXT NOT NULL);
CREATE TABLE status_posts(id INTEGER PRIMARY KEY, kind TEXT NOT NULL CHECK(kind IN('incident','maintenance','notice')), title TEXT NOT NULL, body TEXT NOT NULL DEFAULT '', published INTEGER NOT NULL DEFAULT 0, incident INTEGER REFERENCES incidents(id), starts_at TEXT NOT NULL DEFAULT '', ends_at TEXT NOT NULL DEFAULT '', created_by INTEGER REFERENCES users(id), created_at TEXT NOT NULL, updated_at TEXT NOT NULL);`,
	// 8: views, audit, idempotency
	`CREATE TABLE saved_views(id INTEGER PRIMARY KEY, user INTEGER NOT NULL REFERENCES users(id), scope TEXT NOT NULL, name TEXT NOT NULL, query TEXT NOT NULL CHECK(json_valid(query)), created_at TEXT NOT NULL, UNIQUE(user,scope,name));
CREATE TABLE audit(id INTEGER PRIMARY KEY, at TEXT NOT NULL, user INTEGER, method TEXT NOT NULL, path TEXT NOT NULL, action TEXT NOT NULL, entity TEXT NOT NULL, entity_id INTEGER NOT NULL DEFAULT 0, summary TEXT NOT NULL, idempotency_key TEXT NOT NULL DEFAULT '');
CREATE INDEX audit_entity ON audit(entity,entity_id);
CREATE TABLE idempotency(user INTEGER NOT NULL, key TEXT NOT NULL, method TEXT NOT NULL, path TEXT NOT NULL, request_hash TEXT NOT NULL, status INTEGER NOT NULL, body TEXT NOT NULL, at TEXT NOT NULL, PRIMARY KEY(user,key));`,
}
