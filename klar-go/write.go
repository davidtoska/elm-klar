package klar

import (
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"net/http"
	"time"
)

const keyLifetime = 24 * time.Hour

// stored is the answer of a change that was already made: it is sent as it was.
type stored struct {
	status int
	body   string
}

// change runs a handler as one change: the Idempotency-Key, one transaction that holds the
// handler's writes, its audit rows and the stored answer, and the replay of a repeat.
func (a *App[U]) change(c *Ctx[U], h Handler[U]) (any, error) {
	key := c.R.Header.Get("Idempotency-Key")
	if key == "" || len(key) > 120 {
		return nil, c.Fail(400, "idempotencyKeyRequired", "Writes need an Idempotency-Key header of 1 to 120 characters.", "Endringer trenger en Idempotency-Key på 1 til 120 tegn.")
	}
	c.key = key
	sum := sha256.Sum256(append([]byte(c.R.Method+" "+c.R.URL.Path+"\n"), c.body...))
	hash := hex.EncodeToString(sum[:])
	a.pruneKeys(c.Now())

	tx, err := a.db.Begin()
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()
	var old stored
	var oldHash string
	err = tx.QueryRow(`SELECT body_hash,status,body FROM klar_idempotency WHERE user_id=? AND key=?`, c.userID, key).Scan(&oldHash, &old.status, &old.body)
	if err == nil {
		if oldHash != hash {
			p := c.Fail(422, "idempotencyKeyReused", "This Idempotency-Key was used for a different request.", "Denne Idempotency-Key er brukt for en annen forespørsel.")
			p.Fields["Idempotency-Key"] = c.Say("Use a new key.", "Bruk en ny nøkkel.")
			return nil, p
		}
		c.W.Header().Set("Idempotent-Replay", "true")
		c.Status = old.status
		return json.RawMessage(old.body), nil
	}
	if !errors.Is(err, sql.ErrNoRows) {
		return nil, err
	}
	c.DB = tx
	out, err := h(c)
	if err != nil {
		return nil, err
	}
	if _, isFile := out.(File); isFile {
		return nil, errors.New("klar: a change cannot answer with a File; export from a GET")
	}
	if !c.audited {
		// No change goes unrecorded, even when its handler wrote no audit row.
		if err = c.Audit("request.write", "request", 0, c.R.Method+" "+c.R.URL.Path, nil); err != nil {
			return nil, err
		}
	}
	raw := "null"
	if c.Status != http.StatusNoContent {
		b, err := json.Marshal(out)
		if err != nil {
			return nil, err
		}
		raw = string(b)
	}
	if _, err = tx.Exec(`INSERT INTO klar_idempotency(user_id,key,method,path,body_hash,status,body,at) VALUES(?,?,?,?,?,?,?,?)`,
		c.userID, key, c.R.Method, c.R.URL.Path, hash, c.Status, raw, stamp(c.Now())); err != nil {
		return nil, err
	}
	if err = tx.Commit(); err != nil {
		return nil, err
	}
	return out, nil
}

// pruneKeys forgets the keys older than a day, at most once an hour.
func (a *App[U]) pruneKeys(now time.Time) {
	a.mu.Lock()
	due := now.Sub(a.pruned) >= time.Hour || now.Before(a.pruned)
	if due {
		a.pruned = now
	}
	a.mu.Unlock()
	if due {
		_, _ = a.db.Exec(`DELETE FROM klar_idempotency WHERE at<?`, stamp(now.Add(-keyLifetime)))
	}
}
