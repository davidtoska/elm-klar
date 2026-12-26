package main

import (
	"database/sql"
	"encoding/json"
	"fmt"
	"strconv"
	"strings"
	"time"
)

// The stop sequence of a route (plan sections 3 and 5.1): PUT stops takes the whole sequence,
// insert and remove are one-order forms of it, preview computes without writing. Every write
// recomputes the route with computeSchedule (plan.go) in the same transaction.

// optID is a JSON number that may be absent (Set false), null (ID nil) or a value.
type optID struct {
	Set bool
	ID  *int64
}

func (o *optID) UnmarshalJSON(b []byte) error {
	o.Set = true
	if string(b) == "null" {
		o.ID = nil
		return nil
	}
	var n int64
	if err := json.Unmarshal(b, &n); err != nil {
		return err
	}
	o.ID = &n
	return nil
}

func wrongState(en, nb string) error { return apiError(409, "wrongState", en, nb) }

// notFeasible is the 409 of a route with hard violations; the message has the
// rules in words, and the violations with their codes travel as `current`.
func notFeasible(code string, p Plan) error {
	var names []string
	for _, v := range p.Violations {
		if v.Hard && !contains(names, v.Code) {
			names = append(names, v.Code)
		}
	}
	en, nb := make([]string, len(names)), make([]string, len(names))
	for i, name := range names {
		en[i], nb[i] = ruleTexts[name][0], ruleTexts[name][1]
	}
	e := apiError(409, "notFeasible", "Route "+code+" breaks hard rules: "+strings.Join(en, ", ")+".", "Rute "+code+" bryter harde regler: "+strings.Join(nb, ", ")+".")
	e.Current = p.Violations
	return e
}

func (c *Ctx) loadRoute(id int64) (routeRow, error) {
	r, err := scanRoute(c.db.QueryRow("SELECT "+routeColumns+" FROM "+routeFrom+" WHERE r.id=?", id))
	if err == sql.ErrNoRows {
		return r, notFound()
	}
	return r, err
}

// checkVersion is the optimistic check of COMMON 1.10: header and sequence share one version.
func checkVersion(r routeRow, version int) error {
	if version < 1 {
		return fieldProblem("version", "Send the version you loaded.", "Send med versjonen du lastet.")
	}
	if version != r.Version {
		return conflictWith("Someone else changed route "+r.Code+". Load the latest and try again.",
			"Noen andre har endret rute "+r.Code+". Last inn siste versjon og prøv igjen.", r)
	}
	return nil
}

func (c *Ctx) orderEvent(orderID, stopID int64, kind, detail string) error {
	_, err := c.db.Exec("INSERT INTO order_events(order_id,stop_id,at,kind,actor,detail) VALUES(?,?,?,?,?,?)",
		orderID, nullable(stopID), stamp(c.now()), kind, c.u.Name, detail)
	return err
}

// orderStateOnRoute is the order state an order takes on a route in a status.
func orderStateOnRoute(routeStatus string) string {
	switch routeStatus {
	case "loading":
		return "dispatched"
	case "out":
		return "out"
	}
	return "planned"
}

type seqStop struct {
	ID, OrderID    int64
	Status, Number string
}

// activeStops are the stops of a route that are on it (not skipped), in sequence.
func activeStops(db querier, routeID int64) ([]seqStop, error) {
	rows, err := db.Query(`SELECT s.id,s.order_id,s.status,o.number FROM stops s JOIN orders o ON o.id=s.order_id
		WHERE s.route_id=? AND s.status<>'skipped' ORDER BY s.seq,s.id`, routeID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []seqStop
	for rows.Next() {
		var s seqStop
		if err := rows.Scan(&s.ID, &s.OrderID, &s.Status, &s.Number); err != nil {
			return nil, err
		}
		out = append(out, s)
	}
	return out, rows.Err()
}

// takeOff removes a pending stop. On a route that is out the row stays as skipped and the order
// gets a new attempt; otherwise the row is deleted. The order goes back to new either way.
func (c *Ctx) takeOff(r routeRow, s seqStop) error {
	now := stamp(c.now())
	if err := resolveLateRisk(c.db, s.ID, "moveStop", c.now()); err != nil {
		return err
	}
	if r.Status == "out" {
		if _, err := c.db.Exec("UPDATE stops SET status='skipped',version=version+1,updated_at=? WHERE id=?", now, s.ID); err != nil {
			return err
		}
		if _, err := c.db.Exec("UPDATE orders SET status='new',attempts=attempts+1,route_id=NULL,version=version+1,updated_at=? WHERE id=?", now, s.OrderID); err != nil {
			return err
		}
		return c.orderEvent(s.OrderID, s.ID, "skipped", "Taken off route "+r.Code)
	}
	if _, err := c.db.Exec("UPDATE exceptions SET stop_id=NULL WHERE stop_id=?", s.ID); err != nil {
		return err
	}
	if _, err := c.db.Exec("DELETE FROM stops WHERE id=?", s.ID); err != nil {
		return err
	}
	if _, err := c.db.Exec("UPDATE orders SET status='new',route_id=NULL,version=version+1,updated_at=? WHERE id=?", now, s.OrderID); err != nil {
		return err
	}
	return c.orderEvent(s.OrderID, 0, "unplanned", "Taken off route "+r.Code)
}

func orderProblem(field, number, en, nb string) error {
	return fieldProblem(field, "Order "+number+" "+en, "Ordre "+number+" "+nb)
}

// putOn puts an order on the route as a new pending stop and answers the stop's id.
func (c *Ctx) putOn(r routeRow, orderID int64) (int64, error) {
	var number, status, dueOn, service string
	var depot, customer, area int64
	var attempts int
	var other sql.NullString
	err := c.db.QueryRow(`SELECT o.number,o.status,o.depot_id,o.due_on,o.service,o.attempts,o.customer_id,a.area_id,r2.code
		FROM orders o JOIN addresses a ON a.id=o.address_id LEFT JOIN routes r2 ON r2.id=o.route_id WHERE o.id=?`, orderID).
		Scan(&number, &status, &depot, &dueOn, &service, &attempts, &customer, &area, &other)
	if err == sql.ErrNoRows {
		return 0, fieldProblem("orderIds", "There is no order "+strconv.FormatInt(orderID, 10)+".", "Det finnes ingen ordre "+strconv.FormatInt(orderID, 10)+".")
	}
	if err != nil {
		return 0, err
	}
	switch status {
	case "new":
	case "planned":
		return 0, orderProblem("orderIds", number, "is already on route "+other.String+".", "ligger allerede på rute "+other.String+".")
	case "dispatched", "out":
		return 0, apiError(409, "orderLocked", "Order "+number+" is on route "+other.String+", which has been dispatched.",
			"Ordre "+number+" ligger på rute "+other.String+", som er sendt ut.")
	default:
		return 0, orderProblem("orderIds", number, "cannot be planned: it is "+status+".", "kan ikke planlegges: den er "+status+".")
	}
	if depot != r.DepotID {
		return 0, orderProblem("orderIds", number, "belongs to another depot than route "+r.Code+".", "tilhører et annet depot enn rute "+r.Code+".")
	}
	if dueOn != r.PlannedOn {
		return 0, orderProblem("orderIds", number, "is due "+dueOn+", route "+r.Code+" runs "+r.PlannedOn+".", "skal leveres "+dueOn+", rute "+r.Code+" kjører "+r.PlannedOn+".")
	}
	if service != "pickup" && r.Status == "out" && !c.handover {
		return 0, orderProblem("orderIds", number, "is a delivery and route "+r.Code+" has left the depot: the goods must be on board.",
			"er en levering og rute "+r.Code+" har forlatt depotet: varene må være lastet.")
	}
	var taken int
	if err := c.db.QueryRow("SELECT COUNT(*) FROM stops WHERE order_id=? AND attempt=?", orderID, attempts).Scan(&taken); err != nil {
		return 0, err
	}
	if taken > 0 {
		return 0, orderProblem("orderIds", number, "already has a stop for attempt "+strconv.Itoa(attempts)+".", "har allerede et stopp for forsøk "+strconv.Itoa(attempts)+".")
	}
	now := stamp(c.now())
	var driver any
	if r.DriverID != nil {
		driver = *r.DriverID
	}
	res, err := c.db.Exec(`INSERT INTO stops(route_id,order_id,attempt,seq,status,day,depot_id,customer_id,driver_id,area_id,created_at,updated_at)
		VALUES(?,?,?,0,'pending',?,?,?,?,?,?,?)`, r.ID, orderID, attempts, r.PlannedOn, r.DepotID, customer, driver, area, now, now)
	if err != nil {
		return 0, err
	}
	stopID, _ := res.LastInsertId()
	if _, err := c.db.Exec("UPDATE orders SET status=?,route_id=?,version=version+1,updated_at=? WHERE id=?", orderStateOnRoute(r.Status), r.ID, now, orderID); err != nil {
		return 0, err
	}
	return stopID, c.orderEvent(orderID, stopID, "planned", "Put on route "+r.Code)
}

// setSequence makes orderIDs the stop sequence of the route: stops of orders that are not in
// the list are taken off, orders that are not on the route are put on, recorded stops keep
// their place at the front. It does not recompute; saveRoute does.
func (c *Ctx) setSequence(r routeRow, orderIDs []int64) error {
	if !contains([]string{"draft", "published", "loading", "out"}, r.Status) {
		return wrongState("Route "+r.Code+" is "+r.Status+": its stops can no longer change.", "Rute "+r.Code+" er "+r.Status+": stoppene kan ikke lenger endres.")
	}
	if err := c.keepSeen(r); err != nil {
		return err
	}
	cur, err := activeStops(c.db, r.ID)
	if err != nil {
		return err
	}
	listed := map[int64]bool{}
	for _, id := range orderIDs {
		if listed[id] {
			return fieldProblem("orderIds", "An order is listed twice.", "En ordre er oppført to ganger.")
		}
		listed[id] = true
	}
	onRoute := map[int64]seqStop{}
	recorded := 0
	for _, s := range cur {
		onRoute[s.OrderID] = s
		if s.Status != "pending" {
			if recorded >= len(orderIDs) || orderIDs[recorded] != s.OrderID {
				return orderProblem("orderIds", s.Number, "is already recorded and keeps its place.", "er allerede registrert og beholder plassen.")
			}
			recorded++
		}
	}
	for _, s := range cur {
		if !listed[s.OrderID] {
			if s.Status != "pending" {
				return orderProblem("orderIds", s.Number, "is already recorded and cannot be taken off.", "er allerede registrert og kan ikke tas av.")
			}
			if err := c.takeOff(r, s); err != nil {
				return err
			}
		}
	}
	stopIDs := make([]int64, 0, len(orderIDs))
	for _, id := range orderIDs {
		if s, ok := onRoute[id]; ok {
			stopIDs = append(stopIDs, s.ID)
			continue
		}
		stopID, err := c.putOn(r, id)
		if err != nil {
			return err
		}
		stopIDs = append(stopIDs, stopID)
	}
	return resequence(c.db, r.ID, stopIDs)
}

// resequence numbers the given stops 1..n and the skipped rows after them, so seq has no gaps.
func resequence(db querier, routeID int64, stopIDs []int64) error {
	for i, id := range stopIDs {
		if _, err := db.Exec("UPDATE stops SET seq=? WHERE id=?", i+1, id); err != nil {
			return err
		}
	}
	rows, err := db.Query("SELECT id FROM stops WHERE route_id=? AND status='skipped' ORDER BY id", routeID)
	if err != nil {
		return err
	}
	var skipped []int64
	for rows.Next() {
		var id int64
		if err := rows.Scan(&id); err != nil {
			rows.Close()
			return err
		}
		skipped = append(skipped, id)
	}
	rows.Close()
	for i, id := range skipped {
		if _, err := db.Exec("UPDATE stops SET seq=? WHERE id=?", len(stopIDs)+i+1, id); err != nil {
			return err
		}
	}
	return nil
}

// recomputeRoute stores the computed schedule of a route: leg and times on every stop, the
// totals and the violation counts on the route.
func recomputeRoute(db querier, routeID int64, now time.Time) (Plan, error) {
	in, err := loadPlanInput(db, routeID)
	if err != nil {
		return Plan{}, err
	}
	p := computeSchedule(in)
	var status, departs string
	if err := db.QueryRow("SELECT status,departs_at FROM routes WHERE id=?", routeID).Scan(&status, &departs); err != nil {
		return p, err
	}
	for _, s := range p.Stops {
		arrive, depart := stamp(localInstant(in.Day, s.Arrive)), stamp(localInstant(in.Day, s.Depart))
		if _, err := db.Exec("UPDATE stops SET leg_m=?,leg_drive_min=?,planned_arrival_at=?,planned_departure_at=? WHERE id=?", s.LegM, s.LegMin, arrive, depart, s.StopID); err != nil {
			return p, err
		}
		if s.Status == "pending" {
			if _, err := db.Exec("UPDATE stops SET eta_at=planned_arrival_at WHERE id=? AND (eta_at='' OR ?<>'out')", s.StopID, status); err != nil {
				return p, err
			}
		}
	}
	if departs == "" {
		departs = stamp(localInstant(in.Day, p.Depart))
	}
	if _, err := db.Exec(`UPDATE routes SET departs_at=?,planned_end_at=?,planned_km_x10=?,planned_drive_min=?,planned_service_min=?,planned_wait_min=?,
		planned_break_min=?,peak_g=?,peak_l=?,hard_violations=?,
		late_stops=CASE WHEN status IN ('draft','published','loading') THEN ? ELSE late_stops END,
		stops_total=(SELECT COUNT(*) FROM stops WHERE route_id=routes.id),
		stops_done=(SELECT COUNT(*) FROM stops WHERE route_id=routes.id AND status NOT IN ('pending','arrived')),updated_at=? WHERE id=?`,
		departs, stamp(localInstant(in.Day, p.Return)), (p.KmM+50)/100, p.DriveMin, p.ServiceMin, p.WaitMin, p.BreakMin, p.PeakG, p.PeakL, p.Hard,
		p.LateStops, stamp(now), routeID); err != nil {
		return p, err
	}
	return p, nil
}

// saveRoute ends a write: bump the version, recompute, refuse hard violations beyond draft
// (the invariant of plan section 3), bring the shift's vehicle in line, and refresh the day's
// statistics.
func (c *Ctx) saveRoute(r routeRow) (Plan, error) {
	if _, err := c.db.Exec("UPDATE routes SET version=version+1 WHERE id=?", r.ID); err != nil {
		return Plan{}, err
	}
	p, err := recomputeRoute(c.db, r.ID, c.now())
	if err != nil {
		return p, err
	}
	if r.Status != "draft" && p.Hard > 0 {
		return p, notFeasible(r.Code, p)
	}
	if err := c.followRoute(r.ID); err != nil {
		return p, err
	}
	return p, recomputeStats(c.db, r.PlannedOn, r.DepotID)
}

func (c *Ctx) planRoute(id int64) (routeRow, error) {
	r, err := c.loadRoute(id)
	if err != nil {
		return r, err
	}
	return r, c.requireDepot(r.DepotID)
}

type sequenceIn struct {
	Version  int     `json:"version"`
	OrderIDs []int64 `json:"orderIds"`
}

// routeStops is PUT /api/routes/{id}/stops.
func (s *Server) routeStops(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	var in sequenceIn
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
	if err := c.setSequence(r, in.OrderIDs); err != nil {
		return nil, err
	}
	if _, err := c.saveRoute(r); err != nil {
		return nil, err
	}
	c.audit("route.stops", "route", id, "Changed the stops of route "+r.Code, map[string]any{"orderIds": in.OrderIDs})
	return c.routeDetailOf(id)
}

func routeTotal(p Plan) int { return p.DriveMin + p.ServiceMin + p.WaitMin + p.BreakMin }

// stopInsert is POST /api/routes/{id}/stops/insert. Without `position` the order goes last
// (the best position arrives with F12).
func (s *Server) stopInsert(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	var in struct {
		Version  int   `json:"version"`
		OrderID  int64 `json:"orderId"`
		Position *int  `json:"position"`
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
	cur, err := activeStops(c.db, id)
	if err != nil {
		return nil, err
	}
	recorded := 0
	ids := make([]int64, 0, len(cur)+1)
	for _, st := range cur {
		ids = append(ids, st.OrderID)
		if st.Status != "pending" {
			recorded++
		}
	}
	pos := len(ids) + 1
	if in.Position != nil {
		pos = *in.Position
	} else {
		add, err := loadPlanStop(c.db, id, in.OrderID)
		if err == sql.ErrNoRows {
			return nil, fieldProblem("orderId", "There is no such order.", "Ordren finnes ikke.")
		}
		if err != nil {
			return nil, err
		}
		cur, err := loadPlanInput(c.db, id)
		if err != nil {
			return nil, err
		}
		pos = insertBest(cur, add)
	}
	if pos < recorded+1 || pos > len(ids)+1 {
		return nil, fieldProblem("position", fmt.Sprintf("Use a position from %d to %d.", recorded+1, len(ids)+1), fmt.Sprintf("Bruk en plass fra %d til %d.", recorded+1, len(ids)+1))
	}
	before, err := loadPlanInput(c.db, id)
	if err != nil {
		return nil, err
	}
	was := computeSchedule(before)
	next := append(append(append([]int64{}, ids[:pos-1]...), in.OrderID), ids[pos-1:]...)
	if err := c.setSequence(r, next); err != nil {
		return nil, err
	}
	p, err := c.saveRoute(r)
	if err != nil {
		return nil, err
	}
	c.audit("route.stops", "route", id, "Put an order on route "+r.Code, map[string]any{"orderIds": next})
	detail, err := c.routeDetailOf(id)
	if err != nil {
		return nil, err
	}
	return map[string]any{"route": detail, "position": pos, "addedMin": routeTotal(p) - routeTotal(was), "lateStops": p.LateStops}, nil
}

// stopRemove is POST /api/routes/{id}/stops/remove.
func (s *Server) stopRemove(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	var in struct {
		Version int   `json:"version"`
		OrderID int64 `json:"orderId"`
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
	cur, err := activeStops(c.db, id)
	if err != nil {
		return nil, err
	}
	var next []int64
	found := false
	for _, st := range cur {
		if st.OrderID == in.OrderID {
			found = true
			continue
		}
		next = append(next, st.OrderID)
	}
	if !found {
		return nil, fieldProblem("orderId", "That order is not on this route.", "Den ordren ligger ikke på denne ruten.")
	}
	if err := c.setSequence(r, next); err != nil {
		return nil, err
	}
	if _, err := c.saveRoute(r); err != nil {
		return nil, err
	}
	c.audit("route.stops", "route", id, "Took an order off route "+r.Code, map[string]any{"orderId": in.OrderID})
	return c.routeDetailOf(id)
}

// routePreview is GET /api/routes/{id}/preview?orders=1,2&driver=3&vehicle=4: the plan of a
// sequence and a crew, nothing written. Missing parameters mean what is stored.
func (s *Server) routePreview(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	h, err := loadRouteHeader(c.db, id)
	if err == sql.ErrNoRows {
		return nil, notFound()
	}
	if err != nil {
		return nil, err
	}
	q := c.r.URL.Query()
	if q.Has("moveTo") {
		return s.movePreview(c, id, q.Get("moveTo"), q.Get("moved"))
	}
	var orderIDs []int64
	if q.Has("orders") {
		for _, part := range splitList(q.Get("orders")) {
			n, err := strconv.ParseInt(part, 10, 64)
			if err != nil || n < 1 {
				return nil, fieldProblem("orders", "Use a comma separated list of order ids.", "Bruk en kommaseparert liste med ordre-id-er.")
			}
			orderIDs = append(orderIDs, n)
		}
	} else {
		cur, err := activeStops(c.db, id)
		if err != nil {
			return nil, err
		}
		for _, st := range cur {
			orderIDs = append(orderIDs, st.OrderID)
		}
	}
	for _, f := range []struct {
		param string
		into  *sql.NullInt64
	}{{"driver", &h.Driver}, {"vehicle", &h.Vehicle}} {
		if !q.Has(f.param) {
			continue
		}
		if q.Get(f.param) == "" || q.Get(f.param) == "none" {
			*f.into = sql.NullInt64{}
			continue
		}
		n, err := strconv.ParseInt(q.Get(f.param), 10, 64)
		if err != nil || n < 1 {
			return nil, fieldProblem(f.param, "Use an id.", "Bruk en id.")
		}
		*f.into = sql.NullInt64{Int64: n, Valid: true}
	}
	var stops []PlanStop
	for _, oid := range orderIDs {
		var s PlanStop
		err := c.db.QueryRow(`SELECT o.id,o.number,o.customer_name,o.service,a.x_m,a.y_m,COALESCE(a.service_min,0),o.weight_g,o.volume_l,o.window_from_min,o.window_to_min,
			o.cooled,o.needs_tail_lift,COALESCE((SELECT st.id FROM stops st WHERE st.order_id=o.id AND st.route_id=? AND st.status<>'skipped'),0),
			COALESCE((SELECT st.status FROM stops st WHERE st.order_id=o.id AND st.route_id=? AND st.status<>'skipped'),'pending')
			FROM orders o JOIN addresses a ON a.id=o.address_id WHERE o.id=?`, id, id, oid).
			Scan(&s.OrderID, &s.Number, &s.Customer, &s.Service, &s.At.X, &s.At.Y, &s.ServiceMin, &s.WeightG, &s.VolumeL, &s.WindowFrom, &s.WindowTo,
				&s.Cooled, &s.TailLift, &s.StopID, &s.Status)
		if err == sql.ErrNoRows {
			return nil, fieldProblem("orders", "There is no order "+strconv.FormatInt(oid, 10)+".", "Det finnes ingen ordre "+strconv.FormatInt(oid, 10)+".")
		}
		if err != nil {
			return nil, err
		}
		stops = append(stops, s)
	}
	in, err := planInputFor(c.db, h, stops)
	if err != nil {
		return nil, err
	}
	ext, err := extentKm(c.db, id)
	if err != nil {
		return nil, err
	}
	return computeSchedule(in).answer(in.Day, ext), nil
}
