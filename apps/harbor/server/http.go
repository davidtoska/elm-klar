package main

import (
	"crypto/rand"
	"crypto/sha256"
	"database/sql"
	"encoding/csv"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"mime"
	"net/http"
	"net/url"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"time"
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

func tokenHash(token string) string {
	h := sha256.Sum256([]byte(token))
	return hex.EncodeToString(h[:])
}
func (s *Server) authenticate(r *http.Request) (Actor, error) {
	var a Actor
	cookie, e := r.Cookie("harbor_session")
	if e != nil {
		return a, fail(401, "session_required", "Sign in to continue. Your recoverable drafts stay with your account.")
	}
	var expiry string
	e = s.store.db.QueryRow(`SELECT m.actor,m.name,m.role,m.org,m.scope,s.expires FROM sessions s JOIN memberships m ON m.actor=s.actor AND m.org=s.org WHERE s.token=? AND m.active=1`, tokenHash(cookie.Value)).Scan(&a.ID, &a.Name, &a.Role, &a.Org, &a.Scope, &expiry)
	if e != nil {
		return a, fail(401, "session_required", "Your session expired or workspace access was revoked.")
	}
	expires, e := time.Parse(time.RFC3339, expiry)
	if e != nil || time.Now().After(expires) {
		return a, fail(401, "session_expired", "Your session expired. Sign in again to recover your draft.")
	}
	return a, nil
}
func (s *Server) session(w http.ResponseWriter, r *http.Request) {
	switch r.Method {
	case "GET":
		a, e := s.authenticate(r)
		if e != nil {
			respondError(w, e)
			return
		}
		respond(w, 200, a)
	case "POST":
		if !s.demo {
			respondError(w, fail(403, "demo_disabled", "Demo sign-in is disabled."))
			return
		}
		var input struct {
			Actor string `json:"actor"`
			Org   string `json:"org"`
		}
		if e := readJSON(w, r, &input); e != nil {
			respondError(w, e)
			return
		}
		var a Actor
		e := s.store.db.QueryRow(`SELECT actor,name,role,org,scope FROM memberships WHERE org=? AND actor=? AND active=1`, input.Org, input.Actor).Scan(&a.ID, &a.Name, &a.Role, &a.Org, &a.Scope)
		if e != nil {
			respondError(w, fail(403, "membership", "This demo persona has no active membership in that organization."))
			return
		}
		var bytes [32]byte
		if _, e = rand.Read(bytes[:]); e != nil {
			respondError(w, e)
			return
		}
		token := hex.EncodeToString(bytes[:])
		expiry := time.Now().Add(8 * time.Hour)
		if _, e = s.store.db.Exec(`INSERT INTO sessions VALUES(?,?,?,?)`, tokenHash(token), a.Org, a.ID, expiry.UTC().Format(time.RFC3339)); e != nil {
			respondError(w, e)
			return
		}
		http.SetCookie(w, &http.Cookie{Name: "harbor_session", Value: token, Path: "/", HttpOnly: true, SameSite: http.SameSiteStrictMode, MaxAge: 8 * 3600})
		respond(w, 200, a)
	case "DELETE":
		if cookie, e := r.Cookie("harbor_session"); e == nil {
			if _, e = s.store.db.Exec(`DELETE FROM sessions WHERE token=?`, tokenHash(cookie.Value)); e != nil {
				respondError(w, e)
				return
			}
		}
		http.SetCookie(w, &http.Cookie{Name: "harbor_session", Value: "", Path: "/", HttpOnly: true, SameSite: http.SameSiteStrictMode, MaxAge: -1})
		respond(w, 200, Object{"signedOut": true})
	default:
		respondError(w, fail(405, "method", "Unsupported session method."))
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

type Fact struct {
	Label string `json:"label"`
	Value string `json:"value"`
}
type Section struct {
	Title   string     `json:"title"`
	Columns []string   `json:"columns"`
	Rows    [][]string `json:"rows"`
}
type AuditEntry struct {
	ID       int    `json:"id"`
	Actor    string `json:"actor"`
	Action   string `json:"action"`
	Record   string `json:"record"`
	Revision int    `json:"revision"`
	At       string `json:"at"`
	Summary  string `json:"summary"`
	Command  string `json:"command"`
}

func (s *Server) detail(w http.ResponseWriter, r *http.Request, a Actor, kind, id string) {
	record, e := authorized(s.store.db, a, id)
	if e != nil {
		respondError(w, e)
		return
	}
	if record.Kind != kind {
		respondError(w, fail(404, "not_found", "Record unavailable."))
		return
	}
	actions := []Action{}
	for _, action := range actionCatalog(kind) {
		if contains(action.Roles, a.Role) && contains(action.States, record.Status) {
			s.fillFields(a, record, &action)
			actions = append(actions, action)
		}
	}
	where, args := scopeSQL(a)
	related, e := recordsWhere(s.store.db, where+` AND (parent=? OR id=? OR (customer=? AND kind='customers')) ORDER BY updated DESC,id LIMIT 50`, append(args, id, record.Parent, record.Customer)...)
	if e != nil {
		respondError(w, e)
		return
	}
	for i := range related {
		related[i] = projected(a, related[i])
	}
	history := []AuditEntry{}
	if a.Role != "customer" && a.Role != "supplier" {
		history, e = auditEntries(s.store.db, a.Org, id, 100)
		if e != nil {
			respondError(w, e)
			return
		}
	}
	visible := projected(a, record)
	facts, sections := s.presentation(a, visible)
	respond(w, 200, Object{"record": visible, "actions": actions, "related": related, "history": history, "facts": facts, "sections": sections, "snapshot": now()})
}
func (s *Server) fillFields(a Actor, r Record, action *Action) {
	for i := range action.Fields {
		f := &action.Fields[i]
		if v, ok := r.Data[f.Key]; ok {
			switch v := v.(type) {
			case string:
				f.Value = v
			case float64:
				f.Value = strconv.FormatInt(int64(v), 10)
			}
		}
		if f.Key == "title" {
			f.Value = r.Title
		}
		if f.Key == "reason" {
			f.Value = ""
		}
		switch f.Key {
		case "discount":
			if f.Value == "" {
				f.Value = "500"
			}
		case "currency":
			if f.Value == "" {
				f.Value = "NOK"
			}
			f.Options = []Option{{"NOK", "NOK — Norwegian krone"}, {"EUR", "EUR — Euro"}}
		case "scenario":
			f.Value = "correct"
			for _, v := range []string{"correct", "discontinued", "wrong-total", "missing-citation", "outdated", "malformed", "hostile"} {
				f.Options = append(f.Options, Option{v, v})
			}
		case "disposition":
			for _, v := range []string{"restock", "repair", "replace", "reject"} {
				f.Options = append(f.Options, Option{v, v})
			}
		case "resource":
			f.Options = []Option{{"installation-a", "Installation team A"}, {"installation-b", "Installation team B"}}
		case "owner":
			for _, p := range personas {
				if !contains([]string{"customer", "supplier", "auditor"}, p.Role) {
					f.Options = append(f.Options, Option{p.ID, p.Name + " · " + p.Role})
				}
			}
		case "site":
			for _, site := range objects(r.Data, "sites") {
				f.Options = append(f.Options, Option{str(site, "id"), str(site, "name") + " · " + str(site, "contact")})
			}
		case "line":
			for _, line := range objects(r.Data, "lines") {
				f.Options = append(f.Options, Option{str(line, "id"), str(line, "site") + " · " + describeInt(num(line, "quantity")) + " units"})
			}
		case "offer":
			options, err := recordsWhere(s.store.db, `org=? AND kind='offers' AND json_extract(data,'$.order')=? AND status='submitted' ORDER BY title,id`, a.Org, r.ID)
			if err == nil {
				for _, option := range options {
					f.Options = append(f.Options, Option{option.ID, offerSummary(option)})
				}
			}
		case "nodes", "edges":
			f.Value = encoded(r.Data[f.Key])
		case "branch":
			nodes := objects(r.Data, "nodes")
			index := int(num(r.Data, "index"))
			if index >= 0 && index < len(nodes) {
				for _, edge := range objects(r.Data, "edges") {
					if str(edge, "from") == str(nodes[index], "id") {
						f.Options = append(f.Options, Option{str(edge, "to"), str(edge, "label") + " → " + str(edge, "to")})
					}
				}
			}
		case "zone":
			f.Value = "Europe/Oslo"
		case "customer", "supplier", "product", "warehouse", "purchase", "dependency", "target":
			lookup := map[string]string{"customer": "customers", "supplier": "suppliers", "product": "products", "warehouse": "warehouses", "purchase": "purchases", "dependency": "work-items"}[f.Key]
			if lookup != "" {
				where, args := scopeSQL(a)
				options, e := recordsWhere(s.store.db, where+` AND kind=? ORDER BY title,id LIMIT 100`, append(args, lookup)...)
				if e == nil {
					for _, option := range options {
						f.Options = append(f.Options, Option{option.ID, option.Title})
					}
				}
				f.Hint += " First 100 choices; use an exact record ID for others."
			}
		}
		if f.Key == "quantity" && r.Kind == "orders" {
			var reserved int64
			_ = s.store.db.QueryRow(`SELECT COALESCE(sum(quantity),0) FROM reservations WHERE org=? AND order_id=?`, r.Org, r.ID).Scan(&reserved)
			f.Value = describeInt(max(0, orderedQuantity(r)-deliveredQuantity(r)-reserved))
		}
		if f.Key == "amount" {
			f.Value = describeInt(num(r.Data, "total") - num(r.Data, "paid"))
		}
	}
}

func (s *Server) presentation(a Actor, r Record) ([]Fact, []Section) {
	facts := []Fact{{"Revision", strconv.Itoa(r.Revision)}, {"Last saved", r.Updated}}
	sections := []Section{}
	if r.Kind == "stock" {
		rows, e := s.store.db.Query(`SELECT at,quantity,reason,record FROM movements WHERE org=? AND batch=? ORDER BY at,id LIMIT 100`, r.Org, r.ID)
		if e == nil {
			section := Section{Title: "Stock movement ledger · first 100", Columns: []string{"Time", "Quantity", "Reason", "Source record"}, Rows: [][]string{}}
			for rows.Next() {
				var at, reason, source string
				var quantity int64
				if rows.Scan(&at, &quantity, &reason, &source) == nil {
					section.Rows = append(section.Rows, []string{at, describeInt(quantity), reason, source})
				}
			}
			rows.Close()
			sections = append(sections, section)
		}
		rows, e = s.store.db.Query(`SELECT order_id,quantity FROM reservations WHERE org=? AND batch=? AND quantity>0 ORDER BY order_id`, r.Org, r.ID)
		if e == nil {
			section := Section{Title: "Active reservations", Columns: []string{"Order", "Quantity"}, Rows: [][]string{}}
			for rows.Next() {
				var order string
				var quantity int64
				if rows.Scan(&order, &quantity) == nil {
					section.Rows = append(section.Rows, []string{order, describeInt(quantity)})
				}
			}
			rows.Close()
			sections = append(sections, section)
		}
	}
	if r.Kind == "orders" && a.Role != "customer" && a.Role != "supplier" {
		offers, e := recordsWhere(s.store.db, `org=? AND kind='offers' AND json_extract(data,'$.order')=? ORDER BY title,id`, r.Org, r.ID)
		if e == nil && len(offers) > 0 {
			section := Section{Title: "Supplier comparison · original offers", Columns: []string{"Offer ID", "Supplier", "Available", "Minimum", "Unit price", "Shipping", "Delivery", "Constraint"}, Rows: [][]string{}}
			for _, offer := range offers {
				constraint := "Within original delivery date"
				if str(offer.Data, "due") > str(r.Data, "due") {
					constraint = "Later than original promise; customer-approved change required"
				}
				section.Rows = append(section.Rows, []string{offer.ID, offer.Supplier, describeInt(num(offer.Data, "quantity")), describeInt(num(offer.Data, "minimum")), humanAmount(num(offer.Data, "price"), str(offer.Data, "currency")), humanAmount(num(offer.Data, "shipping"), str(offer.Data, "currency")), str(offer.Data, "due"), constraint})
			}
			sections = append(sections, section)
		}
	}
	if r.Kind == "bulk-jobs" {
		section := Section{Title: "Captured task outcomes", Columns: []string{"Task", "Before", "After", "Expected revision", "Result", "Reason"}, Rows: [][]string{}}
		for _, item := range objects(r.Data, "rows") {
			section.Rows = append(section.Rows, []string{str(item, "title"), str(item, "before"), str(item, "after"), describeInt(num(item, "revision")), str(item, "status"), str(item, "reason")})
		}
		sections = append(sections, section)
	}
	labels := map[string]string{"due": "Original delivery date", "revisedDue": "Revised delivery date", "currency": "Currency", "financial": "Settlement", "exception": "Exception", "quantity": "Quantity", "received": "Received", "damaged": "Damaged", "unallocated": "Unallocated at last allocation", "owner": "Responsible", "provider": "Provider", "policy": "Automation policy", "field": "Proposed field", "before": "Before", "after": "After", "evidenceRevision": "Evidence revision", "definitionRevision": "Definition revision", "index": "Completed steps", "disposition": "Disposition", "reference": "Invoice reference", "configuration": "Configuration version", "format": "Numeric format", "count": "Rows", "start": "Start (UTC)", "end": "End (UTC)", "zone": "Appointment time zone", "resource": "Installation team", "visibility": "Visibility", "approvedBy": "Approved by", "quotationRevision": "Accepted offer revision"}
	keys := []string{}
	for k := range labels {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	for _, k := range keys {
		if v, ok := r.Data[k]; ok {
			facts = append(facts, Fact{labels[k], fmt.Sprint(v)})
		}
	}
	for _, k := range []string{"total", "paid", "price", "cost", "amount"} {
		if _, ok := r.Data[k]; ok {
			facts = append(facts, Fact{strings.ToUpper(k[:1]) + k[1:], humanAmount(num(r.Data, k), str(r.Data, "currency"))})
		}
	}
	if r.Kind == "stock" {
		balance, reserved, e := stockBalance(s.store.db, r.Org, r.ID)
		if e == nil {
			available := max(0, balance-reserved)
			if r.Status != "available" {
				available = 0
			}
			facts = append(facts, Fact{"On hand", describeInt(balance)}, Fact{"Reserved", describeInt(reserved)}, Fact{"Eligible available", describeInt(available)})
		}
	}
	if lines := objects(r.Data, "lines"); len(lines) > 0 {
		section := Section{Title: "Delivery lines", Columns: []string{"Site", "Product", "Ordered", "Delivered", "Unit price", "Discount", "Line net"}, Rows: [][]string{}}
		for _, l := range lines {
			p, e := getRecord(s.store.db, r.Org, str(l, "product"))
			product := str(l, "product")
			if e == nil {
				product = p.Title
			}
			section.Rows = append(section.Rows, []string{str(l, "site"), product, describeInt(num(l, "quantity")), describeInt(num(l, "delivered")), humanAmount(num(l, "price"), str(r.Data, "currency")), fmt.Sprintf("%.2f%%", float64(num(l, "discount"))/100), humanAmount(lineTotal([]Object{l}), str(r.Data, "currency"))})
		}
		sections = append(sections, section)
	}
	for _, group := range []struct {
		key, title   string
		keys, labels []string
	}{
		{"sites", "Delivery sites", []string{"id", "name", "contact", "access"}, []string{"ID", "Location", "Contact", "Access window"}},
		{"nodes", "Frozen process steps", []string{"id", "kind", "label", "role", "action"}, []string{"ID", "Kind", "Step", "Review role", "Binding"}},
		{"steps", "Completed attempts", []string{"node", "kind", "actor", "at", "evidence"}, []string{"Node", "Kind", "Actor", "Time", "Evidence"}},
		{"rows", "Captured import plan", []string{"row", "sku", "before", "after", "currency", "revision"}, []string{"Original row", "SKU", "Before (minor)", "After (minor)", "Currency", "Expected revision"}},
		{"allocations", "Batch traceability", []string{"batch", "quantity"}, []string{"Batch", "Dispatched"}},
	} {
		if r.Kind == "bulk-jobs" && group.key == "rows" {
			continue
		}
		items := objects(r.Data, group.key)
		if len(items) == 0 {
			continue
		}
		section := Section{Title: group.title, Columns: group.labels, Rows: [][]string{}}
		for _, item := range items {
			row := []string{}
			for _, k := range group.keys {
				v := item[k]
				if v == nil {
					v = ""
				}
				row = append(row, fmt.Sprint(v))
			}
			section.Rows = append(section.Rows, row)
		}
		sections = append(sections, section)
	}
	return facts, sections
}

func auditEntries(db DB, org, record string, limit int) ([]AuditEntry, error) {
	where := "org=?"
	args := []any{org}
	if record != "" {
		where += " AND record=?"
		args = append(args, record)
	}
	args = append(args, limit)
	rows, e := db.Query(`SELECT id,actor,action,record,revision,at,summary,command FROM audit WHERE `+where+` ORDER BY id DESC LIMIT ?`, args...)
	if e != nil {
		return nil, e
	}
	defer rows.Close()
	out := []AuditEntry{}
	for rows.Next() {
		var entry AuditEntry
		if e = rows.Scan(&entry.ID, &entry.Actor, &entry.Action, &entry.Record, &entry.Revision, &entry.At, &entry.Summary, &entry.Command); e != nil {
			return nil, e
		}
		out = append(out, entry)
	}
	return out, rows.Err()
}
func (s *Server) auditList(w http.ResponseWriter, r *http.Request, a Actor) {
	if a.Role == "customer" || a.Role == "supplier" {
		respondError(w, fail(403, "forbidden", "Internal audit history is not shared with external contacts."))
		return
	}
	items, e := auditEntries(s.store.db, a.Org, r.URL.Query().Get("record"), 100)
	if e != nil {
		respondError(w, e)
		return
	}
	respond(w, 200, items)
}

func (s *Server) draft(w http.ResponseWriter, r *http.Request, a Actor) {
	if r.Method == "GET" {
		record, action := r.URL.Query().Get("record"), r.URL.Query().Get("action")
		if strings.HasPrefix(record, "new:") {
			definition, ok := createAction(strings.TrimPrefix(record, "new:"))
			if !ok || !contains(definition.Roles, a.Role) {
				respondError(w, fail(403, "forbidden", "This draft is not available under your current role."))
				return
			}
		} else {
			if _, e := authorized(s.store.db, a, record); e != nil {
				respondError(w, e)
				return
			}
		}
		var fields string
		var revision int
		e := s.store.db.QueryRow(`SELECT fields,revision FROM drafts WHERE org=? AND actor=? AND record=? AND action=?`, a.Org, a.ID, record, action).Scan(&fields, &revision)
		if errors.Is(e, sql.ErrNoRows) {
			respond(w, 200, Object{"fields": map[string]string{}, "revision": 0})
			return
		}
		if e != nil {
			respondError(w, e)
			return
		}
		var data map[string]string
		_ = json.Unmarshal([]byte(fields), &data)
		respond(w, 200, Object{"fields": data, "revision": revision})
		return
	}
	if r.Method != "POST" {
		respondError(w, fail(405, "method", "Unsupported draft method."))
		return
	}
	var input struct {
		Record   string            `json:"record"`
		Action   string            `json:"action"`
		Revision int               `json:"revision"`
		Fields   map[string]string `json:"fields"`
	}
	if e := readJSON(w, r, &input); e != nil {
		respondError(w, e)
		return
	}
	if strings.HasPrefix(input.Record, "new:") {
		definition, ok := createAction(strings.TrimPrefix(input.Record, "new:"))
		if !ok || !contains(definition.Roles, a.Role) {
			respondError(w, fail(403, "forbidden", "This draft is not available under your current role."))
			return
		}
	} else {
		if _, e := authorized(s.store.db, a, input.Record); e != nil {
			respondError(w, e)
			return
		}
	}
	_, e := s.store.db.Exec(`INSERT INTO drafts VALUES(?,?,?,?,?,?,?) ON CONFLICT(org,actor,record,action) DO UPDATE SET revision=excluded.revision,fields=excluded.fields,updated=excluded.updated`, a.Org, a.ID, input.Record, input.Action, input.Revision, encoded(input.Fields), now())
	if e != nil {
		respondError(w, e)
		return
	}
	respond(w, 200, Object{"saved": true, "message": "Draft saved. No business action has been submitted."})
}

func safeCSV(value string) string {
	trimmed := strings.TrimLeft(value, " \t\r\n")
	if trimmed != "" && strings.ContainsAny(trimmed[:1], "=+-@") {
		return "'" + value
	}
	return value
}
func (s *Server) export(w http.ResponseWriter, r *http.Request, a Actor) {
	kind := r.URL.Query().Get("kind")
	if !contains(resourceKinds, kind) {
		respondError(w, invalid("kind", "Choose a supported resource family."))
		return
	}
	q, e := parseQuery(r)
	if e != nil {
		respondError(w, e)
		return
	}
	where, args := queryWhere(a, kind, q)
	tx, e := s.store.db.Begin()
	if e != nil {
		respondError(w, e)
		return
	}
	defer tx.Rollback()
	records, e := recordsWhere(tx, where+` ORDER BY `+q.Sort+` `+q.Direction+`,id`, args...)
	if e != nil {
		respondError(w, e)
		return
	}
	var buffer strings.Builder
	writer := csv.NewWriter(&buffer)
	_ = writer.Write([]string{"id", "title", "status", "revision", "snapshot"})
	at := now()
	for _, record := range records {
		_ = writer.Write([]string{record.ID, safeCSV(record.Title), record.Status, strconv.Itoa(record.Revision), at})
	}
	writer.Flush()
	if e = writer.Error(); e != nil {
		respondError(w, e)
		return
	}
	_, e = tx.Exec(`INSERT INTO audit(org,actor,command,action,record,revision,at,origin,summary) VALUES(?,?,?,?,?,?,?,?,?)`, a.Org, a.ID, newID("export"), "export", "", 0, at, "human", fmt.Sprintf("%d authorized %s records; query %s", len(records), kind, encoded(q)))
	if e != nil {
		respondError(w, e)
		return
	}
	if e = tx.Commit(); e != nil {
		respondError(w, e)
		return
	}
	w.Header().Set("Content-Type", "text/csv; charset=utf-8")
	w.Header().Set("Content-Disposition", mime.FormatMediaType("attachment", map[string]string{"filename": "harbor-" + kind + ".csv"}))
	_, _ = io.WriteString(w, buffer.String())
}

func (s *Server) file(w http.ResponseWriter, r *http.Request, a Actor, parts []string) {
	if r.Method == "GET" && len(parts) == 2 {
		s.downloadFile(w, r, a, parts[1])
		return
	}
	if r.Method == "POST" && len(parts) == 3 && parts[2] == "stage" {
		s.stageFile(w, r, a, parts[1])
		return
	}
	respondError(w, fail(405, "method", "Unsupported file operation."))
}
