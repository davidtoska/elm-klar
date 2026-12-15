package main

import (
	"bytes"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"errors"
	"io"
	"mime"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"
)

// The four ways to register a route (COMMON 1.6). read is a GET, write a change, query a
// POST that only reads. An upload route arrives with the first attachment slice.
const (
	kindRead  = "read"
	kindWrite = "write"
	kindQuery = "query"
)

type route struct {
	kind, method, pattern, permission string
	handler                           handler
	public                            bool // no session needed (health, sign-in, demo users)
	noKey                             bool // a write that takes no Idempotency-Key (sign-in, demo switch)
}

const maxBody = 1 << 20

func (s *Server) add(rt route) {
	s.table = append(s.table, rt)
	s.mux.HandleFunc(rt.method+" "+rt.pattern, func(w http.ResponseWriter, r *http.Request) { s.serve(w, r, rt) })
}

// read registers a GET that needs the permission.
func (s *Server) read(pattern, permission string, h handler) {
	s.add(route{kind: kindRead, method: "GET", pattern: pattern, permission: permission, handler: h})
}

// write registers a change: permission, Idempotency-Key, one transaction, audit row.
func (s *Server) write(method, pattern, permission string, h handler) {
	s.add(route{kind: kindWrite, method: method, pattern: pattern, permission: permission, handler: h})
}

// query registers a POST that only reads: a JSON body, a permission, no key, no writes.
func (s *Server) query(pattern, permission string, h handler) {
	s.add(route{kind: kindQuery, method: "POST", pattern: pattern, permission: permission, handler: h})
}

func (s *Server) serve(w http.ResponseWriter, r *http.Request, rt route) {
	user, err := s.authenticate(r)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if !rt.public && user == nil {
		writeProblem(w, r, fail(401, "unauthenticated", "Sign in to continue.", "Logg inn for å fortsette."))
		return
	}
	if !rt.public && rt.permission != "" && !user.can(rt.permission) {
		writeProblem(w, r, fail(403, "forbidden", "Your role may not do this.", "Rollen din har ikke lov til dette."))
		return
	}
	c := &Ctx{s: s, r: r, w: w, user: user, now: s.now()}
	if rt.kind == kindRead {
		c.db = s.db
		res, err := rt.handler(c)
		if err != nil {
			writeProblem(w, r, err)
			return
		}
		writeResult(w, res)
		return
	}
	if o := r.Header.Get("Origin"); o != "" {
		if u, err := url.Parse(o); err != nil || u.Host != r.Host {
			writeProblem(w, r, fail(403, "forbidden", "The request comes from another origin.", "Forespørselen kommer fra en annen opprinnelse."))
			return
		}
	}
	body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, maxBody))
	if err != nil {
		writeProblem(w, r, fail(413, "payloadTooLarge", "The request body is too large.", "Forespørselen er for stor."))
		return
	}
	if len(body) > 0 {
		if mt, _, _ := mime.ParseMediaType(r.Header.Get("Content-Type")); mt != "application/json" {
			writeProblem(w, r, fail(415, "unsupportedMedia", "Send the body as application/json.", "Send innholdet som application/json."))
			return
		}
	}
	r.Body = io.NopCloser(bytes.NewReader(body))
	if rt.kind == kindQuery {
		c.db = s.db
		res, err := rt.handler(c)
		if err != nil {
			writeProblem(w, r, err)
			return
		}
		writeResult(w, res)
		return
	}
	s.doWrite(c, rt, body)
}

// doWrite runs a change: serialised, in one transaction with the audit rows and the stored
// answer, and with replay of the stored answer when the same Idempotency-Key comes again.
func (s *Server) doWrite(c *Ctx, rt route, body []byte) {
	w, r := c.w, c.r
	key := r.Header.Get(idempotencyKey)
	if key == "" && !rt.noKey {
		writeProblem(w, r, fail(400, "idempotencyKeyRequired", "Send an Idempotency-Key header with every change.", "Send en Idempotency-Key-header med hver endring."))
		return
	}
	if len(key) > 120 {
		writeProblem(w, r, fail(400, "idempotencyKeyRequired", "The Idempotency-Key is at most 120 characters.", "Idempotency-Key kan være høyst 120 tegn."))
		return
	}
	c.key = key
	sum := sha256.Sum256(body)
	bodyHash := hex.EncodeToString(sum[:])
	s.mu.Lock()
	defer s.mu.Unlock()
	tx, err := s.db.Begin()
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	defer tx.Rollback()
	if key != "" && c.user != nil {
		var method, path, hash, stored string
		var status int
		err := tx.QueryRow(`SELECT method,path,body_hash,status,body FROM idempotency WHERE user_id=? AND key=?`, c.user.ID, key).Scan(&method, &path, &hash, &status, &stored)
		if err == nil {
			if method != r.Method || path != r.URL.Path || hash != bodyHash {
				writeProblem(w, r, fail(422, "idempotencyKeyReused", "This Idempotency-Key was already used for another request.", "Denne Idempotency-Key er allerede brukt til en annen forespørsel."))
				return
			}
			w.Header().Set("Idempotent-Replay", "true")
			w.Header().Set("Cache-Control", "no-store")
			if status == http.StatusNoContent {
				w.WriteHeader(status)
				return
			}
			w.Header().Set("Content-Type", "application/json; charset=utf-8")
			w.WriteHeader(status)
			_, _ = io.WriteString(w, stored)
			return
		} else if !errors.Is(err, sql.ErrNoRows) {
			writeProblem(w, r, err)
			return
		}
	}
	c.db = tx
	res, err := rt.handler(c)
	if err != nil {
		// The transaction rolls back; what must outlive a refusal (a failed sign-in's
		// audit row) is written afterwards in a transaction of its own.
		if c.onFailure != nil {
			tx.Rollback()
			if tx2, e2 := s.db.Begin(); e2 == nil {
				if c.onFailure(tx2) == nil {
					tx2.Commit()
				} else {
					tx2.Rollback()
				}
			}
		}
		writeProblem(w, r, err)
		return
	}
	if !c.audited {
		if err = c.genericAudit(); err != nil {
			writeProblem(w, r, err)
			return
		}
	}
	raw, status := encodeResult(res)
	if key != "" && c.user != nil {
		if _, err = tx.Exec(`INSERT INTO idempotency(user_id,key,method,path,body_hash,status,body,at) VALUES(?,?,?,?,?,?,?,?)`,
			c.user.ID, key, r.Method, r.URL.Path, bodyHash, status, string(raw), stamp(c.now)); err != nil {
			writeProblem(w, r, err)
			return
		}
	}
	if err = tx.Commit(); err != nil {
		writeProblem(w, r, err)
		return
	}
	w.Header().Set("Cache-Control", "no-store")
	if status == http.StatusNoContent {
		w.WriteHeader(status)
		return
	}
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_, _ = w.Write(raw)
}

// genericAudit is the row a write gets when its handler wrote none, so no change goes
// unaudited: <entity>.<verb> from the path and the method.
func (c *Ctx) genericAudit() error {
	segments := strings.Split(strings.TrimPrefix(c.r.URL.Path, "/api/"), "/")
	entity := strings.TrimSuffix(segments[0], "s")
	verb := map[string]string{"POST": "create", "PUT": "update", "PATCH": "update", "DELETE": "delete"}[c.r.Method]
	id, _ := strconv.ParseInt(c.r.PathValue("id"), 10, 64)
	return c.audit(entity+"."+verb, entity, id, c.r.Method+" "+c.r.URL.Path, "")
}

// pruneIdempotency deletes stored answers older than 24 hours (at startup and by the ticker).
func (s *Server) pruneIdempotency() error {
	_, err := s.db.Exec(`DELETE FROM idempotency WHERE at<?`, stamp(s.now().Add(-24*time.Hour)))
	return err
}
