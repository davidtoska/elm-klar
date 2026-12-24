package main

import (
	"fmt"
	"testing"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

type kbOut struct {
	kbItem
	Version             int             `json:"version"`
	ReviewerID          *int64          `json:"reviewerId"`
	ReviewComment       string          `json:"reviewComment"`
	LinkedTickets       int             `json:"linkedTickets"`
	SolvedWithoutReopen int             `json:"solvedWithoutReopen"`
	Allowed             map[string]bool `json:"allowed"`
	Reviewers           []kbPerson      `json:"reviewers"`
	Tickets             []struct {
		ID int64 `json:"id"`
	} `json:"tickets"`
}

func articleBody(title string) map[string]any {
	return map[string]any{"title": title, "categoryId": 7, "topicId": 7, "locale": "en", "keywords": []string{"one", "two, three", "one"}, "body": "First line.\n\n## Steps\n\n1. Do it.\n"}
}

func with(m map[string]any, more map[string]any) map[string]any {
	out := map[string]any{}
	for k, v := range m {
		out[k] = v
	}
	for k, v := range more {
		out[k] = v
	}
	return out
}

func newArticle(t *testing.T, c *client, title string) kbOut {
	t.Helper()
	status, body := c.write("POST", "/api/kb/articles", articleBody(title))
	if status != 201 {
		t.Fatalf("create: %d %s", status, body)
	}
	var a kbOut
	decodeInto(t, body, &a)
	return a
}

// move changes an article's status and answers the status code, the article and the problem.
func move(t *testing.T, c *client, a kbOut, change map[string]any) (int, kbOut, klar.Problem) {
	t.Helper()
	status, body := c.write("POST", fmt.Sprintf("/api/kb/articles/%d/status", a.ID), with(map[string]any{"version": a.Version}, change))
	var out kbOut
	var p klar.Problem
	if status == 200 {
		decodeInto(t, body, &out)
	} else {
		decodeInto(t, body, &p)
	}
	return status, out, p
}

func TestArticleStatusTransitions(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	agent, editor := e.agent(), e.editor()
	eirin := e.userID("editor@helpdesk.test")
	if status, body := agent.write("POST", "/api/kb/articles", map[string]any{"title": "ab", "categoryId": 999, "topicId": 1, "locale": "sv", "body": " "}); status != 422 || len(fieldsOf(t, body)) != 5 {
		t.Fatalf("every field problem at once: %d %s", status, body)
	}
	a := newArticle(t, agent, "How to test an article")
	if a.Status != "draft" || !a.Allowed["edit"] || !a.Allowed["submit"] || a.Allowed["decide"] || len(a.Reviewers) < 2 {
		t.Fatalf("a new article is its author's draft: %+v", a)
	}
	b := newArticle(t, agent, "How to test an article")
	if count(t, e, `SELECT COUNT(DISTINCT slug) FROM kb_articles WHERE id IN (?,?)`, a.ID, b.ID) != 2 {
		t.Fatal("two articles with one title have two addresses")
	}
	// An agent can neither publish nor name an agent as the reviewer.
	if status, _, p := move(t, agent, a, map[string]any{"status": "published"}); status != 409 || p.Code != "badTransition" {
		t.Fatalf("draft to published: %d %s", status, p.Code)
	}
	if status, _, p := move(t, agent, a, map[string]any{"status": "review", "reviewerId": e.userID("agent2@helpdesk.test")}); status != 422 || p.Fields["reviewerId"] == "" {
		t.Fatalf("an agent as the reviewer: %d %+v", status, p)
	}
	status, a, _ := move(t, agent, a, map[string]any{"status": "review", "reviewerId": eirin})
	if status != 200 || a.Status != "review" || a.Allowed["edit"] || a.Allowed["decide"] {
		t.Fatalf("submit: %d %+v", status, a)
	}
	if count(t, e, `SELECT COUNT(*) FROM notifications WHERE user_id=? AND kind='reviewRequested' AND article_id=?`, eirin, a.ID) != 1 {
		t.Fatal("the reviewer is not told")
	}
	var waiting Page[kbItem]
	editor.get("/api/kb/articles?reviewer=me", &waiting)
	found := false
	for _, w := range waiting.Items {
		found = found || w.ID == a.ID
	}
	if !found {
		t.Fatal("the article is not in the reviewer's strip")
	}
	if status, _, _ := move(t, agent, a, map[string]any{"status": "published"}); status != 403 {
		t.Fatalf("an agent publishes: %d, want 403", status)
	}
	if status, body := agent.write("PUT", fmt.Sprintf("/api/kb/articles/%d", a.ID), with(articleBody("Changed in review"), map[string]any{"version": a.Version})); status != 409 {
		t.Fatalf("the author edits during the review: %d %s", status, body)
	}
	if status, _, p := move(t, editor, a, map[string]any{"status": "draft"}); status != 422 || p.Fields["comment"] == "" {
		t.Fatalf("a rejection needs a comment: %d", status)
	}
	if status, a, _ = move(t, editor, a, map[string]any{"status": "draft", "comment": "Name the menu."}); status != 200 || a.Status != "draft" || a.ReviewComment != "Name the menu." {
		t.Fatalf("reject: %d %+v", status, a)
	}
	if _, a, _ = move(t, agent, a, map[string]any{"status": "review", "reviewerId": eirin}); a.Status != "review" {
		t.Fatal("submit again")
	}
	if status, a, _ = move(t, editor, a, map[string]any{"status": "published"}); status != 200 || a.Status != "published" {
		t.Fatalf("approve: %d", status)
	}
	if count(t, e, `SELECT COUNT(*) FROM notifications WHERE kind='articlePublished' AND article_id=?`, a.ID) != 1 {
		t.Fatal("the author is not told")
	}
	if status := e.observer().get(fmt.Sprintf("/api/kb/articles/%d", a.ID), nil); status != 200 {
		t.Fatalf("everyone reads it: %d", status)
	}
	if status, _, _ := move(t, agent, a, map[string]any{"status": "archived"}); status != 403 {
		t.Fatalf("an agent archives: %d", status)
	}
	if status, a, _ = move(t, editor, a, map[string]any{"status": "archived"}); status != 200 || a.Allowed["edit"] || !a.Allowed["reopen"] {
		t.Fatalf("archive: %d %+v", status, a.Allowed)
	}
	if status, a, _ = move(t, editor, a, map[string]any{"status": "draft"}); status != 200 || a.Status != "draft" {
		t.Fatalf("reopen: %d", status)
	}
	if status, _, p := move(t, editor, kbOut{kbItem: kbItem{ID: a.ID}, Version: 1}, map[string]any{"status": "review", "reviewerId": eirin}); status != 409 || p.Code != "conflict" {
		t.Fatalf("an old version: %d %s", status, p.Code)
	}
}

func TestOnlyReviewerDecides(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	if _, err := e.store.db.Exec(`UPDATE users SET role_name='editor' WHERE email='agent2@helpdesk.test'`); err != nil {
		t.Fatal(err)
	}
	other := e.as("agent2@helpdesk.test", "helpdesk-agent-2")
	eirin := e.userID("editor@helpdesk.test")
	_, a, _ := move(t, e.agent(), newArticle(t, e.agent(), "Who may decide"), map[string]any{"status": "review", "reviewerId": eirin})
	if status, _, p := move(t, other, a, map[string]any{"status": "published"}); status != 403 || p.Code != "notReviewer" {
		t.Fatalf("an editor who is not the reviewer: %d %s", status, p.Code)
	}
	if status, _, _ := move(t, e.lead(), a, map[string]any{"status": "published"}); status != 200 {
		t.Fatalf("a team lead may decide: %d", status)
	}
	// The author never decides, not even an administrator.
	_, own, _ := move(t, e.admin(), newArticle(t, e.admin(), "My own article"), map[string]any{"status": "review", "reviewerId": eirin})
	if status, _, p := move(t, e.admin(), own, map[string]any{"status": "published"}); status != 403 || p.Code != "notReviewer" {
		t.Fatalf("the author decides: %d %s", status, p.Code)
	}
}

type revisionList struct {
	Items      []kbRevision `json:"items"`
	Version    int          `json:"version"`
	CanRestore bool         `json:"canRestore"`
}

func TestRevisionOnSave(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	agent := e.agent()
	a := newArticle(t, agent, "An article with history")
	path := fmt.Sprintf("/api/kb/articles/%d", a.ID)
	change := with(articleBody("An article with a history"), map[string]any{"body": "Second text.", "note": "Shorter", "version": a.Version})
	status, body := agent.write("PUT", path, change)
	if status != 200 {
		t.Fatalf("save: %d %s", status, body)
	}
	status, body = agent.write("PUT", path, change)
	var p struct {
		Code    string `json:"code"`
		Current kbOut  `json:"current"`
	}
	decodeInto(t, body, &p)
	if status != 409 || p.Code != "conflict" || p.Current.Title != "An article with a history" || p.Current.Body != "Second text." {
		t.Fatalf("the second save from one version: %d %s", status, body)
	}
	if status, _ = e.as("agent2@helpdesk.test", "helpdesk-agent-2").write("PUT", path, change); status != 404 {
		t.Fatalf("another agent does not even see the draft: %d", status)
	}
	var published kbItem
	if err := e.store.db.QueryRow(`SELECT id FROM kb_articles WHERE status='published' LIMIT 1`).Scan(&published.ID); err != nil {
		t.Fatal(err)
	}
	if status, _ = agent.write("PUT", fmt.Sprintf("/api/kb/articles/%d", published.ID), change); status != 403 {
		t.Fatalf("an agent edits another's published article: %d", status)
	}
	var list revisionList
	if status = agent.get(path+"/revisions", &list); status != 200 || len(list.Items) != 2 || list.Items[0].Note != "Shorter" || list.Items[0].Body != "Second text." || list.CanRestore {
		t.Fatalf("revisions: %d %+v", status, list)
	}
	if status = e.observer().get(path+"/revisions", nil); status != 404 {
		t.Fatalf("the history of a draft is as hidden as the draft: %d", status)
	}
}

func TestRestoreRevision(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	editor := e.editor()
	a := newArticle(t, editor, "Restore me")
	path := fmt.Sprintf("/api/kb/articles/%d", a.ID)
	if status, body := editor.write("PUT", path, with(articleBody("Restore me, changed"), map[string]any{"body": "Wrong.", "version": a.Version})); status != 200 {
		t.Fatalf("save: %d %s", status, body)
	}
	var list revisionList
	editor.get(path+"/revisions", &list)
	first := list.Items[len(list.Items)-1]
	if status, _ := e.agent().write("POST", path+"/restore", map[string]any{"revisionId": first.ID, "version": list.Version}); status != 403 {
		t.Fatalf("an agent restores: %d", status)
	}
	if status, _ := editor.write("POST", path+"/restore", map[string]any{"revisionId": 1, "version": list.Version}); status != 422 {
		t.Fatalf("another article's revision: %d", status)
	}
	status, body := editor.write("POST", path+"/restore", map[string]any{"revisionId": first.ID, "version": list.Version})
	var out kbOut
	decodeInto(t, body, &out)
	if status != 200 || out.Title != "Restore me" || out.Body != first.Body {
		t.Fatalf("restore: %d %s", status, body)
	}
	editor.get(path+"/revisions", &list)
	if len(list.Items) != 3 || list.Items[0].Note != "Restored version 1" {
		t.Fatalf("a restore is a new revision: %+v", list.Items)
	}
}

func TestCategoryWrites(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	editor := e.editor()
	status, body := editor.write("POST", "/api/kb/categories", map[string]any{"name": "Getting started", "nameNb": "Kom i gang", "parentId": nil})
	var k kbCategory
	decodeInto(t, body, &k)
	if status != 201 || k.ID == 0 {
		t.Fatalf("create: %d %s", status, body)
	}
	path := fmt.Sprintf("/api/kb/categories/%d", k.ID)
	for _, bad := range []map[string]any{
		{"name": "", "nameNb": "", "version": 1}, {"name": "getting STARTED", "nameNb": "x", "version": 1, "parentId": k.ID},
		{"name": "x", "nameNb": "x", "version": 1, "parentId": 7},
	} {
		if status, body = editor.write("PUT", path, bad); status != 422 {
			t.Fatalf("%v: %d %s", bad, status, body)
		}
	}
	if status, body = editor.write("PUT", "/api/kb/categories/1", map[string]any{"name": "Money", "nameNb": "Penger", "parentId": 2, "version": 1}); status != 422 {
		t.Fatalf("a category with children under another: %d %s", status, body)
	}
	if status, body = editor.write("PUT", path, map[string]any{"name": "First steps", "nameNb": "Første steg", "parentId": 1, "version": 1}); status != 200 {
		t.Fatalf("rename and move: %d %s", status, body)
	}
	if status, _ = editor.write("PUT", path, map[string]any{"name": "Again", "nameNb": "Igjen", "version": 1}); status != 409 {
		t.Fatalf("an old version: %d", status)
	}
}

func TestArticleLinkedInReply(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	lead := e.lead()
	id := e.openTicketIn(1)
	a := newArticle(t, lead, "Linked in a reply")
	reply := func(ids ...int64) (int, []byte) {
		return lead.write("POST", fmt.Sprintf("/api/tickets/%d/messages", id), map[string]any{"body": "See the article.", "articleIds": ids})
	}
	if status, body := reply(a.ID); status != 422 || fieldsOf(t, body)["articleIds"] == "" {
		t.Fatalf("a draft in a reply to a customer: %d %s", status, body)
	}
	_, a, _ = move(t, lead, a, map[string]any{"status": "review", "reviewerId": e.userID("editor@helpdesk.test")})
	_, a, _ = move(t, e.editor(), a, map[string]any{"status": "published"})
	status, body := reply(a.ID)
	var d struct {
		Articles []ArticleBrief `json:"articles"`
	}
	decodeInto(t, body, &d)
	if status != 201 || len(d.Articles) != 1 || d.Articles[0].Title != "Linked in a reply" {
		t.Fatalf("reply: %d %s", status, body)
	}
	lead.get(fmt.Sprintf("/api/kb/articles/%d", a.ID), &a)
	if a.LinkedTickets != 1 || a.SolvedWithoutReopen != 0 || len(a.Tickets) != 1 {
		t.Fatalf("the article counts the ticket: %+v", a)
	}
	if _, err := e.store.db.Exec(`UPDATE tickets SET status='solved',reopen_count=0 WHERE id=?`, id); err != nil {
		t.Fatal(err)
	}
	if lead.get(fmt.Sprintf("/api/kb/articles/%d", a.ID), &a); a.SolvedWithoutReopen != 1 {
		t.Fatalf("solved without a reopen: %d", a.SolvedWithoutReopen)
	}
	// A ticket in a restricted queue is neither listed nor counted for others.
	if _, err := e.store.db.Exec(`UPDATE tickets SET queue_id=6 WHERE id=?`, id); err != nil {
		t.Fatal(err)
	}
	if e.agent().get(fmt.Sprintf("/api/kb/articles/%d", a.ID), &a); a.LinkedTickets != 0 || len(a.Tickets) != 0 {
		t.Fatalf("the restricted ticket shows: %+v", a)
	}
}

func TestVolumeReportGaps(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	var r VolumeReport
	path := fmt.Sprintf("/api/reports/volume?from=%s&to=%s", testNow.AddDate(0, 0, -365).Format(time.DateOnly), testNow.Format(time.DateOnly))
	if status := e.lead().get(path, &r); status != 200 || len(r.Gaps) == 0 {
		t.Fatalf("gaps: %d", status)
	}
	for _, g := range r.Gaps {
		if g.Count == 0 || count(t, e, `SELECT COUNT(*) FROM ticket_articles ta JOIN tickets t ON t.id=ta.ticket_id WHERE t.topic_id=? AND t.created_day>=?`, g.ID, r.From) != 0 {
			t.Fatalf("%s has a linked article", g.Name)
		}
	}
	if count(t, e, `SELECT COUNT(*) FROM ticket_articles`) == 0 {
		t.Fatal("the demo data links articles")
	}
}
