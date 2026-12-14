package main

import (
	"bytes"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"io"
	"mime"
	"mime/multipart"
	"net/http"
	"time"
)

// Idempotency (COMMON 1.8): one row per (user, key) with the request it answered.

type replay struct {
	status int
	body   []byte
}

// bodyHash is the SHA-256 of a JSON body, or for an upload of every part in order as its
// field name, file name and bytes, so a new multipart boundary does not change it.
func bodyHash(r *http.Request, raw []byte, multipartBody bool) (string, error) {
	h := sha256.New()
	if !multipartBody {
		h.Write(raw)
		return hex.EncodeToString(h.Sum(nil)), nil
	}
	_, params, err := mime.ParseMediaType(r.Header.Get("Content-Type"))
	if err != nil || params["boundary"] == "" {
		return "", fail(400, "badRequest", "The upload is not valid multipart data.")
	}
	mr := multipart.NewReader(bytes.NewReader(raw), params["boundary"])
	for {
		part, err := mr.NextPart()
		if err == io.EOF {
			break
		}
		if err != nil {
			return "", fail(400, "badRequest", "The upload is not valid multipart data.")
		}
		data, err := io.ReadAll(part)
		if err != nil {
			return "", fail(400, "badRequest", "The upload is not valid multipart data.")
		}
		h.Write([]byte(part.FormName() + "\x00" + part.FileName() + "\x00"))
		h.Write(data)
		h.Write([]byte{0})
	}
	return hex.EncodeToString(h.Sum(nil)), nil
}

func findReplay(tx *sql.Tx, userID int64, key, method, path, hash string) (*replay, error) {
	var m, p, h, body string
	var status int
	err := tx.QueryRow(`SELECT method,path,body_hash,status,body FROM idempotency WHERE user_id=? AND key=?`, userID, key).Scan(&m, &p, &h, &status, &body)
	if err == sql.ErrNoRows {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	if m != method || p != path || h != hash {
		return nil, fail(422, "idempotencyKeyReused", "This Idempotency-Key was already used for a different request.")
	}
	return &replay{status, []byte(body)}, nil
}

// purgeIdempotency deletes rows older than 24 hours (at startup and, later, by the ticker).
func purgeIdempotency(db DB, now time.Time) error {
	_, err := db.Exec(`DELETE FROM idempotency WHERE at < ?`, now.Add(-24*time.Hour).UTC().Format(time.RFC3339))
	return err
}
