package main

import (
	"database/sql"
	"regexp"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

var routeStatuses = []string{"draft", "published", "loading", "out", "completed", "cancelled"}

type routeRow struct {
	ID            int64   `json:"id"`
	Code          string  `json:"code"`
	DepotID       int64   `json:"depotId"`
	DepotName     string  `json:"depotName"`
	PlannedOn     string  `json:"plannedOn"`
	DriverID      *int64  `json:"driverId"`
	DriverName    *string `json:"driverName"`
	VehicleID     *int64  `json:"vehicleId"`
	Plate         *string `json:"plate"`
	Status        string  `json:"status"`
	DepartsAt     int64   `json:"departsAt"`
	PlannedEndAt  int64   `json:"plannedEndAt"`
	PlannedKmX10  int     `json:"plannedKmX10"`
	PlannedDrive  int     `json:"plannedDriveMin"`
	PeakG         int     `json:"peakG"`
	PeakL         int     `json:"peakL"`
	HardViol      int     `json:"hardViolations"`
	LateStops     int     `json:"lateStops"`
	StopsTotal    int     `json:"stopsTotal"`
	StopsDone     int     `json:"stopsDone"`
	Note          string  `json:"note"`
	Version       int     `json:"version"`
	UpdatedAt     int64   `json:"updatedAt"`
	CapacityG     *int    `json:"capacityG"`
	CapacityL     *int    `json:"capacityL"`
	ShiftStatus   *string `json:"shiftStatus"`
	PublishedAt   *int64  `json:"publishedAt"`
	StartedAt     *int64  `json:"startedAt"`
	CompletedAt   *int64  `json:"completedAt"`
	ActualKmX10   *int    `json:"actualKmX10"`
	PlannedBreakM int     `json:"plannedBreakMin"`
}

const routeColumns = `r.id,r.code,r.depot_id,d.name,r.planned_on,r.driver_id,dr.name,r.vehicle_id,v.plate,r.status,r.departs_at,r.planned_end_at,
	r.planned_km_x10,r.planned_drive_min,r.peak_g,r.peak_l,r.hard_violations,r.late_stops,r.stops_total,r.stops_done,r.note,r.version,r.updated_at,
	v.capacity_g,v.capacity_l,sh.status,r.published_at,r.started_at,r.completed_at,r.actual_km_x10,r.planned_break_min`

// routeJoins are the names a route shows; no filter or sort of the list needs them.
const routeJoins = `JOIN depots d ON d.id=r.depot_id LEFT JOIN drivers dr ON dr.id=r.driver_id LEFT JOIN vehicles v ON v.id=r.vehicle_id LEFT JOIN shifts sh ON sh.id=r.shift_id`

const routeFrom = `routes r ` + routeJoins

var routeSorts = map[string]string{"code": "r.code", "day": "r.planned_on", "status": "r.status", "stops": "r.stops_total", "km": "r.planned_km_x10", "id": "r.id"}

func scanRoute(row scanner) (routeRow, error) {
	var r routeRow
	var driver, vehicle, capG, capL, actual sql.NullInt64
	var dname, plate, shift, pub, started, completed sql.NullString
	var departs, end, updated string
	err := row.Scan(&r.ID, &r.Code, &r.DepotID, &r.DepotName, &r.PlannedOn, &driver, &dname, &vehicle, &plate, &r.Status, &departs, &end,
		&r.PlannedKmX10, &r.PlannedDrive, &r.PeakG, &r.PeakL, &r.HardViol, &r.LateStops, &r.StopsTotal, &r.StopsDone, &r.Note, &r.Version, &updated,
		&capG, &capL, &shift, &pub, &started, &completed, &actual, &r.PlannedBreakM)
	if driver.Valid {
		r.DriverID, r.DriverName = &driver.Int64, &dname.String
	}
	if vehicle.Valid {
		r.VehicleID, r.Plate = &vehicle.Int64, &plate.String
	}
	if capG.Valid {
		g, l := int(capG.Int64), int(capL.Int64)
		r.CapacityG, r.CapacityL = &g, &l
	}
	if shift.Valid {
		r.ShiftStatus = &shift.String
	}
	ms := func(s sql.NullString) *int64 {
		if !s.Valid {
			return nil
		}
		m := millis(s.String)
		return &m
	}
	r.PublishedAt, r.StartedAt, r.CompletedAt = ms(pub), ms(started), ms(completed)
	if actual.Valid {
		a := int(actual.Int64)
		r.ActualKmX10 = &a
	}
	r.DepartsAt, r.PlannedEndAt, r.UpdatedAt = millis(departs), millis(end), millis(updated)
	return r, err
}

var routeCodeQuery = regexp.MustCompile(`^(?i)[A-Z]{3}-\d`)

// routeList is GET /api/routes: stored values, the default window of plan 6.2 on planned_on.
func (s *Server) routeList(c *Ctx) (any, error) {
	l := &klar.List{Columns: routeColumns, From: "routes r", Joins: routeJoins, Key: "r.id", Sorts: routeSorts, Sort: "day", Desc: true}
	driverScope(c, l, "r.driver_id=?")
	v := c.r.URL.Query()
	q := c.Param("q")
	prefix := q != "" && routeCodeQuery.MatchString(q)
	if prefix {
		l.Where(`r.code LIKE ? ESCAPE '\'`, strings.NewReplacer(`\`, `\\`, "%", `\%`, "_", `\_`).Replace(strings.ToUpper(q))+"%")
	} else {
		l.Search(q, "r.code")
	}
	if err := c.enumFilter(l, "status", "r.status", routeStatuses); err != nil {
		return nil, err
	}
	for _, f := range [][2]string{{"depot", "r.depot_id"}, {"driver", "r.driver_id"}, {"vehicle", "r.vehicle_id"}} {
		if err := c.idFilter(l, f[0], f[1]); err != nil {
			return nil, err
		}
	}
	if err := c.yesNo(l, "violations", "r.hard_violations>0", "r.hard_violations=0"); err != nil {
		return nil, err
	}
	if err := c.dateRange(l, "r.planned_on"); err != nil {
		return nil, err
	}
	all := v.Get("window")
	if all != "" && all != "all" {
		return nil, fieldProblem("window", "Use window=all.", "Bruk window=all.")
	}
	cut := all == "" && v.Get("from") == "" && v.Get("to") == "" && !prefix
	from := ""
	if cut {
		from = addDays(s.today(), -windowDays)
		l.Where("r.planned_on>=?", from)
	}
	out, err := c.paged(l, func(rows *sql.Rows) (any, error) { return scanRoute(rows) })
	if err != nil {
		return nil, err
	}
	if cut {
		out.WindowDays, out.WindowFrom = windowDays, from
	}
	return out, nil
}

type routeStop struct {
	ID               int64  `json:"id"`
	OrderID          int64  `json:"orderId"`
	OrderNumber      string `json:"orderNumber"`
	Customer         string `json:"customer"`
	Street           string `json:"street"`
	City             string `json:"city"`
	Attempt          int    `json:"attempt"`
	Seq              int    `json:"seq"`
	Status           string `json:"status"`
	LegM             int    `json:"legM"`
	LegDriveMin      int    `json:"legDriveMin"`
	PlannedArrivalAt int64  `json:"plannedArrivalAt"`
	PlannedDepartAt  int64  `json:"plannedDepartureAt"`
	EtaAt            int64  `json:"etaAt"`
	ArrivedAt        *int64 `json:"arrivedAt"`
	CompletedAt      *int64 `json:"completedAt"`
	OnTime           *bool  `json:"onTime"`
	LateMin          int    `json:"lateMin"`
	WindowFromMin    int    `json:"windowFromMin"`
	WindowToMin      int    `json:"windowToMin"`
	WeightG          int    `json:"weightG"`
	Parcels          int    `json:"parcels"`
	ParcelsDone      int    `json:"parcelsDone"`
	Service          string `json:"service"`
	RecipientName    string `json:"recipientName"`
	RecipientPhone   string `json:"recipientPhone"`
	XM               int    `json:"xM"`
	YM               int    `json:"yM"`
}

type routeDetailAnswer struct {
	routeRow
	Stops   []routeStop   `json:"stops"`
	Plan    planAnswer    `json:"plan"`
	Trail   []auditEntry  `json:"trail"`
	Problem string        `json:"problem"`
	Unseen  []routeChange `json:"unseen"` // changes the driver has not seen
}

// routeDetail is GET /api/routes/{id}: the route and its stops as stored, the plan computed now
// (times, totals, violations) with the schematic points and extentKm, and the trail.
func (s *Server) routeDetail(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	return c.routeDetailOf(id)
}

// routeDetailOf is the answer of the route page, also the answer of every route write.
func (c *Ctx) routeDetailOf(id int64) (any, error) {
	r, err := scanRoute(c.db.QueryRow("SELECT "+routeColumns+" FROM "+routeFrom+" WHERE r.id=?", id))
	if err == sql.ErrNoRows {
		return nil, notFound()
	}
	if err != nil {
		return nil, err
	}
	if c.u.Role == "driver" && (c.u.DriverID == nil || r.DriverID == nil || *r.DriverID != *c.u.DriverID) {
		return nil, notFound()
	}
	rows, err := c.db.Query(`SELECT s.id,s.order_id,o.number,o.customer_name,a.street,a.city,s.attempt,s.seq,s.status,s.leg_m,s.leg_drive_min,
		s.planned_arrival_at,s.planned_departure_at,s.eta_at,s.arrived_at,s.completed_at,s.on_time,s.late_min,o.window_from_min,o.window_to_min,`+restWeight+`,`+restParcels+`,s.parcels_done,o.service,o.recipient_name,o.recipient_phone,a.x_m,a.y_m
		FROM stops s JOIN orders o ON o.id=s.order_id JOIN addresses a ON a.id=o.address_id WHERE s.route_id=? ORDER BY s.seq`, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := routeDetailAnswer{routeRow: r, Stops: []routeStop{}}
	for rows.Next() {
		var st routeStop
		var planned, dep, eta string
		var arrived, completed sql.NullString
		var onTime sql.NullInt64
		if err := rows.Scan(&st.ID, &st.OrderID, &st.OrderNumber, &st.Customer, &st.Street, &st.City, &st.Attempt, &st.Seq, &st.Status, &st.LegM, &st.LegDriveMin,
			&planned, &dep, &eta, &arrived, &completed, &onTime, &st.LateMin, &st.WindowFromMin, &st.WindowToMin, &st.WeightG, &st.Parcels, &st.ParcelsDone, &st.Service, &st.RecipientName, &st.RecipientPhone, &st.XM, &st.YM); err != nil {
			return nil, err
		}
		st.PlannedArrivalAt, st.PlannedDepartAt, st.EtaAt = millis(planned), millis(dep), millis(eta)
		if arrived.Valid {
			m := millis(arrived.String)
			st.ArrivedAt = &m
		}
		if completed.Valid {
			m := millis(completed.String)
			st.CompletedAt = &m
		}
		if onTime.Valid {
			b := onTime.Int64 == 1
			st.OnTime = &b
		}
		out.Stops = append(out.Stops, st)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	rows.Close()
	if out.Plan, err = routePlan(c.db, id); err != nil {
		return nil, err
	}
	if out.Problem, err = openBreakdown(c.db, id); err != nil {
		return nil, err
	}
	if out.Unseen, err = unseenChanges(c.db, id); err != nil {
		return nil, err
	}
	if out.Trail, err = c.trailOf("route", id); err != nil {
		return nil, err
	}
	return out, nil
}
