package main

import (
	"database/sql"
	"strings"
)

// paged runs a counted, sorted, windowed query. cols and from are fixed SQL written in this
// package; user input only ever reaches the arguments or the whitelist in sorts.
func (c *Ctx) paged(cols, from string, w *where, sorts map[string]string, fallback string, scan func(*sql.Rows) (any, error)) (any, error) {
	p := c.paging(25)
	var total int
	if err := c.db.QueryRow("SELECT count(*) FROM "+from+w.sql(), w.args...).Scan(&total); err != nil {
		return nil, err
	}
	args := append(append([]any{}, w.args...), p.Size, p.Offset)
	rows, err := c.db.Query("SELECT "+cols+" FROM "+from+w.sql()+" ORDER BY "+c.sortClause(sorts, fallback)+" LIMIT ? OFFSET ?", args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []any{}
	for rows.Next() {
		item, err := scan(rows)
		if err != nil {
			return nil, err
		}
		items = append(items, item)
	}
	if err = rows.Err(); err != nil {
		return nil, err
	}
	return Page{Items: items, Total: total, Page: p.Page, PageSize: p.Size}, nil
}

// search adds a case-insensitive substring condition over the given columns.
func (w *where) search(q string, columns ...string) {
	if q == "" {
		return
	}
	parts := make([]string, len(columns))
	args := make([]any, len(columns))
	for i, col := range columns {
		parts[i] = col + " LIKE ? ESCAPE '\\'"
		args[i] = likePattern(q)
	}
	w.add("("+strings.Join(parts, " OR ")+")", args...)
}

// intFilter adds column = value when the query parameter is a positive integer.
func (c *Ctx) intFilter(w *where, param, column string) error {
	v := c.q(param)
	if v == "" {
		return nil
	}
	n, ok := atoi(v)
	if !ok {
		return fieldError(param, "Must be a number.")
	}
	w.add(column+" = ?", n)
	return nil
}

func atoi(s string) (int64, bool) {
	var n int64
	if s == "" {
		return 0, false
	}
	for _, r := range s {
		if r < '0' || r > '9' {
			return 0, false
		}
		n = n*10 + int64(r-'0')
		if n > 1<<40 {
			return 0, false
		}
	}
	return n, true
}

// wards limits a query for a guardian to their own children; others see everything.
func (c *Ctx) wards(w *where, studentColumn string) {
	if c.actor.Role == roleGuardian {
		w.add(studentColumn+" IN (SELECT student FROM guardian_links WHERE user=?)", c.actor.ID)
	}
}

func (c *Ctx) isWard(student int64) bool {
	if c.actor.Role != roleGuardian {
		return true
	}
	var n int
	_ = c.db.QueryRow(`SELECT count(*) FROM guardian_links WHERE user=? AND student=?`, c.actor.ID, student).Scan(&n)
	return n > 0
}

// reader wraps a read handler with a minimum role.
func (s *Server) readAs(min, pattern string, handler func(*Ctx) (any, error)) {
	s.read(pattern, func(c *Ctx) (any, error) {
		if err := requireRole(c.actor, min); err != nil {
			return nil, err
		}
		return handler(c)
	})
}

func required(fields map[string]string, name, value, message string) {
	if strings.TrimSpace(value) == "" {
		fields[name] = message
	}
}
