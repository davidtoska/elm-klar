package main

import "strings"

// searchEach is how many hits of one kind the search answers.
const searchEach = 8

// hit is one record found. Hint is the record's own text; status and type are codes the client words.
type hit struct {
	Kind   string `json:"kind"`
	ID     int64  `json:"id"`
	Title  string `json:"title"`
	Hint   string `json:"hint"`
	Type   string `json:"type"`
	Status string `json:"status"`
}

// search answers the command palette and the search page: at most searchEach of each kind the person
// may read. A driver finds what is on the own routes only, as in the lists (driverScope).
func (s *Server) search(q *Ctx) (any, error) {
	text := strings.TrimSpace(q.r.URL.Query().Get("q"))
	if text == "" {
		return map[string]any{"items": []hit{}}, nil
	}
	if len(text) > 60 {
		return nil, fieldProblem("q", "Use at most 60 characters.", "Bruk høyst 60 tegn.")
	}
	l := likePattern(text)
	starts := strings.TrimPrefix(l, "%")
	out := []hit{}
	limit := searchEach
	add := func(kind, permission, query string, args ...any) error {
		if !contains(permissions[permission], q.u.Role) {
			return nil
		}
		rows, err := q.db.Query(query, append(args, limit)...)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			h := hit{Kind: kind}
			if err := rows.Scan(&h.ID, &h.Title, &h.Hint, &h.Type, &h.Status); err != nil {
				return err
			}
			out = append(out, h)
		}
		return rows.Err()
	}
	ownOrders, ownCustomers, ownRoutes := "1=1", "1=1", "1=1"
	scope := []any{}
	if q.u.Role == "driver" {
		own := int64(0)
		if q.u.DriverID != nil {
			own = *q.u.DriverID
		}
		scope = append(scope, own)
		onRoute := "SELECT s.order_id FROM stops s JOIN routes r ON r.id=s.route_id WHERE r.driver_id=? AND r.status<>'draft'"
		ownOrders, ownRoutes = "id IN ("+onRoute+")", "driver_id=? AND status<>'draft'"
		ownCustomers = "id IN (SELECT customer_id FROM orders WHERE id IN (" + onRoute + "))"
	}
	args := func(like ...any) []any { return append(append([]any{}, scope...), like...) }
	// What starts with the text comes first, then the newest. The numbers that start with it are a range of the
	// index, and the rest is read from the newest until there is enough: 101 000 orders are seldom read to the end.
	from := strings.ToUpper(text)
	to := from + "\U0010ffff"
	if err := add("order", "order.read", `SELECT id,number,customer_name||' · '||city,'',status FROM orders WHERE `+ownOrders+` AND number>=? AND number<? ORDER BY number DESC LIMIT ?`, args(from, to)...); err != nil {
		return nil, err
	}
	if limit -= len(out); limit > 0 {
		if err := add("order", "order.read", `SELECT id,number,customer_name||' · '||city,'',status FROM orders WHERE `+ownOrders+` AND (number LIKE ? ESCAPE '\' OR customer_name LIKE ? ESCAPE '\')
			AND NOT (number>=? AND number<?) ORDER BY id DESC LIMIT ?`, args(l, l, from, to)...); err != nil {
			return nil, err
		}
	}
	limit = searchEach
	if err := add("customer", "customer.read", `SELECT id,name,number,'','' FROM customers WHERE `+ownCustomers+` AND (name LIKE ? ESCAPE '\' OR number LIKE ? ESCAPE '\')
		ORDER BY (name LIKE ? ESCAPE '\') DESC,name LIMIT ?`, args(l, l, starts)...); err != nil {
		return nil, err
	}
	if err := add("route", "route.read", `SELECT id,code,'','',status FROM routes WHERE `+ownRoutes+` AND code LIKE ? ESCAPE '\' ORDER BY planned_on DESC,id DESC LIMIT ?`, args(l)...); err != nil {
		return nil, err
	}
	if err := add("driver", "driver.read", `SELECT id,name,employee_no,'','' FROM drivers WHERE name LIKE ? ESCAPE '\' OR employee_no LIKE ? ESCAPE '\' ORDER BY (name LIKE ? ESCAPE '\') DESC,name LIMIT ?`, l, l, starts); err != nil {
		return nil, err
	}
	if err := add("vehicle", "vehicle.read", `SELECT id,plate,model,kind,status FROM vehicles WHERE plate LIKE ? ESCAPE '\' OR model LIKE ? ESCAPE '\' ORDER BY (plate LIKE ? ESCAPE '\') DESC,plate LIMIT ?`, l, l, starts); err != nil {
		return nil, err
	}
	return map[string]any{"items": out}, nil
}
