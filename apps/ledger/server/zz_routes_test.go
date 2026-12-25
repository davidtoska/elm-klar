package main

import (
	"flag"
	"net/http"
	"testing"

	"github.com/davidtoska/elm-klar/klar-go/klartest"
)

// hits is every route a test of this run has called and got an answer from. The harness calls
// the server through serve; the file name puts the check below after every other test.
var hits klartest.Hits

func (h *harness) serve(w http.ResponseWriter, r *http.Request) {
	hits.Wrap(h.server).ServeHTTP(w, r)
}

// TestEveryRouteIsHitByATest walks the route table against what the tests called.
func TestEveryRouteIsHitByATest(t *testing.T) {
	if flag.Lookup("test.run").Value.String() != "" {
		t.Skip("needs the whole suite: a -run filter leaves routes out")
	}
	routes := newHarness(t, 20).server.app.Routes()
	for _, route := range hits.Missed(routes) {
		t.Errorf("no test calls %s", route)
	}
	t.Logf("%d routes", len(routes))
}
