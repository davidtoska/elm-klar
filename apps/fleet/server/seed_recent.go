package main

import (
	"fmt"
	"sort"
)

// The routes of today - 2 to today + 3 get their times, totals and violations from
// computeSchedule (plan section 3), so what the planner shows agrees with what is stored. The
// history before them stays arithmetic (seed_history.go). Nothing here draws from the seed's
// generator and no id changes: the pass only reorders and rewrites rows that exist.

// seedRecent runs after the fixtures and the maintenance (work orders decide
// vehicleUnavailable).
func (sd *seeder) seedRecent() {
	staged := map[int64]bool{}
	for _, id := range sd.fx.staged {
		staged[id] = true
	}
	type rt struct {
		id     int64
		status string
	}
	var routes []rt
	rows, err := sd.tx.Query("SELECT id,status FROM routes WHERE planned_on>=? AND planned_on<=? AND status<>'cancelled' ORDER BY id",
		addDays(sd.today, -2), addDays(sd.today, 3))
	if err != nil {
		panic(err)
	}
	for rows.Next() {
		var r rt
		_ = rows.Scan(&r.id, &r.status)
		routes = append(routes, r)
	}
	rows.Close()
	for _, r := range routes {
		if !staged[r.id] && sd.count1("SELECT COUNT(*) FROM stops WHERE route_id=? AND status<>'pending'", r.id) == 0 {
			sd.orderByWindow(r.id)
		}
		sd.applyPlan(r.id, r.status)
	}
}

// orderByWindow puts a route's stops in order of window start, then distance from the depot.
func (sd *seeder) orderByWindow(routeID int64) {
	type st struct {
		id         int64
		from, dist int
	}
	var stops []st
	rows, err := sd.tx.Query(`SELECT s.id,o.window_from_min,a.x_m,a.y_m FROM stops s JOIN orders o ON o.id=s.order_id JOIN addresses a ON a.id=o.address_id
		WHERE s.route_id=? ORDER BY s.seq`, routeID)
	if err != nil {
		panic(err)
	}
	for rows.Next() {
		var s st
		var x, y int
		_ = rows.Scan(&s.id, &s.from, &x, &y)
		s.dist = x*x/1000 + y*y/1000
		stops = append(stops, s)
	}
	rows.Close()
	sort.SliceStable(stops, func(i, j int) bool {
		if stops[i].from != stops[j].from {
			return stops[i].from < stops[j].from
		}
		if stops[i].dist != stops[j].dist {
			return stops[i].dist < stops[j].dist
		}
		return stops[i].id < stops[j].id
	})
	for i, s := range stops {
		sd.exec("UPDATE stops SET seq=? WHERE id=?", i+1, s.id)
	}
}

// applyPlan stores the computed plan of one route. A linked shift that would end before the
// driver is back is lengthened to the return plus 30 minutes first.
func (sd *seeder) applyPlan(routeID int64, status string) {
	in, err := loadPlanInput(sd.tx, routeID)
	if err != nil {
		panic(fmt.Errorf("plan input of route %d: %w", routeID, err))
	}
	p := computeSchedule(in)
	if in.ShiftStart >= 0 && p.Return > in.ShiftEnd+15 {
		sd.exec("UPDATE shifts SET ends_at=? WHERE id=(SELECT shift_id FROM routes WHERE id=?)", stamp(localInstant(in.Day, p.Return+30)), routeID)
		in.ShiftEnd = p.Return + 30
		p = computeSchedule(in)
	}
	planning := status == "draft" || status == "published" || status == "loading"
	for _, s := range p.Stops {
		sd.exec("UPDATE stops SET leg_m=?,leg_drive_min=?,planned_arrival_at=?,planned_departure_at=? WHERE id=?",
			s.LegM, s.LegMin, stamp(localInstant(in.Day, s.Arrive)), stamp(localInstant(in.Day, s.Depart)), s.StopID)
		if s.Status == "pending" && s.StopID != sd.fx.lateStop {
			sd.exec("UPDATE stops SET eta_at=planned_arrival_at WHERE id=?", s.StopID)
		}
	}
	sd.exec(`UPDATE routes SET planned_end_at=?,planned_km_x10=?,planned_drive_min=?,planned_service_min=?,planned_wait_min=?,planned_break_min=?,
		peak_g=?,peak_l=?,hard_violations=? WHERE id=?`, stamp(localInstant(in.Day, p.Return)), (p.KmM+50)/100, p.DriveMin, p.ServiceMin, p.WaitMin,
		p.BreakMin, p.PeakG, p.PeakL, p.Hard, routeID)
	if planning {
		sd.exec("UPDATE routes SET late_stops=? WHERE id=?", p.LateStops, routeID)
	}
	if status == "completed" {
		sd.exec("UPDATE routes SET completed_at=MAX(completed_at,planned_end_at) WHERE id=?", routeID)
	}
}

// longHaulArea is OSL's long-haul area. The plan's regional areas (Lillestrøm 18 km, Drammen
// 36 km) are too close for a truck route to break the daily driving limit, so the fixture
// OSL-<tomorrow>-04 drives to Innlandet, and its stops are site addresses placed there.
var longHaulArea = areaSeed{"OSL-I", "Innlandet", "regional", "2600", "2699", 0, 205000, 15000, true, true}

var longHaulStreets = []string{"Storgata 12", "Kirkegata 4", "Jernbanegata 19", "Fåberggata 88", "Industrivegen 7", "Strandvegen 31", "Bjørnstjerne Bjørnsons gate 2", "Elvegata 15"}

// longHaul moves the stops of a route to new site addresses of their customers in OSL's
// long-haul area (created here, in both seed sizes).
func (sd *seeder) longHaul(routeID int64) {
	d, a := sd.depots[0], longHaulArea
	areaID := sd.exec(`INSERT INTO areas(depot_id,code,name,kind,postal_from,postal_to,cx_m,cy_m,radius_m,residential,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)`,
		d.id, a.code, a.name, a.kind, a.from, a.to, a.cx, a.cy, a.radius, b2i(a.residential), sd.created, sd.created)
	type st struct{ stop, order, customer int64 }
	var stops []st
	rows, err := sd.tx.Query("SELECT s.id,s.order_id,o.customer_id FROM stops s JOIN orders o ON o.id=s.order_id WHERE s.route_id=? ORDER BY s.seq", routeID)
	if err != nil {
		panic(err)
	}
	for rows.Next() {
		var s st
		_ = rows.Scan(&s.stop, &s.order, &s.customer)
		stops = append(stops, s)
	}
	rows.Close()
	for i, s := range stops {
		street := longHaulStreets[i%len(longHaulStreets)]
		postal := fmt.Sprintf("26%02d", 10+i*7)
		x, y := offsetIn(a.cx, a.cy, a.radius, street)
		addr := sd.exec(`INSERT INTO addresses(customer_id,kind,label,street,postal_code,city,depot_id,area_id,x_m,y_m,created_at,updated_at)
			VALUES(?,'site',?,?,?,'Lillehammer',?,?,?,?,?,?)`, s.customer, "Innlandet "+fmt.Sprint(i+1), street, postal, d.id, areaID, x, y, sd.created, sd.created)
		sd.exec("UPDATE orders SET address_id=?,city='Lillehammer',postal_code=?,window_from_min=480,window_to_min=1080 WHERE id=?", addr, postal, s.order)
		sd.exec("UPDATE stops SET area_id=? WHERE id=?", areaID, s.stop)
	}
}
