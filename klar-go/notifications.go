package klar

import (
	"database/sql"
	"errors"
	"fmt"
	"net/http"
	"strconv"
	"strings"
)

const notificationsSchema = `
CREATE TABLE IF NOT EXISTS klar_notifications(
  id INTEGER PRIMARY KEY,
  tenant_id INTEGER NOT NULL DEFAULT 0,
  user_id INTEGER NOT NULL,
  kind TEXT NOT NULL DEFAULT 'info',
  title TEXT NOT NULL,
  body TEXT NOT NULL DEFAULT '',
  entity TEXT NOT NULL DEFAULT '',
  entity_id TEXT NOT NULL DEFAULT '',
  read_at TEXT,
  dismissed_at TEXT,
  created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS klar_notifications_inbox ON klar_notifications(user_id, tenant_id, dismissed_at, id);
`

// NotificationInput describes a notification delivered to a user via Ctx.Notify.
type NotificationInput struct {
	// Kind categorises the notification ("info" when empty, e.g. "info", "success",
	// "warning", "danger").
	Kind     string
	Title    string
	Body     string
	Entity   string
	EntityID string
}

// Notification is one inbox notification returned by GET /api/notifications.
type Notification struct {
	ID        int64  `json:"id"`
	Kind      string `json:"kind"`
	Title     string `json:"title"`
	Body      string `json:"body"`
	Entity    string `json:"entity"`
	EntityID  string `json:"entityId"`
	ReadAt    string `json:"readAt,omitempty"`
	Read      bool   `json:"read"`
	CreatedAt string `json:"createdAt"`
}

// EnableNotifications creates the klar_notifications table and registers inbox routes for
// signed-in users, scoped by (user, tenant):
//   - GET /api/notifications
//   - POST /api/notifications/{id}/read
//   - POST /api/notifications/read-all
//   - POST /api/notifications/{id}/dismiss
func (a *App[U]) EnableNotifications() error {
	if _, err := a.db.Exec(notificationsSchema); err != nil {
		return err
	}
	a.Route("GET /api/notifications", SignedIn, a.listNotifications)
	a.Route("POST /api/notifications/read-all", SignedIn, a.readAllNotifications)
	a.Route("POST /api/notifications/{id}/read", SignedIn, a.readNotification)
	a.Route("POST /api/notifications/{id}/dismiss", SignedIn, a.dismissNotification)
	return nil
}

// Notify inserts a notification for userID inside the current tenant (Ctx.Tenant) using
// Ctx.DB, so it participates in the active request or App.Run transaction.
func (c *Ctx[U]) Notify(userID int64, n NotificationInput) (int64, error) {
	if userID <= 0 {
		return 0, fmt.Errorf("klar: Notify userID must be positive, got %d", userID)
	}
	title := strings.TrimSpace(n.Title)
	if title == "" {
		return 0, errors.New("klar: Notify title is empty")
	}
	kind := strings.TrimSpace(n.Kind)
	if kind == "" {
		kind = "info"
	}
	if len(kind) > 40 || strings.ContainsAny(kind, " \t\r\n") {
		return 0, fmt.Errorf("klar: Notify invalid kind %q", kind)
	}
	res, err := c.DB.Exec(`
		INSERT INTO klar_notifications(tenant_id, user_id, kind, title, body, entity, entity_id, created_at)
		VALUES(?, ?, ?, ?, ?, ?, ?, ?)`,
		c.Tenant(), userID, kind, title, n.Body, strings.TrimSpace(n.Entity), strings.TrimSpace(n.EntityID), stamp(c.Now()),
	)
	if err != nil {
		return 0, err
	}
	return res.LastInsertId()
}

func (a *App[U]) listNotifications(c *Ctx[U]) (any, error) {
	unreadPtr, errUnread := c.Bool("unreadOnly")
	limit := 50
	if v := c.Param("limit"); v != "" {
		n, err := strconv.Atoi(v)
		if err != nil || n < 1 || n > 200 {
			c.badParam("limit", "Must be 1 to 200.", "Må være 1 til 200.")
		} else {
			limit = n
		}
	}
	if errUnread != nil || c.params != nil {
		return nil, c.params.Err()
	}
	unreadOnly := unreadPtr != nil && *unreadPtr

	db := c.DB
	if d, ok := db.(*sql.DB); ok {
		tx, err := d.BeginTx(c.R.Context(), &sql.TxOptions{ReadOnly: true})
		if err != nil {
			return nil, err
		}
		defer tx.Rollback()
		db = tx
	}

	var unreadCount int
	if err := db.QueryRow(`
		SELECT count(*) FROM klar_notifications
		WHERE user_id = ? AND tenant_id = ? AND dismissed_at IS NULL AND read_at IS NULL`,
		c.userID, c.Tenant(),
	).Scan(&unreadCount); err != nil {
		return nil, err
	}

	query := `
		SELECT id, kind, title, body, entity, entity_id, COALESCE(read_at, ''), created_at
		FROM klar_notifications
		WHERE user_id = ? AND tenant_id = ? AND dismissed_at IS NULL`
	if unreadOnly {
		query += ` AND read_at IS NULL`
	}
	query += ` ORDER BY id DESC LIMIT ?`

	rows, err := db.Query(query, c.userID, c.Tenant(), limit)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []Notification{}
	for rows.Next() {
		var n Notification
		if err := rows.Scan(&n.ID, &n.Kind, &n.Title, &n.Body, &n.Entity, &n.EntityID, &n.ReadAt, &n.CreatedAt); err != nil {
			return nil, err
		}
		n.Read = n.ReadAt != ""
		items = append(items, n)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return map[string]any{
		"items":       items,
		"unreadCount": unreadCount,
	}, nil
}

func (a *App[U]) readNotification(c *Ctx[U]) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	now := stamp(c.Now())
	var n Notification
	err = c.DB.QueryRow(`
		UPDATE klar_notifications
		SET read_at = COALESCE(read_at, ?)
		WHERE id = ? AND user_id = ? AND tenant_id = ? AND dismissed_at IS NULL
		RETURNING id, kind, title, body, entity, entity_id, COALESCE(read_at, ''), created_at`,
		now, id, c.userID, c.Tenant(),
	).Scan(&n.ID, &n.Kind, &n.Title, &n.Body, &n.Entity, &n.EntityID, &n.ReadAt, &n.CreatedAt)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	n.Read = n.ReadAt != ""
	if err := c.Audit("notification.read", "notification", id, "Notification marked read", nil); err != nil {
		return nil, err
	}
	return n, nil
}

func (a *App[U]) readAllNotifications(c *Ctx[U]) (any, error) {
	now := stamp(c.Now())
	res, err := c.DB.Exec(`
		UPDATE klar_notifications
		SET read_at = ?
		WHERE user_id = ? AND tenant_id = ? AND dismissed_at IS NULL AND read_at IS NULL`,
		now, c.userID, c.Tenant(),
	)
	if err != nil {
		return nil, err
	}
	updated, err := res.RowsAffected()
	if err != nil {
		return nil, err
	}
	if err := c.Audit("notification.readAll", "notification", 0, "All notifications marked read", map[string]int64{"updated": updated}); err != nil {
		return nil, err
	}
	return map[string]any{"updated": updated, "unreadCount": 0}, nil
}

func (a *App[U]) dismissNotification(c *Ctx[U]) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	now := stamp(c.Now())
	res, err := c.DB.Exec(`
		UPDATE klar_notifications
		SET dismissed_at = ?, read_at = COALESCE(read_at, ?)
		WHERE id = ? AND user_id = ? AND tenant_id = ? AND dismissed_at IS NULL`,
		now, now, id, c.userID, c.Tenant(),
	)
	if err != nil {
		return nil, err
	}
	n, err := res.RowsAffected()
	if err != nil {
		return nil, err
	}
	if n == 0 {
		return nil, c.NotFound()
	}
	if err := c.Audit("notification.dismiss", "notification", id, "Notification dismissed", nil); err != nil {
		return nil, err
	}
	c.Status = http.StatusNoContent
	return nil, nil
}
