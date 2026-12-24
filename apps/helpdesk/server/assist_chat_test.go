package main

import (
	"fmt"
	"strings"
	"testing"
)

type chatRow struct {
	ID      int64          `json:"id"`
	Role    string         `json:"role"`
	Body    string         `json:"body"`
	Intent  string         `json:"intent"`
	Tickets []assistSource `json:"tickets"`
	Stopped bool           `json:"stopped"`
}

type runPiece struct {
	Chunk   string   `json:"chunk"`
	After   int      `json:"after"`
	Done    bool     `json:"done"`
	Message *chatRow `json:"message"`
}

func ask(t *testing.T, c *client, ticket int64, question string) int64 {
	t.Helper()
	status, raw := c.write("POST", fmt.Sprintf("/api/tickets/%d/assist", ticket), map[string]any{"question": question})
	if status != 201 {
		t.Fatalf("ask %q: %d %s", question, status, raw)
	}
	var out struct {
		Question chatRow `json:"question"`
		RunID    int64   `json:"runId"`
	}
	decodeInto(t, raw, &out)
	if out.Question.Role != "user" || out.Question.Body != question {
		t.Fatalf("the question came back as %+v", out.Question)
	}
	return out.RunID
}

// pollAll reads an answer to its end and returns the pieces joined, their number and the
// finished message.
func pollAll(t *testing.T, c *client, run int64) (string, int, chatRow) {
	t.Helper()
	text, after := "", 0
	for i := 1; i <= 20; i++ {
		var p runPiece
		if status := c.get(fmt.Sprintf("/api/assist/runs/%d?after=%d", run, after), &p); status != 200 {
			t.Fatalf("poll: %d", status)
		}
		text, after = text+p.Chunk, p.After
		if p.Done {
			return text, i, *p.Message
		}
	}
	t.Fatal("the answer never ended")
	return "", 0, chatRow{}
}

// Each intent is found in both languages, and its answer is built from the ticket.
func TestAssistIntents(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	id := e.chargedTwice()
	c := e.lead()
	for _, tc := range []struct{ question, intent, says string }{
		{"Summarise this ticket, please", "summary", "Charged twice for INV-7"},
		{"Kan du oppsummere saken?", "summary", "My card was charged twice for INV-7."},
		{"Find similar tickets", "similar", "Charged twice"},
		{"Finnes det lignende saker?", "similar", "Charged twice"},
		{"When is this due?", "sla", "plan"},
		{"Hva er fristen?", "sla", "plan"},
		{"Draft a reply", "reply", ""},
		{"Lag et utkast", "reply", ""},
		{"What is the meaning of life?", "help", "similar"},
	} {
		text, pieces, m := pollAll(t, c, ask(t, c, id, tc.question))
		if m.Intent != tc.intent || m.Body != text || !strings.Contains(text, tc.says) || text == "" {
			t.Fatalf("%q: intent %s, text %q, body %q", tc.question, m.Intent, text, m.Body)
		}
		if pieces < 3 || pieces > 8 {
			t.Fatalf("%q came in %d pieces", tc.question, pieces)
		}
		if tc.intent == "similar" && (len(m.Tickets) == 0 || len(m.Tickets) > 3) {
			t.Fatalf("similar tickets: %+v", m.Tickets)
		}
	}
	if n := count(t, e, `SELECT COUNT(*) FROM messages WHERE ticket_id=?`, id); n != 1 {
		t.Fatalf("the chat wrote on the ticket: %d messages", n)
	}
	var mine, theirs struct{ Items []chatRow }
	c.get(fmt.Sprintf("/api/tickets/%d/assist", id), &mine)
	if len(mine.Items) != 18 || mine.Items[0].Role != "user" || mine.Items[1].Role != "assistant" {
		t.Fatalf("history: %d", len(mine.Items))
	}
	e.admin().get(fmt.Sprintf("/api/tickets/%d/assist", id), &theirs)
	if len(theirs.Items) != 0 {
		t.Fatal("another person reads the conversation")
	}
	for _, bad := range []string{"", "   ", strings.Repeat("x", 2001)} {
		if status, raw := c.write("POST", fmt.Sprintf("/api/tickets/%d/assist", id), map[string]any{"question": bad}); status != 422 || fieldsOf(t, raw)["question"] == "" {
			t.Fatalf("question of %d: %d %s", len(bad), status, raw)
		}
	}
	if status, _ := e.observer().write("POST", fmt.Sprintf("/api/tickets/%d/assist", id), map[string]any{"question": "sla"}); status != 403 {
		t.Fatalf("observer asks: %d", status)
	}
	if status := e.observer().get(fmt.Sprintf("/api/tickets/%d/assist", id), nil); status != 403 {
		t.Fatalf("observer reads: %d", status)
	}
	if status := c.get("/api/tickets/999999/assist", nil); status != 404 {
		t.Fatalf("unknown ticket: %d", status)
	}
}

// The pieces are the answer; Stop keeps what was read; a run is its owner's alone.
func TestAssistChunks(t *testing.T) {
	for _, body := range []string{"one", "one two", strings.Repeat("word ", 7), strings.Repeat("ord på norsk ", 300)} {
		chunks := chunksOf(body)
		if strings.Join(chunks, "") != body || len(chunks) > 8 {
			t.Fatalf("%d pieces of %q", len(chunks), body)
		}
	}
	e := newEnv(t)
	id := e.chargedTwice()
	c := e.lead()
	run := ask(t, c, id, "summarise")
	var first runPiece
	path := fmt.Sprintf("/api/assist/runs/%d", run)
	if c.get(path, &first); first.Chunk == "" || first.After != 1 || first.Done || first.Message != nil {
		t.Fatalf("first piece: %+v", first)
	}
	var again runPiece
	if c.get(path+"?after=0", &again); again != first {
		t.Fatalf("a repeated poll differs: %+v", again)
	}
	for _, bad := range []string{"-1", "99", "x"} {
		if status := c.get(path+"?after="+bad, nil); status != 422 {
			t.Fatalf("after=%s: %d", bad, status)
		}
	}
	if status := e.admin().get(path, nil); status != 404 {
		t.Fatalf("another person polls: %d", status)
	}
	if status, _ := e.admin().write("DELETE", path+"?after=1", nil); status != 404 {
		t.Fatalf("another person stops: %d", status)
	}
	if status := e.observer().get(path, nil); status != 403 {
		t.Fatalf("observer polls: %d", status)
	}
	if status, _ := e.observer().write("DELETE", path+"?after=1", nil); status != 403 {
		t.Fatalf("observer stops: %d", status)
	}
	status, raw := c.write("DELETE", path+"?after=1", nil)
	var stopped chatRow
	decodeInto(t, raw, &stopped)
	if status != 200 || !stopped.Stopped || stopped.Body != strings.TrimSpace(first.Chunk) {
		t.Fatalf("stop: %d %s", status, raw)
	}
	var after runPiece
	if c.get(path+"?after=1", &after); !after.Done || after.Chunk != "" || after.Message == nil || !after.Message.Stopped {
		t.Fatalf("a poll after stop: %+v", after)
	}
	if status, raw = c.write("DELETE", path+"?after=1", nil); status != 200 {
		t.Fatalf("stop twice: %d %s", status, raw)
	}
}
