package main

import (
	"database/sql"
	"time"
)

// The planning engine of plan section 5.1. computeSchedule is pure: everything it needs is in
// PlanInput, which loadPlanInput gathers from the database. Times are minutes of the route's
// local day; the answer to the client turns them into instants (planAnswer).

// licenceRank orders the driving licences: B < C1 < C < CE.
func licenceRank(l string) int {
	switch l {
	case "C1":
		return 1
	case "C":
		return 2
	case "CE":
		return 3
	}
	return 0
}

// PlanStop is one order on the route, in sequence.
type PlanStop struct {
	StopID, OrderID      int64
	Number, Customer     string
	Service              string // delivery, pickup
	Status               string // the stop's status (pending when not yet a stop)
	At                   point
	ServiceMin           int // the address's own service time, 0 = none
	WeightG, VolumeL     int
	WindowFrom, WindowTo int
	Cooled, TailLift     bool
}

// PlanVehicle is the route's vehicle as the rules see it.
type PlanVehicle struct {
	ID                          int64
	Plate, Kind, MinLicence     string
	CapG, CapL, RangeKm         int // RangeKm 0 = no range limit
	Cooled, Regulated, TailLift bool
	Status                      string // in_service, workshop, retired
	InWorkshop                  bool   // a work order that is not cancelled covers the day
}

// PlanDriver is the route's driver as the rules see it.
type PlanDriver struct {
	ID                         int64
	Name, Licence, ExpiresOn   string
	ColdChain, Active, Absent  bool
	WeekDriveMin, FortnightMin int // other regulated routes of the ISO week and of this and the previous week
}

// PlanInput is everything computeSchedule needs.
type PlanInput struct {
	Day                   string
	Rules                 rules
	DepartMin             int // -1 = not set: shift start + loading, else 07:00
	ShiftStart, ShiftEnd  int // -1 = no linked shift
	DepotCloses           int
	Vehicle               *PlanVehicle
	Driver                *PlanDriver
	Stops                 []PlanStop
	DriverOther, VehOther []string // codes of other live routes of the day with this driver / vehicle
}

// PlanStopResult is the computed schedule of one stop.
type PlanStopResult struct {
	Seq                   int
	StopID, OrderID       int64
	Number                string
	LegM, LegMin          int
	BreakBefore           int
	Arrive, Wait, Start   int
	ServiceMin, Depart    int
	LateMin, SlackMin     int
	LoadG, LoadL          int // on board after the stop
	At                    point
	WindowFrom, WindowTo  int
	Status, Service, Cust string
}

// Violation names a rule and, for stop rules, the stop.
type Violation struct {
	Code    string `json:"code"`
	Hard    bool   `json:"hard"`
	Seq     int    `json:"seq,omitempty"`
	Order   string `json:"order,omitempty"`
	Minutes int    `json:"minutes,omitempty"`
	Other   string `json:"other,omitempty"` // the other route of doubleBooked
}

// Plan is the answer of computeSchedule.
type Plan struct {
	Depart, Return            int
	KmM, DriveMin, ServiceMin int
	WaitMin, BreakMin         int
	StartG, StartL, PeakG     int
	PeakL, LateStops, Hard    int
	ReturnLegM, ReturnLegMin  int
	ReturnBreak               int
	Stops                     []PlanStopResult
	Violations                []Violation
}

func ceilDiv(a, b int) int { return (a + b - 1) / b }

// serviceMinutes is the address's service time, else base + per started 50 kg, at most 30.
func serviceMinutes(s PlanStop, r rules) int {
	if s.ServiceMin > 0 {
		return s.ServiceMin
	}
	m := r.ServiceBase + r.ServicePer50kg*ceilDiv(s.WeightG, 50000)
	if m > 30 {
		m = 30
	}
	return m
}

// computeSchedule applies the rules of plan section 5.1 to one route.
func computeSchedule(in PlanInput) Plan {
	r := in.Rules
	p := Plan{Stops: []PlanStopResult{}, Violations: []Violation{}}
	regulated := in.Vehicle != nil && in.Vehicle.Regulated
	p.Depart = in.DepartMin
	if p.Depart < 0 {
		p.Depart = 420
		if in.ShiftStart >= 0 {
			p.Depart = in.ShiftStart + r.LoadingMin
		}
	}
	// load: every delivery is on board at the start
	for _, s := range in.Stops {
		if s.Service != "pickup" {
			p.StartG += s.WeightG
			p.StartL += s.VolumeL
		}
	}
	loadG, loadL := p.StartG, p.StartL
	p.PeakG, p.PeakL = loadG, loadL
	at, here, sinceBreak := p.Depart, point{}, 0
	drive := func(to point) (m, min, brk int) {
		m, min = leg(here, to, r)
		if regulated && sinceBreak+min > r.MaxContinuousDrive {
			brk = r.BreakMin
			sinceBreak = 0
		}
		sinceBreak += min
		return m, min, brk
	}
	for i, s := range in.Stops {
		res := PlanStopResult{Seq: i + 1, StopID: s.StopID, OrderID: s.OrderID, Number: s.Number, At: s.At,
			WindowFrom: s.WindowFrom, WindowTo: s.WindowTo, Status: s.Status, Service: s.Service, Cust: s.Customer}
		res.LegM, res.LegMin, res.BreakBefore = drive(s.At)
		at += res.BreakBefore
		res.Arrive = at + res.LegMin
		res.Start = res.Arrive
		if res.Arrive < s.WindowFrom {
			res.Wait = s.WindowFrom - res.Arrive
			res.Start = s.WindowFrom
		}
		res.ServiceMin = serviceMinutes(s, r)
		res.Depart = res.Start + res.ServiceMin
		if late := res.Arrive - s.WindowTo - r.OnTimeTolerance; late > 0 {
			res.LateMin = late
			p.LateStops++
		} else {
			res.SlackMin = -late
		}
		if s.Service == "pickup" {
			loadG, loadL = loadG+s.WeightG, loadL+s.VolumeL
		} else {
			loadG, loadL = loadG-s.WeightG, loadL-s.VolumeL
		}
		if loadG > p.PeakG {
			p.PeakG = loadG
		}
		if loadL > p.PeakL {
			p.PeakL = loadL
		}
		res.LoadG, res.LoadL = loadG, loadL
		p.KmM += res.LegM
		p.DriveMin += res.LegMin
		p.BreakMin += res.BreakBefore
		p.WaitMin += res.Wait
		p.ServiceMin += res.ServiceMin
		at, here = res.Depart, s.At
		p.Stops = append(p.Stops, res)
	}
	if len(in.Stops) > 0 {
		p.ReturnLegM, p.ReturnLegMin, p.ReturnBreak = drive(point{})
		at += p.ReturnBreak + p.ReturnLegMin
		p.KmM += p.ReturnLegM
		p.DriveMin += p.ReturnLegMin
		p.BreakMin += p.ReturnBreak
	}
	p.Return = at
	p.Violations = violations(in, &p)
	for _, v := range p.Violations {
		if v.Hard {
			p.Hard++
		}
	}
	return p
}

// violations lists the broken rules in the order of the table of plan section 5.1.
func violations(in PlanInput, p *Plan) []Violation {
	r := in.Rules
	out := []Violation{}
	hard := func(code string) { out = append(out, Violation{Code: code, Hard: true}) }
	v, d := in.Vehicle, in.Driver
	if v != nil {
		if p.PeakG > v.CapG {
			hard("capacityWeight")
		}
		if p.PeakL > v.CapL {
			hard("capacityVolume")
		}
	}
	if v != nil && d != nil && (licenceRank(d.Licence) < licenceRank(v.MinLicence) || (d.ExpiresOn != "" && d.ExpiresOn < in.Day)) {
		hard("licence")
	}
	for i, s := range in.Stops {
		if s.Cooled && ((v != nil && !v.Cooled) || (d != nil && !d.ColdChain)) {
			out = append(out, Violation{Code: "coldChain", Hard: true, Seq: i + 1, Order: s.Number})
		}
	}
	for i, s := range in.Stops {
		if s.TailLift && v != nil && !v.TailLift {
			out = append(out, Violation{Code: "tailLift", Hard: true, Seq: i + 1, Order: s.Number})
		}
	}
	if v != nil && v.RangeKm > 0 && p.KmM*100 > v.RangeKm*1000*r.RangePercent {
		hard("range")
	}
	if v != nil && v.Regulated {
		if p.DriveMin > r.MaxDailyDrive {
			out = append(out, Violation{Code: "dailyDriving", Hard: true, Minutes: p.DriveMin})
		}
		if d != nil && (p.DriveMin+d.WeekDriveMin > r.MaxWeeklyDrive || p.DriveMin+d.FortnightMin > r.MaxFortnightDrive) {
			out = append(out, Violation{Code: "weeklyDriving", Hard: true, Minutes: p.DriveMin + d.WeekDriveMin})
		}
	}
	if len(in.Stops) > 0 && (p.Return-p.Depart > r.MaxShiftMin ||
		(in.ShiftStart >= 0 && (p.Depart < in.ShiftStart-15 || p.Return > in.ShiftEnd+15))) {
		out = append(out, Violation{Code: "shiftLength", Hard: true, Minutes: p.Return - p.Depart})
	}
	if v != nil && (v.Status == "workshop" || v.Status == "retired" || v.InWorkshop) {
		hard("vehicleUnavailable")
	}
	if d != nil && (!d.Active || d.Absent) {
		hard("driverUnavailable")
	}
	for _, code := range in.DriverOther {
		out = append(out, Violation{Code: "doubleBooked", Hard: true, Other: code})
	}
	for _, code := range in.VehOther {
		out = append(out, Violation{Code: "doubleBooked", Hard: true, Other: code})
	}
	for _, s := range p.Stops {
		if s.LateMin > 0 {
			out = append(out, Violation{Code: "late", Seq: s.Seq, Order: s.Number, Minutes: s.LateMin})
		}
	}
	for _, s := range p.Stops {
		if s.Wait > r.LongWaitMin {
			out = append(out, Violation{Code: "longWait", Seq: s.Seq, Order: s.Number, Minutes: s.Wait})
		}
	}
	if len(in.Stops) > 0 && in.DepotCloses > 0 && p.Return > in.DepotCloses {
		out = append(out, Violation{Code: "depotClosed", Minutes: p.Return - in.DepotCloses})
	}
	return out
}

// isoWeekStart is the Monday of the ISO week of a day.
func isoWeekStart(day string) string {
	t, err := time.Parse("2006-01-02", day)
	if err != nil {
		return day
	}
	wd := (int(t.Weekday()) + 6) % 7
	return t.AddDate(0, 0, -wd).Format("2006-01-02")
}

// routeHeader is the part of a route row loadPlanInput starts from.
type routeHeader struct {
	ID, DepotID       int64
	Code, Day, Status string
	Driver, Vehicle   sql.NullInt64
	Shift             sql.NullInt64
	DepartsAt         string
}

func loadRouteHeader(db querier, routeID int64) (routeHeader, error) {
	var h routeHeader
	err := db.QueryRow("SELECT id,depot_id,code,planned_on,status,driver_id,vehicle_id,shift_id,departs_at FROM routes WHERE id=?", routeID).
		Scan(&h.ID, &h.DepotID, &h.Code, &h.Day, &h.Status, &h.Driver, &h.Vehicle, &h.Shift, &h.DepartsAt)
	return h, err
}

// loadPlanInput gathers the input of computeSchedule for a stored route: its stops in sequence
// (skipped stops are off the route), the vehicle, the driver with the other driving minutes of
// the ISO week and of the fortnight, the linked shift and the other routes of the day.
func loadPlanInput(db querier, routeID int64) (PlanInput, error) {
	h, err := loadRouteHeader(db, routeID)
	if err != nil {
		return PlanInput{}, err
	}
	rows, err := db.Query(`SELECT s.id,s.order_id,o.number,o.customer_name,o.service,s.status,a.x_m,a.y_m,COALESCE(a.service_min,0),o.weight_g,o.volume_l,
		o.window_from_min,o.window_to_min,o.cooled,o.needs_tail_lift FROM stops s JOIN orders o ON o.id=s.order_id JOIN addresses a ON a.id=o.address_id
		WHERE s.route_id=? AND s.status<>'skipped' ORDER BY s.seq,s.id`, routeID)
	if err != nil {
		return PlanInput{}, err
	}
	var stops []PlanStop
	for rows.Next() {
		var s PlanStop
		if err := rows.Scan(&s.StopID, &s.OrderID, &s.Number, &s.Customer, &s.Service, &s.Status, &s.At.X, &s.At.Y, &s.ServiceMin, &s.WeightG, &s.VolumeL,
			&s.WindowFrom, &s.WindowTo, &s.Cooled, &s.TailLift); err != nil {
			rows.Close()
			return PlanInput{}, err
		}
		stops = append(stops, s)
	}
	rows.Close()
	return planInputFor(db, h, stops)
}

// planInputFor is loadPlanInput for a route header and a given sequence of stops (F7's preview
// passes its own).
func planInputFor(db querier, h routeHeader, stops []PlanStop) (PlanInput, error) {
	in := PlanInput{Day: h.Day, DepartMin: -1, ShiftStart: -1, ShiftEnd: -1, Stops: stops}
	var err error
	if in.Rules, err = loadRules(db); err != nil {
		return in, err
	}
	if err = db.QueryRow("SELECT closes_min FROM depots WHERE id=?", h.DepotID).Scan(&in.DepotCloses); err != nil {
		return in, err
	}
	if h.DepartsAt != "" {
		in.DepartMin = localMinOn(h.Day, h.DepartsAt)
	}
	if h.Shift.Valid {
		var from, to, status string
		if db.QueryRow("SELECT starts_at,ends_at,status FROM shifts WHERE id=?", h.Shift.Int64).Scan(&from, &to, &status) == nil && status != "cancelled" {
			in.ShiftStart, in.ShiftEnd = localMinOn(h.Day, from), localMinOn(h.Day, to)
		}
	}
	others := func(col string, id int64) ([]string, error) {
		rows, err := db.Query("SELECT code FROM routes WHERE "+col+"=? AND planned_on=? AND status<>'cancelled' AND id<>? ORDER BY code", id, h.Day, h.ID)
		if err != nil {
			return nil, err
		}
		defer rows.Close()
		var out []string
		for rows.Next() {
			var c string
			_ = rows.Scan(&c)
			out = append(out, c)
		}
		return out, rows.Err()
	}
	if h.Vehicle.Valid {
		v := &PlanVehicle{ID: h.Vehicle.Int64}
		var rng sql.NullInt64
		if err = db.QueryRow(`SELECT plate,kind,min_licence,capacity_g,capacity_l,range_km,cooled,regulated,tail_lift,status,
			EXISTS(SELECT 1 FROM work_orders w WHERE w.vehicle_id=vehicles.id AND w.status<>'cancelled' AND w.from_on<=? AND w.to_on>=?)
			FROM vehicles WHERE id=?`, h.Day, h.Day, v.ID).
			Scan(&v.Plate, &v.Kind, &v.MinLicence, &v.CapG, &v.CapL, &rng, &v.Cooled, &v.Regulated, &v.TailLift, &v.Status, &v.InWorkshop); err != nil {
			return in, err
		}
		v.RangeKm = int(rng.Int64)
		in.Vehicle = v
		if in.VehOther, err = others("vehicle_id", v.ID); err != nil {
			return in, err
		}
	}
	if h.Driver.Valid {
		d := &PlanDriver{ID: h.Driver.Int64}
		if err = db.QueryRow(`SELECT name,licence,licence_expires_on,cold_chain,active,
			EXISTS(SELECT 1 FROM driver_absences a WHERE a.driver_id=drivers.id AND a.from_on<=? AND a.to_on>=?) FROM drivers WHERE id=?`, h.Day, h.Day, d.ID).
			Scan(&d.Name, &d.Licence, &d.ExpiresOn, &d.ColdChain, &d.Active, &d.Absent); err != nil {
			return in, err
		}
		week := isoWeekStart(h.Day)
		other := func(from string) (int, error) {
			var n int
			err := db.QueryRow(`SELECT COALESCE(SUM(r.planned_drive_min),0) FROM routes r JOIN vehicles v ON v.id=r.vehicle_id
				WHERE r.driver_id=? AND r.id<>? AND r.status<>'cancelled' AND v.regulated=1 AND r.planned_on>=? AND r.planned_on<?`,
				d.ID, h.ID, from, addDays(week, 7)).Scan(&n)
			return n, err
		}
		if d.WeekDriveMin, err = other(week); err != nil {
			return in, err
		}
		if d.FortnightMin, err = other(addDays(week, -7)); err != nil {
			return in, err
		}
		in.Driver = d
		if in.DriverOther, err = others("driver_id", d.ID); err != nil {
			return in, err
		}
	}
	return in, nil
}

// localMinOn is the local minute of a stored instant counted from the start of `day` (so an
// instant after midnight counts past 1440).
func localMinOn(day, at string) int {
	t, err := time.Parse(time.RFC3339, at)
	if err != nil {
		return 0
	}
	return int(t.Sub(localInstant(day, 0)).Minutes())
}

// planAnswer is the plan as the API sends it: instants as Unix milliseconds.
type planAnswer struct {
	DepartsAt    int64            `json:"departsAt"`
	ReturnsAt    int64            `json:"returnsAt"`
	KmX10        int              `json:"kmX10"`
	DriveMin     int              `json:"driveMin"`
	ServiceMin   int              `json:"serviceMin"`
	WaitMin      int              `json:"waitMin"`
	BreakMin     int              `json:"breakMin"`
	StartG       int              `json:"startG"`
	StartL       int              `json:"startL"`
	PeakG        int              `json:"peakG"`
	PeakL        int              `json:"peakL"`
	LateStops    int              `json:"lateStops"`
	Hard         int              `json:"hardViolations"`
	ReturnLegM   int              `json:"returnLegM"`
	ReturnLegMin int              `json:"returnLegMin"`
	ReturnBreak  int              `json:"returnBreakMin"`
	Stops        []planStopAnswer `json:"stops"`
	Violations   []Violation      `json:"violations"`
	Points       []schematicPoint `json:"points"`
	ExtentKm     int              `json:"extentKm"`
}

type planStopAnswer struct {
	Seq         int    `json:"seq"`
	StopID      int64  `json:"stopId"`
	OrderID     int64  `json:"orderId"`
	Number      string `json:"orderNumber"`
	LegM        int    `json:"legM"`
	LegMin      int    `json:"legDriveMin"`
	BreakBefore int    `json:"breakBeforeMin"`
	ArriveAt    int64  `json:"arrivalAt"`
	WaitMin     int    `json:"waitMin"`
	ServiceMin  int    `json:"serviceMin"`
	DepartAt    int64  `json:"departureAt"`
	LateMin     int    `json:"lateMin"`
	SlackMin    int    `json:"slackMin"`
	LoadG       int    `json:"loadG"`
	LoadL       int    `json:"loadL"`
}

// schematicPoint is one stop (or the depot) of the schematic, in metres from the depot.
type schematicPoint struct {
	Kind  string `json:"kind"` // depot, done, remaining, late
	Seq   int    `json:"seq"`
	Label string `json:"label"`
	XM    int    `json:"xM"`
	YM    int    `json:"yM"`
}

var recordedStop = map[string]bool{"delivered": true, "partial": true, "failed": true, "arrived": true}

func (p Plan) answer(day string, extentKm int) planAnswer {
	ms := func(min int) int64 { return localInstant(day, 0).Add(time.Duration(min) * time.Minute).UnixMilli() }
	a := planAnswer{DepartsAt: ms(p.Depart), ReturnsAt: ms(p.Return), KmX10: (p.KmM + 50) / 100, DriveMin: p.DriveMin, ServiceMin: p.ServiceMin,
		WaitMin: p.WaitMin, BreakMin: p.BreakMin, StartG: p.StartG, StartL: p.StartL, PeakG: p.PeakG, PeakL: p.PeakL, LateStops: p.LateStops,
		Hard: p.Hard, ReturnLegM: p.ReturnLegM, ReturnLegMin: p.ReturnLegMin, ReturnBreak: p.ReturnBreak, Stops: []planStopAnswer{},
		Violations: p.Violations, Points: []schematicPoint{{Kind: "depot", Label: "Depot"}}, ExtentKm: extentKm}
	for _, s := range p.Stops {
		a.Stops = append(a.Stops, planStopAnswer{Seq: s.Seq, StopID: s.StopID, OrderID: s.OrderID, Number: s.Number, LegM: s.LegM, LegMin: s.LegMin,
			BreakBefore: s.BreakBefore, ArriveAt: ms(s.Arrive), WaitMin: s.Wait, ServiceMin: s.ServiceMin, DepartAt: ms(s.Depart), LateMin: s.LateMin,
			SlackMin: s.SlackMin, LoadG: s.LoadG, LoadL: s.LoadL})
		kind := "remaining"
		switch {
		case recordedStop[s.Status]:
			kind = "done"
		case s.LateMin > 0:
			kind = "late"
		}
		a.Points = append(a.Points, schematicPoint{Kind: kind, Seq: s.Seq, Label: s.Cust, XM: s.At.X, YM: s.At.Y})
	}
	return a
}

// extentKm is the largest |x| or |y| of the depot's areas the route touches (centre plus
// radius), in kilometres rounded up to 5; at least 5.
func extentKm(db querier, routeID int64) (int, error) {
	var m int
	err := db.QueryRow(`SELECT COALESCE(MAX(MAX(ABS(a.cx_m)+a.radius_m, ABS(a.cy_m)+a.radius_m)),0) FROM areas a
		WHERE a.id IN (SELECT s.area_id FROM stops s WHERE s.route_id=?)`, routeID).Scan(&m)
	if err != nil {
		return 0, err
	}
	km := ceilDiv(m, 5000) * 5
	if km < 5 {
		km = 5
	}
	return km, nil
}

// routePlan computes the plan of a stored route and its answer.
func routePlan(db querier, routeID int64) (planAnswer, error) {
	in, err := loadPlanInput(db, routeID)
	if err != nil {
		return planAnswer{}, err
	}
	ext, err := extentKm(db, routeID)
	if err != nil {
		return planAnswer{}, err
	}
	return computeSchedule(in).answer(in.Day, ext), nil
}
