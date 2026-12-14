package main

import (
	"database/sql"
)

var orderStatuses = []string{"new", "planned", "dispatched", "delivered", "failed"}
var priorities = []string{"low", "normal", "high", "urgent"}

type order struct {
	ID          int64   `json:"id"`
	Number      string  `json:"number"`
	Customer    string  `json:"customer"`
	Address     string  `json:"address"`
	City        string  `json:"city"`
	DepotID     int64   `json:"depotId"`
	DepotName   string  `json:"depotName"`
	Status      string  `json:"status"`
	WindowStart string  `json:"windowStart"`
	WindowEnd   string  `json:"windowEnd"`
	WeightKg    int     `json:"weightKg"`
	Priority    string  `json:"priority"`
	Version     int     `json:"version"`
	CreatedAt   string  `json:"createdAt"`
	UpdatedAt   string  `json:"updatedAt"`
	RouteID     *int64  `json:"routeId"`
	RouteCode   *string `json:"routeCode"`
	StopID      *int64  `json:"stopId"`
}

const orderColumns = `o.id,o.number,o.customer,o.address,o.city,o.depot_id,d.name,o.status,o.window_start,o.window_end,
	o.weight_kg,o.priority,o.version,o.created_at,o.updated_at,s.route_id,r.code,s.id`

const orderFrom = `orders o JOIN depots d ON d.id=o.depot_id LEFT JOIN stops s ON s.order_id=o.id LEFT JOIN routes r ON r.id=s.route_id`

type scanner interface{ Scan(...any) error }

func scanOrder(row scanner) (order, error) {
	var o order
	var route, stop sql.NullInt64
	var code sql.NullString
	err := row.Scan(&o.ID, &o.Number, &o.Customer, &o.Address, &o.City, &o.DepotID, &o.DepotName, &o.Status, &o.WindowStart, &o.WindowEnd,
		&o.WeightKg, &o.Priority, &o.Version, &o.CreatedAt, &o.UpdatedAt, &route, &code, &stop)
	if route.Valid {
		o.RouteID, o.StopID = &route.Int64, &stop.Int64
		o.RouteCode = &code.String
	}
	return o, err
}

var orderSorts = map[string]string{
	"number": "o.number", "customer": "o.customer", "city": "o.city", "status": "o.status", "window": "o.window_start",
	"weight": "o.weight_kg", "priority": "(CASE o.priority WHEN 'urgent' THEN 4 WHEN 'high' THEN 3 WHEN 'normal' THEN 2 ELSE 1 END)",
	"depot": "d.name", "updated": "o.updated_at", "id": "o.id",
}

// driverScope limits a driver to the orders on their own routes.
func driverScope(c *Ctx, l *listSpec) {
	if c.u.Role != "driver" {
		return
	}
	if c.u.DriverID == nil {
		l.and("1=0")
		return
	}
	l.and("r.driver_id=?", *c.u.DriverID)
}

func (s *Server) orderList(c *Ctx) (any, error) {
	l := &listSpec{columns: orderColumns, from: orderFrom, pk: "o.id", sorts: orderSorts, defaultSort: "window", defaultDir: "asc"}
	driverScope(c, l)
	v := c.r.URL.Query()
	l.like(v.Get("q"), "o.number", "o.customer", "o.city", "o.address")
	if err := c.enumFilter(l, "status", "o.status", orderStatuses); err != nil {
		return nil, err
	}
	if err := c.enumFilter(l, "priority", "o.priority", priorities); err != nil {
		return nil, err
	}
	if err := c.idFilter(l, "depot", "o.depot_id"); err != nil {
		return nil, err
	}
	if err := c.idFilter(l, "route", "s.route_id"); err != nil {
		return nil, err
	}
	if err := c.dateRange(l, "o.window_start"); err != nil {
		return nil, err
	}
	if v.Get("unassigned") == "1" {
		l.and("s.id IS NULL")
	}
	return c.paged(l, func(rows *sql.Rows) (any, error) { return scanOrder(rows) })
}

func (c *Ctx) loadOrder(id int64) (order, error) {
	o, err := scanOrder(c.db.QueryRow("SELECT "+orderColumns+" FROM "+orderFrom+" WHERE o.id=?", id))
	if err == sql.ErrNoRows {
		return o, notFound()
	}
	if err != nil {
		return o, err
	}
	if c.u.Role == "driver" {
		var driver sql.NullInt64
		if o.RouteID != nil {
			_ = c.db.QueryRow("SELECT driver_id FROM routes WHERE id=?", *o.RouteID).Scan(&driver)
		}
		if c.u.DriverID == nil || !driver.Valid || driver.Int64 != *c.u.DriverID {
			return o, notFound()
		}
	}
	return o, nil
}

type stopInfo struct {
	ID          int64   `json:"id"`
	Seq         int     `json:"seq"`
	Status      string  `json:"status"`
	CompletedAt *string `json:"completedAt"`
	OnTime      *bool   `json:"onTime"`
	Note        string  `json:"note"`
}

type orderDetail struct {
	order
	Stop *stopInfo `json:"stop"`
}

// orderDetail is kept in this small form because F3 rewrites it on the new schema; no
// screen reads it until F8.
func (s *Server) orderDetail(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	o, err := c.loadOrder(id)
	if err != nil {
		return nil, err
	}
	d := orderDetail{order: o}
	if o.StopID != nil {
		var st stopInfo
		var done sql.NullString
		var onTime sql.NullInt64
		if err := c.db.QueryRow("SELECT id,seq,status,completed_at,on_time,note FROM stops WHERE id=?", *o.StopID).Scan(&st.ID, &st.Seq, &st.Status, &done, &onTime, &st.Note); err != nil {
			return nil, err
		}
		if done.Valid {
			st.CompletedAt = &done.String
		}
		if onTime.Valid {
			b := onTime.Int64 == 1
			st.OnTime = &b
		}
		d.Stop = &st
	}
	return d, nil
}
