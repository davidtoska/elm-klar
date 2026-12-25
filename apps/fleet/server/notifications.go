package main

import (
	"database/sql"
	"strconv"
	"time"
)

// Notifications (plan sections 3 and 6.3, F20): rows of `notifications`, each for one user. They
// are written where the event happens (an exception opens, a route is published, an import is
// committed) and by the day roll (a work order due, a plan or standing order running out of
// dates). The list and the read mark touch only the signed-in user's own rows.

// Notification kinds; the client maps each to the record it opens.
const (
	notifyException = "exception"
	notifyRoute     = "route"
	notifyImport    = "import"
	notifyWorkOrder = "workOrder"
	notifyPlan      = "plan"
	notifyStanding  = "standing"
	notifyNote      = "note"
)

// notifyUsers writes one notification for each user id, unless that user already has an unread
// one for the same kind and record (a repeated event does not stack up).
func notifyUsers(db querier, users []int64, kind, entity string, entityID int64, title, body string, now time.Time) error {
	for _, id := range users {
		var have int
		if err := db.QueryRow("SELECT COUNT(*) FROM notifications WHERE user_id=? AND kind=? AND entity_id=? AND read_at IS NULL", id, kind, entityID).Scan(&have); err != nil {
			return err
		}
		if have > 0 {
			continue
		}
		if _, err := db.Exec(`INSERT INTO notifications(user_id,kind,entity,entity_id,title,body,at,read_at) VALUES(?,?,?,?,?,?,?,NULL)`,
			id, kind, entity, entityID, title, body, stamp(now)); err != nil {
			return err
		}
	}
	return nil
}

func idsOf(db querier, query string, args ...any) ([]int64, error) {
	rows, err := db.Query(query, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []int64
	for rows.Next() {
		var id int64
		if err := rows.Scan(&id); err != nil {
			return nil, err
		}
		out = append(out, id)
	}
	return out, rows.Err()
}

// dispatchersOf are the active dispatchers who work in the depot (a dispatcher with no depot
// rows works in all of them).
func dispatchersOf(db querier, depot int64) ([]int64, error) {
	return idsOf(db, `SELECT u.id FROM users u WHERE u.active=1 AND u.role='dispatcher'
		AND (EXISTS(SELECT 1 FROM user_depots d WHERE d.user_id=u.id AND d.depot_id=?) OR NOT EXISTS(SELECT 1 FROM user_depots d WHERE d.user_id=u.id)) ORDER BY u.id`, depot)
}

// notifyExceptionOpened tells the dispatchers of the exception's depot.
func notifyExceptionOpened(db querier, id int64, now time.Time) error {
	var depot int64
	var number, kind, ref string
	if err := db.QueryRow(`SELECT e.depot_id,e.number,e.kind,COALESCE(o.number,r.code,'') FROM exceptions e
		LEFT JOIN orders o ON o.id=e.order_id LEFT JOIN routes r ON r.id=e.route_id WHERE e.id=?`, id).Scan(&depot, &number, &kind, &ref); err != nil {
		return err
	}
	users, err := dispatchersOf(db, depot)
	if err != nil {
		return err
	}
	return notifyUsers(db, users, notifyException, "exception", id, number+" "+kind, ref, now)
}

// notifyRoutePublished tells the route's driver.
func notifyRoutePublished(db querier, routeID int64, now time.Time) error {
	var code string
	var driver sql.NullInt64
	if err := db.QueryRow("SELECT code,driver_id FROM routes WHERE id=?", routeID).Scan(&code, &driver); err != nil || !driver.Valid {
		return err
	}
	users, err := idsOf(db, "SELECT id FROM users WHERE active=1 AND driver_id=?", driver.Int64)
	if err != nil {
		return err
	}
	return notifyUsers(db, users, notifyRoute, "route", routeID, "Route "+code+" is published", "You have a new run sheet", now)
}

// notifyImportCommitted tells the user who made the import (called by the import commit).
func notifyImportCommitted(db querier, importID int64, now time.Time) error {
	var by int64
	var name string
	var rows int
	if err := db.QueryRow("SELECT created_by,filename,(SELECT COUNT(*) FROM import_rows WHERE import_id=imports.id AND order_id IS NOT NULL) FROM imports WHERE id=?", importID).Scan(&by, &name, &rows); err != nil {
		return err
	}
	return notifyUsers(db, []int64{by}, notifyImport, "import", importID, "Import "+name+" is committed", amount(rows, "order", "orders"), now)
}

type notificationRow struct {
	ID       int64  `json:"id"`
	Kind     string `json:"kind"`
	Entity   string `json:"entity"`
	EntityID int64  `json:"entityId"`
	Title    string `json:"title"`
	Body     string `json:"body"`
	At       int64  `json:"at"`
	Read     bool   `json:"read"`
}

// notificationList is GET /api/notifications?limit=&unread=1: the user's own, newest first, and
// the count of unread ones (the number on the bell).
func (s *Server) notificationList(c *Ctx) (any, error) {
	limit := 30
	if v, err := strconv.Atoi(c.Param("limit")); err == nil && v > 0 && v <= 100 {
		limit = v
	}
	where := "user_id=?"
	if c.Param("unread") == "1" {
		where += " AND read_at IS NULL"
	}
	rows, err := c.db.Query(`SELECT id,kind,entity,entity_id,title,body,at,read_at IS NOT NULL FROM notifications WHERE `+where+` ORDER BY id DESC LIMIT ?`, c.u.ID, limit)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []notificationRow{}
	for rows.Next() {
		var n notificationRow
		var at string
		if err := rows.Scan(&n.ID, &n.Kind, &n.Entity, &n.EntityID, &n.Title, &n.Body, &at, &n.Read); err != nil {
			return nil, err
		}
		n.At = millis(at)
		items = append(items, n)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	var unread int
	if err := c.db.QueryRow("SELECT COUNT(*) FROM notifications WHERE user_id=? AND read_at IS NULL", c.u.ID).Scan(&unread); err != nil {
		return nil, err
	}
	return map[string]any{"items": items, "unread": unread}, nil
}

// notificationRead is POST /api/notifications/read { ids } or { all: true }. Ids that are not
// the user's own are ignored.
func (s *Server) notificationRead(c *Ctx) (any, error) {
	var in struct {
		IDs []int64 `json:"ids"`
		All bool    `json:"all"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	c.NoAudit() // reading one's own notifications changes no record of the log
	now := stamp(c.now())
	if in.All {
		if _, err := c.db.Exec("UPDATE notifications SET read_at=? WHERE user_id=? AND read_at IS NULL", now, c.u.ID); err != nil {
			return nil, err
		}
	}
	for _, id := range in.IDs {
		if _, err := c.db.Exec("UPDATE notifications SET read_at=? WHERE id=? AND user_id=? AND read_at IS NULL", now, id, c.u.ID); err != nil {
			return nil, err
		}
	}
	var unread int
	if err := c.db.QueryRow("SELECT COUNT(*) FROM notifications WHERE user_id=? AND read_at IS NULL", c.u.ID).Scan(&unread); err != nil {
		return nil, err
	}
	return map[string]any{"unread": unread}, nil
}

// newNotifications is true when the user has a notification written at or after the time of the
// audit row `since`: the feed names the entity `notification` for it, as for any other change.
func newNotifications(db querier, user, since int64) (bool, error) {
	var at string
	if err := db.QueryRow("SELECT at FROM klar_audit WHERE id=?", since).Scan(&at); err != nil {
		if err == sql.ErrNoRows {
			return false, nil
		}
		return false, err
	}
	var n int
	err := db.QueryRow("SELECT COUNT(*) FROM notifications WHERE user_id=? AND at>=?", user, at).Scan(&n)
	return n > 0, err
}
