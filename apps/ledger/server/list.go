package main

import (
	"database/sql"
	"net/url"
	"strconv"
	"strings"
	"time"
)

// Page is the shape of every list reply (COMMON 1.12).
type Page struct {
	Items    any `json:"items"`
	Total    int `json:"total"`
	Page     int `json:"page"`
	PageSize int `json:"pageSize"`
}

// listSpec describes one server-side list: a FROM clause, the selected columns, the
// WHERE conditions collected from the query string, and the columns the client may sort by.
// Text from the request reaches SQL only as an argument; sort is looked up in sorts.
type listSpec struct {
	columns     string
	from        string
	where       []string
	args        []any
	sorts       map[string]string
	defaultSort string
	defaultDir  string
}

func (l *listSpec) and(cond string, args ...any) {
	l.where = append(l.where, cond)
	l.args = append(l.args, args...)
}

// in adds column IN (...) with one placeholder per value.
func (l *listSpec) in(column string, values []string) {
	if len(values) == 0 {
		return
	}
	marks := strings.TrimSuffix(strings.Repeat("?,", len(values)), ",")
	args := make([]any, len(values))
	for i, v := range values {
		args[i] = v
	}
	l.and(column+" IN ("+marks+")", args...)
}

// like adds a case-insensitive contains match over several columns.
func (l *listSpec) like(q string, columns ...string) {
	if q == "" {
		return
	}
	parts := make([]string, len(columns))
	args := make([]any, len(columns))
	esc := strings.NewReplacer(`\`, `\\`, `%`, `\%`, `_`, `\_`).Replace(q)
	for i, col := range columns {
		parts[i] = col + ` LIKE ? ESCAPE '\'`
		args[i] = "%" + esc + "%"
	}
	l.and("("+strings.Join(parts, " OR ")+")", args...)
}

// oneOf records a 422 for parameter name when its value is not in the allowed set and
// reports whether the value may be used.
func (c *Ctx) oneOf(name string, allowed ...string) bool {
	v := c.str(name)
	if v == "" {
		return false
	}
	for _, a := range allowed {
		if v == a {
			return true
		}
	}
	c.badParam(name, "Unknown value.", "Ukjent verdi.")
	return false
}

func (c *Ctx) badParam(name, en, nb string) {
	if c.bad == nil {
		c.bad = fieldErrors{}
	}
	c.bad.add(name, c.say(en, nb))
}

func (c *Ctx) paged(l *listSpec, scan func(*sql.Rows) (any, error)) (*Page, error) {
	page, size := 1, 25
	if _, err := url.ParseQuery(c.r.URL.RawQuery); err != nil {
		c.badParam("query", "The query string is malformed.", "Søkestrengen er ugyldig.")
	}
	if v := c.str("page"); v != "" {
		if n, err := strconv.Atoi(v); err == nil && n >= 1 {
			page = n
		} else {
			c.badParam("page", "Use a whole number from 1.", "Bruk et helt tall fra 1.")
		}
	}
	if v := c.str("pageSize"); v != "" {
		if n, err := strconv.Atoi(v); err == nil && n >= 1 {
			size = min(n, 200)
		} else {
			c.badParam("pageSize", "Use a whole number from 1 to 200.", "Bruk et helt tall fra 1 til 200.")
		}
	}
	sortKey, dir := c.str("sort"), strings.ToLower(c.str("dir"))
	expr := l.sorts[l.defaultSort]
	if sortKey != "" {
		e, ok := l.sorts[sortKey]
		if !ok {
			c.badParam("sort", "Unknown sort key.", "Ukjent sorteringsnøkkel.")
		}
		expr = e
	} else {
		dir = l.defaultDir
	}
	if dir == "" {
		dir = l.defaultDir
	}
	if dir != "asc" && dir != "desc" {
		c.badParam("dir", "Use asc or desc.", "Bruk asc eller desc.")
		dir = "asc"
	}
	if err := c.bad.err(); err != nil {
		return nil, err
	}
	where := ""
	if len(l.where) > 0 {
		where = " WHERE " + strings.Join(l.where, " AND ")
	}
	var total int
	if err := c.db.QueryRow("SELECT COUNT(*) FROM "+l.from+where, l.args...).Scan(&total); err != nil {
		return nil, err
	}
	query := "SELECT " + l.columns + " FROM " + l.from + where + " ORDER BY " + expr + " " + dir + ", 1 " + dir +
		" LIMIT " + strconv.Itoa(size) + " OFFSET " + strconv.Itoa((page-1)*size)
	rows, err := c.db.Query(query, l.args...)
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
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return &Page{Items: items, Total: total, Page: page, PageSize: size}, nil
}

// validDate reports whether s is a calendar date YYYY-MM-DD.
func validDate(s string) bool {
	_, err := time.Parse("2006-01-02", s)
	return err == nil
}

// dateFilter applies from and to; a malformed date is a 422 naming the parameter.
func (c *Ctx) dateFilter(l *listSpec, column string) {
	if from := c.str("from"); from != "" {
		if validDate(from) {
			l.and(column+" >= ?", from)
		} else {
			c.badParam("from", "Enter a date as YYYY-MM-DD.", "Skriv datoen som ÅÅÅÅ-MM-DD.")
		}
	}
	if to := c.str("to"); to != "" {
		if validDate(to) {
			l.and(column+" <= ?", to)
		} else {
			c.badParam("to", "Enter a date as YYYY-MM-DD.", "Skriv datoen som ÅÅÅÅ-MM-DD.")
		}
	}
}
