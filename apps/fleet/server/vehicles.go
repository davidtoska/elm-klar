package main

import (
	"database/sql"
	"fmt"
	"strings"
)

// Vehicles (plan screens 21-22): the detail with its plans, work orders and history, create,
// update, retire and the use report. The list and the export are in fleet.go and
// export_lists.go.

type vehiclePlan struct {
	ID         int64   `json:"id"`
	Title      string  `json:"title"`
	Kind       string  `json:"kind"`
	Basis      string  `json:"basis"`
	EveryDays  *int    `json:"everyDays"`
	EveryKm    *int    `json:"everyKm"`
	LastDoneOn *string `json:"lastDoneOn"`
	LastDoneKm *int    `json:"lastDoneKm"`
	NextDueOn  *string `json:"nextDueOn"`
	NextDueKm  *int    `json:"nextDueKm"`
}

type vehicleOrder struct {
	ID     int64   `json:"id"`
	Number string  `json:"number"`
	Kind   string  `json:"kind"`
	Title  string  `json:"title"`
	Status string  `json:"status"`
	DueOn  string  `json:"dueOn"`
	FromOn *string `json:"fromOn"`
	ToOn   *string `json:"toOn"`
}

type vehicleDetail struct {
	vehicle
	KmMinor      int            `json:"kmMinor"`
	DayMinor     int            `json:"dayMinor"`
	RegisteredOn string         `json:"registeredOn"`
	Plans        []vehiclePlan  `json:"plans"`
	WorkOrders   []vehicleOrder `json:"workOrders"`
	Trail        []auditEntry   `json:"trail"`
}

type vehicleIn struct {
	Version    int    `json:"version"`
	Plate      string `json:"plate"`
	DepotID    int64  `json:"depotId"`
	Kind       string `json:"kind"`
	Model      string `json:"model"`
	CapacityG  int    `json:"capacityG"`
	CapacityL  int    `json:"capacityL"`
	MinLicence string `json:"minLicence"`
	Cooled     bool   `json:"cooled"`
	RangeKm    *int   `json:"rangeKm"`
	TailLift   bool   `json:"tailLift"`
	OdometerKm int    `json:"odometerKm"`
	KmMinor    int    `json:"kmMinor"`
	DayMinor   int    `json:"dayMinor"`
}

// regulatedKinds are the kinds over 3.5 t: the driving-time rules apply.
func regulatedKind(kind string) bool {
	return kind == "box_truck" || kind == "truck" || kind == "reefer_truck"
}

// vehicleDetail is GET /api/vehicles/{id}.
func (s *Server) vehicleDetail(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	return c.vehicleDetailOf(id)
}

func (c *Ctx) vehicleDetailOf(id int64) (*vehicleDetail, error) {
	v, err := scanVehicle(c.db.QueryRow("SELECT "+vehicleColumns+" FROM "+vehicleFrom+" WHERE v.id=?", id))
	if err == sql.ErrNoRows {
		return nil, notFound()
	}
	if err != nil {
		return nil, err
	}
	d := &vehicleDetail{vehicle: v, Plans: []vehiclePlan{}, WorkOrders: []vehicleOrder{}, Trail: []auditEntry{}}
	if err := c.db.QueryRow("SELECT km_minor,day_minor,registered_on FROM vehicles WHERE id=?", id).Scan(&d.KmMinor, &d.DayMinor, &d.RegisteredOn); err != nil {
		return nil, err
	}
	rows, err := c.db.Query(`SELECT id,title,kind,basis,every_days,every_km,last_done_on,last_done_km,next_due_on,next_due_km FROM maintenance_plans
		WHERE vehicle_id=? AND active=1 ORDER BY next_due_on,id`, id)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var p vehiclePlan
		var days, km, lastKm, nextKm sql.NullInt64
		var last, next sql.NullString
		if err := rows.Scan(&p.ID, &p.Title, &p.Kind, &p.Basis, &days, &km, &last, &lastKm, &next, &nextKm); err != nil {
			rows.Close()
			return nil, err
		}
		p.EveryDays, p.EveryKm, p.LastDoneKm, p.NextDueKm = optInt(days), optInt(km), optInt(lastKm), optInt(nextKm)
		p.LastDoneOn, p.NextDueOn = optText(last), optText(next)
		d.Plans = append(d.Plans, p)
	}
	rows.Close()
	rows, err = c.db.Query(`SELECT id,number,kind,title,status,due_on,from_on,to_on FROM work_orders WHERE vehicle_id=? ORDER BY due_on DESC,id DESC LIMIT 50`, id)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var w vehicleOrder
		var from, to sql.NullString
		if err := rows.Scan(&w.ID, &w.Number, &w.Kind, &w.Title, &w.Status, &w.DueOn, &from, &to); err != nil {
			rows.Close()
			return nil, err
		}
		w.FromOn, w.ToOn = optText(from), optText(to)
		d.WorkOrders = append(d.WorkOrders, w)
	}
	rows.Close()
	if c.u.Can("audit.read") {
		if d.Trail, err = c.trailOf("vehicle", id); err != nil {
			return nil, err
		}
	}
	return d, nil
}

func optInt(n sql.NullInt64) *int {
	if !n.Valid {
		return nil
	}
	v := int(n.Int64)
	return &v
}

func optText(s sql.NullString) *string {
	if !s.Valid {
		return nil
	}
	return &s.String
}

// checkVehicle holds every rule of the vehicle form; it writes nothing. `current` is the stored
// odometer of an edit (0 for a new vehicle): the odometer never goes down.
func (c *Ctx) checkVehicle(in vehicleIn, id int64, current int) (vehicleIn, error) {
	var p problems
	in.Plate, in.Model = strings.ToUpper(strings.TrimSpace(in.Plate)), strings.TrimSpace(in.Model)
	if in.Plate == "" {
		p.add("plate", "Enter the licence plate.", "Skriv inn registreringsnummeret.")
	}
	tooLong(&p, "plate", in.Plate, 12)
	if in.Plate != "" {
		var n int
		if err := c.db.QueryRow("SELECT COUNT(*) FROM vehicles WHERE plate=? AND id<>?", in.Plate, id).Scan(&n); err != nil {
			return in, err
		}
		if n > 0 {
			p.add("plate", "Another vehicle has this plate.", "Et annet kjøretøy har dette skiltet.")
		}
	}
	tooLong(&p, "model", in.Model, 60)
	if !contains(vehicleKinds, in.Kind) {
		p.add("kind", "Choose a kind.", "Velg type.")
	}
	var depot string
	switch err := c.db.QueryRow("SELECT name FROM depots WHERE id=?", in.DepotID).Scan(&depot); {
	case err == sql.ErrNoRows:
		p.add("depotId", "Choose a depot.", "Velg et depot.")
	case err != nil:
		return in, err
	default:
		if err := c.requireDepot(in.DepotID); err != nil {
			return in, err
		}
	}
	if in.CapacityG <= 0 || in.CapacityG > 40000000 {
		p.add("capacityG", "Enter a capacity above 0 and up to 40 000 kg.", "Skriv inn en kapasitet over 0 og opptil 40 000 kg.")
	}
	if in.CapacityL <= 0 || in.CapacityL > 200000 {
		p.add("capacityL", "Enter a volume above 0 and up to 200 000 litres.", "Skriv inn et volum over 0 og opptil 200 000 liter.")
	}
	if !contains(driverLicences, in.MinLicence) {
		p.add("minLicence", "Choose the licence class the vehicle needs.", "Velg førerkortklassen kjøretøyet krever.")
	}
	if in.Kind == "electric_van" {
		if in.RangeKm == nil || *in.RangeKm < 1 || *in.RangeKm > 1000 {
			p.add("rangeKm", "Enter the range in kilometres (1 to 1 000).", "Skriv inn rekkevidden i kilometer (1 til 1 000).")
		}
	} else {
		in.RangeKm = nil
	}
	if in.OdometerKm < 0 || in.OdometerKm > 5000000 {
		p.add("odometerKm", "Enter the odometer in kilometres.", "Skriv inn kilometerstanden.")
	} else if in.OdometerKm < current {
		p.addKm("odometerKm", "The odometer cannot go down: it is %s km.", "Kilometerstanden kan ikke gå ned: den er %s km.", current)
	}
	if in.KmMinor < 0 || in.KmMinor > 1000000 {
		p.add("kmMinor", "Enter the cost per kilometre in øre.", "Skriv inn kostnaden per kilometer i øre.")
	}
	if in.DayMinor < 0 || in.DayMinor > 10000000 {
		p.add("dayMinor", "Enter the cost per day in øre.", "Skriv inn kostnaden per dag i øre.")
	}
	if len(p) > 0 {
		return in, validation(p...)
	}
	return in, nil
}

// vehicleCreate is POST /api/vehicles.
func (s *Server) vehicleCreate(c *Ctx) (any, error) {
	var in vehicleIn
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	in, err := c.checkVehicle(in, 0, 0)
	if err != nil {
		return nil, err
	}
	now := stamp(c.now())
	r, err := c.db.Exec(`INSERT INTO vehicles(plate,depot_id,kind,model,capacity_g,capacity_l,min_licence,cooled,regulated,range_km,tail_lift,status,odometer_km,km_minor,day_minor,registered_on,created_at,updated_at)
		VALUES(?,?,?,?,?,?,?,?,?,?,?,'in_service',?,?,?,?,?,?)`, in.Plate, in.DepotID, in.Kind, in.Model, in.CapacityG, in.CapacityL, in.MinLicence, in.Cooled,
		regulatedKind(in.Kind), in.RangeKm, in.TailLift, in.OdometerKm, in.KmMinor, in.DayMinor, c.s.today(), now, now)
	if err != nil {
		return nil, err
	}
	id, _ := r.LastInsertId()
	c.audit("vehicle.create", "vehicle", id, "Created vehicle "+in.Plate, nil)
	c.Status = 201
	return c.vehicleDetailOf(id)
}

// vehicleUpdate is PUT /api/vehicles/{id}.
func (s *Server) vehicleUpdate(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	var in vehicleIn
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	cur, err := c.vehicleDetailOf(id)
	if err != nil {
		return nil, err
	}
	if in.Version < 1 {
		return nil, fieldProblem("version", "Send the version you loaded.", "Send med versjonen du lastet.")
	}
	if in.Version != cur.Version {
		return nil, conflictWith("Someone else changed vehicle "+cur.Plate+". Load the latest and try again.",
			"Noen andre har endret kjøretøy "+cur.Plate+". Last inn siste versjon og prøv igjen.", cur)
	}
	if err := c.requireDepot(cur.DepotID); err != nil {
		return nil, err
	}
	in, err = c.checkVehicle(in, id, cur.OdometerKm)
	if err != nil {
		return nil, err
	}
	if _, err := c.db.Exec(`UPDATE vehicles SET plate=?,depot_id=?,kind=?,model=?,capacity_g=?,capacity_l=?,min_licence=?,cooled=?,regulated=?,range_km=?,tail_lift=?,
		odometer_km=?,km_minor=?,day_minor=?,version=version+1,updated_at=? WHERE id=?`, in.Plate, in.DepotID, in.Kind, in.Model, in.CapacityG, in.CapacityL, in.MinLicence,
		in.Cooled, regulatedKind(in.Kind), in.RangeKm, in.TailLift, in.OdometerKm, in.KmMinor, in.DayMinor, stamp(c.now()), id); err != nil {
		return nil, err
	}
	rng := func(r *int) string {
		if r == nil {
			return ""
		}
		return fmt.Sprint(*r)
	}
	var changes []map[string]any
	for _, f := range [][3]string{{"plate", cur.Plate, in.Plate}, {"depotId", fmt.Sprint(cur.DepotID), fmt.Sprint(in.DepotID)}, {"kind", cur.Kind, in.Kind},
		{"model", cur.Model, in.Model}, {"capacityG", fmt.Sprint(cur.CapacityG), fmt.Sprint(in.CapacityG)}, {"capacityL", fmt.Sprint(cur.CapacityL), fmt.Sprint(in.CapacityL)},
		{"minLicence", cur.MinLicence, in.MinLicence}, {"cooled", yesNoEN(cur.Cooled), yesNoEN(in.Cooled)}, {"rangeKm", rng(cur.RangeKm), rng(in.RangeKm)},
		{"tailLift", yesNoEN(cur.TailLift), yesNoEN(in.TailLift)}, {"odometerKm", fmt.Sprint(cur.OdometerKm), fmt.Sprint(in.OdometerKm)},
		{"kmMinor", fmt.Sprint(cur.KmMinor), fmt.Sprint(in.KmMinor)}, {"dayMinor", fmt.Sprint(cur.DayMinor), fmt.Sprint(in.DayMinor)}} {
		if f[1] != f[2] {
			changes = append(changes, map[string]any{"field": f[0], "from": f[1], "to": f[2]})
		}
	}
	c.audit("vehicle.update", "vehicle", id, "Edited vehicle "+cur.Plate, map[string]any{"changes": changes})
	return c.vehicleDetailOf(id)
}

// vehicleRetire is POST /api/vehicles/{id}/retire: refused while a route that is not completed
// still needs the vehicle (today or later, or on the road now).
func (s *Server) vehicleRetire(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	var in struct {
		Version int `json:"version"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	cur, err := c.vehicleDetailOf(id)
	if err != nil {
		return nil, err
	}
	if err := c.requireDepot(cur.DepotID); err != nil {
		return nil, err
	}
	if in.Version != cur.Version {
		return nil, conflictWith("Someone else changed vehicle "+cur.Plate+". Load the latest and try again.",
			"Noen andre har endret kjøretøy "+cur.Plate+". Last inn siste versjon og prøv igjen.", cur)
	}
	if cur.Status == "retired" {
		return nil, apiError(409, "alreadyRetired", cur.Plate+" is already retired.", cur.Plate+" er allerede utrangert.")
	}
	var open int
	if err := c.db.QueryRow(`SELECT COUNT(*) FROM routes WHERE vehicle_id=? AND (status='out' OR (status IN ('draft','published','loading') AND planned_on>=?))`,
		id, c.s.today()).Scan(&open); err != nil {
		return nil, err
	}
	if open > 0 {
		return nil, apiError(409, "hasFutureRoutes", fmt.Sprintf("%s is on %s not completed. Choose another vehicle there first.", cur.Plate, amount(open, "route that is", "routes that are")),
			fmt.Sprintf("%s står på %s som ikke er fullført. Velg et annet kjøretøy der først.", cur.Plate, amount(open, "rute", "ruter")))
	}
	if _, err := c.db.Exec("UPDATE vehicles SET status='retired',version=version+1,updated_at=? WHERE id=?", stamp(c.now()), id); err != nil {
		return nil, err
	}
	c.audit("vehicle.retire", "vehicle", id, "Retired vehicle "+cur.Plate, nil)
	return c.vehicleDetailOf(id)
}

type useWeek struct {
	WeekStart    string `json:"weekStart"`
	Km           int    `json:"km"`
	LoadPct      int    `json:"loadPct"`
	Routes       int    `json:"routes"`
	WorkshopDays int    `json:"workshopDays"`
}

// vehicleUse is GET /api/vehicles/{id}/use?from=&to=: per ISO week the kilometres driven (the
// actual ones of a completed route, else the planned), the average load of the routes against the
// capacity and the days in the workshop. The default is the eight weeks up to today.
func (s *Server) vehicleUse(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	var capacity int
	if err := c.db.QueryRow("SELECT capacity_g FROM vehicles WHERE id=?", id).Scan(&capacity); err == sql.ErrNoRows {
		return nil, notFound()
	} else if err != nil {
		return nil, err
	}
	today := c.s.today()
	to, from := c.Param("to"), c.Param("from")
	if to == "" {
		to = today
	}
	if from == "" {
		from = addDays(mondayOf(to), -49)
	}
	switch {
	case !isDate(from):
		return nil, fieldProblem("from", "Enter the first day.", "Skriv inn første dag.")
	case !isDate(to):
		return nil, fieldProblem("to", "Enter the last day.", "Skriv inn siste dag.")
	case to < from:
		return nil, fieldProblem("to", "The last day is before the first.", "Siste dag er før første.")
	case mustDate(to).Sub(mustDate(from)).Hours() > 24*366:
		return nil, fieldProblem("to", "Use at most a year.", "Bruk høyst ett år.")
	}
	first, last := mondayOf(from), mondayOf(to)
	index := map[string]int{}
	weeks := []useWeek{}
	for w := first; w <= last; w = addDays(w, 7) {
		index[w] = len(weeks)
		weeks = append(weeks, useWeek{WeekStart: w})
	}
	rows, err := c.db.Query(`SELECT planned_on,COALESCE(actual_km_x10,planned_km_x10),peak_g FROM routes
		WHERE vehicle_id=? AND status IN ('published','loading','out','completed') AND planned_on>=? AND planned_on<=?`, id, from, to)
	if err != nil {
		return nil, err
	}
	loads := make([]int, len(weeks))
	for rows.Next() {
		var day string
		var kmx10, peak int
		if err := rows.Scan(&day, &kmx10, &peak); err != nil {
			rows.Close()
			return nil, err
		}
		w := &weeks[index[mondayOf(day)]]
		w.Km += (kmx10 + 5) / 10
		w.Routes++
		if capacity > 0 {
			loads[index[mondayOf(day)]] += peak * 100 / capacity
		}
	}
	rows.Close()
	for i := range weeks {
		if weeks[i].Routes > 0 {
			weeks[i].LoadPct = loads[i] / weeks[i].Routes
		}
	}
	rows, err = c.db.Query(`SELECT from_on,COALESCE(to_on,from_on) FROM work_orders WHERE vehicle_id=? AND status<>'cancelled' AND from_on IS NOT NULL AND from_on<=? AND COALESCE(to_on,from_on)>=?`, id, to, from)
	if err != nil {
		return nil, err
	}
	shop := map[string]bool{}
	for rows.Next() {
		var a, b string
		if err := rows.Scan(&a, &b); err != nil {
			rows.Close()
			return nil, err
		}
		for day := a; day <= b && day <= to; day = nextDay(day) {
			if day >= from {
				shop[day] = true
			}
		}
	}
	rows.Close()
	for day := range shop {
		weeks[index[mondayOf(day)]].WorkshopDays++
	}
	return map[string]any{"from": from, "to": to, "weeks": weeks}, nil
}
