package main

import (
	"bytes"
	"database/sql"
	stdcsv "encoding/csv"
	"errors"
	"strconv"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

type Customer struct {
	ID        int64  `json:"id"`
	OrgID     int64  `json:"orgId"`
	Org       string `json:"org"`
	Name      string `json:"name"`
	Email     string `json:"email"`
	Phone     string `json:"phone"`
	Language  string `json:"language"`
	CreatedAt moment `json:"createdAt"`
	Tickets   int    `json:"tickets"`
	Open      int    `json:"open"`
	Notes     string `json:"notes"`
	Blocked   bool   `json:"blocked"`
	Version   int    `json:"version"`
	// LastContactAt is the last message the customer wrote on a ticket the user may see; 0 when none.
	LastContactAt moment `json:"lastContactAt"`
}

// CustomerDetail is the customer page: the row and the numbers of its stats tiles.
type CustomerDetail struct {
	Customer
	CsatAverage *float64 `json:"csatAverage"`
	CsatCount   int      `json:"csatCount"`
	// ReopenRate is the share (0 to 1) of the visible tickets that were reopened at least once.
	ReopenRate float64 `json:"reopenRate"`
}

const customerFrom = "customers cu JOIN organisations o ON o.id=cu.org_id"

// customerColumnList counts only the tickets the user may see (vis, over the alias t).
func customerColumnList(vis string) string {
	return `cu.id,cu.org_id,o.name,cu.name,cu.email,cu.phone,cu.language,cu.created_at,
 (SELECT COUNT(*) FROM tickets t WHERE t.customer_id=cu.id AND ` + vis + `),
 (SELECT COUNT(*) FROM tickets t WHERE t.customer_id=cu.id AND t.status IN ('new','open','pending') AND ` + vis + `),
 cu.notes,cu.blocked,cu.version,
 COALESCE((SELECT MAX(t.last_customer_message_at) FROM tickets t WHERE t.customer_id=cu.id AND ` + vis + `),'')`
}

func customerColumns(vis string) string {
	return "SELECT " + customerColumnList(vis) + " FROM " + customerFrom + " "
}

func scanCustomer(row scanner) (Customer, error) {
	var cu Customer
	err := row.Scan(&cu.ID, &cu.OrgID, &cu.Org, &cu.Name, &cu.Email, &cu.Phone, &cu.Language, &cu.CreatedAt, &cu.Tickets, &cu.Open, &cu.Notes, &cu.Blocked, &cu.Version, &cu.LastContactAt)
	return cu, err
}

func (c *Ctx) customer(id int64, vis string) (Customer, error) {
	cu, err := scanCustomer(c.DB.QueryRow(customerColumns(vis)+`WHERE cu.id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return cu, c.Fail(404, "notFound", "That customer does not exist.", "Kunden finnes ikke.")
	}
	return cu, err
}

func showCustomer(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	vis := c.visibleTickets()
	cu, err := c.customer(id, vis)
	if err != nil {
		return nil, err
	}
	d := CustomerDetail{Customer: cu}
	var avg sql.NullFloat64
	var reopened int
	if err = c.DB.QueryRow(`SELECT AVG(t.csat),COUNT(t.csat),COALESCE(SUM(t.reopen_count>0),0) FROM tickets t WHERE t.customer_id=? AND `+vis, id).Scan(&avg, &d.CsatCount, &reopened); err != nil {
		return nil, err
	}
	if avg.Valid {
		d.CsatAverage = &avg.Float64
	}
	if cu.Tickets > 0 {
		d.ReopenRate = float64(reopened) / float64(cu.Tickets)
	}
	return d, nil
}

func customerSorts(vis string) map[string]string {
	return map[string]string{"id": "cu.id", "name": "cu.name COLLATE NOCASE", "email": "cu.email", "org": "o.name COLLATE NOCASE", "created": "cu.created_at",
		"language":    "cu.language",
		"tickets":     "(SELECT COUNT(*) FROM tickets t WHERE t.customer_id=cu.id AND " + vis + ")",
		"open":        "(SELECT COUNT(*) FROM tickets t WHERE t.customer_id=cu.id AND t.status IN ('new','open','pending') AND " + vis + ")",
		"lastContact": "COALESCE((SELECT MAX(t.last_customer_message_at) FROM tickets t WHERE t.customer_id=cu.id AND " + vis + "),'')"}
}

// customerList is the one builder of the list and of its CSV: search, organisation, plan,
// language, blocked and has-open filters over the tickets the user may see.
func (c *Ctx) customerList() (*klar.List, error) {
	vis := c.visibleTickets()
	l := &klar.List{Columns: customerColumnList(vis), From: customerFrom, Sorts: customerSorts(vis), Sort: "name", Key: "cu.id"}
	l.Search(c.Param("q"), "cu.name", "cu.email")
	if v := c.Param("org"); v != "" {
		ids, ok := intList(v)
		if !ok {
			return nil, c.Invalid("org", "Use a list of numbers.", "Bruk en liste med tall.")
		}
		l.Where("cu.org_id IN ("+placeholders(len(ids))+")", ids...)
	}
	plans, err := c.Values("plan", "standard", "business", "enterprise")
	if err != nil {
		return nil, err
	}
	klar.In(l, "o.plan", plans)
	languages, err := c.Values("language", "en", "nb")
	if err != nil {
		return nil, err
	}
	klar.In(l, "cu.language", languages)
	switch v := c.Param("blocked"); v {
	case "":
	case "true":
		l.Where("cu.blocked=1")
	case "false":
		l.Where("cu.blocked=0")
	default:
		return nil, c.Invalid("blocked", "Blocked must be true or false.", "Blokkert må være true eller false.")
	}
	switch v := c.Param("hasOpen"); v {
	case "":
	case "true":
		l.Where("EXISTS(SELECT 1 FROM tickets t WHERE t.customer_id=cu.id AND t.status IN ('new','open','pending') AND " + vis + ")")
	case "false":
		l.Where("NOT EXISTS(SELECT 1 FROM tickets t WHERE t.customer_id=cu.id AND t.status IN ('new','open','pending') AND " + vis + ")")
	default:
		return nil, c.Invalid("hasOpen", "Has open must be true or false.", "Har åpne må være true eller false.")
	}
	return l, nil
}

func listCustomers(c *Ctx) (any, error) {
	l, err := c.customerList()
	if err != nil {
		return nil, err
	}
	return c.Page(l, func(rows *sql.Rows) (any, error) { return scanCustomer(rows) })
}

// exportCustomers is GET /customers/export.csv: the rows of the list's filters and sort
// without paging, through the same builder and the same visibility.
func exportCustomers(c *Ctx) (any, error) {
	l, err := c.customerList()
	if err != nil {
		return nil, err
	}
	var customers []Customer
	if _, err = c.All(l, exportLimit, func(rows *sql.Rows) error {
		cu, err := scanCustomer(rows)
		customers = append(customers, cu)
		return err
	}); err != nil {
		return nil, err
	}
	var out bytes.Buffer
	w := stdcsv.NewWriter(&out)
	_ = w.Write([]string{"id", "name", "email", "phone", "organisation", "language", "blocked", "tickets", "open", "lastContact", "created"})
	for _, cu := range customers {
		last := string(cu.LastContactAt)
		cells := []string{strconv.FormatInt(cu.ID, 10), cu.Name, cu.Email, cu.Phone, cu.Org, cu.Language, boolText(cu.Blocked),
			strconv.Itoa(cu.Tickets), strconv.Itoa(cu.Open), last, string(cu.CreatedAt)}
		for j := range cells {
			cells[j] = csvCell(cells[j])
		}
		_ = w.Write(cells)
	}
	w.Flush()
	return klar.File{Name: "customers.csv", Type: "text/csv; charset=utf-8", Body: out.Bytes()}, w.Error()
}
