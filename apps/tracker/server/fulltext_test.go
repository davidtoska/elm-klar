package main

import (
	"database/sql"
	"fmt"
	"path/filepath"
	"testing"
	"time"
)

// TestFtsProbe says whether the SQLite the app is built with has FTS5, with prefixes and snippets.
func TestFtsProbe(t *testing.T) {
	db, err := sql.Open("sqlite", filepath.Join(t.TempDir(), "probe.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	if _, err = db.Exec(`CREATE VIRTUAL TABLE probe USING fts5(body, tokenize='unicode61 remove_diacritics 2'); INSERT INTO probe(body) VALUES('Kunden får feil beløp på fakturaen')`); err != nil {
		t.Fatalf("no FTS5: %v", err)
	}
	for _, q := range []string{"beløp", "faktura", "FAR feil"} {
		var text string
		if err = db.QueryRow(`SELECT snippet(probe,0,'[',']','…',4) FROM probe WHERE probe MATCH ?`, ftsQuery(q)).Scan(&text); err != nil {
			t.Errorf("%s: %v", q, err)
		}
	}
}

func TestFtsQueryQuotesEverything(t *testing.T) {
	for in, want := range map[string]string{
		`pay card`: `"pay"* "card"*`, `a OR b`: `"a"* "OR"* "b"*`, `"x" NEAR(y)`: `"x"* "NEAR y"*`, `title:x*`: `"title x"*`, `sign-in`: `"sign in"*`, `%_ -`: ``,
	} {
		if got := ftsQuery(in); got != want {
			t.Errorf("%q: %q, want %q", in, got, want)
		}
	}
}

type searchAnswer struct {
	Issues   []IssueRow
	Snippets map[int64]string
	Comments []CommentHit
	Counts   map[string]int
}

func TestSearchFindsCommentText(t *testing.T) {
	a := newApp(t, 300)
	mia := a.member()
	find := func(token, query string) searchAnswer {
		t.Helper()
		r := a.get(token, "/api/search?"+query)
		expect(t, r, 200)
		var out searchAnswer
		r.into(t, &out)
		return out
	}
	issue := a.bareIssue(t)
	made := a.send(mia, "POST", fmt.Sprintf("/api/issues/%d/comments", issue), map[string]any{"body": "The zyzzogeton\nwas restarted on Friday"})
	expect(t, made, 201)
	var comment CommentRow
	made.into(t, &comment)

	hit := find(mia, "kind=comments&q=zyzzo+friday")
	if len(hit.Comments) != 1 || hit.Counts["comments"] != 1 || hit.Comments[0].Snippet != "The zyzzogeton was restarted on Friday" || hit.Comments[0].AuthorName != "Mia Dahl" {
		t.Fatalf("the comment by two of its words: %+v %v", hit.Comments, hit.Counts)
	}
	if n := find(mia, "q=zyzzogeton"); n.Counts["comments"] != 1 || len(n.Comments) != 0 {
		t.Errorf("the palette gets the count only: %+v", n)
	}
	// An edit and a deletion reach the index.
	expect(t, a.send(mia, "PUT", fmt.Sprintf("/api/comments/%d", comment.ID), map[string]any{"body": "The quuxomat was restarted", "version": comment.Version}), 200)
	if find(mia, "q=zyzzogeton").Counts["comments"] != 0 || find(mia, "q=quuxomat").Counts["comments"] != 1 {
		t.Error("an edited comment is found by its new words only")
	}
	if n := find(a.login("gus@fjordbank.test", "tracker-guest-1"), "kind=comments&q=quuxomat"); len(n.Comments) != 0 || n.Counts["comments"] != 0 {
		t.Error("a customer finds a comment of a project they do not see")
	}
	expect(t, a.send(mia, "DELETE", fmt.Sprintf("/api/comments/%d", comment.ID), nil), 200)
	if find(mia, "q=quuxomat").Counts["comments"] != 0 {
		t.Error("a deleted comment is found")
	}

	// The description is searched too, in the search and in the issue list.
	one := a.send(mia, "POST", "/api/issues", map[string]any{"projectId": a.count(`SELECT id FROM projects WHERE key='WEB'`), "title": "Plain title", "description": "Step one.\n\nThen the frobnicator stops."})
	expect(t, one, 201)
	got := find(mia, "q=frobnic")
	if len(got.Issues) != 1 || got.Issues[0].Title != "Plain title" || got.Snippets[got.Issues[0].ID] != "Step one. Then the frobnicator stops." {
		t.Errorf("by description: %+v %v", got.Issues, got.Snippets)
	}
	var list issueList
	a.get(mia, "/api/issues?q=frobnicator").into(t, &list)
	if list.Total != 1 {
		t.Errorf("the list finds %d", list.Total)
	}
	expect(t, a.get(mia, "/api/issues?q=%22%25%2A"), 200)
	expect(t, a.get(mia, "/api/search?q=%22%25%2A"), 200)

	// The index holds what the tables hold.
	for _, table := range []string{"issue_fts", "comment_fts"} {
		if _, err := a.store.db.Exec(`INSERT INTO ` + table + `(` + table + `, rank) VALUES('integrity-check', 1)`); err != nil {
			t.Errorf("%s is out of step: %v", table, err)
		}
	}
	start := time.Now()
	find(mia, "kind=comments&q=the")
	if d := time.Since(start); d > 150*time.Millisecond {
		t.Errorf("search over comments took %v", d)
	}
}
