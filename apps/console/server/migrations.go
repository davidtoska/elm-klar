package main

import klar "github.com/davidtoska/elm-klar/klar-go"

// The list only grows at the end. A committed migration is never edited.
// Indexes of the big tables are created by the seeder of their area, after the bulk
// insert (see ensureIndexes); the migrations hold primary keys and unique constraints.
var migrations = []klar.Migration{
	{Version: 1, Name: "core schema", SQL: `
CREATE TABLE tenants(
  id INTEGER PRIMARY KEY, slug TEXT NOT NULL UNIQUE, name TEXT NOT NULL,
  org_number TEXT NOT NULL DEFAULT '', vat_id TEXT NOT NULL DEFAULT '', country TEXT NOT NULL,
  address_line TEXT NOT NULL DEFAULT '', postal_code TEXT NOT NULL DEFAULT '', city TEXT NOT NULL DEFAULT '',
  region TEXT NOT NULL CHECK(region IN ('eu','us')), industry TEXT NOT NULL DEFAULT '',
  status TEXT NOT NULL CHECK(status IN ('trial','active','suspended','cancelled','pendingDeletion')),
  plan_key TEXT NOT NULL, currency TEXT NOT NULL, seats INTEGER NOT NULL DEFAULT 1,
  mrr_nok_minor INTEGER NOT NULL DEFAULT 0, tags TEXT NOT NULL DEFAULT '',
  billing_email TEXT NOT NULL DEFAULT '', timezone TEXT NOT NULL DEFAULT 'Europe/Oslo', theme TEXT,
  support_access_until TEXT, credit_balance_minor INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL, last_activity_at TEXT NOT NULL, trial_ends_at TEXT, trial_extensions INTEGER NOT NULL DEFAULT 0,
  suspended_at TEXT, suspended_cause TEXT CHECK(suspended_cause IN ('manual','dunning')),
  suspended_reason TEXT NOT NULL DEFAULT '', suspended_by_name TEXT NOT NULL DEFAULT '',
  closed_at TEXT, delete_after TEXT, version INTEGER NOT NULL DEFAULT 1);
CREATE TABLE roles(
  id INTEGER PRIMARY KEY, tenant_id INTEGER REFERENCES tenants(id), key TEXT NOT NULL, name TEXT NOT NULL,
  description TEXT NOT NULL DEFAULT '', base_role_id INTEGER REFERENCES roles(id), version INTEGER NOT NULL DEFAULT 1,
  UNIQUE(tenant_id, key));
CREATE TABLE role_permissions(
  role_id INTEGER NOT NULL REFERENCES roles(id), permission TEXT NOT NULL,
  access TEXT NOT NULL CHECK(access IN ('granted','denied')), PRIMARY KEY(role_id, permission));
CREATE TABLE users(
  id INTEGER PRIMARY KEY, kind TEXT NOT NULL CHECK(kind IN ('staff','member')),
  tenant_id INTEGER REFERENCES tenants(id), staff_role TEXT, role_id INTEGER REFERENCES roles(id),
  email TEXT NOT NULL UNIQUE COLLATE NOCASE, name TEXT NOT NULL, password_hash TEXT NOT NULL DEFAULT '',
  active INTEGER NOT NULL DEFAULT 1, mfa TEXT NOT NULL DEFAULT 'none' CHECK(mfa IN ('none','totp')),
  last_seen_at TEXT, created_at TEXT NOT NULL, version INTEGER NOT NULL DEFAULT 1);
CREATE TABLE sessions(
  token_hash TEXT PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users(id), created_at TEXT NOT NULL,
  expires_at TEXT NOT NULL, last_seen_at TEXT NOT NULL, ip TEXT NOT NULL DEFAULT '',
  user_agent TEXT NOT NULL DEFAULT '', impersonation_id INTEGER);
CREATE INDEX sessions_user ON sessions(user_id);
CREATE TABLE preferences(user_id INTEGER PRIMARY KEY REFERENCES users(id), json TEXT NOT NULL);
CREATE TABLE idempotency(
  user_id INTEGER NOT NULL, key TEXT NOT NULL, method TEXT NOT NULL, path TEXT NOT NULL, body_hash TEXT NOT NULL,
  status INTEGER NOT NULL, body TEXT NOT NULL, at TEXT NOT NULL, PRIMARY KEY(user_id, key));
CREATE TABLE saved_views(
  user_id INTEGER NOT NULL, list TEXT NOT NULL, json TEXT NOT NULL, PRIMARY KEY(user_id, list));
CREATE TABLE audit_log(
  id INTEGER PRIMARY KEY, at TEXT NOT NULL, user_id INTEGER, user_name TEXT NOT NULL,
  action TEXT NOT NULL, entity TEXT NOT NULL, entity_id INTEGER, summary TEXT NOT NULL DEFAULT '',
  detail TEXT NOT NULL DEFAULT '', idempotency_key TEXT NOT NULL DEFAULT '', tenant_id INTEGER,
  actor_kind TEXT NOT NULL DEFAULT 'user' CHECK(actor_kind IN ('user','staff','apiKey','system')),
  ip TEXT NOT NULL DEFAULT '', user_agent TEXT NOT NULL DEFAULT '',
  on_behalf_of_id INTEGER, on_behalf_of_name TEXT NOT NULL DEFAULT '');
CREATE TABLE invitations(
  id INTEGER PRIMARY KEY, tenant_id INTEGER NOT NULL REFERENCES tenants(id), email TEXT NOT NULL,
  role_id INTEGER NOT NULL REFERENCES roles(id),
  status TEXT NOT NULL CHECK(status IN ('pending','accepted','expired','revoked')),
  token_hash TEXT NOT NULL UNIQUE, invited_by INTEGER REFERENCES users(id), invited_by_name TEXT NOT NULL DEFAULT '',
  created_at TEXT NOT NULL, expires_at TEXT NOT NULL, accepted_at TEXT, revoked_at TEXT, revoked_by INTEGER,
  sent_count INTEGER NOT NULL DEFAULT 1);
CREATE UNIQUE INDEX invitations_pending ON invitations(tenant_id, email) WHERE status='pending';
CREATE TABLE plans(
  id INTEGER PRIMARY KEY, key TEXT NOT NULL UNIQUE, name TEXT NOT NULL, rank INTEGER NOT NULL,
  description TEXT NOT NULL DEFAULT '', public INTEGER NOT NULL DEFAULT 1, archived_at TEXT,
  features TEXT NOT NULL DEFAULT '[]', version INTEGER NOT NULL DEFAULT 1);
CREATE TABLE plan_prices(
  plan_id INTEGER NOT NULL REFERENCES plans(id), version INTEGER NOT NULL, currency TEXT NOT NULL,
  monthly_minor INTEGER NOT NULL, annual_minor INTEGER NOT NULL, seat_minor INTEGER NOT NULL,
  effective_from TEXT NOT NULL, PRIMARY KEY(plan_id, version, currency));
CREATE TABLE plan_limits(
  plan_id INTEGER NOT NULL REFERENCES plans(id), metric TEXT NOT NULL, included INTEGER NOT NULL,
  hard_cap INTEGER NOT NULL DEFAULT 0 CHECK(hard_cap IN (0,1)), PRIMARY KEY(plan_id, metric));
CREATE TABLE fx_rates(
  month TEXT NOT NULL, currency TEXT NOT NULL, nok_num INTEGER NOT NULL, nok_den INTEGER NOT NULL,
  PRIMARY KEY(month, currency));
CREATE TABLE platform_settings(id INTEGER PRIMARY KEY CHECK(id = 1), json TEXT NOT NULL, version INTEGER NOT NULL DEFAULT 1);
CREATE TABLE number_series(name TEXT PRIMARY KEY, next INTEGER NOT NULL);
`},
	{Version: 2, Name: "impersonations", SQL: `
CREATE TABLE impersonations(
  id INTEGER PRIMARY KEY, staff_id INTEGER NOT NULL REFERENCES users(id), member_id INTEGER NOT NULL REFERENCES users(id),
  tenant_id INTEGER NOT NULL REFERENCES tenants(id), reason TEXT NOT NULL,
  mode TEXT NOT NULL CHECK(mode IN ('read','write')), started_at TEXT NOT NULL, ends_at TEXT NOT NULL, ended_at TEXT,
  end_reason TEXT CHECK(end_reason IN ('stopped','expired','signedOut','accessRevoked')), writes INTEGER NOT NULL DEFAULT 0);
`},
	{Version: 3, Name: "notifications", SQL: `
CREATE TABLE notifications(
  id INTEGER PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users(id), kind TEXT NOT NULL, params TEXT NOT NULL DEFAULT '{}',
  entity TEXT NOT NULL DEFAULT '', entity_id INTEGER, tenant_id INTEGER, at TEXT NOT NULL, read_at TEXT);
CREATE INDEX notifications_user ON notifications(user_id, at);
`},
	// Sessions, idempotency keys and the audit trail are kept by klar-go from here on. Console
	// keeps what klar_sessions and klar_audit have no column for in two side tables.
	// KLAR-GO GAP: klar_sessions has no column for the device and the support view a session
	// carries (session_info; the last use and the address are klar's since migration 15), and
	// klar_audit none for the actor kind, address, device and on-behalf-of member, which klar-go
	// keeps in detail, where a list cannot filter on them by an index (audit_context, read
	// through the view audit_full).
	{Version: 4, Name: "klar_tables", SQL: `
INSERT INTO klar_audit(id,at,user_id,user_name,tenant_id,action,entity,entity_id,summary,detail,idempotency_key)
  SELECT id,at,user_id,user_name,tenant_id,action,entity,COALESCE(entity_id,0),summary,COALESCE(NULLIF(detail,''),'{}'),idempotency_key FROM audit_log;
CREATE TABLE audit_context(
  audit_id INTEGER PRIMARY KEY, actor_kind TEXT NOT NULL CHECK(actor_kind IN ('user','staff','apiKey','system')),
  ip TEXT NOT NULL DEFAULT '', user_agent TEXT NOT NULL DEFAULT '', on_behalf_of_id INTEGER, on_behalf_of_name TEXT NOT NULL DEFAULT '');
INSERT INTO audit_context(audit_id,actor_kind,ip,user_agent,on_behalf_of_id,on_behalf_of_name)
  SELECT id,actor_kind,ip,user_agent,on_behalf_of_id,on_behalf_of_name FROM audit_log;
CREATE TABLE session_info(
  token_hash TEXT PRIMARY KEY, last_seen_at TEXT NOT NULL, ip TEXT NOT NULL DEFAULT '', user_agent TEXT NOT NULL DEFAULT '',
  impersonation_id INTEGER);
INSERT INTO klar_sessions(token_hash,user_id,created_at,expires_at) SELECT token_hash,user_id,created_at,expires_at FROM sessions;
INSERT INTO session_info(token_hash,last_seen_at,ip,user_agent,impersonation_id)
  SELECT token_hash,last_seen_at,ip,user_agent,impersonation_id FROM sessions;
DROP TABLE audit_log;
DROP TABLE sessions;
DROP TABLE idempotency;
CREATE VIEW audit_full AS
SELECT a.id, a.at, a.user_id, a.user_name, a.action, a.entity, a.entity_id, a.summary, a.detail, a.idempotency_key, a.tenant_id,
  COALESCE(x.actor_kind, CASE WHEN a.user_id IS NULL THEN 'system' WHEN u.kind='staff' THEN 'staff' ELSE 'user' END) AS actor_kind,
  COALESCE(x.ip,'') AS ip, COALESCE(x.user_agent,'') AS user_agent, x.on_behalf_of_id AS on_behalf_of_id,
  COALESCE(x.on_behalf_of_name,'') AS on_behalf_of_name
FROM klar_audit a LEFT JOIN audit_context x ON x.audit_id=a.id LEFT JOIN users u ON u.id=a.user_id;
`},
	{Version: 5, Name: "api_keys", SQL: `
CREATE TABLE api_keys(
  id INTEGER PRIMARY KEY, tenant_id INTEGER NOT NULL REFERENCES tenants(id), name TEXT NOT NULL,
  env TEXT NOT NULL CHECK(env IN ('live','test')), prefix TEXT NOT NULL UNIQUE, last4 TEXT NOT NULL, secret_hash TEXT NOT NULL,
  scopes TEXT NOT NULL, ip_allowlist TEXT NOT NULL DEFAULT '',
  status TEXT NOT NULL CHECK(status IN ('active','rotating','revoked','expired')),
  created_by INTEGER REFERENCES users(id), created_at TEXT NOT NULL, expires_at TEXT, last_used_at TEXT, last_used_ip TEXT NOT NULL DEFAULT '',
  rotated_to INTEGER, grace_ends_at TEXT, revoked_at TEXT, version INTEGER NOT NULL DEFAULT 1);
CREATE INDEX api_keys_tenant ON api_keys(tenant_id, status, created_at);
CREATE INDEX api_keys_hash ON api_keys(secret_hash);
-- A key secret is shown once: what the idempotency store keeps of the create and rotate answers is
-- cut down to the refusal a replay gets, in the transaction that stores it. (Migration 18 drops
-- this trigger: Ctx.NoReplay keeps the answer out of the store.)
CREATE TRIGGER api_key_secret_once AFTER INSERT ON klar_idempotency WHEN NEW.body LIKE '%"secret":"ck\_%' ESCAPE '\'
BEGIN
  UPDATE klar_idempotency SET status=409, body=json_object('code','secretAlreadyShown','message','This key was created by this request. Its secret is shown only once.','fields',json('{}'),'keyId',json_extract(NEW.body,'$.key.id'))
  WHERE user_id=NEW.user_id AND key=NEW.key;
END;
`},
	{Version: 6, Name: "api_requests", SQL: `
CREATE TABLE api_requests(
  id INTEGER PRIMARY KEY, public_id TEXT NOT NULL UNIQUE, tenant_id INTEGER NOT NULL REFERENCES tenants(id), key_id INTEGER NOT NULL REFERENCES api_keys(id),
  at TEXT NOT NULL, method TEXT NOT NULL, path TEXT NOT NULL, status INTEGER NOT NULL, duration_ms INTEGER NOT NULL DEFAULT 0,
  error_code TEXT NOT NULL DEFAULT '', ip TEXT NOT NULL DEFAULT '');
`},
	{Version: 7, Name: "flags", SQL: `
CREATE TABLE flags(
  id INTEGER PRIMARY KEY, key TEXT NOT NULL UNIQUE, name TEXT NOT NULL, description TEXT NOT NULL DEFAULT '',
  audience TEXT NOT NULL CHECK(audience IN ('internal','customer')), kind TEXT NOT NULL CHECK(kind IN ('boolean','string')),
  variations TEXT NOT NULL, tags TEXT NOT NULL DEFAULT '', owner_id INTEGER REFERENCES users(id), salt TEXT NOT NULL,
  archived_at TEXT, created_at TEXT NOT NULL, version INTEGER NOT NULL DEFAULT 1);
CREATE TABLE flag_envs(
  flag_id INTEGER NOT NULL REFERENCES flags(id), env TEXT NOT NULL CHECK(env IN ('production','staging')),
  enabled INTEGER NOT NULL DEFAULT 0, off_variation TEXT NOT NULL, fallthrough TEXT NOT NULL, rules TEXT NOT NULL DEFAULT '[]',
  snapshot_hash TEXT NOT NULL, updated_at TEXT NOT NULL, version INTEGER NOT NULL DEFAULT 1, PRIMARY KEY(flag_id, env));
CREATE TABLE flag_overrides(
  flag_id INTEGER NOT NULL REFERENCES flags(id), env TEXT NOT NULL, tenant_id INTEGER NOT NULL REFERENCES tenants(id),
  variation TEXT NOT NULL, note TEXT NOT NULL DEFAULT '', by_name TEXT NOT NULL DEFAULT '', at TEXT NOT NULL, PRIMARY KEY(flag_id, env, tenant_id));
CREATE INDEX flag_overrides_tenant ON flag_overrides(tenant_id);
CREATE TABLE flag_versions(
  id INTEGER PRIMARY KEY, flag_id INTEGER NOT NULL REFERENCES flags(id), env TEXT NOT NULL, n INTEGER NOT NULL, at TEXT NOT NULL,
  user_id INTEGER, user_name TEXT NOT NULL DEFAULT '', comment TEXT NOT NULL DEFAULT '', snapshot TEXT NOT NULL, UNIQUE(flag_id, env, n));
`},
	{Version: 8, Name: "webhooks", SQL: `
CREATE TABLE event_types(key TEXT PRIMARY KEY, grp TEXT NOT NULL, description TEXT NOT NULL, example TEXT NOT NULL);
CREATE TABLE events(
  id INTEGER PRIMARY KEY, public_id TEXT NOT NULL UNIQUE, tenant_id INTEGER NOT NULL REFERENCES tenants(id),
  type TEXT NOT NULL, created_at TEXT NOT NULL, payload TEXT NOT NULL);
CREATE TABLE webhook_endpoints(
  id INTEGER PRIMARY KEY, tenant_id INTEGER NOT NULL REFERENCES tenants(id), url TEXT NOT NULL, description TEXT NOT NULL DEFAULT '',
  event_types TEXT NOT NULL, status TEXT NOT NULL CHECK(status IN ('enabled','disabled')), disabled_reason TEXT NOT NULL DEFAULT '',
  secret TEXT NOT NULL, secret_last4 TEXT NOT NULL, old_secret TEXT NOT NULL DEFAULT '', old_secret_until TEXT,
  sim_behaviour TEXT NOT NULL CHECK(sim_behaviour IN ('healthy','flaky','slow','down','gone')),
  created_at TEXT NOT NULL, version INTEGER NOT NULL DEFAULT 1);
CREATE TABLE deliveries(
  id INTEGER PRIMARY KEY, public_id TEXT NOT NULL UNIQUE, event_id INTEGER NOT NULL REFERENCES events(id), event_type TEXT NOT NULL,
  endpoint_id INTEGER NOT NULL REFERENCES webhook_endpoints(id), tenant_id INTEGER NOT NULL REFERENCES tenants(id),
  status TEXT NOT NULL CHECK(status IN ('pending','retrying','delivered','failed')), attempts INTEGER NOT NULL DEFAULT 0,
  next_attempt_at TEXT, last_status_code INTEGER, last_duration_ms INTEGER, created_at TEXT NOT NULL, delivered_at TEXT);
CREATE TABLE delivery_attempts(
  id INTEGER PRIMARY KEY, delivery_id INTEGER NOT NULL REFERENCES deliveries(id), n INTEGER NOT NULL,
  kind TEXT NOT NULL CHECK(kind IN ('auto','manual')), at TEXT NOT NULL, signed_at INTEGER NOT NULL, signature TEXT NOT NULL,
  status_code INTEGER NOT NULL DEFAULT 0, duration_ms INTEGER NOT NULL DEFAULT 0, error TEXT NOT NULL DEFAULT '',
  response_body TEXT NOT NULL DEFAULT '', UNIQUE(delivery_id, n));
-- A signing secret is shown once (see api_key_secret_once; dropped by migration 18 too).
CREATE TRIGGER webhook_secret_once AFTER INSERT ON klar_idempotency WHEN NEW.body LIKE '%"secret":"whsec\_%' ESCAPE '\'
BEGIN
  UPDATE klar_idempotency SET status=409, body=json_object('code','secretAlreadyShown','message','This secret was created by this request. It is shown only once.','fields',json('{}'))
  WHERE user_id=NEW.user_id AND key=NEW.key;
END;
`},
	{Version: 9, Name: "usage", SQL: `
CREATE TABLE plan_tiers(
  plan_id INTEGER NOT NULL REFERENCES plans(id), version INTEGER NOT NULL, metric TEXT NOT NULL, currency TEXT NOT NULL,
  up_to INTEGER, unit_price_micro INTEGER NOT NULL);
CREATE INDEX plan_tiers_plan ON plan_tiers(plan_id, version, metric, currency, up_to);
CREATE TABLE usage_daily(
  tenant_id INTEGER NOT NULL REFERENCES tenants(id), metric TEXT NOT NULL, day TEXT NOT NULL, quantity INTEGER NOT NULL,
  PRIMARY KEY(tenant_id, metric, day)) WITHOUT ROWID;
CREATE TABLE usage_monthly(
  tenant_id INTEGER NOT NULL REFERENCES tenants(id), metric TEXT NOT NULL, month TEXT NOT NULL, quantity INTEGER NOT NULL,
  PRIMARY KEY(tenant_id, metric, month)) WITHOUT ROWID;
CREATE TABLE usage_alerts(
  tenant_id INTEGER NOT NULL REFERENCES tenants(id), metric TEXT NOT NULL, month TEXT NOT NULL, threshold INTEGER NOT NULL CHECK(threshold IN (80,100)),
  at TEXT NOT NULL, PRIMARY KEY(tenant_id, metric, month, threshold)) WITHOUT ROWID;
`},
	{Version: 10, Name: "billing", SQL: `
CREATE TABLE subscriptions(
  id INTEGER PRIMARY KEY, tenant_id INTEGER NOT NULL UNIQUE REFERENCES tenants(id), plan_id INTEGER NOT NULL REFERENCES plans(id),
  price_version INTEGER NOT NULL, interval TEXT NOT NULL CHECK(interval IN ('month','year')), currency TEXT NOT NULL, seats INTEGER NOT NULL,
  status TEXT NOT NULL CHECK(status IN ('trialing','active','pastDue','suspended','cancelled')),
  period_start TEXT NOT NULL, period_end TEXT NOT NULL, cancel_at_period_end INTEGER NOT NULL DEFAULT 0,
  pending_plan_id INTEGER, pending_seats INTEGER, pending_interval TEXT, pending_from TEXT, custom_price_minor INTEGER,
  payment_method TEXT NOT NULL CHECK(payment_method IN ('card','invoice','none')), card_last4 TEXT NOT NULL DEFAULT '',
  payment_sim TEXT NOT NULL DEFAULT 'ok' CHECK(payment_sim IN ('ok','declined','insufficientFunds','expiredCard')),
  version INTEGER NOT NULL DEFAULT 1);
CREATE TABLE invoices(
  id INTEGER PRIMARY KEY, number TEXT NOT NULL UNIQUE, tenant_id INTEGER NOT NULL REFERENCES tenants(id),
  subscription_id INTEGER NOT NULL REFERENCES subscriptions(id), kind TEXT NOT NULL CHECK(kind IN ('invoice','creditNote')),
  reason TEXT NOT NULL CHECK(reason IN ('period','change','manual')), credits_invoice_id INTEGER REFERENCES invoices(id),
  status TEXT NOT NULL CHECK(status IN ('draft','open','paid','void','uncollectible')), currency TEXT NOT NULL,
  net_minor INTEGER NOT NULL, vat_rate_bp INTEGER NOT NULL, vat_minor INTEGER NOT NULL, total_minor INTEGER NOT NULL,
  balance_applied_minor INTEGER NOT NULL DEFAULT 0, paid_minor INTEGER NOT NULL DEFAULT 0, credited_minor INTEGER NOT NULL DEFAULT 0,
  vat_note TEXT NOT NULL DEFAULT '', language TEXT NOT NULL CHECK(language IN ('nb','en')),
  issued_on TEXT NOT NULL, due_on TEXT NOT NULL, period_start TEXT NOT NULL, period_end TEXT NOT NULL, paid_at TEXT,
  dunning_step INTEGER NOT NULL DEFAULT 0, next_retry_on TEXT, version INTEGER NOT NULL DEFAULT 1);
CREATE INDEX invoices_issued ON invoices(issued_on, id);
CREATE INDEX invoices_tenant ON invoices(tenant_id, issued_on);
CREATE INDEX invoices_status ON invoices(status, due_on);
CREATE UNIQUE INDEX invoices_period ON invoices(subscription_id, period_start) WHERE kind='invoice' AND reason='period';
CREATE TABLE invoice_lines(
  id INTEGER PRIMARY KEY, invoice_id INTEGER NOT NULL REFERENCES invoices(id),
  kind TEXT NOT NULL CHECK(kind IN ('plan','seats','usage','proration','credit')), metric TEXT NOT NULL DEFAULT '',
  description TEXT NOT NULL, quantity INTEGER NOT NULL, unit_price_micro INTEGER NOT NULL, amount_minor INTEGER NOT NULL,
  period_start TEXT NOT NULL, period_end TEXT NOT NULL);
CREATE INDEX invoice_lines_invoice ON invoice_lines(invoice_id);
CREATE TABLE payments(
  id INTEGER PRIMARY KEY, invoice_id INTEGER NOT NULL REFERENCES invoices(id), at TEXT NOT NULL, amount_minor INTEGER NOT NULL,
  status TEXT NOT NULL CHECK(status IN ('succeeded','failed')), method TEXT NOT NULL, failure_code TEXT NOT NULL DEFAULT '');
CREATE INDEX payments_invoice ON payments(invoice_id, at);
CREATE TABLE subscription_changes(
  id INTEGER PRIMARY KEY, subscription_id INTEGER NOT NULL REFERENCES subscriptions(id), at TEXT NOT NULL, kind TEXT NOT NULL,
  from_plan TEXT NOT NULL DEFAULT '', to_plan TEXT NOT NULL DEFAULT '', from_seats INTEGER NOT NULL DEFAULT 0, to_seats INTEGER NOT NULL DEFAULT 0,
  user_name TEXT NOT NULL DEFAULT '');
CREATE INDEX subscription_changes_sub ON subscription_changes(subscription_id, at);
CREATE TABLE credit_entries(
  id INTEGER PRIMARY KEY, tenant_id INTEGER NOT NULL REFERENCES tenants(id), at TEXT NOT NULL, amount_minor INTEGER NOT NULL,
  invoice_id INTEGER REFERENCES invoices(id), note TEXT NOT NULL DEFAULT '');
CREATE INDEX credit_entries_tenant ON credit_entries(tenant_id, at);
CREATE TABLE mrr_monthly(
  month TEXT NOT NULL, tenant_id INTEGER NOT NULL REFERENCES tenants(id), currency TEXT NOT NULL, plan_key TEXT NOT NULL,
  mrr_minor INTEGER NOT NULL, PRIMARY KEY(month, tenant_id)) WITHOUT ROWID;
`},
	{Version: 11, Name: "security", SQL: `
CREATE TABLE security_policies(
  tenant_id INTEGER PRIMARY KEY REFERENCES tenants(id), min_password_length INTEGER NOT NULL DEFAULT 10,
  require_mfa INTEGER NOT NULL DEFAULT 0, mfa_grace_days INTEGER NOT NULL DEFAULT 0, mfa_since TEXT,
  session_hours INTEGER NOT NULL DEFAULT 12, idle_minutes INTEGER NOT NULL DEFAULT 480, allowed_ips TEXT NOT NULL DEFAULT '',
  version INTEGER NOT NULL DEFAULT 1);
CREATE TABLE domains(
  id INTEGER PRIMARY KEY, tenant_id INTEGER NOT NULL REFERENCES tenants(id), name TEXT NOT NULL UNIQUE, token TEXT NOT NULL,
  status TEXT NOT NULL CHECK(status IN ('pending','verified','failed')), checked_at TEXT);
CREATE INDEX domains_tenant ON domains(tenant_id);
CREATE TABLE simulated_dns(name TEXT PRIMARY KEY, txt TEXT NOT NULL) WITHOUT ROWID;
ALTER TABLE users ADD COLUMN totp_secret TEXT;
ALTER TABLE session_info ADD COLUMN mfa TEXT NOT NULL DEFAULT '';
`},
	{Version: 12, Name: "outbox", SQL: `
CREATE TABLE outbox(
  id INTEGER PRIMARY KEY, tenant_id INTEGER REFERENCES tenants(id), to_email TEXT NOT NULL, kind TEXT NOT NULL,
  subject TEXT NOT NULL, body_md TEXT NOT NULL, at TEXT NOT NULL, entity TEXT NOT NULL DEFAULT '', entity_id INTEGER);
CREATE INDEX outbox_at ON outbox(at, id);
CREATE INDEX outbox_tenant ON outbox(tenant_id, at, id);
CREATE TABLE tenant_notes(
  id INTEGER PRIMARY KEY, tenant_id INTEGER NOT NULL REFERENCES tenants(id), parent_id INTEGER REFERENCES tenant_notes(id),
  author_id INTEGER NOT NULL REFERENCES users(id), body_md TEXT NOT NULL, at TEXT NOT NULL, edited_at TEXT, resolved INTEGER NOT NULL DEFAULT 0);
CREATE INDEX tenant_notes_tenant ON tenant_notes(tenant_id, at, id);
`},
	{Version: 13, Name: "rollouts", SQL: `
CREATE TABLE rollouts(
  id INTEGER PRIMARY KEY, flag_id INTEGER NOT NULL REFERENCES flags(id), env TEXT NOT NULL CHECK(env IN ('production','staging')),
  variation TEXT NOT NULL, stages TEXT NOT NULL, stage INTEGER NOT NULL DEFAULT -1, stage_started_at TEXT NOT NULL,
  min_soak_hours INTEGER NOT NULL DEFAULT 24,
  status TEXT NOT NULL CHECK(status IN ('draft','running','paused','completed','rolledBack')),
  paused_by_guard INTEGER NOT NULL DEFAULT 0, guard_checked_at TEXT, created_at TEXT NOT NULL, ended_at TEXT,
  version INTEGER NOT NULL DEFAULT 1);
CREATE INDEX rollouts_flag ON rollouts(flag_id, env);
`},
	{Version: 14, Name: "event log indexes", SQL: `
CREATE INDEX events_created ON events(created_at, id);
CREATE INDEX events_type_created ON events(type, created_at, id);
CREATE INDEX events_tenant_created ON events(tenant_id, created_at, id);
CREATE INDEX deliveries_event ON deliveries(event_id);
`},
	{Version: 15, Name: "session use in klar_sessions", SQL: `
UPDATE klar_sessions SET
  last_seen_at=COALESCE(last_seen_at,(SELECT i.last_seen_at FROM session_info i WHERE i.token_hash=klar_sessions.token_hash)),
  address=CASE WHEN address='' THEN COALESCE((SELECT i.ip FROM session_info i WHERE i.token_hash=klar_sessions.token_hash),'') ELSE address END
WHERE last_seen_at IS NULL OR address='';
`},
	{Version: 16, Name: "single sign-on", SQL: `
CREATE TABLE sso_connections(
  tenant_id INTEGER PRIMARY KEY REFERENCES tenants(id), protocol TEXT NOT NULL CHECK(protocol='saml'), entity_id TEXT NOT NULL, sso_url TEXT NOT NULL,
  certificate_pem TEXT NOT NULL, cert_fingerprint TEXT NOT NULL, cert_not_after TEXT NOT NULL,
  status TEXT NOT NULL CHECK(status IN ('draft','tested','active')), enforced INTEGER NOT NULL DEFAULT 0 CHECK(enforced=0 OR status='active'),
  last_test_at TEXT, last_test_result TEXT NOT NULL DEFAULT '', version INTEGER NOT NULL DEFAULT 1);
`},
	// The indexes of migration 14 are made by ensureIndexes from here on, after the seed's bulk
	// inserts; the two older ones are prefixes of theirs, and
	// no filter reads deliveries_code (codeClass always comes with a narrower filter).
	{Version: 17, Name: "event indexes after the inserts", SQL: `
DROP INDEX IF EXISTS events_tenant;
DROP INDEX IF EXISTS events_type;
DROP INDEX IF EXISTS events_created;
DROP INDEX IF EXISTS events_type_created;
DROP INDEX IF EXISTS events_tenant_created;
DROP INDEX IF EXISTS deliveries_event;
DROP INDEX IF EXISTS deliveries_code;
`},
	{Version: 18, Name: "secrets kept by NoReplay", SQL: `
DROP TRIGGER IF EXISTS api_key_secret_once;
DROP TRIGGER IF EXISTS webhook_secret_once;
`},
	{Version: 19, Name: "billing interval in the history of a subscription", SQL: `
ALTER TABLE subscription_changes ADD COLUMN from_interval TEXT NOT NULL DEFAULT '';
ALTER TABLE subscription_changes ADD COLUMN to_interval TEXT NOT NULL DEFAULT '';
`},
	// A row no client could read is left behind (broken JSON, or JSON of another shape); a notice
	// with such params keeps its row and loses only them. The inbox of klar-go is ordered by id and
	// the seed wrote the newest first, so the notices get new ids in the order of their times.
	{Version: 20, Name: "preferences, saved views and notifications kept by klar-go", SQL: `
INSERT INTO klar_preferences(user_id,json) SELECT user_id,json FROM preferences
  WHERE CASE WHEN json_valid(json) THEN json_type(json)='object' AND json<>'{}' ELSE 0 END;
DROP TABLE preferences;
INSERT INTO klar_saved_views(user_id,list,views) SELECT user_id,list,json FROM saved_views
  WHERE CASE WHEN json_valid(json) THEN json_type(json)='array' ELSE 0 END;
DROP TABLE saved_views;
INSERT INTO klar_notifications(user_id,at,kind,params,entity,entity_id,read_at)
  SELECT user_id,at,kind,
    CASE WHEN tenant_id IS NULL THEN shown ELSE json_set(shown,'$.tenantId',tenant_id) END,
    entity,COALESCE(entity_id,0),read_at
  FROM (SELECT *, CASE WHEN json_valid(params) THEN CASE WHEN json_type(params)='object' THEN params ELSE '{}' END ELSE '{}' END AS shown FROM notifications)
  ORDER BY at,id;
DROP TABLE notifications;
`},
}
