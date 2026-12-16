package main

import (
	"bytes"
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

// routeTable is the one list of routes. The first route whose pattern and method match wins, so
// literal segments come before `{kind}`.
func routeTable() []route {
	return []route{
		read("none", "/api/health", (*Ctx).health),
		read("none", "/api/v1/contract", func(c *Ctx) { respond(c.w, 200, contract()) }),
		read("none", "/api/v1/demo-users", (*Ctx).demoUsers),
		read("signedIn", "/api/v1/session", func(c *Ctx) { c.s.sessionAnswer(c.w, c.a) }),
		write("POST", "none", "/api/v1/session", (*Ctx).signIn),
		write("DELETE", "none", "/api/v1/session", (*Ctx).signOut),
		write("POST", "signedIn", "/api/v1/demo-session", (*Ctx).demoSwitch),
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
		write("POST", "command", "P/{kind}", (*Ctx).command),
		write("POST", "command", "P/{kind}/{id}/commands", (*Ctx).command),
	}
}

func (c *Ctx) health() {
	var schema int
	if e := c.s.store.db.QueryRow(`SELECT coalesce(max(version),0) FROM migrations`).Scan(&schema); e != nil {
		respondError(c.w, e)
		return
	}
	respond(c.w, 200, Object{"status": "ok", "app": "harbor", "schema": schema})
}

func (c *Ctx) commandOutcome() {
	var result string
	e := c.s.store.db.QueryRow(`SELECT outcome FROM commands WHERE org=? AND actor=? AND id=?`, c.a.Org, c.a.ID, c.params["id"]).Scan(&result)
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

// command runs `POST P/{kind}` (create) and `POST P/{kind}/{id}/commands`. The permission was
// checked by the wrapper before this runs; Store.execute checks it again inside the transaction.
func (c *Ctx) command() {
	kind, id := c.params["kind"], c.params["id"]
	var cmd Command
	if e := readJSON(c.w, c.r, &cmd); e != nil {
		respondError(c.w, e)
		return
	}
	if id == "" && cmd.Action != "create" {
		respondError(c.w, invalid("action", "A new record requires create."))
		return
	}
	out, e := c.s.store.execute(c.a, kind, id, cmd)
	if e != nil {
		respondError(c.w, e)
		return
	}
	if c.s.demo && c.r.Header.Get("X-Harbor-Fault") == "F03" {
		if h, ok := c.w.(http.Hijacker); ok {
			conn, _, e := h.Hijack()
			if e == nil {
				_ = conn.Close()
				return
			}
		}
	}
	respond(c.w, 200, out)
}

// commandPermission names the permission a command route needs from the kind in the path and
// the action in the body. The body is read here and put back for the handler. An unknown pair
// returns "" and the handler reports it (404 for a kind, 422 for an action).
func (c *Ctx) commandPermission() (string, error) {
	kind := c.params["kind"]
	if !contains(resourceKinds, kind) {
		return "", fail(404, "notFound", "Unknown resource family.")
	}
	body, e := io.ReadAll(http.MaxBytesReader(c.w, c.r.Body, 25<<20))
	if e != nil {
		var tooLarge *http.MaxBytesError
		if errors.As(e, &tooLarge) {
			return "", fail(413, "payloadTooLarge", "The request is too large.")
		}
		return "", fail(400, "badRequest", "The request body could not be read.")
	}
	c.r.Body = io.NopCloser(bytes.NewReader(body))
	var head struct {
		Action string `json:"action"`
	}
	_ = json.Unmarshal(body, &head) // a body that is not JSON is reported by the handler
	action := head.Action
	if c.params["id"] == "" {
		action = "create"
	}
	if _, known := permissions[kind+"."+action]; !known {
		return "", nil
	}
	return kind + "." + action, nil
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
		if permission == "command" {
			if permission, e = c.commandPermission(); e != nil {
				respondError(w, e)
				return
			}
		}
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
