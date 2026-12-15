package main

import (
	"database/sql"
	"strconv"
	"strings"
	"time"
)

// listSpec is the one SQL builder of COMMON 1.12. columns, from, sorts and the default sort
// are written by the programmer; request text reaches SQL only as an argument.
type listSpec struct {
	columns, from           string
	sorts                   map[string]string
	defaultSort, defaultDir string
	pk                      string // the primary key the order always ends with
	where                   []string
	args                    []any
}

func (l *listSpec) and(cond string, args ...any) {
	l.where = append(l.where, cond)
	l.args = append(l.args, args...)
}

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

func (l *listSpec) inInts(column string, values []int64) {
	args := make([]any, len(values))
	for i, v := range values {
		args[i] = v
	}
	l.and(column+" IN ("+placeholders(len(values))+")", args...)
}

type Page struct {
	Items    any `json:"items"`
	Total    int `json:"total"`
	Page     int `json:"page"`
	PageSize int `json:"pageSize"`
}

// oneOf validates a comma-separated filter against the values the list declares (422 otherwise).
func (c *Ctx) oneOf(param string, allowed ...string) ([]string, error) {
	values := c.csvParam(param)
	for _, v := range values {
		ok := false
		for _, a := range allowed {
			ok = ok || a == v
		}
		if !ok {
			return nil, c.invalidParam(param, "Unknown value "+v+".", "Ukjent verdi "+v+".")
		}
	}
	return values, nil
}

// intsParam reads a comma-separated list of whole numbers.
func (c *Ctx) intsParam(param string) ([]int64, error) {
	var out []int64
	for _, v := range c.csvParam(param) {
		n, err := strconv.ParseInt(v, 10, 64)
		if err != nil {
			return nil, c.invalidParam(param, "Must be a whole number.", "Må være et heltall.")
		}
		out = append(out, n)
	}
	return out, nil
}

// dateParam validates YYYY-MM-DD.
func (c *Ctx) dateParam(param string) (string, error) {
	v := c.q(param)
	if v == "" {
		return "", nil
	}
	if _, err := time.Parse("2006-01-02", v); err != nil {
		return "", c.invalidParam(param, "Use the form YYYY-MM-DD.", "Bruk formen ÅÅÅÅ-MM-DD.")
	}
	return v, nil
}

func (l *listSpec) condition() string {
	if len(l.where) == 0 {
		return ""
	}
	return " WHERE " + strings.Join(l.where, " AND ")
}

// orderBy validates sort and dir against the list's own map and answers the ORDER BY clause.
func (c *Ctx) orderBy(l *listSpec) (string, error) {
	sortKey, dir := l.defaultSort, l.defaultDir
	if v := c.q("sort"); v != "" {
		if _, ok := l.sorts[v]; !ok {
			return "", c.invalidParam("sort", "Unknown sort key.", "Ukjent sorteringsnøkkel.")
		}
		sortKey = v
	}
	if v := c.q("dir"); v != "" {
		switch strings.ToLower(v) {
		case "asc":
			dir = "ASC"
		case "desc":
			dir = "DESC"
		default:
			return "", c.invalidParam("dir", "Use asc or desc.", "Bruk asc eller desc.")
		}
	}
	dir = strings.ToUpper(dir)
	return " ORDER BY " + l.sorts[sortKey] + " " + dir + ", " + l.pk + " " + dir, nil
}

// paged runs the counted, sorted, windowed query of a list.
func (c *Ctx) paged(l *listSpec, scan func(*sql.Rows) (any, error)) (*Page, error) {
	page, size := 1, 25
	if v := c.q("page"); v != "" {
		n, err := strconv.Atoi(v)
		if err != nil || n < 1 {
			return nil, c.invalidParam("page", "Must be 1 or more.", "Må være 1 eller mer.")
		}
		page = n
	}
	if v := c.q("pageSize"); v != "" {
		n, err := strconv.Atoi(v)
		if err != nil || n < 1 || n > 200 {
			return nil, c.invalidParam("pageSize", "Must be 1 to 200.", "Må være 1 til 200.")
		}
		size = n
	}
	order, err := c.orderBy(l)
	if err != nil {
		return nil, err
	}
	cond := l.condition()
	var total int
	if err := c.db.QueryRow("SELECT count(*) FROM "+l.from+cond, l.args...).Scan(&total); err != nil {
		return nil, err
	}
	args := append(append([]any{}, l.args...), size, (page-1)*size)
	rows, err := c.db.Query("SELECT "+l.columns+" FROM "+l.from+cond+order+" LIMIT ? OFFSET ?", args...)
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
	return &Page{Items: items, Total: total, Page: page, PageSize: size}, nil
}

// boolParam reads true or false; "" means the filter is not set.
func (c *Ctx) boolParam(param string) (*bool, error) {
	switch c.q(param) {
	case "":
		return nil, nil
	case "true":
		t := true
		return &t, nil
	case "false":
		f := false
		return &f, nil
	}
	return nil, c.invalidParam(param, "Use true or false.", "Bruk true eller false.")
}
