package main

import (
	"database/sql"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Store is the database outside a request: seeding, the scheduler and tests.
type Store struct{ db *sql.DB }

// DB is the database or the transaction of a request.
type DB = klar.DB

// migrations is the schema, applied by klar-go in order, each in its own transaction and
// never edited once released: a change is a new entry at the end. 1 to 7 ran before klar-go.
var migrations = []klar.Migration{
	{Version: 1, Name: "core tables", SQL: `CREATE TABLE users(
	  id INTEGER PRIMARY KEY, email TEXT NOT NULL UNIQUE, name TEXT NOT NULL,
	  role TEXT NOT NULL CHECK(role IN ('agent','lead','admin')),
	  password_hash TEXT NOT NULL, active INTEGER NOT NULL DEFAULT 1,
	  language TEXT NOT NULL DEFAULT 'en', theme TEXT NOT NULL DEFAULT 'system',
	  created_at TEXT NOT NULL);
	CREATE TABLE sessions(token TEXT PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users(id), created_at TEXT NOT NULL, expires TEXT NOT NULL);
	CREATE TABLE queues(id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE, description TEXT NOT NULL DEFAULT '');
	CREATE TABLE tags(id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE, color TEXT NOT NULL DEFAULT 'neutral');
	CREATE TABLE organisations(id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE, plan TEXT NOT NULL, domain TEXT NOT NULL);
	CREATE TABLE customers(id INTEGER PRIMARY KEY, org_id INTEGER NOT NULL REFERENCES organisations(id), name TEXT NOT NULL, email TEXT NOT NULL UNIQUE, phone TEXT NOT NULL DEFAULT '', language TEXT NOT NULL DEFAULT 'en', created_at TEXT NOT NULL);
	CREATE TABLE sla_policies(priority TEXT PRIMARY KEY, first_response_minutes INTEGER NOT NULL, resolution_minutes INTEGER NOT NULL);
	CREATE TABLE tickets(
	  id INTEGER PRIMARY KEY, subject TEXT NOT NULL,
	  status TEXT NOT NULL CHECK(status IN ('new','open','pending','solved','closed')),
	  priority TEXT NOT NULL CHECK(priority IN ('low','normal','high','urgent')),
	  queue_id INTEGER NOT NULL REFERENCES queues(id), assignee_id INTEGER REFERENCES users(id),
	  customer_id INTEGER NOT NULL REFERENCES customers(id), channel TEXT NOT NULL,
	  created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
	  first_response_due TEXT NOT NULL, resolution_due TEXT NOT NULL,
	  first_responded_at TEXT, resolved_at TEXT,
	  revision INTEGER NOT NULL DEFAULT 1,
	  csat INTEGER CHECK(csat BETWEEN 1 AND 5), csat_comment TEXT NOT NULL DEFAULT '');
	CREATE TABLE ticket_tags(ticket_id INTEGER NOT NULL REFERENCES tickets(id), tag_id INTEGER NOT NULL REFERENCES tags(id), PRIMARY KEY(ticket_id, tag_id));
	CREATE TABLE messages(
	  id INTEGER PRIMARY KEY, ticket_id INTEGER NOT NULL REFERENCES tickets(id),
	  author_kind TEXT NOT NULL CHECK(author_kind IN ('customer','agent','system')),
	  author_id INTEGER, author_name TEXT NOT NULL, internal INTEGER NOT NULL DEFAULT 0,
	  body TEXT NOT NULL, created_at TEXT NOT NULL);
	CREATE TABLE macros(
	  id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE, body TEXT NOT NULL,
	  set_status TEXT NOT NULL DEFAULT '', set_priority TEXT NOT NULL DEFAULT '',
	  add_tag_id INTEGER REFERENCES tags(id), assign_to_me INTEGER NOT NULL DEFAULT 0,
	  internal INTEGER NOT NULL DEFAULT 0, updated_at TEXT NOT NULL);
	CREATE TABLE saved_views(
	  id INTEGER PRIMARY KEY, owner_id INTEGER NOT NULL REFERENCES users(id),
	  name TEXT NOT NULL, query TEXT NOT NULL, shared INTEGER NOT NULL DEFAULT 0, created_at TEXT NOT NULL);
	CREATE TABLE audit(
	  id INTEGER PRIMARY KEY, at TEXT NOT NULL, actor_id INTEGER, actor_name TEXT NOT NULL,
	  action TEXT NOT NULL, entity TEXT NOT NULL, entity_id INTEGER NOT NULL DEFAULT 0, detail TEXT NOT NULL DEFAULT '');
	CREATE TABLE idempotency(key TEXT PRIMARY KEY, scope TEXT NOT NULL, status INTEGER NOT NULL, body TEXT NOT NULL, created_at TEXT NOT NULL);`},
	{Version: 2, Name: "indexes for the list screens", SQL: `CREATE INDEX tickets_status ON tickets(status, created_at);
	CREATE INDEX tickets_assignee ON tickets(assignee_id, status);
	CREATE INDEX tickets_queue ON tickets(queue_id, status);
	CREATE INDEX tickets_customer ON tickets(customer_id);
	CREATE INDEX tickets_created ON tickets(created_at);
	CREATE INDEX tickets_updated ON tickets(updated_at);
	CREATE INDEX messages_ticket ON messages(ticket_id, id);
	CREATE INDEX customers_org ON customers(org_id);
	CREATE INDEX audit_entity ON audit(entity, entity_id);
	CREATE INDEX audit_at ON audit(at);
	CREATE INDEX sessions_user ON sessions(user_id);`},
	{Version: 3, Name: "contract: versions, audit_log, per-user idempotency, hashed sessions, preferences", SQL: `
	ALTER TABLE tickets RENAME COLUMN revision TO version;
	ALTER TABLE users ADD COLUMN version INTEGER NOT NULL DEFAULT 1;
	CREATE TABLE preferences(user_id INTEGER PRIMARY KEY REFERENCES users(id), json TEXT NOT NULL);
	INSERT INTO preferences(user_id, json) SELECT id, json_object('locale', language, 'mode', theme, 'density', 'normal') FROM users;
	ALTER TABLE users DROP COLUMN language;
	ALTER TABLE users DROP COLUMN theme;
	ALTER TABLE audit RENAME TO audit_log;
	ALTER TABLE audit_log RENAME COLUMN actor_id TO user_id;
	ALTER TABLE audit_log RENAME COLUMN actor_name TO user_name;
	ALTER TABLE audit_log ADD COLUMN summary TEXT NOT NULL DEFAULT '';
	ALTER TABLE audit_log ADD COLUMN idempotency_key TEXT NOT NULL DEFAULT '';
	UPDATE audit_log SET summary = detail, detail = '';
	UPDATE audit_log SET action = 'auth.login' WHERE action = 'session.create';
	UPDATE audit_log SET action = 'auth.logout' WHERE action = 'session.delete';
	UPDATE audit_log SET action = 'auth.failed' WHERE action = 'session.failed';
	UPDATE audit_log SET user_name = 'System' WHERE user_name = 'system';
	DROP INDEX audit_at;
	CREATE INDEX audit_log_at ON audit_log(at, id);
	CREATE INDEX audit_log_user ON audit_log(user_id);
	DROP TABLE idempotency;
	CREATE TABLE idempotency(user_id INTEGER NOT NULL, key TEXT NOT NULL, method TEXT NOT NULL, path TEXT NOT NULL,
	  body_hash TEXT NOT NULL, status INTEGER NOT NULL, body TEXT NOT NULL, at TEXT NOT NULL, PRIMARY KEY(user_id, key));
	CREATE INDEX idempotency_at ON idempotency(at);
	DROP TABLE sessions;
	CREATE TABLE sessions(token_hash TEXT PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users(id), created_at TEXT NOT NULL, expires_at TEXT NOT NULL);
	CREATE INDEX sessions_user ON sessions(user_id);`},
	{Version: 4, Name: "SLA plans, calendars and the ticket state columns", SQL: `
	CREATE TABLE calendars(id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE, zone TEXT NOT NULL, version INTEGER NOT NULL DEFAULT 1);
	CREATE TABLE calendar_hours(calendar_id INTEGER NOT NULL REFERENCES calendars(id), weekday INTEGER NOT NULL CHECK(weekday BETWEEN 1 AND 7),
	  open_minute INTEGER NOT NULL, close_minute INTEGER NOT NULL, CHECK(open_minute >= 0 AND close_minute <= 1440 AND open_minute < close_minute));
	CREATE INDEX calendar_hours_day ON calendar_hours(calendar_id, weekday, open_minute);
	CREATE TABLE holidays(calendar_id INTEGER NOT NULL REFERENCES calendars(id), date TEXT NOT NULL, name TEXT NOT NULL, PRIMARY KEY(calendar_id, date));
	CREATE TABLE sla_plans(id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE, position INTEGER NOT NULL, calendar_id INTEGER NOT NULL REFERENCES calendars(id),
	  match_plan TEXT NOT NULL DEFAULT '', match_queue_id INTEGER REFERENCES queues(id), active INTEGER NOT NULL DEFAULT 1, version INTEGER NOT NULL DEFAULT 1);
	CREATE TABLE sla_targets(plan_id INTEGER NOT NULL REFERENCES sla_plans(id), priority TEXT NOT NULL CHECK(priority IN ('low','normal','high','urgent')),
	  first_response_minutes INTEGER NOT NULL, next_response_minutes INTEGER NOT NULL, resolution_minutes INTEGER NOT NULL, PRIMARY KEY(plan_id, priority));
	ALTER TABLE tickets ADD COLUMN org_id INTEGER NOT NULL DEFAULT 0;
	ALTER TABLE tickets ADD COLUMN sla_plan_id INTEGER NOT NULL DEFAULT 0;
	ALTER TABLE tickets ADD COLUMN next_response_due TEXT NOT NULL DEFAULT '';
	ALTER TABLE tickets ADD COLUMN next_due_at TEXT NOT NULL DEFAULT '9999-12-31T00:00:00Z';
	ALTER TABLE tickets ADD COLUMN at_risk_at TEXT NOT NULL DEFAULT '9999-12-31T00:00:00Z';
	ALTER TABLE tickets ADD COLUMN at_risk_seen_due TEXT NOT NULL DEFAULT '';
	ALTER TABLE tickets ADD COLUMN sla_paused_at TEXT NOT NULL DEFAULT '';
	ALTER TABLE tickets ADD COLUMN sla_paused_minutes INTEGER NOT NULL DEFAULT 0;
	ALTER TABLE tickets ADD COLUMN first_response_breached_at TEXT NOT NULL DEFAULT '';
	ALTER TABLE tickets ADD COLUMN resolution_breached_at TEXT NOT NULL DEFAULT '';
	ALTER TABLE tickets ADD COLUMN type TEXT NOT NULL DEFAULT 'question' CHECK(type IN ('question','incident','problem','task'));
	ALTER TABLE tickets ADD COLUMN waiting_on TEXT NOT NULL DEFAULT '' CHECK(waiting_on IN ('','customer','vendor'));
	ALTER TABLE tickets ADD COLUMN status_since TEXT NOT NULL DEFAULT '';
	ALTER TABLE tickets ADD COLUMN last_customer_message_at TEXT NOT NULL DEFAULT '';
	ALTER TABLE tickets ADD COLUMN last_agent_message_at TEXT NOT NULL DEFAULT '';
	ALTER TABLE tickets ADD COLUMN closed_at TEXT NOT NULL DEFAULT '';
	ALTER TABLE tickets ADD COLUMN reopen_count INTEGER NOT NULL DEFAULT 0;
	ALTER TABLE tickets ADD COLUMN csat_requested_at TEXT NOT NULL DEFAULT '';
	ALTER TABLE tickets ADD COLUMN csat_at TEXT NOT NULL DEFAULT '';
	ALTER TABLE tickets ADD COLUMN created_day TEXT NOT NULL DEFAULT '';
	ALTER TABLE tickets ADD COLUMN created_hour INTEGER NOT NULL DEFAULT 0;
	ALTER TABLE tickets ADD COLUMN created_weekday INTEGER NOT NULL DEFAULT 0;
	ALTER TABLE tickets ADD COLUMN resolved_day TEXT NOT NULL DEFAULT '';
	UPDATE tickets SET org_id = (SELECT org_id FROM customers WHERE customers.id = tickets.customer_id);
	UPDATE organisations SET plan = 'standard' WHERE plan IN ('free','team');
	CREATE INDEX tickets_due ON tickets(status, next_due_at, id);
	CREATE INDEX tickets_risk ON tickets(status, at_risk_at);
	CREATE INDEX tickets_since ON tickets(status, status_since);
	CREATE INDEX tickets_assignee_due ON tickets(assignee_id, status, next_due_at);
	CREATE INDEX tickets_queue_due ON tickets(queue_id, status, next_due_at);
	CREATE INDEX tickets_customer_created ON tickets(customer_id, created_at);
	CREATE INDEX tickets_org_created ON tickets(org_id, created_at);
	CREATE INDEX tickets_updated_id ON tickets(updated_at, id);
	CREATE INDEX tickets_created_id ON tickets(created_at, id);
	CREATE INDEX tickets_created_day ON tickets(created_day, id);
	CREATE INDEX tickets_resolved_day ON tickets(resolved_day);`},
	{Version: 5, Name: "five roles, queue membership and ticket events", SQL: `
	ALTER TABLE users ADD COLUMN role_name TEXT NOT NULL DEFAULT '';
	UPDATE users SET role_name = role;
	ALTER TABLE users ADD COLUMN availability TEXT NOT NULL DEFAULT 'online' CHECK(availability IN ('online','away','offline'));
	ALTER TABLE users ADD COLUMN capacity INTEGER NOT NULL DEFAULT 25;
	ALTER TABLE users ADD COLUMN signature TEXT NOT NULL DEFAULT '';
	ALTER TABLE users ADD COLUMN last_assigned_at TEXT NOT NULL DEFAULT '';
	ALTER TABLE queues ADD COLUMN restricted INTEGER NOT NULL DEFAULT 0;
	ALTER TABLE queues ADD COLUMN version INTEGER NOT NULL DEFAULT 1;
	CREATE TABLE queue_members(queue_id INTEGER NOT NULL REFERENCES queues(id), user_id INTEGER NOT NULL REFERENCES users(id), PRIMARY KEY(queue_id, user_id));
	CREATE INDEX queue_members_user ON queue_members(user_id);
	INSERT INTO queue_members(queue_id, user_id) SELECT q.id, u.id FROM queues q CROSS JOIN users u WHERE u.active = 1;
	CREATE TABLE ticket_events(id INTEGER PRIMARY KEY, ticket_id INTEGER NOT NULL REFERENCES tickets(id), at TEXT NOT NULL, actor_id INTEGER,
	  actor_name TEXT NOT NULL, kind TEXT NOT NULL, from_value TEXT NOT NULL DEFAULT '', to_value TEXT NOT NULL DEFAULT '', cause TEXT NOT NULL DEFAULT '');
	CREATE INDEX ticket_events_ticket ON ticket_events(ticket_id, id);
	CREATE INDEX ticket_events_kind ON ticket_events(kind, at);`},
	{Version: 6, Name: "contact reasons, account columns and seed areas", SQL: `
	CREATE TABLE topics(id INTEGER PRIMARY KEY, parent_id INTEGER REFERENCES topics(id), name TEXT NOT NULL, name_nb TEXT NOT NULL,
	  queue_id INTEGER REFERENCES queues(id), position INTEGER NOT NULL DEFAULT 0);
	ALTER TABLE tickets ADD COLUMN topic_id INTEGER REFERENCES topics(id);
	CREATE INDEX tickets_topic_day ON tickets(topic_id, created_day);
	ALTER TABLE organisations ADD COLUMN mrr_minor INTEGER NOT NULL DEFAULT 0;
	ALTER TABLE organisations ADD COLUMN currency TEXT NOT NULL DEFAULT 'NOK';
	ALTER TABLE organisations ADD COLUMN notes TEXT NOT NULL DEFAULT '';
	ALTER TABLE organisations ADD COLUMN account_manager_id INTEGER REFERENCES users(id);
	ALTER TABLE organisations ADD COLUMN version INTEGER NOT NULL DEFAULT 1;
	ALTER TABLE customers ADD COLUMN notes TEXT NOT NULL DEFAULT '';
	ALTER TABLE customers ADD COLUMN blocked INTEGER NOT NULL DEFAULT 0;
	ALTER TABLE customers ADD COLUMN version INTEGER NOT NULL DEFAULT 1;
	CREATE TABLE seed_areas(name TEXT PRIMARY KEY, version INTEGER NOT NULL, at TEXT NOT NULL);`},
	{Version: 7, Name: "saved views: key, json, params, pin, system views", SQL: `
	CREATE TABLE saved_views_new(
	  id INTEGER PRIMARY KEY, owner_id INTEGER REFERENCES users(id), name TEXT NOT NULL, query TEXT NOT NULL DEFAULT '',
	  shared INTEGER NOT NULL DEFAULT 0, created_at TEXT NOT NULL,
	  key TEXT NOT NULL DEFAULT '', json TEXT NOT NULL DEFAULT '', params TEXT NOT NULL DEFAULT '',
	  pinned INTEGER NOT NULL DEFAULT 0, system INTEGER NOT NULL DEFAULT 0, position INTEGER NOT NULL DEFAULT 0,
	  version INTEGER NOT NULL DEFAULT 1);
	INSERT INTO saved_views_new(id,owner_id,name,query,shared,created_at,key,params) SELECT id,owner_id,name,query,shared,created_at,'v'||id,query FROM saved_views;
	DROP TABLE saved_views;
	ALTER TABLE saved_views_new RENAME TO saved_views;
	CREATE UNIQUE INDEX saved_views_key ON saved_views(key);
	CREATE INDEX saved_views_owner ON saved_views(owner_id);
	INSERT INTO saved_views(owner_id,name,shared,created_at,key,params,system,position) VALUES
	  (NULL,'Breached',1,'2026-01-01T00:00:00Z','system-breached','sla=breached&status=new,open,pending',1,1),
	  (NULL,'Unassigned',1,'2026-01-01T00:00:00Z','system-unassigned','assignee=none&status=new,open,pending',1,2),
	  (NULL,'Breached and unassigned',1,'2026-01-01T00:00:00Z','system-breached-unassigned','sla=breached&assignee=none&status=new,open,pending',1,3),
	  (NULL,'Pending over 3 days',1,'2026-01-01T00:00:00Z','system-pending-3','status=pending&when=pending3',1,4),
	  (NULL,'My solved this week',1,'2026-01-01T00:00:00Z','system-my-solved','assignee=me&status=solved&when=solvedWeek',1,5);`},
	{Version: 8, Name: "klar_tables", SQL: `
	-- Sessions, idempotency keys and the audit trail are kept by klar-go from here on.
	-- Every audit row is copied with its id; an empty detail becomes the empty object.
	INSERT INTO klar_audit(id,at,user_id,user_name,action,entity,entity_id,summary,detail,idempotency_key)
	  SELECT id,at,user_id,user_name,action,entity,entity_id,summary,CASE WHEN detail='' THEN '{}' ELSE detail END,idempotency_key FROM audit_log;
	DROP TABLE audit_log;
	DROP TABLE sessions;
	DROP TABLE idempotency;
`},
	{Version: 9, Name: "message via and macro, reply drafts", SQL: `
	-- via is empty for older rows: the API reads it as the ticket's channel for a customer
	-- message and "web" for a staff message.
	ALTER TABLE messages ADD COLUMN via TEXT NOT NULL DEFAULT '';
	ALTER TABLE messages ADD COLUMN macro_id INTEGER;
	CREATE TABLE drafts(user_id INTEGER NOT NULL REFERENCES users(id), ticket_id INTEGER NOT NULL REFERENCES tickets(id),
	  body TEXT NOT NULL, internal INTEGER NOT NULL DEFAULT 0, updated_at TEXT NOT NULL, PRIMARY KEY(user_id, ticket_id));`},
	{Version: 10, Name: "ticket followers", SQL: `
	CREATE TABLE ticket_followers(ticket_id INTEGER NOT NULL REFERENCES tickets(id), user_id INTEGER NOT NULL REFERENCES users(id), PRIMARY KEY(ticket_id, user_id));`},
	{Version: 11, Name: "notifications", SQL: `
	-- audit_seq is the audit id the writing transaction will use, so /api/changes can say
	-- that a notification of the caller's is newer than the id the client has seen.
	CREATE TABLE notifications(id INTEGER PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users(id), kind TEXT NOT NULL,
	  ticket_id INTEGER, title TEXT NOT NULL, body TEXT NOT NULL DEFAULT '', at TEXT NOT NULL, audit_seq INTEGER NOT NULL DEFAULT 0,
	  read_at TEXT, dismissed_at TEXT);
	CREATE INDEX notifications_user ON notifications(user_id, id);`},
	{Version: 12, Name: "snooze", SQL: `
	-- snoozed_until is empty when the ticket is not snoozed; a customer message or the
	-- scheduler clears it.
	ALTER TABLE tickets ADD COLUMN snoozed_until TEXT NOT NULL DEFAULT '';
	CREATE INDEX tickets_snoozed ON tickets(snoozed_until) WHERE snoozed_until<>'';`},
	{Version: 13, Name: "search and profile", SQL: `
	-- messages_fts is an external-content FTS5 table over messages.body, kept current by
	-- triggers; the rebuild fills it for rows that exist already.
	CREATE VIRTUAL TABLE messages_fts USING fts5(body, content='messages', content_rowid='id');
	` + ftsTriggers + `
	INSERT INTO messages_fts(messages_fts) VALUES('rebuild');
	ALTER TABLE users ADD COLUMN single_key_shortcuts INTEGER NOT NULL DEFAULT 1;`},
	{Version: 14, Name: "automations and the run log", SQL: `
	CREATE TABLE automations(id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE, description TEXT NOT NULL DEFAULT '',
	  kind TEXT NOT NULL CHECK(kind IN ('trigger','time')), event TEXT NOT NULL DEFAULT '', combinator TEXT NOT NULL DEFAULT 'all' CHECK(combinator IN ('all','any')),
	  conditions TEXT NOT NULL DEFAULT '[]', rule_json TEXT NOT NULL DEFAULT '', position INTEGER NOT NULL DEFAULT 0, active INTEGER NOT NULL DEFAULT 1,
	  run_count INTEGER NOT NULL DEFAULT 0, last_run_at TEXT NOT NULL DEFAULT '', version INTEGER NOT NULL DEFAULT 1);
	CREATE TABLE automation_actions(automation_id INTEGER NOT NULL REFERENCES automations(id) ON DELETE CASCADE, position INTEGER NOT NULL,
	  kind TEXT NOT NULL, value TEXT NOT NULL DEFAULT '', PRIMARY KEY(automation_id, position));
	CREATE TABLE automation_runs(id INTEGER PRIMARY KEY, automation_id INTEGER NOT NULL REFERENCES automations(id) ON DELETE CASCADE,
	  ticket_id INTEGER NOT NULL REFERENCES tickets(id), at TEXT NOT NULL, outcome TEXT NOT NULL CHECK(outcome IN ('applied','skipped','failed')),
	  detail TEXT NOT NULL DEFAULT '', changes TEXT NOT NULL DEFAULT '[]', period_key TEXT NOT NULL,
	  UNIQUE(automation_id, ticket_id, period_key));
	CREATE INDEX automation_runs_auto ON automation_runs(automation_id, id);
	CREATE INDEX automation_runs_ticket ON automation_runs(ticket_id);
	CREATE INDEX automation_runs_at ON automation_runs(at, id);
	CREATE TABLE automation_pass(id INTEGER PRIMARY KEY CHECK(id=1), hour TEXT NOT NULL);`},
	{Version: 15, Name: "notification switches", SQL: `
	-- notification_kinds_off is a JSON array of the kinds the person does not want (S27).
	ALTER TABLE users ADD COLUMN notification_kinds_off TEXT NOT NULL DEFAULT '[]';`},
	{Version: 16, Name: "macros: languages and ordered actions", SQL: `
	-- The English body stays in macros.body (automations read it); macro_bodies holds one row
	-- per language and macro_actions the ordered actions. The older action columns are
	-- copied once and no longer read.
	ALTER TABLE macros ADD COLUMN description TEXT NOT NULL DEFAULT '';
	ALTER TABLE macros ADD COLUMN queue_id INTEGER REFERENCES queues(id);
	ALTER TABLE macros ADD COLUMN active INTEGER NOT NULL DEFAULT 1;
	ALTER TABLE macros ADD COLUMN usage_count INTEGER NOT NULL DEFAULT 0;
	ALTER TABLE macros ADD COLUMN version INTEGER NOT NULL DEFAULT 1;
	CREATE TABLE macro_bodies(macro_id INTEGER NOT NULL REFERENCES macros(id) ON DELETE CASCADE, locale TEXT NOT NULL CHECK(locale IN ('en','nb')),
	  body TEXT NOT NULL, PRIMARY KEY(macro_id, locale));
	CREATE TABLE macro_actions(macro_id INTEGER NOT NULL REFERENCES macros(id) ON DELETE CASCADE, position INTEGER NOT NULL,
	  kind TEXT NOT NULL, value TEXT NOT NULL DEFAULT '', PRIMARY KEY(macro_id, position));
	INSERT INTO macro_bodies(macro_id,locale,body) SELECT id,'en',body FROM macros;
	INSERT INTO macro_actions(macro_id,position,kind,value) SELECT id,0,'setStatus',set_status FROM macros WHERE set_status<>'';
	INSERT INTO macro_actions(macro_id,position,kind,value) SELECT id,1,'setPriority',set_priority FROM macros WHERE set_priority<>'';
	INSERT INTO macro_actions(macro_id,position,kind,value) SELECT id,2,'addTag',add_tag_id FROM macros WHERE add_tag_id IS NOT NULL;
	INSERT INTO macro_actions(macro_id,position,kind,value) SELECT id,3,'assignTo','me' FROM macros WHERE assign_to_me=1;`},
	{Version: 17, Name: "tags: archive and version", SQL: `
	-- An archived tag stays on the tickets that carry it but is not offered for new work (S30).
	ALTER TABLE tags ADD COLUMN archived INTEGER NOT NULL DEFAULT 0;
	ALTER TABLE tags ADD COLUMN version INTEGER NOT NULL DEFAULT 1;`},
	{Version: 18, Name: "assistant proposals", SQL: `
	-- One row per proposal of the simulated assistant (S35). revision is the ticket's version
	-- when it was made; value is what applying it writes (a queue id, a priority, a reason
	-- id, tag ids or the reply text); sources is a JSON list of tickets and the macro.
	CREATE TABLE suggestions(id INTEGER PRIMARY KEY, ticket_id INTEGER NOT NULL REFERENCES tickets(id), revision INTEGER NOT NULL,
	  kind TEXT NOT NULL CHECK(kind IN ('queue','priority','topic','tags','reply')), before TEXT NOT NULL DEFAULT '', after TEXT NOT NULL DEFAULT '',
	  value TEXT NOT NULL DEFAULT '', rationale TEXT NOT NULL DEFAULT '', sources TEXT NOT NULL DEFAULT '[]', created_at TEXT NOT NULL,
	  decided_by INTEGER REFERENCES users(id), approved INTEGER, reason TEXT NOT NULL DEFAULT '', decided_at TEXT NOT NULL DEFAULT '');
	CREATE INDEX suggestions_ticket ON suggestions(ticket_id, id);`},
	{Version: 19, Name: "merge", SQL: `
	-- merged_into_id is set on a merged (closed) ticket; original_ticket_id keeps where a
	-- moved message was written (S31).
	ALTER TABLE tickets ADD COLUMN merged_into_id INTEGER REFERENCES tickets(id);
	ALTER TABLE messages ADD COLUMN original_ticket_id INTEGER;
	CREATE INDEX tickets_merged ON tickets(merged_into_id) WHERE merged_into_id IS NOT NULL;`},
	{Version: 20, Name: "problems and follow-ups", SQL: `
	-- problem_id links an incident to its problem ticket; follow_up_of is the closed ticket a
	-- customer's later message continued (S32). The update links databases made before S32
	-- by the fixture names.
	ALTER TABLE tickets ADD COLUMN problem_id INTEGER REFERENCES tickets(id);
	ALTER TABLE tickets ADD COLUMN follow_up_of INTEGER REFERENCES tickets(id);
	CREATE INDEX tickets_problem ON tickets(problem_id) WHERE problem_id IS NOT NULL;
	CREATE INDEX tickets_follow_up ON tickets(follow_up_of) WHERE follow_up_of IS NOT NULL;
	UPDATE tickets SET problem_id=(SELECT p.id FROM tickets p WHERE p.type='problem' AND p.subject='Webhook deliveries delayed' LIMIT 1)
	  WHERE type='incident' AND subject LIKE 'Webhooks arrive late: %';`},
	{Version: 21, Name: "knowledge base", SQL: `
	-- Categories, articles and revisions (S33). A non-published article is seen only by its
	-- author and by users with kb.publish; ticket_articles counts the tickets that linked
	-- an article (written by S34).
	CREATE TABLE kb_categories(id INTEGER PRIMARY KEY, parent_id INTEGER REFERENCES kb_categories(id), name TEXT NOT NULL, name_nb TEXT NOT NULL,
	  position INTEGER NOT NULL DEFAULT 0, version INTEGER NOT NULL DEFAULT 1);
	CREATE TABLE kb_articles(id INTEGER PRIMARY KEY, category_id INTEGER NOT NULL REFERENCES kb_categories(id), topic_id INTEGER REFERENCES topics(id),
	  title TEXT NOT NULL, slug TEXT NOT NULL UNIQUE, body TEXT NOT NULL, keywords TEXT NOT NULL DEFAULT '',
	  status TEXT NOT NULL CHECK(status IN ('draft','review','published','archived')), locale TEXT NOT NULL CHECK(locale IN ('en','nb')),
	  author_id INTEGER NOT NULL REFERENCES users(id), reviewer_id INTEGER REFERENCES users(id), review_comment TEXT NOT NULL DEFAULT '',
	  published_at TEXT NOT NULL DEFAULT '', updated_at TEXT NOT NULL, version INTEGER NOT NULL DEFAULT 1);
	CREATE INDEX kb_articles_category ON kb_articles(category_id, status);
	CREATE INDEX kb_articles_status ON kb_articles(status, updated_at);
	CREATE INDEX kb_articles_reviewer ON kb_articles(reviewer_id, status);
	CREATE TABLE kb_revisions(id INTEGER PRIMARY KEY, article_id INTEGER NOT NULL REFERENCES kb_articles(id), version INTEGER NOT NULL,
	  title TEXT NOT NULL, body TEXT NOT NULL, author_name TEXT NOT NULL, at TEXT NOT NULL, note TEXT NOT NULL DEFAULT '');
	CREATE INDEX kb_revisions_article ON kb_revisions(article_id, version);
	CREATE TABLE ticket_articles(ticket_id INTEGER NOT NULL REFERENCES tickets(id), article_id INTEGER NOT NULL REFERENCES kb_articles(id),
	  linked_at TEXT NOT NULL, PRIMARY KEY(ticket_id, article_id));`},
	{Version: 22, Name: "article notifications", SQL: `
	ALTER TABLE notifications ADD COLUMN article_id INTEGER REFERENCES kb_articles(id);
	CREATE INDEX ticket_articles_article ON ticket_articles(article_id, linked_at);`},
	{Version: 23, Name: "assistant chat", SQL: `
	CREATE TABLE assist_messages(id INTEGER PRIMARY KEY, ticket_id INTEGER NOT NULL REFERENCES tickets(id), user_id INTEGER NOT NULL REFERENCES users(id),
	  role TEXT NOT NULL, body TEXT NOT NULL, chunks TEXT NOT NULL DEFAULT '[]', intent TEXT NOT NULL DEFAULT '', sources TEXT NOT NULL DEFAULT '[]',
	  stopped INTEGER NOT NULL DEFAULT 0, created_at TEXT NOT NULL);
	CREATE INDEX assist_messages_ticket ON assist_messages(ticket_id, user_id, id);`},
	{Version: 24, Name: "attachments", SQL: `
	-- message_id is NULL while the file waits to be sent; ticket_id is NULL too when it waits
	-- on the new-ticket form (S41). uploaded_by is NULL for a file a customer sent.
	CREATE TABLE attachments(id INTEGER PRIMARY KEY, ticket_id INTEGER REFERENCES tickets(id), message_id INTEGER REFERENCES messages(id),
	  name TEXT NOT NULL, mime TEXT NOT NULL, size INTEGER NOT NULL, bytes BLOB NOT NULL, uploaded_by INTEGER REFERENCES users(id), created_at TEXT NOT NULL);
	CREATE INDEX attachments_ticket ON attachments(ticket_id);
	CREATE INDEX attachments_message ON attachments(message_id) WHERE message_id IS NOT NULL;
	CREATE INDEX attachments_unsent ON attachments(uploaded_by, ticket_id) WHERE message_id IS NULL;`},
	{Version: 25, Name: "indexes measured at the full seed", SQL: `
	-- S43. The two name lists sorted all their rows, counts of tickets included, for one page.
	CREATE INDEX customers_name ON customers(name COLLATE NOCASE);
	CREATE INDEX organisations_name ON organisations(name COLLATE NOCASE);
	-- Everything a report counts, so that a report over two years never reads the tickets.
	CREATE INDEX tickets_report ON tickets(created_at, queue_id, status, priority, channel, topic_id, created_weekday, created_hour, resolved_at,
	  first_responded_at, first_response_breached_at, resolution_breached_at, next_due_at, csat, csat_requested_at, assignee_id, reopen_count, sla_plan_id);
	CREATE INDEX tickets_commented ON tickets(csat_at, id) WHERE csat IS NOT NULL AND csat_comment<>'';
	CREATE INDEX messages_replies ON messages(ticket_id) WHERE author_kind='agent' AND internal=0;
	-- The ticket list in its two time orders, with the queue the visibility rule asks for, in
	-- the place of the indexes that had to look up every skipped row for it.
	CREATE INDEX tickets_created_page ON tickets(created_at, id, queue_id);
	CREATE INDEX tickets_updated_page ON tickets(updated_at, id, queue_id);
	-- An article's row counts its linked tickets: in this order only for the rows of the page.
	CREATE INDEX kb_articles_updated ON kb_articles(updated_at, id);
	DROP INDEX tickets_created; DROP INDEX tickets_created_id; DROP INDEX tickets_updated; DROP INDEX tickets_updated_id;`},
	{Version: 26, Name: "customer surveys", SQL: `
	-- The link with which a customer rates one solved ticket without signing in (X2).
	CREATE TABLE surveys(ticket_id INTEGER PRIMARY KEY REFERENCES tickets(id), token TEXT NOT NULL UNIQUE,
	  created_by INTEGER REFERENCES users(id), created_at TEXT NOT NULL);`},
	{Version: 27, Name: "customer imports", SQL: `
	-- A checked CSV file that waits for a yes (X1). rows is JSON; it is emptied when the
	-- customers are made, and a draft nobody confirms is deleted after a day.
	CREATE TABLE customer_imports(id INTEGER PRIMARY KEY, file_name TEXT NOT NULL, rows TEXT NOT NULL, created_by INTEGER NOT NULL REFERENCES users(id),
	  created_at TEXT NOT NULL, done_at TEXT NOT NULL DEFAULT '');`},
	{Version: 28, Name: "shifts", SQL: `
	-- Who works in a queue and when (X3). A queue's week and one person's shifts are the reads.
	CREATE TABLE shifts(id INTEGER PRIMARY KEY, queue_id INTEGER NOT NULL REFERENCES queues(id), agent_id INTEGER NOT NULL REFERENCES users(id),
	  starts_at TEXT NOT NULL, ends_at TEXT NOT NULL CHECK(ends_at>starts_at), version INTEGER NOT NULL DEFAULT 1);
	CREATE INDEX shifts_queue ON shifts(queue_id,starts_at);
	CREATE INDEX shifts_agent ON shifts(agent_id,starts_at);`},
	{Version: 29, Name: "contact reasons", SQL: `
	-- Contact reasons are edited in the app (X6). words NULL means the words of the seeded reason
	-- that code names (topicDefs); an edit writes its own, one a line.
	ALTER TABLE topics ADD COLUMN archived INTEGER NOT NULL DEFAULT 0;
	ALTER TABLE topics ADD COLUMN version INTEGER NOT NULL DEFAULT 1;
	ALTER TABLE topics ADD COLUMN words TEXT;
	ALTER TABLE topics ADD COLUMN code TEXT NOT NULL DEFAULT '';
	UPDATE topics SET code=name WHERE parent_id IS NOT NULL;`},
	{Version: 30, Name: "public articles", SQL: `
	-- The address at which a customer reads a published article without signing in (help.go).
	ALTER TABLE kb_articles ADD COLUMN share_token TEXT NOT NULL DEFAULT '';
	UPDATE kb_articles SET share_token=lower(hex(randomblob(16)));
	CREATE INDEX kb_articles_share ON kb_articles(share_token);
	CREATE TRIGGER kb_articles_share_ai AFTER INSERT ON kb_articles WHEN new.share_token='' BEGIN
	  UPDATE kb_articles SET share_token=lower(hex(randomblob(16))) WHERE id=new.id;
	END;`},
	{Version: 31, Name: "system lines in Norwegian", SQL: `
	-- The lines the app writes in a conversation (a merge, a follow-up) are kept in both languages.
	ALTER TABLE messages ADD COLUMN body_nb TEXT NOT NULL DEFAULT '';
	UPDATE messages SET body_nb=replace(replace(body,'This ticket was merged into ','Denne saken ble slått sammen med '),' by ',' av ')
	  WHERE author_kind='system' AND author_name='System' AND body LIKE 'This ticket was merged into #% by %.';
	UPDATE messages SET body_nb=replace(replace(body,'Ticket #','Sak #'),' was merged into this ticket by ',' ble slått sammen med denne saken av ')
	  WHERE author_kind='system' AND author_name='System' AND body LIKE 'Ticket #% was merged into this ticket by %.';
	UPDATE messages SET body_nb=replace(replace(body,'Follow-up to ','Oppfølging av '),', which was closed.',', som var lukket.')
	  WHERE author_kind='system' AND author_name='System' AND body LIKE 'Follow-up to #%, which was closed.';
	UPDATE messages SET body_nb=replace(replace(body,'The customer wrote again. Follow-up ticket ','Kunden skrev igjen. Oppfølgingssaken '),' was created.',' ble opprettet.')
	  WHERE author_kind='system' AND author_name='System' AND body LIKE 'The customer wrote again. Follow-up ticket #% was created.';`},
	{Version: 32, Name: "preferences to klar", SQL: `
	-- klar-go keeps the preferences now. A row that is not a JSON object is one no client could read.
	INSERT INTO klar_preferences(user_id,json) SELECT user_id,json FROM preferences
	  WHERE CASE WHEN json_valid(json) THEN json_type(json)='object' AND json<>'{}' ELSE 0 END;
	DROP TABLE preferences;`},
}

// ftsTriggers keep messages_fts in step with messages.
const ftsTriggers = `
	CREATE TRIGGER messages_fts_ai AFTER INSERT ON messages BEGIN
	  INSERT INTO messages_fts(rowid, body) VALUES (new.id, new.body);
	END;
	CREATE TRIGGER messages_fts_ad AFTER DELETE ON messages BEGIN
	  INSERT INTO messages_fts(messages_fts, rowid, body) VALUES ('delete', old.id, old.body);
	END;
	CREATE TRIGGER messages_fts_au AFTER UPDATE OF body ON messages BEGIN
	  INSERT INTO messages_fts(messages_fts, rowid, body) VALUES ('delete', old.id, old.body);
	  INSERT INTO messages_fts(rowid, body) VALUES (new.id, new.body);
	END;`

// deferFts drops the triggers for a bulk load and returns the function that creates them
// again and rebuilds the index once over the finished rows.
func deferFts(db DB) (func() error, error) {
	for _, t := range []string{"ai", "ad", "au"} {
		if _, err := db.Exec(`DROP TRIGGER messages_fts_` + t); err != nil {
			return nil, err
		}
	}
	return func() error {
		if _, err := db.Exec(ftsTriggers); err != nil {
			return err
		}
		_, err := db.Exec(`INSERT INTO messages_fts(messages_fts) VALUES('rebuild')`)
		return err
	}, nil
}

func (s *Store) empty() (bool, error) {
	var n int
	err := s.db.QueryRow(`SELECT COUNT(*) FROM users`).Scan(&n)
	return n == 0, err
}

// placeholders returns "?,?,?" for n values.
func placeholders(n int) string {
	return strings.TrimSuffix(strings.Repeat("?,", n), ",")
}
