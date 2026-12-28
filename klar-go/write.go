package klar

import (
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"net/http"
	"strconv"
	"strings"
	"time"
)

const keyLifetime = 24 * time.Hour

// tokenMarker stands for the session token in a stored answer. json.Marshal writes '<' as
// \u003c, so no encoded value can contain it by chance.
const tokenMarker = "<klar-session-token>"

// signedOutMarker stands before the stored answer of a change that ended its session
// (SignOut). A repeat with the same key can then only come from a later session of the same
// user, and it ends that one too: "signed out" is never the answer to a session that
// lives on, in another tenant or with NoReplay either. Like tokenMarker it cannot be the start of an encoded value.
const signedOutMarker = "<klar-signed-out>"

// notStored is the status of a stored key whose answer was not kept (Ctx.NoReplay).
const notStored = 0

// stored is the answer of a change that was already made: it is sent as it was, with the
// replaying session's token where SessionToken stood.
type stored struct {
	status int
	body   string
}

// change runs a handler as one change: the Idempotency-Key, one transaction that holds the
// handler's writes, its audit rows and the stored answer, and the replay of a repeat. A
// change with no key (no session, or a session by header that sent none) runs the same
// way but is neither stored nor replayed.
func (a *App[U]) change(c *Ctx[U], h Handler[U]) (any, error) {
	c.changing = true
	if c.signedIn {
		key, err := c.idempotencyKey()
		if err != nil {
			return nil, err
		}
		c.key = key
	}
	var hash string
	if c.key != "" {
		// The tenant is part of the request: a key repeated in another tenant (one the
		// session switched to, with the same path) is a different request, refused, never
		// replayed. Only a sign-out is stored without it (below).
		hash = c.requestHash(c.tenant)
		a.pruneKeys(c.Now())
	}

	tx, err := a.db.Begin()
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()
	if c.key != "" {
		var old stored
		var oldHash string
		err = tx.QueryRow(`SELECT body_hash,status,body FROM klar_idempotency WHERE user_id=? AND key=?`, c.userID, c.storeKey()).Scan(&oldHash, &old.status, &old.body)
		if err == nil {
			body, signedOut := strings.CutPrefix(old.body, signedOutMarker)
			if signedOut {
				hash = c.requestHash(0)
			}
			if oldHash != hash {
				p := c.Fail(422, "idempotencyKeyReused", "This Idempotency-Key was used for a different request.", "Denne Idempotency-Key er brukt for en annen forespørsel.")
				p.Fields["Idempotency-Key"] = c.Say("Use a new key.", "Bruk en ny nøkkel.")
				return nil, p
			}
			if signedOut {
				c.DB = &changeTx{Tx: tx}
				if err = c.SignOut(); err != nil {
					return nil, err
				}
				if err = tx.Commit(); err != nil {
					return nil, err
				}
			}
			if old.status == notStored && c.system == "" {
				return nil, c.Fail(409, "alreadyDone", "This was already done. Its answer is shown only once.", "Dette er allerede gjort. Svaret vises bare én gang.")
			}
			c.W.Header().Set("Idempotent-Replay", "true")
			c.Status = old.status
			// The stored answer holds a marker where the first request's session token was
			// (SessionToken); a replay gets its own session's token there.
			return json.RawMessage(strings.ReplaceAll(body, tokenMarker, c.token)), nil
		}
		if !errors.Is(err, sql.ErrNoRows) {
			return nil, err
		}
	}
	c.DB = &changeTx{Tx: tx}
	out, err := h(c)
	if err != nil {
		return nil, err
	}
	if _, isFile := out.(File); isFile {
		return nil, errors.New("klar: a change cannot answer with a File; export from a GET")
	}
	if !c.audited && !c.noAudit {
		// No change goes unrecorded unless its handler said so (NoAudit).
		if err = c.Audit("request.write", "request", 0, c.R.Method+" "+c.R.URL.Path, nil); err != nil {
			return nil, err
		}
	}
	if c.key != "" {
		raw, status := "null", c.Status
		if c.noReplay {
			raw, status = "", notStored
		} else if c.Status != http.StatusNoContent {
			b, err := json.Marshal(out)
			if err != nil {
				return nil, err
			}
			raw = string(b)
			if c.token != "" {
				// A session token is never stored: a copy of the database must not sign in.
				raw = strings.ReplaceAll(raw, c.token, tokenMarker)
			}
		}
		if c.signedOut {
			// A session is outside every tenant, so a later one in another tenant ends too.
			raw, hash = signedOutMarker+raw, c.requestHash(0)
		}
		if _, err = tx.Exec(`INSERT INTO klar_idempotency(user_id,key,method,path,body_hash,status,body,at) VALUES(?,?,?,?,?,?,?,?)`,
			c.userID, c.storeKey(), c.R.Method, c.R.URL.Path, hash, status, raw, stamp(c.Now())); err != nil {
			return nil, err
		}
	}
	if err = tx.Commit(); err != nil {
		return nil, err
	}
	return out, nil
}

// requestHash is what a key belongs to: the method, the path, the content and the tenant
// (0 for none).
func (c *Ctx[U]) requestHash(tenant int64) string {
	head := c.R.Method + " " + c.R.URL.Path + "\n"
	if tenant != 0 {
		head = "tenant " + strconv.FormatInt(tenant, 10) + "\n" + head
	}
	sum := sha256.New()
	sum.Write([]byte(head))
	if c.parts != nil {
		hashParts(sum, c.parts) // an upload: over the parts, never the boundary
	} else {
		sum.Write(c.body)
	}
	return hex.EncodeToString(sum.Sum(nil))
}

// idempotencyKey is the Idempotency-Key of a change, or the 400 when it is missing. A
// session that came by header (Config.SessionHeader) may leave it out: "" then.
func (c *Ctx[U]) idempotencyKey() (string, error) {
	key := c.R.Header.Get("Idempotency-Key")
	if key == "" && c.byHeader {
		return "", nil
	}
	if key == "" || len(key) > 120 {
		return "", c.Fail(400, "idempotencyKeyRequired", "Writes need an Idempotency-Key header of 1 to 120 characters.", "Endringer trenger en Idempotency-Key på 1 til 120 tegn.")
	}
	return key, nil
}

// OnRefusal keeps a fact that must outlive a refused change, such as the event "a wrong
// code was entered" on a change whose transaction rolls back. When the change fails (the
// handler returns an error, or the change cannot be stored), f runs after the rollback,
// in a transaction of its own; while f runs, c.DB is that transaction, so f writes with
// c.DB and c.Audit as a handler does. On a change that succeeds f never runs.
//
// Calls add up and run in order in the one transaction, which commits when all return
// nil. An error or a panic in f rolls it back and is logged; the client still gets the
// refusal. The refusal is not a stored answer, so a retry with the same Idempotency-Key
// runs the handler again and records the refusal again: one record per attempt.
// OnRefusal is only for a change (a route that is not a GET or a Query), and f may not
// call it; either is a mistake of the program and panics.
//
//	c.OnRefusal(func() error {
//		_, err := c.DB.Exec(`INSERT INTO order_events(order_id,kind) VALUES(?,'codeRefused')`, id)
//		return err
//	})
//	return nil, c.Invalid("code", "The code does not match.", "Koden stemmer ikke.")
func (c *Ctx[U]) OnRefusal(f func() error) {
	if c.refusing {
		panic("klar: OnRefusal was called from inside an OnRefusal function")
	}
	c.onlyChange("OnRefusal")
	c.refused = append(c.refused, f)
}

// NoAudit leaves out the row "request.write" that the package writes for a change whose
// handler wrote no audit row (in a Run, "system.write"). It is only for a write nobody
// would look for in the log: the automatic save of a draft, a preview the handler rolls
// back. A Ctx.Audit of the handler, before or after, still writes its row. NoAudit outside
// a change (a GET, a Query) is a mistake of the program and panics.
//
//	app.Route("PUT /api/orders/{id}/draft", "order.write", func(c *klar.Ctx[*User]) (any, error) {
//		c.NoAudit()
//		return saveDraft(c)
//	})
func (c *Ctx[U]) NoAudit() {
	c.onlyChange("NoAudit")
	c.noAudit = true
}

// NoReplay keeps the answer of a change out of the database, for an answer that holds a
// secret shown once (a new API key). The Idempotency-Key is still kept, so the change
// never runs twice: the same request again is a 409 "alreadyDone" where it would have got
// the first answer. A client that lost the answer has lost the secret; let the user revoke
// it and make another. Keep the secret out of Ctx.Audit too. (SessionToken needs no
// NoReplay: the package never stores it.) NoReplay outside a change (a GET, a Query) is a
// mistake of the program and panics.
//
//	app.Route("POST /api/keys", "key.write", func(c *klar.Ctx[*User]) (any, error) {
//		c.NoReplay()
//		return createKey(c) // {"id":7,"secret":"..."}
//	})
func (c *Ctx[U]) NoReplay() {
	c.onlyChange("NoReplay")
	c.noReplay = true
}

func (c *Ctx[U]) onlyChange(name string) {
	if !c.changing {
		panic("klar: " + name + " is only for a change; " + c.R.Method + " " + c.R.URL.Path + " is not one")
	}
}

// keepRefusal runs the OnRefusal functions of a failed change. The change's own
// transaction has rolled back by now (change returned), so the write lock is free.
func (c *Ctx[U]) keepRefusal() {
	if len(c.refused) == 0 {
		return
	}
	err := func() (err error) {
		tx, err := c.app.db.Begin()
		if err != nil {
			return err
		}
		defer tx.Rollback()
		c.DB, c.refusing = tx, true
		defer func() {
			c.DB, c.refusing = c.app.db, false
			if p := recover(); p != nil {
				err = fmt.Errorf("panic: %v", p)
			}
		}()
		for _, f := range c.refused {
			if err = f(); err != nil {
				return err
			}
		}
		return tx.Commit()
	}()
	if err != nil {
		log.Printf("%s: %s %s: keeping a refusal: %v", c.app.cfg.Name, c.R.Method, c.R.URL.Path, err)
	}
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

// storeKey is the key of the change in klar_idempotency: the Idempotency-Key in a request,
// and in a Run one made of the actor, the tenant and Job.Key, so two jobs that share a Key
// never answer for each other.
func (c *Ctx[U]) storeKey() string {
	if c.system == "" {
		return c.key
	}
	sum := sha256.Sum256([]byte(c.system + "\x00" + strconv.FormatInt(c.tenant, 10) + "\x00" + c.key))
	return "job:" + hex.EncodeToString(sum[:])
}
