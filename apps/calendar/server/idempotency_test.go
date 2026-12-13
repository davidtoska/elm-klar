package main

import (
	"bytes"
	"encoding/json"
	"net/http"
	"path/filepath"
	"testing"
)

func (h *testHost) keyed(path, cookie, key string, body any, status int) (object, *http.Response) {
	h.t.Helper()
	raw, _ := json.Marshal(body)
	req, err := http.NewRequest("POST", h.server.URL+h.prefix+path, bytes.NewReader(raw))
	if err != nil {
		h.t.Fatal(err)
	}
	req.Header.Set("Cookie", cookie)
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Idempotency-Key", key)
	response, err := http.DefaultClient.Do(req)
	if err != nil {
		h.t.Fatal(err)
	}
	defer response.Body.Close()
	if response.StatusCode != status {
		h.t.Fatalf("POST %s: got %d, want %d", path, response.StatusCode, status)
	}
	result := object{}
	_ = json.NewDecoder(response.Body).Decode(&result)
	return result, response
}

func TestIdempotentCreateReturnsFirstResult(t *testing.T) {
	h := host(t, filepath.Join(t.TempDir(), "idem.sqlite"), "", true, "")
	ada, bob := h.login("ada@example.com"), h.login("bob@example.com")
	count := func() int {
		list, _ := h.call("GET", primaryEvents()+"?maxResults=2500", ada, nil, 200)
		return len(objects(list["items"]))
	}
	before := count()
	first, _ := h.keyed(primaryEvents(), ada, "req-1", eventBody("Retried event"), 200)
	second, again := h.keyed(primaryEvents(), ada, "req-1", eventBody("Retried event"), 200)
	check(t, str(first["id"]) != "" && str(first["id"]) == str(second["id"]), "a repeat returns the first result")
	check(t, again.Header.Get("Idempotent-Replay") == "true", "a repeat is marked as a replay")
	check(t, count() == before+1, "a repeat does not write again")
	h.keyed(primaryEvents(), ada, "req-2", eventBody("Retried event"), 200)
	check(t, count() == before+2, "a new key writes")
	h.keyed(primaryEvents(), bob, "req-1", eventBody("Other user"), 422)
}

func TestWorkplaceIdempotentCreateReturnsFirstResult(t *testing.T) {
	h := host(t, filepath.Join(t.TempDir(), "work-idem.sqlite"), "", true, "")
	bob := h.login("bob@example.com")
	total := func() int {
		var n int
		if err := h.app.store.db.QueryRow("SELECT COUNT(*) FROM work_tasks").Scan(&n); err != nil {
			t.Fatal(err)
		}
		return n
	}
	before := total()
	first, _ := h.keyed("/api/workplace/tasks", bob, "work-1", workBody(), 200)
	second, again := h.keyed("/api/workplace/tasks", bob, "work-1", workBody(), 200)
	check(t, str(first["id"]) != "" && str(first["id"]) == str(second["id"]), "a repeat returns the first task")
	check(t, again.Header.Get("Idempotent-Replay") == "true", "a repeat is marked as a replay")
	check(t, total() == before+1, "a repeat does not create a second task")
	h.keyed("/api/workplace/tasks", bob, "work-2", workBody(), 200)
	check(t, total() == before+2, "a new key creates")
}
