package main

import (
	"fmt"
	"testing"
)

// The writes that take a new key at every press (Api.sendAnew) set a state: pressed again after a lost
// answer they are answered as the first, and nothing more is written in the log.
func TestAPressRepeatedAfterALostAnswerIsNoSecondChange(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	at, _ := x.startPostmortem()
	expect(t, x.send("engineer", "POST", at+"/request-review", map[string]any{"reviewerIds": []int64{x.idOf("Marcus Lindqvist")}}), 200)
	w := x.send("comms", "POST", at+"/comments", map[string]any{"body": "How many customers?"})
	expect(t, w, 201)
	thread := asMap(t, w)["comments"].([]any)[0].(map[string]any)["id"]
	resolve := fmt.Sprintf("/api/postmortem-comments/%v/resolve", thread)
	star := "/api/dashboards/" + fmtID(x.scalar(`SELECT id FROM dashboards WHERE title='Queues'`)) + "/star"
	for _, c := range []struct {
		method, path string
		body         map[string]any
	}{
		{"PUT", star, map[string]any{"starred": true}},
		{"PUT", star, map[string]any{"starred": false}},
		{"POST", resolve, map[string]any{"resolved": true}},
		{"POST", resolve, map[string]any{"resolved": false}},
	} {
		expect(t, x.send("comms", c.method, c.path, c.body), 200)
		once := x.count("klar_audit")
		expect(t, x.send("comms", c.method, c.path, c.body), 200)
		if n := x.count("klar_audit"); n != once {
			t.Errorf("%s %s %v again: %d more rows in the log", c.method, c.path, c.body, n-once)
		}
	}
}
