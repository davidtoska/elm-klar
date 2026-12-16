package main

import (
	"fmt"
	"strings"
)

// The route state machine of plan section 3:
//
//	draft -> published -> loading -> out -> completed
//	published -> draft; draft | published -> cancelled
//
// Order states follow the route. D1 adds checkMissing and closeoutMissing later.
var routeTransitions = map[string][]string{
	"draft":     {"published", "cancelled"},
	"published": {"draft", "loading", "cancelled"},
	"loading":   {"out"},
	"out":       {"completed"},
}

// routeStatus is POST /api/routes/{id}/status { to, version }. Dispatching needs
// route.dispatch; out and completed need route.execute (a driver on the own route, or a
// dispatcher).
func (s *Server) routeStatus(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	var in struct {
		To      string `json:"to"`
		Version int    `json:"version"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	r, err := c.loadRoute(id)
	if err != nil {
		return nil, err
	}
	if c.u.Role == "driver" && (c.u.DriverID == nil || r.DriverID == nil || *r.DriverID != *c.u.DriverID) {
		return nil, notFound()
	}
	need := "route.dispatch"
	if in.To == "out" || in.To == "completed" {
		need = "route.execute"
	}
	if err := c.Require(need); err != nil {
		return nil, err
	}
	if err := c.requireDepot(r.DepotID); err != nil {
		return nil, err
	}
	if err := checkVersion(r, in.Version); err != nil {
		return nil, err
	}
	if !contains(routeTransitions[r.Status], in.To) {
		return nil, wrongState(fmt.Sprintf("Route %s is %s and cannot go to %s.", r.Code, r.Status, in.To),
			fmt.Sprintf("Rute %s er %s og kan ikke gå til %s.", r.Code, r.Status, in.To))
	}
	now := stamp(c.now())
	switch in.To {
	case "published":
		err = c.publish(r)
	case "draft":
		_, err = c.db.Exec("UPDATE routes SET published_at=NULL WHERE id=?", id)
	case "loading":
		err = c.startLoading(r)
	case "out":
		err = c.sendOut(r)
	case "completed":
		var open int
		if err = c.db.QueryRow("SELECT COUNT(*) FROM stops WHERE route_id=? AND status IN ('pending','arrived')", id).Scan(&open); err == nil && open > 0 {
			return nil, apiError(409, "stopsOpen", fmt.Sprintf("Route %s still has %d stops that are not recorded.", r.Code, open),
				fmt.Sprintf("Rute %s har fortsatt %d stopp som ikke er registrert.", r.Code, open))
		}
		if err == nil {
			// the kilometres of the route (the planned ones until the close-out of D1) go on the odometer
			_, err = c.db.Exec("UPDATE routes SET completed_at=?,actual_km_x10=COALESCE(actual_km_x10,planned_km_x10) WHERE id=?", now, id)
		}
		if err == nil && r.VehicleID != nil {
			_, err = c.db.Exec("UPDATE vehicles SET odometer_km=odometer_km+(SELECT (COALESCE(actual_km_x10,0)+5)/10 FROM routes WHERE id=?),version=version+1,updated_at=? WHERE id=?", id, now, *r.VehicleID)
		}
	case "cancelled":
		err = c.cancelRoute(r)
	}
	if err != nil {
		return nil, err
	}
	if _, err := c.db.Exec("UPDATE routes SET status=?,version=version+1,updated_at=? WHERE id=?", in.To, now, id); err != nil {
		return nil, err
	}
	if in.To == "cancelled" {
		if _, err := c.db.Exec(`UPDATE routes SET stops_total=(SELECT COUNT(*) FROM stops WHERE route_id=routes.id),hard_violations=0,late_stops=0 WHERE id=?`, id); err != nil {
			return nil, err
		}
	}
	if err := recomputeStats(c.db, r.PlannedOn, r.DepotID); err != nil {
		return nil, err
	}
	c.audit("route.status", "route", id, fmt.Sprintf("Route %s: %s to %s", r.Code, r.Status, in.To),
		map[string]any{"changes": []map[string]any{{"field": "status", "from": r.Status, "to": in.To}}})
	return c.routeDetailOf(id)
}

// publish needs a driver, a vehicle, one stop and no hard violation, then writes one message
// per order.
func (c *Ctx) publish(r routeRow) error {
	p, err := recomputeRoute(c.db, r.ID, c.now())
	if err != nil {
		return err
	}
	var missing []string
	if r.DriverID == nil {
		missing = append(missing, "a driver")
	}
	if r.VehicleID == nil {
		missing = append(missing, "a vehicle")
	}
	if len(p.Stops) == 0 {
		missing = append(missing, "at least one stop")
	}
	if len(missing) > 0 {
		list := strings.Join(missing, ", ")
		return apiError(409, "notFeasible", "Route "+r.Code+" needs "+list+" before it can be published.",
			"Rute "+r.Code+" trenger "+list+" før den kan publiseres.")
	}
	if p.Hard > 0 {
		return notFeasible(r.Code, p)
	}
	if _, err := c.db.Exec("UPDATE routes SET published_at=? WHERE id=?", stamp(c.now()), r.ID); err != nil {
		return err
	}
	if err := notifyRoutePublished(c.db, r.ID, c.now()); err != nil {
		return err
	}
	for _, s := range p.Stops {
		if err := recordMessage(c.db, s.OrderID, "planned", c.now(), "routePublished", msgArgs{EstimateMin: -1}); err != nil {
			return err
		}
	}
	return nil
}

// startLoading needs a free loading bay and the driver's shift of the day confirmed.
func (c *Ctx) startLoading(r routeRow) error {
	var bays, used int
	if err := c.db.QueryRow("SELECT loading_bays FROM depots WHERE id=?", r.DepotID).Scan(&bays); err != nil {
		return err
	}
	if err := c.db.QueryRow("SELECT COUNT(*) FROM routes WHERE depot_id=? AND planned_on=? AND status='loading' AND id<>?", r.DepotID, r.PlannedOn, r.ID).Scan(&used); err != nil {
		return err
	}
	if used >= bays {
		return apiError(409, "baysFull", fmt.Sprintf("All %d loading bays are in use.", bays), fmt.Sprintf("Alle %d lasteplassene er i bruk.", bays))
	}
	if r.ShiftStatus == nil || *r.ShiftStatus != "confirmed" {
		return apiError(409, "shiftNotConfirmed", "The driver's shift for this day is not confirmed.", "Sjåførens skift for dagen er ikke bekreftet.")
	}
	rows, err := c.db.Query("SELECT id FROM orders WHERE route_id=? AND status='planned'", r.ID)
	if err != nil {
		return err
	}
	var ids []int64
	for rows.Next() {
		var id int64
		if err := rows.Scan(&id); err != nil {
			rows.Close()
			return err
		}
		ids = append(ids, id)
	}
	rows.Close()
	now := stamp(c.now())
	for _, id := range ids {
		if _, err := c.db.Exec("UPDATE orders SET status='dispatched',version=version+1,updated_at=? WHERE id=?", now, id); err != nil {
			return err
		}
		if err := c.orderEvent(id, 0, "dispatched", "Route "+r.Code+" is being loaded"); err != nil {
			return err
		}
	}
	return nil
}

// sendOut moves the route out: only on its own day or later, orders go out, each recipient
// gets the outForDelivery message with the estimate.
func (c *Ctx) sendOut(r routeRow) error {
	if r.PlannedOn > c.s.today() {
		return wrongState("Route "+r.Code+" runs on "+r.PlannedOn+" and cannot leave before that day.", "Rute "+r.Code+" kjører "+r.PlannedOn+" og kan ikke forlate depotet før den dagen.")
	}
	now := stamp(c.now())
	if _, err := c.db.Exec("UPDATE routes SET started_at=? WHERE id=?", now, r.ID); err != nil {
		return err
	}
	rows, err := c.db.Query("SELECT order_id,planned_arrival_at FROM stops WHERE route_id=? AND status='pending' ORDER BY seq", r.ID)
	if err != nil {
		return err
	}
	type est struct {
		order int64
		min   int
	}
	var list []est
	for rows.Next() {
		var e est
		var at string
		if err := rows.Scan(&e.order, &at); err != nil {
			rows.Close()
			return err
		}
		e.min = -1
		if at != "" {
			e.min = localMinOn(r.PlannedOn, at)
		}
		list = append(list, e)
	}
	rows.Close()
	for _, e := range list {
		if _, err := c.db.Exec("UPDATE orders SET status='out',version=version+1,updated_at=? WHERE id=? AND status='dispatched'", now, e.order); err != nil {
			return err
		}
		if err := c.orderEvent(e.order, 0, "out", "Route "+r.Code+" left the depot"); err != nil {
			return err
		}
		if err := recordMessage(c.db, e.order, "outForDelivery", c.now(), "routeOut", msgArgs{EstimateMin: e.min}); err != nil {
			return err
		}
	}
	return nil
}

// cancelRoute removes the stops and sends the orders back to new.
func (c *Ctx) cancelRoute(r routeRow) error {
	cur, err := activeStops(c.db, r.ID)
	if err != nil {
		return err
	}
	for _, s := range cur {
		if err := c.takeOff(r, s); err != nil {
			return err
		}
	}
	return nil
}
