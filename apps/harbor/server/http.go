package main

import (
	"encoding/json"
	"errors"
	"io"
	"io/fs"
	"log"
	"net/http"
	"net/url"
	"os"
	"strconv"
	"strings"
	"time"

	"klar-harbor/public"
)

type Server struct {
	store    *Store
	files    fs.FS // the compiled client: a directory with --public, else the embedded files
	demo     bool
	routes   []route
	throttle *throttle
}

func newServer(store *Store, publicDir string, demo bool) http.Handler {
	var files fs.FS = public.Files
	if publicDir != "" {
		files = os.DirFS(publicDir)
	}
	return &Server{store: store, files: files, demo: demo, routes: routeTable(), throttle: &throttle{failed: map[string][]time.Time{}}}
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
	respond(w, 500, &Problem{Code: "internal", Message: "The operation could not be committed. Your input is unchanged. Retry using the same command identity.", Fields: map[string]string{}})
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
	h := w.Header()
	h.Set("X-Content-Type-Options", "nosniff")
	h.Set("Referrer-Policy", "same-origin")
	h.Set("X-Frame-Options", "DENY")
	h.Set("Cross-Origin-Opener-Policy", "same-origin")
	h.Set("Permissions-Policy", "camera=(), microphone=(), geolocation=()")
	h.Set("Content-Security-Policy", "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'self'")
	if strings.HasPrefix(r.URL.Path, "/api/") {
		h.Set("Cache-Control", "no-store")
		if r.Method != "GET" && r.Method != "HEAD" {
			// Custom header plus same-origin validation, with no CORS opt-in, prevents cross-site cookie writes.
			if r.Header.Get("X-Harbor-Request") != "1" {
				respondError(w, fail(403, "forbidden", "A same-origin application request is required."))
				return
			}
			if origin := r.Header.Get("Origin"); origin != "" {
				u, e := url.Parse(origin)
				if e != nil || u.Host != r.Host || u.Scheme != "http" {
					respondError(w, fail(403, "forbidden", "The request origin does not match this local application."))
					return
				}
			}
		}
		s.dispatch(w, r)
		return
	}
	h.Set("Cache-Control", "no-cache")
	switch r.URL.Path {
	case "/main.js", "/boot.js":
		http.ServeFileFS(w, r, s.files, strings.TrimPrefix(r.URL.Path, "/"))
	case "/favicon.ico":
		w.WriteHeader(204)
	default:
		http.ServeFileFS(w, r, s.files, "index.html")
	}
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
