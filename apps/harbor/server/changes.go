package main

import (
	"encoding/json"
	"fmt"
	"sort"
)

func countWhere(db DB, org, kind string, predicate func() (string, []any)) (int, error) {
	where, args := predicate()
	var n int
	e := db.QueryRow(`SELECT count(*) FROM records WHERE org=? AND kind=? AND `+where, append([]any{org, kind}, args...)...).Scan(&n)
	return n, e
}

// changesOf lists the fields of a record that differ, in field order, for the audit detail.
func changesOf(before, after Object) []Object {
	keys := map[string]bool{}
	for k := range before {
		keys[k] = true
	}
	for k := range after {
		keys[k] = true
	}
	names := make([]string, 0, len(keys))
	for k := range keys {
		names = append(names, k)
	}
	sort.Strings(names)
	out := []Object{}
	for _, k := range names {
		b, a := before[k], after[k]
		if encoded(b) == encoded(a) {
			continue
		}
		if len(encoded(b)) > longValue || len(encoded(a)) > longValue {
			if parts := changedParts(k, b, a); parts != nil {
				out = append(out, parts...)
				continue
			}
		}
		out = append(out, Object{"field": k, "from": shorten(b), "to": shorten(a)})
	}
	return out
}

// longValue is the longest value (as JSON) the audit detail keeps as it is.
const longValue = 400

// changedParts names what changed inside a long list of things with ids, as the lines of an order
// or the sites of a customer: "sites.site-12.contact". It gives nil when the value is not such a
// list or more than twenty things changed; the change is then only counted.
func changedParts(name string, before, after any) []Object {
	index := func(v any) (map[string]Object, []string, bool) {
		var items []Object
		if json.Unmarshal([]byte(encoded(v)), &items) != nil {
			return nil, nil, false
		}
		byID, order := map[string]Object{}, []string{}
		for _, item := range items {
			id := str(item, "id")
			if _, twice := byID[id]; id == "" || twice {
				return nil, nil, false
			}
			byID[id] = item
			order = append(order, id)
		}
		return byID, order, true
	}
	old, oldOrder, ok := index(before)
	now, order, ok2 := index(after)
	if !ok || !ok2 {
		return nil
	}
	for _, id := range oldOrder {
		if now[id] == nil {
			order = append(order, id)
		}
	}
	out := []Object{}
	for _, id := range order {
		if old[id] == nil || now[id] == nil {
			change := Object{"field": name + "." + id, "from": nil, "to": nil}
			if old[id] != nil {
				change["from"] = shorten(old[id])
			} else {
				change["to"] = shorten(now[id])
			}
			out = append(out, change)
			continue
		}
		for _, c := range changesOf(old[id], now[id]) {
			c["field"] = name + "." + id + "." + str(c, "field")
			out = append(out, c)
		}
	}
	if len(out) == 0 || len(out) > 20 {
		return nil
	}
	return out
}

// shorten keeps the audit detail small: a long value is replaced by a note.
func shorten(v any) any {
	if v == nil {
		return nil
	}
	if s := encoded(v); len(s) > longValue {
		return fmt.Sprintf("(%d characters)", len(s))
	}
	return v
}
