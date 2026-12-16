package main

// The optimiser of plan section 5.1: three small functions, all pure. `proposal` orders the
// pending stops of a route (nearest neighbour from the last fixed point, then 2-opt on the
// objective), `insertBest` finds the position of one more order, and `moveStops` (in
// route_move.go) uses insertBest for every order it moves. Nothing here reads the clock or
// the database: the same input always gives the same answer.

const (
	maxSwaps     = 2000 // 2-opt evaluations at most
	maxOptimised = 60   // longer routes are left as they are
)

// objective is what the proposal minimises: 1000 per late minute, one per driving minute, and
// 100 000 per hard violation.
func objective(p Plan) int {
	late := 0
	for _, s := range p.Stops {
		late += s.LateMin
	}
	return 1000*late + p.DriveMin + 100000*p.Hard
}

func lateMinutes(p Plan) int {
	late := 0
	for _, s := range p.Stops {
		late += s.LateMin
	}
	return late
}

// fixedPrefix is how many stops at the front are recorded (arrived, delivered, partial,
// failed): they keep their place.
func fixedPrefix(stops []PlanStop) int {
	n := 0
	for n < len(stops) && stops[n].Status != "pending" {
		n++
	}
	return n
}

func withStops(in PlanInput, stops []PlanStop) PlanInput {
	in.Stops = stops
	return in
}

// proposal answers a better order of the route's stops, or the order it has when nothing
// better is found: it is never worse on the objective and recorded stops never move.
func proposal(in PlanInput) []PlanStop {
	fixed := fixedPrefix(in.Stops)
	rest := in.Stops[fixed:]
	if len(rest) < 2 || len(rest) > maxOptimised {
		return in.Stops
	}
	// nearest neighbour from the last fixed point (the depot when nothing is recorded)
	here := point{}
	if fixed > 0 {
		here = in.Stops[fixed-1].At
	}
	left := append([]PlanStop{}, rest...)
	ordered := make([]PlanStop, 0, len(rest))
	for len(left) > 0 {
		best, bestM := 0, -1
		for i, s := range left {
			m, _ := leg(here, s.At, in.Rules)
			if bestM < 0 || m < bestM {
				best, bestM = i, m
			}
		}
		ordered = append(ordered, left[best])
		here = left[best].At
		left = append(left[:best], left[best+1:]...)
	}
	build := func(tail []PlanStop) []PlanStop {
		return append(append([]PlanStop{}, in.Stops[:fixed]...), tail...)
	}
	// 2-opt: reverse a segment while the objective falls
	cost := func(tail []PlanStop) int { return objective(computeSchedule(withStops(in, build(tail)))) }
	bestCost := cost(ordered)
	if c := cost(rest); c < bestCost { // start from whichever of the two is better
		ordered, bestCost = append([]PlanStop{}, rest...), c
	}
	swaps := 0
	for improved := true; improved && swaps < maxSwaps; {
		improved = false
		for i := 0; i < len(ordered)-1 && swaps < maxSwaps; i++ {
			for j := i + 1; j < len(ordered) && swaps < maxSwaps; j++ {
				cand := append([]PlanStop{}, ordered...)
				for a, b := i, j; a < b; a, b = a+1, b-1 {
					cand[a], cand[b] = cand[b], cand[a]
				}
				swaps++
				if c := cost(cand); c < bestCost {
					ordered, bestCost, improved = cand, c, true
				}
			}
		}
	}
	if bestCost >= objective(computeSchedule(in)) {
		return in.Stops
	}
	return build(ordered)
}

// insertBest is the position (1-based) after the recorded stops where one more order adds the
// least lateness, then the fewest minutes. Ties keep the earlier position.
func insertBest(in PlanInput, add PlanStop) int {
	first := 0
	for _, s := range in.Stops {
		if s.Status != "pending" {
			first++
		}
	}
	bestPos, bestLate, bestMin := first+1, -1, 0
	for pos := first + 1; pos <= len(in.Stops)+1; pos++ {
		stops := append(append(append([]PlanStop{}, in.Stops[:pos-1]...), add), in.Stops[pos-1:]...)
		p := computeSchedule(withStops(in, stops))
		late, min := lateMinutes(p), routeTotal(p)
		if bestLate < 0 || late < bestLate || (late == bestLate && min < bestMin) {
			bestPos, bestLate, bestMin = pos, late, min
		}
	}
	return bestPos
}

// loadPlanStop reads one order as a plan stop of a route (status pending unless the order has
// a live stop on that route).
func loadPlanStop(db querier, routeID, orderID int64) (PlanStop, error) {
	var s PlanStop
	err := db.QueryRow(`SELECT o.id,o.number,o.customer_name,o.service,a.x_m,a.y_m,COALESCE(a.service_min,0),o.weight_g,o.volume_l,o.window_from_min,o.window_to_min,
		o.cooled,o.needs_tail_lift,COALESCE((SELECT st.id FROM stops st WHERE st.order_id=o.id AND st.route_id=? AND st.status<>'skipped'),0),
		COALESCE((SELECT st.status FROM stops st WHERE st.order_id=o.id AND st.route_id=? AND st.status<>'skipped'),'pending')
		FROM orders o JOIN addresses a ON a.id=o.address_id WHERE o.id=?`, routeID, routeID, orderID).
		Scan(&s.OrderID, &s.Number, &s.Customer, &s.Service, &s.At.X, &s.At.Y, &s.ServiceMin, &s.WeightG, &s.VolumeL, &s.WindowFrom, &s.WindowTo,
			&s.Cooled, &s.TailLift, &s.StopID, &s.Status)
	return s, err
}

func orderIDsOf(stops []PlanStop) []int64 {
	out := make([]int64, 0, len(stops))
	for _, s := range stops {
		out = append(out, s.OrderID)
	}
	return out
}

// routeProposal is GET /api/routes/{id}/proposal: the stored plan and the proposed one, nothing
// written. `orderIds` is the proposed order; `better` says whether it differs.
func (s *Server) routeProposal(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	r, err := c.planRoute(id)
	if err != nil {
		return nil, err
	}
	in, err := loadPlanInput(c.db, id)
	if err != nil {
		return nil, err
	}
	ext, err := extentKm(c.db, id)
	if err != nil {
		return nil, err
	}
	next := proposal(in)
	better := !sameOrder(orderIDsOf(in.Stops), orderIDsOf(next))
	return map[string]any{
		"version":  r.Version,
		"better":   better,
		"orderIds": orderIDsOf(next),
		"current":  computeSchedule(in).answer(in.Day, ext),
		"proposed": computeSchedule(withStops(in, next)).answer(in.Day, ext),
	}, nil
}

func sameOrder(a, b []int64) bool {
	if len(a) != len(b) {
		return false
	}
	for i := range a {
		if a[i] != b[i] {
			return false
		}
	}
	return true
}
