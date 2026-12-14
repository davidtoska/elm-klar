package main

import (
	"database/sql"
	"errors"
	"strconv"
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
	CreatedAt string `json:"createdAt"`
	Tickets   int    `json:"tickets"`
	Open      int    `json:"open"`
}

const customerColumns = `SELECT cu.id,cu.org_id,o.name,cu.name,cu.email,cu.phone,cu.language,cu.created_at,
 (SELECT COUNT(*) FROM tickets t WHERE t.customer_id=cu.id),
 (SELECT COUNT(*) FROM tickets t WHERE t.customer_id=cu.id AND t.status IN ('new','open','pending')) FROM customers cu JOIN organisations o ON o.id=cu.org_id `

func scanCustomer(row scanner) (Customer, error) {
	var cu Customer
	err := row.Scan(&cu.ID, &cu.OrgID, &cu.Org, &cu.Name, &cu.Email, &cu.Phone, &cu.Language, &cu.CreatedAt, &cu.Tickets, &cu.Open)
	return cu, err
}

func getCustomer(db DB, id int64) (Customer, error) {
	cu, err := scanCustomer(db.QueryRow(customerColumns+`WHERE cu.id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return cu, fail(404, "notFound", "That customer does not exist.")
	}
	return cu, err
}

func showCustomer(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	return getCustomer(c.db, id)
}

var customerSorts = map[string]string{"id": "cu.id", "name": "cu.name COLLATE NOCASE", "email": "cu.email", "org": "o.name", "created": "cu.created_at",
	"tickets": "(SELECT COUNT(*) FROM tickets t WHERE t.customer_id=cu.id)"}

func listCustomers(c *Ctx) (any, error) {
	var where []string
	var args []any
	if v := c.query("q"); v != "" {
		where = append(where, `(cu.name LIKE ? ESCAPE '\' OR cu.email LIKE ? ESCAPE '\')`)
		args = append(args, likePattern(v), likePattern(v))
	}
	if v := c.query("org"); v != "" {
		n, err := strconv.ParseInt(v, 10, 64)
		if err != nil {
			return nil, oneInvalid("org", "Organisation must be a number.")
		}
		where = append(where, "cu.org_id=?")
		args = append(args, n)
	}
	page, size, order, err := c.paging(customerSorts, "name", "asc")
	if err != nil {
		return nil, err
	}
	clause := ""
	if len(where) > 0 {
		clause = " WHERE " + strings.Join(where, " AND ")
	}
	var total int
	if err = c.db.QueryRow(`SELECT COUNT(*) FROM customers cu JOIN organisations o ON o.id=cu.org_id`+clause, args...).Scan(&total); err != nil {
		return nil, err
	}
	rows, err := c.db.Query(customerColumns+clause+order+" LIMIT ? OFFSET ?", append(args, size, (page-1)*size)...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []Customer{}
	for rows.Next() {
		cu, err := scanCustomer(rows)
		if err != nil {
			return nil, err
		}
		items = append(items, cu)
	}
	return Page[Customer]{Items: items, Total: total, Page: page, Size: size}, rows.Err()
}
