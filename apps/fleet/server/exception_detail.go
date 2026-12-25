package main

import "time"

// The detail pane of an exception (plan section 5.4): the order, the stop and the route it is about, and what each
// resolution needs to be chosen.

type excOrder struct {
	ID             int64  `json:"id"`
	Number         string `json:"number"`
	Status         string `json:"status"`
	Customer       string `json:"customer"`
	Street         string `json:"street"`
	City           string `json:"city"`
	RecipientName  string `json:"recipientName"`
	RecipientPhone string `json:"recipientPhone"`
	DueOn          string `json:"dueOn"`
	WindowFromMin  int    `json:"windowFromMin"`
	WindowToMin    int    `json:"windowToMin"`
	Attempts       int    `json:"attempts"`
	AttemptsMade   int    `json:"attemptsMade"`
	Undelivered    bool   `json:"-"` // failed, or out after a partial delivery
	MaxAttempts    int    `json:"maxAttempts"`
	Priority       string `json:"priority"`
	Cooled         bool   `json:"cooled"`
	WeightG        int    `json:"weightG"`
	Version        int    `json:"version"`
}

type excStop struct {
	ID            int64  `json:"id"`
	Seq           int    `json:"seq"`
	Status        string `json:"status"`
	FailureReason string `json:"failureReason"`
	EtaAt         int64  `json:"etaAt"`
	Service       string `json:"service"`
	Parcels       int    `json:"parcels"`
	ParcelsDone   int    `json:"parcelsDone"`
}

type excRoute struct {
	ID         int64   `json:"id"`
	Code       string  `json:"code"`
	Status     string  `json:"status"`
	PlannedOn  string  `json:"plannedOn"`
	DriverName *string `json:"driverName"`
	Plate      *string `json:"plate"`
	Version    int     `json:"version"`
}

type excTarget struct {
	ID     int64  `json:"id"`
	Code   string `json:"code"`
	Status string `json:"status"`
	FreeG  int    `json:"freeG"`
	Cooled bool   `json:"cooled"`
}

type resolutionOption struct {
	Code    string `json:"code"`
	Enabled bool   `json:"enabled"`
	Reason  string `json:"reason,omitempty"`
}

type excDetail struct {
	excRow
	Order       *excOrder          `json:"order"`
	Stop        *excStop           `json:"stop"`
	Route       *excRoute          `json:"route"`
	Resolutions []resolutionOption `json:"resolutions"`
	Default     string             `json:"defaultResolution"`
	Targets     []excTarget        `json:"targets"`
	Remaining   []remainingStop    `json:"remaining"`
	Drivers     []crewRow          `json:"drivers"`
	Vehicles    []crewRow          `json:"vehicles"`
	Message     string             `json:"message"`
	Now         int64              `json:"now"`
}

func (s *Server) exceptionDetail(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	return c.exceptionDetailOf(id)
}

// exceptionDetailOf is the answer of the detail pane, also the answer of every write.
func (c *Ctx) exceptionDetailOf(id int64) (any, error) {
	rec, err := c.loadException(id)
	if err != nil {
		return nil, err
	}
	d := excDetail{excRow: rec.excRow, Targets: []excTarget{}, Remaining: []remainingStop{}, Drivers: []crewRow{}, Vehicles: []crewRow{}, Now: c.now().UnixMilli()}
	if rec.OrderID != nil {
		var o excOrder
		o.ID = *rec.OrderID
		if err := c.db.QueryRow(`SELECT o.number,o.status,o.customer_name,a.street,a.city,o.recipient_name,o.recipient_phone,o.due_on,o.window_from_min,o.window_to_min,
			o.attempts,o.priority,o.cooled,o.weight_g,o.version,`+attemptsMade+`,
			(SELECT max_attempts FROM planning_rules WHERE id=1) FROM orders o JOIN addresses a ON a.id=o.address_id WHERE o.id=?`, o.ID).
			Scan(&o.Number, &o.Status, &o.Customer, &o.Street, &o.City, &o.RecipientName, &o.RecipientPhone, &o.DueOn, &o.WindowFromMin, &o.WindowToMin,
				&o.Attempts, &o.Priority, &o.Cooled, &o.WeightG, &o.Version, &o.AttemptsMade, &o.MaxAttempts); err != nil {
			return nil, err
		}
		if o.Undelivered, err = c.undelivered(order{ID: o.ID, Status: o.Status}); err != nil {
			return nil, err
		}
		d.Order = &o
	}
	if rec.StopID != nil {
		var st excStop
		var eta string
		if err := c.db.QueryRow("SELECT s.id,s.seq,s.status,s.failure_reason,s.eta_at,o.service,"+restParcels+",s.parcels_done FROM stops s JOIN orders o ON o.id=s.order_id WHERE s.id=?", *rec.StopID).
			Scan(&st.ID, &st.Seq, &st.Status, &st.FailureReason, &eta, &st.Service, &st.Parcels, &st.ParcelsDone); err != nil {
			return nil, err
		}
		st.EtaAt = millis(eta)
		d.Stop = &st
	}
	var day string
	var depot int64
	if rec.RouteID != nil {
		var r excRoute
		if err := c.db.QueryRow(`SELECT r.id,r.code,r.status,r.planned_on,dr.name,v.plate,r.version,r.depot_id FROM routes r LEFT JOIN drivers dr ON dr.id=r.driver_id
			LEFT JOIN vehicles v ON v.id=r.vehicle_id WHERE r.id=?`, *rec.RouteID).Scan(&r.ID, &r.Code, &r.Status, &r.PlannedOn, &r.DriverName, &r.Plate, &r.Version, &depot); err != nil {
			return nil, err
		}
		d.Route, day = &r, r.PlannedOn
	}
	if d.Route != nil && contains([]string{"vehicleBreakdown", "driverAbsent", "vehicleUnavailable"}, rec.Kind) && d.Route.Status != "completed" && d.Route.Status != "cancelled" {
		if d.Drivers, err = c.crewOf(day, depot, "driver"); err != nil {
			return nil, err
		}
		if d.Vehicles, err = c.crewOf(day, depot, "vehicle"); err != nil {
			return nil, err
		}
		if d.Remaining, err = remainingStops(c.db, d.Route.ID); err != nil {
			return nil, err
		}
		if d.Targets, err = c.rescueTargets(*d.Route); err != nil {
			return nil, err
		}
		if err := c.suggestRescue(d.Remaining, d.Targets); err != nil {
			return nil, err
		}
	}
	if rec.Kind == "lateRisk" && d.Stop != nil && d.Stop.Status == "pending" && d.Order != nil && d.Route != nil {
		if d.Targets, err = c.moveTargets(*d.Route, d.Order.WeightG); err != nil {
			return nil, err
		}
		delay := etaLateMin(day, d.Stop.EtaAt, d.Order.WindowToMin)
		m, err := messageFor(c.db, d.Order.ID, "delayed", c.now(), msgArgs{Minutes: delay})
		if err != nil {
			return nil, err
		}
		d.Message = m.Body
	}
	d.Resolutions = c.resolutionOptions(d)
	for _, r := range d.Resolutions {
		if r.Enabled {
			d.Default = r.Code
			break
		}
	}
	return d, nil
}

// lateMinutes is how far past its window the estimate of a stop is, at least five minutes.
func etaLateMin(day string, etaMs int64, windowTo int) int {
	n := localMinOn(day, stamp(time.UnixMilli(etaMs))) - windowTo
	if n < 5 {
		return 5
	}
	return n
}

// moveTargets are the routes of the same depot and day that can take one more stop of this
// weight and has not left the depot (the goods of a stop on a route that is out are not on another vehicle): the server's own check (hard violations) still decides when the move is made.
func (c *Ctx) moveTargets(from excRoute, weightG int) ([]excTarget, error) {
	rows, err := c.db.Query(`SELECT r.id,r.code,r.status,COALESCE(v.capacity_g-r.peak_g,0) FROM routes r LEFT JOIN vehicles v ON v.id=r.vehicle_id
		WHERE r.depot_id=(SELECT depot_id FROM routes WHERE id=?) AND r.planned_on=? AND r.status IN ('draft','published','loading') AND r.id<>?
		AND (v.capacity_g IS NULL OR v.capacity_g-r.peak_g>=?) ORDER BY r.code`, from.ID, from.PlannedOn, from.ID, weightG)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []excTarget{}
	for rows.Next() {
		var t excTarget
		if err := rows.Scan(&t.ID, &t.Code, &t.Status, &t.FreeG); err != nil {
			return nil, err
		}
		out = append(out, t)
	}
	return out, rows.Err()
}
