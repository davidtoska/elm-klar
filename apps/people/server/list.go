package main

import (
	"strings"
	"time"
)

// The list contract of COMMON 1.12: page, pageSize, sort, dir, q, from, to and
// the filters a list declares. Text from the request reaches SQL only as a ?
// argument; sort is looked up in a map the programmer wrote; dir is one of two
// constants; the order ends with the first column, which is the primary key, so
// paging is stable. A bad sort key, filter value or date is 422 with the
// parameter's name in fields.

type page struct {
	Items    any `json:"items"`
	Total    int `json:"total"`
	Page     int `json:"page"`
	PageSize int `json:"pageSize"`
}

type listSpec struct {
	sorts       map[string]string // request key -> SQL expression
	defaultSort string
	defaultDir  string
}

// paging returns the validated ORDER BY, page number, size and offset.
func (q *req) paging(spec listSpec) (order string, pageNo, size, offset int, err error) {
	pageNo = q.intParam("page", 1)
	size = q.intParam("pageSize", 25)
	if pageNo < 1 || size < 1 || size > 200 {
		return "", 0, 0, 0, fieldErrors(map[string]string{"page": q.say("page must be 1 or more and pageSize between 1 and 200", "page må være minst 1 og pageSize mellom 1 og 200")})
	}
	key := q.param("sort")
	if key == "" {
		key = spec.defaultSort
	}
	expr, ok := spec.sorts[key]
	if !ok {
		return "", 0, 0, 0, fieldErrors(map[string]string{"sort": q.say("Unknown sort key "+key, "Ukjent sorteringsnøkkel "+key)})
	}
	dir := strings.ToLower(q.param("dir"))
	if dir == "" {
		dir = spec.defaultDir
	}
	if dir != "asc" && dir != "desc" {
		return "", 0, 0, 0, fieldErrors(map[string]string{"dir": q.say("dir must be asc or desc", "dir må være asc eller desc")})
	}
	D := strings.ToUpper(dir)
	return strings.ReplaceAll(expr, ", ", " "+D+", ") + " " + D + ", 1 " + D, pageNo, size, (pageNo - 1) * size, nil
}

// dateParam reads a YYYY-MM-DD parameter; a malformed one is 422 on its name.
func (q *req) dateParam(name string) (string, error) {
	v := q.param(name)
	if v == "" {
		return "", nil
	}
	if _, err := time.Parse("2006-01-02", v); err != nil {
		return "", fieldErrors(map[string]string{name: q.say(name+" must be a date as YYYY-MM-DD", name+" må være en dato som ÅÅÅÅ-MM-DD")})
	}
	return v, nil
}

// filter collects WHERE clauses with their arguments.
type filter struct {
	clauses []string
	args    []any
}

func (f *filter) add(clause string, args ...any) {
	f.clauses = append(f.clauses, clause)
	f.args = append(f.args, args...)
}

// in adds column IN (?, ?, ...) with one placeholder per value.
func (f *filter) in(column string, values []string) {
	if len(values) == 0 {
		return
	}
	marks := strings.TrimSuffix(strings.Repeat("?,", len(values)), ",")
	args := make([]any, len(values))
	for i, v := range values {
		args[i] = v
	}
	f.add(column+" IN ("+marks+")", args...)
}

func (f *filter) where() string {
	if len(f.clauses) == 0 {
		return ""
	}
	return " WHERE " + strings.Join(f.clauses, " AND ")
}

// likePattern escapes % _ \ for use with ESCAPE '\'.
func likePattern(s string) string {
	r := strings.NewReplacer(`\`, `\\`, `%`, `\%`, `_`, `\_`)
	return "%" + strings.ToLower(r.Replace(s)) + "%"
}
