package main

import (
	"flag"
	"strings"
	"testing"
)

// TestEveryRouteIsHitByATest is the last test of the package (Go runs the files by name). A route
// stands in the table twice, plain and under the scoped prefix, with one handler: either counts.
// A call counts when its handler answered without an error (klartest.Hits).
func TestEveryRouteIsHitByATest(t *testing.T) {
	if f := flag.Lookup("test.run"); f != nil && f.Value.String() != "" {
		t.Skip("needs the whole run: -run is set")
	}
	s, _ := testStore(t)
	newServer(s, "", true)
	const scoped = "/api/v1/scope/{org}/{actor}/"
	plain := func(route string) string { return strings.Replace(route, scoped, "/api/v1/", 1) }
	routes := s.app.Routes()
	calls := map[string]int{}
	for _, route := range routes {
		calls[plain(route.Method+" "+route.Pattern)]++
	}
	for _, missed := range hits.Missed(routes) {
		calls[plain(missed)]--
	}
	// Harbor signs in at /api/v1/session; klar-go's own route finds nobody (TestOpenRoutes).
	delete(calls, "POST /api/session")
	for route, called := range calls {
		if called == 0 {
			t.Errorf("no test calls %s", route)
		}
	}
}
