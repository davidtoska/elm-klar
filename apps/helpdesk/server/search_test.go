package main

import (
	"fmt"
	"net/url"
	"strings"
	"testing"
	"time"
)

type searchAnswer struct {
	Items []searchHit `json:"items"`
	Total int         `json:"total"`
	Page  int         `json:"page"`
}

func (c *client) search(query string) searchAnswer {
	c.e.t.Helper()
	var out searchAnswer
	if status := c.get("/api/search?"+query, &out); status != 200 {
		c.e.t.Fatalf("search %s answered %d", query, status)
	}
	return out
}

func kinds(a searchAnswer) map[string]int {
	out := map[string]int{}
	for _, h := range a.Items {
		out[h.Kind]++
	}
	return out
}

func TestSearchKinds(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.lead()
	var tk struct {
		ID      int64
		Subject string
	}
	if err := e.store.db.QueryRow(`SELECT id,subject FROM tickets WHERE id=(SELECT MIN(id) FROM tickets)`).Scan(&tk.ID, &tk.Subject); err != nil {
		t.Fatal(err)
	}
	var cust, org string
	if err := e.store.db.QueryRow(`SELECT cu.name, o.name FROM customers cu JOIN organisations o ON o.id=cu.org_id ORDER BY cu.id LIMIT 1`).Scan(&cust, &org); err != nil {
		t.Fatal(err)
	}
	// A word that only one message holds.
	if status, body := c.write("POST", fmt.Sprintf("/api/tickets/%d/messages", tk.ID), map[string]any{"body": "Please check zyxquartz on the gateway.", "internal": false}); status != 201 {
		t.Fatalf("reply: %d %s", status, body)
	}

	if got := c.search("q=" + url.QueryEscape("#"+fmt.Sprint(tk.ID))); kinds(got)["ticket"] != 1 || got.Items[0].ID != tk.ID {
		t.Fatalf("#id found %+v", got.Items)
	}
	word := tk.Subject[:6]
	if got := c.search("q=" + url.QueryEscape(word) + "&kind=ticket"); got.Total < 1 {
		t.Fatalf("a subject start %q found no ticket", word)
	}
	if got := c.search("q=" + url.QueryEscape(cust)); kinds(got)["customer"] < 1 {
		t.Fatalf("customer %q not found: %+v", cust, got.Items)
	}
	if got := c.search("q=" + url.QueryEscape(org) + "&kind=organisation"); got.Total < 1 || got.Items[0].Kind != "organisation" {
		t.Fatalf("organisation %q not found: %+v", org, got.Items)
	}
	got := c.search("q=zyxquartz")
	if kinds(got)["message"] != 1 || got.Items[0].TicketID != tk.ID {
		t.Fatalf("the message was not found: %+v", got.Items)
	}
	// The palette gives at most ten of a kind; the page pages one kind with a total.
	for k, n := range kinds(c.search("q=an")) {
		if n > paletteLimit {
			t.Fatalf("%d %s hits in the palette", n, k)
		}
	}
	first := c.search("q=an&kind=message")
	second := c.search("q=an&kind=message&page=2")
	if first.Total <= searchPage || len(first.Items) != searchPage || second.Page != 2 || len(second.Items) == 0 || second.Items[0].ID == first.Items[0].ID {
		t.Fatalf("paging: total %d, %d + %d items", first.Total, len(first.Items), len(second.Items))
	}
	if c.get("/api/search?q=abc&kind=bogus", nil) != 422 || c.get("/api/search?q=abc&page=0", nil) != 422 {
		t.Fatal("a bad kind or page must be 422")
	}
	if got := c.search("q=a"); len(got.Items) != 0 {
		t.Fatal("one letter must find nothing")
	}
}

func TestSearchFtsFollowsNewMessages(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.lead()
	if got := c.search("q=blorptangle&kind=message"); got.Total != 0 {
		t.Fatal("the word exists before it is written")
	}
	id := int64(count(t, e, `SELECT MIN(id) FROM tickets`))
	if status, body := c.write("POST", fmt.Sprintf("/api/tickets/%d/messages", id), map[string]any{"body": "The blorptangle is back", "internal": true}); status != 201 {
		t.Fatalf("%d %s", status, body)
	}
	if got := c.search("q=blorptangle&kind=message"); got.Total != 1 {
		t.Fatalf("a new message is not searchable: %d", got.Total)
	}
	if _, err := e.store.db.Exec(`UPDATE messages SET body='now it is gnurflepax' WHERE body LIKE '%blorptangle%'`); err != nil {
		t.Fatal(err)
	}
	if c.search("q=blorptangle&kind=message").Total != 0 || c.search("q=gnurflepax&kind=message").Total != 1 {
		t.Fatal("an edited message keeps its old words or lacks the new")
	}
	if _, err := e.store.db.Exec(`DELETE FROM messages WHERE body LIKE '%gnurflepax%'`); err != nil {
		t.Fatal(err)
	}
	if c.search("q=gnurflepax&kind=message").Total != 0 {
		t.Fatal("a deleted message is still searchable")
	}
}

// The FTS part of TestListInjection: operators, quotes and column filters in the text are
// only words, and nothing is dropped.
func TestSearchInjection(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.lead()
	for _, q := range []string{`"`, `""`, `a" OR "b`, `refund*`, `body:refund`, `NEAR(a b)`, `-x`, `a AND`, `'; DROP TABLE messages; --`, `%`, `_`, `\`} {
		for _, kind := range []string{"", "message", "ticket"} {
			if status := c.get("/api/search?kind="+kind+"&q="+url.QueryEscape(q), nil); status != 200 {
				t.Fatalf("q=%q kind=%q answered %d", q, kind, status)
			}
		}
	}
	if n := count(t, e, `SELECT COUNT(*) FROM messages`); n == 0 {
		t.Fatal("the messages table is gone")
	}
	if got := c.search("q=" + url.QueryEscape("%%") + "&kind=ticket"); got.Total != 0 {
		t.Fatalf("a bare percent matched %d tickets", got.Total)
	}
}

func TestSearchBudget(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.lead()
	start := time.Now()
	for i := 0; i < 5; i++ {
		c.search("q=refund")
	}
	if per := time.Since(start) / 5; per > 250*time.Millisecond {
		t.Fatalf("search took %v", per)
	}
}

func TestProfile(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.agent()
	if status, _ := c.write("PUT", "/api/me", map[string]any{"singleKeyShortcuts": false, "signature": "Best, A", "availability": "away"}); status != 200 {
		t.Fatalf("PUT /api/me answered %d", status)
	}
	var s struct {
		Profile profile `json:"profile"`
	}
	c.get("/api/session", &s)
	if s.Profile.SingleKeyShortcuts || s.Profile.Signature != "Best, A" || s.Profile.Availability != "away" || s.Profile.Name == "" {
		t.Fatalf("profile %+v", s.Profile)
	}
	for _, bad := range []map[string]any{{"name": ""}, {"availability": "gone"}, {"signature": strings.Repeat("x", 501)}} {
		if status, _ := c.write("PUT", "/api/me", bad); status != 422 {
			t.Fatalf("%v answered %d, want 422", bad, status)
		}
	}
}
