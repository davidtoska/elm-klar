package main

import (
	"encoding/json"
	"strconv"
)

// notificationsSQL is migration 18 (plan S23): the bell's rows. A notification belongs to one
// person; read_at and dismissed_at are that person's own state and write no audit row.
const notificationsSQL = `
CREATE TABLE notifications(
  id INTEGER PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users(id), at TEXT NOT NULL,
  kind TEXT NOT NULL, title_code TEXT NOT NULL, params_json TEXT NOT NULL DEFAULT '{}',
  entity TEXT NOT NULL DEFAULT '', entity_id INTEGER NOT NULL DEFAULT 0,
  read_at TEXT, dismissed_at TEXT);
CREATE INDEX notifications_user ON notifications(user_id, read_at, id);
`

// notifyUsers writes one notification per person. The text is a code and parameters: the client
// words it in the person's language.
func notifyUsers(db DB, at string, users []int64, kind string, params map[string]any, entity string, id int64) error {
	raw, _ := json.Marshal(params)
	for _, u := range users {
		if _, err := db.Exec(`INSERT INTO notifications(user_id,at,kind,title_code,params_json,entity,entity_id) VALUES(?,?,?,?,?,?,?)`,
			u, at, kind, kind, string(raw), entity, id); err != nil {
			return err
		}
	}
	return nil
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
AND NOT EXISTS(SELECT 1 FROM notifications n WHERE n.kind='invoice.overdue' AND n.entity='invoice' AND n.entity_id=i.id) ORDER BY i.id`, today, since)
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

// Notification is one row of the bell.
type Notification struct {
	ID       int64           `json:"id"`
	At       string          `json:"at"`
	Kind     string          `json:"kind"`
	Title    string          `json:"titleCode"`
	Params   json.RawMessage `json:"params"`
	Entity   string          `json:"entity"`
	EntityID int64           `json:"entityId"`
	ReadAt   *string         `json:"readAt"`
}

func listNotifications(c *Ctx) (any, error) {
	rows, err := c.db.Query(`SELECT id,at,kind,title_code,params_json,entity,entity_id,read_at FROM notifications
WHERE user_id=? AND dismissed_at IS NULL ORDER BY id DESC LIMIT 50`, c.user.ID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []Notification{}
	for rows.Next() {
		var n Notification
		var raw string
		if err := rows.Scan(&n.ID, &n.At, &n.Kind, &n.Title, &raw, &n.Entity, &n.EntityID, &n.ReadAt); err != nil {
			return nil, err
		}
		n.Params = json.RawMessage(raw)
		items = append(items, n)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return map[string]any{"items": items, "unread": unreadCount(c.db, c.user.ID)}, nil
}

func unreadCount(db DB, user int64) int64 {
	n, _ := scalar(db, `SELECT COUNT(*) FROM notifications WHERE user_id=? AND read_at IS NULL AND dismissed_at IS NULL`, user)
	return n
}

// markNotification sets one of the caller's own rows; another person's row is a 404.
func markNotification(column string) handler {
	return func(c *Ctx) (any, error) {
		id, err := c.id()
		if err != nil {
			return nil, err
		}
		res, err := c.db.Exec(`UPDATE notifications SET `+column+`=COALESCE(`+column+`,?) WHERE id=? AND user_id=?`, c.stamp(), id, c.user.ID)
		if err != nil {
			return nil, err
		}
		if n, _ := res.RowsAffected(); n == 0 {
			return nil, fail(404, "notFound", "That notification does not exist.")
		}
		return map[string]any{"id": id, "unread": unreadCount(c.db, c.user.ID)}, nil
	}
}

func readAllNotifications(c *Ctx) (any, error) {
	if _, err := c.db.Exec(`UPDATE notifications SET read_at=? WHERE user_id=? AND read_at IS NULL`, c.stamp(), c.user.ID); err != nil {
		return nil, err
	}
	return map[string]any{"unread": int64(0)}, nil
}

// changes is GET /api/changes?since=<audit id> (COMMON 1.17): the newest audit id, the entities
// written since by someone else (the caller knows their own writes), and the unread count. One
// indexed read of klar_audit's primary key, cheap enough for every ten seconds.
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
	return map[string]any{"latest": latest, "entities": entities, "unread": unreadCount(c.db, c.user.ID)}, nil
}
