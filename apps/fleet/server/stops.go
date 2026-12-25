package main

import (
	"database/sql"
	"fmt"
	"strconv"
	"strings"
	"time"
)

// Recording a stop (plan sections 5.4 and 5.5): the driver arrives, then gives one outcome.
// Every recording is one transaction: the stop, the order, the exceptions it opens, the
// messages to the recipient, the route's estimates (reproject) and the day's statistics.

var failureReasons = []string{"nobodyHome", "refused", "wrongAddress", "damaged", "noAccess", "other"}
var lateReasons = []string{"traffic", "previousStop", "loading", "weather", "other"}

// stopRec is a stop with the facts of its order and route that the rules need.
type stopRec struct {
	ID, RouteID, OrderID, DepotID int64
	Seq, Attempt, Version         int
	Status, Day                   string
	ArrivedAt                     sql.NullString
	RouteStatus, RouteCode        string
	RouteDriver                   sql.NullInt64
	Parcels, CodMinor, WindowTo   int
	Service, Number, Recipient    string
	PodRequired                   bool
	Code                          sql.NullString
}

// loadStop reads a stop. A driver sees only the stops of the own route: any other is 404.
func loadStop(db DB, u *user, id int64) (stopRec, error) {
	var s stopRec
	err := db.QueryRow(`SELECT s.id,s.route_id,s.order_id,s.depot_id,s.seq,s.attempt,s.version,s.status,s.day,s.arrived_at,
		r.status,r.code,r.driver_id,`+restParcels+`,`+restCash+`,o.window_to_min,o.service,o.number,o.recipient_name,o.pod_required,o.delivery_code
		FROM stops s JOIN routes r ON r.id=s.route_id JOIN orders o ON o.id=s.order_id WHERE s.id=?`, id).
		Scan(&s.ID, &s.RouteID, &s.OrderID, &s.DepotID, &s.Seq, &s.Attempt, &s.Version, &s.Status, &s.Day, &s.ArrivedAt,
			&s.RouteStatus, &s.RouteCode, &s.RouteDriver, &s.Parcels, &s.CodMinor, &s.WindowTo, &s.Service, &s.Number, &s.Recipient, &s.PodRequired, &s.Code)
	if err == sql.ErrNoRows {
		return s, notFound()
	}
	if err != nil {
		return s, err
	}
	if u.Role == "driver" && (u.DriverID == nil || !s.RouteDriver.Valid || s.RouteDriver.Int64 != *u.DriverID) {
		return s, notFound()
	}
	return s, nil
}

func checkStopVersion(s stopRec, version int) error {
	if version < 1 {
		return fieldProblem("version", "Send the version you loaded.", "Send med versjonen du lastet.")
	}
	if version != s.Version {
		return conflictWith("The stop changed since you loaded it. Load it again.", "Stoppet er endret siden du lastet det. Last det på nytt.",
			map[string]any{"id": s.ID, "status": s.Status, "version": s.Version})
	}
	return nil
}

// recordable is the check both arrive and complete make: the route is out.
func (s stopRec) recordable() error {
	if s.RouteStatus != "out" {
		return wrongState("Route "+s.RouteCode+" is "+s.RouteStatus+": stops are recorded while it is out.",
			"Rute "+s.RouteCode+" er "+s.RouteStatus+": stopp registreres mens den er ute.")
	}
	return nil
}

// stopArrive is POST /api/stops/{id}/arrive { version }.
func (s *Server) stopArrive(c *Ctx) (any, error) {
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
	st, err := loadStop(c.db, c.u, id)
	if err != nil {
		return nil, err
	}
	if err := checkStopVersion(st, in.Version); err != nil {
		return nil, err
	}
	if err := st.recordable(); err != nil {
		return nil, err
	}
	if st.Status != "pending" {
		return nil, wrongState("Stop "+st.Number+" is "+st.Status+" and cannot be arrived at.", "Stopp "+st.Number+" er "+st.Status+" og kan ikke ankommes.")
	}
	if c.u.Role == "driver" {
		var before int
		if err := c.db.QueryRow("SELECT COUNT(*) FROM stops WHERE route_id=? AND seq<? AND status IN ('pending','arrived')", st.RouteID, st.Seq).Scan(&before); err != nil {
			return nil, err
		}
		if before > 0 {
			return nil, apiError(409, "outOfSequence", amount(before, "earlier stop is", "earlier stops are")+" not recorded yet. Take them in order.",
				amount(before, "tidligere stopp er", "tidligere stopp er")+" ikke registrert ennå. Ta dem i rekkefølge.")
		}
	}
	now := stamp(c.now())
	if _, err := c.db.Exec("UPDATE stops SET status='arrived',arrived_at=?,version=version+1,updated_at=? WHERE id=?", now, now, id); err != nil {
		return nil, err
	}
	// from here on the stop is late or it is not: the warning is over (plan 5.4)
	if err := resolveLateRisk(c.db, id, "reached", c.now()); err != nil {
		return nil, err
	}
	if err := reproject(c.db, st.RouteID, c.now()); err != nil {
		return nil, err
	}
	c.audit("stop.arrive", "stop", id, "Arrived at stop "+st.Number+" on route "+st.RouteCode, nil)
	return c.stopView(id)
}

type completeIn struct {
	Version           int    `json:"version"`
	Outcome           string `json:"outcome"`
	Reason            string `json:"reason"`
	LateReason        string `json:"lateReason"`
	ParcelsDone       *int   `json:"parcelsDone"`
	Recipient         string `json:"recipient"`
	Note              string `json:"note"`
	CodCollectedMinor *int   `json:"codCollectedMinor"`
	DeliveryCode      string `json:"deliveryCode"`
}

func krone(minor int) string { return fmt.Sprintf("%d,%02d kr", minor/100, minor%100) }

// validateOutcome applies the field rules of 5.4 and 5.5 and answers parcels done and cash.
func (st stopRec) validateOutcome(in completeIn) (parcels, cash int, bad []fieldError) {
	add := func(field, en, nb string) { bad = append(bad, fieldError{field, en, nb}) }
	if len(in.Note) > 500 || len(in.Recipient) > 120 {
		add("note", "The text is too long.", "Teksten er for lang.")
	}
	switch in.Outcome {
	case "delivered":
		parcels = st.Parcels
		if st.Service == "pickup" {
			if in.ParcelsDone == nil || *in.ParcelsDone < 1 || *in.ParcelsDone > st.Parcels {
				add("parcelsDone", fmt.Sprintf("Enter how many parcels you collected: 1 to %d.", st.Parcels), fmt.Sprintf("Skriv hvor mange kolli du hentet: 1 til %d.", st.Parcels))
			} else {
				parcels = *in.ParcelsDone
			}
		}
	case "partial":
		if in.ParcelsDone == nil || *in.ParcelsDone < 1 || *in.ParcelsDone >= st.Parcels {
			add("parcelsDone", fmt.Sprintf("Enter how many parcels were delivered: 1 to %d.", st.Parcels-1), fmt.Sprintf("Skriv hvor mange kolli som ble levert: 1 til %d.", st.Parcels-1))
		} else {
			parcels = *in.ParcelsDone
		}
		if in.Reason != "damaged" && in.Reason != "refused" {
			add("reason", "Choose damaged or refused.", "Velg skadet eller nektet.")
		}
	case "failed":
		if !contains(failureReasons, in.Reason) {
			add("reason", "Choose why the delivery failed.", "Velg hvorfor leveringen mislyktes.")
		} else if in.Reason == "other" && strings.TrimSpace(in.Note) == "" {
			add("note", "Describe what happened.", "Beskriv hva som skjedde.")
		}
	default:
		add("outcome", "Choose delivered, partly delivered or failed.", "Velg levert, delvis levert eller mislyktes.")
	}
	if in.LateReason != "" && !contains(lateReasons, in.LateReason) {
		add("lateReason", "Choose one of the reasons.", "Velg en av årsakene.")
	}
	if in.CodCollectedMinor != nil {
		cash = *in.CodCollectedMinor
		if cash < 0 {
			add("codCollectedMinor", "The amount cannot be negative.", "Beløpet kan ikke være negativt.")
		}
		if in.Outcome != "delivered" && cash > st.CodMinor {
			add("codCollectedMinor", "Collect at most "+krone(st.CodMinor)+".", "Kreve inn høyst "+krone(st.CodMinor)+".")
		}
	}
	if in.Outcome == "delivered" && st.CodMinor > 0 && cash != st.CodMinor {
		add("codCollectedMinor", "Collect exactly "+krone(st.CodMinor)+" before you deliver.", "Kreve inn nøyaktig "+krone(st.CodMinor)+" før du leverer.")
	}
	return parcels, cash, bad
}

// stopComplete is POST /api/stops/{id}/complete.
func (s *Server) stopComplete(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	var in completeIn
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	st, err := loadStop(c.db, c.u, id)
	if err != nil {
		return nil, err
	}
	if err := checkStopVersion(st, in.Version); err != nil {
		return nil, err
	}
	if err := st.recordable(); err != nil {
		return nil, err
	}
	if st.Status != "arrived" {
		return nil, wrongState("Press Arrive before you record the result of stop "+st.Number+".", "Trykk Ankommet før du registrerer resultatet for stopp "+st.Number+".")
	}
	parcels, cash, bad := st.validateOutcome(in)
	delivering := in.Outcome == "delivered" || in.Outcome == "partial"
	if delivering && st.Code.Valid && len(bad) == 0 {
		switch {
		case strings.TrimSpace(in.DeliveryCode) == "":
			bad = append(bad, fieldError{"deliveryCode", "Enter the code from the recipient.", "Skriv inn koden fra mottakeren."})
		case in.DeliveryCode != st.Code.String:
			bad = append(bad, fieldError{"deliveryCode", "The code does not match. Ask the recipient to read it again, or call dispatch.",
				"Koden stemmer ikke. Be mottakeren lese den opp igjen, eller ring sentralen."})
			// the refusal is part of the order's history, so it outlives the rolled-back write
			who, at, orderID := c.u.Name, stamp(c.now()), st.OrderID
			c.OnRefusal(func() error {
				_, err := c.DB.Exec("INSERT INTO order_events(order_id,stop_id,at,kind,actor,detail) VALUES(?,?,?,?,?,?)", orderID, id, at, "codeRefused", who, "A wrong delivery code was entered")
				return err
			})
		}
	}
	if len(bad) > 0 {
		return nil, validation(bad...)
	}
	if delivering && st.PodRequired {
		var files int
		if err := c.db.QueryRow("SELECT COUNT(*) FROM pod_files WHERE stop_id=?", id).Scan(&files); err != nil {
			return nil, err
		}
		if files == 0 || strings.TrimSpace(in.Recipient) == "" {
			return nil, apiError(409, "podRequired", "This order needs a photo and the recipient's name as proof of delivery.",
				"Denne ordren krever et bilde og mottakerens navn som leveringsbevis.")
		}
	}
	if err := c.recordOutcome(st, in, parcels, cash); err != nil {
		return nil, err
	}
	return c.stopView(id)
}

// recordOutcome writes the result of a stop that passed every rule.
func (c *Ctx) recordOutcome(st stopRec, in completeIn, parcels, cash int) error {
	rl, err := loadRules(c.db)
	if err != nil {
		return err
	}
	now := stamp(c.now())
	late := localMinOn(st.Day, st.ArrivedAt.String) - st.WindowTo - rl.OnTimeTolerance
	if late < 0 {
		late = 0
	}
	var onTime any
	lateReason := ""
	if in.Outcome != "failed" {
		onTime = late == 0
		if late > rl.LateReasonMin {
			if lateReason = in.LateReason; lateReason == "" {
				lateReason = "previousStop"
			}
		}
	} else {
		late = 0
	}
	recipient := strings.TrimSpace(in.Recipient)
	if recipient == "" && in.Outcome != "failed" {
		recipient = st.Recipient
	}
	reason := ""
	if in.Outcome != "delivered" {
		reason = in.Reason
	}
	if _, err := c.db.Exec(`UPDATE stops SET status=?,completed_at=?,on_time=?,late_min=?,late_reason=?,failure_reason=?,parcels_done=?,recipient=?,
		cod_collected_minor=?,note=?,version=version+1,updated_at=? WHERE id=?`,
		in.Outcome, now, onTime, late, lateReason, reason, parcels, recipient, cash, strings.TrimSpace(in.Note), now, st.ID); err != nil {
		return err
	}
	switch in.Outcome {
	case "delivered":
		if _, err := c.db.Exec("UPDATE orders SET status='delivered',delivered_at=?,version=version+1,updated_at=? WHERE id=?", now, now, st.OrderID); err != nil {
			return err
		}
		if err := recordMessage(c.db, st.OrderID, "delivered", c.now(), "stopDelivered", msgArgs{Recipient: recipient}); err != nil {
			return err
		}
	case "failed":
		if _, err := c.db.Exec("UPDATE orders SET status='failed',version=version+1,updated_at=? WHERE id=?", now, st.OrderID); err != nil {
			return err
		}
		if err := recordMessage(c.db, st.OrderID, "failed", c.now(), "stopFailed", msgArgs{}); err != nil {
			return err
		}
	}
	if in.Outcome != "delivered" {
		kind := "failedDelivery"
		switch in.Reason {
		case "wrongAddress":
			kind = "addressProblem"
		case "damaged", "refused":
			kind = in.Reason
		}
		if _, _, err := openException(c.db, kind, excRefs{OrderID: st.OrderID, StopID: st.ID}, c.now()); err != nil {
			return err
		}
	}
	if in.Outcome == "delivered" && parcels < st.Parcels { // a pickup where fewer parcels stood ready than ordered
		if _, _, err := openException(c.db, "parcelsMissing", excRefs{OrderID: st.OrderID, StopID: st.ID}, c.now()); err != nil {
			return err
		}
	}
	if _, err := c.db.Exec("UPDATE routes SET stops_done=(SELECT COUNT(*) FROM stops WHERE route_id=routes.id AND status NOT IN ('pending','arrived')),updated_at=? WHERE id=?", now, st.RouteID); err != nil {
		return err
	}
	if err := reproject(c.db, st.RouteID, c.now()); err != nil {
		return err
	}
	if err := recomputeStats(c.db, st.Day, st.DepotID); err != nil {
		return err
	}
	changes := []map[string]any{{"field": "status", "from": st.Status, "to": in.Outcome}}
	if in.Outcome != "failed" && parcels < st.Parcels {
		changes = append(changes, map[string]any{"field": "parcels", "from": st.Parcels, "to": parcels})
	}
	c.audit("stop."+in.Outcome, "stop", st.ID, fmt.Sprintf("Stop %s on route %s: %s", st.Number, st.RouteCode, in.Outcome), map[string]any{"changes": changes})
	return nil
}

// reproject moves the estimates of the remaining stops of a route that is out: it starts from
// where the driver is (the last recorded stop, or the departure), never before now, and drives
// the rest in sequence. A remaining stop whose estimate passes its window opens lateRisk (once);
// an estimate more than 15 minutes behind the plan writes one `delayed` message.
func reproject(db querier, routeID int64, now time.Time) error {
	h, err := loadRouteHeader(db, routeID)
	if err != nil {
		return err
	}
	if h.Status != "out" {
		return nil
	}
	rl, err := loadRules(db)
	if err != nil {
		return err
	}
	var started sql.NullString
	if err := db.QueryRow("SELECT started_at FROM routes WHERE id=?", routeID).Scan(&started); err != nil {
		return err
	}
	at := 420
	switch {
	case started.Valid && started.String != "":
		at = localMinOn(h.Day, started.String)
	case h.DepartsAt != "":
		at = localMinOn(h.Day, h.DepartsAt)
	}
	type remaining struct {
		stop, order            int64
		to                     point
		from, until, serviceAt int
		planned                int
		weight                 int
		eta                    string
	}
	rows, err := db.Query(`SELECT s.id,s.order_id,s.status,a.x_m,a.y_m,COALESCE(a.service_min,0),o.window_from_min,o.window_to_min,o.weight_g,
		s.arrived_at,s.completed_at,s.planned_arrival_at,s.eta_at FROM stops s JOIN orders o ON o.id=s.order_id JOIN addresses a ON a.id=o.address_id
		WHERE s.route_id=? AND s.status<>'skipped' ORDER BY s.seq,s.id`, routeID)
	if err != nil {
		return err
	}
	var left []remaining
	here := point{}
	for rows.Next() {
		var r remaining
		var status, planned string
		var arrived, done sql.NullString
		if err := rows.Scan(&r.stop, &r.order, &status, &r.to.X, &r.to.Y, &r.serviceAt, &r.from, &r.until, &r.weight, &arrived, &done, &planned, &r.eta); err != nil {
			rows.Close()
			return err
		}
		switch {
		case (status == "delivered" || status == "partial" || status == "failed") && done.Valid:
			at, here = localMinOn(h.Day, done.String), r.to
		case status == "arrived" && arrived.Valid:
			at, here = localMinOn(h.Day, arrived.String)+serviceMinutes(PlanStop{ServiceMin: r.serviceAt, WeightG: r.weight}, rl), r.to
		case status == "pending":
			r.planned = -1
			if planned != "" {
				r.planned = localMinOn(h.Day, planned)
			}
			left = append(left, r)
		}
	}
	rows.Close()
	if nowMin := localMinOn(h.Day, stamp(now)); at < nowMin {
		at = nowMin
	}
	for _, r := range left {
		_, drive := leg(here, r.to, rl)
		arrive := at + drive
		start := arrive
		if start < r.from {
			start = r.from
		}
		at, here = start+serviceMinutes(PlanStop{ServiceMin: r.serviceAt, WeightG: r.weight}, rl), r.to
		if _, err := db.Exec("UPDATE stops SET eta_at=? WHERE id=?", stamp(localInstant(h.Day, arrive)), r.stop); err != nil {
			return err
		}
		if arrive > r.until+rl.OnTimeTolerance {
			if _, _, err := openException(db, "lateRisk", excRefs{OrderID: r.order, StopID: r.stop}, now); err != nil {
				return err
			}
		} else if err := resolveLateRisk(db, r.stop, "resequence", now); err != nil {
			// the estimate is back inside the window: the exception resolves itself (plan 5.4)
			return err
		}
		if r.planned >= 0 && arrive-r.planned > 15 {
			if err := tellDelay(db, r.order, arrive-r.planned, now); err != nil {
				return err
			}
		}
	}
	return nil
}

// tellDelay records one `delayed` message when the delay has grown by more than 15 minutes
// since the last one, and at most one per 30 minutes.
func tellDelay(db querier, orderID int64, delay int, now time.Time) error {
	var cause, at string
	err := db.QueryRow("SELECT cause,at FROM order_messages WHERE order_id=? AND template='delayed' ORDER BY id DESC LIMIT 1", orderID).Scan(&cause, &at)
	if err != nil && err != sql.ErrNoRows {
		return err
	}
	if err == nil {
		told, _ := strconv.Atoi(strings.TrimPrefix(cause, "eta+"))
		if delay-told <= 15 {
			return nil
		}
		if t, perr := time.Parse(time.RFC3339, at); perr == nil && now.Sub(t) < 30*time.Minute {
			return nil
		}
	}
	return recordMessage(db, orderID, "delayed", now, fmt.Sprintf("eta+%d", delay), msgArgs{Minutes: delay})
}
