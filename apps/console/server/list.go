package main

import (
	"database/sql"
	"strconv"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// listSpec is a klar.List with the filters of this application's lists. A filter with a
// value that is not allowed is kept as err, and page answers it as the 422 it is.
type listSpec struct {
	klar.List
	c   *Ctx
	err error
}

type Page = klar.Page

func newList(c *Ctx, columns, from, key string, sorts map[string]string, sort, dir string) *listSpec {
	return &listSpec{c: c, List: klar.List{Columns: columns, From: from, Key: key, Sorts: sorts, Sort: sort, Desc: dir == "desc"}}
}

func (l *listSpec) bad(name string) {
	if l.err == nil {
		l.err = l.c.Invalid(name, "This value is not allowed here.", "Denne verdien er ikke tillatt her.")
	}
}

// values reads a comma-separated filter parameter; with allowed given, any other value is bad.
func (l *listSpec) values(name string, allowed ...string) []string {
	vals, err := l.c.Values(name, allowed...)
	if err != nil && l.err == nil {
		l.err = err
	}
	return vals
}

func (l *listSpec) enum(name, column string, allowed []string) {
	klar.In(&l.List, column, l.values(name, allowed...))
}

// intFilter adds `column op ?` for a whole number parameter (op is `>=` or `<=` or `=`).
func (l *listSpec) intFilter(name, column, op string) {
	raw := l.c.Param(name)
	if raw == "" {
		return
	}
	n, err := strconv.ParseInt(raw, 10, 64)
	if err != nil || n < 0 {
		l.bad(name)
		return
	}
	l.Where(column+" "+op+" ?", n)
}

// dateFilter adds the `from` and `to` parameters (whole days, UTC) on a column of stored moments.
func (l *listSpec) dateFilter(column string) {
	for _, p := range []struct{ name, op, end string }{{"from", ">=", "T00:00:00Z"}, {"to", "<=", "T23:59:59Z"}} {
		day, err := l.c.Date(p.name)
		if err != nil && l.err == nil {
			l.err = err
		}
		if day != "" {
			l.Where(column+" "+p.op+" ?", day+p.end)
		}
	}
}

// page runs the list for the request.
func (c *Ctx) page(l *listSpec, scan func(*sql.Rows) (any, error)) (*Page, error) {
	if l.err != nil {
		return nil, l.err
	}
	return c.Page(&l.List, scan)
}

func (l *listSpec) in(column string, vals []string) { klar.In(&l.List, column, vals) }
