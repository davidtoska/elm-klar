package main

import (
	"database/sql"
	"fmt"
	"strconv"
)

// The day plan's four endpoints (plan section 5.1 and 6): counts for the calendar markers,
// suggest and publish for the whole day, and the run sheets of every route for the print page.

// planDepot reads the depot of a body and checks the dispatcher's rights.
func (c *Ctx) planDepot(depot int64) (string, error) {
	var code string
	err := c.db.QueryRow("SELECT code FROM depots WHERE id=?", depot).Scan(&code)
	if err == sql.ErrNoRows {
		return "", fieldProblem("depotId", "Choose a depot.", "Velg et depot.")
	}
	if err != nil {
		return "", err
	}
	return code, c.requireDepot(depot)
}

// planCounts is GET /api/plan/counts?depot=&from=&to=: per day the unplanned orders and the
// live routes, at most 62 days.
func (s *Server) planCounts(c *Ctx) (any, error) {
	q := c.r.URL.Query()
	depot, err := c.queryDepot()
	if err != nil {
		return nil, err
	}
	from, to := q.Get("from"), q.Get("to")
	if from == "" {
		from = s.today()
	}
	if to == "" {
		to = addDays(from, 13)
	}
	if !isDate(from) || !isDate(to) || to < from {
		return nil, fieldProblem("from", "Use two dates as YYYY-MM-DD, the first not after the second.", "Bruk to datoer som ÅÅÅÅ-MM-DD, den første ikke etter den andre.")
	}
	if addDays(from, 61) < to {
		return nil, fieldProblem("to", "At most 62 days.", "Høyst 62 dager.")
	}
	unplanned, routes := map[string]int{}, map[string]int{}
	for _, t := range []struct {
		sql string
		m   map[string]int
	}{
		{"SELECT due_on,COUNT(*) FROM orders WHERE depot_id=? AND status='new' AND due_on>=? AND due_on<=? GROUP BY due_on", unplanned},
		{"SELECT planned_on,COUNT(*) FROM routes WHERE depot_id=? AND status<>'cancelled' AND planned_on>=? AND planned_on<=? GROUP BY planned_on", routes},
	} {
		rows, err := c.db.Query(t.sql, depot, from, to)
		if err != nil {
			return nil, err
		}
		for rows.Next() {
			var day string
			var n int
			if err := rows.Scan(&day, &n); err != nil {
				rows.Close()
				return nil, err
			}
			t.m[day] = n
		}
		rows.Close()
	}
	out := []map[string]any{}
	for d := from; d <= to; d = addDays(d, 1) {
		out = append(out, map[string]any{"day": d, "unplanned": unplanned[d], "routes": routes[d]})
	}
	return out, nil
}

type leftAnswer struct {
	OrderID  int64  `json:"orderId"`
	Number   string `json:"number"`
	Customer string `json:"customer"`
	Reason   string `json:"reason"`
}

type madeRoute struct {
	ID         int64  `json:"id"`
	Code       string `json:"code"`
	Plate      string `json:"plate"`
	Driver     string `json:"driver"`
	Stops      int    `json:"stops"`
	Hard       int    `json:"hardViolations"`
	LateStops  int    `json:"lateStops"`
	NoDriver   bool   `json:"noDriver"`
	WeightG    int    `json:"weightG"`
	CapacityG  int    `json:"capacityG"`
	PlannedKm  int    `json:"plannedKmX10"`
	DriveMin   int    `json:"driveMin"`
	ReturnMin  int    `json:"returnMin"`
	RouteState string `json:"status"`
}

// loadSuggestInput gathers the unplanned orders, the free vehicles and the free drivers with a
// shift on the day.
func (c *Ctx) loadSuggestInput(day string, depot int64) (suggestInput, error) {
	in := suggestInput{Day: day}
	var err error
	if in.Rules, err = loadRules(c.db); err != nil {
		return in, err
	}
	if err = c.db.QueryRow("SELECT closes_min FROM depots WHERE id=?", depot).Scan(&in.DepotCloses); err != nil {
		return in, err
	}
	rows, err := c.db.Query(`SELECT o.id,o.number,o.customer_name,o.service,a.x_m,a.y_m,COALESCE(a.service_min,0),o.weight_g,o.volume_l,o.window_from_min,o.window_to_min,
		o.cooled,o.needs_tail_lift,ar.kind='regional' FROM orders o JOIN addresses a ON a.id=o.address_id JOIN areas ar ON ar.id=a.area_id
		WHERE o.depot_id=? AND o.due_on=? AND o.status='new' ORDER BY o.id`, depot, day)
	if err != nil {
		return in, err
	}
	for rows.Next() {
		var o suggestOrder
		o.Status = "pending"
		if err := rows.Scan(&o.OrderID, &o.Number, &o.Customer, &o.Service, &o.At.X, &o.At.Y, &o.ServiceMin, &o.WeightG, &o.VolumeL,
			&o.WindowFrom, &o.WindowTo, &o.Cooled, &o.TailLift, &o.Regional); err != nil {
			rows.Close()
			return in, err
		}
		in.Orders = append(in.Orders, o)
	}
	rows.Close()
	vehicles, err := c.crewOf(day, depot, "vehicle")
	if err != nil {
		return in, err
	}
	for _, cr := range vehicles {
		if !cr.Free {
			continue
		}
		v := PlanVehicle{ID: cr.ID}
		var rng sql.NullInt64
		if err := c.db.QueryRow(`SELECT plate,kind,min_licence,capacity_g,capacity_l,range_km,cooled,regulated,tail_lift,status FROM vehicles WHERE id=?`, cr.ID).
			Scan(&v.Plate, &v.Kind, &v.MinLicence, &v.CapG, &v.CapL, &rng, &v.Cooled, &v.Regulated, &v.TailLift, &v.Status); err != nil {
			return in, err
		}
		v.RangeKm = int(rng.Int64)
		in.Vehicles = append(in.Vehicles, v)
	}
	drivers, err := c.crewOf(day, depot, "driver")
	if err != nil {
		return in, err
	}
	for _, cr := range drivers {
		if !cr.Free {
			continue
		}
		d := suggestDriver{PlanDriver: PlanDriver{ID: cr.ID, Active: true}, ShiftStart: -1, ShiftEnd: -1}
		if err := c.db.QueryRow("SELECT name,licence,licence_expires_on,cold_chain FROM drivers WHERE id=?", cr.ID).
			Scan(&d.Name, &d.Licence, &d.ExpiresOn, &d.ColdChain); err != nil {
			return in, err
		}
		var from, to string
		err := c.db.QueryRow(`SELECT starts_at,ends_at FROM shifts WHERE driver_id=? AND status<>'cancelled' AND starts_at>=? AND starts_at<? ORDER BY starts_at LIMIT 1`,
			cr.ID, stamp(localInstant(day, 0)), stamp(localInstant(nextDay(day), 0))).Scan(&from, &to)
		if err == sql.ErrNoRows {
			continue // no shift that day: not a candidate
		}
		if err != nil {
			return in, err
		}
		d.ShiftStart, d.ShiftEnd = localMinOn(day, from), localMinOn(day, to)
		in.Drivers = append(in.Drivers, d)
	}
	return in, nil
}

// planSuggest is POST /api/plan/{date}/suggest { depotId }.
func (s *Server) planSuggest(c *Ctx) (any, error) {
	day := c.r.PathValue("date")
	var body struct {
		DepotID int64 `json:"depotId"`
	}
	if err := c.decode(&body); err != nil {
		return nil, err
	}
	if !isDate(day) {
		return nil, fieldProblem("date", "Use a date as YYYY-MM-DD.", "Bruk en dato som ÅÅÅÅ-MM-DD.")
	}
	depotCode, err := c.planDepot(body.DepotID)
	if err != nil {
		return nil, err
	}
	if day < s.today() {
		return nil, fieldProblem("date", "A day that has passed cannot be planned.", "En dag som er gått kan ikke planlegges.")
	}
	in, err := c.loadSuggestInput(day, body.DepotID)
	if err != nil {
		return nil, err
	}
	res := suggestRoutes(in)
	made := []madeRoute{}
	for _, sr := range res.Routes {
		var driver *int64
		if sr.Driver != nil {
			driver = &sr.Driver.ID
		}
		vehicle := sr.Vehicle.ID
		id, code, err := c.newDraft(body.DepotID, depotCode, day, driver, &vehicle, "")
		if err != nil {
			return nil, err
		}
		r, err := c.loadRoute(id)
		if err != nil {
			return nil, err
		}
		if err := c.setSequence(r, orderIDsOf(sr.Stops)); err != nil {
			return nil, err
		}
		p, err := c.saveRoute(r)
		if err != nil {
			return nil, err
		}
		m := madeRoute{ID: id, Code: code, Plate: sr.Vehicle.Plate, Stops: len(sr.Stops), Hard: p.Hard, LateStops: p.LateStops,
			NoDriver: sr.Driver == nil, WeightG: p.StartG, CapacityG: sr.Vehicle.CapG, PlannedKm: (p.KmM + 50) / 100, DriveMin: p.DriveMin, ReturnMin: p.Return, RouteState: "draft"}
		if sr.Driver != nil {
			m.Driver = sr.Driver.Name
		}
		made = append(made, m)
		c.audit("route.create", "route", id, "Suggested route "+code, nil)
	}
	left := []leftAnswer{}
	for _, l := range res.Left {
		left = append(left, leftAnswer{OrderID: l.Order.OrderID, Number: l.Order.Number, Customer: l.Order.Customer, Reason: l.Reason})
	}
	c.audit("plan.suggest", "depot", body.DepotID, fmt.Sprintf("Built %d draft routes for %s, %d orders left", len(made), day, len(left)), nil)
	return map[string]any{"date": day, "depotId": body.DepotID, "routes": made, "unplanned": left}, nil
}

// planPublish is POST /api/plan/{date}/publish { depotId }: every draft of the day that has a
// driver, a vehicle, a stop and no hard violation is published; the others are listed with why.
func (s *Server) planPublish(c *Ctx) (any, error) {
	day := c.r.PathValue("date")
	var body struct {
		DepotID int64 `json:"depotId"`
	}
	if err := c.decode(&body); err != nil {
		return nil, err
	}
	if !isDate(day) {
		return nil, fieldProblem("date", "Use a date as YYYY-MM-DD.", "Bruk en dato som ÅÅÅÅ-MM-DD.")
	}
	if _, err := c.planDepot(body.DepotID); err != nil {
		return nil, err
	}
	rows, err := c.db.Query("SELECT id FROM routes WHERE depot_id=? AND planned_on=? AND status='draft' ORDER BY code", body.DepotID, day)
	if err != nil {
		return nil, err
	}
	var ids []int64
	for rows.Next() {
		var id int64
		if err := rows.Scan(&id); err != nil {
			rows.Close()
			return nil, err
		}
		ids = append(ids, id)
	}
	rows.Close()
	published, skipped := []string{}, []map[string]any{}
	for _, id := range ids {
		r, err := c.loadRoute(id)
		if err != nil {
			return nil, err
		}
		p, err := recomputeRoute(c.db, id, c.now())
		if err != nil {
			return nil, err
		}
		reason := ""
		switch {
		case r.DriverID == nil:
			reason = "noDriver"
		case r.VehicleID == nil:
			reason = "noVehicle"
		case len(p.Stops) == 0:
			reason = "noStops"
		case p.Hard > 0:
			reason = "hardViolations"
		}
		if reason != "" {
			skipped = append(skipped, map[string]any{"code": r.Code, "id": id, "reason": reason, "hardViolations": p.Hard})
			continue
		}
		if err := c.publish(r); err != nil {
			return nil, err
		}
		if _, err := c.db.Exec("UPDATE routes SET status='published',version=version+1,updated_at=? WHERE id=?", stamp(c.now()), id); err != nil {
			return nil, err
		}
		if err := c.followRoute(id); err != nil {
			return nil, err
		}
		c.audit("route.status", "route", id, "Route "+r.Code+": draft to published",
			map[string]any{"changes": []map[string]any{{"field": "status", "from": "draft", "to": "published"}}})
		published = append(published, r.Code)
	}
	if len(published) == 0 {
		c.NoAudit() // nothing changed for anybody: no row, instead of klar's own "request.write"
	}
	if err := recomputeStats(c.db, day, body.DepotID); err != nil {
		return nil, err
	}
	return map[string]any{"published": published, "skipped": skipped}, nil
}

// planRunSheets is GET /api/plan/{date}/run-sheets?depot=: every live route of the day with its
// stops, for the print page.
func (s *Server) planRunSheets(c *Ctx) (any, error) {
	day := c.r.PathValue("date")
	if !isDate(day) {
		return nil, fieldProblem("date", "Use a date as YYYY-MM-DD.", "Bruk en dato som ÅÅÅÅ-MM-DD.")
	}
	depot, err := c.queryDepot()
	if err != nil {
		return nil, err
	}
	out := []any{}
	if c.u.Role != "driver" {
		rows, err := c.db.Query("SELECT id FROM routes WHERE depot_id=? AND planned_on=? AND status<>'cancelled' ORDER BY code", depot, day)
		if err != nil {
			return nil, err
		}
		var ids []int64
		for rows.Next() {
			var id int64
			if err := rows.Scan(&id); err != nil {
				rows.Close()
				return nil, err
			}
			ids = append(ids, id)
		}
		rows.Close()
		for _, id := range ids {
			d, err := c.routeDetailOf(id)
			if err != nil {
				return nil, err
			}
			out = append(out, d)
		}
	}
	return map[string]any{"date": day, "depotId": depot, "routes": out}, nil
}

// queryDepot is the ?depot= of a read, else the first depot of the dispatcher, else the lowest.
func (c *Ctx) queryDepot() (int64, error) {
	if raw := c.r.URL.Query().Get("depot"); raw != "" {
		n, err := strconv.ParseInt(raw, 10, 64)
		if err != nil || n < 1 {
			return 0, fieldProblem("depot", "Must be a record id.", "Må være en post-id.")
		}
		return n, nil
	}
	if len(c.u.Depots) > 0 {
		return c.u.Depots[0], nil
	}
	var n int64
	err := c.db.QueryRow("SELECT MIN(id) FROM depots").Scan(&n)
	return n, err
}
