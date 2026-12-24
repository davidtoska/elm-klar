package main

import (
	"flag"
	"net/http"
	"testing"
)

// hit is every route pattern a test of this run has called, by method and path. The harness
// writes to it; the file name puts the check below after every other test.
var hit = map[string]bool{}

func recordRoute(r *http.Request) {
	if r.Pattern != "" {
		hit[r.Pattern] = true
	}
}

// TestEveryRouteIsHitByATest walks the route table against what the tests called.
func TestEveryRouteIsHitByATest(t *testing.T) {
	if flag.Lookup("test.run").Value.String() != "" {
		t.Skip("needs the whole suite: a -run filter leaves routes out")
	}
	h := newHarness(t, 20)
	n := 0
	for _, r := range h.server.app.Routes() {
		n++
		if !hit[r.Method+" "+r.Pattern] {
			t.Errorf("no test calls %s %s", r.Method, r.Pattern)
		}
	}
	t.Logf("%d routes", n)
}
