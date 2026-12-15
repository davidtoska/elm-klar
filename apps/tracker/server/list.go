package main

import (
	"net/http"
	"net/url"
	"sort"
	"strconv"
	"strings"
)

// paging reads page (1-based) and pageSize (1 to 200). The wrapper has already refused anything
// else (validateList), so a bad number never reaches here. Lists page; there is no offset form yet.
type paging struct{ Page, Size, Offset int }

func (c *Ctx) paging(defaultSize int) paging {
	size := defaultSize
	if n, err := strconv.Atoi(c.q("pageSize")); err == nil && n > 0 && n <= 200 {
		size = n
	}
	page := 1
	if n, err := strconv.Atoi(c.q("page")); err == nil && n > 0 {
		page = n
	}
	return paging{Page: page, Size: size, Offset: (page - 1) * size}
}

// listRule declares what a list accepts: its sort keys and its filters. A filter with a nil value
// list takes any text; one with values takes only those (several, comma-separated).
type listRule struct {
	sorts   map[string]string
	valid   map[string]func(string) bool // extra check of every value of a filter
	dates   []string                     // filters that take a YYYY-MM-DD date
	filters map[string][]string
}

// validateList answers 422 with the name of every parameter that is unknown or has a bad value.
func validateList(r *http.Request, query url.Values, rule *listRule) error {
	bad := map[string]string{}
	for name, values := range query {
		v := strings.TrimSpace(values[0])
		switch name {
		case "page":
			if n, err := strconv.Atoi(v); err != nil || n < 1 {
				bad[name] = sayFor(r, "Must be a whole number from 1.", "Må være et helt tall fra 1.")
			}
		case "pageSize":
			if n, err := strconv.Atoi(v); err != nil || n < 1 || n > 200 {
				bad[name] = sayFor(r, "Must be a whole number from 1 to 200.", "Må være et helt tall fra 1 til 200.")
			}
		case "sort":
			if _, ok := rule.sorts[v]; !ok {
				bad[name] = sayFor(r, "Unknown sort key. Use one of: ", "Ukjent sorteringsnøkkel. Bruk en av: ") + strings.Join(sortedKeys(rule.sorts), ", ") + "."
			}
		case "dir":
			if v != "asc" && v != "desc" {
				bad[name] = sayFor(r, "Must be asc or desc.", "Må være asc eller desc.")
			}
		case "from", "to":
			if _, ok := parseDate(v); !ok {
				bad[name] = sayFor(r, "Must be a date as YYYY-MM-DD.", "Må være en dato som ÅÅÅÅ-MM-DD.")
			}
		case "q":
		default:
			allowed, known := rule.filters[name]
			if !known {
				bad[name] = sayFor(r, "Unknown parameter.", "Ukjent parameter.")
				continue
			}
			if contains(rule.dates, name) {
				if _, ok := parseDate(v); !ok {
					bad[name] = sayFor(r, "Must be a date as YYYY-MM-DD.", "Må være en dato som ÅÅÅÅ-MM-DD.")
				}
				continue
			}
			for _, part := range strings.Split(v, ",") {
				part = strings.TrimSpace(part)
				if part == "" {
					continue
				}
				if allowed == nil {
					if check := rule.valid[name]; check != nil && !check(part) {
						bad[name] = sayFor(r, "Unknown value ", "Ukjent verdi ") + part + "."
						break
					}
				} else if !contains(allowed, part) {
					bad[name] = sayFor(r, "Unknown value ", "Ukjent verdi ") + part + sayFor(r, ". Use one of: ", ". Bruk en av: ") + strings.Join(allowed, ", ") + "."
					break
				}
			}
		}
	}
	if len(bad) > 0 {
		return (&Ctx{r: r}).invalid(bad)
	}
	return nil
}

func sortedKeys(m map[string]string) []string {
	out := make([]string, 0, len(m))
	for k := range m {
		out = append(out, k)
	}
	sort.Strings(out)
	return out
}

func contains(list []string, v string) bool {
	for _, s := range list {
		if s == v {
			return true
		}
	}
	return false
}

type Page struct {
	Items    any `json:"items"`
	Total    int `json:"total"`
	Page     int `json:"page"`
	PageSize int `json:"pageSize"`
}

// sortClause picks a whitelisted ORDER BY from the sort and dir parameters.
func (c *Ctx) sortClause(allowed map[string]string, fallback string) string {
	column, ok := allowed[c.q("sort")]
	if !ok {
		return fallback
	}
	dir := "ASC"
	if strings.EqualFold(c.q("dir"), "desc") {
		dir = "DESC"
	}
	return column + " " + dir + ", " + fallback
}

// where collects SQL conditions and their arguments.
type where struct {
	parts []string
	args  []any
}

func (w *where) add(cond string, args ...any) {
	w.parts = append(w.parts, cond)
	w.args = append(w.args, args...)
}

func (w *where) in(column string, values []string) {
	if len(values) == 0 {
		return
	}
	args := make([]any, len(values))
	for i, v := range values {
		args[i] = v
	}
	w.add(column+" IN ("+placeholders(len(values))+")", args...)
}

func (w *where) sql() string {
	if len(w.parts) == 0 {
		return ""
	}
	return " WHERE " + strings.Join(w.parts, " AND ")
}

func likePattern(q string) string {
	q = strings.NewReplacer(`\`, `\\`, `%`, `\%`, `_`, `\_`).Replace(q)
	return "%" + q + "%"
}

// andWhere adds one condition to an existing " WHERE ..." clause or starts one.
func andWhere(scope, cond string) string {
	if scope == "" {
		return " WHERE " + cond
	}
	return scope + " AND " + cond
}
