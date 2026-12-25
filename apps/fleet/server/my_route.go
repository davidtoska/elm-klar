package main

import (
	"database/sql"
)

// The driver's run sheet (plan screen 27): GET /api/my/route answers today's route of the driver
// with every stop's recipient, phone, access note and what the stop needs (proof, cash, a
// code). It never carries the delivery code: only `codeRequired`.

type myRoute struct {
	ID         int64         `json:"id"`
	Code       string        `json:"code"`
	PlannedOn  string        `json:"plannedOn"`
	Status     string        `json:"status"`
	Version    int           `json:"version"`
	DepartsAt  int64         `json:"departsAt"`
	Plate      string        `json:"plate"`
	StopsTotal int           `json:"stopsTotal"`
	StopsDone  int           `json:"stopsDone"`
	CheckState string        `json:"checkState"`
	ClosedOut  bool          `json:"closedOut"`
	Problem    string        `json:"problem"` // the number of the reported breakdown while it is unresolved
	Changes    []routeChange `json:"changes"` // what dispatch changed and the driver has not seen
}

type myStop struct {
	ID            int64         `json:"id"`
	RouteID       int64         `json:"routeId"`
	Seq           int           `json:"seq"`
	Version       int           `json:"version"`
	Status        string        `json:"status"`
	Attempt       int           `json:"attempt"`
	OrderID       int64         `json:"orderId"`
	OrderNumber   string        `json:"orderNumber"`
	Customer      string        `json:"customer"`
	Recipient     string        `json:"recipientName"`
	Phone         string        `json:"recipientPhone"`
	Street        string        `json:"street"`
	PostalCode    string        `json:"postalCode"`
	City          string        `json:"city"`
	AccessNote    string        `json:"accessNote"`
	Instructions  string        `json:"instructions"`
	Service       string        `json:"service"`
	Parcels       int           `json:"parcels"`
	ParcelsDone   int           `json:"parcelsDone"`
	WeightG       int           `json:"weightG"`
	Cooled        bool          `json:"cooled"`
	WindowFromMin int           `json:"windowFromMin"`
	WindowToMin   int           `json:"windowToMin"`
	PlannedAt     int64         `json:"plannedArrivalAt"`
	EtaAt         int64         `json:"etaAt"`
	ArrivedAt     *int64        `json:"arrivedAt"`
	CompletedAt   *int64        `json:"completedAt"`
	PodRequired   bool          `json:"podRequired"`
	CodeRequired  bool          `json:"codeRequired"`
	CodMinor      int           `json:"codMinor"`
	Failure       string        `json:"failureReason"`
	Done          string        `json:"recipientDone"`
	CodCollected  int           `json:"codCollectedMinor"`
	LateMin       int           `json:"lateMin"`
	Files         []podFileView `json:"files"`
}

const myStopColumns = `s.id,s.route_id,s.seq,s.version,s.status,s.attempt,o.id,o.number,o.customer_name,o.recipient_name,o.recipient_phone,
	a.street,a.postal_code,a.city,a.access_note,o.instructions,o.service,` + restParcels + `,` + restWeight + `,o.cooled,o.window_from_min,o.window_to_min,
	s.planned_arrival_at,s.eta_at,s.arrived_at,s.completed_at,o.pod_required,o.delivery_code IS NOT NULL,` + restCash + `,s.failure_reason,s.recipient,
	s.cod_collected_minor,s.late_min,s.parcels_done`

const myStopFrom = `stops s JOIN orders o ON o.id=s.order_id JOIN addresses a ON a.id=o.address_id`

func scanMyStop(row scanner) (myStop, error) {
	var m myStop
	var planned, eta string
	var arrived, done sql.NullString
	err := row.Scan(&m.ID, &m.RouteID, &m.Seq, &m.Version, &m.Status, &m.Attempt, &m.OrderID, &m.OrderNumber, &m.Customer, &m.Recipient, &m.Phone,
		&m.Street, &m.PostalCode, &m.City, &m.AccessNote, &m.Instructions, &m.Service, &m.Parcels, &m.WeightG, &m.Cooled, &m.WindowFromMin, &m.WindowToMin,
		&planned, &eta, &arrived, &done, &m.PodRequired, &m.CodeRequired, &m.CodMinor, &m.Failure, &m.Done, &m.CodCollected, &m.LateMin, &m.ParcelsDone)
	m.PlannedAt, m.EtaAt = millis(planned), millis(eta)
	if arrived.Valid && arrived.String != "" {
		v := millis(arrived.String)
		m.ArrivedAt = &v
	}
	if done.Valid && done.String != "" {
		v := millis(done.String)
		m.CompletedAt = &v
	}
	m.Files = []podFileView{}
	return m, err
}

// stopView is one stop as the run sheet shows it, with its files.
func (c *Ctx) stopView(id int64) (myStop, error) {
	m, err := scanMyStop(c.db.QueryRow("SELECT "+myStopColumns+" FROM "+myStopFrom+" WHERE s.id=?", id))
	if err == sql.ErrNoRows {
		return m, notFound()
	}
	if err != nil {
		return m, err
	}
	m.Files, err = filesOfStop(c.db, id)
	return m, err
}

// myRouteID is the signed-in driver's route of a day, the one that is out first.
func (c *Ctx) myRouteID(day string) (int64, error) {
	var id int64
	err := c.db.QueryRow(`SELECT r.id FROM routes r WHERE r.driver_id=? AND r.planned_on=? AND r.status NOT IN ('cancelled','draft')
		ORDER BY CASE r.status WHEN 'out' THEN 0 WHEN 'loading' THEN 1 WHEN 'published' THEN 2 ELSE 3 END, r.code LIMIT 1`, *c.u.DriverID, day).Scan(&id)
	if err == sql.ErrNoRows {
		return 0, notFound()
	}
	return id, err
}

// myRouteOf is GET /api/my/route?date=: the route of the signed-in driver on a day (today by
// default). When the driver has several, the one that is out comes first.
func (s *Server) myRouteOf(c *Ctx) (any, error) {
	if c.u.DriverID == nil {
		return nil, notFound()
	}
	day := c.r.URL.Query().Get("date")
	if day == "" {
		day = s.today()
	} else if !isDate(day) {
		return nil, fieldProblem("date", "Use a date as YYYY-MM-DD.", "Bruk en dato som ÅÅÅÅ-MM-DD.")
	}
	var r myRoute
	var departs string
	id, err := c.myRouteID(day)
	if err != nil {
		return nil, err
	}
	if err := c.db.QueryRow(`SELECT r.id,r.code,r.planned_on,r.status,r.version,r.departs_at,COALESCE(v.plate,''),r.stops_total,r.stops_done,
		EXISTS(SELECT 1 FROM route_closeouts x WHERE x.route_id=r.id) FROM routes r LEFT JOIN vehicles v ON v.id=r.vehicle_id WHERE r.id=?`, id).
		Scan(&r.ID, &r.Code, &r.PlannedOn, &r.Status, &r.Version, &departs, &r.Plate, &r.StopsTotal, &r.StopsDone, &r.ClosedOut); err != nil {
		return nil, err
	}
	if r.CheckState, err = c.checkState(r.ID, r.Status); err != nil {
		return nil, err
	}
	if r.Problem, err = openBreakdown(c.db, r.ID); err != nil {
		return nil, err
	}
	if r.Changes, err = unseenChanges(c.db, r.ID); err != nil {
		return nil, err
	}
	r.DepartsAt = millis(departs)
	rows, err := c.db.Query("SELECT "+myStopColumns+" FROM "+myStopFrom+" WHERE s.route_id=? AND s.status<>'skipped' ORDER BY s.seq,s.id", r.ID)
	if err != nil {
		return nil, err
	}
	stops := []myStop{}
	for rows.Next() {
		m, err := scanMyStop(rows)
		if err != nil {
			rows.Close()
			return nil, err
		}
		stops = append(stops, m)
	}
	rows.Close()
	for i := range stops {
		if stops[i].Files, err = filesOfStop(c.db, stops[i].ID); err != nil {
			return nil, err
		}
	}
	return map[string]any{"route": r, "stops": stops}, nil
}
