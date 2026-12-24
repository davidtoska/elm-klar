package main

import (
	"bytes"
	"fmt"
	"io"
	"mime/multipart"
	"net/http"
	"strings"
	"testing"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// upload sends one file; ticket 0 leaves out the ticketId field.
func (c *client) upload(key string, ticket int64, name string, content []byte) (int, []byte) {
	c.e.t.Helper()
	var body bytes.Buffer
	w := multipart.NewWriter(&body)
	if ticket > 0 {
		_ = w.WriteField("ticketId", fmt.Sprint(ticket))
	}
	part, _ := w.CreateFormFile("file", name)
	_, _ = part.Write(content)
	_ = w.Close()
	req, _ := http.NewRequest("POST", c.e.ts.URL+"/api/attachments", &body)
	req.Header.Set("Content-Type", w.FormDataContentType())
	if key != "" {
		req.Header.Set(idempotencyKey, key)
	}
	res, err := c.http.Do(req)
	if err != nil {
		c.e.t.Fatal(err)
	}
	defer res.Body.Close()
	out, _ := io.ReadAll(res.Body)
	return res.StatusCode, out
}

// uploaded sends a file with a fresh key and expects it to be taken.
func (c *client) uploaded(ticket int64, name string, content string) Attachment {
	c.e.t.Helper()
	c.n++
	status, raw := c.upload(fmt.Sprintf("up-%p-%d", c, c.n), ticket, name, []byte(content))
	if status != 201 {
		c.e.t.Fatalf("upload %s: %d %s", name, status, raw)
	}
	var a Attachment
	decodeInto(c.e.t, raw, &a)
	return a
}

const pngHead = "\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR"

func TestAttachmentLimits(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	agent := e.agent()
	id := e.openTicketIn(1)
	files := func() int { return count(t, e, `SELECT COUNT(*) FROM attachments WHERE uploaded_by IS NOT NULL`) }

	// The same file twice with one key is stored once; another file with that key is 422.
	first, raw := agent.upload("one", id, "log.txt", []byte("hello"))
	second, again := agent.upload("one", id, "log.txt", []byte("hello"))
	if first != 201 || second != 201 || string(raw) != string(again) || files() != 1 {
		t.Fatalf("replay: %d %s, %d %s, %d files", first, raw, second, again, files())
	}
	if status, body := agent.upload("one", id, "log.txt", []byte("other")); status != 422 || !strings.Contains(string(body), "idempotencyKeyReused") {
		t.Fatalf("a reused key: %d %s", status, body)
	}
	if status, _ := agent.upload("", id, "log.txt", []byte("hello")); status != 400 {
		t.Fatalf("no key: %d, want 400", status)
	}
	if status, _ := agent.write("POST", "/api/attachments", map[string]any{"file": "x"}); status != 415 {
		t.Fatalf("JSON: %d, want 415", status)
	}

	// Size: 2 MiB is taken, a byte more is refused on its field, and a body over the route's cap is 413.
	if a := agent.uploaded(id, "full.txt", strings.Repeat("a", maxAttachment)); a.Size != maxAttachment {
		t.Fatalf("the largest file: %+v", a)
	}
	if status, body := agent.upload("over", id, "over.txt", bytes.Repeat([]byte("a"), maxAttachment+1)); status != 422 || fieldsOf(t, body)["file"] == "" {
		t.Fatalf("a byte over: %d %.200s", status, body)
	}
	if status, _ := agent.upload("cap", id, "cap.txt", bytes.Repeat([]byte("a"), maxUploadBody+1)); status != 413 {
		t.Fatalf("over the cap: %d, want 413", status)
	}

	// The first bytes decide the kind, not the name.
	for name, content := range map[string]string{"photo.png": "<html><script>alert(1)</script></html>", "tool.txt": "MZ\x90\x00\x03\x00\x00\x00", "archive.pdf": "PK\x03\x04zip", "empty.txt": ""} {
		if status, body := agent.upload("kind-"+name, id, name, []byte(content)); status != 422 || fieldsOf(t, body)["file"] == "" {
			t.Fatalf("%s was taken: %d %s", name, status, body)
		}
	}
	if a := agent.uploaded(id, "not-a-text.txt", pngHead); a.Mime != "image/png" {
		t.Fatalf("a PNG named .txt: %+v", a)
	}
	if a := agent.uploaded(id, "rows.CSV", "a,b\n1,2\n"); a.Mime != "text/csv" {
		t.Fatalf("a CSV: %+v", a)
	}
	if a := agent.uploaded(id, "../../etc/"+strings.Repeat("å", 200)+".txt", "x"); len([]rune(a.Name)) != 120 || strings.Contains(a.Name, "/") || !strings.HasSuffix(a.Name, ".txt") {
		t.Fatalf("a long name with a path: %q", a.Name)
	}

	// At most ten wait on one ticket.
	for files() < maxFilesPerMessage {
		agent.uploaded(id, "more.txt", fmt.Sprint(files()))
	}
	if status, body := agent.upload("eleventh", id, "x.txt", []byte("x")); status != 422 || fieldsOf(t, body)["file"] == "" {
		t.Fatalf("the eleventh: %d %s", status, body)
	}
	// Norwegian comes from the server too.
	req, _ := http.NewRequest("DELETE", e.ts.URL+"/api/attachments/999999", nil)
	req.Header.Set(idempotencyKey, "nb")
	req.Header.Set("Accept-Language", "nb")
	if res, err := agent.http.Do(req); err != nil || res.StatusCode != 404 {
		t.Fatalf("an unknown file: %v %v", res, err)
	}
}

func TestAttachmentDownloadVisibility(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	e.restrictedTicket()
	ada, jonas, lead, observer, editor := e.agent(), e.as("agent2@helpdesk.test", "helpdesk-agent-2"), e.lead(), e.observer(), e.editor()
	id := e.openTicketIn(1)
	path := func(a Attachment) string { return fmt.Sprintf("/api/attachments/%d", a.ID) }

	// Unsent: only Ada sees it, in the answer of the ticket and by its address.
	a := ada.uploaded(id, "error log.txt", "line one\nlinje to æøå")
	for name, c := range map[string]*client{"lead": lead, "observer": observer} {
		if status := c.get(path(a), nil); status != 404 {
			t.Fatalf("%s reads an unsent file: %d", name, status)
		}
	}
	var d Detail
	ada.get(fmt.Sprintf("/api/tickets/%d", id), &d)
	if len(d.Unsent) != 1 || d.Unsent[0].ID != a.ID {
		t.Fatalf("my unsent files: %+v", d.Unsent)
	}
	lead.get(fmt.Sprintf("/api/tickets/%d", id), &d)
	if len(d.Unsent) != 0 {
		t.Fatalf("Leon sees Ada's unsent file: %+v", d.Unsent)
	}

	// Sent with a reply: everyone who may read the ticket downloads the same bytes.
	status, raw := ada.write("POST", fmt.Sprintf("/api/tickets/%d/messages", id), map[string]any{"body": "Here is the log.", "attachmentIds": []int64{a.ID}})
	if status != 201 {
		t.Fatalf("reply: %d %s", status, raw)
	}
	decodeInto(t, raw, &d)
	last := d.Messages[len(d.Messages)-1]
	if last.Body != "Here is the log." || len(last.Attachments) != 1 || last.Attachments[0] != a || len(d.Unsent) != 0 {
		t.Fatalf("the reply with its file: %+v, unsent %+v", last, d.Unsent)
	}
	for name, c := range map[string]*client{"agent": ada, "observer": observer, "editor": editor, "lead": lead, "admin": e.admin()} {
		res, err := c.http.Get(e.ts.URL + path(a))
		if err != nil {
			t.Fatal(err)
		}
		body, _ := io.ReadAll(res.Body)
		res.Body.Close()
		if res.StatusCode != 200 || string(body) != "line one\nlinje to æøå" || res.Header.Get("Content-Type") != "text/plain; charset=utf-8" ||
			res.Header.Get("Content-Disposition") != `attachment; filename="error log.txt"` || res.Header.Get("X-Content-Type-Options") != "nosniff" {
			t.Fatalf("%s: %d %v %q", name, res.StatusCode, res.Header, body)
		}
	}
	if status, _ := e.anon().do("GET", path(a), nil, ""); status != 401 {
		t.Fatalf("signed out: %d", status)
	}

	// The print sheet names the file.
	var sheet PrintTicket
	ada.get(fmt.Sprintf("/api/print/ticket/%d", id), &sheet)
	if m := sheet.Messages[len(sheet.Messages)-1]; len(m.Files) != 1 || m.Files[0] != "error log.txt" {
		t.Fatalf("print: %+v", m)
	}

	// A file of a restricted ticket is 404 for everyone outside the queue, also the lead.
	secret := jonas.uploaded(7731, "secret.txt", "for members")
	if status, raw = jonas.write("POST", "/api/tickets/7731/messages", map[string]any{"body": "Kept inside.", "internal": true, "attachmentIds": []int64{secret.ID}}); status != 201 {
		t.Fatalf("reply on the restricted ticket: %d %s", status, raw)
	}
	for name, c := range map[string]*client{"agent": ada, "observer": observer, "editor": editor, "lead": lead} {
		if status := c.get(path(secret), nil); status != 404 {
			t.Fatalf("%s reads a restricted file: %d", name, status)
		}
	}
	if status, _ := jonas.do("GET", path(secret), nil, ""); status != 200 {
		t.Fatalf("a member: %d", status)
	}

	// Who may not write on the ticket may not attach either.
	if status, _ := observer.upload("o", id, "x.txt", []byte("x")); status != 403 {
		t.Fatalf("observer uploads: %d", status)
	}
	if status, body := editor.upload("e", id, "x.txt", []byte("x")); status != 403 || !strings.Contains(string(body), "notQueueMember") {
		t.Fatalf("an editor outside the queue uploads: %d %s", status, body)
	}
	if status, _ := ada.upload("r", 7731, "x.txt", []byte("x")); status != 404 {
		t.Fatalf("Ada uploads to a restricted ticket: %d", status)
	}
}

func TestAttachmentRemove(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	ada, lead := e.agent(), e.lead()
	id := e.openTicketIn(1)
	a := ada.uploaded(id, "a.txt", "a")
	path := fmt.Sprintf("/api/attachments/%d", a.ID)
	if status, _ := e.observer().write("DELETE", path, nil); status != 403 {
		t.Fatalf("observer: %d, want 403", status)
	}
	if status, _ := lead.write("DELETE", path, nil); status != 404 {
		t.Fatalf("someone else's unsent file: %d, want 404", status)
	}
	if status, body := ada.write("DELETE", path, nil); status != 204 {
		t.Fatalf("my own: %d %s", status, body)
	}
	if status := ada.get(path, nil); status != 404 {
		t.Fatalf("after the removal: %d", status)
	}
	b := ada.uploaded(id, "b.txt", "b")
	if status, body := ada.write("POST", fmt.Sprintf("/api/tickets/%d/messages", id), map[string]any{"body": "b", "attachmentIds": []int64{b.ID}}); status != 201 {
		t.Fatalf("reply: %d %s", status, body)
	}
	var p klar.Problem
	status, raw := ada.write("DELETE", fmt.Sprintf("/api/attachments/%d", b.ID), nil)
	decodeInto(t, raw, &p)
	if status != 409 || p.Code != "attachmentSent" {
		t.Fatalf("a sent file: %d %s", status, raw)
	}
}

// TestAttachmentIDsMustBeMine: a message takes only my own unsent files of the same ticket,
// and a refusal stores nothing.
func TestAttachmentIDsMustBeMine(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	ada, lead := e.agent(), e.lead()
	id, other := e.openTicketIn(1), e.openTicketIn(2)
	mine, theirs, elsewhere, loose := ada.uploaded(id, "mine.txt", "1"), lead.uploaded(id, "theirs.txt", "2"), ada.uploaded(other, "other.txt", "3"), ada.uploaded(0, "loose.txt", "4")
	messages := count(t, e, `SELECT COUNT(*) FROM messages`)
	for name, ids := range map[string][]int64{"theirs": {mine.ID, theirs.ID}, "another ticket": {elsewhere.ID}, "no ticket": {loose.ID}, "twice": {mine.ID, mine.ID}, "unknown": {999999}, "eleven": {1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11}} {
		status, body := ada.write("POST", fmt.Sprintf("/api/tickets/%d/messages", id), map[string]any{"body": "x", "attachmentIds": ids})
		if status != 422 || fieldsOf(t, body)["attachmentIds"] == "" {
			t.Fatalf("%s: %d %s", name, status, body)
		}
	}
	if count(t, e, `SELECT COUNT(*) FROM messages`) != messages || count(t, e, `SELECT COUNT(*) FROM attachments WHERE uploaded_by IS NOT NULL AND message_id IS NOT NULL`) != 0 {
		t.Fatal("a refused reply stored something")
	}

	// A new ticket takes the loose one, on the customer's message.
	in := map[string]any{"subject": "With a file", "body": "See the file", "priority": "low", "channel": "email", "customerId": 2, "queueId": 1, "attachmentIds": []int64{mine.ID}}
	if status, body := ada.write("POST", "/api/tickets", in); status != 422 || fieldsOf(t, body)["attachmentIds"] == "" {
		t.Fatalf("a new ticket with another ticket's file: %d %s", status, body)
	}
	in["attachmentIds"] = []int64{loose.ID}
	status, body := ada.write("POST", "/api/tickets", in)
	var d Detail
	decodeInto(t, body, &d)
	if status != 201 || d.Messages[0].AuthorKind != "customer" || len(d.Messages[0].Attachments) != 1 || d.Messages[0].Attachments[0] != loose {
		t.Fatalf("a new ticket with a file: %d %s", status, body)
	}
}

func TestAttachmentMergeAndCleanup(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	lead := e.lead()
	target, source := fixturePair(t, e)
	sent := lead.uploaded(source, "sent.txt", "s")
	if status, body := lead.write("POST", fmt.Sprintf("/api/tickets/%d/messages", source), map[string]any{"body": "file", "attachmentIds": []int64{sent.ID}}); status != 201 {
		t.Fatalf("reply: %d %s", status, body)
	}
	unsent := lead.uploaded(source, "unsent.txt", "u")
	if status, body := lead.write("POST", fmt.Sprintf("/api/tickets/%d/merge", source), map[string]any{"targetId": target}); status != 200 {
		t.Fatalf("merge: %d %s", status, body)
	}
	if n := count(t, e, `SELECT COUNT(*) FROM attachments a JOIN messages m ON m.id=a.message_id WHERE a.id=? AND a.ticket_id=? AND m.ticket_id=?`, sent.ID, target, target); n != 1 {
		t.Fatal("the sent file did not follow its message")
	}
	if n := count(t, e, `SELECT COUNT(*) FROM attachments WHERE id=?`, unsent.ID); n != 0 {
		t.Fatal("the unsent file of a merged ticket is still there")
	}
	if n := count(t, e, `SELECT COUNT(*) FROM attachments a JOIN messages m ON m.id=a.message_id WHERE a.ticket_id<>m.ticket_id`); n != 0 {
		t.Fatalf("%d files on another ticket than their message", n)
	}

	// The scheduler: a loose file goes after a day, one on a ticket after thirty, a sent one never.
	lead.uploaded(0, "loose.txt", "l")
	lead.uploaded(target, "draft.txt", "d")
	names := func() string {
		var out string
		if err := e.store.db.QueryRow(`SELECT COALESCE(group_concat(name),'') FROM (SELECT name FROM attachments WHERE uploaded_by IS NOT NULL ORDER BY id)`).Scan(&out); err != nil {
			t.Fatal(err)
		}
		return out
	}
	for _, step := range []struct {
		after time.Duration
		left  string
	}{{23 * time.Hour, "sent.txt,loose.txt,draft.txt"}, {25 * time.Hour, "sent.txt,draft.txt"}, {31 * 24 * time.Hour, "sent.txt"}} {
		if err := dropOldUploads(e.store.db, testNow.Add(step.after)); err != nil {
			t.Fatal(err)
		}
		if got := names(); got != step.left {
			t.Fatalf("after %s: %s, want %s", step.after, got, step.left)
		}
	}
}

func TestAttachmentSeed(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	if n := count(t, e, `SELECT COUNT(*) FROM attachments WHERE message_id IS NOT NULL AND uploaded_by IS NULL`); n != 40 {
		t.Fatalf("%d seeded files, want 40", n)
	}
	rows, err := e.store.db.Query(`SELECT name,mime,size,bytes FROM attachments`)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	for rows.Next() {
		var name, kind string
		var size int
		var body []byte
		if err = rows.Scan(&name, &kind, &size, &body); err != nil {
			t.Fatal(err)
		}
		if attachmentKind(name, body) != kind || size != len(body) || size > 20000 {
			t.Fatalf("%s: %s, %d bytes stored as %d", name, kind, len(body), size)
		}
	}
	if n := count(t, e, `SELECT COUNT(*) FROM attachments a JOIN tickets t ON t.id=a.ticket_id WHERE t.subject IN (?,?)`, fixChargedTwice, fixWebhookSig); n < 2 {
		t.Fatalf("the demo fixtures have %d files", n)
	}
}
