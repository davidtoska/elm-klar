package main

import (
	"fmt"
	"regexp"
	"strings"
	"testing"
)

// The customer's page of an article: open with its address while it is published, and with
// nothing of the desk in it.
func TestHelpArticle(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	var id, other int64
	if err := e.store.db.QueryRow(`SELECT MIN(id),MAX(id) FROM kb_articles WHERE status='published'`).Scan(&id, &other); err != nil {
		t.Fatal(err)
	}
	if _, err := e.store.db.Exec(`UPDATE kb_articles SET body=? WHERE id=?`, fmt.Sprintf("See [the other](/kb/%d) and [a gone one](/kb/999999).", other), id); err != nil {
		t.Fatal(err)
	}
	var a kbArticle
	ada := e.agent()
	ada.get(fmt.Sprintf("/api/kb/articles/%d", id), &a)
	if !regexp.MustCompile(`^/help/[0-9a-f]{32}$`).MatchString(a.ShareURL) {
		t.Fatalf("address %q", a.ShareURL)
	}
	stranger := e.anon()
	var page HelpArticle
	if status := stranger.get("/api"+a.ShareURL, &page); status != 200 || page.Title != a.Title {
		t.Fatalf("a stranger: %d %+v", status, page)
	}
	if strings.Contains(page.Body, "/kb/") || !strings.Contains(page.Body, "[the other](/help/") || !strings.Contains(page.Body, "and a gone one.") {
		t.Fatalf("the links of the text: %q", page.Body)
	}
	if status := stranger.get("/api/help/"+strings.Repeat("0", 32), nil); status != 404 {
		t.Fatalf("a made-up address: %d", status)
	}
	// A reply that carries the address links the article on the ticket.
	ticket := newOpenTicket(t, ada, "Which article")
	message := fmt.Sprintf("/api/tickets/%d/messages", ticket)
	if status, body := ada.write("POST", message, map[string]any{"body": "Read https://desk.example" + a.ShareURL}); status != 201 {
		t.Fatalf("reply: %d %s", status, body)
	}
	if n := count(t, e, `SELECT COUNT(*) FROM ticket_articles WHERE ticket_id=? AND article_id=?`, ticket, id); n != 1 {
		t.Fatal("the reply did not link its article")
	}
	if _, err := e.store.db.Exec(`UPDATE kb_articles SET status='archived' WHERE id=?`, id); err != nil {
		t.Fatal(err)
	}
	if status := stranger.get("/api"+a.ShareURL, nil); status != 404 {
		t.Fatalf("an archived article: %d", status)
	}
	if status, _ := ada.write("POST", message, map[string]any{"body": "Read " + a.ShareURL}); status != 422 {
		t.Fatalf("a reply with a dead address: %d", status)
	}
}

// The proposed reply is in the customer's language whatever language the agent reads, the
// sentence about the article too, and its address is a whole one the customer can open.
func TestProposedReplyIsInTheCustomersLanguage(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	id := e.chargedTwice()
	for lang, want := range map[string]string{"en": "This article may help: ", "nb": "Denne artikkelen kan hjelpe: "} {
		if _, err := e.store.db.Exec(`UPDATE customers SET language=? WHERE id=(SELECT customer_id FROM tickets WHERE id=?)`, lang, id); err != nil {
			t.Fatal(err)
		}
		for _, reader := range []string{"en", "nb"} {
			c := e.agent()
			c.n++
			res, body := c.raw("POST", fmt.Sprintf("/api/tickets/%d/suggestions", id), []byte("{}"), map[string]string{
				"Content-Type": "application/json", idempotencyKey: fmt.Sprintf("help-%s-%s", lang, reader), "Accept-Language": reader, "Origin": e.ts.URL})
			if res.StatusCode != 201 {
				t.Fatalf("propose: %d %s", res.StatusCode, body)
			}
			var got suggestionsAnswer
			decodeInto(t, body, &got)
			reply := byKind(got)["reply"].After
			if !strings.Contains(reply, want) || !strings.Contains(reply, "("+e.ts.URL+"/help/") {
				t.Errorf("customer %s, reader %s: %q", lang, reader, reply)
			}
		}
	}
}

func TestExcerptEndsBetweenWords(t *testing.T) {
	for _, c := range []struct{ in, want string }{
		{"short text", "short text"},
		{"one two three four", "one two…"},
		{"one  two,\nthree", "one two…"},
		{"unbreakableword", "unbreakabl…"},
	} {
		if got := excerpt(c.in, 10); got != c.want {
			t.Errorf("%q: %q, want %q", c.in, got, c.want)
		}
	}
}
