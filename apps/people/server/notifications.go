package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"strconv"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Notifications (plan 3.2 and 7): one notice per person and event, written by the decision
// handlers and by the roll-forward with notify. klar-go keeps them per user and answers the
// bell. A kind is a code (leave.waiting, work.anniversary ...): the client writes the sentence
// in the person's language from the kind and its params.

// notify sends one notice to an employee. The bell belongs to a user, and an employee may have
// no account yet: their notice waits in notifications_waiting until they get one.
func notify(db DB, employee int64, kind string, params map[string]any, entity string, entityID int64, now string) error {
	var user int64
	err := db.QueryRow(`SELECT id FROM users WHERE employee_id=?`, employee).Scan(&user)
	if errors.Is(err, sql.ErrNoRows) {
		raw, err := json.Marshal(params)
		if err != nil {
			return err
		}
		_, err = db.Exec(`INSERT INTO notifications_waiting(employee_id,kind,params,entity,entity_id,created_at) VALUES(?,?,?,?,?,?)`, employee, kind, string(raw), entity, entityID, now)
		return err
	}
	if err != nil {
		return err
	}
	at, err := time.Parse(time.RFC3339, now)
	if err != nil {
		return err
	}
	return klar.Notify(db, at, klar.Notification{Kind: kind, Params: params, Entity: entity, EntityID: entityID}, user)
}

// deliverWaiting gives a new account what waited for its employee, oldest first, each with the
// time it was sent and whether it had been read.
func deliverWaiting(db DB, employee, user int64) error {
	if _, err := db.Exec(`INSERT INTO klar_notifications(user_id,at,kind,params,entity,entity_id,read_at,dismissed_at)
		SELECT ?,created_at,kind,params,entity,entity_id,read_at,dismissed_at FROM notifications_waiting WHERE employee_id=? ORDER BY created_at,id`, user, employee); err != nil {
		return err
	}
	_, err := db.Exec(`DELETE FROM notifications_waiting WHERE employee_id=?`, employee)
	return err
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
	case "delegation", "preferences", "savedViews", "":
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
	var latest int64
	if err := db.QueryRow(`SELECT COALESCE(MAX(id),0) FROM klar_audit`).Scan(&latest); err != nil {
		return nil, err
	}
	unread, newest, err := q.Unread()
	if err != nil {
		return nil, err
	}
	return map[string]any{"latest": latest, "entities": entities, "unread": unread, "newestNotification": newest}, nil
}
