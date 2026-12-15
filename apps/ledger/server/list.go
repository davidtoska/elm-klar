package main

import (
	"database/sql"
	"net/url"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// The list itself is klar's (klar.List, Ctx.Page, Ctx.All). What stays here is the way this
// app collects the filter parameters a handler refuses, so one 422 names all of them.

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

// refused is the 422 for the filter parameters badParam collected, and for a query string
// that does not parse; nil when all were fine.
func (c *Ctx) refused() error {
	if _, err := url.ParseQuery(c.r.URL.RawQuery); err != nil {
		c.badParam("query", "The query string is malformed.", "Søkestrengen er ugyldig.")
	}
	return c.bad.err()
}

// paged answers one page of the list (COMMON 1.12).
func (c *Ctx) paged(l *klar.List, scan func(*sql.Rows) (any, error)) (*klar.Page, error) {
	if err := c.refused(); err != nil {
		return nil, err
	}
	return c.Page(l, scan)
}

// validDate reports whether s is a calendar date YYYY-MM-DD.
func validDate(s string) bool {
	_, err := time.Parse("2006-01-02", s)
	return err == nil
}

// dateBounds is the condition of from and to on a column; a malformed date is a 422
// naming the parameter. An empty condition means no bound.
func (c *Ctx) dateBounds(column string) (string, []any) {
	cond, args := "", []any{}
	for _, b := range []struct{ name, op string }{{"from", " >= ?"}, {"to", " <= ?"}} {
		v := c.str(b.name)
		if v == "" {
			continue
		}
		if !validDate(v) {
			c.badParam(b.name, "Enter a date as YYYY-MM-DD.", "Skriv datoen som ÅÅÅÅ-MM-DD.")
			continue
		}
		if cond != "" {
			cond += " AND "
		}
		cond += column + b.op
		args = append(args, v)
	}
	return cond, args
}

// dateFilter applies from and to to a list.
func (c *Ctx) dateFilter(l *klar.List, column string) {
	if cond, args := c.dateBounds(column); cond != "" {
		l.Where(cond, args...)
	}
}
