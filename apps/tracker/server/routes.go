package main

import (
	"net/http"
)

// route is one row of the route table. Every route names the permission it needs (a short list
// when more than one will do); nothing registers without one, and no handler compares roles.
//
//	read:  a GET for a signed-in user who holds a permission; a list also has a rule for its query
//	write: a POST, PUT, PATCH or DELETE with an Idempotency-Key, one transaction and an audit row
//	raw:   a handler that does its own checks (sign-in, sign-out, health, demo users)
type route struct {
	kind            string // "read", "write" or "raw"
	method, pattern string
	permissions     []string
	rule            *listRule
	read            func(*Ctx) (any, error)
	write           func(*Ctx) (int, any, error)
	raw             http.HandlerFunc
	demoOnly        bool
}

// health needs no session. It runs SELECT 1 and says which migration the database is at.
func (s *Server) health(w http.ResponseWriter, r *http.Request) {
	var one int
	if err := s.store.db.QueryRow(`SELECT 1`).Scan(&one); err != nil {
		respondError(w, r, err)
		return
	}
	respond(w, 200, map[string]any{"status": "ok", "app": "tracker", "schema": s.store.schemaVersion()})
}

// unknownAPI answers every /api/ path that no route matches with a JSON 404.
func (s *Server) unknownAPI(w http.ResponseWriter, r *http.Request) {
	respondError(w, r, fail(404, "notFound", sayFor(r, "There is no such API route.", "Det finnes ingen slik API-rute.")))
}

func perms(list ...string) []string { return list }

func read(pattern string, permission []string, h func(*Ctx) (any, error)) route {
	return route{kind: "read", method: "GET", pattern: pattern, permissions: permission, read: h}
}

func readList(pattern string, permission []string, rule *listRule, h func(*Ctx) (any, error)) route {
	rt := read(pattern, permission, h)
	rt.rule = rule
	return rt
}

func write(method, pattern string, permission []string, h func(*Ctx) (int, any, error)) route {
	return route{kind: "write", method: method, pattern: pattern, permissions: permission, write: h}
}

func raw(method, pattern string, h http.HandlerFunc) route {
	return route{kind: "raw", method: method, pattern: pattern, raw: h}
}

var (
	issueRule = &listRule{sorts: issueSorts, filters: map[string][]string{
		"project": nil, "status": nil, "type": issueTypes, "priority": {"low", "medium", "high", "urgent"},
		"assignee": nil, "sprint": nil, "label": nil, "parent": nil, "open": {"1", "0", "true", "false"}, "overdue": {"1", "0", "true", "false"},
	}}
	sprintRule   = &listRule{filters: map[string][]string{"project": nil, "state": {"planned", "active", "closed"}}}
	auditRule    = &listRule{sorts: auditSorts, filters: map[string][]string{"entity": nil, "action": nil, "user": nil}}
	activityRule = &listRule{filters: map[string][]string{"project": nil, "actor": nil, "kind": nil}}
	plainRule    = &listRule{filters: map[string][]string{}}
)

// routeTable is the only list of API routes.
func (s *Server) routeTable() []route {
	readIssues := perms("issue.read")
	reports := perms("report.read")
	demo := raw("GET", "/api/demo-users", s.demoUsers)
	demo.demoOnly = true
	switchDemo := raw("POST", "/api/demo-session", s.demoSession)
	switchDemo.demoOnly = true

	return []route{
		raw("POST", "/api/session", s.signIn),
		raw("DELETE", "/api/session", s.signOut),
		raw("GET", "/api/health", s.health),
		demo,
		switchDemo,
		read("/api/session", perms(signedIn), s.getSession),
		write("PUT", "/api/preferences", perms(signedIn), s.putPreferences),

		read("/api/users", readIssues, s.listUsers),
		read("/api/projects", readIssues, s.listProjects),
		read("/api/projects/{id}", readIssues, s.getProject),
		write("POST", "/api/projects", perms("project.create"), s.createProject),
		write("PUT", "/api/projects/{id}", perms("project.manage"), s.updateProject),
		write("PUT", "/api/projects/{id}/workflow", perms("workflow.manage"), s.putWorkflow),
		write("PUT", "/api/projects/{id}/members", perms("project.manage"), s.putMembers),
		write("POST", "/api/projects/{id}/labels", perms("project.manage"), s.createLabel),
		write("DELETE", "/api/labels/{id}", perms("project.manage"), s.deleteLabel),
		read("/api/labels", readIssues, s.listLabels),

		readList("/api/issues", readIssues, issueRule, s.listIssues),
		read("/api/issues/{id}", readIssues, s.getIssue),
		read("/api/issue-keys/{key}", readIssues, s.getIssueByKey),
		readList("/api/issues/{id}/comments", readIssues, plainRule, s.listComments),
		readList("/api/issues/{id}/activity", readIssues, plainRule, s.issueActivity),
		write("POST", "/api/issues", perms("issue.create"), s.createIssue),
		write("PUT", "/api/issues/{id}", perms("issue.edit", "issue.editOwn"), s.updateIssue),
		write("DELETE", "/api/issues/{id}", perms("issue.delete"), s.deleteIssue),
		write("POST", "/api/issues/bulk", perms("issue.bulk"), s.bulkUpdate),
		write("POST", "/api/issues/{id}/comments", perms("issue.comment"), s.addComment),
		readList("/api/activity", reports, activityRule, s.workspaceActivity),

		readList("/api/sprints", readIssues, sprintRule, s.listSprints),
		read("/api/sprints/{id}", readIssues, s.getSprint),
		write("POST", "/api/sprints", perms("sprint.manage"), s.createSprint),
		write("PUT", "/api/sprints/{id}", perms("sprint.manage"), s.updateSprint),
		write("POST", "/api/sprints/{id}/start", perms("sprint.manage"), s.startSprint),
		write("POST", "/api/sprints/{id}/close", perms("sprint.manage"), s.closeSprint),

		read("/api/saved-views", readIssues, s.listViews),
		write("POST", "/api/saved-views", perms("view.save"), s.createView),
		write("DELETE", "/api/saved-views/{id}", perms("view.save"), s.deleteView),

		read("/api/dashboard", reports, s.dashboard),
		read("/api/sprints/{id}/burndown", reports, s.burndown),
		read("/api/board", readIssues, s.board),
		read("/api/roadmap", reports, s.roadmap),
		read("/api/search", readIssues, s.search),
		readList("/api/audit", perms("audit.read"), auditRule, s.listAudit),
	}
}

// routes registers the table on the mux. This is the only place that calls the mux.
func (s *Server) routes() {
	for _, rt := range s.routeTable() {
		if rt.demoOnly && !s.demo {
			continue
		}
		pattern := rt.method + " " + rt.pattern
		switch rt.kind {
		case "read":
			s.mux.HandleFunc(pattern, s.readHandler(rt.permissions, rt.rule, rt.read))
		case "write":
			s.mux.HandleFunc(pattern, s.writeHandler(rt.permissions, rt.write))
		default:
			s.mux.HandleFunc(pattern, rt.raw)
		}
	}
	s.mux.HandleFunc("/api/", s.unknownAPI)
}
