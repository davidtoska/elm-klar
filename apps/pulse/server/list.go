package main

import (
	"database/sql"
	"fmt"
	"strconv"
	"strings"
	"time"
)

// listSpec builds one list query (COMMON 1.12). columns, from, the sort expressions and the
// conditions are written by the programmer; text from the request reaches SQL only as an argument.
type listSpec struct {
	columns, from string
	sorts         map[string]string // request key -> SQL expression
	defaultSort   string
	defaultDir    string
	primaryKey    string // the order always ends with it, so paging is stable
	where         []string
	args          []any
	fields        map[string]string // problems found while reading the request, by parameter
}

func (l *listSpec) and(cond string, args ...any) {
	l.where = append(l.where, cond)
	l.args = append(l.args, args...)
}

// like keeps the rows where any of the columns contains q (% _ and \ are escaped).
func (l *listSpec) like(q string, columns ...string) {
	if q == "" || len(columns) == 0 {
		return
	}
	pattern := "%" + strings.NewReplacer(`\`, `\\`, `%`, `\%`, `_`, `\_`).Replace(q) + "%"
	parts := make([]string, len(columns))
	args := make([]any, len(columns))
	for i, col := range columns {
		parts[i] = col + ` LIKE ? ESCAPE '\'`
		args[i] = pattern
	}
	l.and("("+strings.Join(parts, " OR ")+")", args...)
}

// in keeps the rows whose column is one of the values.
func (l *listSpec) in(column string, values []string) {
	if len(values) == 0 {
		return
	}
	args := make([]any, len(values))
	for i, v := range values {
		args[i] = v
	}
	l.and(column+" IN ("+placeholders(len(values))+")", args...)
}

// bad records a problem with a request parameter; the list answers 422 with it.
func (l *listSpec) bad(param, message string) {
	if l.fields == nil {
		l.fields = map[string]string{}
	}
	l.fields[param] = message
}

// csvParam reads a comma-separated filter and checks each value against the allowed ones.
func (c *Ctx) csvParam(l *listSpec, name string, allowed ...string) []string {
	var out []string
	for _, part := range strings.Split(c.q(name), ",") {
		part = strings.TrimSpace(part)
		if part == "" {
			continue
		}
		ok := len(allowed) == 0
		for _, a := range allowed {
			ok = ok || a == part
		}
		if !ok {
			l.bad(name, c.say("Unknown value: "+part, "Ukjent verdi: "+part))
			continue
		}
		out = append(out, part)
	}
	return out
}

// dateParam reads from or to (YYYY-MM-DD) and returns the day, or false when absent or malformed.
func (c *Ctx) dateParam(l *listSpec, name string) (time.Time, bool) {
	v := c.q(name)
	if v == "" {
		return time.Time{}, false
	}
	t, err := time.Parse("2006-01-02", v)
	if err != nil {
		l.bad(name, c.say("Use the form YYYY-MM-DD.", "Bruk formen ÅÅÅÅ-MM-DD."))
		return time.Time{}, false
	}
	return t, true
}

// orderBy reads sort and dir, records a problem for an unknown key or direction, and returns the
// ORDER BY text built from the list's own map (never from the request).
func (c *Ctx) orderBy(l *listSpec) string {
	sortKey, dir := l.defaultSort, strings.ToUpper(l.defaultDir)
	if v := c.q("sort"); v != "" {
		if _, ok := l.sorts[v]; !ok {
			l.bad("sort", c.say("Unknown sort key: "+v, "Ukjent sorteringsnøkkel: "+v))
		} else {
			sortKey = v
		}
	}
	if v := c.q("dir"); v != "" {
		switch strings.ToLower(v) {
		case "asc":
			dir = "ASC"
		case "desc":
			dir = "DESC"
		default:
			l.bad("dir", c.say("Use asc or desc.", "Bruk asc eller desc."))
		}
	}
	if dir != "DESC" {
		dir = "ASC"
	}
	order := l.sorts[sortKey] + " " + dir
	if l.primaryKey != "" {
		order += ", " + l.primaryKey + " " + dir
	}
	return order
}

func (l *listSpec) condition() string {
	if len(l.where) == 0 {
		return ""
	}
	return " WHERE " + strings.Join(l.where, " AND ")
}

type Page struct {
	Items    any `json:"items"`
	Total    int `json:"total"`
	Page     int `json:"page"`
	PageSize int `json:"pageSize"`
}

// paged runs the list: total, then one page of rows turned into items by scan.
func (c *Ctx) paged(l *listSpec, scan func(*sql.Rows) (any, error)) (*Page, error) {
	page, size := 1, 25
	intParam := func(name string, min, max int, into *int) {
		v := c.q(name)
		if v == "" {
			return
		}
		n, err := strconv.Atoi(v)
		if err != nil || n < min || n > max {
			l.bad(name, c.say(fmt.Sprintf("Use a whole number from %d to %d.", min, max), fmt.Sprintf("Bruk et helt tall fra %d til %d.", min, max)))
			return
		}
		*into = n
	}
	intParam("page", 1, 1_000_000, &page)
	intParam("pageSize", 1, 200, &size)
	order := c.orderBy(l)
	if len(l.fields) > 0 {
		return nil, c.invalid(l.fields)
	}
	cond := l.condition()
	var total int
	if err := c.db.QueryRow("SELECT COUNT(*) FROM "+l.from+cond, l.args...).Scan(&total); err != nil {
		return nil, err
	}
	args := append(append([]any{}, l.args...), size, (page-1)*size)
	rows, err := c.db.Query("SELECT "+l.columns+" FROM "+l.from+cond+" ORDER BY "+order+" LIMIT ? OFFSET ?", args...)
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
	return &Page{Items: items, Total: total, Page: page, PageSize: size}, rows.Err()
}
