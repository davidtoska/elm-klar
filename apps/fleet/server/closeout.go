package main

import (
	"database/sql"
	"encoding/json"
	"fmt"
	"strings"
	"time"
)

// Route start and close-out (D1, plan section 5.6). Before a route goes out its driver checks the
// vehicle: eight items, the odometer and any defect. A defect becomes a repair work order; one that
// is not safe to drive also takes the vehicle out of service, opens a vehicleBreakdown exception
// and stops the route from leaving. Back at the depot the close-out takes the odometer, the cash
// handed in and the failed parcels brought back; only then can the route be completed.

const closeoutSQL = `
CREATE TABLE vehicle_checks(
  id INTEGER PRIMARY KEY, route_id INTEGER NOT NULL REFERENCES routes(id), vehicle_id INTEGER NOT NULL REFERENCES vehicles(id),
  driver_id INTEGER REFERENCES drivers(id), at TEXT NOT NULL, odometer_km INTEGER NOT NULL, items TEXT NOT NULL DEFAULT '[]',
  defects TEXT NOT NULL DEFAULT '', severity TEXT NOT NULL DEFAULT '' CHECK(severity IN ('','minor','unsafe')),
  work_order_id INTEGER REFERENCES work_orders(id));
CREATE INDEX vehicle_checks_route ON vehicle_checks(route_id, vehicle_id, id);
CREATE INDEX vehicle_checks_vehicle ON vehicle_checks(vehicle_id, id);
CREATE TABLE route_closeouts(
  id INTEGER PRIMARY KEY, route_id INTEGER NOT NULL UNIQUE REFERENCES routes(id), at TEXT NOT NULL, odometer_km INTEGER NOT NULL,
  cod_expected_minor INTEGER NOT NULL DEFAULT 0, cod_handed_minor INTEGER NOT NULL DEFAULT 0, currency TEXT NOT NULL DEFAULT 'NOK',
  returned_parcels INTEGER NOT NULL DEFAULT 0, missing_parcels INTEGER NOT NULL DEFAULT 0, note TEXT NOT NULL DEFAULT '', closed_by TEXT NOT NULL DEFAULT '');
`

// checkItems are the eight things the driver looks at, in the order of a walk round the vehicle.
var checkItems = []string{"lights", "tyres", "brakes", "mirrors", "fluids", "body", "loadSecuring", "safetyKit"}

// A route is a day's work: an odometer further on than this is a typing error.
const (
	maxRouteKm    = 1500
	maxOffRouteKm = 5000 // between the last known reading and the check
)

type vehicleCheck struct {
	At              int64    `json:"at"`
	Plate           string   `json:"plate"`
	OdometerKm      int      `json:"odometerKm"`
	Items           []string `json:"items"`
	Defects         string   `json:"defects"`
	Severity        string   `json:"severity"`
	WorkOrderID     *int64   `json:"workOrderId"`
	WorkOrderNumber string   `json:"workOrderNumber"`
}

type closeoutView struct {
	At              int64  `json:"at"`
	OdometerKm      int    `json:"odometerKm"`
	CodExpected     int    `json:"codExpectedMinor"`
	CodHanded       int    `json:"codHandedMinor"`
	ReturnedParcels int    `json:"returnedParcels"`
	MissingParcels  int    `json:"missingParcels"`
	Note            string `json:"note"`
	ClosedBy        string `json:"closedBy"`
}

// returnLine is a stop with parcels the vehicle should bring back.
type returnLine struct {
	OrderID     int64  `json:"orderId"`
	OrderNumber string `json:"orderNumber"`
	Seq         int    `json:"seq"`
	Customer    string `json:"customer"`
	Parcels     int    `json:"parcels"`
	Reason      string `json:"reason"`
}

// closeoutAnswer is GET /api/routes/{id}/closeout: what was checked, what the close-out expects
// and, when it is made, what it said.
type closeoutAnswer struct {
	RouteID     int64         `json:"routeId"`
	Code        string        `json:"code"`
	Status      string        `json:"status"`
	Version     int           `json:"version"`
	Plate       string        `json:"plate"`
	OpenStops   int           `json:"openStops"`
	StartKm     int           `json:"startKm"`
	PlannedKm   int           `json:"plannedKm"`
	CodExpected int           `json:"codExpectedMinor"`
	Returns     []returnLine  `json:"returns"`
	Check       *vehicleCheck `json:"check"`
	Closeout    *closeoutView `json:"closeout"`
}

// lastCheck is the newest check of a route's present vehicle; ok is false when there is none.
func lastCheck(db querier, routeID int64) (v vehicleCheck, day string, ok bool, err error) {
	var at, items string
	var wo sql.NullInt64
	err = db.QueryRow(`SELECT c.at,v.plate,c.odometer_km,c.items,c.defects,c.severity,c.work_order_id,COALESCE(w.number,'')
		FROM vehicle_checks c JOIN routes r ON r.id=c.route_id AND r.vehicle_id=c.vehicle_id JOIN vehicles v ON v.id=c.vehicle_id
		LEFT JOIN work_orders w ON w.id=c.work_order_id WHERE c.route_id=? ORDER BY c.id DESC LIMIT 1`, routeID).
		Scan(&at, &v.Plate, &v.OdometerKm, &items, &v.Defects, &v.Severity, &wo, &v.WorkOrderNumber)
	if err == sql.ErrNoRows {
		return v, "", false, nil
	}
	if err != nil {
		return v, "", false, err
	}
	v.At, v.Items = millis(at), []string{}
	_ = json.Unmarshal([]byte(items), &v.Items)
	if wo.Valid {
		v.WorkOrderID = &wo.Int64
	}
	return v, storedDay(at), true, nil
}

// storedDay is the local date of a stored instant.
func storedDay(stored string) string {
	t, err := time.Parse(time.RFC3339Nano, stored)
	if err != nil {
		return ""
	}
	return t.In(osloZone()).Format("2006-01-02")
}

// checkState says where a route stands: "missing", "ok" or "unsafe". Only a check of today counts
// before the route leaves; one that has left keeps the check it left with.
func (c *Ctx) checkState(routeID int64, status string) (string, error) {
	v, day, ok, err := lastCheck(c.db, routeID)
	switch {
	case err != nil:
		return "", err
	case !ok || ((status == "published" || status == "loading") && day != c.s.today()):
		return "missing", nil
	case v.Severity == "unsafe":
		return "unsafe", nil
	}
	return "ok", nil
}

// requireCheck refuses to send a route out without today's check of its vehicle.
func (c *Ctx) requireCheck(r routeRow) error {
	state, err := c.checkState(r.ID, r.Status)
	if err != nil {
		return err
	}
	switch state {
	case "missing":
		return apiError(409, "checkMissing", "Route "+r.Code+" cannot leave: the vehicle has not been checked today.",
			"Rute "+r.Code+" kan ikke dra: kjøretøyet er ikke kontrollert i dag.")
	case "unsafe":
		return apiError(409, "checkMissing", "Route "+r.Code+" cannot leave: the vehicle was reported not safe to drive. Give the route another vehicle.",
			"Rute "+r.Code+" kan ikke dra: kjøretøyet er meldt som ikke trygt å kjøre. Gi ruten et annet kjøretøy.")
	}
	return nil
}

// checkedRoute is the route a check is about: the one in the address, which the driver of the route
// or a dispatcher of its depot may check (a driver without a phone), or the driver's own of today.
func (c *Ctx) checkedRoute() (routeRow, error) {
	if c.r.PathValue("id") != "" {
		id, err := c.pathID("id")
		if err != nil {
			return routeRow{}, err
		}
		r, err := c.loadRoute(id)
		if err != nil {
			return r, err
		}
		if c.u.Role == "driver" && (c.u.DriverID == nil || r.DriverID == nil || *r.DriverID != *c.u.DriverID) {
			return r, notFound()
		}
		return r, c.requireDepot(r.DepotID)
	}
	if c.u.DriverID == nil {
		return routeRow{}, notFound()
	}
	id, err := c.myRouteID(c.s.today())
	if err != nil {
		return routeRow{}, err
	}
	return c.loadRoute(id)
}

func (c *Ctx) checkAnswer(r routeRow) (any, error) {
	if r.VehicleID == nil {
		return nil, wrongState("Route "+r.Code+" has no vehicle.", "Rute "+r.Code+" har ikke noe kjøretøy.")
	}
	var plate, status string
	var km int
	if err := c.db.QueryRow("SELECT plate,status,odometer_km FROM vehicles WHERE id=?", *r.VehicleID).Scan(&plate, &status, &km); err != nil {
		return nil, err
	}
	state, err := c.checkState(r.ID, r.Status)
	if err != nil {
		return nil, err
	}
	out := map[string]any{"routeId": r.ID, "code": r.Code, "status": r.Status, "version": r.Version, "plate": plate, "vehicleStatus": status,
		"odometerKm": km, "items": checkItems, "state": state, "check": nil}
	if v, _, ok, err := lastCheck(c.db, r.ID); err != nil {
		return nil, err
	} else if ok {
		out["check"] = v
	}
	return out, nil
}

// checkGet is GET /api/my/route/check and GET /api/routes/{id}/check.
func (s *Server) checkGet(c *Ctx) (any, error) {
	r, err := c.checkedRoute()
	if err != nil {
		return nil, err
	}
	return c.checkAnswer(r)
}

type checkIn struct {
	OdometerKm *int     `json:"odometerKm"`
	Items      []string `json:"items"`
	Defects    string   `json:"defects"`
	Severity   string   `json:"severity"`
}

// validate holds the rules of the check form; km is the last known reading of the vehicle.
func (in *checkIn) validate(km int) error {
	var p problems
	in.Defects = strings.TrimSpace(in.Defects)
	switch {
	case in.OdometerKm == nil:
		p.add("odometerKm", "Enter the odometer.", "Skriv inn kilometerstanden.")
	case *in.OdometerKm < km:
		p.add("odometerKm", fmt.Sprintf("The odometer cannot be below %d km, the last known reading.", km), fmt.Sprintf("Kilometerstanden kan ikke være under %d km, som er siste kjente stand.", km))
	case *in.OdometerKm > km+maxOffRouteKm:
		p.add("odometerKm", fmt.Sprintf("That is more than %d km above the last known reading, %d km. Check the number.", maxOffRouteKm, km), fmt.Sprintf("Det er mer enn %d km over siste kjente stand, %d km. Kontroller tallet.", maxOffRouteKm, km))
	}
	seen := map[string]bool{}
	for _, item := range in.Items {
		if !contains(checkItems, item) {
			p.add("items", "Unknown item "+item+".", "Ukjent punkt "+item+".")
		}
		seen[item] = true
	}
	tooLong(&p, "defects", in.Defects, 500)
	switch {
	case in.Severity != "" && in.Severity != "minor" && in.Severity != "unsafe":
		p.add("severity", "Choose whether the vehicle is safe to drive.", "Velg om kjøretøyet er trygt å kjøre.")
	case in.Severity != "" && in.Defects == "":
		p.add("defects", "Describe the defect.", "Beskriv feilen.")
	case in.Severity == "" && in.Defects != "":
		p.add("severity", "Choose whether the vehicle is safe to drive.", "Velg om kjøretøyet er trygt å kjøre.")
	case in.Severity == "" && len(seen) < len(checkItems):
		p.add("items", "Tick all the items, or describe the defect.", "Kryss av alle punktene, eller beskriv feilen.")
	}
	if len(p) > 0 {
		return validation(p...)
	}
	in.Items = in.Items[:0]
	for _, item := range checkItems {
		if seen[item] {
			in.Items = append(in.Items, item)
		}
	}
	return nil
}

// checkPost is POST on the same two addresses: the check of the vehicle before the route leaves.
func (s *Server) checkPost(c *Ctx) (any, error) {
	var in checkIn
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	r, err := c.checkedRoute()
	if err != nil {
		return nil, err
	}
	if r.Status != "published" && r.Status != "loading" {
		return nil, wrongState("Route "+r.Code+" is "+r.Status+": the vehicle is checked before the route leaves.",
			"Rute "+r.Code+" er "+r.Status+": kjøretøyet kontrolleres før ruten drar.")
	}
	if r.VehicleID == nil {
		return nil, wrongState("Route "+r.Code+" has no vehicle.", "Rute "+r.Code+" har ikke noe kjøretøy.")
	}
	var plate, status string
	var km int
	if err := c.db.QueryRow("SELECT plate,status,odometer_km FROM vehicles WHERE id=?", *r.VehicleID).Scan(&plate, &status, &km); err != nil {
		return nil, err
	}
	if status != "in_service" {
		return nil, wrongState(plate+" is in the workshop. Dispatch must give the route another vehicle.", plate+" er på verksted. Sentralen må gi ruten et annet kjøretøy.")
	}
	if err := in.validate(km); err != nil {
		return nil, err
	}
	var workOrder any
	if in.Severity != "" {
		id, err := c.repairOrder(*r.VehicleID, r.Code, in)
		if err != nil {
			return nil, err
		}
		workOrder = id
	}
	items, _ := json.Marshal(in.Items)
	if _, err := c.db.Exec("INSERT INTO vehicle_checks(route_id,vehicle_id,driver_id,at,odometer_km,items,defects,severity,work_order_id) VALUES(?,?,?,?,?,?,?,?,?)",
		r.ID, *r.VehicleID, nullableID(r.DriverID), stamp(c.now()), *in.OdometerKm, string(items), in.Defects, in.Severity, workOrder); err != nil {
		return nil, err
	}
	if in.Severity == "unsafe" {
		if err := c.breakdown(r, in.Defects); err != nil {
			return nil, err
		}
		if _, err := c.db.Exec("UPDATE vehicles SET status='workshop',version=version+1,updated_at=? WHERE id=?", stamp(c.now()), *r.VehicleID); err != nil {
			return nil, err
		}
	}
	summary := "Checked the vehicle of route " + r.Code
	if in.Severity != "" {
		summary += " (" + in.Severity + " defect)"
	}
	c.audit("route.check", "route", r.ID, summary, map[string]any{"odometerKm": *in.OdometerKm, "severity": in.Severity, "defects": in.Defects})
	c.Status = 201
	return c.checkAnswer(r)
}

func nullableID(id *int64) any {
	if id == nil {
		return nil
	}
	return *id
}

// breakdown opens (or finds) the vehicleBreakdown exception of a route and keeps the note on it.
func (c *Ctx) breakdown(r routeRow, note string) error {
	id, _, err := openException(c.db, "vehicleBreakdown", excRefs{RouteID: r.ID, VehicleID: *r.VehicleID}, c.now())
	if err != nil {
		return err
	}
	_, err = c.db.Exec("UPDATE exceptions SET note=CASE WHEN note='' THEN ? ELSE note||char(10)||? END,version=version+1 WHERE id=?", note, note, id)
	return err
}

// repairOrder writes the open repair work order of a defect: due today when the vehicle is not
// safe, within a week otherwise.
func (c *Ctx) repairOrder(vehicle int64, route string, in checkIn) (int64, error) {
	number, err := nextWorkOrder(c.db)
	if err != nil {
		return 0, err
	}
	due := c.s.today()
	if in.Severity == "minor" {
		due = addDays(due, 7)
	}
	title := []rune(strings.Join(strings.Fields(in.Defects), " "))
	if len(title) > 100 {
		title = append(title[:99], '…')
	}
	now := stamp(c.now())
	res, err := c.db.Exec(`INSERT INTO work_orders(number,vehicle_id,kind,title,status,due_on,note,created_at,updated_at) VALUES(?,?,'repair',?,'open',?,?,?,?)`,
		number, vehicle, string(title), due, in.Defects+"\n"+c.u.Name+", "+route, now, now)
	if err != nil {
		return 0, err
	}
	id, _ := res.LastInsertId()
	c.audit("workOrder.create", "workOrder", id, "Created work order "+number+" from the vehicle check of route "+route, nil)
	return id, nil
}

func nextWorkOrder(db querier) (string, error) {
	var n int
	err := db.QueryRow("SELECT COALESCE(MAX(CAST(SUBSTR(number,4) AS INTEGER)),2100)+1 FROM work_orders").Scan(&n)
	return fmt.Sprintf("WO-%05d", n), err
}

// closeoutOf is the state of a route's close-out. A driver sees only the own route.
func (c *Ctx) closeoutOf(id int64) (closeoutAnswer, routeRow, error) {
	var a closeoutAnswer
	r, err := c.loadRoute(id)
	if err != nil {
		return a, r, err
	}
	if c.u.Role == "driver" && (c.u.DriverID == nil || r.DriverID == nil || *r.DriverID != *c.u.DriverID) {
		return a, r, notFound()
	}
	a = closeoutAnswer{RouteID: r.ID, Code: r.Code, Status: r.Status, Version: r.Version, Returns: []returnLine{}}
	var vehicleKm int
	if err := c.db.QueryRow(`SELECT COALESCE(v.plate,''),COALESCE(v.odometer_km,0),(r.planned_km_x10+5)/10,
		(SELECT COUNT(*) FROM stops WHERE route_id=r.id AND status IN ('pending','arrived')),
		(SELECT COALESCE(SUM(cod_collected_minor),0) FROM stops WHERE route_id=r.id)
		FROM routes r LEFT JOIN vehicles v ON v.id=r.vehicle_id WHERE r.id=?`, id).Scan(&a.Plate, &vehicleKm, &a.PlannedKm, &a.OpenStops, &a.CodExpected); err != nil {
		return a, r, err
	}
	a.StartKm = vehicleKm
	if v, _, ok, err := lastCheck(c.db, id); err != nil {
		return a, r, err
	} else if ok {
		a.Check, a.StartKm = &v, v.OdometerKm
	}
	rows, err := c.db.Query(`SELECT o.id,o.number,s.seq,o.customer_name,`+restParcels+`-s.parcels_done,s.failure_reason FROM stops s JOIN orders o ON o.id=s.order_id
		WHERE s.route_id=? AND s.status IN ('failed','partial') AND o.service='delivery' AND `+restParcels+`>s.parcels_done ORDER BY s.seq`, id)
	if err != nil {
		return a, r, err
	}
	defer rows.Close()
	for rows.Next() {
		var l returnLine
		if err := rows.Scan(&l.OrderID, &l.OrderNumber, &l.Seq, &l.Customer, &l.Parcels, &l.Reason); err != nil {
			return a, r, err
		}
		a.Returns = append(a.Returns, l)
	}
	if err := rows.Err(); err != nil {
		return a, r, err
	}
	rows.Close()
	var v closeoutView
	var at string
	err = c.db.QueryRow("SELECT at,odometer_km,cod_expected_minor,cod_handed_minor,returned_parcels,missing_parcels,note,closed_by FROM route_closeouts WHERE route_id=?", id).
		Scan(&at, &v.OdometerKm, &v.CodExpected, &v.CodHanded, &v.ReturnedParcels, &v.MissingParcels, &v.Note, &v.ClosedBy)
	if err == nil {
		v.At = millis(at)
		a.Closeout = &v
	} else if err != sql.ErrNoRows {
		return a, r, err
	}
	return a, r, nil
}

// closeoutGet is GET /api/routes/{id}/closeout.
func (s *Server) closeoutGet(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	a, _, err := c.closeoutOf(id)
	return a, err
}

// closeoutPost is POST /api/routes/{id}/closeout: the driver of the route, or a dispatcher of its
// depot. A cash difference opens an exception; a difference or a missing parcel needs a note.
func (s *Server) closeoutPost(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	var in struct {
		OdometerKm *int    `json:"odometerKm"`
		CodHanded  *int    `json:"codHandedMinor"`
		Returned   []int64 `json:"returnedOrderIds"`
		Note       string  `json:"note"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	a, r, err := c.closeoutOf(id)
	if err != nil {
		return nil, err
	}
	if err := c.requireDepot(r.DepotID); err != nil {
		return nil, err
	}
	switch {
	case a.Closeout != nil:
		return nil, wrongState("Route "+r.Code+" is already closed out.", "Rute "+r.Code+" er allerede gjort opp.")
	case r.Status != "out":
		return nil, wrongState("Route "+r.Code+" is "+r.Status+" and cannot be closed out.", "Rute "+r.Code+" er "+r.Status+" og kan ikke gjøres opp.")
	case a.OpenStops > 0:
		return nil, stopsOpen(r.Code, a.OpenStops)
	}
	var p problems
	in.Note = strings.TrimSpace(in.Note)
	switch {
	case in.OdometerKm == nil:
		p.add("odometerKm", "Enter the odometer.", "Skriv inn kilometerstanden.")
	case *in.OdometerKm < a.StartKm:
		p.add("odometerKm", fmt.Sprintf("The odometer cannot be below %d km, where the route started.", a.StartKm), fmt.Sprintf("Kilometerstanden kan ikke være under %d km, der ruten startet.", a.StartKm))
	case *in.OdometerKm > a.StartKm+maxRouteKm:
		p.add("odometerKm", fmt.Sprintf("That is more than %d km on one route. Check the number.", maxRouteKm), fmt.Sprintf("Det er mer enn %d km på én rute. Kontroller tallet.", maxRouteKm))
	}
	handed := 0
	switch {
	case in.CodHanded != nil:
		handed = *in.CodHanded
		if handed < 0 {
			p.add("codHandedMinor", "The amount cannot be below zero.", "Beløpet kan ikke være under null.")
		}
	case a.CodExpected > 0:
		p.add("codHandedMinor", "Enter the cash you hand in.", "Skriv inn kontantene du leverer.")
	}
	returned, missing := 0, 0
	back := map[int64]bool{}
	for _, order := range in.Returned {
		back[order] = true
	}
	for _, l := range a.Returns {
		if back[l.OrderID] {
			returned += l.Parcels
		} else {
			missing += l.Parcels
		}
		delete(back, l.OrderID)
	}
	if len(back) > 0 {
		p.add("returnedOrderIds", "Only parcels that were not delivered on this route can be returned.", "Bare kolli som ikke ble levert på denne ruten, kan leveres tilbake.")
	}
	tooLong(&p, "note", in.Note, 500)
	if in.Note == "" && (missing > 0 || (handed != a.CodExpected && len(p) == 0)) {
		p.add("note", "Write why the cash differs or where the missing parcels are.", "Skriv hvorfor kontantene avviker, eller hvor kolliene som mangler er.")
	}
	if len(p) > 0 {
		return nil, validation(p...)
	}
	now := stamp(c.now())
	if err := writeCloseout(c.db, r.ID, now, *in.OdometerKm, *in.OdometerKm-a.StartKm, a.CodExpected, handed, returned, missing, in.Note, c.u.Name); err != nil {
		return nil, err
	}
	if handed != a.CodExpected {
		ex, _, err := openException(c.db, "cashDifference", excRefs{RouteID: r.ID, DriverID: idOr0(r.DriverID)}, c.now())
		if err != nil {
			return nil, err
		}
		note := fmt.Sprintf("%s: %d.%02d / %d.%02d NOK. %s", r.Code, handed/100, handed%100, a.CodExpected/100, a.CodExpected%100, in.Note)
		if _, err := c.db.Exec("UPDATE exceptions SET note=? WHERE id=?", note, ex); err != nil {
			return nil, err
		}
	}
	c.audit("route.closeout", "route", r.ID, "Closed out route "+r.Code, map[string]any{"odometerKm": *in.OdometerKm, "codExpectedMinor": a.CodExpected,
		"codHandedMinor": handed, "returnedParcels": returned, "missingParcels": missing})
	c.Status = 201
	a, _, err = c.closeoutOf(id)
	return a, err
}

func idOr0(id *int64) int64 {
	if id == nil {
		return 0
	}
	return *id
}

func stopsOpen(code string, open int) error {
	return apiError(409, "stopsOpen", fmt.Sprintf("Route %s still has %d stops that are not recorded.", code, open),
		fmt.Sprintf("Rute %s har fortsatt %d stopp som ikke er registrert.", code, open))
}

// writeCloseout stores the close-out, the driven kilometres of the route and the vehicle's odometer.
func writeCloseout(db querier, route int64, at string, odometer, driven, expected, handed, returned, missing int, note, by string) error {
	if _, err := db.Exec(`INSERT INTO route_closeouts(route_id,at,odometer_km,cod_expected_minor,cod_handed_minor,returned_parcels,missing_parcels,note,closed_by) VALUES(?,?,?,?,?,?,?,?,?)`,
		route, at, odometer, expected, handed, returned, missing, note, by); err != nil {
		return err
	}
	if _, err := db.Exec("UPDATE routes SET actual_km_x10=?,version=version+1,updated_at=? WHERE id=?", driven*10, at, route); err != nil {
		return err
	}
	_, err := db.Exec("UPDATE vehicles SET odometer_km=MAX(odometer_km,?),version=version+1,updated_at=? WHERE id=(SELECT vehicle_id FROM routes WHERE id=?)", odometer, at, route)
	return err
}

// requireCloseout refuses to complete a route that is not closed out.
func (c *Ctx) requireCloseout(r routeRow) error {
	var n int
	if err := c.db.QueryRow("SELECT COUNT(*) FROM route_closeouts WHERE route_id=?", r.ID).Scan(&n); err != nil {
		return err
	}
	if n == 0 {
		return apiError(409, "closeoutMissing", "Route "+r.Code+" is not closed out: the odometer, the cash and the returned parcels are missing.",
			"Rute "+r.Code+" er ikke gjort opp: kilometerstand, kontanter og returnerte kolli mangler.")
	}
	return nil
}
