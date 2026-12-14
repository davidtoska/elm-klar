package main

import (
	"net/http"
	"time"
)

// route is one row of the route table. Exactly one of read, write and raw is set.
//
//	read:  a GET for a signed-in user whose role is at least min
//	write: a POST, PUT or DELETE with role min, an Idempotency-Key, one transaction and an audit row
//	raw:   a handler that does its own checks (sign-in, sign-out, health, demo users)
type route struct {
	method, pattern string
	min             string
	read            func(*Ctx) (any, error)
	write           func(*Ctx) (int, any, error)
	raw             http.HandlerFunc
	demoOnly        bool
}

func (s *Server) health(w http.ResponseWriter, r *http.Request) {
	respond(w, 200, map[string]any{"ok": true, "schema": s.store.schemaVersion(), "time": time.Now().UTC().Format(time.RFC3339)})
}

// routeTable is the only list of API routes. The role is the lowest that may use the route.
func (s *Server) routeTable() []route {
	rd := func(pattern string, h func(*Ctx) (any, error)) route {
		return route{method: "GET", pattern: pattern, min: roleViewer, read: h}
	}
	wr := func(method, pattern, min string, h func(*Ctx) (int, any, error)) route {
		return route{method: method, pattern: pattern, min: min, write: h}
	}
	raw := func(method, pattern string, h http.HandlerFunc) route {
		return route{method: method, pattern: pattern, raw: h}
	}
	audit := rd("/api/v1/audit", s.listAudit)
	audit.min = roleAdmin
	demo := raw("GET", "/api/v1/demo-users", s.demoUsers)
	demo.demoOnly = true

	return []route{
		raw("POST", "/api/v1/session", s.signIn),
		raw("DELETE", "/api/v1/session", s.signOut),
		raw("GET", "/api/v1/health", s.health),
		demo,
		rd("/api/v1/session", s.getSession),
		wr("PUT", "/api/v1/preferences", roleViewer, s.putPreferences),

		rd("/api/v1/users", s.listUsers),
		rd("/api/v1/projects", s.listProjects),
		rd("/api/v1/projects/{id}", s.getProject),
		wr("POST", "/api/v1/projects", roleAdmin, s.createProject),
		wr("PUT", "/api/v1/projects/{id}", roleAdmin, s.updateProject),
		wr("PUT", "/api/v1/projects/{id}/workflow", roleAdmin, s.putWorkflow),
		wr("PUT", "/api/v1/projects/{id}/members", roleAdmin, s.putMembers),
		wr("POST", "/api/v1/projects/{id}/labels", roleAdmin, s.createLabel),
		wr("DELETE", "/api/v1/labels/{id}", roleAdmin, s.deleteLabel),
		rd("/api/v1/labels", s.listLabels),

		rd("/api/v1/issues", s.listIssues),
		rd("/api/v1/issues/{id}", s.getIssue),
		rd("/api/v1/issue-keys/{key}", s.getIssueByKey),
		rd("/api/v1/issues/{id}/comments", s.listComments),
		rd("/api/v1/issues/{id}/activity", s.issueActivity),
		wr("POST", "/api/v1/issues", roleMember, s.createIssue),
		wr("PUT", "/api/v1/issues/{id}", roleMember, s.updateIssue),
		wr("DELETE", "/api/v1/issues/{id}", roleAdmin, s.deleteIssue),
		wr("POST", "/api/v1/issues/bulk", roleMember, s.bulkUpdate),
		wr("POST", "/api/v1/issues/{id}/comments", roleMember, s.addComment),
		rd("/api/v1/activity", s.workspaceActivity),

		rd("/api/v1/sprints", s.listSprints),
		rd("/api/v1/sprints/{id}", s.getSprint),
		wr("POST", "/api/v1/sprints", roleAdmin, s.createSprint),
		wr("PUT", "/api/v1/sprints/{id}", roleAdmin, s.updateSprint),
		wr("POST", "/api/v1/sprints/{id}/start", roleAdmin, s.startSprint),
		wr("POST", "/api/v1/sprints/{id}/close", roleAdmin, s.closeSprint),

		rd("/api/v1/saved-views", s.listViews),
		wr("POST", "/api/v1/saved-views", roleViewer, s.createView),
		wr("DELETE", "/api/v1/saved-views/{id}", roleViewer, s.deleteView),

		rd("/api/v1/dashboard", s.dashboard),
		rd("/api/v1/sprints/{id}/burndown", s.burndown),
		rd("/api/v1/board", s.board),
		rd("/api/v1/roadmap", s.roadmap),
		rd("/api/v1/search", s.search),
		audit,
	}
}

// routes registers the table on the mux. This is the only place that calls the mux.
func (s *Server) routes() {
	for _, rt := range s.routeTable() {
		if rt.demoOnly && !s.demo {
			continue
		}
		pattern := rt.method + " " + rt.pattern
		switch {
		case rt.read != nil:
			s.mux.HandleFunc(pattern, s.readHandler(rt.min, rt.read))
		case rt.write != nil:
			s.mux.HandleFunc(pattern, s.writeHandler(rt.min, rt.write))
		default:
			s.mux.HandleFunc(pattern, rt.raw)
		}
	}
}
