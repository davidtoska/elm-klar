package main

import (
	"database/sql"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"
)

var routeStatuses = []string{"draft", "planned", "dispatched", "in_progress", "completed"}

// routeFlow lists the moves a route may make and who may make them.
var routeFlow = map[string]map[string]bool{
	"draft":       {"planned": false},
	"planned":     {"draft": false, "dispatched": false},
	"dispatched":  {"in_progress": true},
	"in_progress": {"completed": true},
}

type routeSummary struct {
	ID         int64  `json:"id"`
	Code       string `json:"code"`
	DepotID    int64  `json:"depotId"`
	DepotName  string `json:"depotName"`
	DriverID   int64  `json:"driverId"`
	DriverName string `json:"driverName"`
	VehicleID  int64  `json:"vehicleId"`
	Plate      string `json:"plate"`
	PlannedOn  string `json:"plannedOn"`
	Status     string `json:"status"`
	CapacityKg int    `json:"capacityKg"`
	Stops      int    `json:"stops"`
	DoneStops  int    `json:"doneStops"`
	LoadKg     int    `json:"loadKg"`
	Version    int    `json:"version"`
}

const routeSelect = `SELECT r.id,r.code,r.depot_id,d.name,r.driver_id,x.name,r.vehicle_id,v.plate,r.planned_on,r.status,v.capacity_kg,
	(SELECT COUNT(*) FROM stops s WHERE s.route_id=r.id),
	(SELECT COUNT(*) FROM stops s WHERE s.route_id=r.id AND s.status<>'pending'),
	(SELECT COALESCE(SUM(o.weight_kg),0) FROM stops s JOIN orders o ON o.id=s.order_id WHERE s.route_id=r.id),r.version
	FROM routes r JOIN depots d ON d.id=r.depot_id JOIN drivers x ON x.id=r.driver_id JOIN vehicles v ON v.id=r.vehicle_id`

const routeCount = `SELECT COUNT(*) FROM routes r`

func scanRoute(row scanner) (routeSummary, error) {
	var r routeSummary
	err := row.Scan(&r.ID, &r.Code, &r.DepotID, &r.DepotName, &r.DriverID, &r.DriverName, &r.VehicleID, &r.Plate, &r.PlannedOn, &r.Status, &r.CapacityKg, &r.Stops, &r.DoneStops, &r.LoadKg, &r.Version)
	return r, err
}

func (q *request) routeSummaries(tail string, args ...any) ([]routeSummary, error) {
	rows, err := q.db.Query(routeSelect+" "+tail, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []routeSummary{}
	for rows.Next() {
		r, err := scanRoute(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, r)
	}
	return out, rows.Err()
}

func (s *Server) registerRoutes() {
	s.handle("GET /api/routes", s.routeList)
	s.handle("GET /api/routes/{id}", s.routeDetail)
	s.handle("POST /api/routes", s.routeCreate, "dispatcher", "manager")
	s.handle("PUT /api/routes/{id}/status", s.routeStatus)
	s.handle("POST /api/stops/{id}/result", s.stopResult)
	s.handle("POST /api/stops/{id}/files", s.fileUpload)
	s.handle("GET /api/files/{id}", s.fileDownload)
	s.handle("GET /api/exceptions", s.exceptionList, "dispatcher", "manager")
	s.handle("POST /api/exceptions/{id}/resolve", s.exceptionResolve, "dispatcher", "manager")
}

var routeSorts = map[string]string{"code": "r.code", "day": "r.planned_on", "depot": "d.name", "status": "r.status", "driver": "x.name", "plate": "v.plate", "id": "r.id"}

func (s *Server) routeList(q *request) (any, error) {
	p, err := q.listParams(routeSorts, "day")
	if err != nil {
		return nil, err
	}
	w := &where{}
	if q.u.Role == "driver" {
		if q.u.DriverID == nil {
			w.add("1=0")
		} else {
			w.add("r.driver_id=?", *q.u.DriverID)
		}
	}
	v := p.Query
	if d := v.Get("day"); d != "" {
		if !isDate(d) {
			return nil, fieldProblem("day", "Use a date like 2026-12-01.")
		}
		w.add("r.planned_on=?", d)
	}
	if st := v.Get("status"); st != "" {
		if !contains(routeStatuses, st) {
			return nil, fieldProblem("status", "Unknown status "+st+".")
		}
		w.add("r.status=?", st)
	}
	if id := v.Get("depot"); id != "" {
		n, err := strconv.ParseInt(id, 10, 64)
		if err != nil {
			return nil, fieldProblem("depot", "Depot must be an id.")
		}
		w.add("r.depot_id=?", n)
	}
	if text := strings.TrimSpace(v.Get("q")); text != "" {
		w.add(`(r.code LIKE ? ESCAPE '\' OR x.name LIKE ? ESCAPE '\' OR v.plate LIKE ? ESCAPE '\')`, like(text), like(text), like(text))
	}
	// the count query needs the joins that the filters use
	count := routeCount + " JOIN drivers x ON x.id=r.driver_id JOIN vehicles v ON v.id=r.vehicle_id JOIN depots d ON d.id=r.depot_id"
	return q.paged(p, routeSorts, w, count, routeSelect, func(rows *sql.Rows) (any, error) { return scanRoute(rows) })
}

type routeStop struct {
	StopID      int64   `json:"stopId"`
	Seq         int     `json:"seq"`
	Status      string  `json:"status"`
	CompletedAt *string `json:"completedAt"`
	OnTime      *bool   `json:"onTime"`
	OrderID     int64   `json:"orderId"`
	Number      string  `json:"number"`
	Customer    string  `json:"customer"`
	Address     string  `json:"address"`
	City        string  `json:"city"`
	WindowStart string  `json:"windowStart"`
	WindowEnd   string  `json:"windowEnd"`
	WeightKg    int     `json:"weightKg"`
}

func (q *request) loadRoute(id int64) (routeSummary, error) {
	r, err := scanRoute(q.db.QueryRow(routeSelect+" WHERE r.id=?", id))
	if err == sql.ErrNoRows {
		return r, notFound()
	}
	if err != nil {
		return r, err
	}
	if q.u.Role == "driver" && (q.u.DriverID == nil || *q.u.DriverID != r.DriverID) {
		return r, notFound()
	}
	return r, nil
}

func (s *Server) routeDetail(q *request) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	r, err := q.loadRoute(id)
	if err != nil {
		return nil, err
	}
	rows, err := q.db.Query(`SELECT s.id,s.seq,s.status,s.completed_at,s.on_time,o.id,o.number,o.customer,o.address,o.city,o.window_start,o.window_end,o.weight_kg
		FROM stops s JOIN orders o ON o.id=s.order_id WHERE s.route_id=? ORDER BY s.seq`, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	stops := []routeStop{}
	for rows.Next() {
		var st routeStop
		var done sql.NullString
		var onTime sql.NullInt64
		if err := rows.Scan(&st.StopID, &st.Seq, &st.Status, &done, &onTime, &st.OrderID, &st.Number, &st.Customer, &st.Address, &st.City, &st.WindowStart, &st.WindowEnd, &st.WeightKg); err != nil {
			return nil, err
		}
		if done.Valid {
			st.CompletedAt = &done.String
		}
		if onTime.Valid {
			b := onTime.Int64 == 1
			st.OnTime = &b
		}
		stops = append(stops, st)
	}
	return map[string]any{"route": r, "stops": stops}, rows.Err()
}

func (s *Server) routeCreate(q *request) (any, error) {
	var in struct {
		DepotID   int64  `json:"depotId"`
		DriverID  int64  `json:"driverId"`
		VehicleID int64  `json:"vehicleId"`
		PlannedOn string `json:"plannedOn"`
	}
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	var f []fieldError
	var depotCode string
	if err := q.db.QueryRow("SELECT code FROM depots WHERE id=?", in.DepotID).Scan(&depotCode); err != nil {
		f = append(f, fieldError{"depotId", "Choose a depot."})
	}
	if !isDate(in.PlannedOn) {
		f = append(f, fieldError{"plannedOn", "Use a date like 2026-12-01."})
	} else if in.PlannedOn < s.today() {
		f = append(f, fieldError{"plannedOn", "A route cannot be planned in the past."})
	}
	var dDepot int64
	var active int
	if err := q.db.QueryRow("SELECT depot_id,active FROM drivers WHERE id=?", in.DriverID).Scan(&dDepot, &active); err != nil {
		f = append(f, fieldError{"driverId", "Choose a driver."})
	} else if active != 1 {
		f = append(f, fieldError{"driverId", "This driver is not active."})
	} else if dDepot != in.DepotID {
		f = append(f, fieldError{"driverId", "The driver belongs to another depot."})
	}
	var vDepot int64
	var vStatus string
	if err := q.db.QueryRow("SELECT depot_id,status FROM vehicles WHERE id=?", in.VehicleID).Scan(&vDepot, &vStatus); err != nil {
		f = append(f, fieldError{"vehicleId", "Choose a vehicle."})
	} else if vStatus != "available" {
		f = append(f, fieldError{"vehicleId", "The vehicle is not available (" + vStatus + ")."})
	} else if vDepot != in.DepotID {
		f = append(f, fieldError{"vehicleId", "The vehicle belongs to another depot."})
	}
	if len(f) == 0 {
		var code string
		if err := q.db.QueryRow("SELECT code FROM routes WHERE planned_on=? AND driver_id=?", in.PlannedOn, in.DriverID).Scan(&code); err == nil {
			f = append(f, fieldError{"driverId", "The driver is already on route " + code + " that day."})
		}
		if err := q.db.QueryRow("SELECT code FROM routes WHERE planned_on=? AND vehicle_id=?", in.PlannedOn, in.VehicleID).Scan(&code); err == nil {
			f = append(f, fieldError{"vehicleId", "The vehicle is already on route " + code + " that day."})
		}
	}
	if len(f) > 0 {
		return nil, validation(f...)
	}
	var n int
	_ = q.db.QueryRow("SELECT COUNT(*) FROM routes WHERE planned_on=? AND depot_id=?", in.PlannedOn, in.DepotID).Scan(&n)
	code := fmt.Sprintf("R%s-%s-%02d", strings.ReplaceAll(in.PlannedOn, "-", "")[2:], depotCode, n+1)
	now := s.now().UTC().Format(time.RFC3339)
	res, err := q.db.Exec("INSERT INTO routes(code,depot_id,driver_id,vehicle_id,planned_on,status,created_at) VALUES(?,?,?,?,?,'draft',?)", code, in.DepotID, in.DriverID, in.VehicleID, in.PlannedOn, now)
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if _, err := q.db.Exec("INSERT INTO shifts(driver_id,vehicle_id,route_id,starts_at,ends_at) VALUES(?,?,?,?,?)", in.DriverID, in.VehicleID, id, in.PlannedOn+"T06:00:00Z", in.PlannedOn+"T15:00:00Z"); err != nil {
		return nil, err
	}
	q.audit("create", "route", id, code)
	q.status = 201
	return q.loadRoute(id)
}

func (s *Server) routeStatus(q *request) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	var in struct {
		Status  string `json:"status"`
		Version *int   `json:"version"`
	}
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	r, err := q.loadRoute(id)
	if err != nil {
		return nil, err
	}
	if in.Version != nil && *in.Version != r.Version {
		return nil, conflict(fmt.Sprintf("This route was changed by someone else (version %d, yours %d). Reload the board.", r.Version, *in.Version))
	}
	driverMay, allowed := routeFlow[r.Status][in.Status]
	if !allowed {
		return nil, conflict(fmt.Sprintf("A %s route cannot become %s.", r.Status, in.Status))
	}
	if q.u.Role == "driver" && !driverMay {
		return nil, apiError(403, "forbidden", "Your role may not do this.")
	}
	switch in.Status {
	case "dispatched":
		if r.Stops == 0 {
			return nil, conflict("A route without stops cannot be dispatched.")
		}
		if _, err := q.db.Exec("UPDATE orders SET status='dispatched',version=version+1,updated_at=? WHERE id IN (SELECT order_id FROM stops WHERE route_id=?)", s.now().UTC().Format(time.RFC3339), id); err != nil {
			return nil, err
		}
	case "completed":
		if r.DoneStops < r.Stops {
			return nil, conflict("Record every stop before completing the route.")
		}
	}
	if _, err := q.db.Exec("UPDATE routes SET status=?,version=version+1 WHERE id=?", in.Status, id); err != nil {
		return nil, err
	}
	q.audit("status", "route", id, r.Code+": "+r.Status+" to "+in.Status)
	return q.loadRoute(id)
}

type exception struct {
	ID          int64   `json:"id"`
	OrderID     int64   `json:"orderId"`
	OrderNumber string  `json:"orderNumber"`
	Customer    string  `json:"customer"`
	StopID      *int64  `json:"stopId"`
	Kind        string  `json:"kind"`
	Status      string  `json:"status"`
	Note        string  `json:"note"`
	Resolution  string  `json:"resolution"`
	ReportedBy  string  `json:"reportedBy"`
	CreatedAt   string  `json:"createdAt"`
	ResolvedAt  *string `json:"resolvedAt"`
}

const exceptionSelect = `SELECT e.id,e.order_id,o.number,o.customer,e.stop_id,e.kind,e.status,e.note,e.resolution,e.reported_by,e.created_at,e.resolved_at
	FROM exceptions e JOIN orders o ON o.id=e.order_id`

func scanException(row scanner) (exception, error) {
	var e exception
	var stop sql.NullInt64
	var resolved sql.NullString
	err := row.Scan(&e.ID, &e.OrderID, &e.OrderNumber, &e.Customer, &stop, &e.Kind, &e.Status, &e.Note, &e.Resolution, &e.ReportedBy, &e.CreatedAt, &resolved)
	if stop.Valid {
		e.StopID = &stop.Int64
	}
	if resolved.Valid {
		e.ResolvedAt = &resolved.String
	}
	return e, err
}

func (q *request) loadExceptions(orderID int64) ([]exception, error) {
	rows, err := q.db.Query(exceptionSelect+" WHERE e.order_id=? ORDER BY e.id", orderID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []exception{}
	for rows.Next() {
		e, err := scanException(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, e)
	}
	return out, rows.Err()
}

var exceptionSorts = map[string]string{"created": "e.created_at", "kind": "e.kind", "status": "e.status", "order": "o.number", "customer": "o.customer", "id": "e.id"}
var exceptionKinds = []string{"failed", "late", "damaged"}

func (s *Server) exceptionList(q *request) (any, error) {
	p, err := q.listParams(exceptionSorts, "created")
	if err != nil {
		return nil, err
	}
	if q.r.URL.Query().Get("dir") == "" {
		p.Dir = "desc"
	}
	w := &where{}
	v := p.Query
	if k := v.Get("kind"); k != "" {
		if !contains(exceptionKinds, k) {
			return nil, fieldProblem("kind", "Unknown kind "+k+".")
		}
		w.add("e.kind=?", k)
	}
	if st := v.Get("status"); st != "" {
		if st != "open" && st != "resolved" {
			return nil, fieldProblem("status", "Status must be open or resolved.")
		}
		w.add("e.status=?", st)
	}
	if text := strings.TrimSpace(v.Get("q")); text != "" {
		w.add(`(o.number LIKE ? ESCAPE '\' OR o.customer LIKE ? ESCAPE '\')`, like(text), like(text))
	}
	return q.paged(p, exceptionSorts, w, "SELECT COUNT(*) FROM exceptions e JOIN orders o ON o.id=e.order_id", exceptionSelect, func(rows *sql.Rows) (any, error) { return scanException(rows) })
}

func (s *Server) exceptionResolve(q *request) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	var in struct {
		Resolution string `json:"resolution"`
	}
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	in.Resolution = strings.TrimSpace(in.Resolution)
	if in.Resolution == "" {
		return nil, fieldProblem("resolution", "Say how this was resolved.")
	}
	if len(in.Resolution) > 500 {
		return nil, fieldProblem("resolution", "Use at most 500 characters.")
	}
	var status string
	err = q.db.QueryRow("SELECT status FROM exceptions WHERE id=?", id).Scan(&status)
	if err == sql.ErrNoRows {
		return nil, notFound()
	}
	if err != nil {
		return nil, err
	}
	if status != "open" {
		return nil, conflict("This exception is already resolved.")
	}
	if _, err := q.db.Exec("UPDATE exceptions SET status='resolved',resolution=?,resolved_at=? WHERE id=?", in.Resolution, s.now().UTC().Format(time.RFC3339), id); err != nil {
		return nil, err
	}
	q.audit("resolve", "exception", id, in.Resolution)
	return scanException(q.db.QueryRow(exceptionSelect+" WHERE e.id=?", id))
}

// stopContext loads a stop and checks that this user may record it.
type stopContext struct {
	id, orderID, routeID, driverID int64
	status, routeStatus, windowEnd string
}

func (q *request) loadStop(id int64) (stopContext, error) {
	c := stopContext{id: id}
	err := q.db.QueryRow(`SELECT s.order_id,s.route_id,s.status,r.status,r.driver_id,o.window_end FROM stops s
		JOIN routes r ON r.id=s.route_id JOIN orders o ON o.id=s.order_id WHERE s.id=?`, id).Scan(&c.orderID, &c.routeID, &c.status, &c.routeStatus, &c.driverID, &c.windowEnd)
	if err == sql.ErrNoRows {
		return c, notFound()
	}
	if err != nil {
		return c, err
	}
	if q.u.Role == "driver" && (q.u.DriverID == nil || *q.u.DriverID != c.driverID) {
		return c, notFound()
	}
	return c, nil
}

func (s *Server) stopResult(q *request) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	var in struct {
		Outcome string `json:"outcome"`
		Damaged bool   `json:"damaged"`
		Note    string `json:"note"`
	}
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	c, err := q.loadStop(id)
	if err != nil {
		return nil, err
	}
	in.Note = strings.TrimSpace(in.Note)
	if in.Outcome != "delivered" && in.Outcome != "failed" {
		return nil, fieldProblem("outcome", "Outcome must be delivered or failed.")
	}
	if len(in.Note) > 500 {
		return nil, fieldProblem("note", "Use at most 500 characters.")
	}
	if (in.Outcome == "failed" || in.Damaged) && in.Note == "" {
		return nil, fieldProblem("note", "Describe what happened.")
	}
	if c.status != "pending" {
		return nil, conflict("This stop is already recorded.")
	}
	if c.routeStatus != "dispatched" && c.routeStatus != "in_progress" {
		return nil, conflict("The route has not been dispatched.")
	}
	now := s.now().UTC()
	stamp := now.Format(time.RFC3339)
	if c.routeStatus == "dispatched" {
		if _, err := q.db.Exec("UPDATE routes SET status='in_progress',version=version+1 WHERE id=?", c.routeID); err != nil {
			return nil, err
		}
	}
	var onTime any
	late := false
	if in.Outcome == "delivered" {
		late = stamp > c.windowEnd
		onTime = 1
		if late {
			onTime = 0
		}
	}
	if _, err := q.db.Exec("UPDATE stops SET status=?,completed_at=?,on_time=?,note=? WHERE id=?", in.Outcome, stamp, onTime, in.Note, id); err != nil {
		return nil, err
	}
	if _, err := q.db.Exec("UPDATE orders SET status=?,version=version+1,updated_at=? WHERE id=?", in.Outcome, stamp, c.orderID); err != nil {
		return nil, err
	}
	raise := func(kind, note string) error {
		_, err := q.db.Exec("INSERT INTO exceptions(order_id,stop_id,kind,status,note,reported_by,created_at) VALUES(?,?,?,'open',?,?,?)", c.orderID, id, kind, note, q.u.Name, stamp)
		return err
	}
	if in.Outcome == "failed" {
		if err := raise("failed", in.Note); err != nil {
			return nil, err
		}
	}
	if late {
		if err := raise("late", "Delivered after the time window."); err != nil {
			return nil, err
		}
	}
	if in.Damaged {
		if err := raise("damaged", in.Note); err != nil {
			return nil, err
		}
	}
	q.audit("record", "stop", id, in.Outcome)
	return q.orderDetailOf(c.orderID)
}

type podFile struct {
	ID          int64  `json:"id"`
	StopID      int64  `json:"stopId"`
	Filename    string `json:"filename"`
	ContentType string `json:"contentType"`
	Size        int64  `json:"size"`
	UploadedBy  string `json:"uploadedBy"`
	CreatedAt   string `json:"createdAt"`
}

func (q *request) loadFiles(stopID int64) ([]podFile, error) {
	rows, err := q.db.Query("SELECT id,stop_id,filename,content_type,size,uploaded_by,created_at FROM pod_files WHERE stop_id=? ORDER BY id", stopID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []podFile{}
	for rows.Next() {
		var f podFile
		if err := rows.Scan(&f.ID, &f.StopID, &f.Filename, &f.ContentType, &f.Size, &f.UploadedBy, &f.CreatedAt); err != nil {
			return nil, err
		}
		out = append(out, f)
	}
	return out, rows.Err()
}

var podTypes = map[string]string{"image/jpeg": ".jpg", "image/png": ".png", "application/pdf": ".pdf"}

// fileUpload takes the raw file as the request body: PUT-style, with ?filename=.
func (s *Server) fileUpload(q *request) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	if _, err := q.loadStop(id); err != nil {
		return nil, err
	}
	name := filepath.Base(strings.TrimSpace(q.r.URL.Query().Get("filename")))
	if name == "." || name == "" || len(name) > 120 {
		return nil, fieldProblem("filename", "Give a file name of at most 120 characters.")
	}
	data, err := io.ReadAll(q.r.Body)
	if err != nil {
		return nil, err
	}
	if len(data) == 0 {
		return nil, fieldProblem("file", "The file is empty.")
	}
	kind := http.DetectContentType(data)
	ext, ok := podTypes[kind]
	if !ok {
		return nil, fieldProblem("file", "Upload a JPEG or PNG picture or a PDF.")
	}
	dir := filepath.Join(s.dataDir, "pod")
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return nil, err
	}
	stored := filepath.Join(dir, fmt.Sprintf("%d-%s%s", id, token()[:12], ext))
	if err := os.WriteFile(stored, data, 0o644); err != nil {
		return nil, err
	}
	res, err := q.db.Exec("INSERT INTO pod_files(stop_id,filename,content_type,size,path,uploaded_by,created_at) VALUES(?,?,?,?,?,?,?)",
		id, name, kind, len(data), stored, q.u.Name, s.now().UTC().Format(time.RFC3339))
	if err != nil {
		_ = os.Remove(stored)
		return nil, err
	}
	fid, _ := res.LastInsertId()
	q.audit("upload", "stop", id, name)
	q.status = 201
	files, err := q.loadFiles(id)
	if err != nil {
		return nil, err
	}
	return map[string]any{"uploadedId": fid, "files": files}, nil
}

func (s *Server) fileDownload(q *request) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	var stop int64
	var kind, path, name string
	err = q.db.QueryRow("SELECT stop_id,content_type,path,filename FROM pod_files WHERE id=?", id).Scan(&stop, &kind, &path, &name)
	if err == sql.ErrNoRows {
		return nil, notFound()
	}
	if err != nil {
		return nil, err
	}
	if _, err := q.loadStop(stop); err != nil {
		return nil, err
	}
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, notFound()
	}
	q.w.Header().Set("Content-Type", kind)
	q.w.Header().Set("Content-Disposition", `inline; filename="`+strings.ReplaceAll(name, `"`, "")+`"`)
	q.w.Header().Set("Content-Length", strconv.Itoa(len(data)))
	_, _ = q.w.Write(data)
	return rawDone{}, nil
}

// rawDone marks a response the handler wrote itself.
type rawDone struct{}
