package main

import (
	"fmt"
	"time"
)

// seedExceptions writes an exception for every failed or partly delivered stop (resolved, but
// the last three days' are open or acknowledged), the late stop of OSL today -02 and a
// handful of other kinds, so every kind, severity and status exists.
func (sd *seeder) seedExceptions() {
	n := 7300
	ids := map[string]int64{}
	for _, e := range []string{"dana@fleet.test", "bjorn@fleet.test"} {
		ids[e] = sd.q1("SELECT id FROM users WHERE email=?", e)
	}
	staffOf := func(depot int64) (int64, string) {
		if depot == sd.depots[0].id || (len(sd.depots) > 4 && depot == sd.depots[4].id) {
			return ids["dana@fleet.test"], "Dana Dispatcher"
		}
		return ids["bjorn@fleet.test"], "Bjørn Berg"
	}
	type row struct {
		kind, severity, status, resolution, note string
		order, stop, route, vehicle, driver      any
		depot                                    int64
		opened, due                              time.Time
		assigned                                 bool
	}
	insert := func(r row) {
		n++
		uid, name := staffOf(r.depot)
		var assigned any
		var resolvedAt, resolvedBy any
		if r.status == "acknowledged" || r.assigned {
			assigned = uid
		}
		if r.status == "resolved" {
			resolvedAt = stamp(r.opened.Add(time.Duration(90+n%240) * time.Minute))
			resolvedBy = name
		}
		sd.exec(`INSERT INTO exceptions(number,kind,severity,status,order_id,stop_id,route_id,vehicle_id,driver_id,depot_id,opened_at,due_at,assigned_to,resolved_at,resolved_by,resolution,note,created_at,updated_at)
			VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`, fmt.Sprintf("EX-%06d", n), r.kind, r.severity, r.status, r.order, r.stop, r.route, r.vehicle, r.driver,
			r.depot, stamp(r.opened), stamp(r.due), assigned, resolvedAt, resolvedBy, r.resolution, r.note, stamp(r.opened), stamp(r.opened))
	}
	recent := addDays(sd.today, -2)
	rows, err := sd.tx.Query(`SELECT s.id,s.order_id,s.route_id,s.driver_id,s.depot_id,s.day,s.completed_at,s.failure_reason,s.status,s.attempt,
		o.priority,o.cooled,o.status,o.number,r.vehicle_id FROM stops s JOIN orders o ON o.id=s.order_id JOIN routes r ON r.id=s.route_id
		WHERE s.status IN ('failed','partial') ORDER BY s.id`)
	if err != nil {
		panic(err)
	}
	type fs struct {
		stop, order, route, depot, attempt int64
		driver, vehicle                    any
		day, at, reason, status, priority  string
		cooled                             bool
		ostatus, number                    string
	}
	var list []fs
	for rows.Next() {
		var f fs
		var cooled int
		_ = rows.Scan(&f.stop, &f.order, &f.route, &f.driver, &f.depot, &f.day, &f.at, &f.reason, &f.status, &f.attempt, &f.priority, &cooled, &f.ostatus, &f.number, &f.vehicle)
		f.cooled = cooled == 1
		list = append(list, f)
	}
	rows.Close()
	for _, f := range list {
		opened, _ := time.Parse(time.RFC3339, f.at)
		kind := "failedDelivery"
		switch {
		case f.status == "partial" || f.reason == "damaged":
			kind = "damaged"
		case f.reason == "wrongAddress":
			kind = "addressProblem"
		case f.reason == "refused":
			kind = "refused"
		}
		severity := "medium"
		if f.priority != "normal" || f.cooled {
			severity = "high"
		}
		due := localInstant(f.day, 900)
		if f.cooled || f.priority == "critical" || localMin(f.at) >= 900 {
			due = opened.Add(30 * time.Minute)
		}
		r := row{kind: kind, severity: severity, status: "resolved", order: f.order, stop: f.stop, route: f.route, vehicle: f.vehicle, driver: f.driver, depot: f.depot, opened: opened, due: due}
		switch {
		case f.number == "NF-100006" && f.attempt == 3:
			r.status = "open"
		case f.day >= recent:
			r.status = "open"
			if f.stop%3 == 0 && f.number != "NF-100003" {
				r.status = "acknowledged"
			}
		default:
			switch f.ostatus {
			case "returned":
				r.resolution = "returnToSender"
			case "on_hold":
				r.resolution = "hold"
			default:
				r.resolution = "newAttempt"
			}
		}
		insert(r)
	}
	// the stop that is 25 minutes past its window
	var lateOrder, lateRoute, depot int64
	var wto int
	_ = sd.tx.QueryRow("SELECT s.order_id,s.route_id,s.depot_id,o.window_to_min FROM stops s JOIN orders o ON o.id=s.order_id WHERE s.id=?", sd.fx.lateStop).Scan(&lateOrder, &lateRoute, &depot, &wto)
	now := localInstant(sd.today, 630)
	insert(row{kind: "lateRisk", severity: "medium", status: "open", order: lateOrder, stop: sd.fx.lateStop, route: lateRoute, depot: depot, opened: now.Add(-12 * time.Minute), due: localInstant(sd.today, wto)})

	// Other kinds on routes of today (staged) and of the past.
	byCode := func(code string) (route, vehicle, driver any, depotID int64) {
		var v, d any
		var id, dep int64
		if err := sd.tx.QueryRow("SELECT id,vehicle_id,driver_id,depot_id FROM routes WHERE code=?", code).Scan(&id, &v, &d, &dep); err != nil {
			return nil, nil, nil, sd.depots[0].id
		}
		return id, v, d, dep
	}
	t := sd.today[2:4] + sd.today[5:7] + sd.today[8:10]
	urgent := 15 * time.Minute // exception_urgent_min
	if rt, v, d, dep := byCode("BGO-" + t + "-02"); rt != nil {
		insert(row{kind: "vehicleBreakdown", severity: "high", status: "acknowledged", route: rt, vehicle: v, driver: d, depot: dep, opened: now.Add(-40 * time.Minute), due: now.Add(-25*time.Minute + urgent), note: "Engine warning light, driver continues carefully"})
	}
	if rt, v, d, dep := byCode("BGO-" + t + "-03"); rt != nil {
		insert(row{kind: "driverAbsent", severity: "high", status: "acknowledged", route: rt, vehicle: v, driver: d, depot: dep, opened: now.Add(-3 * time.Hour), due: localInstant(sd.today, 900), note: "Called in sick"})
	}
	if rt, v, d, dep := byCode("OSL-" + t + "-06"); rt != nil {
		insert(row{kind: "vehicleUnavailable", severity: "medium", status: "open", route: rt, vehicle: v, driver: d, depot: dep, opened: now.Add(-90 * time.Minute), due: localInstant(sd.today, 900), note: "Work order scheduled over the day"})
	}
	if rt, v, d, dep := byCode("BGO-" + t + "-04"); rt != nil {
		insert(row{kind: "missingProof", severity: "low", status: "open", route: rt, vehicle: v, driver: d, depot: dep, opened: now.Add(-2 * time.Hour), due: localInstant(addDays(sd.today, 1), 1020)})
	}
	count := 12
	if sd.spec.name == "full" {
		count = 600
	}
	var past []int64
	rr, err := sd.tx.Query("SELECT id FROM routes WHERE status='completed' AND planned_on<? ORDER BY id", addDays(sd.today, -3))
	if err != nil {
		panic(err)
	}
	for rr.Next() {
		var id int64
		_ = rr.Scan(&id)
		past = append(past, id)
	}
	rr.Close()
	kinds := []struct{ kind, severity, resolution string }{
		{"vehicleBreakdown", "high", "reassign"}, {"driverAbsent", "high", "reassign"}, {"vehicleUnavailable", "medium", "cancelRoute"},
		{"missingProof", "low", "noted"}, {"lateRisk", "medium", "informRecipient"},
	}
	for i := 0; i < count && len(past) > 0; i++ {
		id := past[(i*len(past))/count%len(past)]
		var day string
		var v, d any
		var dep int64
		_ = sd.tx.QueryRow("SELECT planned_on,vehicle_id,driver_id,depot_id FROM routes WHERE id=?", id).Scan(&day, &v, &d, &dep)
		k := kinds[i%len(kinds)]
		opened := localInstant(day, 600+i%240)
		insert(row{kind: k.kind, severity: k.severity, status: "resolved", resolution: k.resolution, route: id, vehicle: v, driver: d, depot: dep, opened: opened, due: opened.Add(urgent)})
	}
}
