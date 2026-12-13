package main

import (
	"database/sql"
	"fmt"
	"strconv"
	"strings"
	"time"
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

const orderSelect = `SELECT o.id,o.number,o.customer,o.address,o.city,o.depot_id,d.name,o.status,o.window_start,o.window_end,
	o.weight_kg,o.priority,o.version,o.created_at,o.updated_at,s.route_id,r.code,s.id
	FROM orders o JOIN depots d ON d.id=o.depot_id LEFT JOIN stops s ON s.order_id=o.id LEFT JOIN routes r ON r.id=s.route_id`

const orderCount = `SELECT COUNT(*) FROM orders o LEFT JOIN stops s ON s.order_id=o.id LEFT JOIN routes r ON r.id=s.route_id`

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

func (s *Server) registerOrders() {
	s.handle("GET /api/orders", s.orderList)
	s.handle("GET /api/orders/{id}", s.orderDetail)
	s.handle("POST /api/orders", s.orderCreate, "dispatcher", "manager")
	s.handle("PUT /api/orders/{id}", s.orderUpdate, "dispatcher", "manager")
	s.handle("DELETE /api/orders/{id}", s.orderDelete, "manager")
	s.handle("POST /api/orders/{id}/assign", s.orderAssign, "dispatcher", "manager")
	s.handle("DELETE /api/orders/{id}/assign", s.orderUnassign, "dispatcher", "manager")
}

// driverScope limits a driver to the orders on their own routes.
func driverScope(q *request, w *where) {
	if q.u.Role != "driver" {
		return
	}
	if q.u.DriverID == nil {
		w.add("1=0")
		return
	}
	w.add("r.driver_id=?", *q.u.DriverID)
}

func (s *Server) orderList(q *request) (any, error) {
	p, err := q.listParams(orderSorts, "window")
	if err != nil {
		return nil, err
	}
	w := &where{}
	driverScope(q, w)
	v := p.Query
	if text := strings.TrimSpace(v.Get("q")); text != "" {
		l := like(text)
		w.add(`(o.number LIKE ? ESCAPE '\' OR o.customer LIKE ? ESCAPE '\' OR o.city LIKE ? ESCAPE '\' OR o.address LIKE ? ESCAPE '\')`, l, l, l, l)
	}
	if list := splitList(v.Get("status")); len(list) > 0 {
		for _, st := range list {
			if !contains(orderStatuses, st) {
				return nil, fieldProblem("status", "Unknown status "+st+".")
			}
		}
		w.add("o.status IN ("+placeholders(len(list))+")", toAny(list)...)
	}
	if id := v.Get("depot"); id != "" {
		n, err := strconv.ParseInt(id, 10, 64)
		if err != nil {
			return nil, fieldProblem("depot", "Depot must be an id.")
		}
		w.add("o.depot_id=?", n)
	}
	if pr := v.Get("priority"); pr != "" {
		if !contains(priorities, pr) {
			return nil, fieldProblem("priority", "Unknown priority "+pr+".")
		}
		w.add("o.priority=?", pr)
	}
	if d := v.Get("from"); d != "" {
		if !isDate(d) {
			return nil, fieldProblem("from", "Use a date like 2026-12-01.")
		}
		w.add("o.window_start>=?", d)
	}
	if d := v.Get("to"); d != "" {
		if !isDate(d) {
			return nil, fieldProblem("to", "Use a date like 2026-12-01.")
		}
		w.add("o.window_start<?", nextDay(d))
	}
	if id := v.Get("route"); id != "" {
		n, err := strconv.ParseInt(id, 10, 64)
		if err != nil {
			return nil, fieldProblem("route", "Route must be an id.")
		}
		w.add("s.route_id=?", n)
	}
	if v.Get("unassigned") == "1" {
		w.add("s.id IS NULL")
	}
	return q.paged(p, orderSorts, w, orderCount, orderSelect, func(rows *sql.Rows) (any, error) { return scanOrder(rows) })
}

func splitList(v string) []string {
	var out []string
	for _, part := range strings.Split(v, ",") {
		if part = strings.TrimSpace(part); part != "" {
			out = append(out, part)
		}
	}
	return out
}

func placeholders(n int) string { return strings.TrimSuffix(strings.Repeat("?,", n), ",") }

func toAny(list []string) []any {
	out := make([]any, len(list))
	for i, v := range list {
		out[i] = v
	}
	return out
}

func nextDay(d string) string {
	t, _ := time.Parse("2006-01-02", d)
	return t.AddDate(0, 0, 1).Format("2006-01-02")
}

func (q *request) loadOrder(id int64) (order, error) {
	o, err := scanOrder(q.db.QueryRow(orderSelect+" WHERE o.id=?", id))
	if err == sql.ErrNoRows {
		return o, notFound()
	}
	if err != nil {
		return o, err
	}
	if q.u.Role == "driver" {
		var driver sql.NullInt64
		if o.RouteID != nil {
			_ = q.db.QueryRow("SELECT driver_id FROM routes WHERE id=?", *o.RouteID).Scan(&driver)
		}
		if q.u.DriverID == nil || !driver.Valid || driver.Int64 != *q.u.DriverID {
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
	Stop       *stopInfo   `json:"stop"`
	Exceptions []exception `json:"exceptions"`
	Files      []podFile   `json:"files"`
}

func (s *Server) orderDetail(q *request) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	return q.orderDetailOf(id)
}

func (q *request) orderDetailOf(id int64) (any, error) {
	o, err := q.loadOrder(id)
	if err != nil {
		return nil, err
	}
	d := orderDetail{order: o, Exceptions: []exception{}, Files: []podFile{}}
	if o.StopID != nil {
		var st stopInfo
		var done sql.NullString
		var onTime sql.NullInt64
		if err := q.db.QueryRow("SELECT id,seq,status,completed_at,on_time,note FROM stops WHERE id=?", *o.StopID).Scan(&st.ID, &st.Seq, &st.Status, &done, &onTime, &st.Note); err != nil {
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
		if d.Files, err = q.loadFiles(st.ID); err != nil {
			return nil, err
		}
	}
	if d.Exceptions, err = q.loadExceptions(o.ID); err != nil {
		return nil, err
	}
	return d, nil
}

type orderInput struct {
	Customer    string `json:"customer"`
	Address     string `json:"address"`
	City        string `json:"city"`
	DepotID     int64  `json:"depotId"`
	WindowStart string `json:"windowStart"`
	WindowEnd   string `json:"windowEnd"`
	WeightKg    int    `json:"weightKg"`
	Priority    string `json:"priority"`
	Version     int    `json:"version"`
}

func (q *request) validateOrder(in *orderInput) error {
	var f []fieldError
	in.Customer, in.Address, in.City = strings.TrimSpace(in.Customer), strings.TrimSpace(in.Address), strings.TrimSpace(in.City)
	if in.Customer == "" {
		f = append(f, fieldError{"customer", "Enter the customer."})
	} else if len(in.Customer) > 120 {
		f = append(f, fieldError{"customer", "Use at most 120 characters."})
	}
	if in.Address == "" {
		f = append(f, fieldError{"address", "Enter the delivery address."})
	}
	if in.City == "" {
		f = append(f, fieldError{"city", "Enter the city."})
	}
	var depots int
	_ = q.db.QueryRow("SELECT COUNT(*) FROM depots WHERE id=?", in.DepotID).Scan(&depots)
	if depots == 0 {
		f = append(f, fieldError{"depotId", "Choose a depot."})
	}
	start, e1 := time.Parse(time.RFC3339, in.WindowStart)
	end, e2 := time.Parse(time.RFC3339, in.WindowEnd)
	if e1 != nil {
		f = append(f, fieldError{"windowStart", "Use a time like 2026-12-01T08:00:00Z."})
	}
	if e2 != nil {
		f = append(f, fieldError{"windowEnd", "Use a time like 2026-12-01T10:00:00Z."})
	}
	if e1 == nil && e2 == nil {
		if !end.After(start) {
			f = append(f, fieldError{"windowEnd", "The window must end after it starts."})
		} else if end.Sub(start) > 12*time.Hour {
			f = append(f, fieldError{"windowEnd", "A window may be at most 12 hours."})
		}
	}
	if in.WeightKg < 1 || in.WeightKg > 20000 {
		f = append(f, fieldError{"weightKg", "Weight must be between 1 and 20000 kg."})
	}
	if in.Priority == "" {
		in.Priority = "normal"
	}
	if !contains(priorities, in.Priority) {
		f = append(f, fieldError{"priority", "Choose low, normal, high or urgent."})
	}
	if len(f) > 0 {
		return validation(f...)
	}
	return nil
}

func (s *Server) orderCreate(q *request) (any, error) {
	var in orderInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	if err := q.validateOrder(&in); err != nil {
		return nil, err
	}
	var next int64
	if err := q.db.QueryRow("SELECT COALESCE(MAX(id),0)+1 FROM orders").Scan(&next); err != nil {
		return nil, err
	}
	now := s.now().UTC().Format(time.RFC3339)
	number := fmt.Sprintf("FL-%06d", next)
	res, err := q.db.Exec(`INSERT INTO orders(number,customer,address,city,depot_id,status,window_start,window_end,weight_kg,priority,version,created_at,updated_at)
		VALUES(?,?,?,?,?,'new',?,?,?,?,1,?,?)`, number, in.Customer, in.Address, in.City, in.DepotID, in.WindowStart, in.WindowEnd, in.WeightKg, in.Priority, now, now)
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	q.audit("create", "order", id, number+" for "+in.Customer)
	q.status = 201
	return q.loadOrder(id)
}

func (s *Server) orderUpdate(q *request) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	var in orderInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	cur, err := q.loadOrder(id)
	if err != nil {
		return nil, err
	}
	if err := q.validateOrder(&in); err != nil {
		return nil, err
	}
	if cur.Status != "new" && cur.Status != "planned" {
		return nil, apiError(409, "locked", "A dispatched or finished order can no longer be edited.")
	}
	if in.Version != cur.Version {
		return nil, conflict("Someone else changed this order. Reload it and try again.")
	}
	if cur.RouteID != nil && in.DepotID != cur.DepotID {
		return nil, fieldProblem("depotId", "Unassign the order before changing its depot.")
	}
	res, err := q.db.Exec(`UPDATE orders SET customer=?,address=?,city=?,depot_id=?,window_start=?,window_end=?,weight_kg=?,priority=?,version=version+1,updated_at=?
		WHERE id=? AND version=?`, in.Customer, in.Address, in.City, in.DepotID, in.WindowStart, in.WindowEnd, in.WeightKg, in.Priority, s.now().UTC().Format(time.RFC3339), id, in.Version)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return nil, conflict("Someone else changed this order. Reload it and try again.")
	}
	q.audit("update", "order", id, cur.Number)
	return q.loadOrder(id)
}

func (s *Server) orderDelete(q *request) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	cur, err := q.loadOrder(id)
	if err != nil {
		return nil, err
	}
	if cur.Status != "new" {
		return nil, apiError(409, "locked", "Only an unassigned new order can be deleted.")
	}
	if _, err := q.db.Exec("DELETE FROM exceptions WHERE order_id=?", id); err != nil {
		return nil, err
	}
	if _, err := q.db.Exec("DELETE FROM orders WHERE id=?", id); err != nil {
		return nil, err
	}
	q.audit("delete", "order", id, cur.Number)
	return nil, nil
}

func (s *Server) orderAssign(q *request) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	var in struct {
		RouteID int64 `json:"routeId"`
	}
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	o, err := q.loadOrder(id)
	if err != nil {
		return nil, err
	}
	if o.Status != "new" {
		return nil, conflict("Only a new order can be assigned to a route.")
	}
	var depot int64
	var status, day string
	var capacity int
	err = q.db.QueryRow(`SELECT r.depot_id,r.status,r.planned_on,v.capacity_kg FROM routes r JOIN vehicles v ON v.id=r.vehicle_id WHERE r.id=?`, in.RouteID).Scan(&depot, &status, &day, &capacity)
	if err == sql.ErrNoRows {
		return nil, fieldProblem("routeId", "Choose an existing route.")
	}
	if err != nil {
		return nil, err
	}
	if status != "draft" && status != "planned" {
		return nil, fieldProblem("routeId", "Orders can only be added to a draft or planned route.")
	}
	if depot != o.DepotID {
		return nil, fieldProblem("routeId", "The route belongs to another depot.")
	}
	if !strings.HasPrefix(o.WindowStart, day) {
		return nil, fieldProblem("routeId", "The order's time window is not on the route's day ("+day+").")
	}
	var load, seq int
	if err := q.db.QueryRow(`SELECT COALESCE(SUM(o.weight_kg),0),COALESCE(MAX(s.seq),0) FROM stops s JOIN orders o ON o.id=s.order_id WHERE s.route_id=?`, in.RouteID).Scan(&load, &seq); err != nil {
		return nil, err
	}
	if load+o.WeightKg > capacity {
		return nil, fieldProblem("routeId", fmt.Sprintf("The load would be %d kg; the vehicle carries %d kg.", load+o.WeightKg, capacity))
	}
	if _, err := q.db.Exec("INSERT INTO stops(order_id,route_id,seq,status) VALUES(?,?,?,'pending')", id, in.RouteID, seq+1); err != nil {
		return nil, err
	}
	if _, err := q.db.Exec("UPDATE orders SET status='planned',version=version+1,updated_at=? WHERE id=?", s.now().UTC().Format(time.RFC3339), id); err != nil {
		return nil, err
	}
	q.audit("assign", "order", id, fmt.Sprintf("%s to route %d", o.Number, in.RouteID))
	return q.loadOrder(id)
}

func (s *Server) orderUnassign(q *request) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	o, err := q.loadOrder(id)
	if err != nil {
		return nil, err
	}
	if o.Status != "planned" || o.RouteID == nil {
		return nil, conflict("Only a planned order can be unassigned.")
	}
	var status string
	if err := q.db.QueryRow("SELECT status FROM routes WHERE id=?", *o.RouteID).Scan(&status); err != nil {
		return nil, err
	}
	if status != "draft" && status != "planned" {
		return nil, conflict("The route is already dispatched.")
	}
	if _, err := q.db.Exec("DELETE FROM stops WHERE id=?", *o.StopID); err != nil {
		return nil, err
	}
	if _, err := q.db.Exec("UPDATE orders SET status='new',version=version+1,updated_at=? WHERE id=?", s.now().UTC().Format(time.RFC3339), id); err != nil {
		return nil, err
	}
	q.audit("unassign", "order", id, o.Number)
	return q.loadOrder(id)
}
