package main

import (
	"database/sql"
	"fmt"
	"strings"
	"time"
)

// The resolutions of plan section 5.4. Each is one request that makes its change and resolves the
// exception in the same transaction (klar rolls the whole request back when a rule refuses it).

var resolutionsByKind = map[string][]string{
	"failedDelivery":     {"newAttempt", "returnToSender", "hold"},
	"refused":            {"newAttempt", "returnToSender", "hold"},
	"damaged":            {"newAttempt", "returnToSender", "hold"},
	"addressProblem":     {"newAttempt", "returnToSender", "hold"},
	"lateRisk":           {"resequence", "moveStop", "informRecipient"},
	"vehicleBreakdown":   {"reassign", "rescue", "cancelRoute"},
	"driverAbsent":       {"reassign", "rescue", "cancelRoute"},
	"vehicleUnavailable": {"reassign", "rescue", "cancelRoute"},
	"missingProof":       {"noted", "credit"},
	"cashDifference":     {"noted", "credit"},
	"parcelsMissing":     {"noted", "credit"},
}

type resolveIn struct {
	Version       int          `json:"version"`
	Moves         []rescueMove `json:"moves"`
	Resolution    string       `json:"resolution"`
	Note          string       `json:"note"`
	DueOn         string       `json:"dueOn"`
	WindowFromMin int          `json:"windowFromMin"`
	WindowToMin   int          `json:"windowToMin"`
	RouteID       int64        `json:"routeId"`
	DriverID      *int64       `json:"driverId"`
	VehicleID     *int64       `json:"vehicleId"`
	AmountMinor   int          `json:"amountMinor"`
}

// exceptionResolve is POST /api/exceptions/{id}/resolve.
func (s *Server) exceptionResolve(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	var in resolveIn
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	e, err := c.exceptionTarget(id, in.Version)
	if err != nil {
		return nil, err
	}
	if e.Status == "resolved" {
		return nil, wrongState("Exception "+e.Number+" is already resolved.", "Avvik "+e.Number+" er allerede løst.")
	}
	if !contains(resolutionsByKind[e.Kind], in.Resolution) {
		return nil, fieldProblem("resolution", "That resolution does not fit a "+e.Kind+" exception.", "Den løsningen passer ikke for avviket "+e.Kind+".")
	}
	in.Note = strings.TrimSpace(in.Note)
	switch in.Resolution {
	case "newAttempt":
		err = c.resolveNewAttempt(e, in)
	case "returnToSender":
		err = c.resolveReturn(e, in)
	case "hold":
		err = c.resolveHold(e, in)
	case "resequence":
		err = c.resolveResequence(e)
	case "moveStop":
		err = c.resolveMoveStop(e, in)
	case "informRecipient":
		err = c.resolveInform(e)
	case "reassign":
		err = c.resolveReassign(e, in)
	case "rescue":
		err = c.resolveRescue(e, in)
	case "cancelRoute":
		err = c.resolveCancelRoute(e)
	case "noted":
		if in.Note == "" {
			err = fieldProblem("note", "Write a note.", "Skriv et notat.")
		}
	case "credit":
		err = c.resolveCredit(e, in)
	}
	if err != nil {
		return nil, err
	}
	note := e.Note
	if in.Note != "" {
		note = in.Note
	}
	now := stamp(c.now())
	if _, err := c.db.Exec(`UPDATE exceptions SET status='resolved',resolution=?,note=?,resolved_at=?,resolved_by=?,version=version+1,updated_at=? WHERE id=?`,
		in.Resolution, note, now, c.u.Name, now, id); err != nil {
		return nil, err
	}
	c.audit("exception.resolve", "exception", id, "Resolved exception "+e.Number+": "+in.Resolution, map[string]any{"resolution": in.Resolution})
	return c.exceptionDetailOf(id)
}

// resolveLateRisk closes the late-risk exception of a stop when there is nothing left to decide: the
// estimate is inside the window again (resequence), the driver has reached the stop (reached), or the
// stop has left the route (moveStop).
func resolveLateRisk(db querier, stopID int64, resolution string, now time.Time) error {
	_, err := db.Exec(`UPDATE exceptions SET status='resolved',resolution=?,resolved_at=?,resolved_by='System',version=version+1,updated_at=?
		WHERE kind='lateRisk' AND stop_id=? AND status<>'resolved'`, resolution, stamp(now), stamp(now), stopID)
	return err
}

// lateRiskSQL closes the late-risk exceptions that older builds left open on stops that were recorded.
const lateRiskSQL = `UPDATE exceptions SET status='resolved',resolution='reached',resolved_by='System',version=version+1,
	resolved_at=strftime('%Y-%m-%dT%H:%M:%SZ','now'),updated_at=strftime('%Y-%m-%dT%H:%M:%SZ','now')
	WHERE kind='lateRisk' AND status<>'resolved' AND stop_id IN (SELECT id FROM stops WHERE status<>'pending');`

func (c *Ctx) exceptionOrder(e excRecord) (order, error) {
	if e.OrderID == nil {
		return order{}, wrongState("Exception "+e.Number+" has no order.", "Avvik "+e.Number+" har ingen ordre.")
	}
	return c.loadOrder(*e.OrderID)
}

func (c *Ctx) resolveNewAttempt(e excRecord, in resolveIn) error {
	o, err := c.exceptionOrder(e)
	if err != nil {
		return err
	}
	if err := c.reattemptOrder(o, orderActionIn{Version: o.Version, DueOn: in.DueOn, WindowFromMin: in.WindowFromMin, WindowToMin: in.WindowToMin}); err != nil {
		return err
	}
	return recordMessage(c.db, o.ID, "failed", c.now(), "exception:"+e.Number, msgArgs{Reattempt: true, Rest: o.Status == "out"})
}

func (c *Ctx) resolveReturn(e excRecord, in resolveIn) error {
	o, err := c.exceptionOrder(e)
	if err != nil {
		return err
	}
	if ok, err := c.undelivered(o); err != nil {
		return err
	} else if !ok && o.Status != "on_hold" {
		return orderWrongState(o, "returned to the sender")
	}
	return c.moveOrder(o, "returned", "returned", "Returned to the sender"+noteSuffix(in.Note), ",route_id=NULL")
}

func (c *Ctx) resolveHold(e excRecord, in resolveIn) error {
	o, err := c.exceptionOrder(e)
	if err != nil {
		return err
	}
	if in.Note == "" {
		return fieldProblem("note", "Write why the order is put on hold.", "Skriv hvorfor ordren settes på vent.")
	}
	if ok, err := c.undelivered(o); err != nil {
		return err
	} else if !ok {
		return orderWrongState(o, "put on hold")
	}
	return c.moveOrder(o, "on_hold", "held", "Put on hold: "+in.Note, ",route_id=NULL")
}

func noteSuffix(note string) string {
	if note == "" {
		return ""
	}
	return ": " + note
}

// pendingStop reads the facts of the exception's stop; the stop must still be pending.
func (c *Ctx) pendingStop(e excRecord) (orderID int64, day, eta string, windowTo int, err error) {
	if e.StopID == nil {
		return 0, "", "", 0, wrongState("Exception "+e.Number+" has no stop.", "Avvik "+e.Number+" har ikke noe stopp.")
	}
	var status string
	if err = c.db.QueryRow(`SELECT s.order_id,s.day,s.eta_at,o.window_to_min,s.status FROM stops s JOIN orders o ON o.id=s.order_id WHERE s.id=?`, *e.StopID).
		Scan(&orderID, &day, &eta, &windowTo, &status); err != nil {
		return
	}
	if status != "pending" {
		err = wrongState("The stop is already recorded.", "Stoppet er allerede registrert.")
	}
	return
}

func (c *Ctx) resolveResequence(e excRecord) error {
	_, day, eta, windowTo, err := c.pendingStop(e)
	if err != nil {
		return err
	}
	var tolerance int
	if err := c.db.QueryRow("SELECT on_time_tolerance_min FROM planning_rules WHERE id=1").Scan(&tolerance); err != nil {
		return err
	}
	if localMinOn(day, eta) > windowTo+tolerance {
		return apiError(409, "stillLate", "The estimate for the stop is still past its window. Change the sequence first.",
			"Estimatet for stoppet er fortsatt etter vinduet. Endre rekkefølgen først.")
	}
	return nil
}

func (c *Ctx) resolveMoveStop(e excRecord, in resolveIn) error {
	orderID, _, _, _, err := c.pendingStop(e)
	if err != nil {
		return err
	}
	if e.RouteID == nil {
		return wrongState("Exception "+e.Number+" has no route.", "Avvik "+e.Number+" har ingen rute.")
	}
	if in.RouteID < 1 {
		return fieldProblem("routeId", "Choose the route that takes the stop.", "Velg ruten som tar stoppet.")
	}
	src, err := c.planRoute(*e.RouteID)
	if err != nil {
		return err
	}
	tgt, err := c.loadRoute(in.RouteID)
	if err != nil {
		return fieldProblem("routeId", "There is no such route.", "Ruten finnes ikke.")
	}
	if err := c.requireDepot(tgt.DepotID); err != nil {
		return err
	}
	if err := c.moveStops(src, tgt, []int64{orderID}); err != nil {
		return err
	}
	_, err = c.db.Exec("UPDATE exceptions SET route_id=? WHERE id=?", tgt.ID, e.ID)
	return err
}

func (c *Ctx) resolveInform(e excRecord) error {
	orderID, day, eta, windowTo, err := c.pendingStop(e)
	if err != nil {
		return err
	}
	delay := etaLateMin(day, millis(eta), windowTo)
	return recordMessage(c.db, orderID, "delayed", c.now(), "exception:"+e.Number, msgArgs{Minutes: delay})
}

func (c *Ctx) resolveReassign(e excRecord, in resolveIn) error {
	if e.RouteID == nil {
		return wrongState("Exception "+e.Number+" has no route.", "Avvik "+e.Number+" har ingen rute.")
	}
	r, err := c.planRoute(*e.RouteID)
	if err != nil {
		return err
	}
	if !contains([]string{"draft", "published", "loading", "out"}, r.Status) {
		return wrongState("Route "+r.Code+" is "+r.Status+": its crew can no longer change.", "Rute "+r.Code+" er "+r.Status+": mannskapet kan ikke lenger endres.")
	}
	planBefore, err := loadPlanInput(c.db, r.ID)
	if err != nil {
		return err
	}
	hardBefore := computeSchedule(planBefore).Hard
	if in.DriverID == nil && in.VehicleID == nil {
		return fieldProblem("driverId", "Choose another driver or another vehicle.", "Velg en annen sjåfør eller en annen bil.")
	}
	for _, p := range []struct {
		kind, field string
		id, current *int64
	}{{"driver", "driverId", in.DriverID, r.DriverID}, {"vehicle", "vehicleId", in.VehicleID, r.VehicleID}} {
		if p.id == nil {
			continue
		}
		if p.current != nil && *p.current == *p.id {
			return fieldProblem(p.field, "That is already the crew of the route.", "Det er allerede mannskapet på ruten.")
		}
		list, err := c.crewOf(r.PlannedOn, r.DepotID, p.kind)
		if err != nil {
			return err
		}
		found := false
		for _, row := range list {
			if row.ID != *p.id {
				continue
			}
			found = true
			if !row.Free {
				return fieldProblem(p.field, fmt.Sprintf("%s is not available: %s.", row.Name, row.Why), fmt.Sprintf("%s er ikke tilgjengelig: %s.", row.Name, row.Why))
			}
		}
		if !found {
			return fieldProblem(p.field, "That is not of this depot.", "Den hører ikke til dette depotet.")
		}
	}
	left, err := c.shiftOfRoute(r.ID)
	if err != nil {
		return err
	}
	if in.DriverID != nil { // a new driver has nothing to be told: the run sheet is new
		if _, err := c.db.Exec("UPDATE routes SET driver_seen='' WHERE id=?", r.ID); err != nil {
			return err
		}
	} else if err := c.keepSeen(r); err != nil {
		return err
	}
	if in.DriverID != nil {
		if _, err := c.db.Exec("UPDATE routes SET driver_id=? WHERE id=?", *in.DriverID, r.ID); err != nil {
			return err
		}
		if _, err := c.db.Exec("UPDATE stops SET driver_id=? WHERE route_id=? AND status='pending'", *in.DriverID, r.ID); err != nil {
			return err
		}
		if err := linkShift(c.db, r.ID, in.DriverID, r.PlannedOn); err != nil {
			return err
		}
	}
	if in.VehicleID != nil {
		if _, err := c.db.Exec("UPDATE routes SET vehicle_id=? WHERE id=?", *in.VehicleID, r.ID); err != nil {
			return err
		}
	}
	// a route that already breaks a rule (the reason for the exception) may keep it; a new one is refused
	if _, err := c.db.Exec("UPDATE routes SET version=version+1 WHERE id=?", r.ID); err != nil {
		return err
	}
	p, err := recomputeRoute(c.db, r.ID, c.now())
	if err != nil {
		return err
	}
	if p.Hard > hardBefore {
		return notFeasible(r.Code, p)
	}
	if err := c.followRoute(r.ID); err != nil {
		return err
	}
	if err := c.shiftFollows(left); err != nil {
		return err
	}
	if err := recomputeStats(c.db, r.PlannedOn, r.DepotID); err != nil {
		return err
	}
	c.audit("route.update", "route", r.ID, "Changed crew of route "+r.Code+" (exception "+e.Number+")", nil)
	return nil
}

func (c *Ctx) resolveCancelRoute(e excRecord) error {
	if e.RouteID == nil {
		return wrongState("Exception "+e.Number+" has no route.", "Avvik "+e.Number+" har ingen rute.")
	}
	r, err := c.planRoute(*e.RouteID)
	if err != nil {
		return err
	}
	if r.Status != "draft" && r.Status != "published" {
		return wrongState("Route "+r.Code+" is "+r.Status+" and cannot be cancelled.", "Rute "+r.Code+" er "+r.Status+" og kan ikke avlyses.")
	}
	if err := c.cancelRoute(r); err != nil {
		return err
	}
	if _, err := c.db.Exec("UPDATE routes SET status='cancelled',version=version+1,updated_at=?,stops_total=(SELECT COUNT(*) FROM stops WHERE route_id=routes.id),hard_violations=0,late_stops=0 WHERE id=?",
		stamp(c.now()), r.ID); err != nil {
		return err
	}
	if err := c.followRoute(r.ID); err != nil {
		return err
	}
	if err := recomputeStats(c.db, r.PlannedOn, r.DepotID); err != nil {
		return err
	}
	c.audit("route.status", "route", r.ID, fmt.Sprintf("Route %s: %s to cancelled", r.Code, r.Status),
		map[string]any{"changes": []map[string]any{{"field": "status", "from": r.Status, "to": "cancelled"}}})
	return nil
}

func (c *Ctx) resolveCredit(e excRecord, in resolveIn) error {
	var problems []fieldError
	if in.Note == "" {
		problems = append(problems, fieldError{"note", "Write a note.", "Skriv et notat."})
	}
	if in.AmountMinor < 1 {
		problems = append(problems, fieldError{"amountMinor", "Enter an amount above zero.", "Skriv et beløp over null."})
	}
	if len(problems) > 0 {
		return validation(problems...)
	}
	o, err := c.exceptionOrder(e)
	if err != nil {
		return err
	}
	return c.orderEvent(o.ID, 0, "credit", fmt.Sprintf("Credit %d.%02d: %s", in.AmountMinor/100, in.AmountMinor%100, in.Note))
}

var _ = sql.ErrNoRows
