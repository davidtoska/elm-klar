package main

import (
	"bytes"
	"net/http"
	"sync"
	"time"
)

// Idempotency-Key: a create endpoint that a client may retry (a lost response, a
// double click) accepts this request header. The first request with a key runs
// and its response is stored; a repeat with the same key and the same route
// returns that stored response and does not write again. Responses with a
// server error (5xx) are not stored, so a failed attempt can be retried.
const idempotencyHeader = "Idempotency-Key"

var idempotencyLock sync.Mutex

type capture struct {
	header http.Header
	status int
	body   bytes.Buffer
}

func (c *capture) Header() http.Header         { return c.header }
func (c *capture) WriteHeader(status int)      { c.status = status }
func (c *capture) Write(p []byte) (int, error) { return c.body.Write(p) }

func (a app) idempotent(next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		key := r.Header.Get(idempotencyHeader)
		if key == "" {
			next(w, r)
			return
		}
		if len(key) > 200 {
			problem(w, 400, "Idempotency-Key is too long (maximum 200 characters)")
			return
		}
		route := r.Method + " " + r.URL.Path
		idempotencyLock.Lock()
		defer idempotencyLock.Unlock()
		var storedRoute, body string
		var status int
		err := a.db.QueryRowContext(r.Context(), "SELECT route,status,body FROM idempotency WHERE key=?", key).Scan(&storedRoute, &status, &body)
		if err == nil {
			if storedRoute != route {
				problem(w, 422, "This Idempotency-Key was already used for another request")
				return
			}
			w.Header().Set("Content-Type", "application/json; charset=utf-8")
			w.Header().Set("Cache-Control", "no-store")
			w.Header().Set("Idempotent-Replay", "true")
			w.WriteHeader(status)
			_, _ = w.Write([]byte(body))
			return
		}
		c := &capture{header: http.Header{}, status: 200}
		next(c, r)
		if c.status < 500 {
			if _, err := a.db.ExecContext(r.Context(), "INSERT OR IGNORE INTO idempotency(key,route,status,body,at) VALUES(?,?,?,?,?)", key, route, c.status, c.body.String(), time.Now().UTC().Format(time.RFC3339Nano)); err != nil {
				problem(w, 500, "Could not record the request key")
				return
			}
		}
		for k, v := range c.header {
			w.Header()[k] = v
		}
		w.WriteHeader(c.status)
		_, _ = w.Write(c.body.Bytes())
	}
}
