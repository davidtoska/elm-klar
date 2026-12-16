package main

import (
	"database/sql"
	"errors"
	klar "github.com/davidtoska/elm-klar/klar-go"
	"strings"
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
}

// customerColumns counts only the tickets the user may see (vis, over the alias t).
func customerColumns(vis string) string {
	return `SELECT cu.id,cu.org_id,o.name,cu.name,cu.email,cu.phone,cu.language,cu.created_at,
 (SELECT COUNT(*) FROM tickets t WHERE t.customer_id=cu.id AND ` + vis + `),
 (SELECT COUNT(*) FROM tickets t WHERE t.customer_id=cu.id AND t.status IN ('new','open','pending') AND ` + vis + `),
 cu.notes,cu.blocked,cu.version FROM customers cu JOIN organisations o ON o.id=cu.org_id `
}

func scanCustomer(row scanner) (Customer, error) {
	var cu Customer
	err := row.Scan(&cu.ID, &cu.OrgID, &cu.Org, &cu.Name, &cu.Email, &cu.Phone, &cu.Language, &cu.CreatedAt, &cu.Tickets, &cu.Open, &cu.Notes, &cu.Blocked, &cu.Version)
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
	return c.customer(id, c.visibleTickets())
}

func customerSorts(vis string) map[string]string {
	return map[string]string{"id": "cu.id", "name": "cu.name COLLATE NOCASE", "email": "cu.email", "org": "o.name", "created": "cu.created_at",
		"tickets": "(SELECT COUNT(*) FROM tickets t WHERE t.customer_id=cu.id AND " + vis + ")"}
}

func listCustomers(c *Ctx) (any, error) {
	vis := c.visibleTickets()
	l := &klar.List{Columns: strings.TrimPrefix(strings.TrimSuffix(strings.TrimSpace(customerColumns(vis)), "FROM customers cu JOIN organisations o ON o.id=cu.org_id"), "SELECT "), From: "customers cu JOIN organisations o ON o.id=cu.org_id", Sorts: customerSorts(vis), Sort: "name", Key: "cu.id"}
	l.Search(c.Param("q"), "cu.name", "cu.email")
	if v := c.Param("org"); v != "" {
		ids, ok := intList(v)
		if !ok {
			return nil, c.Invalid("org", "Use a list of numbers.", "Bruk en liste med tall.")
		}
		l.Where("cu.org_id IN ("+placeholders(len(ids))+")", ids...)
	}
	return c.Page(l, func(rows *sql.Rows) (any, error) { return scanCustomer(rows) })
}
