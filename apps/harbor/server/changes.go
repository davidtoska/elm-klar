package main

import (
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
		out = append(out, Object{"field": k, "from": shorten(b), "to": shorten(a)})
	}
	return out
}

// shorten keeps the audit detail small: a long value is replaced by a note.
func shorten(v any) any {
	if v == nil {
		return nil
	}
	if s := encoded(v); len(s) > 400 {
		return fmt.Sprintf("(%d characters)", len(s))
	}
	return v
}
