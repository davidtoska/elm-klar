package main

import (
	"encoding/json"
	"strconv"
	"time"
)

// Notifications (plan 3.2 and 7): one row per person and event, written by the decision
// handlers (notify) and by the roll-forward. The bell reads them with GET /api/notifications;
// read and dismissed state is kept here, per person, so it survives a reload. A kind is a
// code (leave.waiting, work.anniversary ...): the client writes the sentence in the
// person's language from the kind and its params.

type notificationOut struct {
	ID        int64          `json:"id"`
	Kind      string         `json:"kind"`
	Params    map[string]any `json:"params"`
	Entity    string         `json:"entity"`
	EntityID  int64          `json:"entityId"`
	CreatedAt Moment         `json:"createdAt"`
	Read      bool           `json:"read"`
}

const notificationPage = 30

// unreadNotifications counts what the bell shows on its corner.
func unreadNotifications(db DB, employee int64) int {
	return count(db, `SELECT COUNT(*) FROM notifications WHERE employee_id=? AND read_at IS NULL AND dismissed_at IS NULL`, employee)
}

// listNotifications answers the person's newest notifications that are not dismissed,
// newest first, with the count of unread ones (all of them, not only the page).
func (s *Server) listNotifications(q *req, db DB) (any, error) {
	me := q.user.EmployeeID
	limit := q.intParam("limit", notificationPage)
	if limit < 1 || limit > 100 {
		limit = notificationPage
	}
	before := q.intParam("before", 0)
	args := []any{me}
	cond := ""
	if before > 0 {
		cond = " AND id<?"
		args = append(args, before)
	}
	args = append(args, limit+1)
	rows, err := db.Query(`SELECT id,kind,params,entity,entity_id,created_at,read_at IS NOT NULL FROM notifications
		WHERE employee_id=? AND dismissed_at IS NULL`+cond+` ORDER BY id DESC LIMIT ?`, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []notificationOut{}
	for rows.Next() {
		var n notificationOut
		var params, at string
		if err := rows.Scan(&n.ID, &n.Kind, &params, &n.Entity, &n.EntityID, &at, &n.Read); err != nil {
			return nil, err
		}
		n.CreatedAt = Moment(at)
		if json.Unmarshal([]byte(params), &n.Params) != nil || n.Params == nil {
			n.Params = map[string]any{}
		}
		items = append(items, n)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	more := len(items) > limit
	if more {
		items = items[:limit]
	}
	rows.Close()
	return map[string]any{"items": items, "more": more, "unread": unreadNotifications(db, me)}, nil
}

type readInput struct {
	IDs []int64 `json:"ids"`
	All bool    `json:"all"`
}

// readNotifications marks the person's own notifications read: the listed ones, or all.
// A number that is not theirs is ignored, so nobody learns whether it exists.
func (s *Server) readNotifications(q *req, db DB) (any, error) {
	var in readInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	if len(in.IDs) > 500 {
		return nil, fieldErrors(map[string]string{"ids": q.say("At most 500 at a time.", "Høyst 500 om gangen.")})
	}
	now := s.stamp()
	me := q.user.EmployeeID
	if in.All {
		if _, err := db.Exec(`UPDATE notifications SET read_at=? WHERE employee_id=? AND read_at IS NULL`, now, me); err != nil {
			return nil, err
		}
	}
	for _, id := range in.IDs {
		if _, err := db.Exec(`UPDATE notifications SET read_at=? WHERE id=? AND employee_id=? AND read_at IS NULL`, now, id, me); err != nil {
			return nil, err
		}
	}
	return map[string]any{"unread": unreadNotifications(db, me)}, nil
}

// dismissNotification removes one notification from the bell for good (it is also read).
func (s *Server) dismissNotification(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	me := q.user.EmployeeID
	if count(db, `SELECT COUNT(*) FROM notifications WHERE id=? AND employee_id=?`, id, me) == 0 {
		return nil, notFound("The notification")
	}
	now := s.stamp()
	if _, err := db.Exec(`UPDATE notifications SET dismissed_at=COALESCE(dismissed_at,?),read_at=COALESCE(read_at,?) WHERE id=? AND employee_id=?`, now, now, id, me); err != nil {
		return nil, err
	}
	return map[string]any{"unread": unreadNotifications(db, me)}, nil
}

// rollNotify writes the notifications of the days from (exclusive) to today (inclusive):
// a probation that ends in 14 days (to the manager) and a work anniversary (to the
// person). A server that was off for more than a month tells only about the last 31 days.
func rollNotify(db DB, from, today, now string) error {
	last, ok := parseDate(today)
	first, ok2 := parseDate(from)
	if !ok || !ok2 {
		return nil
	}
	if last.Sub(first) > 31*24*time.Hour {
		first = last.AddDate(0, 0, -31)
	}
	for d := first.AddDate(0, 0, 1); !d.After(last); d = d.AddDate(0, 0, 1) {
		day := d.Format("2006-01-02")
		if err := probationNotices(db, d.AddDate(0, 0, 14).Format("2006-01-02"), now); err != nil {
			return err
		}
		if err := documentNotices(db, d.AddDate(0, 0, 30).Format("2006-01-02"), now); err != nil {
			return err
		}
		if err := anniversaryNotices(db, day, now); err != nil {
			return err
		}
	}
	return nil
}

func probationNotices(db DB, ends, now string) error {
	rows, err := db.Query(`SELECT id,manager_id,first_name||' '||last_name FROM employees
		WHERE probation_end=? AND status<>'terminated' AND manager_id IS NOT NULL ORDER BY id`, ends)
	if err != nil {
		return err
	}
	type row struct {
		id, manager int64
		name        string
	}
	var list []row
	for rows.Next() {
		var r row
		if err := rows.Scan(&r.id, &r.manager, &r.name); err != nil {
			rows.Close()
			return err
		}
		list = append(list, r)
	}
	rows.Close()
	for _, r := range list {
		if err := notify(db, r.manager, "probation.ends", map[string]any{"name": r.name, "date": ends}, "employee", r.id, now); err != nil {
			return err
		}
	}
	return nil
}

func anniversaryNotices(db DB, day, now string) error {
	year, _ := strconv.Atoi(day[:4])
	rows, err := db.Query(`SELECT id,hire_date FROM employees WHERE substr(hire_date,6)=? AND substr(hire_date,1,4)<? AND status<>'terminated' ORDER BY id`, day[5:], day[:4])
	if err != nil {
		return err
	}
	type row struct {
		id    int64
		years int
	}
	var list []row
	for rows.Next() {
		var r row
		var hired string
		if err := rows.Scan(&r.id, &hired); err != nil {
			rows.Close()
			return err
		}
		y, _ := strconv.Atoi(hired[:4])
		r.years = year - y
		list = append(list, r)
	}
	rows.Close()
	for _, r := range list {
		if err := notify(db, r.id, "work.anniversary", map[string]any{"years": r.years}, "employee", r.id, now); err != nil {
			return err
		}
	}
	return nil
}

// entityOfAudit maps the entity of an audit row to the name the client polls for.
func entityOfAudit(entity string) string {
	switch entity {
	case "onboarding":
		return "checklist"
	case "department", "user":
		return "employee"
	case "delegation", "preferences", "":
		return ""
	}
	return entity
}

// changesFeed is GET /api/changes?since=<audit id> (COMMON 1.17): the newest audit id and
// the entities written after `since`, one indexed query. The signed-in person's
// notification count comes along, so the bell needs no second poll.
func (s *Server) changesFeed(q *req, db DB) (any, error) {
	since := int64(q.intParam("since", 0))
	if since < 0 {
		return nil, fieldErrors(map[string]string{"since": q.say("Must be a whole number.", "Må være et heltall.")})
	}
	rows, err := db.Query(`SELECT DISTINCT entity FROM klar_audit WHERE id>? AND entity<>'' ORDER BY entity`, since)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	seen := map[string]bool{}
	entities := []string{}
	for rows.Next() {
		var e string
		if err := rows.Scan(&e); err != nil {
			return nil, err
		}
		if name := entityOfAudit(e); name != "" && !seen[name] {
			seen[name] = true
			entities = append(entities, name)
		}
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	rows.Close()
	me := q.user.EmployeeID
	var newest int64
	_ = db.QueryRow(`SELECT COALESCE(MAX(id),0) FROM notifications WHERE employee_id=?`, me).Scan(&newest)
	var latest int64
	_ = db.QueryRow(`SELECT COALESCE(MAX(id),0) FROM klar_audit`).Scan(&latest)
	return map[string]any{"latest": latest, "entities": entities, "unread": unreadNotifications(db, me), "newestNotification": newest}, nil
}
