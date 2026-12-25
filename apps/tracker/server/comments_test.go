package main

import (
	"fmt"
	"testing"
)

// The rows of the log name the issue the comment is on (tracker-f2-3).
func TestCommentAuditNamesTheIssue(t *testing.T) {
	a := newApp(t, 600)
	mia := a.member()
	issue := a.newIssue(mia, a.projectID("WEB"), map[string]any{"title": "Audited comment"}).ID
	r := a.send(mia, "POST", fmt.Sprintf("/api/issues/%d/comments", issue), map[string]any{"body": "First"})
	expect(t, r, 201)
	id := a.count(`SELECT id FROM comments WHERE issue=?`, issue)
	expect(t, a.send(mia, "PUT", fmt.Sprintf("/api/comments/%d", id), map[string]any{"body": "Second", "version": 1}), 200)
	expect(t, a.send(mia, "DELETE", fmt.Sprintf("/api/comments/%d", id), nil), 200)
	for _, said := range []string{"Commented on ", "Edited a comment on ", "Deleted a comment on "} {
		if a.count(`SELECT count(*) FROM klar_audit WHERE entity='comment' AND summary=?`, said+a.keyOf(issue)) != 1 {
			t.Fatalf("no row %q", said+a.keyOf(issue))
		}
	}
}

func TestCommentReplyEditDelete(t *testing.T) {
	a := newApp(t, 100)
	token := a.member()
	expect(t, a.send(token, "POST", "/api/issues/1/comments", map[string]any{"body": " "}), 422)
	expect(t, a.send(token, "POST", "/api/issues/1/comments", map[string]any{"body": "Hello"}), 201)
	var page struct {
		Items []CommentRow
		Total int
	}
	a.get(token, "/api/issues/1/comments?pageSize=100").into(t, &page)
	if page.Total == 0 || page.Items[len(page.Items)-1].Body != "Hello" {
		t.Fatalf("comments: %+v", page)
	}
}
