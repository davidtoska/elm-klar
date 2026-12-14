package main

import (
	"strconv"
	"strings"
)

type searchHit struct {
	Kind  string `json:"kind"`
	ID    int64  `json:"id"`
	Title string `json:"title"`
	Hint  string `json:"hint"`
}

func search(c *Ctx) (any, error) {
	q := c.query("q")
	hits := []searchHit{}
	if length(q) < 2 {
		return map[string]any{"items": hits}, nil
	}
	p := likePattern(q)
	collect := func(kind, sql string, args ...any) error {
		rows, err := c.db.Query(sql, args...)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			h := searchHit{Kind: kind}
			if err = rows.Scan(&h.ID, &h.Title, &h.Hint); err != nil {
				return err
			}
			hits = append(hits, h)
		}
		return rows.Err()
	}
	if strings.HasPrefix(q, "#") {
		if n, err := strconv.ParseInt(q[1:], 10, 64); err == nil {
			if err = collect("ticket", `SELECT id,subject,status FROM tickets WHERE id=?`, n); err != nil {
				return nil, err
			}
		}
	}
	if err := collect("ticket", `SELECT id,subject,status FROM tickets WHERE subject LIKE ? ESCAPE '\' ORDER BY id DESC LIMIT 6`, p); err != nil {
		return nil, err
	}
	if err := collect("customer", `SELECT cu.id,cu.name,cu.email FROM customers cu WHERE cu.name LIKE ? ESCAPE '\' OR cu.email LIKE ? ESCAPE '\' ORDER BY cu.name LIMIT 5`, p, p); err != nil {
		return nil, err
	}
	if err := collect("organisation", `SELECT id,name,plan FROM organisations WHERE name LIKE ? ESCAPE '\' ORDER BY name LIMIT 4`, p); err != nil {
		return nil, err
	}
	return map[string]any{"items": hits}, nil
}
