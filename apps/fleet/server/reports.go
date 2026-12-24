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
