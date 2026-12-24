package main

import (
	"io/fs"
	"net/http"
	"os"
	"strconv"
	"strings"

	"klar-harbor/public"
)

// Server is Harbor's HTTP handler. klar-go answers everything (the API, the client files, the
// security headers); Harbor adds only the empty favicon and the demo fault F03.
type Server struct {
	store *Store
	demo  bool
}

func newServer(store *Store, publicDir string, demo bool) http.Handler {
	var files fs.FS = public.Files
	if publicDir != "" {
		files = os.DirFS(publicDir)
	}
	server := &Server{store: store, demo: demo}
	store.demo, store.server, store.files.fsys = demo, server, files
	store.routesOnce.Do(store.registerRoutes)
	return server
}

func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	if strings.HasPrefix(r.URL.Path, "/api/") {
		w, r = s.reading(w, r)
	}
	switch {
	case r.URL.Path == "/favicon.ico":
		w.WriteHeader(http.StatusNoContent)
	case s.demo && r.Header.Get("X-Harbor-Fault") == "F03" && commandPath(r):
		s.serveLostReply(w, r)
	default:
		s.store.app.ServeHTTP(w, r)
		if routeSeen != nil && r.Pattern != "" {
			routeSeen(r.Pattern)
		}
	}
}

// routeSeen is set by the tests only: TestEveryRouteIsHitByATest counts the patterns they reach.
var routeSeen func(pattern string)

// clientFiles is the built client klar-go serves (Config.Files): the embedded files, or the
// --public directory, set by newServer. Only the page, scripts and style sheet are served.
type clientFiles struct{ fsys fs.FS }

func (f *clientFiles) Open(name string) (fs.File, error) {
	if f.fsys == nil || !(strings.HasSuffix(name, ".html") || strings.HasSuffix(name, ".js") || strings.HasSuffix(name, ".css")) {
		return nil, fs.ErrNotExist
	}
	return f.fsys.Open(name)
}

var resourceKinds = []string{"attachments", "memberships", "bulk-jobs", "customers", "requests", "products", "suppliers", "quotations", "orders", "order-changes", "rfqs", "offers", "purchases", "receipts", "stock", "warehouses", "transfers", "projects", "work-items", "bookings", "shipments", "returns", "incidents", "invoices", "credits", "payments", "documents", "ai-runs", "proposals", "workflow-definitions", "workflow-runs", "imports", "notifications", "connectors", "outbox", "policies", "price-lists", "price-changes", "counts"}

func scopeSQL(a Actor) (string, []any) {
	where := "org=?"
	args := []any{a.Org}
	if a.Role == "customer" {
		where += ` AND customer=? AND kind IN ('customers','requests','quotations','orders','order-changes','shipments','returns','incidents','invoices','credits','documents','attachments') AND (kind!='credits' OR status='posted') AND (kind!='quotations' OR status IN ('sent','accepted')) AND (kind!='orders' OR status!='draft') AND (kind!='order-changes' OR status IN ('awaiting customer','accepted','rejected')) AND (kind!='documents' OR json_extract(data,'$.visibility')='customer') AND (kind!='invoices' OR json_extract(data,'$.direction')='customer')`
		args = append(args, a.Scope)
	}
	if a.Role == "supplier" {
		where += ` AND (supplier=? OR (kind='rfqs' AND EXISTS (SELECT 1 FROM json_each(records.data,'$.invited') i WHERE i.value=?))) AND kind IN ('suppliers','rfqs','offers','purchases','documents','attachments') AND (kind!='purchases' OR status IN ('placed','acknowledged','delayed','partially received','received')) AND (kind!='documents' OR json_extract(data,'$.visibility')='supplier')`
		args = append(args, a.Scope, a.Scope)
	}
	return where, args
}

func (s *Server) workspace(r *http.Request, a Actor) (any, error) {
	where, args := scopeSQL(a)
	rows, e := s.store.db.Query(`SELECT kind,count(*) FROM records WHERE `+where+` GROUP BY kind`, args...)
	if e != nil {
		return nil, e
	}
	counts := map[string]int{}
	for rows.Next() {
		var kind string
		var n int
		if e = rows.Scan(&kind, &n); e != nil {
			rows.Close()
			return nil, e
		}
		counts[kind] = n
	}
	e = rows.Err()
	rows.Close()
	if e != nil {
		return nil, e
	}
	return Object{"actor": a, "counts": counts, "snapshot": now(), "fixture": "harbor-learning-v1", "clock": "2026-10-26T08:00:00Z", "pollSeconds": 5}, nil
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
		return q, invalid("sort", say("Unsupported sort field or direction.", "Feltet eller retningen kan ikke sorteres."))
	}
	for k, dst := range map[string]*int{"page": &q.Page, "pageSize": &q.Size} {
		if v.Get(k) != "" {
			n, e := strconv.Atoi(v.Get(k))
			if e != nil || n < 1 {
				return q, invalid(k, say("Use a positive integer.", "Bruk et positivt helt tall."))
			}
			*dst = n
		}
	}
	if q.Size > 100 || q.Page > 10000000 {
		return q, invalid("pageSize", say("Pages contain at most 100 records.", "En side har høyst 100 poster."))
	}
	for k := range v {
		if !contains([]string{"search", "status", "sort", "direction", "page", "pageSize", "kind"}, k) {
			return q, invalid(k, say("Unsupported query parameter.", "Parameteren i adressen støttes ikke."))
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
		where += ` AND (instr(lower(title),lower(?))>0 OR instr(lower(id),lower(?))>0 OR instr(search,lower(?))>0)`
		args = append(args, q.Search, q.Search, q.Search)
	}
	if q.Status != "" {
		where += " AND status=?"
		args = append(args, q.Status)
	}
	return where, args
}
