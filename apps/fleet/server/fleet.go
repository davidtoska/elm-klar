package main

import (
	"database/sql"
	"regexp"
	"strconv"
	"strings"
	"time"
)

var vehicleKinds = []string{"van", "truck", "refrigerated", "cargo-bike"}
var vehicleStatuses = []string{"available", "maintenance", "retired"}
var maintenanceKinds = []string{"service", "inspection", "repair", "tires"}
var plateFormat = regexp.MustCompile(`^[A-Z]{2} \d{4,5}$`)

type depot struct {
	ID          int64  `json:"id"`
	Code        string `json:"code"`
	Name        string `json:"name"`
	City        string `json:"city"`
	Vehicles    int    `json:"vehicles"`
	Drivers     int    `json:"drivers"`
	OpenOrders  int    `json:"openOrders"`
	TodayRoutes int    `json:"todayRoutes"`
}

type vehicle struct {
	ID            int64  `json:"id"`
	Plate         string `json:"plate"`
	DepotID       int64  `json:"depotId"`
	DepotName     string `json:"depotName"`
	Kind          string `json:"kind"`
	CapacityKg    int    `json:"capacityKg"`
	Status        string `json:"status"`
	OdometerKm    int    `json:"odometerKm"`
	NextServiceOn string `json:"nextServiceOn"`
	Version       int    `json:"version"`
	UpdatedAt     string `json:"updatedAt"`
}

type maintenanceItem struct {
	ID        int64   `json:"id"`
	VehicleID int64   `json:"vehicleId"`
	Kind      string  `json:"kind"`
	DueOn     string  `json:"dueOn"`
	DoneOn    *string `json:"doneOn"`
	Note      string  `json:"note"`
}

type driver struct {
	ID        int64  `json:"id"`
	Name      string `json:"name"`
	Licence   string `json:"licence"`
	Phone     string `json:"phone"`
	DepotID   int64  `json:"depotId"`
	DepotName string `json:"depotName"`
	Active    bool   `json:"active"`
}

func (s *Server) registerFleet() {
	s.handle("GET /api/depots", s.depotList, "dispatcher", "manager")
	s.handle("GET /api/vehicles", s.vehicleList, "dispatcher", "manager")
	s.handle("GET /api/vehicles/{id}", s.vehicleDetail, "dispatcher", "manager")
	s.handle("POST /api/vehicles", s.vehicleCreate, "manager")
	s.handle("PUT /api/vehicles/{id}", s.vehicleUpdate, "manager")
	s.handle("DELETE /api/vehicles/{id}", s.vehicleDelete, "manager")
	s.handle("POST /api/vehicles/{id}/maintenance", s.maintenanceCreate, "manager")
	s.handle("POST /api/maintenance/{id}/complete", s.maintenanceComplete, "manager")
	s.handle("GET /api/drivers", s.driverList, "dispatcher", "manager")
	s.handle("GET /api/drivers/{id}", s.driverDetail, "dispatcher", "manager")
	s.handle("GET /api/shifts", s.shiftList, "dispatcher", "manager")
}

func (s *Server) depotList(q *request) (any, error) {
	today := s.today()
	rows, err := q.db.Query(`SELECT d.id,d.code,d.name,d.city,
		(SELECT COUNT(*) FROM vehicles v WHERE v.depot_id=d.id AND v.status<>'retired'),
		(SELECT COUNT(*) FROM drivers x WHERE x.depot_id=d.id AND x.active=1),
		(SELECT COUNT(*) FROM orders o WHERE o.depot_id=d.id AND o.status IN ('new','planned','dispatched')),
		(SELECT COUNT(*) FROM routes r WHERE r.depot_id=d.id AND r.planned_on=?)
		FROM depots d ORDER BY d.name`, today)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []depot{}
	for rows.Next() {
		var d depot
		if err := rows.Scan(&d.ID, &d.Code, &d.Name, &d.City, &d.Vehicles, &d.Drivers, &d.OpenOrders, &d.TodayRoutes); err != nil {
			return nil, err
		}
		out = append(out, d)
	}
	return map[string]any{"items": out}, rows.Err()
}

const vehicleSelect = `SELECT v.id,v.plate,v.depot_id,d.name,v.kind,v.capacity_kg,v.status,v.odometer_km,v.next_service_on,v.version,v.updated_at
	FROM vehicles v JOIN depots d ON d.id=v.depot_id`
const vehicleCount = `SELECT COUNT(*) FROM vehicles v`

var vehicleSorts = map[string]string{
	"plate": "v.plate", "depot": "d.name", "kind": "v.kind", "capacity": "v.capacity_kg", "status": "v.status",
	"odometer": "v.odometer_km", "service": "v.next_service_on", "id": "v.id",
}

func scanVehicle(row scanner) (vehicle, error) {
	var v vehicle
	err := row.Scan(&v.ID, &v.Plate, &v.DepotID, &v.DepotName, &v.Kind, &v.CapacityKg, &v.Status, &v.OdometerKm, &v.NextServiceOn, &v.Version, &v.UpdatedAt)
	return v, err
}

func (s *Server) vehicleList(q *request) (any, error) {
	p, err := q.listParams(vehicleSorts, "plate")
	if err != nil {
		return nil, err
	}
	w := &where{}
	v := p.Query
	if text := strings.TrimSpace(v.Get("q")); text != "" {
		w.add(`v.plate LIKE ? ESCAPE '\'`, like(text))
	}
	if st := v.Get("status"); st != "" {
		if !contains(vehicleStatuses, st) {
			return nil, fieldProblem("status", "Unknown status "+st+".")
		}
		w.add("v.status=?", st)
	}
	if k := v.Get("kind"); k != "" {
		if !contains(vehicleKinds, k) {
			return nil, fieldProblem("kind", "Unknown kind "+k+".")
		}
		w.add("v.kind=?", k)
	}
	if id := v.Get("depot"); id != "" {
		n, err := strconv.ParseInt(id, 10, 64)
		if err != nil {
			return nil, fieldProblem("depot", "Depot must be an id.")
		}
		w.add("v.depot_id=?", n)
	}
	if v.Get("serviceDue") == "1" {
		w.add("v.status<>'retired' AND v.next_service_on<=?", s.now().UTC().AddDate(0, 0, 14).Format("2006-01-02"))
	}
	return q.paged(p, vehicleSorts, w, vehicleCount, vehicleSelect, func(rows *sql.Rows) (any, error) { return scanVehicle(rows) })
}

type vehicleDetailOut struct {
	vehicle
	Maintenance []maintenanceItem `json:"maintenance"`
	Routes      []routeSummary    `json:"routes"`
}

func (q *request) loadVehicle(id int64) (vehicle, error) {
	v, err := scanVehicle(q.db.QueryRow(vehicleSelect+" WHERE v.id=?", id))
	if err == sql.ErrNoRows {
		return v, notFound()
	}
	return v, err
}

func (q *request) loadMaintenance(vehicleID int64) ([]maintenanceItem, error) {
	rows, err := q.db.Query("SELECT id,vehicle_id,kind,due_on,done_on,note FROM maintenance WHERE vehicle_id=? ORDER BY due_on DESC, id DESC", vehicleID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []maintenanceItem{}
	for rows.Next() {
		var m maintenanceItem
		var done sql.NullString
		if err := rows.Scan(&m.ID, &m.VehicleID, &m.Kind, &m.DueOn, &done, &m.Note); err != nil {
			return nil, err
		}
		if done.Valid {
			m.DoneOn = &done.String
		}
		out = append(out, m)
	}
	return out, rows.Err()
}

func (s *Server) vehicleDetail(q *request) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	v, err := q.loadVehicle(id)
	if err != nil {
		return nil, err
	}
	out := vehicleDetailOut{vehicle: v}
	if out.Maintenance, err = q.loadMaintenance(id); err != nil {
		return nil, err
	}
	if out.Routes, err = q.routeSummaries("WHERE r.vehicle_id=? ORDER BY r.planned_on DESC LIMIT 10", id); err != nil {
		return nil, err
	}
	return out, nil
}

type vehicleInput struct {
	Plate         string `json:"plate"`
	DepotID       int64  `json:"depotId"`
	Kind          string `json:"kind"`
	CapacityKg    int    `json:"capacityKg"`
	Status        string `json:"status"`
	OdometerKm    int    `json:"odometerKm"`
	NextServiceOn string `json:"nextServiceOn"`
	Version       int    `json:"version"`
}

func (q *request) validateVehicle(in *vehicleInput, selfID int64) error {
	var f []fieldError
	in.Plate = strings.ToUpper(strings.TrimSpace(in.Plate))
	if !plateFormat.MatchString(in.Plate) {
		f = append(f, fieldError{"plate", "Use two letters, a space and four or five digits, like AB 12345."})
	} else {
		var n int
		_ = q.db.QueryRow("SELECT COUNT(*) FROM vehicles WHERE plate=? AND id<>?", in.Plate, selfID).Scan(&n)
		if n > 0 {
			f = append(f, fieldError{"plate", "Another vehicle has this plate."})
		}
	}
	var depots int
	_ = q.db.QueryRow("SELECT COUNT(*) FROM depots WHERE id=?", in.DepotID).Scan(&depots)
	if depots == 0 {
		f = append(f, fieldError{"depotId", "Choose a depot."})
	}
	if !contains(vehicleKinds, in.Kind) {
		f = append(f, fieldError{"kind", "Choose van, truck, refrigerated or cargo-bike."})
	}
	if in.CapacityKg < 20 || in.CapacityKg > 30000 {
		f = append(f, fieldError{"capacityKg", "Capacity must be between 20 and 30000 kg."})
	}
	if in.Status == "" {
		in.Status = "available"
	}
	if !contains(vehicleStatuses, in.Status) {
		f = append(f, fieldError{"status", "Choose available, maintenance or retired."})
	}
	if in.OdometerKm < 0 {
		f = append(f, fieldError{"odometerKm", "The odometer cannot be negative."})
	}
	if !isDate(in.NextServiceOn) {
		f = append(f, fieldError{"nextServiceOn", "Use a date like 2026-12-01."})
	}
	if len(f) > 0 {
		return validation(f...)
	}
	return nil
}

func (s *Server) vehicleCreate(q *request) (any, error) {
	var in vehicleInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	if err := q.validateVehicle(&in, 0); err != nil {
		return nil, err
	}
	now := s.now().UTC().Format(time.RFC3339)
	res, err := q.db.Exec(`INSERT INTO vehicles(plate,depot_id,kind,capacity_kg,status,odometer_km,next_service_on,version,created_at,updated_at) VALUES(?,?,?,?,?,?,?,1,?,?)`,
		in.Plate, in.DepotID, in.Kind, in.CapacityKg, in.Status, in.OdometerKm, in.NextServiceOn, now, now)
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	q.audit("create", "vehicle", id, in.Plate)
	q.status = 201
	return q.loadVehicle(id)
}

func (s *Server) vehicleUpdate(q *request) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	var in vehicleInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	cur, err := q.loadVehicle(id)
	if err != nil {
		return nil, err
	}
	if err := q.validateVehicle(&in, id); err != nil {
		return nil, err
	}
	if in.Version != cur.Version {
		return nil, conflict("Someone else changed this vehicle. Reload it and try again.")
	}
	if in.Status == "retired" {
		var open int
		_ = q.db.QueryRow("SELECT COUNT(*) FROM routes WHERE vehicle_id=? AND planned_on>=? AND status<>'completed'", id, s.today()).Scan(&open)
		if open > 0 {
			return nil, fieldProblem("status", "The vehicle is on upcoming routes; reassign them first.")
		}
	}
	_, err = q.db.Exec(`UPDATE vehicles SET plate=?,depot_id=?,kind=?,capacity_kg=?,status=?,odometer_km=?,next_service_on=?,version=version+1,updated_at=? WHERE id=?`,
		in.Plate, in.DepotID, in.Kind, in.CapacityKg, in.Status, in.OdometerKm, in.NextServiceOn, s.now().UTC().Format(time.RFC3339), id)
	if err != nil {
		return nil, err
	}
	q.audit("update", "vehicle", id, in.Plate)
	return q.loadVehicle(id)
}

func (s *Server) vehicleDelete(q *request) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	cur, err := q.loadVehicle(id)
	if err != nil {
		return nil, err
	}
	var used int
	_ = q.db.QueryRow("SELECT (SELECT COUNT(*) FROM routes WHERE vehicle_id=?)+(SELECT COUNT(*) FROM shifts WHERE vehicle_id=?)", id, id).Scan(&used)
	if used > 0 {
		return nil, conflict("The vehicle has route history; retire it instead of deleting it.")
	}
	if _, err := q.db.Exec("DELETE FROM maintenance WHERE vehicle_id=?", id); err != nil {
		return nil, err
	}
	if _, err := q.db.Exec("DELETE FROM vehicles WHERE id=?", id); err != nil {
		return nil, err
	}
	q.audit("delete", "vehicle", id, cur.Plate)
	return nil, nil
}

func (s *Server) maintenanceCreate(q *request) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	var in struct {
		Kind  string `json:"kind"`
		DueOn string `json:"dueOn"`
		Note  string `json:"note"`
	}
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	v, err := q.loadVehicle(id)
	if err != nil {
		return nil, err
	}
	var f []fieldError
	if !contains(maintenanceKinds, in.Kind) {
		f = append(f, fieldError{"kind", "Choose service, inspection, repair or tires."})
	}
	if !isDate(in.DueOn) {
		f = append(f, fieldError{"dueOn", "Use a date like 2026-12-01."})
	}
	if len(in.Note) > 500 {
		f = append(f, fieldError{"note", "Use at most 500 characters."})
	}
	if len(f) > 0 {
		return nil, validation(f...)
	}
	res, err := q.db.Exec("INSERT INTO maintenance(vehicle_id,kind,due_on,note) VALUES(?,?,?,?)", id, in.Kind, in.DueOn, in.Note)
	if err != nil {
		return nil, err
	}
	mid, _ := res.LastInsertId()
	if in.Kind == "repair" && v.Status == "available" {
		if _, err := q.db.Exec("UPDATE vehicles SET status='maintenance',version=version+1,updated_at=? WHERE id=?", s.now().UTC().Format(time.RFC3339), id); err != nil {
			return nil, err
		}
	}
	q.audit("schedule", "maintenance", mid, v.Plate+" "+in.Kind+" due "+in.DueOn)
	q.status = 201
	return q.maintenanceItems(id)
}

func (s *Server) maintenanceComplete(q *request) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	var vehicleID int64
	var kind string
	var done sql.NullString
	err = q.db.QueryRow("SELECT vehicle_id,kind,done_on FROM maintenance WHERE id=?", id).Scan(&vehicleID, &kind, &done)
	if err == sql.ErrNoRows {
		return nil, notFound()
	}
	if err != nil {
		return nil, err
	}
	if done.Valid {
		return nil, conflict("This maintenance is already done.")
	}
	today := s.today()
	now := s.now().UTC().Format(time.RFC3339)
	if _, err := q.db.Exec("UPDATE maintenance SET done_on=? WHERE id=?", today, id); err != nil {
		return nil, err
	}
	if kind == "service" || kind == "inspection" {
		next := s.now().UTC().AddDate(0, 6, 0).Format("2006-01-02")
		if _, err := q.db.Exec("UPDATE vehicles SET next_service_on=?,version=version+1,updated_at=? WHERE id=?", next, now, vehicleID); err != nil {
			return nil, err
		}
	}
	var openRepairs int
	_ = q.db.QueryRow("SELECT COUNT(*) FROM maintenance WHERE vehicle_id=? AND kind='repair' AND done_on IS NULL", vehicleID).Scan(&openRepairs)
	if openRepairs == 0 {
		if _, err := q.db.Exec("UPDATE vehicles SET status='available',version=version+1,updated_at=? WHERE id=? AND status='maintenance'", now, vehicleID); err != nil {
			return nil, err
		}
	}
	q.audit("complete", "maintenance", id, kind)
	return q.maintenanceItems(vehicleID)
}

func (q *request) maintenanceItems(vehicleID int64) (any, error) {
	items, err := q.loadMaintenance(vehicleID)
	return map[string]any{"items": items}, err
}

var driverSorts = map[string]string{"name": "x.name", "depot": "d.name", "licence": "x.licence", "id": "x.id"}

const driverSelect = `SELECT x.id,x.name,x.licence,x.phone,x.depot_id,d.name,x.active FROM drivers x JOIN depots d ON d.id=x.depot_id`

func scanDriver(row scanner) (driver, error) {
	var x driver
	var active int
	err := row.Scan(&x.ID, &x.Name, &x.Licence, &x.Phone, &x.DepotID, &x.DepotName, &active)
	x.Active = active == 1
	return x, err
}

func (s *Server) driverList(q *request) (any, error) {
	p, err := q.listParams(driverSorts, "name")
	if err != nil {
		return nil, err
	}
	w := &where{}
	if text := strings.TrimSpace(p.Query.Get("q")); text != "" {
		w.add(`x.name LIKE ? ESCAPE '\'`, like(text))
	}
	if id := p.Query.Get("depot"); id != "" {
		n, err := strconv.ParseInt(id, 10, 64)
		if err != nil {
			return nil, fieldProblem("depot", "Depot must be an id.")
		}
		w.add("x.depot_id=?", n)
	}
	switch p.Query.Get("active") {
	case "1":
		w.add("x.active=1")
	case "0":
		w.add("x.active=0")
	}
	return q.paged(p, driverSorts, w, "SELECT COUNT(*) FROM drivers x", driverSelect, func(rows *sql.Rows) (any, error) { return scanDriver(rows) })
}

func (s *Server) driverDetail(q *request) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	x, err := scanDriver(q.db.QueryRow(driverSelect+" WHERE x.id=?", id))
	if err == sql.ErrNoRows {
		return nil, notFound()
	}
	if err != nil {
		return nil, err
	}
	routes, err := q.routeSummaries("WHERE r.driver_id=? ORDER BY r.planned_on DESC LIMIT 10", id)
	if err != nil {
		return nil, err
	}
	return map[string]any{"driver": x, "routes": routes}, nil
}

type shift struct {
	ID         int64  `json:"id"`
	DriverID   int64  `json:"driverId"`
	DriverName string `json:"driverName"`
	VehicleID  int64  `json:"vehicleId"`
	Plate      string `json:"plate"`
	RouteID    *int64 `json:"routeId"`
	DepotID    int64  `json:"depotId"`
	StartsAt   string `json:"startsAt"`
	EndsAt     string `json:"endsAt"`
}

func (s *Server) shiftList(q *request) (any, error) {
	v := q.r.URL.Query()
	from, to := v.Get("from"), v.Get("to")
	if !isDate(from) || !isDate(to) {
		return nil, validation(fieldError{"from", "Give from and to as dates like 2026-12-01."})
	}
	a, _ := time.Parse("2006-01-02", from)
	b, _ := time.Parse("2006-01-02", to)
	if b.Before(a) || b.Sub(a) > 14*24*time.Hour {
		return nil, fieldProblem("to", "The range must be 0 to 14 days.")
	}
	w := &where{}
	w.add("sh.starts_at>=? AND sh.starts_at<?", from, nextDay(to))
	if id := v.Get("depot"); id != "" {
		n, err := strconv.ParseInt(id, 10, 64)
		if err != nil {
			return nil, fieldProblem("depot", "Depot must be an id.")
		}
		w.add("x.depot_id=?", n)
	}
	rows, err := q.db.Query(`SELECT sh.id,sh.driver_id,x.name,sh.vehicle_id,ve.plate,sh.route_id,x.depot_id,sh.starts_at,sh.ends_at
		FROM shifts sh JOIN drivers x ON x.id=sh.driver_id JOIN vehicles ve ON ve.id=sh.vehicle_id`+w.sql()+" ORDER BY sh.starts_at, sh.id LIMIT 3000", w.args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []shift{}
	for rows.Next() {
		var sh shift
		var route sql.NullInt64
		if err := rows.Scan(&sh.ID, &sh.DriverID, &sh.DriverName, &sh.VehicleID, &sh.Plate, &route, &sh.DepotID, &sh.StartsAt, &sh.EndsAt); err != nil {
			return nil, err
		}
		if route.Valid {
			sh.RouteID = &route.Int64
		}
		out = append(out, sh)
	}
	return map[string]any{"items": out}, rows.Err()
}
