package main

import (
	"database/sql"
	"strconv"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Customers (plan screens 7-9): the list, the detail with its site addresses, the numbers of
// the customer page and the CSV export. The writes are in customer_write.go.

var customerSegments = []string{"pharmacy", "building", "grocery", "retail", "webshop", "public"}
var customerClasses = []string{"standard", "priority"}

type customerRow struct {
	ID           int64  `json:"id"`
	Number       string `json:"number"`
	Name         string `json:"name"`
	OrgNo        string `json:"orgNo"`
	Segment      string `json:"segment"`
	Contact      string `json:"contact"`
	Phone        string `json:"phone"`
	Email        string `json:"email"`
	ServiceClass string `json:"serviceClass"`
	InvoiceRef   string `json:"invoiceRef"`
	Note         string `json:"note"`
	Active       bool   `json:"active"`
	Orders       int    `json:"orders"`
	Version      int    `json:"version"`
	UpdatedAt    int64  `json:"updatedAt"`
}

const customerColumns = `c.id,c.number,c.name,c.org_no,c.segment,c.contact,c.phone,c.email,c.service_class,c.invoice_ref,c.note,c.active,
	(SELECT COUNT(*) FROM orders o WHERE o.customer_id=c.id),c.version,c.updated_at`

func scanCustomer(row scanner) (customerRow, error) {
	var r customerRow
	var updated string
	err := row.Scan(&r.ID, &r.Number, &r.Name, &r.OrgNo, &r.Segment, &r.Contact, &r.Phone, &r.Email, &r.ServiceClass, &r.InvoiceRef, &r.Note,
		&r.Active, &r.Orders, &r.Version, &updated)
	r.UpdatedAt = millis(updated)
	return r, err
}

var customerSorts = map[string]string{"number": "c.number", "name": "c.name", "segment": "c.segment", "serviceClass": "c.service_class", "id": "c.id"}

// customerList is GET /api/customers.
func (s *Server) customerList(c *Ctx) (any, error) {
	l := &klar.List{Columns: customerColumns, From: "customers c", Key: "c.id", Sorts: customerSorts, Sort: "name"}
	l.Search(c.Param("q"), "c.name", "c.number", "c.org_no", "c.contact")
	if err := c.enumFilter(l, "segment", "c.segment", customerSegments); err != nil {
		return nil, err
	}
	if err := c.enumFilter(l, "serviceClass", "c.service_class", customerClasses); err != nil {
		return nil, err
	}
	if err := c.yesNo(l, "active", "c.active=1", "c.active=0"); err != nil {
		return nil, err
	}
	switch status := c.r.URL.Query().Get("status"); status {
	case "":
	case "active":
		l.Where("c.active=1")
	case "inactive":
		l.Where("c.active=0")
	default:
		return nil, fieldProblem("status", "Use active or inactive.", "Bruk active eller inactive.")
	}
	return c.paged(l, func(rows *sql.Rows) (any, error) { return scanCustomer(rows) })
}

// customerExport is GET /api/customers/export.csv.
func (s *Server) customerExport(c *Ctx) (any, error) {
	lang := c.Say(langEN, langNB)
	header := []string{
		pick(lang, "Number", "Nummer"), pick(lang, "Name", "Navn"), pick(lang, "Organisation number", "Organisasjonsnummer"),
		pick(lang, "Segment", "Segment"), pick(lang, "Service class", "Tjenesteklasse"), pick(lang, "Contact", "Kontakt"),
		pick(lang, "Phone", "Telefon"), pick(lang, "Email", "E-post"), pick(lang, "Active", "Aktiv"), pick(lang, "Orders", "Ordrer"),
	}
	return c.exportList("customers", header, func() (any, error) { return s.customerList(c) }, func(item any) []string {
		r := item.(customerRow)
		return []string{r.Number, r.Name, r.OrgNo, r.Segment, r.ServiceClass, r.Contact, r.Phone, r.Email, pick(lang, yesNoEN(r.Active), yesNoNB(r.Active)), strconv.Itoa(r.Orders)}
	})
}

func yesNoEN(b bool) string {
	if b {
		return "yes"
	}
	return "no"
}

func yesNoNB(b bool) string {
	if b {
		return "ja"
	}
	return "nei"
}

type siteAddress struct {
	ID         int64  `json:"id"`
	Label      string `json:"label"`
	Street     string `json:"street"`
	PostalCode string `json:"postalCode"`
	City       string `json:"city"`
	DepotID    int64  `json:"depotId"`
	DepotName  string `json:"depotName"`
	AreaID     int64  `json:"areaId"`
	AccessNote string `json:"accessNote"`
	Uses       int    `json:"uses"`
}

type customerDetail struct {
	customerRow
	Sites          []siteAddress `json:"addresses"`
	RecipientCount int           `json:"recipientCount"`
	Trail          []auditEntry  `json:"trail"`
}

// customerDetail is GET /api/customers/{id}.
func (s *Server) customerDetail(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	return c.customerDetailOf(id)
}

func (c *Ctx) customerDetailOf(id int64) (*customerDetail, error) {
	r, err := scanCustomer(c.db.QueryRow("SELECT "+customerColumns+" FROM customers c WHERE c.id=?", id))
	if err == sql.ErrNoRows {
		return nil, notFound()
	}
	if err != nil {
		return nil, err
	}
	d := &customerDetail{customerRow: r, Sites: []siteAddress{}, Trail: []auditEntry{}}
	rows, err := c.db.Query(`SELECT a.id,a.label,a.street,a.postal_code,a.city,a.depot_id,d.name,a.area_id,a.access_note,
		(SELECT COUNT(*) FROM orders o WHERE o.address_id=a.id)
		FROM addresses a JOIN depots d ON d.id=a.depot_id WHERE a.customer_id=? AND a.kind='site' AND a.active=1 ORDER BY a.id`, id)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var a siteAddress
		if err := rows.Scan(&a.ID, &a.Label, &a.Street, &a.PostalCode, &a.City, &a.DepotID, &a.DepotName, &a.AreaID, &a.AccessNote, &a.Uses); err != nil {
			rows.Close()
			return nil, err
		}
		d.Sites = append(d.Sites, a)
	}
	rows.Close()
	if err := c.db.QueryRow("SELECT COUNT(*) FROM addresses WHERE customer_id=? AND kind='recipient' AND active=1", id).Scan(&d.RecipientCount); err != nil {
		return nil, err
	}
	if c.u.Can("audit.read") {
		if d.Trail, err = c.trailOf("customer", id); err != nil {
			return nil, err
		}
	}
	return d, nil
}

type weekCount struct {
	WeekStart string `json:"weekStart"`
	Orders    int    `json:"orders"`
}

type customerStats struct {
	Orders90     int         `json:"orders90"`
	OnTimeRate   *float64    `json:"onTimeRate"`
	FailedRate   *float64    `json:"failedRate"`
	RevenueMinor int         `json:"revenueMinor"`
	Weeks        []weekCount `json:"weeks"`
}

// mondayOf is the Monday of the week a date is in.
func mondayOf(day string) string {
	t, _ := time.Parse("2006-01-02", day)
	back := (int(t.Weekday()) + 6) % 7
	return t.AddDate(0, 0, -back).Format("2006-01-02")
}

// customerStats is GET /api/customers/{id}/stats: the four tiles of the customer page (the last
// 90 days) and the orders per week for 26 weeks, the current week last.
func (s *Server) customerStats(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	var n int
	if err := c.db.QueryRow("SELECT COUNT(*) FROM customers WHERE id=?", id).Scan(&n); err != nil {
		return nil, err
	}
	if n == 0 {
		return nil, notFound()
	}
	today := s.today()
	since := addDays(today, -90)
	out := customerStats{Weeks: []weekCount{}}
	if err := c.db.QueryRow(`SELECT COUNT(*), COALESCE(SUM(CASE WHEN status='delivered' THEN price_minor ELSE 0 END),0)
		FROM orders WHERE customer_id=? AND due_on>? AND due_on<=? AND status<>'cancelled'`, id, since, today).Scan(&out.Orders90, &out.RevenueMinor); err != nil {
		return nil, err
	}
	var judged, onTime, done, failed int
	if err := c.db.QueryRow(`SELECT COALESCE(SUM(s.on_time IS NOT NULL),0), COALESCE(SUM(s.on_time=1),0),
		COALESCE(SUM(s.status IN ('delivered','partial','failed')),0), COALESCE(SUM(s.status='failed'),0)
		FROM stops s JOIN orders o ON o.id=s.order_id WHERE o.customer_id=? AND o.due_on>? AND o.due_on<=?`, id, since, today).
		Scan(&judged, &onTime, &done, &failed); err != nil {
		return nil, err
	}
	if judged > 0 {
		r := float64(onTime) / float64(judged)
		out.OnTimeRate = &r
	}
	if done > 0 {
		r := float64(failed) / float64(done)
		out.FailedRate = &r
	}
	first := addDays(mondayOf(today), -25*7)
	counts := map[string]int{}
	rows, err := c.db.Query("SELECT due_on, COUNT(*) FROM orders WHERE customer_id=? AND due_on>=? AND due_on<? AND status<>'cancelled' GROUP BY due_on",
		id, first, addDays(mondayOf(today), 7))
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var day string
		var k int
		if err := rows.Scan(&day, &k); err != nil {
			rows.Close()
			return nil, err
		}
		counts[mondayOf(day)] += k
	}
	rows.Close()
	for w := 0; w < 26; w++ {
		start := addDays(first, w*7)
		out.Weeks = append(out.Weeks, weekCount{WeekStart: start, Orders: counts[start]})
	}
	return out, nil
}
