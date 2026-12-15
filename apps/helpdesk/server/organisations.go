package main

import (
	"database/sql"
	"errors"
	"strings"
)

type Organisation struct {
	ID        int64  `json:"id"`
	Name      string `json:"name"`
	Plan      string `json:"plan"`
	Domain    string `json:"domain"`
	Customers int    `json:"customers"`
	Tickets   int    `json:"tickets"`
	Open      int    `json:"open"`
}

// orgColumns counts only the tickets the user may see (vis, over the alias t).
func orgColumns(vis string) string {
	return `SELECT o.id,o.name,o.plan,o.domain,
 (SELECT COUNT(*) FROM customers cu WHERE cu.org_id=o.id),
 (SELECT COUNT(*) FROM tickets t JOIN customers cu ON cu.id=t.customer_id WHERE cu.org_id=o.id AND ` + vis + `),
 (SELECT COUNT(*) FROM tickets t JOIN customers cu ON cu.id=t.customer_id WHERE cu.org_id=o.id AND t.status IN ('new','open','pending') AND ` + vis + `) FROM organisations o `
}

var orgSorts = map[string]string{"id": "o.id", "name": "o.name COLLATE NOCASE", "plan": "o.plan", "customers": "(SELECT COUNT(*) FROM customers cu WHERE cu.org_id=o.id)"}

func scanOrg(row scanner) (Organisation, error) {
	var o Organisation
	err := row.Scan(&o.ID, &o.Name, &o.Plan, &o.Domain, &o.Customers, &o.Tickets, &o.Open)
	return o, err
}

func listOrganisations(c *Ctx) (any, error) {
	l := &listSpec{
		columns:     strings.TrimPrefix(strings.TrimSuffix(strings.TrimSpace(orgColumns(c.visibleTickets())), "FROM organisations o"), "SELECT "),
		from:        " FROM organisations o",
		sorts:       orgSorts,
		defaultSort: "name", defaultDir: "asc",
	}
	if err := c.parseList(l); err != nil {
		return nil, err
	}
	plans, err := c.oneOf("plan", []string{"standard", "business", "enterprise"})
	if err != nil {
		return nil, err
	}
	l.like(c.query("q"), "o.name", "o.domain")
	l.in("o.plan", plans)
	return c.paged(l, func(rows *sql.Rows) (any, error) { return scanOrg(rows) })
}

func showOrganisation(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	o, err := scanOrg(c.db.QueryRow(orgColumns(c.visibleTickets())+`WHERE o.id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return nil, fail(404, "notFound", "That organisation does not exist.", "Organisasjonen finnes ikke.")
	}
	return o, err
}
