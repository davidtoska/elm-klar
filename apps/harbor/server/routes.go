package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"strings"
)

// Ctx is what a handler receives: the request, the signed-in actor (zero for permission
// `none`) and the path parameters of the route.
type Ctx struct {
	w      http.ResponseWriter
	r      *http.Request
	s      *Server
	a      Actor
	params map[string]string
}

type route struct {
	kind       string // "read" or "write": the wrapper that registered it
	method     string
	pattern    string // "/api/..." is absolute; "P/..." follows the scoped prefix /api/v1/scope/{org}/{actor}/ (or /api/v1/)
	permission string
	handler    func(*Ctx)
}

// read registers a GET and write a change. Neither exists without a permission: `none`,
// `signedIn`, `command` or a name from permissions.go.
func read(permission, pattern string, h func(*Ctx)) route {
	return route{"read", "GET", pattern, permission, h}
}

func write(method, permission, pattern string, h func(*Ctx)) route {
	return route{"write", method, pattern, permission, h}
}

// routeTable is the list of the routes still on Harbor's own router (health, the session and
// the demo switch are on klar-go: registerKlarRoutes). The first route whose pattern and method match wins, so
// literal segments come before `{kind}`.
func routeTable() []route {
	return []route{
		read("none", "/api/v1/contract", func(c *Ctx) { respond(c.w, 200, contract()) }),
		read("none", "/api/v1/demo-users", (*Ctx).demoUsers),
		write("DELETE", "none", "/api/v1/session", (*Ctx).signOut),
		read("signedIn", "P/preferences", (*Ctx).getPreferences),
		write("PUT", "signedIn", "P/preferences", (*Ctx).putPreferences),
		read("signedIn", "P/commands/{id}", (*Ctx).commandOutcome),
		read("signedIn", "P/workspace", func(c *Ctx) { c.s.workspace(c.w, c.r, c.a) }),
		read("signedIn", "P/drafts", func(c *Ctx) { c.s.draft(c.w, c.r, c.a) }),
		write("POST", "signedIn", "P/drafts", func(c *Ctx) { c.s.draft(c.w, c.r, c.a) }),
		read("audit.read", "P/audit-events", func(c *Ctx) { c.s.auditList(c.w, c.r, c.a) }),
		read("export.csv", "P/exports", func(c *Ctx) { c.s.export(c.w, c.r, c.a) }),
		read("signedIn", "P/files/{id}", func(c *Ctx) { c.s.file(c.w, c.r, c.a, []string{"files", c.params["id"]}) }),
		write("POST", "signedIn", "P/files/{id}/stage", func(c *Ctx) { c.s.file(c.w, c.r, c.a, []string{"files", c.params["id"], "stage"}) }),
		read("stock.read", "P/stock-levels", func(c *Ctx) { c.s.levels(c.w, c.r, c.a) }),
		read("stock.read", "P/batches", func(c *Ctx) { c.s.batches(c.w, c.r, c.a) }),
		read("stock.read", "P/movements", func(c *Ctx) { c.s.movements(c.w, c.r, c.a) }),
		read("audit.read", "P/audit", func(c *Ctx) { c.s.auditPage(c.w, c.r, c.a) }),
		read("read", "P/lookup/{kind}", (*Ctx).lookup),
		read("export.csv", "P/{kind}/export.csv", (*Ctx).exportList),
		read("read", "P/{kind}", (*Ctx).list),
		read("read", "P/{kind}/{id}", (*Ctx).detail),
	}
}

// commandOutcome answers GET P/commands/{id}: the answer klar-go stored for the command's
// Idempotency-Key, or the outcome of a command run outside a request (Store.execute).
func (c *Ctx) commandOutcome() {
	var result string
	e := c.s.store.db.QueryRow(`SELECT body FROM klar_idempotency WHERE user_id=? AND key=? AND method='POST' AND status=200`, c.a.UID, c.params["id"]).Scan(&result)
	if errors.Is(e, sql.ErrNoRows) {
		e = c.s.store.db.QueryRow(`SELECT outcome FROM commands WHERE org=? AND actor=? AND id=?`, c.a.Org, c.a.ID, c.params["id"]).Scan(&result)
	}
	if errors.Is(e, sql.ErrNoRows) {
		respondError(c.w, fail(404, "notCommitted", "No committed outcome exists for this command. Retry the exact same command to reconcile an in-flight request safely."))
		return
	}
	if e != nil {
		respondError(c.w, e)
		return
	}
	var outcome Outcome
	if e = json.Unmarshal([]byte(result), &outcome); e != nil {
		respondError(c.w, e)
		return
	}
	if _, e = authorized(c.s.store.db, c.a, outcome.Record); e != nil {
		respondError(c.w, e)
		return
	}
	c.w.Header().Set("Content-Type", "application/json")
	_, _ = io.WriteString(c.w, result)
}

func (c *Ctx) knownKind() bool {
	if contains(resourceKinds, c.params["kind"]) {
		return true
	}
	respondError(c.w, fail(404, "notFound", "Unknown resource family."))
	return false
}

func (c *Ctx) list() {
	if c.knownKind() {
		c.s.typedList(c.w, c.r, c.a, c.params["kind"])
	}
}

func (c *Ctx) lookup() {
	if c.knownKind() {
		c.s.lookup(c.w, c.r, c.a, c.params["kind"])
	}
}

func (c *Ctx) detail() {
	if c.knownKind() {
		c.s.detail(c.w, c.r, c.a, c.params["kind"], c.params["id"])
	}
}

// match compares a pattern with path segments and returns the {name} captures.
func match(pattern []string, path []string) (map[string]string, bool) {
	if len(pattern) != len(path) {
		return nil, false
	}
	params := map[string]string{}
	for i, p := range pattern {
		if strings.HasPrefix(p, "{") && strings.HasSuffix(p, "}") {
			if path[i] == "" {
				return nil, false
			}
			params[p[1:len(p)-1]] = path[i]
		} else if p != path[i] {
			return nil, false
		}
	}
	return params, true
}

func segments(path string) []string {
	return strings.Split(strings.Trim(path, "/"), "/")
}

// dispatch finds the route, authenticates, checks the permission and runs the handler.
func (s *Server) dispatch(w http.ResponseWriter, r *http.Request) {
	path := segments(r.URL.Path) // "api", "v1", ...
	scoped := len(path) >= 5 && path[1] == "v1" && path[2] == "scope"
	var relative []string // the path after the scoped prefix, or after /api/v1/
	if scoped {
		relative = path[5:]
	} else if len(path) >= 2 && path[1] == "v1" {
		relative = path[2:]
	}
	var chosen *route
	var params map[string]string
	pathMatched := false
	for i := range s.routes {
		rt := &s.routes[i]
		var p map[string]string
		var ok bool
		if rt.pattern[0] == '/' {
			if scoped {
				continue
			}
			p, ok = match(segments(rt.pattern), path)
		} else {
			p, ok = match(segments(rt.pattern)[1:], relative)
		}
		if !ok {
			continue
		}
		pathMatched = true
		if rt.method == r.Method || (rt.method == "GET" && r.Method == "HEAD") {
			chosen, params = rt, p
			break
		}
	}
	if chosen == nil {
		if pathMatched {
			respondError(w, fail(405, "methodNotAllowed", "This method is not supported."))
		} else {
			respondError(w, fail(404, "notFound", "No such API route."))
		}
		return
	}
	c := &Ctx{w: w, r: r, s: s, params: params}
	if chosen.permission != "none" {
		a, e := s.authenticate(r)
		if e != nil {
			respondError(w, e)
			return
		}
		c.a = a
		if scoped && (path[3] != a.Org || path[4] != a.ID) {
			respondError(w, fail(401, "sessionChanged", "The signed-in workspace changed in another tab. Sign in again before continuing; the previous workspace has been cleared."))
			return
		}
		permission := chosen.permission
		if permission == "read" {
			permission = readPermission(params["kind"])
		}
		if permission != "signedIn" && permission != "" && !can(a, permission) {
			if chosen.permission == "read" && params["id"] != "" && (a.Role == "customer" || a.Role == "supplier") {
				// An external person is not told that a record outside their areas exists.
				respondError(w, fail(404, "notFound", "This record is unavailable in your workspace."))
				return
			}
			respondError(w, fail(403, "forbidden", "Your role does not hold the permission "+permission+"."))
			return
		}
	}
	chosen.handler(c)
}
