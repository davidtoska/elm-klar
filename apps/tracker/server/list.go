package main

import (
	"strconv"
	"strings"
)

// paging reads page, pageSize or offset and limit. pageSize is 1 to 200.
type paging struct{ Page, Size, Offset int }

func (c *Ctx) paging(defaultSize int) paging {
	size := defaultSize
	if n, err := strconv.Atoi(c.q("pageSize")); err == nil && n > 0 {
		size = n
	}
	if n, err := strconv.Atoi(c.q("limit")); err == nil && n > 0 {
		size = n
	}
	if size > 200 {
		size = 200
	}
	if off, err := strconv.Atoi(c.q("offset")); err == nil && off >= 0 && c.q("offset") != "" {
		return paging{Page: off/size + 1, Size: size, Offset: off}
	}
	page := 1
	if n, err := strconv.Atoi(c.q("page")); err == nil && n > 0 {
		page = n
	}
	return paging{Page: page, Size: size, Offset: (page - 1) * size}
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
