package main

import "strings"

// likePattern escapes % _ and \ so a search for "50%" finds that text (for a LIKE ... ESCAPE '\').
func likePattern(text string) string {
	return "%" + strings.NewReplacer(`\`, `\\`, "%", `\%`, "_", `\_`).Replace(text) + "%"
}

type count struct {
	Key   string `json:"key"`
	Count int    `json:"count"`
}

func (q *Ctx) counts(query string, args ...any) ([]count, error) {
	rows, err := q.db.Query(query, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []count{}
	for rows.Next() {
		var c count
		if err := rows.Scan(&c.Key, &c.Count); err != nil {
			return nil, err
		}
		out = append(out, c)
	}
	return out, rows.Err()
}

type hit struct {
	Kind  string `json:"kind"`
	ID    int64  `json:"id"`
	Title string `json:"title"`
	Hint  string `json:"hint"`
}

// search feeds the command palette: a few orders, vehicles and drivers.
func (s *Server) search(q *Ctx) (any, error) {
	text := strings.TrimSpace(q.r.URL.Query().Get("q"))
	if text == "" {
		return map[string]any{"items": []hit{}}, nil
	}
	if len(text) > 60 {
		return nil, fieldProblem("q", "Use at most 60 characters.", "Bruk høyst 60 tegn.")
	}
	l := likePattern(text)
	out := []hit{}
	add := func(kind, query string, args ...any) error {
		rows, err := q.db.Query(query, args...)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			h := hit{Kind: kind}
			if err := rows.Scan(&h.ID, &h.Title, &h.Hint); err != nil {
				return err
			}
			out = append(out, h)
		}
		return rows.Err()
	}
	if err := add("order", `SELECT id,number,customer_name||' - '||city FROM orders WHERE number LIKE ? ESCAPE '\' OR customer_name LIKE ? ESCAPE '\' ORDER BY number LIMIT 6`, l, l); err != nil {
		return nil, err
	}
	if err := add("vehicle", `SELECT id,plate,kind||' - '||status FROM vehicles WHERE plate LIKE ? ESCAPE '\' OR model LIKE ? ESCAPE '\' ORDER BY plate LIMIT 4`, l, l); err != nil {
		return nil, err
	}
	if err := add("customer", `SELECT id,name,number FROM customers WHERE name LIKE ? ESCAPE '\' OR number LIKE ? ESCAPE '\' ORDER BY name LIMIT 4`, l, l); err != nil {
		return nil, err
	}
	if err := add("driver", `SELECT id,name,licence FROM drivers WHERE name LIKE ? ESCAPE '\' OR employee_no LIKE ? ESCAPE '\' ORDER BY name LIMIT 4`, l, l); err != nil {
		return nil, err
	}
	if err := add("route", `SELECT id,code,planned_on||' - '||status FROM routes WHERE code LIKE ? ESCAPE '\' ORDER BY planned_on DESC LIMIT 4`, l); err != nil {
		return nil, err
	}
	return map[string]any{"items": out}, nil
}
