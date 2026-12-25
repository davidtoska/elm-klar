package main

import (
	"fmt"
	"net/url"
	"testing"
)

type savedView struct {
	Key     string `json:"key"`
	Name    string `json:"name"`
	Params  string `json:"params"`
	Pinned  bool   `json:"pinned"`
	Version int    `json:"version"`
}

func viewBody(name, params string, pinned bool, version int) map[string]any {
	return map[string]any{"name": name, "json": "", "params": params, "shared": false, "pinned": pinned, "version": version}
}

func makeView(t *testing.T, c *client, name, params string, pinned bool) savedView {
	t.Helper()
	status, raw := c.write("POST", "/api/views", viewBody(name, params, pinned, 0))
	if status != 201 {
		t.Fatalf("create %s: %d %s", name, status, raw)
	}
	var v savedView
	decodeInto(t, raw, &v)
	return v
}

// A saved view in the inbox holds exactly the tickets of the list with the same filter, its
// count in /counts is the same number, and the paging and order are the inbox's own.
func TestInboxViewEqualsListTotal(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.lead()
	for i, params := range []string{
		"priority=urgent,high&status=new,open,pending&sort=created&dir=desc&page=9&pageSize=3",
		"assignee=none&status=new,open",
		"sla=breached",
		"assignee=me",
		"q=invoice",
	} {
		v := makeView(t, c, fmt.Sprintf("Pinned %d", i), params, true)
		q, _ := url.ParseQuery(params)
		for _, k := range []string{"page", "pageSize", "sort", "dir"} {
			q.Del(k)
		}
		var list Page[Ticket]
		if c.get("/api/tickets?"+q.Encode(), &list) != 200 {
			t.Fatalf("list %s", params)
		}
		var box Page[inboxRow]
		if status := c.get("/api/inbox?pageSize=100&view="+v.Key, &box); status != 200 {
			t.Fatalf("inbox %s: %d", params, status)
		}
		if list.Total == 0 || box.Total != list.Total || len(box.Items) != min(100, list.Total) {
			t.Fatalf("%s: list %d, inbox %d with %d rows", params, list.Total, box.Total, len(box.Items))
		}
		var n map[string]int
		if c.get("/api/counts", &n); n["inbox."+v.Key] != list.Total {
			t.Fatalf("%s: count %d, list %d", params, n["inbox."+v.Key], list.Total)
		}
		var second Page[inboxRow]
		if c.get("/api/inbox?pageSize=1&page=2&view="+v.Key, &second); list.Total > 1 && (len(second.Items) != 1 || second.Items[0].ID != box.Items[1].ID) {
			t.Fatalf("%s: page 2 is %+v", params, second.Items)
		}
	}
}

// Who sees what: an own view stays with its owner, a shared one opens for everyone who
// reads tickets, and hidden queues stay hidden in both.
func TestInboxViewAccess(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	lead, agent := e.lead(), e.agent()
	own := makeView(t, lead, "Only mine", "status=open", true)
	if status := agent.get("/api/inbox?view="+own.Key, nil); status != 422 {
		t.Fatalf("another person's view: %d", status)
	}
	if status := lead.get("/api/inbox?view=v999999", nil); status != 422 {
		t.Fatalf("unknown view: %d", status)
	}
	var n map[string]int
	if agent.get("/api/counts", &n); len(n) == 0 {
		t.Fatal("no counts")
	}
	if _, there := n["inbox."+own.Key]; there {
		t.Fatal("the count of another person's pin is answered")
	}
	// seed-1 is shared by Leon.
	for _, c := range []*client{agent, e.observer()} {
		var box Page[inboxRow]
		var list Page[Ticket]
		if status := c.get("/api/inbox?view=seed-1", &box); status != 200 {
			t.Fatalf("shared view: %d", status)
		}
		if c.get("/api/tickets?sla=breached", &list); box.Total != list.Total {
			t.Fatalf("shared view: inbox %d, list %d", box.Total, list.Total)
		}
	}
}

// Pinning: five at most, only a filter the list reads, only by the owner, and a filter that
// stopped reading does not take the other counts with it.
func TestPinRules(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.lead()
	var first savedView
	for i := 0; i < 5; i++ {
		v := makeView(t, c, fmt.Sprintf("Pin %d", i), "status=open", true)
		if i == 0 {
			first = v
		}
	}
	if status, raw := c.write("POST", "/api/views", viewBody("Sixth", "status=open", true, 0)); status != 422 || fieldsOf(t, raw)["pinned"] == "" {
		t.Fatalf("a sixth pin: %d %s", status, raw)
	}
	if status, raw := c.write("PUT", "/api/views/"+first.Key, viewBody(first.Name, first.Params, false, first.Version)); status != 200 {
		t.Fatalf("unpin: %d %s", status, raw)
	}
	if status, raw := c.write("POST", "/api/views", viewBody("Nonsense", "queue=abc", true, 0)); status != 422 || fieldsOf(t, raw)["params"] == "" {
		t.Fatalf("a filter that does not read: %d %s", status, raw)
	}
	if status, _ := e.agent().write("PUT", "/api/views/"+first.Key, viewBody(first.Name, first.Params, true, first.Version+1)); status != 403 {
		t.Fatalf("pin another person's view: %d", status)
	}
	if status, _ := e.observer().write("POST", "/api/views", viewBody("Observer", "status=open", true, 0)); status != 403 {
		t.Fatalf("observer pins: %d", status)
	}
	broken := makeView(t, c, "Broken later", "status=open", true)
	if _, err := e.store.db.Exec(`UPDATE saved_views SET params='queue=abc' WHERE key=?`, broken.Key); err != nil {
		t.Fatal(err)
	}
	var n map[string]int
	if status := c.get("/api/counts", &n); status != 200 || len(n) == 0 {
		t.Fatalf("counts with a broken pin: %d", status)
	}
	if _, there := n["inbox."+broken.Key]; there {
		t.Fatal("the broken pin has a count")
	}
}
