package main

import (
	"database/sql"
	"strconv"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// The list itself is klar.List; what is here are the filters Fleet's lists share.

// pageOut is klar's page with the two fields the client's paged decoder requires:
// WindowDays and WindowFrom say how a date-windowed list was cut (plan 6.2); 0 is not cut.
type pageOut struct {
	*klar.Page
	WindowDays int    `json:"windowDays"`
	WindowFrom string `json:"windowFrom,omitempty"`
	FailedArea string `json:"failedArea,omitempty"` // the name of the area of a failedOn filter
}

func (c *Ctx) paged(l *klar.List, scan func(*sql.Rows) (any, error)) (*pageOut, error) {
	p, err := c.Page(l, scan)
	if err != nil {
		return nil, err
	}
	return &pageOut{Page: p}, nil
}

// enumFilter reads a comma-separated filter whose values must be in allowed. An unknown
// value is a 422 that names the parameter.
func (c *Ctx) enumFilter(l *klar.List, param, column string, allowed []string) error {
	values := splitList(c.r.URL.Query().Get(param))
	for _, v := range values {
		if !contains(allowed, v) {
			return fieldProblem(param, "Unknown value "+v+".", "Ukjent verdi "+v+".")
		}
	}
	klar.In(l, column, values)
	return nil
}

// idFilter reads a filter that is one record id.
func (c *Ctx) idFilter(l *klar.List, param, column string) error {
	raw := c.r.URL.Query().Get(param)
	if raw == "" {
		return nil
	}
	n, err := strconv.ParseInt(raw, 10, 64)
	if err != nil || n < 1 {
		return fieldProblem(param, "Must be a record id.", "Må være en post-id.")
	}
	l.Where(column+"=?", n)
	return nil
}

// dateRange reads from and to (YYYY-MM-DD, inclusive) against a date or timestamp column
// stored as text that starts with the date.
func (c *Ctx) dateRange(l *klar.List, column string) error {
	v := c.r.URL.Query()
	if d := v.Get("from"); d != "" {
		if !isDate(d) {
			return fieldProblem("from", "Use a date like 2026-12-01.", "Bruk en dato som 2026-12-01.")
		}
		l.Where(column+">=?", d)
	}
	if d := v.Get("to"); d != "" {
		if !isDate(d) {
			return fieldProblem("to", "Use a date like 2026-12-01.", "Bruk en dato som 2026-12-01.")
		}
		l.Where(column+"<?", nextDay(d))
	}
	return nil
}
