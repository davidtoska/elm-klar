package main

import (
	"database/sql"
	"encoding/json"
	"net/http"
	"strings"
	"time"
)

func (s *store) initializeConnections() error {
	_, err := s.db.Exec(`CREATE TABLE IF NOT EXISTS calendar_shares(id TEXT PRIMARY KEY,calendar_id TEXT NOT NULL,sender TEXT NOT NULL,recipient TEXT NOT NULL,role TEXT NOT NULL,status TEXT NOT NULL,created TEXT NOT NULL);
CREATE UNIQUE INDEX IF NOT EXISTS share_pending ON calendar_shares(calendar_id,recipient) WHERE status='pending';
CREATE TABLE IF NOT EXISTS notifications(id TEXT PRIMARY KEY,recipient TEXT NOT NULL,kind TEXT NOT NULL,message TEXT NOT NULL,share_id TEXT NOT NULL,seen INTEGER NOT NULL DEFAULT 0,created TEXT NOT NULL);
CREATE INDEX IF NOT EXISTS notification_inbox ON notifications(recipient,created DESC);
CREATE TABLE IF NOT EXISTS google_accounts(email TEXT PRIMARY KEY,mode TEXT NOT NULL,credentials TEXT NOT NULL,revision INTEGER NOT NULL DEFAULT 1,fault TEXT NOT NULL DEFAULT '');
CREATE TABLE IF NOT EXISTS google_streams(email TEXT NOT NULL,remote_id TEXT NOT NULL,local_id TEXT NOT NULL,summary TEXT NOT NULL,cursor TEXT NOT NULL DEFAULT '',last_sync INTEGER NOT NULL DEFAULT 0,next_sync INTEGER NOT NULL DEFAULT 0,failures INTEGER NOT NULL DEFAULT 0,error TEXT NOT NULL DEFAULT '',lease INTEGER NOT NULL DEFAULT 0,PRIMARY KEY(email,remote_id));
CREATE INDEX IF NOT EXISTS google_due ON google_streams(next_sync,lease);
CREATE TABLE IF NOT EXISTS google_oauth(state TEXT PRIMARY KEY,email TEXT NOT NULL,session TEXT NOT NULL,expires INTEGER NOT NULL);`)
	return err
}
func notify(tx *sql.Tx, recipient, kind, message, share string) error {
	_, err := tx.Exec("INSERT INTO notifications(id,recipient,kind,message,share_id,created) VALUES(?,?,?,?,?,?)", newID(), recipient, kind, message, share, now())
	return err
}
func (a *application) serveConnections(w http.ResponseWriter, q *request) {
	// No network call may hold the SQLite writer transaction.
	if len(q.parts) >= 3 && q.parts[1] == "connections" && q.parts[2] == "google" {
		a.serveGoogle(w, q)
		return
	}
	tx, err := a.store.db.Begin()
	if err != nil {
		sendError(w, q.r, err)
		return
	}
	defer tx.Rollback()
	cookie, e := q.r.Cookie(sessionCookie)
	var email string
	if e != nil {
		sendError(w, q.r, apiError(401, "authError", "Sign in first."))
		return
	}
	if email, err = sessionUser(tx, cookie.Value, a.sessionSince()); err != nil || email == "" {
		sendError(w, q.r, apiError(401, "authError", "Sign in first."))
		return
	}
	if err = requireLegacy(tx, email, q.r.Method, q.parts); err != nil {
		sendError(w, q.r, err)
		return
	}
	// A write (POST) sent again with its Idempotency-Key gets the first answer.
	// The scope is this user and path; the Google routes above do not take part.
	key := q.r.Header.Get(idempotencyHeader)
	scope := ""
	if key != "" && q.r.Method == "POST" {
		scope = email + " " + q.r.URL.Path
	}
	if scope != "" {
		rp, e := findReplay(tx, key, scope)
		if e != nil {
			sendError(w, q.r, e)
			return
		}
		if rp != nil {
			writeReplay(w, rp)
			return
		}
	}
	result, err := a.collaboration(tx, email, q)
	if err == nil && scope != "" {
		var encoded []byte
		if encoded, err = json.Marshal(result); err == nil {
			err = storeReplay(tx, key, scope, http.StatusOK, append(encoded, '\n'))
		}
	}
	if err == nil {
		err = tx.Commit()
	}
	if err != nil {
		sendError(w, q.r, err)
		return
	}
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	json.NewEncoder(w).Encode(result)
}
func (a *application) collaboration(tx *sql.Tx, email string, q *request) (any, error) {
	p, m, b := q.parts, q.r.Method, q.body
	if len(p) == 2 && m == "GET" {
		items := []object{}
		rows, err := tx.Query("SELECT id,kind,message,share_id,seen,created,code,data FROM notifications WHERE recipient=? ORDER BY created DESC,id DESC LIMIT 100", email)
		if err != nil {
			return nil, err
		}
		for rows.Next() {
			var id, kind, message, share, at, code, data string
			var seen bool
			if err = rows.Scan(&id, &kind, &message, &share, &seen, &at, &code, &data); err != nil {
				rows.Close()
				return nil, err
			}
			details := object{}
			_ = json.Unmarshal([]byte(data), &details)
			items = append(items, object{"code": code, "data": details, "id": id, "kind": kind, "message": legacyText(langOf(q.r), message), "shareId": share, "seen": seen, "at": at})
		}
		err = rows.Err()
		rows.Close()
		if err != nil {
			return nil, err
		}
		shares := []object{}
		rows, err = tx.Query("SELECT s.id,s.calendar_id,s.sender,s.recipient,s.role,s.status,COALESCE(json_extract(c.record,'$.summary'),'Deleted calendar') FROM calendar_shares s LEFT JOIN calendars c ON c.id=s.calendar_id WHERE s.sender=? OR s.recipient=? ORDER BY s.created DESC LIMIT 100", email, email)
		if err != nil {
			return nil, err
		}
		for rows.Next() {
			var id, cal, sender, recipient, role, status, name string
			if err = rows.Scan(&id, &cal, &sender, &recipient, &role, &status, &name); err != nil {
				rows.Close()
				return nil, err
			}
			shares = append(shares, object{"id": id, "calendarId": cal, "sender": sender, "recipient": recipient, "role": role, "status": status, "name": legacyText(langOf(q.r), name)})
		}
		err = rows.Err()
		rows.Close()
		var unread int
		if err == nil {
			err = tx.QueryRow("SELECT count(*) FROM notifications WHERE recipient=? AND seen=0", email).Scan(&unread)
		}
		return object{"email": email, "items": items, "shares": shares, "unread": unread}, err
	}
	if len(p) == 3 && p[2] == "read" && m == "POST" {
		_, err := tx.Exec("UPDATE notifications SET seen=1 WHERE recipient=?", email)
		return object{"ok": true}, err
	}
	if len(p) == 3 && p[2] == "share" && m == "POST" {
		d, err := a.store.cachedState(tx)
		if err != nil {
			return nil, err
		}
		c := d.Calendars[str(b["calendarId"])]
		if _, err = requireRole(c, d.findUser(email), "owner"); err != nil {
			return nil, err
		}
		recipient := strings.ToLower(strings.TrimSpace(str(b["email"])))
		role := str(b["role"])
		if recipient == email || d.findUser(recipient) == nil || (role != "reader" && role != "writer" && role != "freeBusyReader") {
			return nil, apiError(400, "invalid", "Choose another registered user and a supported access role.")
		}
		// Retries return the existing pending invitation without duplicate notifications.
		var id, pendingRole string
		err = tx.QueryRow("SELECT id,role FROM calendar_shares WHERE calendar_id=? AND recipient=? AND status='pending'", c.ID, recipient).Scan(&id, &pendingRole)
		if err == nil {
			if pendingRole != role {
				return nil, apiError(409, "conflict", "Cancel the pending invitation before changing its proposed role.")
			}
			return object{"id": id}, nil
		}
		if err != sql.ErrNoRows {
			return nil, err
		}
		id = newID()
		_, err = tx.Exec("INSERT INTO calendar_shares VALUES(?,?,?,?,?,'pending',?)", id, c.ID, email, recipient, role, now())
		if err == nil {
			err = notify(tx, recipient, "calendar_shared", email+" invited you to "+c.Summary+" ("+role+").", id)
		}
		return object{"id": id}, err
	}
	if len(p) == 4 && p[2] == "shares" && m == "POST" {
		var cal, sender, recipient, role, status string
		err := tx.QueryRow("SELECT calendar_id,sender,recipient,role,status FROM calendar_shares WHERE id=?", p[3]).Scan(&cal, &sender, &recipient, &role, &status)
		if err == sql.ErrNoRows {
			return nil, apiError(404, "notFound", "Share not found.")
		}
		if err != nil {
			return nil, err
		}
		action := str(b["action"])
		if action == "cancel" {
			if sender != email {
				return nil, apiError(403, "forbidden", "Only the sender can cancel.")
			}
		} else if recipient != email {
			return nil, apiError(403, "forbidden", "Only the recipient can answer.")
		}
		wanted := map[string]string{"accept": "accepted", "decline": "declined", "cancel": "cancelled"}[action]
		if wanted == "" {
			return nil, apiError(400, "invalid", "Unknown answer.")
		}
		if status == wanted {
			return object{"ok": true}, nil
		}
		if status != "pending" {
			return nil, apiError(409, "conflict", "This invitation has already been answered.")
		}
		if action == "accept" {
			d, err := a.store.cachedState(tx)
			if err != nil {
				return nil, err
			}
			c := d.Calendars[cal]
			if _, err = requireRole(c, d.findUser(sender), "owner"); err != nil {
				return nil, apiError(409, "conflict", "The calendar or its sharing permission no longer exists.")
			}
			id := "user:" + recipient
			rules := []object{}
			for _, r := range c.ACL {
				if str(r["id"]) != id {
					rules = append(rules, r)
				}
			}
			c.ACL = append(rules, object{"id": id, "role": role, "scope": object{"type": "user", "value": recipient}})
			c.Etag = etag()
			if err = saveState(tx, d); err != nil {
				return nil, err
			}
		}
		_, err = tx.Exec("UPDATE calendar_shares SET status=? WHERE id=?", wanted, p[3])
		if err == nil {
			err = notify(tx, sender, "share_"+wanted, recipient+" "+wanted+" your calendar invitation.", p[3])
		}
		if err == nil {
			_, err = tx.Exec("UPDATE notifications SET seen=1 WHERE recipient=? AND share_id=?", recipient, p[3])
		}
		return object{"ok": true}, err
	}
	return nil, apiError(404, "notFound", "Not found.")
}

func unixNow() int64 { return time.Now().Unix() }
