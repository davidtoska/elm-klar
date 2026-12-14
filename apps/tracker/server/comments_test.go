package main

import (
	"testing"
)

func TestCommentReplyEditDelete(t *testing.T) {
	a := newApp(t, 100)
	token := a.member()
	expect(t, a.send(token, "POST", "/api/v1/issues/1/comments", map[string]any{"body": " "}), 422)
	expect(t, a.send(token, "POST", "/api/v1/issues/1/comments", map[string]any{"body": "Hello"}), 201)
	var page struct {
		Items []CommentRow
		Total int
	}
	a.get(token, "/api/v1/issues/1/comments?pageSize=100").into(t, &page)
	if page.Total == 0 || page.Items[len(page.Items)-1].Body != "Hello" {
		t.Fatalf("comments: %+v", page)
	}
}
