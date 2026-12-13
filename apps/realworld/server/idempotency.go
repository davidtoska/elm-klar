package main

import (
	"bytes"
	"net/http"
	"sync"
	"time"
)

// Idempotency-Key: a create endpoint that a client may retry (a lost response, a
// double click) accepts this request header. The first successful request with a
// key (per signed-in user and route) runs and its response is stored; a repeat
// returns that stored response and does not write again. Failed requests are not
// stored, so they can be retried.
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

func (s *server) idempotent(next func(http.ResponseWriter, *http.Request) error) func(http.ResponseWriter, *http.Request) error {
	return func(w http.ResponseWriter, r *http.Request) error {
		key := r.Header.Get(idempotencyHeader)
		if key == "" {
			return next(w, r)
		}
		if len(key) > 200 {
			return failure(400, "Idempotency-Key is too long (maximum 200 characters).")
		}
		// The key belongs to the caller and the route: another user or route cannot replay it.
		scope := r.Header.Get("Authorization") + "|" + r.Method + " " + r.URL.Path
		idempotencyLock.Lock()
		defer idempotencyLock.Unlock()
		var storedScope, body string
		var status int
		err := s.db.QueryRowContext(r.Context(), "SELECT scope,status,body FROM idempotency WHERE key=?", key).Scan(&storedScope, &status, &body)
		if err == nil {
			if storedScope != scope {
				return failure(422, "This Idempotency-Key was already used for another request.")
			}
			w.Header().Set("Content-Type", "application/json; charset=utf-8")
			w.Header().Set("Idempotent-Replay", "true")
			w.WriteHeader(status)
			_, _ = w.Write([]byte(body))
			return nil
		}
		c := &capture{header: http.Header{}, status: 200}
		if err := next(c, r); err != nil {
			return err
		}
		if _, err := s.db.ExecContext(r.Context(), "INSERT OR IGNORE INTO idempotency(key,scope,status,body,at) VALUES(?,?,?,?,?)", key, scope, c.status, c.body.String(), time.Now().UTC().Format(time.RFC3339Nano)); err != nil {
			return err
		}
		for k, v := range c.header {
			w.Header()[k] = v
		}
		w.WriteHeader(c.status)
		_, _ = w.Write(c.body.Bytes())
		return nil
	}
}
