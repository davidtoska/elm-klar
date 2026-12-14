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

const orgColumns = `SELECT o.id,o.name,o.plan,o.domain,
 (SELECT COUNT(*) FROM customers cu WHERE cu.org_id=o.id),
 (SELECT COUNT(*) FROM tickets t JOIN customers cu ON cu.id=t.customer_id WHERE cu.org_id=o.id),
 (SELECT COUNT(*) FROM tickets t JOIN customers cu ON cu.id=t.customer_id WHERE cu.org_id=o.id AND t.status IN ('new','open','pending')) FROM organisations o `

var orgSorts = map[string]string{"id": "o.id", "name": "o.name COLLATE NOCASE", "plan": "o.plan", "customers": "(SELECT COUNT(*) FROM customers cu WHERE cu.org_id=o.id)"}

func scanOrg(row scanner) (Organisation, error) {
	var o Organisation
	err := row.Scan(&o.ID, &o.Name, &o.Plan, &o.Domain, &o.Customers, &o.Tickets, &o.Open)
	return o, err
}

func listOrganisations(c *Ctx) (any, error) {
	var where []string
	var args []any
	if v := c.query("q"); v != "" {
		where = append(where, `(o.name LIKE ? ESCAPE '\' OR o.domain LIKE ? ESCAPE '\')`)
		args = append(args, likePattern(v), likePattern(v))
	}
	if v := c.query("plan"); v != "" {
		where = append(where, "o.plan=?")
		args = append(args, v)
	}
	page, size, order, err := c.paging(orgSorts, "name", "asc")
	if err != nil {
		return nil, err
	}
	clause := ""
	if len(where) > 0 {
		clause = " WHERE " + strings.Join(where, " AND ")
	}
	var total int
	if err = c.db.QueryRow(`SELECT COUNT(*) FROM organisations o`+clause, args...).Scan(&total); err != nil {
		return nil, err
	}
	rows, err := c.db.Query(orgColumns+clause+order+" LIMIT ? OFFSET ?", append(args, size, (page-1)*size)...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []Organisation{}
	for rows.Next() {
		o, err := scanOrg(rows)
		if err != nil {
			return nil, err
		}
		items = append(items, o)
	}
	return Page[Organisation]{Items: items, Total: total, Page: page, Size: size}, rows.Err()
}

func showOrganisation(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	o, err := scanOrg(c.db.QueryRow(orgColumns+`WHERE o.id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return nil, fail(404, "notFound", "That organisation does not exist.")
	}
	return o, err
}
