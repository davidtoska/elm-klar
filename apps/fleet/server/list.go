package main

import (
	"database/sql"
	"strconv"
	"strings"
)

// listSpec is the one SQL builder of every list (COMMON 1.12). Text from the request
// reaches SQL only as a `?` argument; `sort` is looked up in `sorts` and the map's value is
// used; `dir` is one of two constants; LIMIT and OFFSET are integers the server made; the
// order always ends with the primary key, so paging is stable.
type listSpec struct {
	columns, from string
	pk            string
	sorts         map[string]string
	defaultSort   string
	defaultDir    string
	where         []string
	args          []any
}

// Page is the answer of every paged list.
type Page struct {
	Items    any `json:"items"`
	Total    int `json:"total"`
	Page     int `json:"page"`
	PageSize int `json:"pageSize"`
	// WindowDays and WindowFrom say how a date-windowed list was cut (plan 6.2); 0 means not cut.
	WindowDays int    `json:"windowDays"`
	WindowFrom string `json:"windowFrom,omitempty"`
}

func (l *listSpec) and(cond string, args ...any) {
	l.where = append(l.where, cond)
	l.args = append(l.args, args...)
}

// like adds a case-insensitive text search over the columns, with % _ and \ escaped.
func (l *listSpec) like(q string, columns ...string) {
	q = strings.TrimSpace(q)
	if q == "" || len(columns) == 0 {
		return
	}
	pattern := likePattern(q)
	parts := make([]string, len(columns))
	args := make([]any, len(columns))
	for i, column := range columns {
		parts[i] = column + ` LIKE ? ESCAPE '\'`
		args[i] = pattern
	}
	l.and("("+strings.Join(parts, " OR ")+")", args...)
}

// in adds `column IN (?, ?, ...)`, one placeholder per value.
func (l *listSpec) in(column string, values []string) {
	if len(values) == 0 {
		return
	}
	args := make([]any, len(values))
	for i, v := range values {
		args[i] = v
	}
	l.and(column+" IN ("+strings.TrimSuffix(strings.Repeat("?,", len(values)), ",")+")", args...)
}

// likePattern escapes % _ and \ so a search for "50%" finds that text.
func likePattern(text string) string {
	r := strings.NewReplacer(`\`, `\\`, "%", `\%`, "_", `\_`)
	return "%" + r.Replace(text) + "%"
}

// enumFilter reads a comma-separated filter whose values must be in allowed. An unknown
// value is a 422 that names the parameter.
func (c *Ctx) enumFilter(l *listSpec, param, column string, allowed []string) error {
	values := splitList(c.r.URL.Query().Get(param))
	for _, v := range values {
		if !contains(allowed, v) {
			return fieldProblem(param, "Unknown value "+v+".", "Ukjent verdi "+v+".")
		}
	}
	l.in(column, values)
	return nil
}

// idFilter reads a filter that is one record id.
func (c *Ctx) idFilter(l *listSpec, param, column string) error {
	raw := c.r.URL.Query().Get(param)
	if raw == "" {
		return nil
	}
	n, err := strconv.ParseInt(raw, 10, 64)
	if err != nil || n < 1 {
		return fieldProblem(param, "Must be a record id.", "Må være en post-id.")
	}
	l.and(column+"=?", n)
	return nil
}

// dateRange reads from and to (YYYY-MM-DD, inclusive) against a date or timestamp column
// stored as text that starts with the date.
func (c *Ctx) dateRange(l *listSpec, column string) error {
	v := c.r.URL.Query()
	if d := v.Get("from"); d != "" {
		if !isDate(d) {
			return fieldProblem("from", "Use a date like 2026-12-01.", "Bruk en dato som 2026-12-01.")
		}
		l.and(column+">=?", d)
	}
	if d := v.Get("to"); d != "" {
		if !isDate(d) {
			return fieldProblem("to", "Use a date like 2026-12-01.", "Bruk en dato som 2026-12-01.")
		}
		l.and(column+"<?", nextDay(d))
	}
	return nil
}

// paged runs the counted, sorted, paged list for the request's page, pageSize, sort and dir.
func (c *Ctx) paged(l *listSpec, scan func(*sql.Rows) (any, error)) (*Page, error) {
	v := c.r.URL.Query()
	page, size := 1, 25
	if raw := v.Get("page"); raw != "" {
		n, err := strconv.Atoi(raw)
		if err != nil || n < 1 {
			return nil, fieldProblem("page", "Page must be 1 or more.", "Side må være 1 eller mer.")
		}
		page = n
	}
	if raw := v.Get("pageSize"); raw != "" {
		n, err := strconv.Atoi(raw)
		if err != nil || n < 1 || n > 200 {
			return nil, fieldProblem("pageSize", "Page size must be between 1 and 200.", "Sidestørrelsen må være mellom 1 og 200.")
		}
		size = n
	}
	sort := v.Get("sort")
	if sort == "" {
		sort = l.defaultSort
	}
	expression, ok := l.sorts[sort]
	if !ok {
		return nil, fieldProblem("sort", "Unknown sort key "+sort+".", "Ukjent sorteringsnøkkel "+sort+".")
	}
	dir := l.defaultDir
	if dir == "" {
		dir = "asc"
	}
	switch v.Get("dir") {
	case "":
	case "asc", "desc":
		dir = v.Get("dir")
	default:
		return nil, fieldProblem("dir", "Direction must be asc or desc.", "Retningen må være asc eller desc.")
	}
	dir = strings.ToUpper(dir)
	clause := ""
	if len(l.where) > 0 {
		clause = " WHERE " + strings.Join(l.where, " AND ")
	}
	var total int
	if err := c.db.QueryRow("SELECT COUNT(*) FROM "+l.from+clause, l.args...).Scan(&total); err != nil {
		return nil, err
	}
	args := append(append([]any{}, l.args...), size, (page-1)*size)
	rows, err := c.db.Query("SELECT "+l.columns+" FROM "+l.from+clause+" ORDER BY "+expression+" "+dir+", "+l.pk+" "+dir+" LIMIT ? OFFSET ?", args...)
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
