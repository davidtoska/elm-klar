package main

import (
	"fmt"
)

// The order state machine's moves that a person makes from the order page (plan section 3):
//
//	new | planned -> on_hold (hold), on_hold -> new (release),
//	new | planned | on_hold | failed -> cancelled (cancel),
//	failed -> new (reattempt: attempts + 1, a new date and window)
//
// An order that is out after a partial delivery may also get a new attempt: it takes the parcels and
// the cash that are left (remainder.go).
//
// Every move takes the version the page loaded and answers the order detail.

type orderActionIn struct {
	Version       int    `json:"version"`
	DueOn         string `json:"dueOn"`
	WindowFromMin int    `json:"windowFromMin"`
	WindowToMin   int    `json:"windowToMin"`
}

// actionTarget loads the order, checks the depot and the version and answers the input.
func (c *Ctx) actionTarget() (order, orderActionIn, error) {
	var in orderActionIn
	id, err := c.pathID("id")
	if err != nil {
		return order{}, in, err
	}
	if err := c.decode(&in); err != nil {
		return order{}, in, err
	}
	o, err := c.loadOrder(id)
	if err != nil {
		return o, in, err
	}
	if err := c.requireDepot(o.DepotID); err != nil {
		return o, in, err
	}
	if in.Version < 1 {
		return o, in, fieldProblem("version", "Send the version you loaded.", "Send med versjonen du lastet.")
	}
	if in.Version != o.Version {
		return o, in, conflictWith("Someone else changed order "+o.Number+". Load the latest and try again.",
			"Noen andre har endret ordre "+o.Number+". Last inn siste versjon og prøv igjen.", o)
	}
	return o, in, nil
}

func orderWrongState(o order, action string) error {
	return wrongState(fmt.Sprintf("Order %s is %s and cannot be %s.", o.Number, o.Status, action),
		fmt.Sprintf("Ordre %s er %s og kan ikke %s.", o.Number, o.Status, action))
}

// leaveRoute takes a planned order off its route (a draft or published one: a planned order is
// never on a route that has left the depot).
func (c *Ctx) leaveRoute(o order) error {
	if o.Status != "planned" || o.RouteID == nil {
		return nil
	}
	r, err := c.loadRoute(*o.RouteID)
	if err != nil {
		return err
	}
	cur, err := activeStops(c.db, r.ID)
	if err != nil {
		return err
	}
	var next []int64
	for _, st := range cur {
		if st.OrderID != o.ID {
			next = append(next, st.OrderID)
		}
	}
	if err := c.setSequence(r, next); err != nil {
		return err
	}
	_, err = c.saveRoute(r)
	return err
}

// moveOrder writes the new status, the event and the audit row.
func (c *Ctx) moveOrder(o order, to, event, detail string, extra string, args ...any) error {
	sql := "UPDATE orders SET status=?,version=version+1,updated_at=?" + extra + " WHERE id=?"
	all := append([]any{to, stamp(c.now())}, args...)
	all = append(all, o.ID)
	if _, err := c.db.Exec(sql, all...); err != nil {
		return err
	}
	if err := c.orderEvent(o.ID, 0, event, detail); err != nil {
		return err
	}
	c.audit("order."+event, "order", o.ID, "Order "+o.Number+": "+o.Status+" to "+to,
		map[string]any{"changes": []map[string]any{{"field": "status", "from": o.Status, "to": to}}})
	return nil
}

// orderHold is POST /api/orders/{id}/hold.
func (s *Server) orderHold(c *Ctx) (any, error) {
	o, _, err := c.actionTarget()
	if err != nil {
		return nil, err
	}
	if o.Status != "new" && o.Status != "planned" {
		return nil, orderWrongState(o, "put on hold")
	}
	if err := c.leaveRoute(o); err != nil {
		return nil, err
	}
	if err := c.moveOrder(o, "on_hold", "held", "Put on hold", ",route_id=NULL"); err != nil {
		return nil, err
	}
	return c.orderDetailOf(o.ID)
}

// orderRelease is POST /api/orders/{id}/release.
func (s *Server) orderRelease(c *Ctx) (any, error) {
	o, _, err := c.actionTarget()
	if err != nil {
		return nil, err
	}
	if o.Status != "on_hold" {
		return nil, orderWrongState(o, "released")
	}
	// an order held after a failed or partial delivery has used its attempt: the next stop is a new one
	attempt, err := c.nextAttempt(o)
	if err != nil {
		return nil, err
	}
	if err := c.moveOrder(o, "new", "released", "Released from hold", ",attempts=?", attempt); err != nil {
		return nil, err
	}
	return c.orderDetailOf(o.ID)
}

// orderCancel is POST /api/orders/{id}/cancel.
func (s *Server) orderCancel(c *Ctx) (any, error) {
	o, _, err := c.actionTarget()
	if err != nil {
		return nil, err
	}
	if !contains([]string{"new", "planned", "on_hold", "failed"}, o.Status) {
		return nil, orderWrongState(o, "cancelled")
	}
	if err := c.leaveRoute(o); err != nil {
		return nil, err
	}
	if err := c.moveOrder(o, "cancelled", "cancelled", "Cancelled", ""); err != nil {
		return nil, err
	}
	if err := c.closeDeliveryExceptions(o.ID, "cancelled", ""); err != nil {
		return nil, err
	}
	return c.orderDetailOf(o.ID)
}

// orderReattempt is POST /api/orders/{id}/reattempt { dueOn, windowFromMin, windowToMin }: a
// failed order gets a new date and window, and one more attempt, unless max_attempts failed
// stops are already there.
func (s *Server) orderReattempt(c *Ctx) (any, error) {
	o, in, err := c.actionTarget()
	if err != nil {
		return nil, err
	}
	if err := c.reattemptOrder(o, in); err != nil {
		return nil, err
	}
	if err := c.closeDeliveryExceptions(o.ID, "newAttempt", ""); err != nil {
		return nil, err
	}
	return c.orderDetailOf(o.ID)
}

// reattemptOrder is the move of a new attempt, also made by the resolution of the same name.
func (c *Ctx) reattemptOrder(o order, in orderActionIn) error {
	if ok, err := c.undelivered(o); err != nil {
		return err
	} else if !ok {
		return orderWrongState(o, "given a new attempt")
	}
	var max, made int
	if err := c.db.QueryRow("SELECT max_attempts FROM planning_rules WHERE id=1").Scan(&max); err != nil {
		return err
	}
	if err := c.db.QueryRow("SELECT "+attemptsMade+" FROM orders o WHERE o.id=?", o.ID).Scan(&made); err != nil {
		return err
	}
	if made >= max {
		return tooManyAttempts(o.Number, made)
	}
	var problems []fieldError
	if !isDate(in.DueOn) || in.DueOn < c.s.today() {
		problems = append(problems, fieldError{"dueOn", "Choose today or a later date.", "Velg i dag eller en senere dato."})
	}
	var opens, closes int
	if err := c.db.QueryRow("SELECT opens_min,closes_min FROM depots WHERE id=?", o.DepotID).Scan(&opens, &closes); err != nil {
		return err
	}
	switch {
	case in.WindowToMin-in.WindowFromMin < 30:
		problems = append(problems, fieldError{"windowToMin", "The window must be at least 30 minutes.", "Vinduet må være minst 30 minutter."})
	case in.WindowFromMin < opens || in.WindowToMin > closes:
		problems = append(problems, fieldError{"windowFromMin", fmt.Sprintf("The window must be inside the depot's hours, %s-%s.", clock(opens), clock(closes)),
			fmt.Sprintf("Vinduet må ligge innenfor depotets åpningstid, %s-%s.", clock(opens), clock(closes))})
	}
	if len(problems) > 0 {
		return validation(problems...)
	}
	if err := c.moveOrder(o, "new", "reattempt", fmt.Sprintf("New attempt %d on %s, %s-%s", o.Attempts+1, in.DueOn, clock(in.WindowFromMin), clock(in.WindowToMin)),
		",attempts=attempts+1,route_id=NULL,due_on=?,window_from_min=?,window_to_min=?", in.DueOn, in.WindowFromMin, in.WindowToMin); err != nil {
		return err
	}
	return nil
}
