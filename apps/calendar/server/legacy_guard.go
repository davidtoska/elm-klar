package main

// What the older routes (the Google-shaped calendar, the import, sharing and the Google connection)
// ask of the organisation role, and what they leave in the audit trail. They were written before
// the roles: a calendar's own access list says which calendars a person may write in, and
// permissions.go says whether the person's role writes at all.

import (
	"database/sql"
	"encoding/json"
	"strings"
)

// legacyPermission is the permission a request of an older route needs beyond a session, or "".
// The own view of a calendar list (shown, colour, hidden), an answer to a calendar that somebody
// shares and the end of a Google connection stay open to every role: they change nobody's calendar.
func legacyPermission(method string, p []string) string {
	under := func(prefix string) bool { return strings.HasPrefix(strings.Join(p, "/")+"/", prefix+"/") }
	switch {
	case under("api/connections/google"):
		if len(p) == 4 && p[3] != "disconnect" && (method != "GET" || p[3] == "authorize" || p[3] == "callback") {
			return "import.run"
		}
	case method == "GET":
	case under("api/import"):
		return "import.run"
	case under("calendar/v3/calendars"), under("api/collaboration/share"):
		return "calendar.write"
	}
	return ""
}

// requireLegacy refuses a request whose role lacks the permission, before anything is read or replayed.
func requireLegacy(db interface {
	QueryRow(string, ...any) *sql.Row
}, email, method string, p []string) error {
	permission := legacyPermission(method, p)
	if permission == "" {
		return nil
	}
	role := "employee"
	if err := db.QueryRow("SELECT role FROM work_employees WHERE email=?", email).Scan(&role); err != nil && err != sql.ErrNoRows {
		return err
	}
	if roleHolds(role, permission) {
		return nil
	}
	if permission == "import.run" {
		return apiError(403, "forbidden", "Your role may read calendars, but not import into them.")
	}
	return apiError(403, "forbidden", "Your role may read calendars, but not change them.")
}

// legacyTouch is the event a legacy request wrote, for its audit row.
type legacyTouch struct{ action, calendarID, id, title string }

func (q *request) touched(action string, c *calendar, ev object) {
	q.changed = true
	q.event = &legacyTouch{action, c.ID, str(ev["id"]), str(ev["summary"])}
}

var touchWords = map[string]string{"event.create": "Created ", "event.update": "Changed ", "event.respond": "Replied to ", "event.delete": "Cancelled "}

// legacyCalendarWrite is true for the legacy calendar routes that change data.
func legacyCalendarWrite(path string) bool {
	return strings.HasPrefix(path, "/calendar/v3/") || strings.HasPrefix(path, "/api/import/")
}

// auditLegacy writes the audit row of a legacy calendar write in the request's transaction. A write
// of an event names the event, and the owner a delegate wrote for, as the newer routes do.
func (a *application) auditLegacy(tx *sql.Tx, q *request, path, key string) error {
	action, entity, id, summary, detail := "legacy."+strings.ToLower(q.r.Method), "calendar", "", q.r.Method+" "+path, object{}
	if t := q.event; t != nil {
		action, entity, id, summary = t.action, "event", t.id, touchWords[t.action]+t.title
		detail["calendarId"] = t.calendarID
		if t.action != "event.respond" && t.calendarID != q.u.Email && personalCalendar(t.calendarID) {
			owner, err := ownerActedFor(tx, q.u.Email, t.calendarID)
			if err != nil {
				return err
			}
			if owner != nil {
				detail["onBehalfOf"] = object{"email": owner.Email, "name": owner.Name}
			}
		}
	}
	raw, err := json.Marshal(detail)
	if err != nil {
		return err
	}
	_, err = tx.Exec(`INSERT INTO audit_log(at,user_id,user_name,action,entity,entity_id,summary,detail,idempotency_key)
VALUES(?,?,?,?,?,?,?,?,?)`, a.clock().UnixMilli(), q.u.Email, q.u.Name, action, entity, id, summary, string(raw), key)
	return err
}
