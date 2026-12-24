package main

import (
	"net/url"
	"reflect"
	"strconv"
	"testing"
)

func (x *testServer) facets(params string) map[string]facetOut {
	x.t.Helper()
	w := x.get("engineer", "/api/logs/facets?"+params)
	expect(x.t, w, 200)
	var out struct {
		Facets []facetOut `json:"facets"`
	}
	decodeBody(x.t, w, &out)
	by := map[string]facetOut{}
	for _, f := range out.Facets {
		by[f.Field] = f
	}
	if len(by) != 4 {
		x.t.Fatalf("%d facets, want 4", len(by))
	}
	return by
}

func TestFacetsFromRollup(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	expect(t, x.get("viewer", "/api/logs/facets"), 403)
	expect(t, x.get("engineer", "/api/logs/facets?q=colour:red"), 422)
	until := testNow.UnixMilli() / 300_000 * 300_000
	span := func(since int64) string {
		return "since=" + strconv.FormatInt(since, 10) + "&until=" + strconv.FormatInt(until, 10)
	}
	since := until - 3600_000
	for _, q := range []string{"", "level:error", "service:payments"} {
		on := x.facets(span(since) + "&q=" + url.QueryEscape(q))
		if on["service"].Source != "rollup" || on["level"].Source != "rollup" || on["host"].Source != "scan" {
			t.Fatalf("%q: sources %s %s %s", q, on["service"].Source, on["level"].Source, on["host"].Source)
		}
		// One millisecond off the mark makes the server count the lines: the same numbers.
		off := x.facets("since=" + strconv.FormatInt(since-1, 10) + "&until=" + strconv.FormatInt(until, 10) + "&q=" + url.QueryEscape(q))
		if off["service"].Source != "scan" {
			t.Fatalf("%q: a range off the mark cannot use the rollup", q)
		}
		for _, field := range []string{"service", "level", "host", "status"} {
			if !reflect.DeepEqual(on[field].Values, off[field].Values) {
				t.Fatalf("%q %s: rollup %v, lines %v", q, field, on[field].Values, off[field].Values)
			}
			if len(on[field].Values) > facetTop {
				t.Fatalf("%s has %d values", field, len(on[field].Values))
			}
		}
	}
	// A value used as a filter leaves the number its facet said.
	all := x.facets(span(since))
	for _, field := range []string{"service", "level", "host", "status"} {
		v := all[field].Values[0]
		w := x.get("engineer", "/api/logs?limit=1&"+span(since)+"&rule="+url.QueryEscape(ruleJSON("all", condJSON(field, "is", v.Value))))
		expect(t, w, 200)
		if got := int64(asMap(t, w)["total"].(float64)); got != v.Count {
			t.Fatalf("%s=%s: the facet says %d, the list %d", field, v.Value, v.Count, got)
		}
	}
	// "Not this status" keeps the lines that have none.
	v := all["status"].Values[0]
	w := x.get("engineer", "/api/logs?limit=1&"+span(since)+"&rule="+url.QueryEscape(ruleJSON("all", condJSON("status", "isNot", v.Value))))
	expect(t, w, 200)
	if got, want := int64(asMap(t, w)["total"].(float64)), x.scalar(`SELECT COUNT(*) FROM logs WHERE ts>=? AND ts<?`, since, until)-v.Count; got != want {
		t.Fatalf("not %s: %d lines, want %d", v.Value, got, want)
	}
}

func TestSeededTracesCrossServices(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	if n := x.scalar(`SELECT COUNT(*) FROM (SELECT trace_id FROM logs WHERE trace_id IS NOT NULL GROUP BY trace_id HAVING COUNT(DISTINCT service_id)>=2)`); n < 20 {
		t.Fatalf("%d traces cross two services", n)
	}
	// A trace is a moment, not an hour.
	if ms := x.scalar(`SELECT MAX(w) FROM (SELECT MAX(ts)-MIN(ts) w FROM logs WHERE trace_id IS NOT NULL GROUP BY trace_id)`); ms > 60_000 {
		t.Fatalf("a trace lasts %d ms", ms)
	}
}
