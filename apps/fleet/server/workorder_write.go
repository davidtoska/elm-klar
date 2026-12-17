package main

import (
	"database/sql"
	"fmt"
	"strings"
)

type workLineIn struct {
	Description string `json:"description"`
	QtyX100     int    `json:"qtyX100"`
	UnitMinor   int    `json:"unitMinor"`
}

type workOrderIn struct {
	Version    int          `json:"version"`
	VehicleID  int64        `json:"vehicleId"`
	PlanID     *int64       `json:"planId"`
	Kind       string       `json:"kind"`
	Title      string       `json:"title"`
	DueOn      string       `json:"dueOn"`
	FromOn     string       `json:"fromOn"`
	ToOn       string       `json:"toOn"`
	Workshop   string       `json:"workshop"`
	Note       string       `json:"note"`
	Lines      []workLineIn `json:"lines"`
	Status     string       `json:"status"`
	OdometerKm *int         `json:"odometerKm"`
}

// checkWorkOrder holds every rule of the work order form; a line's problem is named on its row
// (lines.0.unitMinor). It writes nothing.
func (c *Ctx) checkWorkOrder(in workOrderIn) (workOrderIn, error) {
	var p problems
	in.Title, in.Workshop, in.Note = strings.TrimSpace(in.Title), strings.TrimSpace(in.Workshop), strings.TrimSpace(in.Note)
	if in.Title == "" {
		p.add("title", "Enter a title for the work order.", "Skriv inn en tittel på arbeidsordren.")
	}
	tooLong(&p, "title", in.Title, 100)
	tooLong(&p, "workshop", in.Workshop, 80)
	tooLong(&p, "note", in.Note, 1000)
	if !contains(workOrderKinds, in.Kind) {
		p.add("kind", "Choose planned, repair or inspection.", "Velg planlagt, reparasjon eller kontroll.")
	}
	if !isDate(in.DueOn) {
		p.add("dueOn", "Enter the day the work is due.", "Skriv inn dagen arbeidet skal være gjort.")
	}
	p.dates(in.FromOn, in.ToOn)
	if len(in.Lines) > 40 {
		p.add("lines", "Use at most 40 lines.", "Bruk høyst 40 linjer.")
	}
	for i, l := range in.Lines {
		f := fmt.Sprintf("lines.%d.", i)
		if strings.TrimSpace(l.Description) == "" {
			p.add(f+"description", "Describe the line.", "Beskriv linjen.")
		}
		if len([]rune(l.Description)) > 120 {
			p.add(f+"description", "Use at most 120 characters.", "Bruk høyst 120 tegn.")
		}
		if l.QtyX100 <= 0 || l.QtyX100 > 1000000 {
			p.add(f+"qtyX100", "Enter a quantity above 0.", "Skriv inn et antall over 0.")
		}
		if l.UnitMinor < 0 || l.UnitMinor > 100000000 {
			p.add(f+"unitMinor", "Enter a price of 0 or more.", "Skriv inn en pris på 0 eller mer.")
		}
	}
	if len(p) > 0 {
		return in, validation(p...)
	}
	return in, nil
}

// dates checks the days the vehicle is in the workshop: both or neither, the end not before the start.
func (p *problems) dates(from, to string) {
	switch {
	case from == "" && to == "":
	case !isDate(from):
		p.add("fromOn", "Enter the first day in the workshop.", "Skriv inn første dag på verksted.")
	case !isDate(to):
		p.add("toOn", "Enter the last day in the workshop.", "Skriv inn siste dag på verksted.")
	case to < from:
		p.add("toOn", "The last day cannot be before the first.", "Siste dag kan ikke være før første.")
	}
}

func sumLines(lines []workLineIn) (labour, parts int) {
	for _, l := range lines {
		if isLabour(l.Description) {
			labour += lineTotal(l.QtyX100, l.UnitMinor)
		} else {
			parts += lineTotal(l.QtyX100, l.UnitMinor)
		}
	}
	return
}

func (c *Ctx) writeLines(id int64, lines []workLineIn) error {
	if _, err := c.db.Exec("DELETE FROM work_order_lines WHERE work_order_id=?", id); err != nil {
		return err
	}
	for i, l := range lines {
		if _, err := c.db.Exec("INSERT INTO work_order_lines(work_order_id,pos,description,qty_x100,unit_minor) VALUES(?,?,?,?,?)",
			id, i+1, strings.TrimSpace(l.Description), l.QtyX100, l.UnitMinor); err != nil {
			return err
		}
	}
	return nil
}

// blockVehicle opens a vehicleUnavailable exception on every published route of the vehicle
// inside from..to and returns their numbers.
func (c *Ctx) blockVehicle(vehicle int64, from, to string) ([]string, error) {
	opened := []string{}
	if from == "" || to == "" {
		return opened, nil
	}
	rows, err := c.db.Query(`SELECT id FROM routes WHERE vehicle_id=? AND status IN ('published','loading') AND planned_on>=? AND planned_on<=? ORDER BY id`, vehicle, from, to)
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
	for _, r := range ids {
		ex, _, err := openException(c.db, "vehicleUnavailable", excRefs{RouteID: r, VehicleID: vehicle}, c.now())
		if err != nil {
			return nil, err
		}
		var number string
		if err := c.db.QueryRow("SELECT number FROM exceptions WHERE id=?", ex).Scan(&number); err != nil {
			return nil, err
		}
		opened = append(opened, number)
	}
	return opened, nil
}

func (c *Ctx) vehicleFor(id int64) (depot int64, err error) {
	switch err := c.db.QueryRow("SELECT depot_id FROM vehicles WHERE id=? AND status<>'retired'", id).Scan(&depot); {
	case err == sql.ErrNoRows:
		return 0, fieldProblem("vehicleId", "Choose a vehicle.", "Velg et kjøretøy.")
	case err != nil:
		return 0, err
	}
	return depot, c.requireDepot(depot)
}

// workOrderCreate is POST /api/work-orders: a new order is open; scheduling is a status change.
func (s *Server) workOrderCreate(c *Ctx) (any, error) {
	var in workOrderIn
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	if _, err := c.vehicleFor(in.VehicleID); err != nil {
		return nil, err
	}
	in, err := c.checkWorkOrder(in)
	if err != nil {
		return nil, err
	}
	if in.PlanID != nil {
		var n int
		if err := c.db.QueryRow("SELECT COUNT(*) FROM maintenance_plans WHERE id=? AND vehicle_id=?", *in.PlanID, in.VehicleID).Scan(&n); err != nil {
			return nil, err
		}
		if n == 0 {
			return nil, fieldProblem("planId", "The plan belongs to another vehicle.", "Planen hører til et annet kjøretøy.")
		}
	}
	var n int
	if err := c.db.QueryRow("SELECT COALESCE(MAX(CAST(SUBSTR(number,4) AS INTEGER)),2100)+1 FROM work_orders").Scan(&n); err != nil {
		return nil, err
	}
	labour, parts := sumLines(in.Lines)
	now := stamp(c.now())
	var from, to any
	if in.FromOn != "" {
		from, to = in.FromOn, in.ToOn
	}
	res, err := c.db.Exec(`INSERT INTO work_orders(number,vehicle_id,plan_id,kind,title,status,due_on,from_on,to_on,workshop,labour_minor,parts_minor,currency,note,created_at,updated_at)
		VALUES(?,?,?,?,?,'open',?,?,?,?,?,?,'NOK',?,?,?)`, fmt.Sprintf("WO-%05d", n), in.VehicleID, in.PlanID, in.Kind, in.Title, in.DueOn, from, to, in.Workshop, labour, parts, in.Note, now, now)
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err := c.writeLines(id, in.Lines); err != nil {
		return nil, err
	}
	c.audit("workOrder.create", "workOrder", id, fmt.Sprintf("Created work order WO-%05d %s", n, in.Title), nil)
	c.Status = 201
	return c.workOrderDetailOf(id)
}

// workOrderUpdate is PUT /api/work-orders/{id}. A done or cancelled order is closed.
func (s *Server) workOrderUpdate(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	var in workOrderIn
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	cur, err := c.workOrderDetailOf(id)
	if err != nil {
		return nil, err
	}
	if err := c.requireDepot(cur.DepotID); err != nil {
		return nil, err
	}
	if in.Version != cur.Version {
		return nil, conflictWith("Someone else changed "+cur.Number+". Load the latest and try again.",
			"Noen andre har endret "+cur.Number+". Last inn siste versjon og prøv igjen.", cur)
	}
	if cur.Status == "done" || cur.Status == "cancelled" {
		return nil, apiError(409, "closed", cur.Number+" is closed and cannot be edited.", cur.Number+" er lukket og kan ikke endres.")
	}
	in, err = c.checkWorkOrder(in)
	if err != nil {
		return nil, err
	}
	if (cur.Status == "scheduled" || cur.Status == "in_progress") && in.FromOn == "" {
		return nil, validation(fieldError{"fromOn", "A scheduled order needs its days in the workshop.", "En planlagt ordre trenger dagene på verksted."})
	}
	labour, parts := sumLines(in.Lines)
	var from, to any
	if in.FromOn != "" {
		from, to = in.FromOn, in.ToOn
	}
	if _, err := c.db.Exec(`UPDATE work_orders SET kind=?,title=?,due_on=?,from_on=?,to_on=?,workshop=?,note=?,labour_minor=?,parts_minor=?,version=version+1,updated_at=? WHERE id=?`,
		in.Kind, in.Title, in.DueOn, from, to, in.Workshop, in.Note, labour, parts, stamp(c.now()), id); err != nil {
		return nil, err
	}
	if err := c.writeLines(id, in.Lines); err != nil {
		return nil, err
	}
	var opened []string
	if cur.Status != "open" {
		if opened, err = c.blockVehicle(cur.VehicleID, in.FromOn, in.ToOn); err != nil {
			return nil, err
		}
	}
	c.audit("workOrder.update", "workOrder", id, "Edited work order "+cur.Number, nil)
	d, err := c.workOrderDetailOf(id)
	if d != nil && opened != nil {
		d.OpenedNumbers = opened
	}
	return d, err
}

// workOrderStatus is POST /api/work-orders/{id}/status: open -> scheduled -> in_progress -> done,
// and any but done -> cancelled. Scheduling needs the days in the workshop (sent or stored) and
// opens vehicleUnavailable on published routes inside them; done needs the odometer and moves
// the plan's last-done and next-due.
func (s *Server) workOrderStatus(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	var in workOrderIn
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	cur, err := c.workOrderDetailOf(id)
	if err != nil {
		return nil, err
	}
	if err := c.requireDepot(cur.DepotID); err != nil {
		return nil, err
	}
	if in.Version != cur.Version {
		return nil, conflictWith("Someone else changed "+cur.Number+". Load the latest and try again.",
			"Noen andre har endret "+cur.Number+". Last inn siste versjon og prøv igjen.", cur)
	}
	if !contains(cur.Actions, in.Status) {
		return nil, apiError(409, "badTransition", fmt.Sprintf("%s cannot go from %s to %s.", cur.Number, cur.Status, in.Status),
			fmt.Sprintf("%s kan ikke gå fra %s til %s.", cur.Number, cur.Status, in.Status))
	}
	now := stamp(c.now())
	opened := []string{}
	switch in.Status {
	case "scheduled":
		from, to := in.FromOn, in.ToOn
		if from == "" && cur.FromOn != nil {
			from, to = *cur.FromOn, *cur.ToOn
		}
		var p problems
		if from == "" {
			p.add("fromOn", "Enter the first day in the workshop.", "Skriv inn første dag på verksted.")
		} else {
			p.dates(from, to)
		}
		if len(p) > 0 {
			return nil, validation(p...)
		}
		if _, err := c.db.Exec("UPDATE work_orders SET status='scheduled',from_on=?,to_on=?,version=version+1,updated_at=? WHERE id=?", from, to, now, id); err != nil {
			return nil, err
		}
		if opened, err = c.blockVehicle(cur.VehicleID, from, to); err != nil {
			return nil, err
		}
	case "in_progress":
		if _, err := c.db.Exec("UPDATE work_orders SET status='in_progress',version=version+1,updated_at=? WHERE id=?", now, id); err != nil {
			return nil, err
		}
		if _, err := c.db.Exec("UPDATE vehicles SET status='workshop',version=version+1,updated_at=? WHERE id=? AND status='in_service'", now, cur.VehicleID); err != nil {
			return nil, err
		}
	case "done":
		if in.OdometerKm == nil {
			return nil, fieldProblem("odometerKm", "Enter the odometer when the work was done.", "Skriv inn kilometerstanden da arbeidet ble gjort.")
		}
		if *in.OdometerKm < cur.VehicleKm {
			return nil, fieldProblem("odometerKm", fmt.Sprintf("The odometer cannot be below %d km, where the vehicle is now.", cur.VehicleKm),
				fmt.Sprintf("Kilometerstanden kan ikke være under %d km, der kjøretøyet står nå.", cur.VehicleKm))
		}
		if _, err := c.db.Exec("UPDATE work_orders SET status='done',odometer_km=?,completed_at=?,version=version+1,updated_at=? WHERE id=?", *in.OdometerKm, now, now, id); err != nil {
			return nil, err
		}
		if err := c.releaseVehicle(cur.VehicleID, *in.OdometerKm, now); err != nil {
			return nil, err
		}
		if cur.PlanID != nil {
			if err := c.advancePlan(*cur.PlanID, *in.OdometerKm); err != nil {
				return nil, err
			}
		}
	case "cancelled":
		if _, err := c.db.Exec("UPDATE work_orders SET status='cancelled',version=version+1,updated_at=? WHERE id=?", now, id); err != nil {
			return nil, err
		}
		if err := c.releaseVehicle(cur.VehicleID, cur.VehicleKm, now); err != nil {
			return nil, err
		}
	}
	c.audit("workOrder.status", "workOrder", id, fmt.Sprintf("%s: %s to %s", cur.Number, cur.Status, in.Status), map[string]any{"exceptions": opened})
	d, err := c.workOrderDetailOf(id)
	if d != nil {
		d.OpenedNumbers = opened
	}
	return d, err
}

// releaseVehicle returns a vehicle from the workshop when no other order of it is in progress, and
// raises its odometer to the reading of the work.
func (c *Ctx) releaseVehicle(vehicle int64, km int, now string) error {
	if _, err := c.db.Exec("UPDATE vehicles SET odometer_km=MAX(odometer_km,?),version=version+1,updated_at=? WHERE id=?", km, now, vehicle); err != nil {
		return err
	}
	_, err := c.db.Exec(`UPDATE vehicles SET status='in_service' WHERE id=? AND status='workshop'
		AND NOT EXISTS(SELECT 1 FROM work_orders WHERE vehicle_id=? AND status='in_progress')`, vehicle, vehicle)
	return err
}

// advancePlan records the finished work on the plan: last done is today at the odometer, and the
// next due date and distance follow (plan 5.6).
func (c *Ctx) advancePlan(planID int64, km int) error {
	p, err := c.onePlan(planID)
	if err != nil {
		return err
	}
	today := c.s.today()
	on, nk := nextDue(p.Basis, p.EveryDays, p.EveryKm, today, &km, p.Dates, today)
	_, err = c.db.Exec("UPDATE maintenance_plans SET last_done_on=?,last_done_km=?,next_due_on=?,next_due_km=?,version=version+1,updated_at=? WHERE id=?",
		today, km, on, nk, stamp(c.now()), planID)
	return err
}
