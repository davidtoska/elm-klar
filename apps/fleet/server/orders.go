package main

import (
	"database/sql"
	"regexp"
	"strconv"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

var orderStatuses = []string{"new", "planned", "dispatched", "out", "delivered", "failed", "returned", "on_hold", "cancelled"}
var orderPriorities = []string{"normal", "express", "critical"}
var orderServices = []string{"delivery", "pickup"}

// windowDays is the default window of the orders and routes lists (plan section 6.2).
const windowDays = 90

type order struct {
	ID            int64   `json:"id"`
	Number        string  `json:"number"`
	CustomerID    int64   `json:"customerId"`
	Customer      string  `json:"customer"`
	City          string  `json:"city"`
	PostalCode    string  `json:"postalCode"`
	DepotID       int64   `json:"depotId"`
	DepotName     string  `json:"depotName"`
	Service       string  `json:"service"`
	Status        string  `json:"status"`
	DueOn         string  `json:"dueOn"`
	WindowFromMin int     `json:"windowFromMin"`
	WindowToMin   int     `json:"windowToMin"`
	Priority      string  `json:"priority"`
	WeightG       int     `json:"weightG"`
	VolumeL       int     `json:"volumeL"`
	Parcels       int     `json:"parcels"`
	Cooled        bool    `json:"cooled"`
	NeedsTailLift bool    `json:"needsTailLift"`
	PodRequired   bool    `json:"podRequired"`
	CodeRequired  bool    `json:"codeRequired"`
	CodMinor      int     `json:"codMinor"`
	Attempts      int     `json:"attempts"`
	RouteID       *int64  `json:"routeId"`
	RouteCode     *string `json:"routeCode"`
	Version       int     `json:"version"`
	UpdatedAt     int64   `json:"updatedAt"`
}

// orderColumns looks the two names up per row, instead of joining: a list then counts and skips rows on
// the orders alone, which halves the time of the last page of 101 000.
const orderColumns = `o.id,o.number,o.customer_id,o.customer_name,o.city,o.postal_code,o.depot_id,(SELECT name FROM depots WHERE id=o.depot_id),o.service,o.status,o.due_on,
	o.window_from_min,o.window_to_min,o.priority,o.weight_g,o.volume_l,o.parcels,o.cooled,o.needs_tail_lift,o.pod_required,
	o.delivery_code IS NOT NULL,o.cod_minor,o.attempts,o.route_id,(SELECT code FROM routes WHERE id=o.route_id),o.version,o.updated_at`

const orderFrom = `orders o`

type scanner interface{ Scan(...any) error }

func scanOrder(row scanner) (order, error) {
	var o order
	var route sql.NullInt64
	var code sql.NullString
	var updated string
	err := row.Scan(&o.ID, &o.Number, &o.CustomerID, &o.Customer, &o.City, &o.PostalCode, &o.DepotID, &o.DepotName, &o.Service, &o.Status,
		&o.DueOn, &o.WindowFromMin, &o.WindowToMin, &o.Priority, &o.WeightG, &o.VolumeL, &o.Parcels, &o.Cooled, &o.NeedsTailLift, &o.PodRequired,
		&o.CodeRequired, &o.CodMinor, &o.Attempts, &route, &code, &o.Version, &updated)
	if route.Valid {
		o.RouteID, o.RouteCode = &route.Int64, &code.String
	}
	o.UpdatedAt = millis(updated)
	return o, err
}

var orderSorts = map[string]string{
	"number": "o.number", "customer": "o.customer_name", "dueOn": "o.due_on", "status": "o.status", "id": "o.id",
}

// driverScope limits a driver to the own rows; own is the condition with the driver as its value.
func driverScope(c *Ctx, l *klar.List, own string) {
	if c.u.Role != "driver" {
		return
	}
	if c.u.DriverID == nil {
		l.Where("1=0")
		return
	}
	l.Where(own, *c.u.DriverID)
}

var orderNumberQuery = regexp.MustCompile(`^(?i)NF-?(\d+)$`)

// yesNo reads a yes/no filter and adds the condition for each answer.
func (c *Ctx) yesNo(l *klar.List, param, yes, no string) error {
	switch v := c.r.URL.Query().Get(param); v {
	case "":
	case "yes":
		l.Where(yes)
	case "no":
		l.Where(no)
	default:
		return fieldProblem(param, "Use yes or no.", "Bruk yes eller no.")
	}
	return nil
}

func (s *Server) orderList(c *Ctx) (any, error) {
	l, cut, from, err := s.orderSpec(c)
	if err != nil {
		return nil, err
	}
	out, err := c.paged(l, func(rows *sql.Rows) (any, error) { return scanOrder(rows) })
	if err != nil {
		return nil, err
	}
	if cut {
		out.WindowDays, out.WindowFrom = windowDays, from
	}
	if f, on, _ := c.failedOn(); on {
		if err := c.db.QueryRow("SELECT name FROM areas WHERE id=?", f.area).Scan(&out.FailedArea); err != nil && err != sql.ErrNoRows {
			return nil, err
		}
	}
	return out, nil
}

// failedCell is one cell of the failure report's heat map: the failed attempts in an area on a weekday
// (0 is Monday) of a period.
type failedCell struct {
	area     int64
	weekday  int
	from, to string
}

// failedOn reads failedOn=<area id>,<weekday>,<from>,<to>. It is one parameter because the four are one
// question: the dates are those of the attempt, while from and to of the list are the order's due date.
func (c *Ctx) failedOn() (f failedCell, on bool, err error) {
	raw := c.r.URL.Query().Get("failedOn")
	if raw == "" {
		return f, false, nil
	}
	p := strings.Split(raw, ",")
	bad := fieldProblem("failedOn", "Use area,weekday,from,to, for example 3,4,2026-12-01,2026-12-31.", "Bruk område,ukedag,fra,til, for eksempel 3,4,2026-12-01,2026-12-31.")
	if len(p) != 4 || !isDate(p[2]) || !isDate(p[3]) {
		return f, false, bad
	}
	area, aerr := strconv.ParseInt(p[0], 10, 64)
	weekday, werr := strconv.Atoi(p[1])
	if aerr != nil || werr != nil || area < 1 || weekday < 0 || weekday > 6 {
		return f, false, bad
	}
	return failedCell{area, weekday, p[2], p[3]}, true, nil
}

// orderSpec is the list of orders as the request's parameters describe it (search, filters,
// dates, the default window); cut says the window was applied and from is its first day. The
// orders list, its export and the bulk action on "all matching" read the same spec.
func (s *Server) orderSpec(c *Ctx) (l *klar.List, cut bool, from string, err error) {
	l = &klar.List{Columns: orderColumns, From: orderFrom, Key: "o.id", Sorts: orderSorts, Sort: "dueOn", Desc: true}
	driverScope(c, l, "o.route_id IN (SELECT id FROM routes WHERE driver_id=?)")
	v := c.r.URL.Query()
	q := c.Param("q")
	numberSearch := false
	if m := orderNumberQuery.FindStringSubmatch(strings.ReplaceAll(q, " ", "")); m != nil {
		numberSearch = true
		l.Where(`o.number LIKE ? ESCAPE '\'`, "NF-"+m[1]+"%")
	} else {
		l.Search(q, "o.customer_name", "o.reference", "o.postal_code")
	}
	for _, f := range []struct {
		param, column string
		allowed       []string
	}{{"status", "o.status", orderStatuses}, {"priority", "o.priority", orderPriorities}, {"service", "o.service", orderServices}} {
		if err := c.enumFilter(l, f.param, f.column, f.allowed); err != nil {
			return nil, false, "", err
		}
	}
	for _, f := range [][2]string{{"depot", "o.depot_id"}, {"customer", "o.customer_id"}, {"import", "o.import_id"}} {
		if err := c.idFilter(l, f[0], f[1]); err != nil {
			return nil, false, "", err
		}
	}
	if raw := v.Get("area"); raw != "" {
		id, err := strconv.ParseInt(raw, 10, 64)
		if err != nil || id < 1 {
			return nil, false, "", fieldProblem("area", "Must be a record id.", "Må være en post-id.")
		}
		l.Where("o.postal_code BETWEEN (SELECT postal_from FROM areas WHERE id=?) AND (SELECT postal_to FROM areas WHERE id=?)", id, id)
	}
	cell, failed, err := c.failedOn()
	if err != nil {
		return nil, false, "", err
	}
	if failed { // the orders of the stops that report_failures.go counts as failed in the cell
		l.Where(`o.id IN (SELECT order_id FROM stops WHERE status='failed' AND area_id=? AND strftime('%w',day)=? AND day>=? AND day<=?)`,
			cell.area, strconv.Itoa((cell.weekday+1)%7), cell.from, cell.to)
	}
	if err := c.yesNo(l, "planned", "o.status IN ('planned','dispatched','out')", "o.status NOT IN ('planned','dispatched','out')"); err != nil {
		return nil, false, "", err
	}
	if err := c.yesNo(l, "cooled", "o.cooled=1", "o.cooled=0"); err != nil {
		return nil, false, "", err
	}
	if err := c.yesNo(l, "code", "o.delivery_code IS NOT NULL", "o.delivery_code IS NULL"); err != nil {
		return nil, false, "", err
	}
	if err := c.dateRange(l, "o.due_on"); err != nil {
		return nil, false, "", err
	}
	all := v.Get("window")
	if all != "" && all != "all" {
		return nil, false, "", fieldProblem("window", "Use window=all.", "Bruk window=all.")
	}
	cut = all == "" && v.Get("from") == "" && v.Get("to") == "" && !numberSearch && !failed
	if cut {
		from = addDays(s.today(), -windowDays)
		l.Where("o.due_on>=?", from)
	}
	return l, cut, from, nil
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

type orderAddress struct {
	ID         int64  `json:"id"`
	Kind       string `json:"kind"`
	Label      string `json:"label"`
	Street     string `json:"street"`
	PostalCode string `json:"postalCode"`
	City       string `json:"city"`
	AccessNote string `json:"accessNote"`
}

type orderStop struct {
	ID               int64  `json:"id"`
	RouteID          int64  `json:"routeId"`
	Attempt          int    `json:"attempt"`
	Seq              int    `json:"seq"`
	Status           string `json:"status"`
	PlannedArrivalAt int64  `json:"plannedArrivalAt"`
	EtaAt            int64  `json:"etaAt"`
	ArrivedAt        *int64 `json:"arrivedAt"`
	CompletedAt      *int64 `json:"completedAt"`
	OnTime           *bool  `json:"onTime"`
	LateMin          int    `json:"lateMin"`
	FailureReason    string `json:"failureReason"`
	Recipient        string `json:"recipient"`
}

type orderDetail struct {
	order
	Address       orderAddress `json:"address"`
	RecipientName string       `json:"recipientName"`
	RecipientTel  string       `json:"recipientPhone"`
	Language      string       `json:"language"`
	Reference     string       `json:"reference"`
	Instructions  string       `json:"instructions"`
	PriceMinor    int          `json:"priceMinor"`
	DeliveryCode  *string      `json:"deliveryCode,omitempty"`
	DeliveredAt   *int64       `json:"deliveredAt"`
	CreatedAt     int64        `json:"createdAt"`
	Stop          *orderStop   `json:"stop"`
	AttemptsMade  int          `json:"attemptsMade"` // recorded, whatever the outcome
	MaxAttempts   int          `json:"maxAttempts"`
	// F8: the tabs of the order page (order_detail.go).
	AttemptList []orderAttempt   `json:"attemptList"`
	Tracking    []trackingEntry  `json:"tracking"`
	Files       []orderFile      `json:"files"`
	Messages    []orderMessage   `json:"messages"`
	Exceptions  []orderException `json:"exceptions"`
	Trail       []trailEntry     `json:"trail"`
	Standing    *standingRef     `json:"standing"` // the standing order it was made from (D3)
}

type standingRef struct {
	ID      int64  `json:"id"`
	Rrule   string `json:"rrule"`
	StartOn string `json:"startOn"`
}

// orderDetail answers one order with its address, recipient, current stop and attempts. The
// delivery code is sent only to a user who holds order.write; everyone gets codeRequired.
func (s *Server) orderDetail(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	return c.orderDetailOf(id)
}

func (c *Ctx) orderDetailOf(id int64) (any, error) {
	o, err := c.loadOrder(id)
	if err != nil {
		return nil, err
	}
	d := orderDetail{order: o}
	var code, delivered sql.NullString
	var created string
	if err := c.db.QueryRow(`SELECT o.recipient_name,o.recipient_phone,o.language,o.reference,o.instructions,o.price_minor,o.delivery_code,o.delivered_at,o.created_at,
		`+attemptsMade+`,(SELECT max_attempts FROM planning_rules WHERE id=1),
		a.id,a.kind,a.label,a.street,a.postal_code,a.city,a.access_note FROM orders o JOIN addresses a ON a.id=o.address_id WHERE o.id=?`, id).
		Scan(&d.RecipientName, &d.RecipientTel, &d.Language, &d.Reference, &d.Instructions, &d.PriceMinor, &code, &delivered, &created,
			&d.AttemptsMade, &d.MaxAttempts,
			&d.Address.ID, &d.Address.Kind, &d.Address.Label, &d.Address.Street, &d.Address.PostalCode, &d.Address.City, &d.Address.AccessNote); err != nil {
		return nil, err
	}
	d.CreatedAt = millis(created)
	if code.Valid && c.u.Can("order.write") {
		d.DeliveryCode = &code.String
	}
	if delivered.Valid {
		m := millis(delivered.String)
		d.DeliveredAt = &m
	}
	var st orderStop
	var planned, eta string
	var arrived, completed sql.NullString
	var onTime sql.NullInt64
	err = c.db.QueryRow(`SELECT id,route_id,attempt,seq,status,planned_arrival_at,eta_at,arrived_at,completed_at,on_time,late_min,failure_reason,recipient
		FROM stops WHERE order_id=? ORDER BY attempt DESC LIMIT 1`, id).
		Scan(&st.ID, &st.RouteID, &st.Attempt, &st.Seq, &st.Status, &planned, &eta, &arrived, &completed, &onTime, &st.LateMin, &st.FailureReason, &st.Recipient)
	if err == nil {
		st.PlannedArrivalAt, st.EtaAt = millis(planned), millis(eta)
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
		d.Stop = &st
	} else if err != sql.ErrNoRows {
		return nil, err
	}
	if err := c.fillDetail(&d, code.String); err != nil {
		return nil, err
	}
	return d, nil
}
