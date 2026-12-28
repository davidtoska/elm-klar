package main

import (
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// migrations are applied in order by klar and recorded in schema_migrations. Never edit an
// applied one; append a new migration instead.
var migrations = []klar.Migration{
	// 1: identity
	{Version: 1, Name: "identity", SQL: `CREATE TABLE workspaces(id INTEGER PRIMARY KEY, name TEXT NOT NULL);
CREATE TABLE users(id INTEGER PRIMARY KEY, workspace INTEGER NOT NULL REFERENCES workspaces(id), email TEXT NOT NULL UNIQUE, name TEXT NOT NULL, role TEXT NOT NULL CHECK(role IN('viewer','member','admin')), salt TEXT NOT NULL DEFAULT '', password_hash TEXT NOT NULL DEFAULT '', active INTEGER NOT NULL DEFAULT 1);
CREATE TABLE sessions(token_hash TEXT PRIMARY KEY, user INTEGER NOT NULL REFERENCES users(id), created_at TEXT NOT NULL, expires_at TEXT NOT NULL);
CREATE TABLE preferences(user INTEGER PRIMARY KEY REFERENCES users(id), locale TEXT NOT NULL DEFAULT 'en', theme TEXT NOT NULL DEFAULT 'light', density TEXT NOT NULL DEFAULT 'comfortable');`},
	// 2: projects and issues
	{Version: 2, Name: "projects_issues", SQL: `CREATE TABLE projects(id INTEGER PRIMARY KEY, workspace INTEGER NOT NULL REFERENCES workspaces(id), key TEXT NOT NULL UNIQUE, name TEXT NOT NULL, description TEXT NOT NULL DEFAULT '', lead INTEGER REFERENCES users(id), next_number INTEGER NOT NULL DEFAULT 1, archived INTEGER NOT NULL DEFAULT 0, created_at TEXT NOT NULL);
CREATE TABLE project_members(project INTEGER NOT NULL REFERENCES projects(id), user INTEGER NOT NULL REFERENCES users(id), PRIMARY KEY(project,user));
CREATE TABLE workflow_statuses(project INTEGER NOT NULL REFERENCES projects(id), key TEXT NOT NULL, name TEXT NOT NULL, category TEXT NOT NULL CHECK(category IN('todo','doing','done')), position INTEGER NOT NULL, PRIMARY KEY(project,key));
CREATE TABLE sprints(id INTEGER PRIMARY KEY, project INTEGER NOT NULL REFERENCES projects(id), name TEXT NOT NULL, goal TEXT NOT NULL DEFAULT '', state TEXT NOT NULL CHECK(state IN('planned','active','closed')), start_date TEXT NOT NULL, end_date TEXT NOT NULL, capacity INTEGER NOT NULL DEFAULT 0, created_at TEXT NOT NULL);
CREATE UNIQUE INDEX sprints_one_active ON sprints(project) WHERE state='active';
CREATE TABLE labels(id INTEGER PRIMARY KEY, project INTEGER NOT NULL REFERENCES projects(id), name TEXT NOT NULL, color TEXT NOT NULL, UNIQUE(project,name));
CREATE TABLE issues(id INTEGER PRIMARY KEY, project INTEGER NOT NULL REFERENCES projects(id), number INTEGER NOT NULL, type TEXT NOT NULL CHECK(type IN('epic','story','task','bug')), title TEXT NOT NULL, description TEXT NOT NULL DEFAULT '', status TEXT NOT NULL, priority INTEGER NOT NULL CHECK(priority BETWEEN 1 AND 4), estimate INTEGER NOT NULL DEFAULT 0, assignee INTEGER REFERENCES users(id), reporter INTEGER NOT NULL REFERENCES users(id), sprint INTEGER REFERENCES sprints(id), parent INTEGER REFERENCES issues(id), start_date TEXT NOT NULL DEFAULT '', due_date TEXT NOT NULL DEFAULT '', version INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL, updated_at TEXT NOT NULL, UNIQUE(project,number));
CREATE INDEX issues_project_status ON issues(project,status);
CREATE INDEX issues_assignee ON issues(assignee,status);
CREATE INDEX issues_sprint ON issues(sprint);
CREATE INDEX issues_parent ON issues(parent);
CREATE INDEX issues_updated ON issues(updated_at);
CREATE TABLE issue_labels(issue INTEGER NOT NULL REFERENCES issues(id) ON DELETE CASCADE, label INTEGER NOT NULL REFERENCES labels(id), PRIMARY KEY(issue,label));
CREATE INDEX issue_labels_label ON issue_labels(label);`},
	// 3: discussion, history, views
	{Version: 3, Name: "discussion_history_views", SQL: `CREATE TABLE comments(id INTEGER PRIMARY KEY, issue INTEGER NOT NULL REFERENCES issues(id) ON DELETE CASCADE, author INTEGER NOT NULL REFERENCES users(id), body TEXT NOT NULL, created_at TEXT NOT NULL);
CREATE INDEX comments_issue ON comments(issue,id);
CREATE TABLE activity(id INTEGER PRIMARY KEY, issue INTEGER NOT NULL REFERENCES issues(id) ON DELETE CASCADE, actor INTEGER NOT NULL REFERENCES users(id), kind TEXT NOT NULL, field TEXT NOT NULL DEFAULT '', old_value TEXT NOT NULL DEFAULT '', new_value TEXT NOT NULL DEFAULT '', at TEXT NOT NULL);
CREATE INDEX activity_issue ON activity(issue,id);
CREATE INDEX activity_at ON activity(at);
CREATE TABLE saved_views(id INTEGER PRIMARY KEY, user INTEGER NOT NULL REFERENCES users(id), project INTEGER REFERENCES projects(id), name TEXT NOT NULL, filters TEXT NOT NULL CHECK(json_valid(filters)), shared INTEGER NOT NULL DEFAULT 0, created_at TEXT NOT NULL);`},
	// 4: audit and idempotency
	{Version: 4, Name: "audit_idempotency", SQL: `CREATE TABLE audit(id INTEGER PRIMARY KEY, at TEXT NOT NULL, user INTEGER, method TEXT NOT NULL, path TEXT NOT NULL, action TEXT NOT NULL, entity TEXT NOT NULL, entity_id INTEGER NOT NULL DEFAULT 0, summary TEXT NOT NULL, idempotency_key TEXT NOT NULL DEFAULT '');
CREATE INDEX audit_at ON audit(id);
CREATE INDEX audit_entity ON audit(entity,entity_id);
CREATE TABLE idempotency(user INTEGER NOT NULL, key TEXT NOT NULL, method TEXT NOT NULL, path TEXT NOT NULL, request_hash TEXT NOT NULL, status INTEGER NOT NULL, body TEXT NOT NULL, at TEXT NOT NULL, PRIMARY KEY(user,key));`},
	// 5: five roles, people's profile columns, preferences as one JSON object, audit_log, meta.
	// The old role column (viewer, member, admin) is copied into the new one and dropped.
	{Version: 5, Name: "five_roles", SQL: `ALTER TABLE users ADD COLUMN title TEXT NOT NULL DEFAULT '';
ALTER TABLE users ADD COLUMN color TEXT NOT NULL DEFAULT '';
ALTER TABLE users ADD COLUMN version INTEGER NOT NULL DEFAULT 1;
ALTER TABLE users ADD COLUMN deactivated_at TEXT;
ALTER TABLE users ADD COLUMN access TEXT NOT NULL DEFAULT 'member' CHECK(access IN('guest','viewer','member','lead','admin'));
UPDATE users SET access=CASE role WHEN 'admin' THEN 'admin' WHEN 'viewer' THEN 'viewer' ELSE 'member' END;
ALTER TABLE users DROP COLUMN role;
ALTER TABLE users RENAME COLUMN access TO role;
ALTER TABLE preferences ADD COLUMN json TEXT NOT NULL DEFAULT '{}';
UPDATE preferences SET json=json_object('locale',locale,'mode',theme,'density',density);
ALTER TABLE audit RENAME TO audit_log;
ALTER TABLE audit_log ADD COLUMN user_name TEXT NOT NULL DEFAULT '';
ALTER TABLE audit_log ADD COLUMN detail TEXT NOT NULL DEFAULT '';
UPDATE audit_log SET user_name=COALESCE((SELECT name FROM users WHERE users.id=audit_log.user),'');
CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);`},
	// 6: the password in one column, pbkdf2$<rounds>$<salt hex>$<key hex>. The old salt was used
	// as the bytes of its own text, so its hex is what the new format stores; old hashes still verify.
	{Version: 6, Name: "password_column", SQL: `UPDATE users SET password_hash='pbkdf2$'||substr(password_hash,1,instr(password_hash,'$')-1)||'$'||lower(hex(salt))||'$'||substr(password_hash,instr(password_hash,'$')+1) WHERE password_hash<>'' AND password_hash NOT LIKE 'pbkdf2$%';
ALTER TABLE users DROP COLUMN salt;`},
	// 7: the domain around projects: visibility, template, workflow mode, leads, WIP limits, resolutions,
	// the initial status and the transition table. Backfills come from the rows that exist.
	{Version: 7, Name: "project_domain", SQL: `ALTER TABLE projects ADD COLUMN visibility TEXT NOT NULL DEFAULT 'workspace' CHECK(visibility IN('workspace','private'));
ALTER TABLE projects ADD COLUMN template TEXT NOT NULL DEFAULT 'simple';
ALTER TABLE projects ADD COLUMN workflow_mode TEXT NOT NULL DEFAULT 'free' CHECK(workflow_mode IN('free','strict'));
ALTER TABLE projects ADD COLUMN color TEXT NOT NULL DEFAULT '';
ALTER TABLE projects ADD COLUMN version INTEGER NOT NULL DEFAULT 1;
ALTER TABLE project_members ADD COLUMN is_lead INTEGER NOT NULL DEFAULT 0;
ALTER TABLE workflow_statuses ADD COLUMN wip_limit INTEGER CHECK(wip_limit IS NULL OR wip_limit BETWEEN 1 AND 50);
ALTER TABLE workflow_statuses ADD COLUMN resolution TEXT NOT NULL DEFAULT '';
ALTER TABLE workflow_statuses ADD COLUMN is_initial INTEGER NOT NULL DEFAULT 0;
CREATE TABLE workflow_transitions(project INTEGER NOT NULL REFERENCES projects(id) ON DELETE CASCADE, from_status TEXT NOT NULL, to_status TEXT NOT NULL, name TEXT NOT NULL, position INTEGER NOT NULL DEFAULT 0, PRIMARY KEY(project,from_status,to_status));
CREATE UNIQUE INDEX workflow_transitions_name ON workflow_transitions(project,from_status,name);
ALTER TABLE users ADD COLUMN current_project INTEGER REFERENCES projects(id);
` + derivedProjectColumns},
	// 8: releases first, then the issue columns and the partial indexes (every one `_live`).
	{Version: 8, Name: "issue_columns", SQL: `CREATE TABLE releases(id INTEGER PRIMARY KEY, project INTEGER NOT NULL REFERENCES projects(id), name TEXT NOT NULL, state TEXT NOT NULL DEFAULT 'planned' CHECK(state IN('planned','released','archived')), target_date TEXT NOT NULL DEFAULT '', released_at TEXT NOT NULL DEFAULT '', notes TEXT NOT NULL DEFAULT '', version INTEGER NOT NULL DEFAULT 1, UNIQUE(project,name));
DROP INDEX issues_project_status;
DROP INDEX issues_assignee;
DROP INDEX issues_sprint;
DROP INDEX issues_parent;
DROP INDEX issues_updated;
ALTER TABLE issues ADD COLUMN rank INTEGER NOT NULL DEFAULT 0;
ALTER TABLE issues ADD COLUMN resolution TEXT NOT NULL DEFAULT '';
ALTER TABLE issues ADD COLUMN has_estimate INTEGER NOT NULL DEFAULT 0;
ALTER TABLE issues ADD COLUMN triaged_at TEXT NOT NULL DEFAULT '';
ALTER TABLE issues ADD COLUMN started_at TEXT NOT NULL DEFAULT '';
ALTER TABLE issues ADD COLUMN closed_at TEXT NOT NULL DEFAULT '';
ALTER TABLE issues ADD COLUMN deleted_at TEXT NOT NULL DEFAULT '';
ALTER TABLE issues ADD COLUMN deleted_by INTEGER REFERENCES users(id);
ALTER TABLE issues ADD COLUMN release INTEGER REFERENCES releases(id);
ALTER TABLE issues ADD COLUMN comment_count INTEGER NOT NULL DEFAULT 0;
ALTER TABLE comments ADD COLUMN parent INTEGER REFERENCES comments(id);
ALTER TABLE comments ADD COLUMN edited_at TEXT NOT NULL DEFAULT '';
ALTER TABLE comments ADD COLUMN deleted_at TEXT NOT NULL DEFAULT '';
ALTER TABLE comments ADD COLUMN version INTEGER NOT NULL DEFAULT 1;
ALTER TABLE activity ADD COLUMN version_after INTEGER NOT NULL DEFAULT 0;
ALTER TABLE activity ADD COLUMN bulk_op INTEGER NOT NULL DEFAULT 0;
CREATE INDEX issues_updated_live ON issues(updated_at, id) WHERE deleted_at = '';
CREATE INDEX issues_rank_live ON issues(project, rank) WHERE deleted_at = '';
CREATE INDEX issues_status_live ON issues(project, status) WHERE deleted_at = '';
CREATE INDEX issues_assignee_live ON issues(assignee, status) WHERE deleted_at = '';
CREATE INDEX issues_sprint_live ON issues(sprint) WHERE deleted_at = '';
CREATE INDEX issues_parent_live ON issues(parent) WHERE deleted_at = '';
CREATE INDEX issues_reporter_live ON issues(reporter) WHERE deleted_at = '';
CREATE INDEX issues_due_live ON issues(due_date) WHERE deleted_at = '';
CREATE INDEX issues_untriaged_live ON issues(project, created_at) WHERE deleted_at = '' AND triaged_at = '';
CREATE INDEX issues_trash ON issues(deleted_at) WHERE deleted_at <> '';
` + derivedIssueColumns},
	// 9: links, watchers, sprint membership over time, the daily counters, per-person capacity.
	{Version: 9, Name: "links_watchers_sprints", SQL: `CREATE TABLE issue_links(id INTEGER PRIMARY KEY, source INTEGER NOT NULL REFERENCES issues(id) ON DELETE CASCADE, target INTEGER NOT NULL REFERENCES issues(id) ON DELETE CASCADE, kind TEXT NOT NULL CHECK(kind IN('blocks','duplicates','relates')), created_by INTEGER NOT NULL REFERENCES users(id), created_at TEXT NOT NULL, UNIQUE(source,target,kind));
CREATE INDEX issue_links_target ON issue_links(target);
CREATE TABLE watchers(issue INTEGER NOT NULL REFERENCES issues(id) ON DELETE CASCADE, user INTEGER NOT NULL REFERENCES users(id), PRIMARY KEY(issue,user));
CREATE INDEX watchers_user ON watchers(user);
CREATE TABLE sprint_issues(sprint INTEGER NOT NULL REFERENCES sprints(id) ON DELETE CASCADE, issue INTEGER NOT NULL REFERENCES issues(id) ON DELETE CASCADE, added_at TEXT NOT NULL, removed_at TEXT NOT NULL DEFAULT '', committed INTEGER NOT NULL DEFAULT 0, outcome TEXT NOT NULL DEFAULT '' CHECK(outcome IN('','completed','carried','removed')), points_at_start INTEGER NOT NULL DEFAULT 0, points_at_end INTEGER NOT NULL DEFAULT 0, PRIMARY KEY(sprint,issue));
CREATE INDEX sprint_issues_issue ON sprint_issues(issue);
CREATE TABLE sprint_days(sprint INTEGER NOT NULL REFERENCES sprints(id) ON DELETE CASCADE, day TEXT NOT NULL, remaining INTEGER NOT NULL, completed INTEGER NOT NULL, scope INTEGER NOT NULL, open_issues INTEGER NOT NULL, PRIMARY KEY(sprint,day));
CREATE TABLE project_days(project INTEGER NOT NULL REFERENCES projects(id) ON DELETE CASCADE, day TEXT NOT NULL, todo INTEGER NOT NULL, doing INTEGER NOT NULL, done INTEGER NOT NULL, created INTEGER NOT NULL, closed INTEGER NOT NULL, PRIMARY KEY(project,day));
CREATE TABLE sprint_capacity(sprint INTEGER NOT NULL REFERENCES sprints(id) ON DELETE CASCADE, user INTEGER NOT NULL REFERENCES users(id), points INTEGER NOT NULL, PRIMARY KEY(sprint,user));
ALTER TABLE sprints ADD COLUMN version INTEGER NOT NULL DEFAULT 1;
ALTER TABLE sprints ADD COLUMN started_at TEXT NOT NULL DEFAULT '';
ALTER TABLE sprints ADD COLUMN closed_at TEXT NOT NULL DEFAULT '';
ALTER TABLE sprints ADD COLUMN committed_points INTEGER NOT NULL DEFAULT 0;
ALTER TABLE sprints ADD COLUMN committed_issues INTEGER NOT NULL DEFAULT 0;
ALTER TABLE sprints ADD COLUMN completed_points INTEGER NOT NULL DEFAULT 0;`},
	// 10: notifications, bulk operations, and the saved views' new shape (filters becomes json).
	{Version: 10, Name: "notifications_bulk", SQL: `CREATE TABLE notifications(id INTEGER PRIMARY KEY, user INTEGER NOT NULL REFERENCES users(id), kind TEXT NOT NULL, issue INTEGER REFERENCES issues(id) ON DELETE CASCADE, actor INTEGER REFERENCES users(id), title TEXT NOT NULL DEFAULT '', body TEXT NOT NULL DEFAULT '', at TEXT NOT NULL, read_at TEXT NOT NULL DEFAULT '', dismissed_at TEXT NOT NULL DEFAULT '');
CREATE INDEX notifications_user ON notifications(user, id);
CREATE INDEX notifications_user_issue ON notifications(user, issue);
CREATE TABLE notification_settings(user INTEGER NOT NULL REFERENCES users(id), kind TEXT NOT NULL, enabled INTEGER NOT NULL DEFAULT 1, PRIMARY KEY(user,kind));
CREATE TABLE bulk_ops(id INTEGER PRIMARY KEY, user INTEGER NOT NULL REFERENCES users(id), at TEXT NOT NULL, action TEXT NOT NULL, count INTEGER NOT NULL DEFAULT 0, changes TEXT NOT NULL DEFAULT '[]', skipped TEXT NOT NULL DEFAULT '[]', undone_at TEXT NOT NULL DEFAULT '');
ALTER TABLE saved_views ADD COLUMN scope TEXT NOT NULL DEFAULT 'issues';
ALTER TABLE saved_views ADD COLUMN json TEXT NOT NULL DEFAULT '{}' CHECK(json_valid(json));
ALTER TABLE saved_views ADD COLUMN position INTEGER NOT NULL DEFAULT 0;
ALTER TABLE saved_views ADD COLUMN version INTEGER NOT NULL DEFAULT 1;
UPDATE saved_views SET json=filters;
ALTER TABLE saved_views DROP COLUMN filters;
CREATE INDEX audit_log_entity ON audit_log(entity, entity_id);
CREATE INDEX audit_log_at ON audit_log(at, id);`},
	// 11: sessions, idempotency keys and the audit trail are kept by klar-go from here on. The
	// audit rows are copied (the request's method and path go into the detail, where the audit list
	// reads them), then the three old tables go.
	{Version: 11, Name: "klar_tables", SQL: `
INSERT INTO klar_audit(id,at,user_id,user_name,action,entity,entity_id,summary,detail,idempotency_key)
  SELECT id,at,user,user_name,action,entity,entity_id,summary,
         json_object('method',method,'path',path),idempotency_key FROM audit_log;
INSERT INTO klar_sessions(token_hash,user_id,created_at,expires_at)
  SELECT token_hash,user,created_at,expires_at FROM sessions;
INSERT INTO klar_idempotency(user_id,key,method,path,body_hash,status,body,at)
  SELECT user,key,method,path,request_hash,status,body,at FROM idempotency;
DROP TABLE audit_log;
DROP TABLE sessions;
DROP TABLE idempotency;
`},
	// 12: files on an issue. The bytes lie here so that they follow the issue in one transaction.
	{Version: 12, Name: "attachments", SQL: `CREATE TABLE attachments(id INTEGER PRIMARY KEY, issue INTEGER NOT NULL REFERENCES issues(id) ON DELETE CASCADE, name TEXT NOT NULL, mime TEXT NOT NULL, size INTEGER NOT NULL, bytes BLOB NOT NULL, created_by INTEGER NOT NULL REFERENCES users(id), created_at TEXT NOT NULL, deleted_at TEXT NOT NULL DEFAULT '');
CREATE INDEX attachments_issue ON attachments(issue, id);`},
	// 13: full-text search. The two tables read their text from issues and comments; the triggers keep
	// them in step with every write.
	{Version: 13, Name: "full_text", SQL: `CREATE VIRTUAL TABLE issue_fts USING fts5(title, description, content='issues', content_rowid='id', tokenize='unicode61 remove_diacritics 2', prefix='2 3');
CREATE VIRTUAL TABLE comment_fts USING fts5(body, content='comments', content_rowid='id', tokenize='unicode61 remove_diacritics 2', prefix='2 3');
CREATE TRIGGER issue_fts_insert AFTER INSERT ON issues BEGIN INSERT INTO issue_fts(rowid,title,description) VALUES(new.id,new.title,new.description); END;
CREATE TRIGGER issue_fts_delete AFTER DELETE ON issues BEGIN INSERT INTO issue_fts(issue_fts,rowid,title,description) VALUES('delete',old.id,old.title,old.description); END;
CREATE TRIGGER issue_fts_update AFTER UPDATE OF title,description ON issues WHEN old.title<>new.title OR old.description<>new.description BEGIN INSERT INTO issue_fts(issue_fts,rowid,title,description) VALUES('delete',old.id,old.title,old.description); INSERT INTO issue_fts(rowid,title,description) VALUES(new.id,new.title,new.description); END;
CREATE TRIGGER comment_fts_insert AFTER INSERT ON comments BEGIN INSERT INTO comment_fts(rowid,body) VALUES(new.id,new.body); END;
CREATE TRIGGER comment_fts_delete AFTER DELETE ON comments BEGIN INSERT INTO comment_fts(comment_fts,rowid,body) VALUES('delete',old.id,old.body); END;
CREATE TRIGGER comment_fts_update AFTER UPDATE OF body ON comments WHEN old.body<>new.body BEGIN INSERT INTO comment_fts(comment_fts,rowid,body) VALUES('delete',old.id,old.body); INSERT INTO comment_fts(rowid,body) VALUES(new.id,new.body); END;
INSERT INTO issue_fts(issue_fts) VALUES('rebuild');
INSERT INTO comment_fts(comment_fts) VALUES('rebuild');`},
	// 14: a CSV file that waits to become issues. The cells lie here as the file had them; an import takes
	// them away again and keeps the line that says what became of the file.
	{Version: 14, Name: "imports", SQL: `CREATE TABLE imports(id INTEGER PRIMARY KEY, project INTEGER NOT NULL REFERENCES projects(id), user INTEGER NOT NULL REFERENCES users(id), file_name TEXT NOT NULL, columns TEXT NOT NULL, mapping TEXT NOT NULL, cells TEXT NOT NULL, state TEXT NOT NULL DEFAULT 'open' CHECK(state IN('open','done')), created INTEGER NOT NULL DEFAULT 0, created_at TEXT NOT NULL, done_at TEXT NOT NULL DEFAULT '');
CREATE INDEX imports_open ON imports(state, created_at);`},
	// 15: indexes as measured at the full seed: the issue list and the activity feed read their order,
	// their scope and their count from one index, and a release finds its issues.
	{Version: 15, Name: "list_indexes", SQL: `DROP INDEX issues_updated_live;
CREATE INDEX issues_updated_live ON issues(updated_at, id, project) WHERE deleted_at = '';
DROP INDEX activity_at;
CREATE INDEX activity_at ON activity(at, id, issue);
CREATE INDEX issues_release_live ON issues(release) WHERE deleted_at = '' AND release IS NOT NULL;
CREATE INDEX issues_epics_live ON issues(project) WHERE deleted_at = '' AND type = 'epic';
CREATE INDEX issues_estimate_live ON issues(project, estimate) WHERE deleted_at='' AND has_estimate=1 AND type<>'epic';`},
	// 16: klar keeps the preferences now. A row that is not a JSON object is one no client could read; the
	// columns locale, theme and density went into json with migration 5.
	{Version: 16, Name: "preferences_to_klar", SQL: `INSERT INTO klar_preferences(user_id,json) SELECT user,json FROM preferences
  WHERE CASE WHEN json_valid(json) THEN json_type(json)='object' AND json<>'{}' ELSE 0 END;
DROP TABLE preferences;`},
}

// derivedProjectColumns and derivedIssueColumns fill the columns that follow from other columns.
// They are idempotent, so the migrations use them for old rows and the code runs them again after
// anything that inserts a project, a status or an issue without these columns (finishRows).
const derivedProjectColumns = `INSERT OR IGNORE INTO project_members(project,user) SELECT id,lead FROM projects WHERE lead IS NOT NULL;
UPDATE project_members SET is_lead=1 WHERE user=(SELECT lead FROM projects WHERE projects.id=project_members.project);
UPDATE workflow_statuses SET resolution='done' WHERE category='done' AND resolution='';
UPDATE workflow_statuses SET is_initial=1 WHERE key=(SELECT w.key FROM workflow_statuses w WHERE w.project=workflow_statuses.project ORDER BY w.position, w.key LIMIT 1) AND NOT EXISTS(SELECT 1 FROM workflow_statuses x WHERE x.project=workflow_statuses.project AND x.is_initial=1);
`

// derivedIssueColumns (the idempotent backfills of the issue columns) lives in issue_write.go.

// finishRows runs the idempotent backfills for rows made by code that predates the new columns.
func finishRows(db DB) error {
	_, err := db.Exec(derivedProjectColumns + derivedIssueColumns)
	return err
}

// finishProject does the same for the small tables a project write touches.
func finishProject(db DB) error {
	_, err := db.Exec(derivedProjectColumns)
	return err
}

// placeholders returns "?,?,?" for n values.
func placeholders(n int) string {
	if n <= 0 {
		return ""
	}
	return strings.TrimSuffix(strings.Repeat("?,", n), ",")
}

func (s *Store) schemaVersion() int {
	var v int
	_ = s.db.QueryRow(`SELECT COALESCE(MAX(version),0) FROM schema_migrations`).Scan(&v)
	return v
}
