package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"mime"
	"net/http"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Ctx is what a handler written before klar-go receives: the request, the signed-in actor (zero
// on a public route), the path parameters, and db, the change's transaction on a write. Such a
// handler writes its answer to w, which klarHandler records and hands back to klar-go.
type Ctx struct {
	w      http.ResponseWriter
	r      *http.Request
	s      *Server
	a      Actor
	params map[string]string
	db     DB
	kc     *klar.Ctx[*Member]
}

// registerRoutes adds every API route of Harbor to klar-go, under /api/v1/ and under the scoped
// prefix /api/v1/scope/{org}/{actor}/ (memberTenant checks the scope). ServeMux picks the most
// specific pattern, so P/{kind}/{rest} holds both export.csv and a record id.
func (s *Store) registerRoutes() {
	app := s.app
	app.Query("POST /api/v1/session", klar.Public, s.signIn)
	app.Route("GET /api/v1/session", klar.SignedIn, func(c *klar.Ctx[*Member]) (any, error) { return s.sessionFor(c.User.Actor) })
	app.Query("POST /api/v1/demo-session", klar.SignedIn, s.demoSwitch)
	app.Route("DELETE /api/v1/session", klar.SignedIn, signOut)
	app.Route("GET /api/v1/contract", klar.Public, func(*klar.Ctx[*Member]) (any, error) { return contract(), nil })
	app.Route("GET /api/v1/demo-users", klar.Public, s.legacy((*Ctx).demoUsers))
	for _, p := range []string{"/api/v1/", "/api/v1/scope/{org}/{actor}/"} {
		app.Route("POST "+p+"{kind}", klar.SignedIn, s.command)
		app.Route("POST "+p+"{kind}/{id}/commands", klar.SignedIn, s.command)
		app.Route("GET "+p+"preferences", klar.SignedIn, s.legacy((*Ctx).getPreferences))
		app.Route("PUT "+p+"preferences", klar.SignedIn, s.legacy((*Ctx).putPreferences))
		app.Route("GET "+p+"commands/{id}", klar.SignedIn, s.legacy((*Ctx).commandOutcome))
		app.Route("GET "+p+"workspace", klar.SignedIn, s.legacy(func(c *Ctx) { c.s.workspace(c.w, c.r, c.a) }))
		app.Route("GET "+p+"drafts", klar.SignedIn, s.legacy((*Ctx).draft))
		app.Route("POST "+p+"drafts", klar.SignedIn, s.legacy((*Ctx).draft))
		app.Route("GET "+p+"audit-events", "audit.read", s.legacy(func(c *Ctx) { c.s.auditList(c.w, c.r, c.a) }))
		app.Route("GET "+p+"exports", "export.csv", s.legacy(func(c *Ctx) { c.s.export(c.w, c.r, c.a) }))
		app.Route("GET "+p+"files/{id}", klar.SignedIn, s.legacy(func(c *Ctx) { c.s.downloadFile(c.w, c.r, c.a, c.params["id"]) }))
		// The staged upload: 25 MiB of file plus the form's other fields.
		app.Upload("POST "+p+"files/{id}/stage", klar.SignedIn, (25<<20)+(1<<20), s.stageFile)
		app.Route("GET "+p+"stock-levels", "stock.read", s.legacy(func(c *Ctx) { c.s.levels(c.w, c.r, c.a) }))
		app.Route("GET "+p+"batches", "stock.read", s.legacy(func(c *Ctx) { c.s.batches(c.w, c.r, c.a) }))
		app.Route("GET "+p+"movements", "stock.read", s.legacy(func(c *Ctx) { c.s.movements(c.w, c.r, c.a) }))
		app.Route("GET "+p+"audit", "audit.read", s.legacy(func(c *Ctx) { c.s.auditPage(c.w, c.r, c.a) }))
		app.Route("GET "+p+"lookup/{kind}", klar.SignedIn, s.legacy(readable((*Ctx).lookup)))
		app.Route("GET "+p+"{kind}", klar.SignedIn, s.legacy(readable((*Ctx).list)))
		app.Route("GET "+p+"{kind}/{id}", klar.SignedIn, s.legacy(func(c *Ctx) {
			if c.params["id"] == "export.csv" {
				delete(c.params, "id")
				if !can(c.a, "export.csv") {
					respondError(c.w, fail(403, "forbidden", "Your role does not hold the permission export.csv."))
					return
				}
				c.exportList()
				return
			}
			readable((*Ctx).detail)(c)
		}))
	}
}

// readable checks the read permission of the path's kind (permissions.go) before the handler.
// An external person is not told that a record outside their areas exists.
func readable(h func(*Ctx)) func(*Ctx) {
	return func(c *Ctx) {
		if permission := readPermission(c.params["kind"]); permission != "" && !can(c.a, permission) {
			if c.params["id"] != "" && (c.a.Role == "customer" || c.a.Role == "supplier") {
				respondError(c.w, fail(404, "notFound", "This record is unavailable in your workspace."))
				return
			}
			respondError(c.w, fail(403, "forbidden", "Your role does not hold the permission "+permission+"."))
			return
		}
		h(c)
	}
}

// legacy runs a handler written before klar-go under klar-go: it records what the handler
// writes and returns it as the answer (JSON, a download as a klar.File, a Problem as the error).
// KLAR-GO GAP: none; this adapter goes as each handler is rewritten to return its answer.
func (s *Store) legacy(h func(*Ctx)) klar.Handler[*Member] {
	return func(kc *klar.Ctx[*Member]) (any, error) {
		rec := &recorder{header: http.Header{}}
		params := map[string]string{}
		for _, name := range []string{"kind", "id"} {
			if v := kc.R.PathValue(name); v != "" {
				params[name] = v
			}
		}
		var a Actor
		if kc.User != nil {
			a = kc.User.Actor
		}
		h(&Ctx{w: rec, r: kc.R, s: s.server, a: a, params: params, db: kc.DB, kc: kc})
		if rec.status == 0 {
			rec.status = http.StatusOK
		}
		kind := rec.header.Get("Content-Type")
		if rec.status >= 400 {
			p := &Problem{}
			if e := json.Unmarshal(rec.body, p); e != nil || p.Code == "" {
				return nil, fmt.Errorf("harbor: unreadable error answer %d: %s", rec.status, rec.body)
			}
			p.Status = rec.status
			if p.Fields == nil {
				p.Fields = map[string]string{}
			}
			return nil, p
		}
		kc.Status = rec.status
		if kind == "" || strings.HasPrefix(kind, "application/json") {
			return json.RawMessage(rec.body), nil
		}
		_, values, _ := mime.ParseMediaType(rec.header.Get("Content-Disposition"))
		return klar.File{Name: values["filename"], Type: kind, Body: rec.body}, nil
	}
}

// decode reads the JSON body of a change through klar-go.
func (c *Ctx) decode(v any) error { return c.kc.Decode(v) }

// signOut answers DELETE /api/v1/session. It ends every session of the membership
// (klar.EndSessions) and clears the cookie.
// KLAR-GO GAP: no exported way to end only the request's session from an application route.
func signOut(c *klar.Ctx[*Member]) (any, error) {
	if e := klar.EndSessions(c.DB, c.User.UID); e != nil {
		return nil, e
	}
	http.SetCookie(c.W, &http.Cookie{Name: "harbor_session", Value: "", Path: "/", HttpOnly: true, SameSite: http.SameSiteStrictMode, MaxAge: -1})
	return Object{"signedOut": true}, nil
}

// commandOutcome answers GET P/commands/{id}: the answer klar-go stored for the command's
// Idempotency-Key (its id), or 404 notCommitted.
func (c *Ctx) commandOutcome() {
	var result string
	e := c.s.store.db.QueryRow(`SELECT body FROM klar_idempotency WHERE user_id=? AND key=? AND method='POST' AND status=200`, c.a.UID, c.params["id"]).Scan(&result)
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

func segments(path string) []string {
	return strings.Split(strings.Trim(path, "/"), "/")
}
