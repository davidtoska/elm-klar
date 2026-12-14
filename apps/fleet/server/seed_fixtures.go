package main

import (
	"fmt"
	"time"
)

// Fixtures and edge cases of plan section 3, staged as at 10:30 of `today` (the demo clock's
// start). The history writes today and tomorrow of every depot; the fixtures rebuild the days of
// OSL (today, tomorrow) and BGO (today) from a list of specs, so the codes, statuses and
// vehicles are the ones the demo and the tests name. Everything is appended (new rows get the
// next ids); the order numbers NF-100001 to NF-100007 are taken by swapping with the holder.

// fixSpec is one fixture route.
type fixSpec struct {
	num        int    // the number in the route code: OSL-261214-<num>
	status     string // draft published loading out completed
	plan       []string
	stops      int
	depart     int
	vehicle    []string // preferred vehicle kinds, first match wins
	driver     int64    // wanted driver id, 0 = any free one
	noDriver   bool
	noVehicle  bool
	keepOrder  bool
	allowFixed bool
	regional   bool
	small      bool // part of the small seed
}

var oslToday = []fixSpec{
	{num: 1, status: "out", plan: []string{"delivered", "delivered", "delivered"}, stops: 9, depart: 510, vehicle: []string{"reefer_van"}, driver: 1, small: true},
	{num: 2, status: "out", plan: []string{"delivered", "partial", "skipped", "failed"}, stops: 8, depart: 495, vehicle: []string{"truck"}, driver: 3, small: true},
	{num: 3, status: "out", plan: []string{"delivered", "delivered"}, stops: 7, depart: 510},
	{num: 4, status: "out", plan: []string{"delivered", "delivered", "delivered", "delivered"}, stops: 8, depart: 480},
	{num: 5, status: "completed", stops: 6, depart: 360},
	{num: 6, status: "loading", stops: 5, depart: 690, small: true},
	{num: 7, status: "loading", stops: 5, depart: 705, small: true},
	{num: 8, status: "published", stops: 6, depart: 720, driver: 2, small: true},
	{num: 9, status: "published", stops: 5, depart: 735},
	{num: 10, status: "published", stops: 5, depart: 750},
	{num: 11, status: "published", stops: 5, depart: 765, small: true},
	{num: 12, status: "draft", stops: 4, depart: 780, noDriver: true, noVehicle: true, small: true},
}

var oslTomorrow = []fixSpec{
	{num: 1, status: "published", stops: 7, depart: 420, vehicle: []string{"reefer_van"}, driver: 1, small: true},
	{num: 2, status: "published", stops: 7, depart: 435, vehicle: []string{"van"}, driver: 2, small: true},
	{num: 3, status: "draft", stops: 6, depart: 510, noDriver: true, noVehicle: true, small: true},
	{num: 4, status: "draft", stops: 4, depart: 360, vehicle: []string{"reefer_truck", "truck"}, regional: true, small: true},
	{num: 5, status: "cancelled", stops: 4, depart: 480, noDriver: true, noVehicle: true, small: true},
	{num: 6, status: "cancelled", stops: 3, depart: 480, noDriver: true, noVehicle: true, small: true},
	{num: 9, status: "draft", stops: 38, depart: 390, vehicle: []string{"truck"}, keepOrder: true, allowFixed: true, noDriver: true, small: true},
}

var bgoToday = []fixSpec{
	{num: 1, status: "out", plan: []string{"delivered", "partial", "skipped"}, stops: 7, depart: 495, small: true},
	{num: 2, status: "out", plan: []string{"delivered", "delivered", "delivered"}, stops: 6, depart: 480, small: true},
	{num: 3, status: "published", stops: 5, depart: 720, small: true},
	{num: 4, status: "completed", stops: 5, depart: 360, small: true},
	{num: 5, status: "loading", stops: 4, depart: 690},
}

// fixInfo is what the later seed files need to know about the staging.
type fixInfo struct {
	lateStop   int64   // the remaining stop of OSL today -02 that is 25 minutes past its window
	failedNo   int64   // order id of NF-100003
	fredrik    int64   // driver id of 9001
	badRoute   string  // OSL tomorrow -04
	staged     []int64 // routes written by the fixtures
	jonasShift int64
}

func (sd *seeder) q1(query string, args ...any) int64 {
	var id int64
	if err := sd.tx.QueryRow(query, args...).Scan(&id); err != nil {
		panic(fmt.Errorf("%w in %.70s", err, query))
	}
	return id
}

func (sd *seeder) routeIDByCode(code string) int64 {
	return sd.q1("SELECT id FROM routes WHERE code=?", code)
}

func (sd *seeder) seedFixtures() {
	sd.fx = &fixInfo{}
	sd.reserveDrivers()
	sd.buildFixtureDay(0, 0, oslToday)
	sd.buildFixtureDay(1, 0, oslTomorrow)
	sd.buildFixtureDay(0, 1, bgoToday)
	sd.fixtureShifts()
	sd.fixtureOrders()
	sd.fixtureFailedThrice()
	sd.fixtureStates()
	sd.edgeCases()
}

// reserveDrivers makes the last OSL driver Fredrik Ledig, 9001: licence C, cold chain, no shift
// and no route from today to today + 7.
func (sd *seeder) reserveDrivers() {
	d := sd.drivers[sd.spec.drivers[0]-1]
	sd.fx.fredrik = d.id
	sd.exec("UPDATE drivers SET employee_no='9001',name='Fredrik Ledig',licence='C',cold_chain=1,active=1 WHERE id=?", d.id)
	d.rank, d.cold, d.name = 2, true, "Fredrik Ledig"
}

// fixtureDrivers are never given a route by the picker: Fredrik, and Jonas and driver 4 on
// tomorrow (their shifts are fixtures of their own).
func (sd *seeder) reserved(id int64, offset int) bool {
	if id == sd.fx.fredrik {
		return true
	}
	return offset == 1 && (id == 3 || id == 4)
}

// localMin is the local minute of the day of a stored instant.
func localMin(at string) int {
	t, err := time.Parse(time.RFC3339, at)
	if err != nil {
		return 0
	}
	t = t.In(osloZone())
	return t.Hour()*60 + t.Minute()
}

// removeRoutes deletes the routes of one depot day with their stops, orders and shifts.
func (sd *seeder) removeRoutes(depotID int64, day string) {
	var orders, shifts, routes []int64
	collect := func(query string, into *[]int64) {
		rows, err := sd.tx.Query(query, depotID, day)
		if err != nil {
			panic(err)
		}
		for rows.Next() {
			var id int64
			_ = rows.Scan(&id)
			*into = append(*into, id)
		}
		rows.Close()
	}
	collect("SELECT order_id FROM stops WHERE route_id IN (SELECT id FROM routes WHERE depot_id=? AND planned_on=?)", &orders)
	collect("SELECT shift_id FROM routes WHERE shift_id IS NOT NULL AND depot_id=? AND planned_on=?", &shifts)
	collect("SELECT id FROM routes WHERE depot_id=? AND planned_on=?", &routes)
	for _, id := range routes {
		sd.exec("DELETE FROM stops WHERE route_id=?", id)
	}
	for _, id := range orders {
		sd.exec("DELETE FROM orders WHERE id=?", id)
	}
	for _, id := range routes {
		sd.exec("DELETE FROM routes WHERE id=?", id)
	}
	for _, id := range shifts {
		sd.exec("DELETE FROM shifts WHERE id=?", id)
	}
}

// pickPair chooses a vehicle and a driver for a fixture route. A nil driver means none was
// free (only drafts may go without).
func (sd *seeder) pickPair(di, offset int, sp fixSpec, usedV, usedD map[int64]bool) (*sVehicle, *sDriver) {
	var cands []*sVehicle
	for _, kind := range append(append([]string{}, sp.vehicle...), "") {
		for _, v := range sd.vehicles {
			if v.depot != di || usedV[v.id] || (offset == 1 && v.fixed && !sp.allowFixed) || (kind != "" && v.kind != kind) {
				continue
			}
			dup := false
			for _, c := range cands {
				dup = dup || c == v
			}
			if !dup {
				cands = append(cands, v)
			}
		}
	}
	for _, v := range cands {
		if sp.noDriver {
			return v, nil
		}
		var best *sDriver
		for _, x := range sd.drivers {
			if x.depot != di || usedD[x.id] || sd.reserved(x.id, offset) {
				continue
			}
			if sp.driver != 0 {
				if x.id == sp.driver {
					best = x
				}
				continue
			}
			if x.id <= 3 || x.rank < v.rank || (v.cooled && !x.cold) || x.id == sd.fx.fredrik {
				continue
			}
			if best == nil || x.rank < best.rank {
				best = x
			}
		}
		if best != nil {
			return v, best
		}
		if sp.status == "draft" {
			return v, nil
		}
	}
	return nil, nil
}

// buildFixtureDay replaces the routes of one depot day with the fixture routes.
func (sd *seeder) buildFixtureDay(offset, di int, specs []fixSpec) {
	day := addDays(sd.today, offset)
	d := sd.depots[di]
	sd.removeRoutes(d.id, day)
	usedV, usedD := map[int64]bool{}, map[int64]bool{}
	var biggest *sVehicle
	for _, v := range sd.vehicles {
		if v.depot == di && (biggest == nil || v.capG > biggest.capG) {
			biggest = v
		}
	}
	var anyDriver *sDriver
	for _, x := range sd.drivers {
		if x.depot == di {
			anyDriver = x
			break
		}
	}
	for _, sp := range specs {
		if sd.spec.name == "small" && !sp.small {
			continue
		}
		v, x := sd.pickPair(di, offset, sp, usedV, usedD)
		stripV, stripD := sp.noVehicle, x == nil
		if sp.noVehicle {
			v = nil
		}
		if v == nil {
			if sp.status != "draft" && sp.status != "cancelled" {
				continue
			}
			v, stripV = biggest, true
		} else {
			usedV[v.id] = true
		}
		if x == nil {
			x = anyDriver
		} else {
			usedD[x.id] = true
		}
		sd.routeNo[day+d.code] = sp.num - 1
		sd.stopsWant, sd.departAt, sd.keepOrder = sp.stops, sp.depart, sp.keepOrder
		sd.seedRoute(offset, day, di, 0, v, x, sp.regional && d.regional() != nil, "published")
		sd.stopsWant, sd.departAt, sd.keepOrder = 0, 0, false
		code := fmt.Sprintf("%s-%s-%02d", d.code, day[2:4]+day[5:7]+day[8:10], sp.num)
		id := sd.routeIDByCode(code)
		if sp.status == "cancelled" {
			sd.exec("UPDATE orders SET status='new',route_id=NULL WHERE route_id=?", id)
			sd.exec("DELETE FROM stops WHERE route_id=?", id)
			sd.exec("UPDATE routes SET status='cancelled',stops_total=0,stops_done=0,late_stops=0,published_at=NULL WHERE id=?", id)
			stripV, stripD = true, true
		} else {
			sd.restage(id, day, sp.status, sp.plan)
		}
		if stripV {
			sd.exec("UPDATE routes SET vehicle_id=NULL WHERE id=?", id)
		}
		if stripD {
			shift := sd.q1("SELECT COALESCE(shift_id,0) FROM routes WHERE id=?", id)
			sd.exec("UPDATE routes SET driver_id=NULL,shift_id=NULL WHERE id=?", id)
			sd.exec("UPDATE stops SET driver_id=NULL WHERE route_id=?", id)
			sd.exec("DELETE FROM shifts WHERE id=?", shift)
		}
		sd.fx.staged = append(sd.fx.staged, id)
	}
}

type fxStop struct {
	id, orderID               int64
	arr, dep                  string
	wto, parcels, cod, status int
	recipient                 string
}

// restage sets a route's status and its stops: orders on a `loading` route are dispatched,
// on published and draft routes planned; plan lists the outcomes of the first stops of a
// route that is out (the rest are pending); a completed route has every stop delivered.
func (sd *seeder) restage(routeID int64, day, status string, plan []string) {
	rows, err := sd.tx.Query(`SELECT s.id,s.order_id,s.planned_arrival_at,s.planned_departure_at,o.window_to_min,o.parcels,o.cod_minor,o.recipient_name
		FROM stops s JOIN orders o ON o.id=s.order_id WHERE s.route_id=? ORDER BY s.seq`, routeID)
	if err != nil {
		panic(err)
	}
	var stops []fxStop
	for rows.Next() {
		var f fxStop
		_ = rows.Scan(&f.id, &f.orderID, &f.arr, &f.dep, &f.wto, &f.parcels, &f.cod, &f.recipient)
		stops = append(stops, f)
	}
	rows.Close()
	pendingOrder := map[string]string{"completed": "delivered", "out": "out", "loading": "dispatched", "published": "planned", "draft": "planned"}[status]
	done := 0
	for i, f := range stops {
		st := "pending"
		if status == "completed" {
			st = "delivered"
		} else if status == "out" && i < len(plan) {
			st = plan[i]
		}
		recipient := f.recipient
		if recipient == "" {
			recipient = "Reception"
		}
		sd.exec(`UPDATE stops SET status='pending',arrived_at=NULL,completed_at=NULL,on_time=NULL,late_min=0,late_reason='',failure_reason='',parcels_done=0,recipient='',cod_collected_minor=0,eta_at=planned_arrival_at,driver_id=(SELECT driver_id FROM routes WHERE id=route_id) WHERE id=?`, f.id)
		sd.exec("UPDATE orders SET status=?,route_id=?,delivered_at=NULL WHERE id=?", pendingOrder, routeID, f.orderID)
		switch st {
		case "delivered":
			sd.exec(`UPDATE stops SET status='delivered',arrived_at=?,completed_at=?,eta_at=?,on_time=1,parcels_done=?,recipient=?,cod_collected_minor=? WHERE id=?`,
				f.arr, f.dep, f.arr, f.parcels, recipient, f.cod, f.id)
			sd.exec("UPDATE orders SET status='delivered',delivered_at=? WHERE id=?", f.dep, f.orderID)
		case "partial":
			sd.exec("UPDATE orders SET parcels=3 WHERE id=?", f.orderID)
			sd.exec(`UPDATE stops SET status='partial',arrived_at=?,completed_at=?,eta_at=?,parcels_done=2,recipient=?,failure_reason='damaged' WHERE id=?`, f.arr, f.dep, f.arr, recipient, f.id)
		case "failed":
			sd.exec(`UPDATE stops SET status='failed',arrived_at=?,completed_at=?,eta_at=?,failure_reason='noOneHome' WHERE id=?`, f.arr, f.arr, f.arr, f.id)
			sd.exec("UPDATE orders SET status='failed' WHERE id=?", f.orderID)
		case "skipped":
			sd.exec("UPDATE stops SET status='skipped',failure_reason='' WHERE id=?", f.id)
			sd.exec("UPDATE orders SET status='new',attempts=attempts+1,route_id=NULL WHERE id=?", f.orderID)
		}
		if st != "pending" {
			done++
		}
	}
	published := any(nil)
	if status != "draft" {
		published = stamp(localInstant(addDays(day, -1), 900))
	}
	started := "NULL"
	if status == "out" || status == "completed" {
		started = "departs_at"
	}
	completed, km := "NULL", "NULL"
	if status == "completed" {
		completed, km = "planned_end_at", "planned_km_x10"
	}
	sd.exec(fmt.Sprintf(`UPDATE routes SET status=?,stops_done=?,published_at=?,started_at=%s,completed_at=%s,actual_km_x10=%s,late_stops=0 WHERE id=?`, started, completed, km),
		status, done, published, routeID)
}

// fixtureShifts: Jonas works until 22:00 today and not tomorrow, driver 4 has a planned
// early shift tomorrow, and OSL today -11 has an unconfirmed shift.
func (sd *seeder) fixtureShifts() {
	today, tomorrow := sd.today, addDays(sd.today, 1)
	osl := sd.depots[0]
	sd.exec("DELETE FROM shifts WHERE driver_id=? AND starts_at>=?", sd.fx.fredrik, stamp(localInstant(today, 0)))
	if id := sd.q1("SELECT shift_id FROM routes WHERE code=?", "OSL-"+today[2:4]+today[5:7]+today[8:10]+"-02"); id > 0 {
		sd.exec("UPDATE shifts SET ends_at=? WHERE id=?", stamp(localInstant(today, 1320)), id)
		sd.fx.jonasShift = id
	}
	sd.exec("UPDATE shifts SET status='planned' WHERE id=(SELECT shift_id FROM routes WHERE code=?)", "OSL-"+today[2:4]+today[5:7]+today[8:10]+"-11")
	from, to := stamp(localInstant(tomorrow, 0)), stamp(localInstant(addDays(tomorrow, 1), 0))
	for k, off := range []int{-3, -5} { // shifts that were cancelled
		day := addDays(today, off)
		sd.exec(`INSERT INTO shifts(driver_id,depot_id,vehicle_id,starts_at,ends_at,kind,status,break_min,note,created_at,updated_at) VALUES(?,?,NULL,?,?,'regular','cancelled',30,'Cancelled by the driver',?,?)`,
			sd.drivers[4+k].id, osl.id, stamp(localInstant(day, 360)), stamp(localInstant(day, 840)), sd.created, sd.created)
	}
	sd.exec("DELETE FROM shifts WHERE driver_id IN (3,4) AND starts_at>=? AND starts_at<?", from, to)
	sd.exec(`INSERT INTO shifts(driver_id,depot_id,vehicle_id,starts_at,ends_at,kind,status,break_min,created_at,updated_at) VALUES(4,?,NULL,?,?,'regular','planned',30,?,?)`,
		osl.id, stamp(localInstant(tomorrow, 360)), stamp(localInstant(tomorrow, 840)), sd.created, sd.created)
}

// swapNumber gives an order a fixture number and its former holder the order's old number.
func (sd *seeder) swapNumber(orderID int64, want string) {
	var old string
	if err := sd.tx.QueryRow("SELECT number FROM orders WHERE id=?", orderID).Scan(&old); err != nil || old == want {
		return
	}
	var holder int64
	if err := sd.tx.QueryRow("SELECT id FROM orders WHERE number=?", want).Scan(&holder); err == nil {
		sd.exec("UPDATE orders SET number='TMP' WHERE id=?", holder)
		sd.exec("UPDATE orders SET number=? WHERE id=?", want, orderID)
		sd.exec("UPDATE orders SET number=? WHERE id=?", old, holder)
		return
	}
	sd.exec("UPDATE orders SET number=? WHERE id=?", want, orderID)
}

func (sd *seeder) fixtureOrders() {
	osl, tomorrow := sd.depots[0].id, addDays(sd.today, 1)
	pick := func(skip int) int64 {
		return sd.q1(`SELECT o.id FROM orders o JOIN customers c ON c.id=o.customer_id WHERE o.due_on=? AND o.depot_id=? AND o.status='new' AND o.service='delivery'
			ORDER BY (c.segment='building') DESC, o.id LIMIT 1 OFFSET ?`, tomorrow, osl, skip)
	}
	big := pick(0)
	sd.exec("UPDATE orders SET weight_g=900000,volume_l=2500,needs_tail_lift=1,cooled=0,parcels=3 WHERE id=?", big)
	sd.swapNumber(big, "NF-100004")
	small := pick(1)
	sd.exec("UPDATE orders SET weight_g=40000,volume_l=120,cooled=1,needs_tail_lift=0 WHERE id=?", small)
	sd.swapNumber(small, "NF-100005")
	old := sd.q1("SELECT id FROM orders WHERE status='delivered' ORDER BY due_on,id LIMIT 1")
	sd.exec("UPDATE orders SET pod_required=1,delivery_code=COALESCE(delivery_code,'7305'),recipient_name=CASE WHEN recipient_name='' THEN 'Hanne Berg' ELSE recipient_name END WHERE id=?", old)
	sd.exec("UPDATE stops SET recipient=(SELECT recipient_name FROM orders WHERE id=?) WHERE order_id=? AND recipient=''", old, old)
	sd.swapNumber(old, "NF-100007")
}

// fixtureFailedThrice writes NF-100006: three failed attempts on three completed OSL routes.
func (sd *seeder) fixtureFailedThrice() {
	type rt struct {
		id          int64
		day, driver any
	}
	var routes []rt
	seen := map[string]bool{}
	rows, err := sd.tx.Query("SELECT id,planned_on,driver_id FROM routes WHERE depot_id=? AND status='completed' AND planned_on<? ORDER BY planned_on DESC,id", sd.depots[0].id, addDays(sd.today, -4))
	if err != nil {
		panic(err)
	}
	for rows.Next() {
		var r rt
		var day string
		_ = rows.Scan(&r.id, &day, &r.driver)
		if !seen[day] && len(routes) < 3 {
			seen[day] = true
			r.day = day
			routes = append(routes, r)
		}
	}
	rows.Close()
	if len(routes) < 3 {
		panic("no three completed OSL days for NF-100006")
	}
	a := sd.depotDeck[0].draw(sd.rng)
	o := sd.genOrder(a, routes[0].day.(string))
	o.status, o.attempts, o.routeID = "failed", 3, routes[0].id
	sd.save(o)
	sd.swapNumber(o.id, "NF-100006")
	for k := 2; k >= 0; k-- { // oldest attempt first
		r := routes[k]
		var last string
		var seq int
		sd.q1("SELECT COALESCE(MAX(seq),0) FROM stops WHERE route_id=?", r.id)
		_ = sd.tx.QueryRow("SELECT COALESCE(MAX(seq),0),COALESCE(MAX(planned_departure_at),'') FROM stops WHERE route_id=?", r.id).Scan(&seq, &last)
		at := stamp(localInstant(r.day.(string), localMin(last)+20))
		sd.exec(`INSERT INTO stops(route_id,order_id,attempt,seq,status,day,depot_id,customer_id,driver_id,area_id,planned_arrival_at,planned_departure_at,eta_at,arrived_at,completed_at,failure_reason,created_at,updated_at)
			VALUES(?,?,?,?,'failed',?,?,?,?,?,?,?,?,?,?,?,?,?)`, r.id, o.id, 3-k, seq+1, r.day, sd.depots[0].id, o.cust.id, r.driver, sd.depots[0].areas[a.area].id,
			at, at, at, at, at, failureReasons[k%len(failureReasons)], sd.created, sd.created)
		sd.exec("UPDATE routes SET stops_total=stops_total+1,stops_done=stops_done+1 WHERE id=?", r.id)
	}
	sd.exec("UPDATE orders SET route_id=?,due_on=? WHERE id=?", routes[0].id, routes[0].day, o.id)
}

// fixtureStates stages the parts of the fixtures table that depend on staged routes.
func (sd *seeder) fixtureStates() {
	today, tomorrow := sd.today, addDays(sd.today, 1)
	tag := func(d string) string { return d[2:4] + d[5:7] + d[8:10] }
	// OSL today -01: the next stop has a code and cash on delivery, the one after is plain.
	r1 := sd.routeIDByCode("OSL-" + tag(today) + "-01")
	var next, after int64
	_ = sd.tx.QueryRow("SELECT order_id FROM stops WHERE route_id=? AND seq=4", r1).Scan(&next)
	_ = sd.tx.QueryRow("SELECT order_id FROM stops WHERE route_id=? AND seq=5", r1).Scan(&after)
	sd.exec("UPDATE orders SET service='delivery',pod_required=1,cod_minor=125000,delivery_code='4821',cooled=0 WHERE id=?", next)
	sd.exec("UPDATE orders SET service='delivery',pod_required=0,cod_minor=0,delivery_code=NULL WHERE id=?", after)
	// OSL today -02: a failed stop (NF-100003, critical) and a remaining stop that will be late.
	r2 := sd.routeIDByCode("OSL-" + tag(today) + "-02")
	_ = sd.tx.QueryRow("SELECT order_id FROM stops WHERE route_id=? AND seq=4", r2).Scan(&sd.fx.failedNo)
	sd.exec("UPDATE orders SET priority='critical',service='delivery' WHERE id=?", sd.fx.failedNo)
	sd.swapNumber(sd.fx.failedNo, "NF-100003")
	var wto int
	_ = sd.tx.QueryRow("SELECT s.id,o.window_to_min FROM stops s JOIN orders o ON o.id=s.order_id WHERE s.route_id=? AND s.seq=6", r2).Scan(&sd.fx.lateStop, &wto)
	sd.exec("UPDATE stops SET eta_at=? WHERE id=?", stamp(localInstant(today, wto+25)), sd.fx.lateStop)
	sd.exec("UPDATE routes SET late_stops=1 WHERE id=?", r2)
	// OSL tomorrow -03: two stops whose windows close at 09:00, placed last.
	r3 := sd.routeIDByCode("OSL-" + tag(tomorrow) + "-03")
	rows, err := sd.tx.Query("SELECT s.id,s.order_id,s.planned_arrival_at FROM stops s WHERE s.route_id=? ORDER BY seq DESC LIMIT 2", r3)
	if err != nil {
		panic(err)
	}
	type lt struct {
		stop, order int64
		arr         string
	}
	var last []lt
	for rows.Next() {
		var l lt
		_ = rows.Scan(&l.stop, &l.order, &l.arr)
		last = append(last, l)
	}
	rows.Close()
	for _, l := range last {
		sd.exec("UPDATE orders SET window_from_min=420,window_to_min=540 WHERE id=?", l.order)
		sd.exec("UPDATE stops SET late_min=? WHERE id=?", maxInt(1, localMin(l.arr)-540), l.stop)
	}
	sd.exec("UPDATE routes SET late_stops=? WHERE id=?", len(last), r3)
	// OSL tomorrow -04: 9 h 40 min of driving and a planned break.
	r4 := sd.routeIDByCode("OSL-" + tag(tomorrow) + "-04")
	sd.fx.badRoute = "OSL-" + tag(tomorrow) + "-04"
	var service, wait, depart int
	_ = sd.tx.QueryRow("SELECT planned_service_min,planned_wait_min FROM routes WHERE id=?", r4).Scan(&service, &wait)
	_ = sd.tx.QueryRow("SELECT departs_at FROM routes WHERE id=?", r4).Scan(&sd.fx.badRoute)
	depart = 360
	sd.fx.badRoute = "OSL-" + tag(tomorrow) + "-04"
	sd.exec("UPDATE routes SET planned_drive_min=580,planned_break_min=45,hard_violations=1,planned_end_at=? WHERE id=?",
		stamp(localInstant(tomorrow, depart+580+45+service+wait)), r4)
	// Older failed orders were never retried: they went back to the sender.
	sd.exec("UPDATE orders SET status='returned' WHERE status='failed' AND due_on<? AND number<>'NF-100006'", addDays(today, -3))
	sd.exec("UPDATE orders SET status='on_hold' WHERE id IN (SELECT id FROM orders WHERE status='new' AND due_on>=? ORDER BY id DESC LIMIT 3)", addDays(today, 2))
	if sd.count1("SELECT COUNT(*) FROM orders WHERE status='returned'") < 2 {
		sd.exec("UPDATE orders SET status='returned' WHERE id IN (SELECT id FROM orders WHERE status='cancelled' ORDER BY id LIMIT 2)")
	}
}

func (sd *seeder) count1(query string, args ...any) int { return int(sd.q1(query, args...)) }

// edgeCases: customer C-00004 has 12 addresses and 220 orders.
func (sd *seeder) edgeCases() {
	defer func() {
		sd.exec("UPDATE orders SET price_minor=0 WHERE number='NF-100001'")
		sd.exec("UPDATE orders SET reference='=SUM(A1:A9)' WHERE number='NF-100002'")
	}()
	c := sd.customers[3]
	d := sd.depots[c.depot]
	for n := len(c.addrs) + len(c.recips); n < 12; n++ {
		c.addrs = append(c.addrs, sd.newAddress(c, "site", n%len(d.areas), fmt.Sprintf("Site %d", n+1)))
	}
	byArea := map[int64]*sAddr{}
	for _, a := range sd.addrs {
		if a.cust == c {
			byArea[d.areas[a.area].id] = a
		}
	}
	have := sd.count1("SELECT COUNT(*) FROM orders WHERE customer_id=?", c.id)
	rows, err := sd.tx.Query(`SELECT o.id,a.area_id FROM orders o JOIN addresses a ON a.id=o.address_id
		WHERE o.depot_id=? AND o.customer_id>4 AND o.due_on<? AND o.number NOT LIKE 'NF-10000%' AND o.status IN ('delivered','returned','cancelled') ORDER BY o.id`, d.id, addDays(sd.today, -2))
	if err != nil {
		panic(err)
	}
	type mv struct{ order, area int64 }
	var moves []mv
	for rows.Next() {
		var m mv
		_ = rows.Scan(&m.order, &m.area)
		if byArea[m.area] != nil && have+len(moves) < 220 {
			moves = append(moves, m)
		}
	}
	rows.Close()
	for _, m := range moves {
		a := byArea[m.area]
		sd.exec("UPDATE orders SET customer_id=?,customer_name=?,address_id=?,city=?,postal_code=? WHERE id=?", c.id, c.name, a.id, a.city, a.postal, m.order)
		sd.exec("UPDATE stops SET customer_id=? WHERE order_id=?", c.id, m.order)
	}
	// Too few orders of the depot to move: the rest are new delivered orders on completed routes.
	short := 220 - have - len(moves)
	if short > 0 {
		type rt struct {
			id     int64
			day    string
			driver any
		}
		var routes []rt
		rr, err := sd.tx.Query("SELECT id,planned_on,driver_id FROM routes WHERE depot_id=? AND status='completed' AND planned_on<? ORDER BY id", d.id, addDays(sd.today, -2))
		if err != nil {
			panic(err)
		}
		for rr.Next() {
			var r rt
			_ = rr.Scan(&r.id, &r.day, &r.driver)
			routes = append(routes, r)
		}
		rr.Close()
		for i := 0; i < short && len(routes) > 0; i++ {
			r := routes[i%len(routes)]
			a := c.addrs[i%len(c.addrs)]
			o := sd.genOrder(a, r.day)
			var seq int
			var last string
			_ = sd.tx.QueryRow("SELECT COALESCE(MAX(seq),0),COALESCE(MAX(planned_departure_at),'') FROM stops WHERE route_id=?", r.id).Scan(&seq, &last)
			at := stamp(localInstant(r.day, localMin(last)+15))
			o.status, o.routeID, o.deliveredAt = "delivered", r.id, at
			sd.save(o)
			sd.exec(`INSERT INTO stops(route_id,order_id,attempt,seq,status,day,depot_id,customer_id,driver_id,area_id,planned_arrival_at,planned_departure_at,eta_at,arrived_at,completed_at,on_time,parcels_done,recipient,created_at,updated_at)
				VALUES(?,?,1,?,'delivered',?,?,?,?,?,?,?,?,?,?,1,?,?,?,?)`, r.id, o.id, seq+1, r.day, d.id, c.id, r.driver, d.areas[a.area].id, at, at, at, at, at, o.parcels, o.recipient, sd.created, sd.created)
			sd.exec("UPDATE routes SET stops_total=stops_total+1,stops_done=stops_done+1 WHERE id=?", r.id)
		}
	}
}
