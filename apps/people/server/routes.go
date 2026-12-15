package main

import (
	"crypto/sha256"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"mime"
	"net/http"
	"strings"
	"time"
)

// Route kinds (COMMON 1.6). A route reaches the mux only through register, and
// register refuses a route without a permission.
const (
	kindRead  = "read"  // a GET
	kindWrite = "write" // a change: one transaction, Idempotency-Key, audit
	kindQuery = "query" // a POST that only reads: JSON body, no key, no transaction
)

// publicRoute marks a route that needs no session.
const publicRoute = "-"

type routeDef struct {
	kind    string
	method  string
	pattern string
	perm    string
	noKey   bool // sign-in and the demo switch take no Idempotency-Key
	handle  handler
}

// routeTable is the one list of API routes. Tests walk it.
func (s *Server) routeTable() []routeDef {
	r := func(pattern, perm string, h handler) routeDef {
		return routeDef{kindRead, "GET", pattern, perm, false, h}
	}
	w := func(method, pattern, perm string, h handler) routeDef {
		return routeDef{kindWrite, method, pattern, perm, false, h}
	}
	t := []routeDef{
		r("/api/health", publicRoute, s.health),
		{kindWrite, "POST", "/api/session", publicRoute, true, s.signIn},
		w("DELETE", "/api/session", "directory.view", s.signOut),
		r("/api/session", "directory.view", s.session),
		r("/api/me", "directory.view", s.session),
		w("PUT", "/api/preferences", "directory.view", s.savePreferences),
		w("PUT", "/api/me/preferences", "directory.view", s.savePreferences),
		r("/api/roles", "directory.view", s.listRoles),
		w("PUT", "/api/roles/grants", "roles.manage", s.saveGrants),

		r("/api/employees", "directory.view", s.listEmployees),
		r("/api/employee-options", "directory.view", s.employeeOptions),
		r("/api/employees/{id}", "directory.view", s.getEmployee),
		r("/api/employees/{id}/history", "directory.view", s.employeeHistory),
		r("/api/employees/{id}/onboarding", "checklists.work", s.employeeOnboarding),
		w("PUT", "/api/employees/{id}", "profile.editOwn", s.updateEmployee),
		r("/api/employees/{id}/records", "directory.view", s.employeeRecords),
		r("/api/employees/{id}/reports", "directory.view", s.employeeReports),
		r("/api/employees/{id}/change-preview", "directory.view", s.changePreview),
		r("/api/employees/{id}/trail", "directory.view", s.employeeTrail),
		r("/api/employees/{id}/access-log", "directory.view", s.employeeAccessLog),
		w("POST", "/api/employees/{id}/changes", "directory.view", s.createChange),
		w("DELETE", "/api/employees/{id}/changes/{recordId}", "directory.view", s.cancelScheduled),
		w("POST", "/api/employees/{id}/termination", "employment.change", s.terminate),
		w("DELETE", "/api/employees/{id}/termination", "employment.change", s.undoTermination),

		r("/api/departments", "directory.view", s.listDepartments),
		r("/api/departments/{id}", "directory.view", s.getDepartment),
		w("POST", "/api/departments", "org.manage", s.createDepartment),
		w("PUT", "/api/departments/{id}", "org.manage", s.updateDepartment),
		w("DELETE", "/api/departments/{id}", "org.manage", s.deleteDepartment),

		r("/api/leave/types", "leave.request", s.leaveTypes),
		r("/api/leave/balances/me", "leave.request", s.myBalances),
		r("/api/leave/ledger", "leave.request", s.leaveLedger),
		r("/api/employees/{id}/leave-balances", "directory.view", s.employeeLeaveBalances),
		r("/api/leave/preview", "leave.request", s.leavePreview),
		r("/api/leave/requests", "directory.view", s.listLeave),
		r("/api/leave/requests/{id}", "directory.view", s.getLeave),
		w("POST", "/api/leave/requests", "leave.request", s.createLeave),
		w("PUT", "/api/leave/requests/{id}", "leave.request", s.updateLeave),
		w("POST", "/api/leave/requests/{id}/cancel", "leave.request", s.cancelLeave),
		r("/api/holidays", "calendar.view", s.holidayList),

		r("/api/reviews", "reviews.participate", s.listReviews),
		w("POST", "/api/reviews", "reviews.participate", s.createReview),
		w("PUT", "/api/reviews/{id}", "reviews.participate", s.updateReview),
		w("POST", "/api/reviews/{id}/submit", "reviews.participate", s.submitReview),

		r("/api/onboarding", "checklists.work", s.onboardingSummary),
		w("PUT", "/api/onboarding-tasks/{id}", "checklists.work", s.setTask),

		r("/api/audit", "audit.view", s.listAudit),
		r("/api/dashboard", "directory.view", s.dashboard),
		r("/api/search", "directory.view", s.search),
	}
	if s.demo {
		t = append(t,
			r("/api/demo-users", publicRoute, s.demoUsers),
			routeDef{kindWrite, "POST", "/api/demo-session", "directory.view", true, s.demoSession},
		)
	}
	return t
}

// register puts every route on the mux. An unknown /api/ path is a JSON 404.
func (s *Server) register() {
	s.routes = s.routeTable()
	for _, rt := range s.routes {
		if rt.perm == "" {
			panic("route without a permission: " + rt.method + " " + rt.pattern)
		}
		s.mux.HandleFunc(rt.method+" "+rt.pattern, s.wrap(rt))
	}
	s.mux.HandleFunc("/api/", func(w http.ResponseWriter, r *http.Request) {
		writeError(w, r, notFound("The endpoint"))
	})
	s.mux.HandleFunc("/", s.static)
}

func (s *Server) wrap(rt routeDef) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		q := &req{w: w, r: r, s: s}
		s.ensureRolled()
		if rt.perm != publicRoute {
			q.user = s.authenticate(r)
			if q.user == nil {
				writeError(w, r, httpErr(401, "unauthenticated", "Sign in to continue."))
				return
			}
			if !q.user.can(rt.perm) {
				writeError(w, r, forbidden())
				return
			}
		}
		if rt.kind == kindRead {
			result, err := rt.handle(q, s.db)
			if err != nil {
				writeError(w, r, err)
				return
			}
			writeJSON(w, 200, result)
			return
		}
		raw, err := io.ReadAll(http.MaxBytesReader(w, r.Body, maxBody))
		if err != nil {
			writeError(w, r, httpErr(413, "payloadTooLarge", "The request body is too large."))
			return
		}
		q.body = raw
		if len(raw) > 0 {
			if mt, _, _ := mime.ParseMediaType(r.Header.Get("Content-Type")); mt != "application/json" {
				writeError(w, r, httpErr(415, "unsupportedMedia", "Send the body as application/json."))
				return
			}
		}
		if rt.kind == kindQuery {
			result, err := rt.handle(q, s.db)
			if err != nil {
				writeError(w, r, err)
				return
			}
			writeJSON(w, 200, result)
			return
		}
		s.runWrite(q, rt)
	}
}

// runWrite runs a write handler in one transaction together with the audit rows
// it writes and the idempotency record. Failed requests store nothing.
func (s *Server) runWrite(q *req, rt routeDef) {
	key := q.r.Header.Get(idempotencyHeader)
	if key == "" && !rt.noKey {
		writeError(q.w, q.r, httpErr(400, "idempotencyKeyRequired", "Send an Idempotency-Key header with every write."))
		return
	}
	if len(key) > 120 {
		writeError(q.w, q.r, httpErr(400, "idempotencyKeyInvalid", "The Idempotency-Key must be 1 to 120 characters."))
		return
	}
	tx, err := s.db.Begin()
	if err != nil {
		writeError(q.w, q.r, err)
		return
	}
	defer tx.Rollback()
	bodyHash := ""
	if key != "" && q.user != nil {
		sum := sha256.Sum256(q.body)
		bodyHash = fmt.Sprintf("%x", sum[:])
		var method, path, hash string
		var status int
		var body string
		err := tx.QueryRow(`SELECT method,path,body_hash,status,body FROM idempotency WHERE user_id=? AND key=?`, q.user.ID, key).Scan(&method, &path, &hash, &status, &body)
		if err == nil {
			if method != q.r.Method || path != q.r.URL.Path || hash != bodyHash {
				writeError(q.w, q.r, httpErr(422, "idempotencyKeyReused", "This Idempotency-Key was already used for another request."))
				return
			}
			q.w.Header().Set("Idempotent-Replay", "true")
			if status == http.StatusNoContent {
				q.w.WriteHeader(status)
				return
			}
			writeRaw(q.w, status, []byte(body))
			return
		} else if !errors.Is(err, sql.ErrNoRows) {
			writeError(q.w, q.r, err)
			return
		}
	}
	result, err := rt.handle(q, tx)
	if err != nil {
		writeError(q.w, q.r, err)
		return
	}
	// A change that did not write its own audit row gets a generic one.
	if !q.audited && q.user != nil {
		if err := q.audit(tx, "change", "request", 0, q.r.Method+" "+q.r.URL.Path); err != nil {
			writeError(q.w, q.r, err)
			return
		}
	}
	status := 200
	if c, ok := result.(created); ok {
		status, result = 201, c.body
	}
	var raw []byte
	if result == nil {
		status = 204
	} else if raw, err = json.Marshal(result); err != nil {
		writeError(q.w, q.r, err)
		return
	}
	if bodyHash != "" {
		if _, err = tx.Exec(`INSERT INTO idempotency(user_id,key,method,path,body_hash,status,body,at) VALUES(?,?,?,?,?,?,?,?)`, q.user.ID, key, q.r.Method, q.r.URL.Path, bodyHash, status, string(raw), s.stamp()); err != nil {
			writeError(q.w, q.r, err)
			return
		}
	}
	if err = tx.Commit(); err != nil {
		writeError(q.w, q.r, err)
		return
	}
	for _, f := range q.afterCommit {
		f()
	}
	if status == 204 {
		q.w.WriteHeader(204)
		return
	}
	writeRaw(q.w, status, raw)
}

// health needs no session: it proves the database answers.
func (s *Server) health(q *req, db DB) (any, error) {
	var one, schema int
	if err := db.QueryRow(`SELECT 1`).Scan(&one); err != nil {
		return nil, err
	}
	if err := db.QueryRow(`SELECT COALESCE(MAX(version),0) FROM migrations`).Scan(&schema); err != nil {
		return nil, err
	}
	return map[string]any{"status": "ok", "app": "people", "schema": schema}, nil
}

// pathFor fills the {id} placeholders of a pattern; tests use it.
func pathFor(pattern string, id int64) string {
	return strings.ReplaceAll(pattern, "{id}", fmt.Sprint(id))
}

func newServer(db *sql.DB, public string, now func() time.Time, demo bool) *Server {
	s := &Server{db: db, public: public, now: now, demo: demo, mux: http.NewServeMux(), failures: map[string][]time.Time{}}
	if err := s.loadGrants(); err != nil {
		panic("people: cannot read role_permissions: " + err.Error())
	}
	// Idempotency rows live for 24 hours (COMMON 1.8).
	_, _ = db.Exec(`DELETE FROM idempotency WHERE at<?`, now().UTC().Add(-24*time.Hour).Format(time.RFC3339))
	s.ensureRolled()
	if err := s.ensureLedger(); err != nil {
		panic("people: cannot build the leave ledger: " + err.Error())
	}
	s.register()
	return s
}
