package main

import (
	"fmt"
	"testing"
)

// planVan and planTruck are vehicles for the pure tests of computeSchedule.
func planVan() *PlanVehicle {
	return &PlanVehicle{ID: 1, Plate: "VA 1", Kind: "van", MinLicence: "B", CapG: 1100000, CapL: 9000, Status: "in_service"}
}

func planTruck() *PlanVehicle {
	return &PlanVehicle{ID: 2, Plate: "TR 1", Kind: "truck", MinLicence: "C", CapG: 9000000, CapL: 45000, Regulated: true, TailLift: true, Status: "in_service"}
}

func planDriver() *PlanDriver {
	return &PlanDriver{ID: 1, Name: "Test", Licence: "CE", ExpiresOn: "2030-01-01", ColdChain: true, Active: true}
}

func planStop(n string, x, y, weight, from, to int) PlanStop {
	return PlanStop{Number: n, Service: "delivery", Status: "pending", At: point{x, y}, WeightG: weight, VolumeL: 10, WindowFrom: from, WindowTo: to}
}

func planInput(v *PlanVehicle, stops ...PlanStop) PlanInput {
	return PlanInput{Day: "2026-12-14", Rules: defaultRules(), DepartMin: 420, ShiftStart: -1, ShiftEnd: -1, DepotCloses: 1320,
		Vehicle: v, Driver: planDriver(), Stops: stops}
}

func codes(p Plan) map[string]int {
	out := map[string]int{}
	for _, v := range p.Violations {
		out[v.Code]++
	}
	return out
}

func TestScheduleWaitsForWindow(t *testing.T) {
	// 1 000 m straight is 1 300 m of road at 22 km/h: 4 minutes.
	p := computeSchedule(planInput(planVan(), planStop("A", 1000, 0, 10000, 600, 700)))
	s := p.Stops[0]
	if s.LegM != 1300 || s.LegMin != 4 || s.Arrive != 424 || s.Wait != 176 || s.Start != 600 || s.Depart != 607 {
		t.Fatalf("stop %+v", s)
	}
	if p.WaitMin != 176 || codes(p)["longWait"] != 1 || p.Hard != 0 {
		t.Fatalf("plan wait %d violations %v", p.WaitMin, p.Violations)
	}
	if p.Return != 611 || p.DriveMin != 8 || p.KmM != 2600 {
		t.Fatalf("return %d drive %d km %d", p.Return, p.DriveMin, p.KmM)
	}
	// without departs_at: the shift start plus loading, else 07:00
	in := planInput(planVan(), planStop("A", 1000, 0, 10000, 0, 1440))
	in.DepartMin = -1
	if p := computeSchedule(in); p.Depart != 420 {
		t.Fatalf("default departure %d", p.Depart)
	}
	in.ShiftStart, in.ShiftEnd = 360, 900
	if p := computeSchedule(in); p.Depart != 390 {
		t.Fatalf("departure from the shift %d", p.Depart)
	}
}

// longStops are two stops 156 driving minutes apart from the depot and from each other.
func longStops() []PlanStop {
	return []PlanStop{planStop("A", 0, 120000, 10000, 0, 1440), planStop("B", 120000, 120000, 10000, 0, 1440)}
}

func TestScheduleInsertsBreakForRegulated(t *testing.T) {
	p := computeSchedule(planInput(planTruck(), longStops()...))
	a, b := p.Stops[0], p.Stops[1]
	if a.LegMin != 156 || a.BreakBefore != 0 || b.BreakBefore != 45 {
		t.Fatalf("legs %d, breaks %d %d", a.LegMin, a.BreakBefore, b.BreakBefore)
	}
	if b.Arrive != a.Depart+45+156 {
		t.Fatalf("second arrival %d after departure %d", b.Arrive, a.Depart)
	}
	// 156 since the break plus the return leg of 221 is above 270: a second break.
	if p.ReturnBreak != 45 || p.BreakMin != 90 {
		t.Fatalf("return break %d, breaks %d", p.ReturnBreak, p.BreakMin)
	}
}

func TestScheduleNoBreakForVan(t *testing.T) {
	p := computeSchedule(planInput(planVan(), longStops()...))
	if p.BreakMin != 0 || p.Stops[1].BreakBefore != 0 {
		t.Fatalf("a van took %d minutes of break", p.BreakMin)
	}
	if codes(p)["dailyDriving"] != 0 || codes(p)["weeklyDriving"] != 0 {
		t.Fatalf("driving rules on a van: %v", p.Violations)
	}
}

func TestScheduleLateMinutes(t *testing.T) {
	in := planInput(planVan(), planStop("A", 1000, 0, 10000, 300, 400))
	p := computeSchedule(in)
	if p.Stops[0].LateMin != 24 || p.LateStops != 1 {
		t.Fatalf("late %d", p.Stops[0].LateMin)
	}
	var late Violation
	for _, v := range p.Violations {
		if v.Code == "late" {
			late = v
		}
	}
	if late.Hard || late.Seq != 1 || late.Minutes != 24 || late.Order != "A" {
		t.Fatalf("late violation %+v", late)
	}
	in.Rules.OnTimeTolerance = 5
	if p := computeSchedule(in); p.Stops[0].LateMin != 19 {
		t.Fatalf("late with tolerance %d", p.Stops[0].LateMin)
	}
	// slack when on time
	if p := computeSchedule(planInput(planVan(), planStop("A", 1000, 0, 10000, 300, 500))); p.Stops[0].SlackMin != 76 || p.LateStops != 0 {
		t.Fatalf("slack %d", p.Stops[0].SlackMin)
	}
	// service: base 6 + 1 per started 50 kg, at most 30
	if serviceMinutes(PlanStop{WeightG: 50001}, defaultRules()) != 8 || serviceMinutes(PlanStop{WeightG: 5000000}, defaultRules()) != 30 ||
		serviceMinutes(PlanStop{WeightG: 5000000, ServiceMin: 10}, defaultRules()) != 10 {
		t.Fatal("service minutes")
	}
}

func TestLoadProfileWithPickup(t *testing.T) {
	pick := planStop("P", 2000, 0, 200000, 0, 1440)
	pick.Service = "pickup"
	v := planVan()
	v.CapG = 200000
	p := computeSchedule(planInput(v, planStop("A", 1000, 0, 100000, 0, 1440), pick, planStop("B", 3000, 0, 50000, 0, 1440)))
	got := []int{p.StartG, p.Stops[0].LoadG, p.Stops[1].LoadG, p.Stops[2].LoadG}
	if got[0] != 150000 || got[1] != 50000 || got[2] != 250000 || got[3] != 200000 || p.PeakG != 250000 {
		t.Fatalf("load %v peak %d", got, p.PeakG)
	}
	if codes(p)["capacityWeight"] != 1 {
		t.Fatalf("violations %v", p.Violations)
	}
}

func TestViolationCapacity(t *testing.T) {
	v := planVan()
	v.CapG, v.CapL = 50000, 5
	p := computeSchedule(planInput(v, planStop("A", 1000, 0, 60000, 0, 1440)))
	if c := codes(p); c["capacityWeight"] != 1 || c["capacityVolume"] != 1 || p.Hard != 2 {
		t.Fatalf("violations %v", p.Violations)
	}
}

func TestViolationLicenceAndExpiry(t *testing.T) {
	in := planInput(planTruck(), planStop("A", 1000, 0, 10000, 0, 1440))
	in.Driver.Licence = "C1"
	if codes(computeSchedule(in))["licence"] != 1 {
		t.Fatal("C1 on a C truck")
	}
	in.Driver.Licence = "CE"
	if codes(computeSchedule(in))["licence"] != 0 {
		t.Fatal("CE on a C truck")
	}
	in.Driver.ExpiresOn = "2026-12-13"
	if codes(computeSchedule(in))["licence"] != 1 {
		t.Fatal("expired the day before")
	}
	in.Driver.ExpiresOn = "2026-12-14"
	if codes(computeSchedule(in))["licence"] != 0 {
		t.Fatal("valid on the day it expires")
	}
}

func TestViolationColdChain(t *testing.T) {
	s := planStop("A", 1000, 0, 10000, 0, 1440)
	s.Cooled = true
	in := planInput(planVan(), planStop("X", 500, 0, 1000, 0, 1440), s)
	p := computeSchedule(in)
	if len(p.Violations) == 0 || p.Violations[0].Code != "coldChain" || p.Violations[0].Seq != 2 || p.Violations[0].Order != "A" {
		t.Fatalf("violations %v", p.Violations)
	}
	in.Vehicle.Cooled = true
	if codes(computeSchedule(in))["coldChain"] != 0 {
		t.Fatal("cooled vehicle and cold-chain driver")
	}
	in.Driver.ColdChain = false
	if codes(computeSchedule(in))["coldChain"] != 1 {
		t.Fatal("driver without cold chain")
	}
}

func TestViolationTailLift(t *testing.T) {
	s := planStop("A", 1000, 0, 600000, 0, 1440)
	s.TailLift = true
	if codes(computeSchedule(planInput(planVan(), s)))["tailLift"] != 1 {
		t.Fatal("van without a tail lift")
	}
	if codes(computeSchedule(planInput(planTruck(), s)))["tailLift"] != 0 {
		t.Fatal("truck with a tail lift")
	}
}

func TestViolationRange(t *testing.T) {
	v := planVan()
	v.RangeKm = 200 // 85 % is 170 km
	// 65 km out and back is 2 x 84.5 km = 169 km of road: inside
	if codes(computeSchedule(planInput(v, planStop("A", 65000, 0, 1000, 0, 1440))))["range"] != 0 {
		t.Fatal("169 km on a 200 km van")
	}
	p := computeSchedule(planInput(v, planStop("A", 66000, 0, 1000, 0, 1440)))
	if codes(p)["range"] != 1 {
		t.Fatalf("%d m on a 200 km van", p.KmM)
	}
}

func TestViolationDailyDriving(t *testing.T) {
	// 270 + 270 minutes is exactly the limit: allowed; one more minute is not.
	in := planInput(planTruck(), planStop("A", 0, 207692, 1000, 0, 1440))
	p := computeSchedule(in)
	if p.DriveMin != 540 || codes(p)["dailyDriving"] != 0 || p.BreakMin != 45 {
		t.Fatalf("drive %d, break %d, violations %v", p.DriveMin, p.BreakMin, p.Violations)
	}
	in.Stops[0].At.Y = 208500
	if p := computeSchedule(in); p.DriveMin <= 540 || codes(p)["dailyDriving"] != 1 {
		t.Fatalf("drive %d, violations %v", p.DriveMin, p.Violations)
	}
}

func TestViolationWeeklyDriving(t *testing.T) {
	in := planInput(planTruck(), planStop("A", 0, 60000, 1000, 0, 1440)) // 78 + 78 minutes
	in.Driver.WeekDriveMin = 3360 - 156
	if p := computeSchedule(in); codes(p)["weeklyDriving"] != 0 {
		t.Fatalf("at the weekly limit: %v", p.Violations)
	}
	in.Driver.WeekDriveMin++
	if codes(computeSchedule(in))["weeklyDriving"] != 1 {
		t.Fatal("over the weekly limit")
	}
	in.Driver.WeekDriveMin, in.Driver.FortnightMin = 0, 5400-155
	if codes(computeSchedule(in))["weeklyDriving"] != 1 {
		t.Fatal("over the fortnight limit")
	}
}

func TestViolationShiftAndDepot(t *testing.T) {
	in := planInput(planVan(), planStop("A", 1000, 0, 1000, 0, 1440))
	in.ShiftStart, in.ShiftEnd = 400, 420 // back at 435: 15 minutes over is still inside
	if codes(computeSchedule(in))["shiftLength"] != 0 {
		t.Fatal("15 minutes past the shift")
	}
	in.ShiftEnd = 419
	if codes(computeSchedule(in))["shiftLength"] != 1 {
		t.Fatal("16 minutes past the shift")
	}
	in.ShiftStart, in.ShiftEnd, in.DepotCloses = -1, -1, 425
	if p := computeSchedule(in); codes(p)["depotClosed"] != 1 || p.Hard != 0 {
		t.Fatalf("depot closed: %v", p.Violations)
	}
}

func TestViolationVehicleInWorkshop(t *testing.T) {
	in := planInput(planVan(), planStop("A", 1000, 0, 1000, 0, 1440))
	for _, change := range []func(){
		func() { in.Vehicle.Status = "workshop" },
		func() { in.Vehicle.Status = "retired" },
		func() { in.Vehicle.Status, in.Vehicle.InWorkshop = "in_service", true },
	} {
		change()
		if codes(computeSchedule(in))["vehicleUnavailable"] != 1 {
			t.Fatalf("vehicle %+v", *in.Vehicle)
		}
	}
	// through the database: a scheduled work order over the day of a seeded route
	app := newServer(t)
	db := app.store.db
	var id, vehicle int64
	var day string
	if err := db.QueryRow("SELECT id,vehicle_id,planned_on FROM routes WHERE status='published' AND vehicle_id IS NOT NULL ORDER BY id LIMIT 1").Scan(&id, &vehicle, &day); err != nil {
		t.Fatal(err)
	}
	if _, err := db.Exec(`INSERT INTO work_orders(number,vehicle_id,kind,title,status,due_on,from_on,to_on) VALUES('WO-99999',?,'repair','Brakes','scheduled',?,?,?)`,
		vehicle, day, day, day); err != nil {
		t.Fatal(err)
	}
	in2, err := loadPlanInput(db, id)
	if err != nil {
		t.Fatal(err)
	}
	if codes(computeSchedule(in2))["vehicleUnavailable"] != 1 {
		t.Fatal("work order over the day is not vehicleUnavailable")
	}
	// absent driver
	if _, err := db.Exec("INSERT INTO driver_absences(driver_id,from_on,to_on,kind) SELECT driver_id,planned_on,planned_on,'sick' FROM routes WHERE id=?", id); err != nil {
		t.Fatal(err)
	}
	in2, _ = loadPlanInput(db, id)
	if codes(computeSchedule(in2))["driverUnavailable"] != 1 {
		t.Fatal("absent driver is not driverUnavailable")
	}
}

func TestViolationDoubleBooked(t *testing.T) {
	app := newServer(t)
	db := app.store.db
	var a, b int64
	var driver int64
	if err := db.QueryRow(`SELECT x.id,y.id,x.driver_id FROM routes x JOIN routes y ON y.planned_on=x.planned_on AND y.depot_id=x.depot_id AND y.id>x.id
		WHERE x.status='published' AND y.status='published' AND x.driver_id IS NOT NULL ORDER BY x.id LIMIT 1`).Scan(&a, &b, &driver); err != nil {
		t.Fatal(err)
	}
	in, err := loadPlanInput(db, b)
	if err != nil {
		t.Fatal(err)
	}
	if codes(computeSchedule(in))["doubleBooked"] != 0 {
		t.Fatal("seeded route is double-booked")
	}
	if _, err := db.Exec("UPDATE routes SET driver_id=? WHERE id=?", driver, b); err != nil {
		t.Fatal(err)
	}
	in, _ = loadPlanInput(db, b)
	p := computeSchedule(in)
	var code string
	_ = db.QueryRow("SELECT code FROM routes WHERE id=?", a).Scan(&code)
	found := false
	for _, v := range p.Violations {
		found = found || (v.Code == "doubleBooked" && v.Other == code && v.Hard)
	}
	if !found {
		t.Fatalf("no doubleBooked naming %s: %v", code, p.Violations)
	}
}

// TestRouteDetailHasPlan: the route detail answers the computed plan, which agrees with the
// stored totals of a seeded recent route, and the schematic points.
func TestRouteDetailHasPlan(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	var id int64
	var drive, km, peak int
	if err := app.store.db.QueryRow("SELECT id,planned_drive_min,planned_km_x10,peak_g FROM routes WHERE code=?", "OSL-"+tag(addDays(anchor.Format("2006-01-02"), 1))+"-01").
		Scan(&id, &drive, &km, &peak); err != nil {
		t.Fatal(err)
	}
	r := c.get(fmt.Sprintf("/api/routes/%d", id))
	if r.status != 200 {
		t.Fatalf("status %d", r.status)
	}
	plan := r.body["plan"].(map[string]any)
	if int(plan["driveMin"].(float64)) != drive || int(plan["kmX10"].(float64)) != km || int(plan["peakG"].(float64)) != peak {
		t.Fatalf("plan %v %v %v, stored %d %d %d", plan["driveMin"], plan["kmX10"], plan["peakG"], drive, km, peak)
	}
	stops := plan["stops"].([]any)
	points := plan["points"].([]any)
	if len(stops) != 7 || len(points) != 8 || plan["extentKm"].(float64) < 5 {
		t.Fatalf("%d stops, %d points, extent %v", len(stops), len(points), plan["extentKm"])
	}
}
