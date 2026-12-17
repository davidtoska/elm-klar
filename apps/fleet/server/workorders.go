package main

import (
	"database/sql"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Work orders (plan 5.6, screen 24): the workshop's records. A scheduled order takes the vehicle
// out of planning for from_on..to_on (plan.go and routes.go read the table); a published route
// that is hit gets a vehicleUnavailable exception (workorder_write.go).

var workOrderKinds = []string{"planned", "repair", "inspection"}
var workOrderStatuses = []string{"open", "scheduled", "in_progress", "done", "cancelled"}

type workOrderRow struct {
	ID         int64   `json:"id"`
	Number     string  `json:"number"`
	VehicleID  int64   `json:"vehicleId"`
	Plate      string  `json:"plate"`
	PlanID     *int64  `json:"planId"`
	Kind       string  `json:"kind"`
	Title      string  `json:"title"`
	Status     string  `json:"status"`
	DueOn      string  `json:"dueOn"`
	FromOn     *string `json:"fromOn"`
	ToOn       *string `json:"toOn"`
	Workshop   string  `json:"workshop"`
	TotalMinor int     `json:"totalMinor"`
	Currency   string  `json:"currency"`
	Version    int     `json:"version"`
}

type workOrderLine struct {
	Description string `json:"description"`
	QtyX100     int    `json:"qtyX100"`
	UnitMinor   int    `json:"unitMinor"`
	TotalMinor  int    `json:"totalMinor"`
}

type workOrderDetail struct {
	workOrderRow
	DepotID       int64           `json:"depotId"`
	PlanTitle     *string         `json:"planTitle"`
	OdometerKm    *int            `json:"odometerKm"`
	VehicleKm     int             `json:"vehicleKm"`
	LabourMinor   int             `json:"labourMinor"`
	PartsMinor    int             `json:"partsMinor"`
	Note          string          `json:"note"`
	CompletedAt   *string         `json:"completedAt"`
	Lines         []workOrderLine `json:"lines"`
	Trail         []auditEntry    `json:"trail"`
	Actions       []string        `json:"actions"`
	OpenedNumbers []string        `json:"opened"`
}

const workOrderColumns = `w.id,w.number,w.vehicle_id,v.plate,w.plan_id,w.kind,w.title,w.status,w.due_on,w.from_on,w.to_on,w.workshop,
	w.labour_minor+w.parts_minor,w.currency,w.version`
const workOrderFrom = `work_orders w JOIN vehicles v ON v.id=w.vehicle_id`

var workOrderSorts = map[string]string{
	"number": "w.number", "plate": "v.plate", "kind": "w.kind", "title": "w.title", "status": "w.status", "due": "w.due_on",
	"from": "w.from_on", "total": "w.labour_minor+w.parts_minor", "id": "w.id",
}

func scanWorkOrder(row scanner) (workOrderRow, error) {
	var w workOrderRow
	var plan sql.NullInt64
	var from, to sql.NullString
	err := row.Scan(&w.ID, &w.Number, &w.VehicleID, &w.Plate, &plan, &w.Kind, &w.Title, &w.Status, &w.DueOn, &from, &to, &w.Workshop,
		&w.TotalMinor, &w.Currency, &w.Version)
	if plan.Valid {
		w.PlanID = &plan.Int64
	}
	w.FromOn, w.ToOn = optText(from), optText(to)
	return w, err
}

// workOrderList is GET /api/work-orders. filter=active keeps open, scheduled and in progress;
// filter=inProgress keeps the ones in progress (the two tiles of /maintenance).
func (s *Server) workOrderList(c *Ctx) (any, error) {
	l := &klar.List{Columns: workOrderColumns, From: workOrderFrom, Key: "w.id", Sorts: workOrderSorts, Sort: "due", Desc: true}
	l.Search(c.Param("q"), "w.number", "w.title", "v.plate")
	if err := c.enumFilter(l, "status", "w.status", workOrderStatuses); err != nil {
		return nil, err
	}
	if err := c.enumFilter(l, "kind", "w.kind", workOrderKinds); err != nil {
		return nil, err
	}
	if err := c.idFilter(l, "vehicle", "w.vehicle_id"); err != nil {
		return nil, err
	}
	switch c.r.URL.Query().Get("filter") {
	case "active":
		l.Where("w.status IN ('open','scheduled','in_progress')")
	case "inProgress":
		l.Where("w.status='in_progress'")
	case "workshop":
		today := c.s.today()
		l.Where("w.status IN ('scheduled','in_progress') AND COALESCE(w.from_on,w.due_on)<=? AND COALESCE(w.to_on,w.due_on)>=?", today, today)
	}
	return c.paged(l, func(rows *sql.Rows) (any, error) { return scanWorkOrder(rows) })
}

// workOrderDetail is GET /api/work-orders/{id}.
func (s *Server) workOrderDetail(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	return c.workOrderDetailOf(id)
}

// workOrderActions are the status changes allowed from a status (plan section 5.4).
func workOrderActions(status string) []string {
	switch status {
	case "open":
		return []string{"scheduled", "cancelled"}
	case "scheduled":
		return []string{"in_progress", "cancelled"}
	case "in_progress":
		return []string{"done", "cancelled"}
	}
	return []string{}
}

func (c *Ctx) workOrderDetailOf(id int64) (*workOrderDetail, error) {
	row := c.db.QueryRow("SELECT "+workOrderColumns+" FROM "+workOrderFrom+" WHERE w.id=?", id)
	w, err := scanWorkOrder(row)
	if err == sql.ErrNoRows {
		return nil, notFound()
	}
	if err != nil {
		return nil, err
	}
	d := &workOrderDetail{workOrderRow: w, Lines: []workOrderLine{}, Trail: []auditEntry{}, OpenedNumbers: []string{}, Actions: workOrderActions(w.Status)}
	var odo sql.NullInt64
	var done, plan sql.NullString
	if err := c.db.QueryRow(`SELECT v.depot_id,v.odometer_km,w.odometer_km,w.labour_minor,w.parts_minor,w.note,w.completed_at,
		(SELECT title FROM maintenance_plans WHERE id=w.plan_id) FROM `+workOrderFrom+` WHERE w.id=?`, id).
		Scan(&d.DepotID, &d.VehicleKm, &odo, &d.LabourMinor, &d.PartsMinor, &d.Note, &done, &plan); err != nil {
		return nil, err
	}
	d.OdometerKm, d.CompletedAt, d.PlanTitle = optInt(odo), optText(done), optText(plan)
	rows, err := c.db.Query("SELECT description,qty_x100,unit_minor FROM work_order_lines WHERE work_order_id=? ORDER BY pos", id)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var l workOrderLine
		if err := rows.Scan(&l.Description, &l.QtyX100, &l.UnitMinor); err != nil {
			rows.Close()
			return nil, err
		}
		l.TotalMinor = lineTotal(l.QtyX100, l.UnitMinor)
		d.Lines = append(d.Lines, l)
	}
	rows.Close()
	if d.Trail, err = c.trailOf("workOrder", id); err != nil {
		return nil, err
	}
	return d, nil
}

// lineTotal is a line's amount in minor units: quantity (x100) times the unit price, rounded to the nearest unit.
func lineTotal(qtyX100, unitMinor int) int { return (qtyX100*unitMinor + 50) / 100 }

func isLabour(description string) bool {
	return strings.HasPrefix(strings.ToLower(strings.TrimSpace(description)), "labour")
}
