package main

import (
	"database/sql"
	"fmt"
	"time"
)

// keepFixtures keeps the conditions of the demo true on the day the roll ends on (plan section
// 3): the Oslo depot has a free loading bay, one published route of today has a shift that is
// only planned (and is not sent out by the roll), and tomorrow has a draft with late stops.
func (m *simulator) keepFixtures(day string, last bool) error {
	if !last {
		return nil
	}
	db := m.s.store.db
	var depot int64
	var bays int
	if err := db.QueryRow("SELECT id,loading_bays FROM depots WHERE code='OSL'").Scan(&depot, &bays); err != nil {
		if err == sql.ErrNoRows {
			return nil
		}
		return err
	}
	// a free bay: the routes that have been loading longest leave
	for {
		var n int
		var id int64
		var at string
		if err := db.QueryRow("SELECT COUNT(*) FROM routes WHERE depot_id=? AND planned_on=? AND status='loading'", depot, day).Scan(&n); err != nil {
			return err
		}
		if n < bays {
			break
		}
		if err := db.QueryRow("SELECT id,departs_at FROM routes WHERE depot_id=? AND planned_on=? AND status='loading' ORDER BY departs_at,id LIMIT 1", depot, day).Scan(&id, &at); err != nil {
			return err
		}
		if at == "" {
			at = stamp(m.s.now())
		}
		if err := sendOutSQL(db, id, at); err != nil {
			return err
		}
	}
	// a published route whose shift is not confirmed
	var id, shift int64
	err := db.QueryRow(`SELECT id,shift_id FROM routes WHERE depot_id=? AND planned_on=? AND status='published' AND shift_id IS NOT NULL ORDER BY (SELECT ends_at FROM shifts WHERE id=routes.shift_id)>? DESC,departs_at DESC,id DESC LIMIT 1`, depot, day, stamp(m.s.now())).Scan(&id, &shift)
	if err == nil {
		m.reserved = id
		if _, err := db.Exec("UPDATE shifts SET status='planned',version=version+1 WHERE id=?", shift); err != nil {
			return err
		}
	} else if err != sql.ErrNoRows {
		return err
	}
	// a draft with late stops tomorrow
	tomorrow := nextDay(day)
	var drafts int
	if err := db.QueryRow("SELECT COUNT(*) FROM routes WHERE depot_id=? AND planned_on=? AND status='draft' AND stops_total>0", depot, tomorrow).Scan(&drafts); err != nil || drafts > 0 {
		return err
	}
	var version int
	err = db.QueryRow(`SELECT id,version FROM routes WHERE depot_id=? AND planned_on=? AND status='published' AND stops_total>0 ORDER BY late_stops DESC,stops_total DESC,id LIMIT 1`, depot, tomorrow).Scan(&id, &version)
	if err == sql.ErrNoRows {
		return nil
	}
	if err != nil {
		return err
	}
	_, _, err = m.call("POST", fmt.Sprintf("/api/routes/%d/status", id), map[string]any{"to": "draft", "version": version})
	return err
}

// resolveStale resolves, as System, the exceptions that are more than two hours past due in a
// depot where no person has acted in the last ten minutes, until at most six are open there.
func resolveStale(db querier, now time.Time, system int64) error {
	depots, err := idsOf(db, "SELECT id FROM depots ORDER BY id")
	if err != nil {
		return err
	}
	for _, depot := range depots {
		var open, recent int
		if err := db.QueryRow("SELECT COUNT(*) FROM exceptions WHERE depot_id=? AND status<>'resolved'", depot).Scan(&open); err != nil {
			return err
		}
		if open <= rollKeepOpen {
			continue
		}
		if err := db.QueryRow(`SELECT COUNT(*) FROM klar_audit a JOIN exceptions e ON e.id=a.entity_id WHERE a.entity='exception' AND e.depot_id=?
			AND a.user_id IS NOT NULL AND a.user_id<>? AND a.at>?`, depot, system, stamp(now.Add(-touchGuard))).Scan(&recent); err != nil {
			return err
		}
		if recent > 0 {
			continue
		}
		rows, err := db.Query(`SELECT id,number,kind,order_id FROM exceptions WHERE depot_id=? AND status<>'resolved' AND due_at<? ORDER BY due_at,id`, depot, stamp(now.Add(-2*time.Hour)))
		if err != nil {
			return err
		}
		type stale struct {
			id, order int64
			number    string
			kind      string
		}
		var list []stale
		for rows.Next() {
			var s stale
			var order sql.NullInt64
			if err := rows.Scan(&s.id, &s.number, &s.kind, &order); err != nil {
				rows.Close()
				return err
			}
			s.order = order.Int64
			list = append(list, s)
		}
		rows.Close()
		for _, s := range list {
			if open <= rollKeepOpen {
				break
			}
			resolution := "noted"
			switch s.kind {
			case "failedDelivery", "addressProblem", "damaged", "refused":
				resolution = "returnToSender"
				if _, err := db.Exec("UPDATE orders SET status='returned',version=version+1,updated_at=? WHERE id=? AND status='failed'", stamp(now), s.order); err != nil {
					return err
				}
			case "lateRisk":
				resolution = "informRecipient"
			case "vehicleBreakdown", "driverAbsent":
				resolution = "reassign"
			}
			if _, err := db.Exec(`UPDATE exceptions SET status='resolved',resolved_at=?,resolved_by='System',resolution=?,version=version+1,updated_at=? WHERE id=?`,
				stamp(now), resolution, stamp(now), s.id); err != nil {
				return err
			}
			if _, err := db.Exec("UPDATE klar_notifications SET read_at=? WHERE entity='exception' AND entity_id=? AND kind='exception' AND read_at IS NULL", stamp(now), s.id); err != nil {
				return err
			}
			if _, err := db.Exec(`INSERT INTO klar_audit(at,user_id,user_name,action,entity,entity_id,summary,detail,idempotency_key) VALUES(?,?,'System','exception.resolve','exception',?,?,?,'')`,
				stamp(now), system, s.id, "Resolved "+s.number+" as "+resolution, `{"resolution":"`+resolution+`"}`); err != nil {
				return err
			}
			open--
		}
	}
	return nil
}

// notifyDue writes the notifications the day roll owns: a work order that is due, a calendar
// plan or a standing order whose dates run out within four weeks.
func notifyDue(db querier, today string, now time.Time) error {
	horizon := addDays(today, 28)
	mechanics, err := idsOf(db, "SELECT id FROM users WHERE active=1 AND role='mechanic' ORDER BY id")
	if err != nil {
		return err
	}
	dispatchers, err := idsOf(db, "SELECT id FROM users WHERE active=1 AND role='dispatcher' ORDER BY id")
	if err != nil {
		return err
	}
	type item struct {
		id          int64
		name, about string
	}
	read := func(query string, args ...any) ([]item, error) {
		rows, err := db.Query(query, args...)
		if err != nil {
			return nil, err
		}
		defer rows.Close()
		var out []item
		for rows.Next() {
			var it item
			if err := rows.Scan(&it.id, &it.name, &it.about); err != nil {
				return nil, err
			}
			out = append(out, it)
		}
		return out, rows.Err()
	}
	orders, err := read(`SELECT w.id,w.number||' '||w.title,v.plate FROM work_orders w JOIN vehicles v ON v.id=w.vehicle_id WHERE w.status IN ('open','scheduled') AND w.due_on<=? ORDER BY w.id LIMIT 50`, today)
	if err != nil {
		return err
	}
	for _, it := range orders {
		if err := notifyUsers(db, mechanics, notifyWorkOrder, "workOrder", it.id, map[string]any{"order": it.name, "plate": it.about}, now); err != nil {
			return err
		}
	}
	plans, err := read(`SELECT p.id,p.title,v.plate FROM maintenance_plans p JOIN vehicles v ON v.id=p.vehicle_id WHERE p.active=1 AND p.basis='calendar'
		AND EXISTS(SELECT 1 FROM maintenance_plan_dates d WHERE d.plan_id=p.id) AND (SELECT MAX(due_on) FROM maintenance_plan_dates d WHERE d.plan_id=p.id)<? ORDER BY p.id LIMIT 50`, horizon)
	if err != nil {
		return err
	}
	for _, it := range plans {
		if err := notifyUsers(db, mechanics, notifyPlan, "maintenancePlan", it.id, map[string]any{"plan": it.name, "plate": it.about}, now); err != nil {
			return err
		}
	}
	standing, err := read(`SELECT c.id,c.name,s.rrule FROM standing_orders s JOIN customers c ON c.id=s.customer_id WHERE s.active=1
		AND EXISTS(SELECT 1 FROM standing_order_dates d WHERE d.standing_id=s.id) AND (SELECT MAX(due_on) FROM standing_order_dates d WHERE d.standing_id=s.id)<? ORDER BY s.id LIMIT 50`, horizon)
	if err != nil {
		return err
	}
	for _, it := range standing {
		if err := notifyUsers(db, dispatchers, notifyStanding, "customer", it.id, map[string]any{"customer": it.name, "repeat": it.about}, now); err != nil {
			return err
		}
	}
	return nil
}

// announceRoll writes one System audit row per entity the roll changed, so every client that
// polls the change feed refreshes what it shows.
func (m *simulator) announceRoll(today string, now time.Time) error {
	for _, e := range []string{"order", "route", "stop", "exception", "shift"} {
		if _, err := m.s.store.db.Exec(`INSERT INTO klar_audit(at,user_id,user_name,action,entity,entity_id,summary,detail,idempotency_key) VALUES(?,?,'System','dayRoll',?,0,?,'{}','')`,
			stamp(now), m.userID, e, "Day roll to "+today); err != nil {
			return err
		}
	}
	return nil
}
