package main

import (
	"strconv"
)

// Moving pending stops from one route to another (plan section 5.1, Ui/MoveStops): the two-route
// preview and POST /api/routes/{id}/split share movePlan, which computes both routes before
// and after without writing.

type movedPlan struct {
	src, tgt           routeHeader
	srcBefore, srcAft  PlanInput
	tgtBefore, tgtAft  PlanInput
	srcOrders, tgtNext []int64
}

func movePlan(c *Ctx, srcID, tgtID int64, orderIDs []int64) (movedPlan, error) {
	var m movedPlan
	if srcID == tgtID {
		return m, fieldProblem("toRouteId", "Choose another route.", "Velg en annen rute.")
	}
	if len(orderIDs) == 0 {
		return m, fieldProblem("orderIds", "Choose at least one stop.", "Velg minst ett stopp.")
	}
	var err error
	if m.src, err = loadRouteHeader(c.db, srcID); err != nil {
		return m, notFound()
	}
	if m.tgt, err = loadRouteHeader(c.db, tgtID); err != nil {
		return m, fieldProblem("toRouteId", "There is no such route.", "Ruten finnes ikke.")
	}
	if m.src.DepotID != m.tgt.DepotID || m.src.Day != m.tgt.Day {
		return m, fieldProblem("toRouteId", "Route "+m.tgt.Code+" is not of the same depot and day.", "Rute "+m.tgt.Code+" er ikke fra samme depot og dag.")
	}
	if !contains([]string{"draft", "published", "loading", "out"}, m.tgt.Status) {
		return m, wrongState("Route "+m.tgt.Code+" is "+m.tgt.Status+": it cannot take stops.", "Rute "+m.tgt.Code+" er "+m.tgt.Status+": den kan ikke ta stopp.")
	}
	if m.srcBefore, err = loadPlanInput(c.db, srcID); err != nil {
		return m, err
	}
	if m.tgtBefore, err = loadPlanInput(c.db, tgtID); err != nil {
		return m, err
	}
	moving := map[int64]bool{}
	for _, id := range orderIDs {
		moving[id] = true
	}
	var keep, moved []PlanStop
	for _, s := range m.srcBefore.Stops {
		if !moving[s.OrderID] {
			keep = append(keep, s)
			continue
		}
		if s.Status != "pending" {
			return m, orderProblem("orderIds", s.Number, "is already recorded and cannot move.", "er allerede registrert og kan ikke flyttes.")
		}
		moved = append(moved, s)
		delete(moving, s.OrderID)
	}
	if len(moving) > 0 {
		return m, fieldProblem("orderIds", "An order is not a stop of this route.", "En ordre er ikke et stopp på denne ruten.")
	}
	m.srcAft = withStops(m.srcBefore, keep)
	cur := append([]PlanStop{}, m.tgtBefore.Stops...)
	for _, s := range moved {
		add, err := loadPlanStop(c.db, tgtID, s.OrderID)
		if err != nil {
			return m, err
		}
		pos := insertBest(withStops(m.tgtBefore, cur), add)
		cur = append(append(append([]PlanStop{}, cur[:pos-1]...), add), cur[pos-1:]...)
	}
	m.tgtAft = withStops(m.tgtBefore, cur)
	m.srcOrders, m.tgtNext = orderIDsOf(keep), orderIDsOf(cur)
	return m, nil
}

// movePreview is the two-route form of GET /api/routes/{id}/preview.
func (s *Server) movePreview(c *Ctx, id int64, to string, moved string) (any, error) {
	tgt, err := strconv.ParseInt(to, 10, 64)
	if err != nil || tgt < 1 {
		return nil, fieldProblem("moveTo", "Use a route id.", "Bruk en rute-id.")
	}
	var ids []int64
	for _, part := range splitList(moved) {
		n, err := strconv.ParseInt(part, 10, 64)
		if err != nil || n < 1 {
			return nil, fieldProblem("moved", "Use a comma separated list of order ids.", "Bruk en kommaseparert liste med ordre-id-er.")
		}
		ids = append(ids, n)
	}
	if _, err := c.planRoute(id); err != nil {
		return nil, err
	}
	m, err := movePlan(c, id, tgt, ids)
	if err != nil {
		return nil, err
	}
	side := func(rid int64, before, after PlanInput) (map[string]any, error) {
		ext, err := extentKm(c.db, rid)
		if err != nil {
			return nil, err
		}
		return map[string]any{"before": computeSchedule(before).answer(before.Day, ext), "after": computeSchedule(after).answer(after.Day, ext)}, nil
	}
	from, err := side(id, m.srcBefore, m.srcAft)
	if err != nil {
		return nil, err
	}
	into, err := side(tgt, m.tgtBefore, m.tgtAft)
	if err != nil {
		return nil, err
	}
	return map[string]any{"from": from, "to": into, "fromCode": m.src.Code, "toCode": m.tgt.Code}, nil
}

// moveStops moves pending stops of r to t, each at its best position, and refuses a target
// that would get a hard violation it did not have. The resolution "move the stop" uses it too.
func (c *Ctx) moveStops(r, t routeRow, orderIDs []int64) error {
	m, err := movePlan(c, r.ID, t.ID, orderIDs)
	if err != nil {
		return err
	}
	if err := c.setSequence(r, m.srcOrders); err != nil {
		return err
	}
	if _, err := c.saveRoute(r); err != nil {
		return err
	}
	if err := c.setSequence(t, m.tgtNext); err != nil {
		return err
	}
	p, err := c.saveRoute(t)
	if err != nil {
		return err
	}
	if before := computeSchedule(m.tgtBefore); p.Hard > before.Hard {
		return notFeasible(t.Code, p)
	}
	c.audit("route.split", "route", r.ID, "Moved stops from route "+r.Code+" to route "+t.Code, map[string]any{"orderIds": orderIDs, "toRouteId": t.ID})
	return nil
}

// routeSplit is POST /api/routes/{id}/split: pending stops go to another route of the same depot
// and day, each at its best position, in one transaction. A target that would get a hard
// violation it did not have refuses the whole move with the rule.
func (s *Server) routeSplit(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	var in struct {
		Version   int     `json:"version"`
		OrderIDs  []int64 `json:"orderIds"`
		ToRouteID int64   `json:"toRouteId"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	r, err := c.planRoute(id)
	if err != nil {
		return nil, err
	}
	if err := checkVersion(r, in.Version); err != nil {
		return nil, err
	}
	t, err := c.planRoute(in.ToRouteID)
	if err != nil {
		return nil, fieldProblem("toRouteId", "There is no such route.", "Ruten finnes ikke.")
	}
	if err := c.moveStops(r, t, in.OrderIDs); err != nil {
		return nil, err
	}
	from, err := c.routeDetailOf(id)
	if err != nil {
		return nil, err
	}
	to, err := c.routeDetailOf(in.ToRouteID)
	if err != nil {
		return nil, err
	}
	return map[string]any{"from": from, "to": to}, nil
}
