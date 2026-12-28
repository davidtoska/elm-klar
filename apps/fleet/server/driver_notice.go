package main

import (
	"encoding/json"
	"strings"
)

// The driver and dispatch while a route is out (D2): the driver reports a problem, and is told
// when dispatch changes the stops or the vehicle, until the driver has seen it.

const noticeSQL = `
ALTER TABLE routes ADD COLUMN driver_seen TEXT NOT NULL DEFAULT '';
`

// seenRoute is what the driver last saw of a route that dispatch has changed since. The column
// routes.driver_seen holds it only while there is something unseen; it is empty otherwise.
type seenRoute struct {
	Orders    []int64 `json:"orders"`
	VehicleID int64   `json:"vehicleId"`
}

// routeChange is one line of "your route changed".
type routeChange struct {
	Kind        string `json:"kind"` // added, removed, moved, vehicle
	OrderNumber string `json:"orderNumber"`
	Name        string `json:"name"` // the recipient, or the new plate
	Seq         int    `json:"seq"`
	Before      int    `json:"before"`
}

func activeOrders(db querier, routeID int64) ([]int64, error) {
	stops, err := activeStops(db, routeID)
	ids := make([]int64, 0, len(stops))
	for _, s := range stops {
		ids = append(ids, s.OrderID)
	}
	return ids, err
}

// keepSeen stores the route as the driver knows it, before the first change after that.
func (c *Ctx) keepSeen(r routeRow) error {
	if r.Status != "out" {
		return nil
	}
	orders, err := activeOrders(c.db, r.ID)
	if err != nil {
		return err
	}
	seen := seenRoute{Orders: orders}
	if r.VehicleID != nil {
		seen.VehicleID = *r.VehicleID
	}
	raw, _ := json.Marshal(seen)
	_, err = c.db.Exec("UPDATE routes SET driver_seen=? WHERE id=? AND driver_seen=''", string(raw), r.ID)
	return err
}

// unseenChanges are the differences between the route as the driver last saw it and as it is.
func unseenChanges(db querier, routeID int64) ([]routeChange, error) {
	out := []routeChange{}
	var raw, status, plate string
	var vehicle int64
	if err := db.QueryRow(`SELECT r.driver_seen,r.status,COALESCE(r.vehicle_id,0),COALESCE(v.plate,'') FROM routes r LEFT JOIN vehicles v ON v.id=r.vehicle_id WHERE r.id=?`, routeID).
		Scan(&raw, &status, &vehicle, &plate); err != nil || raw == "" || status != "out" {
		return out, err
	}
	var seen seenRoute
	if err := json.Unmarshal([]byte(raw), &seen); err != nil {
		return out, err
	}
	now, err := activeOrders(db, routeID)
	if err != nil {
		return out, err
	}
	if vehicle != seen.VehicleID {
		out = append(out, routeChange{Kind: "vehicle", Name: plate})
	}
	before, after := positions(seen.Orders), positions(now)
	add := func(kind string, order int64) error {
		ch := routeChange{Kind: kind, Seq: after[order], Before: before[order]}
		if err := db.QueryRow("SELECT number,recipient_name FROM orders WHERE id=?", order).Scan(&ch.OrderNumber, &ch.Name); err != nil {
			return err
		}
		out = append(out, ch)
		return nil
	}
	var kept, order []int64
	for _, id := range seen.Orders {
		if after[id] == 0 {
			if err := add("removed", id); err != nil {
				return out, err
			}
			continue
		}
		kept = append(kept, id)
	}
	for _, id := range now {
		if before[id] == 0 {
			if err := add("added", id); err != nil {
				return out, err
			}
			continue
		}
		order = append(order, id)
	}
	stays := longestCommon(kept, order)
	for _, id := range order {
		if !stays[id] {
			if err := add("moved", id); err != nil {
				return out, err
			}
		}
	}
	return out, nil
}

// positions gives each id its place, from 1.
func positions(ids []int64) map[int64]int {
	out := make(map[int64]int, len(ids))
	for i, id := range ids {
		out[id] = i + 1
	}
	return out
}

// longestCommon are the ids that keep their order between two arrangements of the same ids, as
// many as possible: the others are the ones that moved.
func longestCommon(a, b []int64) map[int64]bool {
	n, m := len(a), len(b)
	length := make([][]int, n+1)
	for i := range length {
		length[i] = make([]int, m+1)
	}
	for i := n - 1; i >= 0; i-- {
		for j := m - 1; j >= 0; j-- {
			if a[i] == b[j] {
				length[i][j] = length[i+1][j+1] + 1
			} else {
				length[i][j] = max(length[i+1][j], length[i][j+1])
			}
		}
	}
	out := map[int64]bool{}
	for i, j := 0, 0; i < n && j < m; {
		switch {
		case a[i] == b[j]:
			out[a[i]] = true
			i, j = i+1, j+1
		case length[i+1][j] >= length[i][j+1]:
			i++
		default:
			j++
		}
	}
	return out
}

// myRouteSeen is POST /api/my/route/seen { version }: the driver has read the changes of the
// version on the screen. A route changed again since then is refused, so nothing is missed.
func (s *Server) myRouteSeen(c *Ctx) (any, error) {
	var in struct {
		Version int `json:"version"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	r, err := c.checkedRoute()
	if err != nil {
		return nil, err
	}
	if err := checkVersion(r, in.Version); err != nil {
		return nil, err
	}
	var seen bool
	if err := c.db.QueryRow("SELECT driver_seen='' AND driver_seen_version=? FROM routes WHERE id=?", r.Version, r.ID).Scan(&seen); err != nil {
		return nil, err
	}
	if seen {
		return c.asItIs(map[string]any{"version": r.Version}, nil)
	}
	if _, err := c.db.Exec("UPDATE routes SET driver_seen='',driver_seen_version=? WHERE id=?", r.Version, r.ID); err != nil {
		return nil, err
	}
	c.audit("route.seen", "route", r.ID, "Saw the changes of route "+r.Code, nil)
	return map[string]any{"version": r.Version}, nil
}

var problemKinds = map[string][2]string{
	"breakdown":      {"Breakdown", "Havari"},
	"accident":       {"Accident", "Ulykke"},
	"cannotContinue": {"Cannot continue", "Kan ikke fortsette"},
}

// routeProblem is POST /api/my/route/problem and /api/routes/{id}/problem { kind, note }: a route
// that is out cannot go on. It opens (or adds to) the vehicleBreakdown exception.
func (s *Server) routeProblem(c *Ctx) (any, error) {
	var in struct {
		Kind string `json:"kind"`
		Note string `json:"note"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	r, err := c.checkedRoute()
	if err != nil {
		return nil, err
	}
	in.Note = strings.TrimSpace(in.Note)
	var p problems
	label, known := problemKinds[in.Kind]
	if !known {
		p.add("kind", "Choose what has happened.", "Velg hva som har skjedd.")
	}
	if in.Kind == "cannotContinue" && in.Note == "" {
		p.add("note", "Write why you cannot continue.", "Skriv hvorfor du ikke kan fortsette.")
	}
	tooLong(&p, "note", in.Note, 500)
	if len(p) > 0 {
		return nil, validation(p...)
	}
	if r.Status != "out" || r.VehicleID == nil {
		return nil, wrongState("Route "+r.Code+" is "+r.Status+": a problem is reported on a route that is out.",
			"Rute "+r.Code+" er "+r.Status+": et problem meldes på en rute som er ute.")
	}
	note := c.Say(label[0], label[1])
	if in.Note != "" {
		note += ": " + in.Note
	}
	if err := c.breakdown(r, note); err != nil {
		return nil, err
	}
	c.audit("route.problem", "route", r.ID, "Reported a problem on route "+r.Code, map[string]any{"kind": in.Kind, "note": in.Note})
	c.Status = 201
	number, err := openBreakdown(c.db, r.ID)
	return map[string]any{"exception": number}, err
}

// openBreakdown is the number of the unresolved breakdown of a route, or "".
func openBreakdown(db querier, routeID int64) (string, error) {
	var number string
	err := db.QueryRow("SELECT COALESCE(MAX(number),'') FROM exceptions WHERE kind='vehicleBreakdown' AND route_id=? AND status<>'resolved'", routeID).Scan(&number)
	return number, err
}

// remainingStop is a stop that a rescue hands over.
type remainingStop struct {
	OrderID   int64  `json:"orderId"`
	Number    string `json:"orderNumber"`
	Seq       int    `json:"seq"`
	Recipient string `json:"recipient"`
	WeightG   int    `json:"weightG"`
	Cooled    bool   `json:"cooled"`
	RouteID   *int64 `json:"routeId"` // the route the engine would give it to, nil when none can take it
}

func remainingStops(db querier, routeID int64) ([]remainingStop, error) {
	out := []remainingStop{}
	rows, err := db.Query(`SELECT o.id,o.number,s.seq,o.recipient_name,o.weight_g,o.cooled FROM stops s JOIN orders o ON o.id=s.order_id
		WHERE s.route_id=? AND s.status='pending' ORDER BY s.seq`, routeID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var s remainingStop
		if err := rows.Scan(&s.OrderID, &s.Number, &s.Seq, &s.Recipient, &s.WeightG, &s.Cooled); err != nil {
			return nil, err
		}
		out = append(out, s)
	}
	return out, rows.Err()
}

type rescueMove struct {
	RouteID  int64   `json:"routeId"`
	OrderIDs []int64 `json:"orderIds"`
}

// resolveRescue hands every remaining stop of the route over to one or more other routes of the
// day, or back to the depot (route 0: the order is new again and waits in the day plan). The vehicles meet, so a route that is out may take deliveries too. Each target is checked
// by the engine; one that would break a hard rule refuses the whole rescue.
func (c *Ctx) resolveRescue(e excRecord, in resolveIn) error {
	if e.RouteID == nil {
		return wrongState("Exception "+e.Number+" has no route.", "Avvik "+e.Number+" har ingen rute.")
	}
	left, err := remainingStops(c.db, *e.RouteID)
	if err != nil {
		return err
	}
	if len(left) == 0 {
		return wrongState("The route has no stops left to hand over.", "Ruten har ingen stopp igjen å overføre.")
	}
	given := map[int64]bool{}
	for _, m := range in.Moves {
		for _, id := range m.OrderIDs {
			if given[id] {
				return fieldProblem("moves", "An order is listed twice.", "En ordre er oppført to ganger.")
			}
			given[id] = true
		}
	}
	for _, s := range left {
		if !given[s.OrderID] {
			return fieldProblem("moves", "Choose a route for order "+s.Number+".", "Velg en rute for ordre "+s.Number+".")
		}
	}
	if _, err := c.db.Exec(`UPDATE exceptions SET status='resolved',resolution='moveStop',resolved_at=?,resolved_by=?,version=version+1,updated_at=?
		WHERE kind='lateRisk' AND status<>'resolved' AND stop_id IN (SELECT id FROM stops WHERE route_id=? AND status='pending')`,
		stamp(c.now()), c.u.Name, stamp(c.now()), *e.RouteID); err != nil {
		return err
	}
	c.handover = true
	defer func() { c.handover = false }()
	for _, m := range in.Moves {
		if len(m.OrderIDs) == 0 {
			continue
		}
		src, err := c.planRoute(*e.RouteID)
		if err != nil {
			return err
		}
		if m.RouteID == 0 {
			if err := c.bringBack(src, m.OrderIDs); err != nil {
				return err
			}
			continue
		}
		tgt, err := c.loadRoute(m.RouteID)
		if err != nil {
			return fieldProblem("moves", "There is no such route.", "Ruten finnes ikke.")
		}
		if err := c.requireDepot(tgt.DepotID); err != nil {
			return err
		}
		if number, err := openBreakdown(c.db, tgt.ID); err != nil {
			return err
		} else if number != "" {
			return fieldProblem("moves", "Route "+tgt.Code+" has a breakdown itself ("+number+").", "Rute "+tgt.Code+" har selv havarert ("+number+").")
		}
		if err := c.moveStops(src, tgt, m.OrderIDs); err != nil {
			return err
		}
	}
	return nil
}

// bringBack takes stops off a route without giving them to another one.
func (c *Ctx) bringBack(r routeRow, orderIDs []int64) error {
	orders, err := activeOrders(c.db, r.ID)
	if err != nil {
		return err
	}
	gone := positions(orderIDs)
	var keep []int64
	for _, id := range orders {
		if gone[id] == 0 {
			keep = append(keep, id)
		}
	}
	if err := c.setSequence(r, keep); err != nil {
		return err
	}
	_, err = c.saveRoute(r)
	return err
}

// suggestRescue gives each remaining stop, in order, to the route that can take it with the least
// extra driving and without breaking a hard rule it kept before.
func (c *Ctx) suggestRescue(left []remainingStop, targets []excTarget) error {
	type side struct {
		id   int64
		in   PlanInput
		hard int
	}
	var sides []side
	for _, t := range targets {
		in, err := loadPlanInput(c.db, t.ID)
		if err != nil {
			return err
		}
		sides = append(sides, side{t.ID, in, computeSchedule(in).Hard})
	}
	for i := range left {
		best, bestCost := -1, 0
		var bestIn PlanInput
		for n, t := range sides {
			add, err := loadPlanStop(c.db, t.id, left[i].OrderID)
			if err != nil {
				return err
			}
			pos := insertBest(t.in, add)
			next := withStops(t.in, append(append(append([]PlanStop{}, t.in.Stops[:pos-1]...), add), t.in.Stops[pos-1:]...))
			p := computeSchedule(next)
			if p.Hard > t.hard {
				continue
			}
			if cost := p.DriveMin - computeSchedule(t.in).DriveMin; best < 0 || cost < bestCost {
				best, bestCost, bestIn = n, cost, next
			}
		}
		if best >= 0 {
			id := sides[best].id
			left[i].RouteID, sides[best].in = &id, bestIn
		}
	}
	return nil
}

// ruleTexts say what the hard rules of the engine mean, in English and Norwegian.
var ruleTexts = map[string][2]string{
	"capacityWeight":     {"too heavy for the vehicle", "for tungt for kjøretøyet"},
	"capacityVolume":     {"too large for the vehicle", "for stort for kjøretøyet"},
	"coldChain":          {"chilled goods need a refrigerated vehicle", "kjølevarer krever kjølebil"},
	"tailLift":           {"a stop needs a tail lift", "et stopp krever løftelem"},
	"licence":            {"the driver lacks the licence", "sjåføren mangler førerkortet"},
	"range":              {"too far for the battery", "for langt for batteriet"},
	"shiftLength":        {"the working day gets too long", "arbeidsdagen blir for lang"},
	"dailyDriving":       {"too much driving in a day", "for mye kjøring på en dag"},
	"weeklyDriving":      {"too much driving in a week", "for mye kjøring på en uke"},
	"depotClosed":        {"the depot is closed when the vehicle is back", "depotet er stengt når kjøretøyet er tilbake"},
	"doubleBooked":       {"the driver or the vehicle has another route", "sjåføren eller kjøretøyet har en annen rute"},
	"vehicleUnavailable": {"the vehicle is not available", "kjøretøyet er ikke tilgjengelig"},
	"driverUnavailable":  {"the driver is not available", "sjåføren er ikke tilgjengelig"},
}

// rescueTargets are the routes of the same depot and day that have a vehicle, are not finished
// and have no breakdown of their own.
func (c *Ctx) rescueTargets(from excRoute) ([]excTarget, error) {
	rows, err := c.db.Query(`SELECT r.id,r.code,r.status,v.capacity_g-r.peak_g,v.cooled FROM routes r JOIN vehicles v ON v.id=r.vehicle_id
		WHERE r.depot_id=(SELECT depot_id FROM routes WHERE id=?) AND r.planned_on=? AND r.status IN ('draft','published','loading','out') AND r.id<>?
		AND NOT EXISTS(SELECT 1 FROM exceptions x WHERE x.route_id=r.id AND x.kind='vehicleBreakdown' AND x.status<>'resolved') ORDER BY r.code`, from.ID, from.PlannedOn, from.ID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []excTarget{}
	for rows.Next() {
		var t excTarget
		if err := rows.Scan(&t.ID, &t.Code, &t.Status, &t.FreeG, &t.Cooled); err != nil {
			return nil, err
		}
		out = append(out, t)
	}
	return out, rows.Err()
}
