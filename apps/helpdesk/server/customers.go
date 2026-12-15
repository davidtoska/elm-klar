package main

import (
	"database/sql"
	"errors"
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
}

// customerColumns counts only the tickets the user may see (vis, over the alias t).
func customerColumns(vis string) string {
	return `SELECT cu.id,cu.org_id,o.name,cu.name,cu.email,cu.phone,cu.language,cu.created_at,
 (SELECT COUNT(*) FROM tickets t WHERE t.customer_id=cu.id AND ` + vis + `),
 (SELECT COUNT(*) FROM tickets t WHERE t.customer_id=cu.id AND t.status IN ('new','open','pending') AND ` + vis + `) FROM customers cu JOIN organisations o ON o.id=cu.org_id `
}

func scanCustomer(row scanner) (Customer, error) {
	var cu Customer
	err := row.Scan(&cu.ID, &cu.OrgID, &cu.Org, &cu.Name, &cu.Email, &cu.Phone, &cu.Language, &cu.CreatedAt, &cu.Tickets, &cu.Open)
	return cu, err
}

func getCustomer(db DB, id int64, vis string) (Customer, error) {
	cu, err := scanCustomer(db.QueryRow(customerColumns(vis)+`WHERE cu.id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return cu, fail(404, "notFound", "That customer does not exist.", "Kunden finnes ikke.")
	}
	return cu, err
}

func showCustomer(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	return getCustomer(c.db, id, c.visibleTickets())
}

func customerSorts(vis string) map[string]string {
	return map[string]string{"id": "cu.id", "name": "cu.name COLLATE NOCASE", "email": "cu.email", "org": "o.name", "created": "cu.created_at",
		"tickets": "(SELECT COUNT(*) FROM tickets t WHERE t.customer_id=cu.id AND " + vis + ")"}
}

func listCustomers(c *Ctx) (any, error) {
	vis := c.visibleTickets()
	l := &listSpec{
		columns:     strings.TrimPrefix(strings.TrimSuffix(strings.TrimSpace(customerColumns(vis)), "FROM customers cu JOIN organisations o ON o.id=cu.org_id"), "SELECT "),
		from:        " FROM customers cu JOIN organisations o ON o.id=cu.org_id",
		sorts:       customerSorts(vis),
		defaultSort: "name", defaultDir: "asc",
	}
	if err := c.parseList(l); err != nil {
		return nil, err
	}
	l.like(c.query("q"), "cu.name", "cu.email")
	if v := c.query("org"); v != "" {
		ids, ok := intList(v)
		if !ok {
			return nil, oneInvalid("org", c.say("Use a list of numbers.", "Bruk en liste med tall."))
		}
		l.and("cu.org_id IN ("+placeholders(len(ids))+")", ids...)
	}
	return c.paged(l, func(rows *sql.Rows) (any, error) { return scanCustomer(rows) })
}
