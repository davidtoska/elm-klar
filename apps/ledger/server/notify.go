package main

import (
	"strconv"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// notificationsSQL is migration 18 (plan S23): the bell's rows as they were until migration 29
// moved them to klar_notifications.
const notificationsSQL = `
CREATE TABLE notifications(
  id INTEGER PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users(id), at TEXT NOT NULL,
  kind TEXT NOT NULL, title_code TEXT NOT NULL, params_json TEXT NOT NULL DEFAULT '{}',
  entity TEXT NOT NULL DEFAULT '', entity_id INTEGER NOT NULL DEFAULT 0,
  read_at TEXT, dismissed_at TEXT);
CREATE INDEX notifications_user ON notifications(user_id, read_at, id);
`

// notifyUsers sends one notice to each person, at a stored moment (Ctx.stamp). The text is a code and
// parameters: the client words it in the person's language.
func notifyUsers(db DB, at string, users []int64, kind string, params map[string]any, entity string, id int64) error {
	when, err := time.Parse(time.RFC3339, at)
	if err != nil {
		return err
	}
	return klar.Notify(db, when, klar.Notification{Kind: kind, Params: params, Entity: entity, EntityID: id}, users...)
}

// usersWith lists the active people whose role holds a permission, except one person.
func usersWith(db DB, permission string, except int64) ([]int64, error) {
	rows, err := db.Query(`SELECT id,role FROM users WHERE active=1 AND id<>? ORDER BY id`, except)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []int64
	for rows.Next() {
		var id int64
		var role string
		if err := rows.Scan(&id, &role); err != nil {
			return nil, err
		}
		if roleHas(role, permission) {
			out = append(out, id)
		}
	}
	return out, rows.Err()
}

// notifyWith notifies everyone who holds a permission, except the person who acted.
func notifyWith(db DB, at, permission string, except int64, kind string, params map[string]any, entity string, id int64) error {
	users, err := usersWith(db, permission, except)
	if err != nil {
		return err
	}
	return notifyUsers(db, at, users, kind, params, entity, id)
}

// overdueStep notifies the creator of each invoice that became overdue in the last three days,
// once per invoice. The ticker runs it when the day changes.
func overdueStep(db DB, today, at string) (int, error) {
	since := parseDay(today).AddDate(0, 0, -3).Format("2006-01-02")
	rows, err := db.Query(`SELECT i.id,i.number,c.name,i.created_by FROM invoices i JOIN customers c ON c.id=i.customer_id JOIN users u ON u.id=i.created_by
WHERE i.kind='invoice' AND i.status='issued' AND i.due_date<? AND i.due_date>=? AND u.active=1
AND NOT EXISTS(SELECT 1 FROM klar_notifications n WHERE n.kind='invoice.overdue' AND n.entity='invoice' AND n.entity_id=i.id) ORDER BY i.id`, today, since)
	if err != nil {
		return 0, err
	}
	type hit struct {
		id, user     int64
		number, name string
	}
	var hits []hit
	for rows.Next() {
		var h hit
		if err := rows.Scan(&h.id, &h.number, &h.name, &h.user); err != nil {
			rows.Close()
			return 0, err
		}
		hits = append(hits, h)
	}
	rows.Close()
	for _, h := range hits {
		if err := notifyUsers(db, at, []int64{h.user}, "invoice.overdue", map[string]any{"number": h.number, "customer": h.name}, "invoice", h.id); err != nil {
			return 0, err
		}
	}
	return len(hits), nil
}

// changes is GET /api/changes?since=<audit id> (COMMON 1.17): the newest audit id, the entities
// written since by someone else (the caller knows their own writes), how many of the caller's notices are
// unread, and the newest notice: the client asks for the inbox when either of those two changes. A few
// indexed reads, cheap enough for every ten seconds.
func changes(c *Ctx) (any, error) {
	since := int64(0)
	if v := c.str("since"); v != "" {
		n, err := strconv.ParseInt(v, 10, 64)
		if err != nil || n < 0 {
			return nil, fieldErrors{"since": "since is an audit id."}.err()
		}
		since = n
	}
	latest, err := scalar(c.db, `SELECT COALESCE(MAX(id),0) FROM klar_audit`)
	if err != nil {
		return nil, err
	}
	entities := []string{}
	if latest > since {
		rows, err := c.db.Query(`SELECT DISTINCT entity FROM klar_audit WHERE id>? AND entity<>'' AND user_id IS NOT ? ORDER BY entity`, since, c.user.ID)
		if err != nil {
			return nil, err
		}
		defer rows.Close()
		for rows.Next() {
			var e string
			if err := rows.Scan(&e); err != nil {
				return nil, err
			}
			entities = append(entities, e)
		}
		if err := rows.Err(); err != nil {
			return nil, err
		}
	}
	unread, newest, err := c.Unread()
	if err != nil {
		return nil, err
	}
	return map[string]any{"latest": latest, "entities": entities, "unread": unread, "newestNotification": newest}, nil
}
