// Package probe is how klartest watches a request pass through the package klar: it puts a
// Probe in the request's context, and klar calls it. Nothing else sets one.
package probe

import (
	"context"
	"database/sql"
	"net/http"
)

// Query is the Query method of the database or transaction a list runs on.
type Query func(query string, args ...any) (*sql.Rows, error)

// Probe has a function for each thing klar tells; a nil one is not called.
type Probe struct {
	// Route gets the pattern of a route whose handler answered without an error.
	Route func(pattern string)
	// List gets each query of a List just before it runs. Its error ends the list.
	List func(run Query, query string, args []any) error
}

type key struct{}

// With is the request with the probe, beside those it has: all of them are called.
func With(r *http.Request, p *Probe) *http.Request {
	if old := Of(r); old != nil {
		mine := *p
		p = &Probe{
			Route: func(pattern string) {
				for _, f := range []func(string){old.Route, mine.Route} {
					if f != nil {
						f(pattern)
					}
				}
			},
			List: func(run Query, query string, args []any) error {
				for _, f := range []func(Query, string, []any) error{old.List, mine.List} {
					if f != nil {
						if err := f(run, query, args); err != nil {
							return err
						}
					}
				}
				return nil
			},
		}
	}
	return r.WithContext(context.WithValue(r.Context(), key{}, p))
}

// Of is the probe of the request, nil for none.
func Of(r *http.Request) *Probe {
	p, _ := r.Context().Value(key{}).(*Probe)
	return p
}
