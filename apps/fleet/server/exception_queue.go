package main

import (
	"database/sql"
	"fmt"
	"strings"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// The dispatcher's side of exceptions (plan section 5.4, screen 15): the list, the detail with
// the resolutions the record allows, the CSV file, acknowledge, acknowledge several and assign.
// The resolutions themselves are in resolutions.go.

var exceptionStatuses = []string{"open", "acknowledged", "resolved"}
var exceptionSeverities = []string{"low", "medium", "high"}

type excRow struct {
	ID           int64   `json:"id"`
	Number       string  `json:"number"`
	Kind         string  `json:"kind"`
	Severity     string  `json:"severity"`
	Status       string  `json:"status"`
	OrderID      *int64  `json:"orderId"`
	OrderNumber  *string `json:"orderNumber"`
	Customer     *string `json:"customer"`
	RouteID      *int64  `json:"routeId"`
	RouteCode    *string `json:"routeCode"`
	Plate        *string `json:"plate"`
	DriverName   *string `json:"driverName"`
	DepotID      int64   `json:"depotId"`
	DepotName    string  `json:"depotName"`
	OpenedAt     int64   `json:"openedAt"`
	DueAt        int64   `json:"dueAt"`
	AssignedTo   *int64  `json:"assignedTo"`
	AssignedName *string `json:"assignedName"`
	ResolvedAt   *int64  `json:"resolvedAt"`
	ResolvedBy   *string `json:"resolvedBy"`
	Resolution   string  `json:"resolution"`
	Note         string  `json:"note"`
	Version      int     `json:"version"`
}

// The names a row shows and the search reads, looked up per row (see orderColumns).
const (
	excOrderName    = "(SELECT number FROM orders WHERE id=e.order_id)"
	excCustomerName = "(SELECT customer_name FROM orders WHERE id=e.order_id)"
	excRouteName    = "(SELECT code FROM routes WHERE id=e.route_id)"
	excPlateName    = "(SELECT plate FROM vehicles WHERE id=e.vehicle_id)"
)

const excColumns = "e.id,e.number,e.kind,e.severity,e.status,e.order_id," + excOrderName + "," + excCustomerName + ",e.route_id," + excRouteName + "," + excPlateName + `,
	(SELECT name FROM drivers WHERE id=e.driver_id),e.depot_id,(SELECT name FROM depots WHERE id=e.depot_id),
	e.opened_at,e.due_at,e.assigned_to,(SELECT name FROM users WHERE id=e.assigned_to),e.resolved_at,e.resolved_by,e.resolution,e.note,e.version`

const excFrom = "exceptions e"

var excSorts = map[string]string{
	"due": "e.due_at", "opened": "e.opened_at", "kind": "e.kind", "status": "e.status", "id": "e.id",
	"severity": "CASE e.severity WHEN 'high' THEN 3 WHEN 'medium' THEN 2 ELSE 1 END",
}

func scanException(row scanner) (excRow, error) {
	var e excRow
	var order, route, assigned sql.NullInt64
	var onum, cust, rcode, plate, driver, aname, resolved, by sql.NullString
	var opened, due string
	err := row.Scan(&e.ID, &e.Number, &e.Kind, &e.Severity, &e.Status, &order, &onum, &cust, &route, &rcode, &plate, &driver, &e.DepotID, &e.DepotName,
		&opened, &due, &assigned, &aname, &resolved, &by, &e.Resolution, &e.Note, &e.Version)
	text := func(s sql.NullString) *string {
		if !s.Valid {
			return nil
		}
		return &s.String
	}
	if order.Valid {
		e.OrderID = &order.Int64
	}
	if route.Valid {
		e.RouteID = &route.Int64
	}
	if assigned.Valid {
		e.AssignedTo = &assigned.Int64
	}
	e.OrderNumber, e.Customer, e.RouteCode, e.Plate, e.DriverName, e.AssignedName, e.ResolvedBy = text(onum), text(cust), text(rcode), text(plate), text(driver), text(aname), text(by)
	if resolved.Valid && resolved.String != "" {
		m := millis(resolved.String)
		e.ResolvedAt = &m
	}
	e.OpenedAt, e.DueAt = millis(opened), millis(due)
	return e, err
}

// exceptionList is GET /api/exceptions: filters status, kind, severity (lists), depot (an id or
// `mine`: the depots of the signed-in dispatcher), assigned (`me`, `none` or a user id), from,
// to (the day it was opened) and q (number, order number, customer).
func (s *Server) exceptionList(c *Ctx) (any, error) {
	l := &klar.List{Columns: excColumns, From: excFrom, Key: "e.id", Sorts: excSorts, Sort: "due"}
	if c.u.Role == "driver" { // a driver reads the exceptions of the own route only
		if c.u.DriverID == nil {
			l.Where("1=0")
		} else {
			l.Where("e.route_id IN (SELECT id FROM routes WHERE driver_id=?)", *c.u.DriverID)
		}
	}
	l.Search(c.Param("q"), "e.number", excOrderName, excCustomerName, excRouteName, excPlateName)
	for _, f := range []struct {
		param, column string
		allowed       []string
	}{{"status", "e.status", exceptionStatuses}, {"kind", "e.kind", exceptionKinds}, {"severity", "e.severity", exceptionSeverities}} {
		if err := c.enumFilter(l, f.param, f.column, f.allowed); err != nil {
			return nil, err
		}
	}
	if c.r.URL.Query().Get("depot") == "mine" {
		if len(c.u.Depots) > 0 {
			marks := strings.TrimSuffix(strings.Repeat("?,", len(c.u.Depots)), ",")
			args := make([]any, len(c.u.Depots))
			for i, id := range c.u.Depots {
				args[i] = id
			}
			l.Where("e.depot_id IN ("+marks+")", args...)
		}
	} else if err := c.idFilter(l, "depot", "e.depot_id"); err != nil {
		return nil, err
	}
	switch v := c.r.URL.Query().Get("assigned"); v {
	case "":
	case "me":
		l.Where("e.assigned_to=?", c.u.ID)
	case "none":
		l.Where("e.assigned_to IS NULL")
	default:
		if err := c.idFilter(l, "assigned", "e.assigned_to"); err != nil {
			return nil, err
		}
	}
	if err := c.dateRange(l, "e.opened_at"); err != nil {
		return nil, err
	}
	return c.paged(l, func(rows *sql.Rows) (any, error) { return scanException(rows) })
}

// exceptionExport is GET /api/exceptions/export.csv: the list as the query describes it.
func (s *Server) exceptionExport(c *Ctx) (any, error) {
	lang := c.Say(langEN, langNB)
	header := []string{
		pick(lang, "Number", "Nummer"), pick(lang, "Kind", "Type"), pick(lang, "Severity", "Alvorlighet"), pick(lang, "Status", "Status"),
		pick(lang, "Order", "Ordre"), pick(lang, "Depot", "Depot"), pick(lang, "Opened", "Åpnet"), pick(lang, "Due", "Frist"),
		pick(lang, "Assigned", "Tildelt"), pick(lang, "Resolution", "Løsning"),
	}
	text := func(p *string) string {
		if p == nil {
			return ""
		}
		return *p
	}
	at := func(ms int64) string { return time.UnixMilli(ms).In(osloZone()).Format("2006-01-02 15:04") }
	return c.exportList("exceptions", header, func() (any, error) { return s.exceptionList(c) }, func(item any) []string {
		e := item.(excRow)
		return []string{e.Number, e.Kind, e.Severity, e.Status, text(e.OrderNumber), e.DepotName, at(e.OpenedAt), at(e.DueAt), text(e.AssignedName), e.Resolution}
	})
}

// excRecord is what a handler needs of an exception row before it changes it.
type excRecord struct {
	excRow
	StopID, VehicleID, DriverID *int64
}

func (c *Ctx) loadException(id int64) (excRecord, error) {
	var rec excRecord
	e, err := scanException(c.db.QueryRow("SELECT "+excColumns+" FROM "+excFrom+" WHERE e.id=?", id))
	if err == sql.ErrNoRows {
		return rec, notFound()
	}
	if err != nil {
		return rec, err
	}
	rec.excRow = e
	if c.u.Role == "driver" {
		var own bool
		if e.RouteID != nil && c.u.DriverID != nil {
			_ = c.db.QueryRow("SELECT driver_id=? FROM routes WHERE id=?", *c.u.DriverID, *e.RouteID).Scan(&own)
		}
		if !own {
			return rec, notFound()
		}
	}
	var stop, vehicle, driver sql.NullInt64
	if err := c.db.QueryRow("SELECT stop_id,vehicle_id,driver_id FROM exceptions WHERE id=?", id).Scan(&stop, &vehicle, &driver); err != nil {
		return rec, err
	}
	for _, p := range []struct {
		from sql.NullInt64
		to   **int64
	}{{stop, &rec.StopID}, {vehicle, &rec.VehicleID}, {driver, &rec.DriverID}} {
		if p.from.Valid {
			v := p.from.Int64
			*p.to = &v
		}
	}
	return rec, nil
}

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
	FailedStops    int    `json:"failedStops"`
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
			o.attempts,o.priority,o.cooled,o.weight_g,o.version,(SELECT COUNT(*) FROM stops s WHERE s.order_id=o.id AND s.status='failed'),
			(SELECT max_attempts FROM planning_rules WHERE id=1) FROM orders o JOIN addresses a ON a.id=o.address_id WHERE o.id=?`, o.ID).
			Scan(&o.Number, &o.Status, &o.Customer, &o.Street, &o.City, &o.RecipientName, &o.RecipientPhone, &o.DueOn, &o.WindowFromMin, &o.WindowToMin,
				&o.Attempts, &o.Priority, &o.Cooled, &o.WeightG, &o.Version, &o.FailedStops, &o.MaxAttempts); err != nil {
			return nil, err
		}
		d.Order = &o
	}
	if rec.StopID != nil {
		var st excStop
		var eta string
		if err := c.db.QueryRow("SELECT id,seq,status,failure_reason,eta_at FROM stops WHERE id=?", *rec.StopID).Scan(&st.ID, &st.Seq, &st.Status, &st.FailureReason, &eta); err != nil {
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

// resolutionOption lists the resolutions of the kind, each with the reason it cannot be made now.
func (c *Ctx) resolutionOptions(d excDetail) []resolutionOption {
	out := []resolutionOption{}
	if d.Status == "resolved" {
		return out
	}
	for _, code := range resolutionsByKind[d.Kind] {
		o := resolutionOption{Code: code, Enabled: true}
		no := func(en, nb string) {
			o.Enabled, o.Reason = false, c.Say(en, nb)
		}
		switch code {
		case "newAttempt":
			switch {
			case d.Order == nil:
				no("The exception has no order.", "Avviket har ingen ordre.")
			case d.Order.Status != "failed":
				no(fmt.Sprintf("Order %s is %s, not failed.", d.Order.Number, d.Order.Status), fmt.Sprintf("Ordre %s er %s, ikke feilet.", d.Order.Number, d.Order.Status))
			case d.Order.FailedStops >= d.Order.MaxAttempts:
				no(fmt.Sprintf("Order %s has failed %d times. Return it to the sender.", d.Order.Number, d.Order.FailedStops),
					fmt.Sprintf("Ordre %s har feilet %d ganger. Send den i retur.", d.Order.Number, d.Order.FailedStops))
			}
		case "returnToSender":
			if d.Order == nil || (d.Order.Status != "failed" && d.Order.Status != "on_hold") {
				no("The order must be failed or on hold.", "Ordren må være feilet eller på vent.")
			}
		case "hold":
			if d.Order == nil || d.Order.Status != "failed" {
				no("The order must be failed.", "Ordren må være feilet.")
			}
		case "resequence":
			if d.Stop == nil || d.Stop.Status != "pending" {
				no("The stop is already recorded.", "Stoppet er allerede registrert.")
			}
		case "moveStop":
			switch {
			case d.Stop == nil || d.Stop.Status != "pending":
				no("The stop is already recorded.", "Stoppet er allerede registrert.")
			case len(d.Targets) == 0:
				no("No other route of the day can take the stop.", "Ingen annen rute den dagen kan ta stoppet.")
			}
		case "informRecipient":
			if d.Stop == nil || d.Stop.Status != "pending" {
				no("The stop is already recorded.", "Stoppet er allerede registrert.")
			}
		case "reassign":
			if d.Route == nil || !contains([]string{"draft", "published", "loading", "out"}, d.Route.Status) {
				no("The route can no longer change crew.", "Ruten kan ikke lenger bytte mannskap.")
			}
		case "rescue":
			switch {
			case len(d.Remaining) == 0:
				no("The route has no stops left to hand over.", "Ruten har ingen stopp igjen å overføre.")
			case len(d.Targets) == 0:
				no("There is no other route of the day in the depot.", "Det er ingen annen rute den dagen på depotet.")
			}
		case "cancelRoute":
			if d.Route == nil || (d.Route.Status != "draft" && d.Route.Status != "published") {
				no("Only a draft or published route can be cancelled.", "Bare en rute som er utkast eller publisert kan avlyses.")
			}
		case "credit":
			if d.Order == nil {
				no("The exception has no order.", "Avviket har ingen ordre.")
			}
		}
		out = append(out, o)
	}
	return out
}

// exceptionAcknowledge is POST /api/exceptions/{id}/acknowledge { version }: the person takes it.
func (s *Server) exceptionAcknowledge(c *Ctx) (any, error) {
	var in struct {
		Version int `json:"version"`
	}
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	rec, err := c.exceptionTarget(id, in.Version)
	if err != nil {
		return nil, err
	}
	if rec.Status != "open" {
		return nil, wrongState(fmt.Sprintf("Exception %s is %s.", rec.Number, rec.Status), fmt.Sprintf("Avvik %s er %s.", rec.Number, rec.Status))
	}
	if err := c.acknowledge(rec.excRow); err != nil {
		return nil, err
	}
	return c.exceptionDetailOf(rec.ID)
}

// acknowledge moves an open exception to acknowledged and gives it to the signed-in person
// unless it already has an owner.
func (c *Ctx) acknowledge(e excRow) error {
	now := stamp(c.now())
	if _, err := c.db.Exec("UPDATE exceptions SET status='acknowledged',assigned_to=COALESCE(assigned_to,?),version=version+1,updated_at=? WHERE id=?", c.u.ID, now, e.ID); err != nil {
		return err
	}
	c.audit("exception.acknowledge", "exception", e.ID, "Acknowledged exception "+e.Number, nil)
	return nil
}

// exceptionTarget loads the exception of the path, checks the depot and the version.
func (c *Ctx) exceptionTarget(id int64, version int) (excRecord, error) {
	rec, err := c.loadException(id)
	if err != nil {
		return rec, err
	}
	if err := c.requireDepot(rec.DepotID); err != nil {
		return rec, err
	}
	return rec, c.checkExceptionVersion(rec, version)
}

func (c *Ctx) checkExceptionVersion(rec excRecord, version int) error {
	if version < 1 {
		return fieldProblem("version", "Send the version you loaded.", "Send med versjonen du lastet.")
	}
	if version != rec.Version {
		cur, _ := c.exceptionDetailOf(rec.ID)
		return conflictWith("Someone else changed exception "+rec.Number+". Load the latest and try again.",
			"Noen andre har endret avvik "+rec.Number+". Last inn siste versjon og prøv igjen.", cur)
	}
	return nil
}

// exceptionAssign is POST /api/exceptions/{id}/assign { version, userId }.
func (s *Server) exceptionAssign(c *Ctx) (any, error) {
	var in struct {
		Version int   `json:"version"`
		UserID  int64 `json:"userId"`
	}
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	rec, err := c.loadException(id)
	if err != nil {
		return nil, err
	}
	if err := c.requireDepot(rec.DepotID); err != nil {
		return nil, err
	}
	if err := c.checkExceptionVersion(rec, in.Version); err != nil {
		return nil, err
	}
	if rec.Status == "resolved" {
		return nil, wrongState("Exception "+rec.Number+" is resolved.", "Avvik "+rec.Number+" er løst.")
	}
	var role string
	var active bool
	err = c.db.QueryRow("SELECT role,active FROM users WHERE id=?", in.UserID).Scan(&role, &active)
	if err == sql.ErrNoRows || (err == nil && (!active || !contains(permissions["exception.resolve"], role))) {
		return nil, fieldProblem("userId", "Choose a person who can resolve exceptions.", "Velg en person som kan løse avvik.")
	}
	if err != nil {
		return nil, err
	}
	if _, err := c.db.Exec("UPDATE exceptions SET assigned_to=?,version=version+1,updated_at=? WHERE id=?", in.UserID, stamp(c.now()), id); err != nil {
		return nil, err
	}
	c.audit("exception.assign", "exception", id, "Assigned exception "+rec.Number, map[string]any{"userId": in.UserID})
	return c.exceptionDetailOf(id)
}

// exceptionAcknowledgeMany is POST /api/exceptions/acknowledge { ids }: open ones of low and
// medium severity of the person's depots; high severity is never acknowledged in bulk.
func (s *Server) exceptionAcknowledgeMany(c *Ctx) (any, error) {
	var in struct {
		IDs []int64 `json:"ids"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	if len(in.IDs) == 0 || len(in.IDs) > 200 {
		return nil, fieldProblem("ids", "Send between 1 and 200 ids.", "Send mellom 1 og 200 id-er.")
	}
	type skip struct {
		ID     int64  `json:"id"`
		Reason string `json:"reason"`
	}
	skipped := []skip{}
	done := 0
	for _, id := range in.IDs {
		rec, err := c.loadException(id)
		if err != nil {
			skipped = append(skipped, skip{id, "notFound"})
			continue
		}
		switch {
		case c.requireDepot(rec.DepotID) != nil:
			skipped = append(skipped, skip{id, "depot"})
		case rec.Severity == "high":
			skipped = append(skipped, skip{id, "high"})
		case rec.Status != "open":
			skipped = append(skipped, skip{id, rec.Status})
		default:
			if err := c.acknowledge(rec.excRow); err != nil {
				return nil, err
			}
			done++
		}
	}
	return map[string]any{"acknowledged": done, "skipped": skipped}, nil
}
