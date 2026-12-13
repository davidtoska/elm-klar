package main

import (
	"database/sql"
	"encoding/json"
	"net/http"
	"time"
)

// Idempotency-Key: a create request (POST) that a client may retry carries this
// header. The first successful request with a key (per signed-in user and path)
// stores its response in the same transaction as its writes. A repeat returns that
// stored response without writing again. Failed requests store nothing.
const idempotencyHeader = "Idempotency-Key"

type replay struct {
	status int
	body   []byte
}

// idempotencyScope is empty when the request does not take part.
func idempotencyScope(q *request) string {
	key := q.r.Header.Get(idempotencyHeader)
	if key == "" || q.r.Method != "POST" || q.u == nil {
		return ""
	}
	return q.u.Email + " " + q.r.URL.Path
}

// findReplay returns the stored response of a request key, or nil. A key used for
// another user or path is a conflict.
func findReplay(tx *sql.Tx, key, scope string) (*replay, error) {
	var storedScope string
	var status int
	var body string
	err := tx.QueryRow("SELECT scope,status,body FROM idempotency WHERE key=?", key).Scan(&storedScope, &status, &body)
	if err == sql.ErrNoRows {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	if storedScope != scope {
		return nil, apiError(422, "idempotencyKeyReused", "This Idempotency-Key was already used for another request.")
	}
	return &replay{status, []byte(body)}, nil
}

func storeReplay(tx *sql.Tx, key, scope string, status int, body []byte) error {
	_, err := tx.Exec("INSERT OR IGNORE INTO idempotency(key,scope,status,body,at) VALUES(?,?,?,?,?)", key, scope, status, string(body), time.Now().UTC().Format(time.RFC3339Nano))
	return err
}

func writeReplay(w http.ResponseWriter, rp *replay) {
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("Idempotent-Replay", "true")
	if rp.status == http.StatusNoContent {
		w.WriteHeader(rp.status)
		return
	}
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(rp.status)
	_, _ = w.Write(rp.body)
}

func encodeResult(result any) ([]byte, int) {
	if result == nil {
		return nil, http.StatusNoContent
	}
	raw, err := json.Marshal(result)
	if err != nil {
		return nil, 0
	}
	return append(raw, '\n'), http.StatusOK
}
