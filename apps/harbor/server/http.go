package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"io"
	"log"
	"net/http"
	"net/url"
	"path/filepath"
	"strconv"
	"strings"
)

type Server struct {
	store  *Store
	public string
	demo   bool
}

func newServer(store *Store, public string, demo bool) http.Handler {
	return &Server{store, public, demo}
}

func respond(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}

func respondError(w http.ResponseWriter, e error) {
	var p *Problem
	if errors.As(e, &p) {
		respond(w, p.Status, p)
		return
	}
	log.Printf("Harbor request: %v", e)
	respond(w, 500, &Problem{Code: "storage", Message: "The operation could not be committed. Your input is unchanged. Retry using the same command identity.", Fields: map[string]string{}})
}

func readJSON(w http.ResponseWriter, r *http.Request, v any) error {
	r.Body = http.MaxBytesReader(w, r.Body, 25<<20)
	d := json.NewDecoder(r.Body)
	d.DisallowUnknownFields()
	if e := d.Decode(v); e != nil {
		return invalid("body", "Invalid JSON request: "+e.Error())
	}
	var extra any
	if e := d.Decode(&extra); e != io.EOF {
		return invalid("body", "Only one JSON value is permitted.")
	}
	return nil
}

func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.Header().Set("Referrer-Policy", "same-origin")
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("Content-Security-Policy", "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'")
	if r.Method != "GET" && r.Method != "HEAD" {
		// Custom header plus same-origin validation, with no CORS opt-in, prevents cross-site cookie writes.
		if r.Header.Get("X-Harbor-Request") != "1" {
			respondError(w, fail(403, "csrf", "A same-origin application request is required."))
			return
		}
		if origin := r.Header.Get("Origin"); origin != "" {
			u, e := url.Parse(origin)
			if e != nil || u.Host != r.Host || u.Scheme != "http" {
				respondError(w, fail(403, "csrf", "The request origin does not match this local application."))
				return
			}
		}
	}
	if r.URL.Path == "/api/v1/session" {
		s.session(w, r)
		return
	}
	if r.URL.Path == "/api/v1/contract" && r.Method == "GET" {
		respond(w, 200, contract())
		return
	}
	if r.URL.Path == "/api/v1/demo-personas" && r.Method == "GET" && s.demo {
		respond(w, 200, Object{"personas": personas, "organizations": []Option{{"harbor", "Harbor Supply"}, {"cove", "Cove Equipment"}}, "demo": true})
		return
	}
	if !strings.HasPrefix(r.URL.Path, "/api/") {
		switch r.URL.Path {
		case "/main.js", "/boot.js":
			http.ServeFile(w, r, filepath.Join(s.public, strings.TrimPrefix(r.URL.Path, "/")))
		case "/favicon.ico":
			w.WriteHeader(204)
		default:
			http.ServeFile(w, r, filepath.Join(s.public, "index.html"))
		}
		return
	}
	a, e := s.authenticate(r)
	if e != nil {
		respondError(w, e)
		return
	}
	parts := strings.Split(strings.Trim(strings.TrimPrefix(r.URL.Path, "/api/v1/"), "/"), "/")
	if len(parts) >= 4 && parts[0] == "scope" {
		if parts[1] != a.Org || parts[2] != a.ID {
			respondError(w, fail(401, "session_changed", "The signed-in workspace changed in another tab. Sign in again before continuing; the previous workspace has been cleared."))
			return
		}
		parts = parts[3:]
	}
	kind := parts[0]
	if kind == "preferences" {
		s.preferences(w, r, a)
		return
	}
	if kind == "commands" && len(parts) == 2 && r.Method == "GET" {
		var result string
		e = s.store.db.QueryRow(`SELECT outcome FROM commands WHERE org=? AND actor=? AND id=?`, a.Org, a.ID, parts[1]).Scan(&result)
		if errors.Is(e, sql.ErrNoRows) {
			respondError(w, fail(404, "not_committed", "No committed outcome exists for this command. Retry the exact same command to reconcile an in-flight request safely."))
			return
		}
		if e != nil {
			respondError(w, e)
			return
		}
		var outcome Outcome
		if e = json.Unmarshal([]byte(result), &outcome); e != nil {
			respondError(w, e)
			return
		}
		if _, e = authorized(s.store.db, a, outcome.Record); e != nil {
			respondError(w, e)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		_, _ = io.WriteString(w, result)
		return
	}
	if kind == "workspace" && r.Method == "GET" {
		s.workspace(w, r, a)
		return
	}
	if kind == "drafts" {
		s.draft(w, r, a)
		return
	}
	if kind == "audit-events" && r.Method == "GET" {
		s.auditList(w, r, a)
		return
	}
	if kind == "exports" && r.Method == "GET" {
		s.export(w, r, a)
		return
	}
	if kind == "files" {
		s.file(w, r, a, parts)
		return
	}
	if !contains(resourceKinds, kind) {
		respondError(w, fail(404, "not_found", "Unknown resource family."))
		return
	}
	if r.Method == "GET" && len(parts) == 1 {
		s.list(w, r, a, kind)
		return
	}
	if r.Method == "GET" && len(parts) == 2 {
		s.detail(w, r, a, kind, parts[1])
		return
	}
	if r.Method == "POST" && (len(parts) == 1 || (len(parts) == 3 && parts[2] == "commands")) {
		var c Command
		if e = readJSON(w, r, &c); e != nil {
			respondError(w, e)
			return
		}
		id := ""
		if len(parts) == 3 {
			id = parts[1]
		} else if c.Action != "create" {
			respondError(w, invalid("action", "A new record requires create."))
			return
		}
		out, e := s.store.execute(a, kind, id, c)
		if e != nil {
			respondError(w, e)
			return
		}
		if s.demo && r.Header.Get("X-Harbor-Fault") == "F03" {
			if h, ok := w.(http.Hijacker); ok {
				conn, _, e := h.Hijack()
				if e == nil {
					_ = conn.Close()
					return
				}
			}
		}
		respond(w, 200, out)
		return
	}
	respondError(w, fail(405, "method", "This method is not supported."))
}

var resourceKinds = []string{"attachments", "memberships", "bulk-jobs", "customers", "requests", "products", "suppliers", "quotations", "orders", "order-changes", "rfqs", "offers", "purchases", "receipts", "stock", "warehouses", "transfers", "projects", "work-items", "bookings", "shipments", "returns", "incidents", "invoices", "credits", "payments", "documents", "ai-runs", "proposals", "workflow-definitions", "workflow-runs", "imports", "notifications", "connectors", "outbox"}

func scopeSQL(a Actor) (string, []any) {
	where := "org=?"
	args := []any{a.Org}
	if a.Role == "customer" {
		where += ` AND customer=? AND kind IN ('customers','requests','quotations','orders','order-changes','shipments','returns','incidents','invoices','documents','attachments') AND (kind!='quotations' OR status IN ('sent','accepted')) AND (kind!='orders' OR status!='draft') AND (kind!='order-changes' OR status IN ('awaiting customer','accepted','rejected')) AND (kind!='documents' OR json_extract(data,'$.visibility')='customer') AND (kind!='invoices' OR json_extract(data,'$.direction')='customer')`
		args = append(args, a.Scope)
	}
	if a.Role == "supplier" {
		where += ` AND supplier=? AND kind IN ('suppliers','rfqs','offers','purchases','documents','attachments') AND (kind!='purchases' OR status IN ('placed','acknowledged','delayed','partially received','received')) AND (kind!='documents' OR json_extract(data,'$.visibility')='supplier')`
		args = append(args, a.Scope)
	}
	return where, args
}

func (s *Server) workspace(w http.ResponseWriter, r *http.Request, a Actor) {
	where, args := scopeSQL(a)
	rows, e := s.store.db.Query(`SELECT kind,count(*) FROM records WHERE `+where+` GROUP BY kind`, args...)
	if e != nil {
		respondError(w, e)
		return
	}
	counts := map[string]int{}
	for rows.Next() {
		var kind string
		var n int
		if e = rows.Scan(&kind, &n); e != nil {
			rows.Close()
			respondError(w, e)
			return
		}
		counts[kind] = n
	}
	e = rows.Err()
	rows.Close()
	if e != nil {
		respondError(w, e)
		return
	}
	respond(w, 200, Object{"actor": a, "counts": counts, "snapshot": now(), "fixture": "harbor-learning-v1", "clock": "2026-10-26T08:00:00Z", "pollSeconds": 5})
}

type ListQuery struct {
	Search, Status, Sort, Direction string
	Page, Size                      int
}

func parseQuery(r *http.Request) (ListQuery, error) {
	v := r.URL.Query()
	q := ListQuery{Search: v.Get("search"), Status: v.Get("status"), Sort: v.Get("sort"), Direction: v.Get("direction"), Page: 1, Size: 50}
	if q.Sort == "" {
		q.Sort = "title"
	}
	if q.Direction == "" {
		q.Direction = "asc"
	}
	if !contains([]string{"title", "status", "updated", "id"}, q.Sort) || !contains([]string{"asc", "desc"}, q.Direction) {
		return q, invalid("sort", "Unsupported sort field or direction.")
	}
	for k, dst := range map[string]*int{"page": &q.Page, "pageSize": &q.Size} {
		if v.Get(k) != "" {
			n, e := strconv.Atoi(v.Get(k))
			if e != nil || n < 1 {
				return q, invalid(k, "Use a positive integer.")
			}
			*dst = n
		}
	}
	if q.Size > 100 || q.Page > 10000000 {
		return q, invalid("pageSize", "Pages contain at most 100 records.")
	}
	for k := range v {
		if !contains([]string{"search", "status", "sort", "direction", "page", "pageSize", "kind"}, k) {
			return q, invalid(k, "Unsupported query parameter.")
		}
	}
	return q, nil
}

func queryWhere(a Actor, kind string, q ListQuery) (string, []any) {
	where, args := scopeSQL(a)
	if kind != "" {
		where += " AND kind=?"
		args = append(args, kind)
	}
	if q.Search != "" {
		where += ` AND (instr(lower(title),lower(?))>0 OR instr(lower(id),lower(?))>0 OR (kind='products' AND instr(lower(json_extract(data,'$.sku')),lower(?))>0))`
		args = append(args, q.Search, q.Search, q.Search)
	}
	if q.Status != "" {
		where += " AND status=?"
		args = append(args, q.Status)
	}
	return where, args
}

func (s *Server) list(w http.ResponseWriter, r *http.Request, a Actor, kind string) {
	q, e := parseQuery(r)
	if e != nil {
		respondError(w, e)
		return
	}
	where, args := queryWhere(a, kind, q)
	var total int
	e = s.store.db.QueryRow(`SELECT count(*) FROM records WHERE `+where, args...).Scan(&total)
	if e != nil {
		respondError(w, e)
		return
	}
	data, e := recordsWhere(s.store.db, where+` ORDER BY `+q.Sort+` `+q.Direction+`,id LIMIT ? OFFSET ?`, append(args, q.Size, (q.Page-1)*q.Size)...)
	if e != nil {
		respondError(w, e)
		return
	}
	for i := range data {
		data[i] = projected(a, data[i])
	}
	var create *Action
	if action, ok := createAction(kind); ok && contains(action.Roles, a.Role) {
		s.fillFields(a, Record{Org: a.Org, Kind: kind, Data: Object{}}, &action)
		create = &action
	}
	respond(w, 200, Object{"rows": data, "total": total, "snapshot": now(), "query": q, "create": create})
}
