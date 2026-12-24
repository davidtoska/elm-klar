package main

import (
	"bytes"
	"fmt"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

// upload posts one file as multipart, as the browser does.
func (a *app) upload(token string, issue int64, key, name string, content []byte) reply {
	var body bytes.Buffer
	w := multipart.NewWriter(&body)
	part, _ := w.CreateFormFile("file", name)
	_, _ = part.Write(content)
	_ = w.Close()
	r := httptest.NewRequest("POST", fmt.Sprintf("/api/issues/%d/attachments", issue), &body)
	r.Header.Set("Content-Type", w.FormDataContentType())
	r.Header.Set(idempotencyKey, key)
	r.AddCookie(&http.Cookie{Name: sessionCookie, Value: token})
	rec := httptest.NewRecorder()
	a.h.ServeHTTP(rec, r)
	return reply{rec.Code, rec.Header(), rec.Body.Bytes()}
}

// bareIssue is a WEB issue without attachments.
func (a *app) bareIssue(t *testing.T) int64 {
	t.Helper()
	return int64(a.count(`SELECT i.id FROM issues i JOIN projects p ON p.id=i.project WHERE p.key='WEB' AND i.deleted_at='' AND NOT EXISTS(SELECT 1 FROM attachments a WHERE a.issue=i.id) ORDER BY i.id LIMIT 1`))
}

func TestAttachmentLimits(t *testing.T) {
	a := newApp(t, 100)
	mia := a.member()
	issue := a.bareIssue(t)

	expect(t, a.upload(mia, issue, "e", "empty.txt", nil), 422)
	expect(t, a.upload(mia, issue, "big", "big.bin", make([]byte, attachmentMaxBytes+1)), 422)
	expect(t, a.upload(mia, issue, "huge", "huge.bin", make([]byte, attachmentBody+1)), 413)
	expect(t, a.send(mia, "POST", fmt.Sprintf("/api/issues/%d/attachments", issue), map[string]any{"file": "x"}), 415)
	largest := a.upload(mia, issue, "k0", "largest.bin", make([]byte, attachmentMaxBytes))
	expect(t, largest, 201)
	// The same upload with the same key is one file, and another file with that key is refused.
	expect(t, a.upload(mia, issue, "k0", "largest.bin", make([]byte, attachmentMaxBytes)), 201)
	expect(t, a.upload(mia, issue, "k0", "other.bin", []byte("other")), 422)
	for i := 1; i < attachmentMaxCount; i++ {
		expect(t, a.upload(mia, issue, fmt.Sprint("k", i), "../../etc/note.txt", []byte("hello")), 201)
	}
	full := a.upload(mia, issue, "k10", "one-more.txt", []byte("hello"))
	expect(t, full, 409)
	if full.obj(t)["code"] != "tooManyAttachments" {
		t.Fatalf("eleventh file: %s", full.Raw)
	}
	var list struct{ Items []AttachmentRow }
	a.get(mia, fmt.Sprintf("/api/issues/%d/attachments", issue)).into(t, &list)
	if len(list.Items) != attachmentMaxCount || list.Items[1].Name != "note.txt" || !list.Items[1].CanDelete {
		t.Fatalf("list: %+v", list.Items)
	}
	// A deleted file makes room, leaves no bytes and stays in the history by name.
	expect(t, a.send(mia, "DELETE", fmt.Sprintf("/api/attachments/%d", list.Items[1].ID), nil), 204)
	expect(t, a.send(mia, "DELETE", fmt.Sprintf("/api/attachments/%d", list.Items[1].ID), nil), 404)
	expect(t, a.upload(mia, issue, "k11", "one-more.txt", []byte("hello")), 201)
	if n := a.count(`SELECT count(*) FROM attachments WHERE deleted_at<>'' AND length(bytes)>0`); n != 0 {
		t.Fatalf("%d deleted files still hold bytes", n)
	}
	if n := a.count(`SELECT count(*) FROM activity WHERE issue=? AND kind='detached' AND old_value='note.txt'`, issue); n != 1 {
		t.Fatalf("history of the deletion: %d", n)
	}
}

func TestAttachmentVisibility(t *testing.T) {
	a := newApp(t, 100)
	mia, vera := a.member(), a.viewer()
	lead := a.login("ivar@northwind.test", "tracker-lead-1")
	guest := a.login("gus@fjordbank.test", "tracker-guest-1")
	issue := a.bareIssue(t)
	path := fmt.Sprintf("/api/issues/%d/attachments", issue)

	html := []byte("<!DOCTYPE html><script>alert(1)</script>")
	expect(t, a.upload(vera, issue, "v", "a.txt", []byte("x")), 403)
	expect(t, a.upload(guest, issue, "g", "a.txt", []byte("x")), 404)
	made := a.upload(mia, issue, "m", "page <1>.html", html)
	expect(t, made, 201)
	var row AttachmentRow
	made.into(t, &row)
	file := fmt.Sprintf("/api/attachments/%d", row.ID)

	got := a.get(vera, file)
	expect(t, got, 200)
	if !bytes.Equal(got.Raw, html) || !strings.HasPrefix(got.Header.Get("Content-Disposition"), "attachment") || got.Header.Get("X-Content-Type-Options") != "nosniff" {
		t.Fatalf("download: %v %q", got.Header, got.Raw)
	}
	expect(t, a.get("", file), 401)
	expect(t, a.get(guest, file), 404)
	expect(t, a.get(guest, path), 404)
	expect(t, a.send(guest, "DELETE", file, nil), 404)
	expect(t, a.send(vera, "DELETE", file, nil), 403)
	other := a.upload(lead, issue, "l", "lead.txt", []byte("x"))
	expect(t, other, 201)
	var theirs AttachmentRow
	other.into(t, &theirs)
	expect(t, a.send(mia, "DELETE", fmt.Sprintf("/api/attachments/%d", theirs.ID), nil), 403)
	expect(t, a.send(lead, "DELETE", file, nil), 204)

	// A customer attaches to an issue of the project they see, and a deleted issue hides its files.
	mine := int64(a.count(`SELECT i.id FROM issues i JOIN users u ON u.id=i.reporter WHERE u.email='gus@fjordbank.test' AND i.deleted_at='' ORDER BY i.id LIMIT 1`))
	own := a.upload(guest, mine, "g2", "screen.txt", []byte("x"))
	expect(t, own, 201)
	expect(t, a.send(lead, "DELETE", fmt.Sprintf("/api/issues/%d", issue), nil), 204)
	expect(t, a.get(vera, fmt.Sprintf("/api/attachments/%d", theirs.ID)), 404)

	if n := a.count(`SELECT count(*) FROM attachments WHERE deleted_at=''`); n < 10 {
		t.Fatalf("the seed has %d attachments", n)
	}
}
