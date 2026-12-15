package main

import (
	"database/sql"
	"strconv"
	"strings"
	"time"
)

// Page is the answer of every list (COMMON 1.12).
type Page struct {
	Items    any `json:"items"`
	Total    int `json:"total"`
	Page     int `json:"page"`
	PageSize int `json:"pageSize"`
}

// listSpec describes one server list. columns, from, sorts and pk are written by the
// programmer; request text reaches SQL only as a `?` argument.
type listSpec struct {
	columns     string
	from        string
	pk          string
	sorts       map[string]string
	defaultSort string
	defaultDir  string
	where       []string
	args        []any
	errs        fieldErrors
}

func newList(columns, from, pk string, sorts map[string]string, defaultSort, defaultDir string) *listSpec {
	return &listSpec{columns: columns, from: from, pk: pk, sorts: sorts, defaultSort: defaultSort, defaultDir: defaultDir, errs: fieldErrors{}}
}

func (l *listSpec) and(cond string, args ...any) {
	l.where = append(l.where, cond)
	l.args = append(l.args, args...)
}

// like adds a case-insensitive contains match over several columns; % _ and \ in the text
// are escaped, so a search for "%" matches only a percent sign.
func (l *listSpec) like(q string, columns ...string) {
	if q == "" {
		return
	}
	esc := strings.NewReplacer(`\`, `\\`, `%`, `\%`, `_`, `\_`).Replace(q)
	parts := make([]string, len(columns))
	args := make([]any, len(columns))
	for i, col := range columns {
		parts[i] = col + ` LIKE ? ESCAPE '\'`
		args[i] = "%" + esc + "%"
	}
	l.and("("+strings.Join(parts, " OR ")+")", args...)
}

// in adds `column IN (?, ?, ...)`, one placeholder per value.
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

// values reads a comma-separated filter parameter.
func (c *Ctx) values(name string) []string {
	out := []string{}
	for _, v := range strings.Split(c.r.URL.Query().Get(name), ",") {
		if v = strings.TrimSpace(v); v != "" {
			out = append(out, v)
		}
	}
	return out
}

func (c *Ctx) badValue(l *listSpec, name string) {
	l.errs.add(name, c.say("This value is not allowed here.", "Denne verdien er ikke tillatt her."))
}

// enumFilter filters on a column with a closed set of values; an unknown value is 422.
func (c *Ctx) enumFilter(l *listSpec, name, column string, allowed []string) {
	vals := c.values(name)
	for _, v := range vals {
		ok := false
		for _, a := range allowed {
			ok = ok || a == v
		}
		if !ok {
			c.badValue(l, name)
			return
		}
	}
	l.in(column, vals)
}

// intFilter adds `column op ?` for a whole number parameter (op is `>=` or `<=`).
func (c *Ctx) intFilter(l *listSpec, name, column, op string) {
	raw := c.str(name)
	if raw == "" {
		return
	}
	n, err := strconv.ParseInt(raw, 10, 64)
	if err != nil || n < 0 {
		c.badValue(l, name)
		return
	}
	l.and(column+" "+op+" ?", n)
}

// dateFilter adds the `from` and `to` parameters (YYYY-MM-DD, whole days, UTC) on a column
// that holds stored moments.
func (c *Ctx) dateFilter(l *listSpec, column string) {
	if from := c.str("from"); from != "" {
		if _, err := time.Parse("2006-01-02", from); err != nil {
			c.badValue(l, "from")
		} else {
			l.and(column+" >= ?", from+"T00:00:00Z")
		}
	}
	if to := c.str("to"); to != "" {
		if _, err := time.Parse("2006-01-02", to); err != nil {
			c.badValue(l, "to")
		} else {
			l.and(column+" <= ?", to+"T23:59:59Z")
		}
	}
}

func (c *Ctx) intParam(l *listSpec, name string, def int) int {
	raw := c.str(name)
	if raw == "" {
		return def
	}
	n, err := strconv.Atoi(raw)
	if err != nil || n < 1 {
		c.badValue(l, name)
		return def
	}
	return n
}

// paged runs the list: count, then the page. The order always ends with the primary key, so
// paging is stable. An unknown sort key, direction or filter value is 422 with the parameter's name.
func (c *Ctx) paged(l *listSpec, scan func(*sql.Rows) (any, error)) (*Page, error) {
	page := c.intParam(l, "page", 1)
	size := c.intParam(l, "pageSize", 25)
	if size > 200 {
		size = 200
	}
	order := c.order(l)
	if err := l.errs.err(); err != nil {
		return nil, err
	}
	where := l.clause()
	var total int
	if err := c.db.QueryRow("SELECT COUNT(*) FROM "+l.from+where, l.args...).Scan(&total); err != nil {
		return nil, err
	}
	query := "SELECT " + l.columns + " FROM " + l.from + where + order +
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

// clause is the WHERE part of the list ("" when nothing filters).
func (l *listSpec) clause() string {
	if len(l.where) == 0 {
		return ""
	}
	return " WHERE " + strings.Join(l.where, " AND ")
}

// order reads sort and dir and answers the ORDER BY part, which always ends with the
// primary key; an unknown key or direction is noted in l.errs.
func (c *Ctx) order(l *listSpec) string {
	sortKey, dir := l.defaultSort, l.defaultDir
	if raw := c.str("sort"); raw != "" {
		if _, ok := l.sorts[raw]; !ok {
			l.errs.add("sort", c.say("Unknown sort key.", "Ukjent sorteringsnøkkel."))
		} else {
			sortKey = raw
		}
	}
	if raw := strings.ToLower(c.str("dir")); raw != "" {
		if raw != "asc" && raw != "desc" {
			l.errs.add("dir", c.say("Use asc or desc.", "Bruk asc eller desc."))
		} else {
			dir = raw
		}
	}
	return " ORDER BY " + l.sorts[sortKey] + " " + dir + ", " + l.pk + " " + dir
}
