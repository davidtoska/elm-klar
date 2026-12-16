package main

import (
	"fmt"
	"math/rand/v2"
	"time"
)

// The part of the day roll (F20) that plays a day's runs. A day that has passed cannot go
// through the handlers: they stamp the times of now, which would make every stop late. So the
// runs of a past day, and the stops of today that were due before now, are written here with
// the times of the plan and the seed's outcome rates (about 4 % failed, 7 % late), through the
// same tables and the same functions that open exceptions and recompute the statistics.

type rollStop struct {
	id, orderID, depot int64
	day, arrival       string
	dep                string
	from, to           int
	parcels, cod       int
	recipient          string
}

// runFailureReasons are the reasons a simulated driver gives for a stop that fails.
var runFailureReasons = []string{"nobodyHome", "noAccess", "refused"}

// sendOutSQL puts a route out at the given time and its planned orders on the road.
func sendOutSQL(db querier, routeID int64, at string) error {
	if _, err := db.Exec(`UPDATE routes SET status='out',started_at=COALESCE(started_at,?),version=version+1,updated_at=? WHERE id=?`, at, at, routeID); err != nil {
		return err
	}
	_, err := db.Exec(`UPDATE orders SET status='out',version=version+1,updated_at=? WHERE route_id=? AND status IN ('planned','dispatched')`, at, routeID)
	return err
}

// recordStops records the open stops of a route whose planned arrival is not after upTo (all of
// them when upTo is empty) and answers how many stops of the route are still open.
func recordStops(db querier, routeID int64, upTo string, rng *rand.Rand) (int, error) {
	rl, err := loadRules(db)
	if err != nil {
		return 0, err
	}
	q := `SELECT s.id,s.order_id,s.depot_id,s.day,s.planned_arrival_at,s.planned_departure_at,o.window_from_min,o.window_to_min,o.parcels,o.cod_minor,o.recipient_name
		FROM stops s JOIN orders o ON o.id=s.order_id WHERE s.route_id=? AND s.status IN ('pending','arrived')`
	args := []any{routeID}
	if upTo != "" {
		q += " AND s.planned_arrival_at<=?"
		args = append(args, upTo)
	}
	rows, err := db.Query(q+" ORDER BY s.seq", args...)
	if err != nil {
		return 0, err
	}
	var list []rollStop
	for rows.Next() {
		var s rollStop
		if err := rows.Scan(&s.id, &s.orderID, &s.depot, &s.day, &s.arrival, &s.dep, &s.from, &s.to, &s.parcels, &s.cod, &s.recipient); err != nil {
			rows.Close()
			return 0, err
		}
		list = append(list, s)
	}
	rows.Close()
	for _, s := range list {
		arr := localMinOn(s.day, s.arrival)
		service := localMinOn(s.day, s.dep) - arr
		if service < 2 {
			service = 5
		}
		arrived, status, reason, lateReason := arr+rng.IntN(13)-4, "delivered", "", ""
		var onTime any = 1
		late := 0
		roll := rng.IntN(1000)
		switch {
		case roll < 40:
			status, reason, onTime = "failed", runFailureReasons[rng.IntN(len(runFailureReasons))], nil
			arrived = min(arr+rng.IntN(10), s.to)
		case roll < 110 && upTo == "":
			arrived = s.to + 5 + rng.IntN(46)
			late, onTime = arrived-s.to-rl.OnTimeTolerance, 0
			if late >= rl.LateReasonMin {
				lateReason = "previousStop"
			}
		default:
			arrived = max(s.from, min(arrived, s.to))
		}
		done := arrived + service
		if status == "failed" {
			done = arrived + 3
		}
		arrivedAt, doneAt := stamp(localInstant(s.day, arrived)), stamp(localInstant(s.day, done))
		parcels, recipient, cash := 0, "", 0
		if status == "delivered" {
			parcels, recipient, cash = s.parcels, s.recipient, s.cod
		}
		if _, err := db.Exec(`UPDATE stops SET status=?,arrived_at=?,completed_at=?,eta_at=?,on_time=?,late_min=?,late_reason=?,failure_reason=?,parcels_done=?,recipient=?,
			cod_collected_minor=?,version=version+1,updated_at=? WHERE id=?`, status, arrivedAt, doneAt, arrivedAt, onTime, late, lateReason, reason, parcels, recipient, cash, doneAt, s.id); err != nil {
			return 0, err
		}
		if status == "delivered" {
			_, err = db.Exec("UPDATE orders SET status='delivered',delivered_at=?,version=version+1,updated_at=? WHERE id=?", doneAt, doneAt, s.orderID)
		} else {
			_, err = db.Exec("UPDATE orders SET status='failed',version=version+1,updated_at=? WHERE id=?", doneAt, s.orderID)
		}
		if err != nil {
			return 0, err
		}
		if _, err := db.Exec("INSERT INTO order_events(order_id,stop_id,at,kind,actor,detail) VALUES(?,?,?,?,?,?)", s.orderID, s.id, doneAt, status, "System", "Recorded by the day roll"); err != nil {
			return 0, err
		}
		if status == "failed" {
			kind := "failedDelivery"
			if reason == "refused" {
				kind = "refused"
			}
			if _, _, err := openException(db, kind, excRefs{OrderID: s.orderID, StopID: s.id}, localInstant(s.day, done)); err != nil {
				return 0, err
			}
		}
	}
	if _, err := db.Exec("UPDATE routes SET stops_done=(SELECT COUNT(*) FROM stops WHERE route_id=routes.id AND status NOT IN ('pending','arrived')) WHERE id=?", routeID); err != nil {
		return 0, err
	}
	var open int
	err = db.QueryRow("SELECT COUNT(*) FROM stops WHERE route_id=? AND status IN ('pending','arrived')", routeID).Scan(&open)
	return open, err
}

// completeRouteSQL closes a route whose stops are all recorded: the time of its last stop, the
// planned kilometres on the odometer.
func completeRouteSQL(db querier, routeID int64) error {
	var at string
	if err := db.QueryRow(`SELECT COALESCE((SELECT MAX(completed_at) FROM stops WHERE route_id=?),planned_end_at,'') FROM routes WHERE id=?`, routeID, routeID).Scan(&at); err != nil {
		return err
	}
	if _, err := db.Exec(`UPDATE routes SET status='completed',started_at=COALESCE(started_at,NULLIF(departs_at,''),?),completed_at=?,actual_km_x10=COALESCE(actual_km_x10,planned_km_x10),
		version=version+1,updated_at=? WHERE id=?`, at, at, at, routeID); err != nil {
		return err
	}
	_, err := db.Exec(`UPDATE vehicles SET odometer_km=odometer_km+(SELECT (COALESCE(actual_km_x10,0)+5)/10 FROM routes WHERE id=?),version=version+1,updated_at=?
		WHERE id=(SELECT vehicle_id FROM routes WHERE id=?)`, routeID, at, routeID)
	return err
}

// finishDay plays out every route of a day that has passed: drafts are cancelled (their orders
// go back to new, due today), the others are sent out, recorded and completed.
func (m *simulator) finishDay(day string, today string, now time.Time, rng *rand.Rand) error {
	db := m.s.store.db
	routes, err := rowsOf(db, `SELECT id,status,depot_id,version FROM routes WHERE planned_on=? AND status IN ('draft','published','loading','out')`, day)
	if err != nil {
		return err
	}
	depots := map[int64]bool{}
	for _, r := range routes {
		id, status, depot, version := r[0], r[1], r[2], r[3]
		depots[depot] = true
		if status == 1 { // draft
			if _, _, err := m.call("POST", fmt.Sprintf("/api/routes/%d/status", id), map[string]any{"to": "cancelled", "version": version}); err != nil {
				return err
			}
			continue
		}
		if status != 4 { // not yet out
			if err := sendOutSQL(db, id, stamp(localInstant(day, 6*60))); err != nil {
				return err
			}
		}
		open, err := recordStops(db, id, "", rng)
		if err != nil {
			return err
		}
		if open == 0 {
			if err := completeRouteSQL(db, id); err != nil {
				return err
			}
		}
	}
	for depot := range depots {
		if err := recomputeStats(db, day, depot); err != nil {
			return err
		}
	}
	// What the day left unplanned is due today.
	_, err = db.Exec("UPDATE orders SET due_on=?,version=version+1,updated_at=? WHERE status='new' AND due_on<?", today, stamp(now), today)
	return err
}

// rowsOf reads rows of an id, a status as a small number (1 draft, 2 published, 3 loading,
// 4 out), a depot and a version, for the loops of the day roll that change the rows they read.
func rowsOf(db querier, query string, args ...any) ([][4]int64, error) {
	rows, err := db.Query(query, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out [][4]int64
	for rows.Next() {
		var r [4]int64
		var status string
		if err := rows.Scan(&r[0], &status, &r[2], &r[3]); err != nil {
			return nil, err
		}
		r[1] = map[string]int64{"draft": 1, "published": 2, "loading": 3, "out": 4}[status]
		out = append(out, r)
	}
	return out, rows.Err()
}
