package main

import (
	"errors"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Everything in this file is app code that klar-go does not offer yet. Each part says what
// is missing (KLAR-GO GAP) and is the only place that works around it.

// errMissing is the answer of a function that looks a record up without a request at hand
// (issueByID, loadIssue, projectDetail, sprintByID); missing turns it into klar's 404.
var errMissing = errors.New("no such record")

// missing wraps a handler so that errMissing becomes c.NotFound().
func missing(h klar.Handler[*Actor]) klar.Handler[*Actor] {
	return func(c *Ctx) (any, error) {
		out, err := h(c)
		if errors.Is(err, errMissing) {
			return nil, c.NotFound()
		}
		return out, err
	}
}

// KLAR-GO GAP: klar.Fields takes a field's text as two languages at the moment it is added.
// Code that collects finished messages in a map (bad := map[string]string{} filled with
// c.Say) turns the map into klar's 422 here.
func invalid(c *Ctx, fields map[string]string) error {
	f := c.Fields()
	for name, message := range fields {
		f.Add(name, message, message)
	}
	return f.Err()
}

// csv reads a comma-separated parameter (klar's Values without a list of allowed values
// never fails).
func csv(c *Ctx, name string) []string {
	v, _ := c.Values(name)
	return v
}

// KLAR-GO GAP: klar_audit has no method and path columns, and the audit list shows
// "POST /api/issues". The request goes into the row's detail instead.
func request(c *Ctx) map[string]string {
	return map[string]string{"method": c.R.Method, "path": c.R.URL.Path}
}

// into adds the conditions of a where to a list as one condition.
func (w *where) into(l *klar.List) {
	if len(w.parts) > 0 {
		l.Where(strings.Join(w.parts, " AND "), w.args...)
	}
}
