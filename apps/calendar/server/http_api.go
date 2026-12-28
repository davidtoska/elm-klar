package main

import (
	"bytes"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	klar "github.com/davidtoska/elm-klar/klar-go"
	"io"
	"log"
	"mime"
	"net/http"
	"strings"
	"time"
)

// Problem is klar-go's error body {code, message, fields, current} with the HTTP status (K1a).
type Problem = klar.Problem

func newProblem(status int, code, message string) *Problem {
	return &Problem{Status: status, Code: code, Message: message, Fields: map[string]string{}}
}

func writeProblem(w http.ResponseWriter, p *Problem) {
	body := object{"code": p.Code, "message": p.Message, "fields": p.Fields}
	if p.Current != nil {
		body["current"] = p.Current
	}
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(p.Status)
	json.NewEncoder(w).Encode(body)
}

// Ctx is what a handler of the route table gets. The transaction is the only way to the
// database: no code path takes a.store.db while it is open, because the pool is one
// connection (DEVIATION from COMMON 1.2, plan section 6).
type Ctx struct {
	a       *application
	w       http.ResponseWriter
	r       *http.Request
	tx      *sql.Tx
	user    *principal // nil on a public route
	behalf  *principal // whom a delegate acts for (delegates.go)
	actor   *principal // who the audit row names when it is not the user (the ticker: System)
	params  map[string]string
	lang    string
	key     string // the Idempotency-Key of a write
	body    []byte
	status  int // success status; 0 means 200
	replay  any // what a repeat of this write is answered with, when the answer holds a secret
	audited bool
	week    map[string][][2]int // companyWeek, once it is read
	note    string              // what the guests are told when a meeting is cancelled
}

type handler func(c *Ctx) (any, error)

// unchanged is what a handler says when all was already as the request wants it: the page sends such a
// press under a new key (Klar.Api.writeAnew), and a second one leaves no row in the audit log.
func (c *Ctx) unchanged() { c.audited = true }

// now is the server clock (--clock), never time.Now() in a handler.
func (c *Ctx) now() time.Time { return c.a.clock() }

// decode reads the JSON body into dst; an unknown field is a 400.
func (c *Ctx) decode(dst any) error {
	raw := bytes.TrimSpace(c.body)
	if len(raw) == 0 {
		raw = []byte("{}")
	}
	decoder := json.NewDecoder(bytes.NewReader(raw))
	decoder.DisallowUnknownFields()
	if err := decoder.Decode(dst); err != nil {
		return newProblem(400, "badRequest", c.say("badRequest"))
	}
	return nil
}

// require is the check a handler makes for a permission that depends on the body.
func (c *Ctx) require(permission string) error {
	if c.user == nil {
		return newProblem(401, "unauthenticated", c.say("unauthenticated"))
	}
	if !c.user.can(permission) {
		return newProblem(403, "forbidden", c.say("forbidden", permissionName(c.lang, permission)))
	}
	return nil
}

// route kinds: the wrappers of COMMON 1.6. read is a GET; write changes data and takes an
// Idempotency-Key; query is a POST that only reads and takes no key; public is a write without a
// session, which keeps its own replies (booking_public.go).
const (
	kindRead   = "read"
	kindWrite  = "write"
	kindQuery  = "query"
	kindPublic = "public"
)

type route struct {
	kind, method, pattern, permission string
	handler                           handler
}

func validateRoute(r route) error {
	if r.permission != permNone && r.permission != permSignedIn && !knownPermission(r.permission) {
		return errors.New("route " + r.method + " " + r.pattern + " has no known permission")
	}
	if (r.kind == kindPublic || r.kind == kindWrite) && (r.kind == kindPublic) != (r.permission == permNone) {
		return errors.New("route " + r.pattern + ": a write without a session is a public one")
	}
	switch r.kind {
	case kindRead:
		if r.method != http.MethodGet {
			return errors.New("read route " + r.pattern + " must be GET")
		}
	case kindWrite:
		if r.method == http.MethodGet {
			return errors.New("write route " + r.pattern + " cannot be GET")
		}
	case kindQuery, kindPublic:
		if r.method != http.MethodPost {
			return errors.New("route " + r.pattern + " must be POST")
		}
	default:
		return errors.New("route " + r.pattern + " has an unknown kind")
	}
	if r.handler == nil {
		return errors.New("route " + r.pattern + " has no handler")
	}
	return nil
}

// matchPattern matches a path (prefix already removed, escaped) against a pattern with
// {name} segments and an optional last {name...} that takes the rest.
func matchPattern(pattern, path string) (map[string]string, bool) {
	ps := strings.Split(strings.Trim(pattern, "/"), "/")
	segs := strings.Split(strings.Trim(path, "/"), "/")
	params := map[string]string{}
	for i, p := range ps {
		if strings.HasPrefix(p, "{") && strings.HasSuffix(p, "...}") {
			if i >= len(segs) {
				return nil, false
			}
			rest, err := unescapeAll(segs[i:])
			if err != nil {
				return nil, false
			}
			params[p[1:len(p)-4]] = strings.Join(rest, "/")
			return params, true
		}
		if i >= len(segs) {
			return nil, false
		}
		if strings.HasPrefix(p, "{") && strings.HasSuffix(p, "}") {
			one, err := unescapeAll(segs[i : i+1])
			if err != nil || one[0] == "" {
				return nil, false
			}
			params[p[1:len(p)-1]] = one[0]
			continue
		}
		if p != segs[i] {
			return nil, false
		}
	}
	return params, len(segs) == len(ps)
}

// serveAPI runs the route of the table that matches, and reports false when none does so
// the legacy routes answer exactly as before.
func (a *application) serveAPI(w http.ResponseWriter, r *http.Request, path string) bool {
	// An address written out wins over one with {parts}, whatever file registered it first.
	for _, parts := range []bool{false, true} {
		for _, rt := range a.routes() {
			if rt.method != r.Method || strings.Contains(rt.pattern, "{") != parts {
				continue
			}
			if params, ok := matchPattern(rt.pattern, path); ok {
				a.run(w, r, rt, params)
				return true
			}
		}
	}
	return false
}

// authenticate resolves the session cookie to a principal inside the transaction.
func authenticate(tx *sql.Tx, r *http.Request, since int64) (*principal, error) {
	cookie, err := r.Cookie(sessionCookie)
	if err != nil || cookie.Value == "" {
		return nil, sql.ErrNoRows
	}
	var raw string
	if err = tx.QueryRow("SELECT users.record FROM sessions JOIN users ON users.email=sessions.email WHERE sessions.token=? AND sessions.created_utc>?", sessionKey(cookie.Value), since).Scan(&raw); err != nil {
		return nil, err
	}
	var u user
	if err = json.Unmarshal([]byte(raw), &u); err != nil {
		return nil, err
	}
	role := "employee"
	err = tx.QueryRow("SELECT role FROM work_employees WHERE email=?", u.Email).Scan(&role)
	if err != nil && err != sql.ErrNoRows {
		return nil, err
	}
	return &principal{Email: u.Email, Name: u.Name, Role: role}, nil
}

const apiBodyLimit = 1 << 20

// run is the read, write and query wrapper: one transaction from authentication to
// commit, in which the handler, its audit rows and the stored idempotent answer all live.
func (a *application) run(w http.ResponseWriter, r *http.Request, rt route, params map[string]string) {
	c := &Ctx{a: a, w: w, r: r, params: params, lang: langOf(r)}
	if problem := a.execute(c, rt); problem != nil {
		writeProblem(w, problem)
	}
}

func (a *application) execute(c *Ctx, rt route) *Problem {
	fail := func(err error) *Problem {
		var p *Problem
		if errors.As(err, &p) {
			return p
		}
		if rb, ok := asRoomBusy(err); ok {
			return roomProblem(c, rb)
		}
		log.Printf("calendar: %s %s: %v", c.r.Method, c.r.URL.Path, err)
		return newProblem(500, "internal", c.say("internal"))
	}
	tx, err := a.store.db.Begin()
	if err != nil {
		return fail(err)
	}
	defer tx.Rollback()
	c.tx = tx
	if rt.permission != permNone {
		user, err := authenticate(tx, c.r, a.sessionSince())
		if err != nil {
			if err == sql.ErrNoRows {
				return fail(newProblem(401, "unauthenticated", c.say("unauthenticated")))
			}
			return fail(err)
		}
		c.user = user
		if rt.permission != permSignedIn {
			if err = c.require(rt.permission); err != nil {
				return fail(err)
			}
		}
	}
	hash := ""
	if rt.kind != kindRead {
		mt, _, _ := mime.ParseMediaType(c.r.Header.Get("Content-Type"))
		if mt != "application/json" {
			return fail(newProblem(415, "unsupportedMedia", c.say("unsupportedMedia")))
		}
		limit := int64(apiBodyLimit)
		if rt.kind == kindPublic {
			limit = publicBodyLimit
		}
		if rt.kind == kindWrite || rt.kind == kindPublic {
			c.key = c.r.Header.Get(idempotencyHeader)
			if len(c.key) < 1 || len(c.key) > 120 {
				return fail(newProblem(400, "idempotencyKeyRequired", c.say("idempotencyRequired")))
			}
		}
		raw, err := io.ReadAll(http.MaxBytesReader(c.w, c.r.Body, limit))
		if err != nil {
			var tooLarge *http.MaxBytesError
			if errors.As(err, &tooLarge) {
				return fail(newProblem(413, "payloadTooLarge", c.say("tooLarge")))
			}
			return fail(newProblem(400, "badRequest", c.say("badRequest")))
		}
		c.body = raw
		sum := sha256.Sum256(raw)
		hash = hex.EncodeToString(sum[:])
	}
	target := c.r.URL.RequestURI()
	if rt.kind == kindWrite {
		var method, path, storedHash, stored string
		var status int
		err = tx.QueryRow("SELECT method,path,body_hash,status,body FROM api_idempotency WHERE user_id=? AND key=?", c.user.Email, c.key).
			Scan(&method, &path, &storedHash, &status, &stored)
		if err == nil {
			if method != c.r.Method || path != target || storedHash != hash {
				return fail(newProblem(422, "idempotencyKeyReused", c.say("idempotencyReused")))
			}
			c.w.Header().Set("Idempotent-Replay", "true")
			c.respond(status, []byte(stored))
			return nil
		}
		if err != sql.ErrNoRows {
			return fail(err)
		}
	}
	result, err := rt.handler(c)
	if err != nil {
		return fail(err)
	}
	status := c.status
	if status == 0 {
		status = http.StatusOK
	}
	var encoded []byte
	if result == nil {
		status = http.StatusNoContent
	} else if raw, ok := result.(*rawBody); ok {
		encoded = raw.data
	} else if encoded, err = json.Marshal(result); err != nil {
		return fail(err)
	} else {
		encoded = append(encoded, '\n')
	}
	if rt.kind == kindWrite {
		kept := encoded
		if c.replay != nil {
			if kept, err = json.Marshal(c.replay); err != nil {
				return fail(err)
			}
		}
		if !c.audited {
			if err = c.audit("request.write", "request", "", c.r.Method+" "+c.r.URL.Path, nil); err != nil {
				return fail(err)
			}
		}
		_, err = tx.Exec("INSERT INTO api_idempotency(user_id,key,method,path,body_hash,status,body,at) VALUES(?,?,?,?,?,?,?,?)",
			c.user.Email, c.key, c.r.Method, target, hash, status, string(kept), c.now().UnixMilli())
		if err != nil {
			return fail(err)
		}
	}
	if err = tx.Commit(); err != nil {
		return fail(err)
	}
	c.respond(status, encoded)
	return nil
}

func (c *Ctx) respond(status int, body []byte) {
	c.w.Header().Set("Cache-Control", "no-store")
	if status == http.StatusNoContent || len(body) == 0 {
		c.w.WriteHeader(status)
		return
	}
	if c.w.Header().Get("Content-Type") == "" {
		c.w.Header().Set("Content-Type", "application/json; charset=utf-8")
	}
	c.w.WriteHeader(status)
	_, _ = c.w.Write(body)
}
