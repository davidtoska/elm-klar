package main

import (
	"database/sql"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Notifications (plan sections 3 and 6.3, F20): each is for one user. They are written where the
// event happens (an exception opens, a route is published, an import is committed) and by the day
// roll (a work order due, a plan or standing order running out of dates). klar-go keeps them and
// serves the inbox. A row holds the parts of its sentence, which Copy.Notices words in the reader's
// language; the rows from before migration 12 hold an English title and body instead.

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

// notifyUsers tells each user, unless that user already has an unread notification of the same kind
// about the same record (a repeated event does not stack up).
func notifyUsers(db querier, users []int64, kind, entity string, entityID int64, params map[string]any, now time.Time) error {
	for _, id := range users {
		var have int
		if err := db.QueryRow("SELECT COUNT(*) FROM klar_notifications WHERE entity=? AND entity_id=? AND kind=? AND user_id=? AND read_at IS NULL", entity, entityID, kind, id).Scan(&have); err != nil {
			return err
		}
		if have > 0 {
			continue
		}
		if err := klar.Notify(db, now, klar.Notification{Kind: kind, Params: params, Entity: entity, EntityID: entityID}, id); err != nil {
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
	return notifyUsers(db, users, notifyException, "exception", id, map[string]any{"number": number, "code": kind, "ref": ref}, now)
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
	return notifyUsers(db, users, notifyRoute, "route", routeID, map[string]any{"route": code, "state": "published"}, now)
}

// notifyImportCommitted tells the user who made the import (called by the import commit).
func notifyImportCommitted(db querier, importID int64, now time.Time) error {
	var by int64
	var name string
	var rows int
	if err := db.QueryRow("SELECT created_by,filename,(SELECT COUNT(*) FROM import_rows WHERE import_id=imports.id AND order_id IS NOT NULL) FROM imports WHERE id=?", importID).Scan(&by, &name, &rows); err != nil {
		return err
	}
	return notifyUsers(db, []int64{by}, notifyImport, "import", importID, map[string]any{"file": name, "orders": rows}, now)
}
