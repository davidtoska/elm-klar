package main

import (
	"database/sql"
	"net/url"
	"strconv"
	"strings"
	"time"
)

// filterSpec is one declared filter parameter. allowed lists the accepted values; nil
// accepts any value (always bound as an argument).
type filterSpec struct {
	column  string
	allowed []string
}

// listSpec is written by the programmer; only its arguments come from a request
// (COMMON 1.12). columns, from, every sorts value and pk are SQL text, never user input.
type listSpec struct {
	columns, from           string
	sorts                   map[string]string // request key -> SQL expression
	defaultSort, defaultDir string
	pk                      string // unique tie-breaker, ends every order
	searchColumns           []string
	dateColumn              string // expression holding YYYY-MM-DD, for from and to
	filters                 map[string]filterSpec
	where                   []string
	args                    []any
}

// listQuery, when a test sets it, is told the query of every page (perf_test.go asks for its plan).
var listQuery func(text string, args []any)

// Page is the answer of every paged list.
type Page struct {
	Items    []any `json:"items"`
	Total    int   `json:"total"`
	Page     int   `json:"page"`
	PageSize int   `json:"pageSize"`
}

func (l *listSpec) and(cond string, args ...any) {
	l.where = append(l.where, cond)
	l.args = append(l.args, args...)
}

// like adds a case-insensitive contains match over columns; % _ and \ in q are escaped.
func (l *listSpec) like(q string, columns ...string) {
	if q == "" || len(columns) == 0 {
		return
	}
	escaped := strings.NewReplacer(`\`, `\\`, `%`, `\%`, `_`, `\_`).Replace(q)
	parts := make([]string, len(columns))
	args := make([]any, len(columns))
	for i, column := range columns {
		parts[i] = column + ` LIKE ? ESCAPE '\'`
		args[i] = "%" + escaped + "%"
	}
	l.and("("+strings.Join(parts, " OR ")+")", args...)
}

// in adds column IN (?, ?, ...), one placeholder per value; no values match nothing.
func (l *listSpec) in(column string, values []string) {
	if len(values) == 0 {
		l.and("0")
		return
	}
	args := make([]any, len(values))
	for i, v := range values {
		args[i] = v
	}
	l.and(column+" IN ("+strings.TrimSuffix(strings.Repeat("?,", len(values)), ",")+")", args...)
}

// paged reads page, pageSize, sort, dir, q, from, to and the declared filters from the
// request, answers 422 with the parameter names in fields for a bad one, and runs the
// count and the page query on the request's transaction.
func (c *Ctx) paged(l *listSpec, scan func(*sql.Rows) (any, error)) (*Page, error) {
	bad := newProblem(422, "validation", c.say("validation"))
	query, parseErr := url.ParseQuery(c.r.URL.RawQuery)
	if parseErr != nil {
		// A bare semicolon is dropped silently by r.URL.Query(); refuse it instead.
		bad.Fields["query"] = c.say("listSyntax")
		return nil, bad
	}
	whole := func(name string, fallback, min, max int, key string) int {
		raw := query.Get(name)
		if raw == "" {
			return fallback
		}
		n, err := strconv.Atoi(raw)
		if err != nil || n < min || n > max {
			arg := min
			if key == "listPageSize" {
				arg = max
			}
			bad.Fields[name] = c.say(key, arg)
			return fallback
		}
		return n
	}
	page := whole("page", 1, 1, 1<<30, "listNumber")
	pageSize := whole("pageSize", 25, 1, 200, "listPageSize")
	sortKey := l.defaultSort
	if v := query.Get("sort"); v != "" {
		if _, ok := l.sorts[v]; ok {
			sortKey = v
		} else {
			bad.Fields["sort"] = c.say("listSort")
		}
	}
	dir := strings.ToUpper(l.defaultDir)
	if dir != "DESC" {
		dir = "ASC"
	}
	switch strings.ToLower(query.Get("dir")) {
	case "":
	case "asc":
		dir = "ASC"
	case "desc":
		dir = "DESC"
	default:
		bad.Fields["dir"] = c.say("listDir")
	}
	for _, name := range []string{"from", "to"} {
		v := query.Get(name)
		if v == "" {
			continue
		}
		if _, err := time.Parse("2006-01-02", v); err != nil || l.dateColumn == "" {
			bad.Fields[name] = c.say("listDate")
			continue
		}
		op := ">="
		if name == "to" {
			op = "<="
		}
		l.and(l.dateColumn+" "+op+" ?", v)
	}
	for name, f := range l.filters {
		raw := query.Get(name)
		if raw == "" {
			continue
		}
		values := strings.Split(raw, ",")
		ok := true
		for _, v := range values {
			if f.allowed != nil && !contains(f.allowed, v) {
				ok = false
			}
		}
		if !ok {
			bad.Fields[name] = c.say("listFilter")
			continue
		}
		l.in(f.column, values)
	}
	l.like(query.Get("q"), l.searchColumns...)
	if len(bad.Fields) > 0 {
		return nil, bad
	}
	where := l.condition()
	result := &Page{Items: []any{}, Page: page, PageSize: pageSize}
	var err error
	if result.Total, err = c.countOf(l); err != nil {
		return nil, err
	}
	order := l.sorts[sortKey] + " " + dir + ", " + l.pk + " " + dir
	text := "SELECT " + l.columns + " FROM " + l.from + where + " ORDER BY " + order + " LIMIT ? OFFSET ?"
	args := append(append([]any{}, l.args...), pageSize, (page-1)*pageSize)
	if listQuery != nil {
		listQuery(text, args)
	}
	rows, err := c.tx.Query(text, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close() // closed before the handler's next query: rows are read to the end here
	for rows.Next() {
		item, err := scan(rows)
		if err != nil {
			return nil, err
		}
		result.Items = append(result.Items, item)
	}
	return result, rows.Err()
}

func (l *listSpec) condition() string {
	if len(l.where) == 0 {
		return ""
	}
	return " WHERE " + strings.Join(l.where, " AND ")
}

// countOf counts the rows of a list without reading them.
func (c *Ctx) countOf(l *listSpec) (n int, err error) {
	err = c.tx.QueryRow("SELECT COUNT(*) FROM "+l.from+l.condition(), l.args...).Scan(&n)
	return
}

func contains(list []string, value string) bool {
	for _, v := range list {
		if v == value {
			return true
		}
	}
	return false
}
