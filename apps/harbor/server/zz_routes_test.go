package main

import (
	"flag"
	"strings"
	"sync"
	"testing"
)

// hits counts the patterns the tests of this run requested over HTTP.
var hits = struct {
	sync.Mutex
	seen map[string]int
}{seen: map[string]int{}}

func init() {
	routeSeen = func(pattern string) {
		hits.Lock()
		defer hits.Unlock()
		hits.seen[pattern]++
	}
}

// TestEveryRouteIsHitByATest is the last test of the package (Go runs the files by name). A route
// stands in the table twice, plain and under the scoped prefix, with one handler: either counts.
func TestEveryRouteIsHitByATest(t *testing.T) {
	if f := flag.Lookup("test.run"); f != nil && f.Value.String() != "" {
		t.Skip("needs the whole run: -run is set")
	}
	s, _ := testStore(t)
	newServer(s, "", true)
	const scoped = "/api/v1/scope/{org}/{actor}/"
	plain := func(pattern string) string { return strings.Replace(pattern, scoped, "/api/v1/", 1) }
	hits.Lock()
	defer hits.Unlock()
	reached := map[string]bool{}
	for pattern := range hits.seen {
		reached[plain(pattern)] = true
	}
	for _, route := range s.app.Routes() {
		if pattern := route.Method + " " + route.Pattern; !reached[plain(pattern)] {
			t.Errorf("no test requested %s", pattern)
			reached[plain(pattern)] = true // the twin is not named again
		}
	}
}
