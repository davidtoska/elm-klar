package main

import "testing"

// The page gives each press that sets a state a key of its own, so a press repeated after a lost answer
// runs the handler again. It finds things as it wants them: it is answered as the first, and writes
// nothing in the log.
func TestAPressRepeatedAfterALostAnswerIsNotLoggedTwice(t *testing.T) {
	s, _ := testStore(t)
	server := serve(newServer(s, "", true))
	defer server.Close()
	request := record(t, s, "harbor-request-beacon")
	if e := notifyOwner(s.db, "sim-test-000001", request, text("Something happened", "Noe skjedde")); e != nil {
		t.Fatal(e)
	}
	var note string
	if e := s.db.QueryRow(`SELECT id FROM records WHERE kind='notifications' AND status='unread' AND json_extract(data,'$.owner')='morgan' LIMIT 1`).Scan(&note); e != nil {
		t.Fatal(e)
	}
	client := clientFor(t, server.URL, "morgan", "harbor")
	view := Object{"name": "Mine", "query": Object{}, "params": Object{}}
	for _, c := range []struct {
		method, path string
		body         func() Object
	}{
		{"POST", "my-notifications/read", func() Object { return Object{"id": newID("read"), "ids": []string{note}} }},
		{"PUT", "preferences", func() Object { return Object{"locale": "nb"} }},
		{"PUT", "views/orders", func() Object { return Object{"views": []Object{view}, "default": "Mine"} }},
		{"POST", "drafts", func() Object {
			return Object{"record": request.ID, "action": "comment", "revision": 1, "fields": Object{"note": "Half written"}}
		}},
	} {
		logged := scalar(t, s, `SELECT count(*) FROM klar_audit`)
		press := func() {
			t.Helper()
			response := httpCall(t, client, c.method, server.URL+"/api/v1/scope/harbor/morgan/"+c.path, c.body())
			if text := bodyText(t, response); response.StatusCode != 200 {
				t.Fatalf("%s: %d %s", c.path, response.StatusCode, text)
			}
		}
		press()
		once := scalar(t, s, `SELECT count(*) FROM klar_audit`)
		if once == logged {
			t.Errorf("%s: the first press is not in the log", c.path)
		}
		press()
		if n := scalar(t, s, `SELECT count(*) FROM klar_audit`); n != once {
			t.Errorf("%s again: %d more rows in the log", c.path, n-once)
		}
	}
}
