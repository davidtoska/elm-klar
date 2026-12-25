package main

import (
	"database/sql"
	"errors"
	"net/url"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Saved views as inbox views (S40): the stored parameters of a view go through the filter
// of the ticket list, so the inbox and the list always agree on what a view holds.

// filterBy adds the conditions of a stored list query to l. It reads them on a copy of the
// request: the paging of the request itself is kept, and a parameter that does not read
// refuses only this view.
func (c *Ctx) filterBy(params string, l *klar.List) error {
	q, err := url.ParseQuery(params)
	if err != nil {
		return c.Invalid("filter", "The filter cannot be read.", "Filteret kan ikke leses.")
	}
	for _, k := range []string{"page", "pageSize", "sort", "dir"} {
		q.Del(k)
	}
	for k := range q {
		if !contains(ticketFilters, k) {
			return c.Invalid(k, "There is no such filter.", "Det finnes ikke noe slikt filter.")
		}
	}
	stored := *c
	stored.Ctx = c.WithQuery(q)
	if err = stored.ticketFilter(l); err != nil {
		return err
	}
	_, _, err = stored.Filter(l)
	return err
}

// savedViewWhere adds the conditions of a saved view the caller may see: a system view, an
// own one or a shared one. Another person's own view is answered as one that does not exist.
func (c *Ctx) savedViewWhere(l *klar.List, key string) error {
	v, err := scanView(c.DB.QueryRow(viewColumns+`WHERE key=? AND (system=1 OR owner_id=? OR shared=1)`, key, c.User.ID), c.User.ID)
	if errors.Is(err, sql.ErrNoRows) {
		return c.Invalid("view", "Unknown inbox view.", "Ukjent innboksvisning.")
	}
	if err != nil {
		return err
	}
	return c.filterBy(v.Params, l)
}

// pinnedCounts adds the count of each view the caller has pinned, as inbox.<key>. A view
// whose filter no longer reads is left out, so it cannot take the other counts with it.
func pinnedCounts(c *Ctx, out map[string]int) error {
	rows, err := c.DB.Query(viewColumns+`WHERE owner_id=? AND pinned=1 ORDER BY position, name COLLATE NOCASE, id`, c.User.ID)
	if err != nil {
		return err
	}
	var pins []View
	for rows.Next() {
		v, err := scanView(rows, c.User.ID)
		if err != nil {
			rows.Close()
			return err
		}
		pins = append(pins, v)
	}
	rows.Close()
	if err = rows.Err(); err != nil {
		return err
	}
	for _, v := range pins {
		l := &klar.List{Columns: "t.id", From: "tickets t", Sorts: ticketSorts, Sort: "id", Key: "t.id"}
		l.Where(c.visibleTickets())
		if c.filterBy(v.Params, l) != nil {
			continue
		}
		cond, args, err := c.Filter(l)
		if err != nil {
			return err
		}
		var n int
		if err = c.DB.QueryRow(`SELECT COUNT(*)`+ticketFrom+cond, args...).Scan(&n); err != nil {
			return err
		}
		out["inbox."+v.Key] = n
	}
	return nil
}
