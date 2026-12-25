package main

import (
	"encoding/json"
	"strings"
)

// Cost and margin are for the roles with margin.read. What a document says of either leaves the server
// only for them: in its data, its lines, the typed view of its page and the history below it.

var costKeys = []string{"cost", "margin", "marginBp", "supplierCost", "quotedCost", "currentCost", "underFloor", "underFloorLines"}

// withoutCosts is a copy of `v` as JSON values where no object says what something costs to buy. A row of a
// history ({"field":"line-1.cost","from":…}) counts as such an object and is left out of its list.
func withoutCosts(v any) any {
	raw, e := json.Marshal(v)
	if e != nil {
		return nil
	}
	var plain any
	if json.Unmarshal(raw, &plain) != nil {
		return nil
	}
	return stripCosts(plain)
}

func stripCosts(v any) any {
	switch v := v.(type) {
	case map[string]any:
		for k, inner := range v {
			if contains(costKeys, k) {
				delete(v, k)
			} else {
				v[k] = stripCosts(inner)
			}
		}
	case []any:
		kept := make([]any, 0, len(v))
		for _, inner := range v {
			if row, ok := inner.(map[string]any); ok && costChange(row) {
				continue
			}
			kept = append(kept, stripCosts(inner))
		}
		return kept
	}
	return v
}

func costChange(row map[string]any) bool {
	field, _ := row["field"].(string)
	return contains(costKeys, field[strings.LastIndex(field, ".")+1:])
}

// costFree is the view of a page, or the history below it, as the actor may read it. A purchase keeps the
// prices it was placed at: they are what the document is about.
func costFree(a Actor, kind string, v any) any {
	if can(a, "margin.read") || kind == "purchases" {
		return v
	}
	return withoutCosts(v)
}
