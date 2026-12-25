package main

import (
	"fmt"
	"math"
	"sort"
	"time"
)

// F6: recent days get their times from computeSchedule. Until then every route's times are
// the arithmetic of schedule below, which follows the same rules (leg, service time, waiting
// for the window) without breaks, so what is stored is close to what F6 will compute.

// The late and failure reasons are the codes of stops.go, the ones the run sheet records.

type sStop struct {
	o                  *sOrder
	attempt            int
	legM, legMin       int
	arr, dep, wait     int // local minutes
	status             string
	arrived, completed int // actual local minutes, 0 when not recorded
	onTime             *bool
	lateMin            int
	lateReason, fail   string
}

// easter returns the date of Easter Sunday of a year (the anonymous Gregorian algorithm).
func easter(year int) time.Time {
	a, b, c := year%19, year/100, year%100
	d, e := b/4, b%4
	f := (b + 8) / 25
	g := (b - f + 1) / 3
	h := (19*a + b - d - g + 15) % 30
	i, k := c/4, c%4
	l := (32 + 2*e + 2*i - h - k) % 7
	m := (a + 11*h + 22*l) / 451
	month, day := (h+l-7*m+114)/31, (h+l-7*m+114)%31+1
	return time.Date(year, time.Month(month), day, 0, 0, 0, 0, time.UTC)
}

// dayFactor is growth x weekday x season (plan section 3). The days around today do not
// follow the weekday: today - 2 to today + 3 are working days at factor 1.0.
func (sd *seeder) dayFactor(offset int, day string) float64 {
	if offset >= -2 && offset <= 3 {
		return 1.0
	}
	t, _ := time.Parse("2006-01-02", day)
	growth := sd.spec.growthFrom + (1-sd.spec.growthFrom)*float64(sd.spec.backDays+offset)/float64(sd.spec.backDays)
	if growth > 1 {
		growth = 1
	}
	wd := map[time.Weekday]float64{time.Monday: 1.10, time.Tuesday: 1, time.Wednesday: 1, time.Thursday: 1, time.Friday: 1.15, time.Saturday: 0.35, time.Sunday: 0}[t.Weekday()]
	season := 1.0
	switch md := int(t.Month())*100 + t.Day(); {
	case md >= 1120 && md <= 1223:
		season = 1.3
	case t.Month() == time.July:
		season = 0.7
	}
	if es := easter(t.Year()); !t.Before(es.AddDate(0, 0, -6)) && !t.After(es.AddDate(0, 0, 1)) {
		season = 0.6
	}
	return growth * wd * season
}

func floor30(m int) int { return m / 30 * 30 }

// schedule gives the times of a route's stops in the order given: the arithmetic of plan
// section 3 without breaks. It returns the minute the driver is back at the depot.
func (sd *seeder) schedule(stops []*sStop, depart int) (back int) {
	at, here := depart, point{}
	for _, s := range stops {
		a := s.o.addr
		s.legM, s.legMin = leg(here, point{a.x, a.y}, sd.rules)
		s.arr = at + s.legMin
		if sd.rng.chance(15) {
			s.o.wfrom = floor30(s.arr) + 60
		} else {
			s.o.wfrom = floor30(s.arr - sd.rng.IntN(45))
		}
		if s.o.wfrom < 300 {
			s.o.wfrom = 300
		}
		s.o.wto = s.o.wfrom + 60*sd.rng.between(2, 4)
		if s.o.wto > 1320 { // the depots close at 22:00 (seedDepots), and no window may end later
			s.o.wfrom, s.o.wto = minInt(s.o.wfrom, 1260), 1320
		}
		start := s.arr
		if s.o.wfrom > start {
			s.wait = s.o.wfrom - start
			start = s.o.wfrom
		}
		s.dep = start + sd.rules.ServiceBase + s.o.weight/50000*sd.rules.ServicePer50kg
		at, here = s.dep, point{a.x, a.y}
	}
	_, ret := leg(here, point{}, sd.rules)
	return at + ret
}

// nearest orders stops by nearest neighbour from the depot.
func nearest(stops []*sStop) {
	here := point{}
	for i := range stops {
		best, bestD := i, math.MaxFloat64
		for j := i; j < len(stops); j++ {
			a := stops[j].o.addr
			d := float64((a.x-here.X)*(a.x-here.X) + (a.y-here.Y)*(a.y-here.Y))
			if d < bestD {
				best, bestD = j, d
			}
		}
		stops[i], stops[best] = stops[best], stops[i]
		here = point{stops[i].o.addr.x, stops[i].o.addr.y}
	}
}

func (sd *seeder) seedHistory() {
	sd.routeNo = map[string]int{}
	sd.queue = map[int][]*sOrder{}
	sd.insStop = sd.prepare(`INSERT INTO stops(route_id,order_id,attempt,seq,status,day,depot_id,customer_id,driver_id,area_id,leg_m,leg_drive_min,
		planned_arrival_at,planned_departure_at,eta_at,arrived_at,completed_at,on_time,late_min,late_reason,failure_reason,parcels_done,recipient,
		cod_collected_minor,note,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,'',?,?)`)
	for offset := -sd.spec.backDays; offset <= 1; offset++ {
		day := addDays(sd.today, offset)
		f := sd.dayFactor(offset, day)
		for di := range sd.depots {
			n := int(math.Round(float64(sd.spec.routesBase[di]) * f))
			sd.seedDay(offset, day, di, n)
		}
	}
}

// pools of vehicles and drivers of one depot day.
func (sd *seeder) seedDay(offset int, day string, di, n int) {
	d := sd.depots[di]
	var vs []*sVehicle
	for _, v := range sd.vehicles {
		if v.depot == di {
			vs = append(vs, v)
		}
	}
	var ds []*sDriver
	for _, x := range sd.drivers {
		if x.depot == di {
			ds = append(ds, x)
		}
	}
	if n > len(vs)-1 {
		n = len(vs) - 1
	}
	sd.rng.Shuffle(len(vs), func(i, j int) { vs[i], vs[j] = vs[j], vs[i] })
	sd.rng.Shuffle(len(ds), func(i, j int) { ds[i], ds[j] = ds[j], ds[i] })
	usedV, usedD := map[int64]bool{}, map[int64]bool{}
	take := func(match func(*sVehicle) bool, driver *sDriver) (*sVehicle, *sDriver) {
		for _, v := range vs {
			if usedV[v.id] || !match(v) || (offset == 1 && v.fixed) {
				continue
			}
			if driver != nil {
				return v, driver
			}
			for _, x := range ds {
				if !usedD[x.id] && x.rank >= v.rank && (!v.cooled || x.cold) && x.id > 2 {
					return v, x
				}
			}
		}
		return nil, nil
	}
	byKind := func(kind string) func(*sVehicle) bool { return func(v *sVehicle) bool { return v.kind == kind } }
	anyV := func(*sVehicle) bool { return true }
	type plan struct {
		v        *sVehicle
		x        *sDriver
		regional bool
	}
	var plans []plan
	add := func(match func(*sVehicle) bool, driver *sDriver, regional bool) {
		if len(plans) >= n {
			return
		}
		v, x := take(match, driver)
		if v == nil {
			return
		}
		usedV[v.id], usedD[x.id] = true, true
		plans = append(plans, plan{v, x, regional})
	}
	if di == 0 { // the two demo drivers work on every seeded day
		add(byKind("reefer_van"), sd.drivers[0], false)
		add(func(v *sVehicle) bool { return v.kind == "van" }, sd.drivers[1], false)
	}
	if reg := d.regional(); reg != nil && (sd.spec.regionalEvery == 1 || offset%sd.spec.regionalEvery == 0) && n > len(plans) {
		add(func(v *sVehicle) bool { return v.regul || v.kind == "van" }, nil, true)
	}
	for len(plans) < n {
		before := len(plans)
		add(anyV, nil, false)
		if len(plans) == before {
			break
		}
	}
	// the number of routes is final: write them
	for r, p := range plans {
		status := "completed"
		switch {
		case offset == 0:
			status = "out"
			if r == len(plans)-1 && len(plans) > 1 {
				status = "published"
			}
		case offset == 1:
			status = "published"
			if r%2 == 1 {
				status = "draft"
			}
		}
		sd.seedRoute(offset, day, di, r, p.v, p.x, p.regional, status)
	}
	sd.seedExtraShifts(offset, day, di, ds, usedD)
}

// seedExtraShifts gives some drivers without a route a shift of their own (standby or regular).
func (sd *seeder) seedExtraShifts(offset int, day string, di int, ds []*sDriver, used map[int64]bool) {
	if offset < -sd.spec.shiftBackDays || offset > sd.spec.aheadDays {
		return
	}
	t, _ := time.Parse("2006-01-02", day)
	if t.Weekday() == time.Saturday || t.Weekday() == time.Sunday {
		return
	}
	for _, x := range ds {
		if used[x.id] || !sd.rng.chance(25) {
			continue
		}
		kind := "regular"
		if sd.rng.chance(35) {
			kind = "standby"
		}
		sd.exec(`INSERT INTO shifts(driver_id,depot_id,vehicle_id,starts_at,ends_at,kind,status,break_min,created_at,updated_at) VALUES(?,?,NULL,?,?,?,?,30,?,?)`,
			x.id, sd.depots[di].id, stamp(localInstant(day, 360)), stamp(localInstant(day, 840)), kind, sd.shiftStatus(offset), sd.created, sd.created)
	}
}

func (sd *seeder) shiftStatus(offset int) string {
	switch {
	case offset < 0:
		return "worked"
	case offset <= 2:
		return "confirmed"
	}
	return "planned"
}

// seedRoute draws the stops of one route, schedules them, decides the outcomes and writes
// the shift, the route, its orders and its stops.
func (sd *seeder) seedRoute(offset int, day string, di, r int, v *sVehicle, x *sDriver, regional bool, status string) {
	d := sd.depots[di]
	lo, hi := sd.spec.townStops[0], sd.spec.townStops[1]
	if regional {
		lo, hi = sd.spec.regStops[0], sd.spec.regStops[1]
	}
	want := sd.rng.between(lo, hi)
	if sd.stopsWant > 0 {
		want = sd.stopsWant
	}
	var stops []*sStop
	load, loadL := 0, 0
	fits := func(o *sOrder) bool {
		return load+o.weight <= v.capG && loadL+o.volume <= v.capL && (!o.cooled || v.cooled) && (!o.tail || v.tailLift)
	}
	if !regional && offset <= -2 { // failed attempts of earlier days come back first
		kept := sd.queue[di][:0]
		for _, o := range sd.queue[di] {
			if len(stops) < 2 && o.failedOn < day && fits(o) {
				o.attempts++
				stops = append(stops, &sStop{o: o, attempt: o.attempts})
				load, loadL = load+o.weight, loadL+o.volume
			} else {
				kept = append(kept, o)
			}
		}
		sd.queue[di] = kept
	}
	areas := []int{}
	if regional {
		areas = append(areas, areaIndex(d, d.regional()))
	} else {
		urban := d.urbanAreas()
		a1, a2 := urban[sd.rng.IntN(len(urban))], urban[sd.rng.IntN(len(urban))]
		areas = append(areas, areaIndex(d, a1), areaIndex(d, a2))
	}
	maxTries := want * 8
	if sd.stopsWant > 0 {
		maxTries = want * 80
	}
	for tries := 0; len(stops) < want && tries < maxTries; tries++ {
		dk := sd.deck[[2]int{di, areas[sd.rng.IntN(len(areas))]}]
		if dk == nil {
			dk = sd.depotDeck[di]
		}
		a := dk.draw(sd.rng)
		if a == nil {
			break
		}
		o := sd.genOrder(a, day)
		if !fits(o) {
			continue
		}
		stops = append(stops, &sStop{o: o, attempt: 1})
		load, loadL = load+o.weight, loadL+o.volume
	}
	if len(stops) == 0 {
		return
	}
	if !sd.keepOrder {
		nearest(stops)
	}
	depart := 390 + 15*(r%4)
	if offset == 0 {
		depart = 540 + 15*(r%4) // today is staged as at 10:30: later stops are still ahead
	}
	if sd.departAt > 0 {
		depart = sd.departAt
	}
	back := sd.schedule(stops, depart)
	nowMin := 630 // the demo clock starts at 10:30
	done := 0
	for _, s := range stops {
		recorded := offset < 0 || (offset == 0 && status == "out" && s.dep <= nowMin)
		if recorded {
			sd.outcome(offset, day, s)
			done++
		} else {
			s.status = "pending"
		}
	}
	// totals
	var km, drive, service, wait, late int
	cur, peak, peakL := 0, 0, 0
	for _, s := range stops {
		if s.o.service == "delivery" {
			cur += s.o.weight
			peakL += s.o.volume
		}
	}
	peak = cur
	for _, s := range stops {
		km += s.legM
		drive += s.legMin
		service += s.dep - s.arr - s.wait
		wait += s.wait
		if s.lateMin > 0 {
			late++
		}
		if s.o.service == "delivery" {
			cur -= s.o.weight
		} else {
			cur += s.o.weight
			if cur > peak {
				peak = cur
			}
		}
	}
	lastA := stops[len(stops)-1].o.addr
	retM, retMin := leg(point{lastA.x, lastA.y}, point{}, sd.rules)
	km += retM
	drive += retMin
	sd.routeNo[day+d.code]++
	code := fmt.Sprintf("%s-%s-%02d", d.code, day[2:4]+day[5:7]+day[8:10], sd.routeNo[day+d.code])
	departsAt, endAt := stamp(localInstant(day, depart)), stamp(localInstant(day, back))
	var shift any
	if offset >= -sd.spec.shiftBackDays && offset <= sd.spec.aheadDays {
		brk := 0
		if v.regul {
			brk = 45
		}
		shift = sd.exec(`INSERT INTO shifts(driver_id,depot_id,vehicle_id,starts_at,ends_at,kind,status,break_min,created_at,updated_at) VALUES(?,?,?,?,?,'regular',?,?,?,?)`,
			x.id, d.id, v.id, stamp(localInstant(day, depart-30)), stamp(localInstant(day, back+30)), sd.shiftStatus(offset), brk, sd.created, sd.created)
	}
	var published, started, completed, actualKm any
	if status != "draft" {
		published = sd.publishedAt(day)
	}
	if status == "out" || status == "completed" {
		started = departsAt
	}
	if status == "completed" {
		last := 0
		for _, s := range stops {
			if s.completed > last {
				last = s.completed
			}
		}
		completed = stamp(localInstant(day, maxInt(last, back)))
		actualKm = km/100 + sd.rng.between(-km/3000, km/3000+1)
	}
	routeID := sd.exec(`INSERT INTO routes(code,depot_id,planned_on,driver_id,vehicle_id,shift_id,status,departs_at,planned_end_at,planned_km_x10,planned_drive_min,
		planned_service_min,planned_wait_min,planned_break_min,peak_g,peak_l,hard_violations,late_stops,stops_total,stops_done,published_at,started_at,completed_at,
		actual_km_x10,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,0,?,?,0,?,?,?,?,?,?,?,?,?)`,
		code, d.id, day, x.id, v.id, shift, status, departsAt, endAt, km/100, drive, service, wait, peak, minInt(peakL, v.capL), late, len(stops), done,
		published, started, completed, actualKm, sd.created, sd.created)
	orderStatus := "planned"
	if status == "out" {
		orderStatus = "out"
	}
	for i, s := range stops {
		o := s.o
		o.routeID = routeID
		o.status = orderStatus
		o.due = day
		switch s.status {
		case "delivered":
			o.status, o.deliveredAt = "delivered", stamp(localInstant(day, s.completed))
		case "failed":
			o.status, o.failedOn = "failed", day
			if o.attempts >= sd.rules.MaxAttempts && sd.rng.chance(30) {
				o.status = "returned"
			}
		}
		if s.attempt == 1 {
			sd.save(o)
		} else {
			sd.exec(`UPDATE orders SET attempts=?,status=?,route_id=?,due_on=?,window_from_min=?,window_to_min=?,delivered_at=? WHERE id=?`,
				o.attempts, o.status, routeID, day, o.wfrom, o.wto, nullIfEmpty(o.deliveredAt), o.id)
		}
		if s.status == "failed" && o.status == "failed" && offset <= -2 && o.attempts < sd.rules.MaxAttempts && o.addr.area >= 0 &&
			d.areas[o.addr.area].kind == "urban" && sd.rng.chance(85) {
			sd.queue[di] = append(sd.queue[di], o)
		}
		sd.saveStop(routeID, d.id, x.id, day, i+1, s)
	}
}

func nullIfEmpty(s string) any {
	if s == "" {
		return nil
	}
	return s
}

func maxInt(a, b int) int {
	if a > b {
		return a
	}
	return b
}

func minInt(a, b int) int {
	if a < b {
		return a
	}
	return b
}

// outcome decides how a recorded stop went: delivered on time, late, or failed.
func (sd *seeder) outcome(offset int, day string, s *sStop) {
	o := s.o
	t, _ := time.Parse("2006-01-02", day)
	failP := 3.5
	if o.cust.segment == "webshop" || sd.depots[o.addr.depot].areas[o.addr.area].residential {
		failP = 6
	}
	if t.Weekday() == time.Friday {
		failP = math.Max(failP, 5)
	}
	lateP := 6.0
	if (t.Month() == time.December && t.Day() <= 23 && t.Day() >= 5) || (o.addr.depot == 4 && (t.Month() >= 11 || t.Month() <= 3)) {
		lateP = 11
	}
	switch {
	case sd.rng.chance(failP):
		s.status = "failed"
		s.fail = sd.rng.pick(failureReasons)
		s.arrived = minInt(s.arr+sd.rng.IntN(10), o.wto)
		s.completed = s.arrived + 3
	case sd.rng.chance(lateP):
		s.status = "delivered"
		s.arrived = o.wto + sd.rng.between(5, 50)
		s.lateMin = s.arrived - o.wto - sd.rules.OnTimeTolerance
		s.completed = s.arrived + (s.dep - s.arr - s.wait)
		f := false
		s.onTime = &f
		if s.lateMin >= sd.rules.LateReasonMin {
			s.lateReason = sd.rng.pick(lateReasons)
		}
	default:
		s.status = "delivered"
		s.arrived = s.arr + sd.rng.between(-4, 8)
		if s.arrived < o.wfrom {
			s.arrived = o.wfrom
		}
		if s.arrived > o.wto {
			s.arrived = o.wto
		}
		s.completed = s.arrived + (s.dep - s.arr - s.wait)
		tr := true
		s.onTime = &tr
	}
}

func (sd *seeder) saveStop(routeID, depotID, driverID int64, day string, seq int, s *sStop) {
	o := s.o
	var arrived, completed, onTime any
	eta := s.arr
	parcels, recipient, cod := 0, "", 0
	if s.arrived > 0 {
		arrived, completed = stamp(localInstant(day, s.arrived)), stamp(localInstant(day, s.completed))
		eta = s.arrived
		if s.status == "delivered" {
			parcels, recipient, cod = o.parcels, o.recipient, o.cod
		}
	}
	if s.onTime != nil {
		onTime = b2i(*s.onTime)
	}
	if _, err := sd.insStop.Exec(routeID, o.id, s.attempt, seq, s.status, day, depotID, o.cust.id, driverID, sd.depots[o.addr.depot].areas[o.addr.area].id,
		s.legM, s.legMin, stamp(localInstant(day, s.arr)), stamp(localInstant(day, s.dep)), stamp(localInstant(day, eta)), arrived, completed, onTime,
		s.lateMin, s.lateReason, s.fail, parcels, recipient, cod, sd.created, sd.created); err != nil {
		panic(err)
	}
}

var _ = sort.Ints
