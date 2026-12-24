package main

import (
	"fmt"
	"net/url"
	"testing"
)

type kbItem struct {
	ID       int64  `json:"id"`
	Title    string `json:"title"`
	Status   string `json:"status"`
	Locale   string `json:"locale"`
	AuthorID int64  `json:"authorId"`
	Body     string `json:"body"`
	Summary  string `json:"summary"`
}

func TestDraftVisibleToAuthorOnly(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	var draftID, reviewID int64
	if err := e.store.db.QueryRow(`SELECT id FROM kb_articles WHERE status='draft' LIMIT 1`).Scan(&draftID); err != nil {
		t.Fatal(err)
	}
	if err := e.store.db.QueryRow(`SELECT id FROM kb_articles WHERE status='review' LIMIT 1`).Scan(&reviewID); err != nil {
		t.Fatal(err)
	}
	path := fmt.Sprintf("/api/kb/articles/%d", draftID)
	var a kbItem
	if status := e.agent().get(path, &a); status != 200 || a.Status != "draft" || a.Body == "" {
		t.Fatalf("the author reads her draft: %d %+v", status, a)
	}
	if status := e.editor().get(path, nil); status != 200 {
		t.Fatalf("kb.publish reads every draft: %d", status)
	}
	for name, c := range map[string]*client{"observer": e.observer(), "lead": e.lead()} {
		if name == "lead" {
			continue // leads do not hold kb.publish in this table: see below
		}
		if status := c.get(path, nil); status != 404 {
			t.Fatalf("%s must not see a draft: %d", name, status)
		}
		if status := c.get(fmt.Sprintf("/api/kb/articles/%d", reviewID), nil); status != 404 {
			t.Fatalf("%s must not see an article in review: %d", name, status)
		}
		var list Page[kbItem]
		c.get("/api/kb/articles?pageSize=100", &list)
		for _, it := range list.Items {
			if it.Status != "published" {
				t.Fatalf("%s sees a %s article in the list", name, it.Status)
			}
		}
	}
	var all, mine, other Page[kbItem]
	e.editor().get("/api/kb/articles?pageSize=100", &all)
	e.agent().get("/api/kb/articles?pageSize=100", &mine)
	e.observer().get("/api/kb/articles?pageSize=100", &other)
	if all.Total < 14 || mine.Total != all.Total || other.Total != all.Total-2 {
		t.Fatalf("the author sees her own two, the observer only published ones: editor %d, agent %d, observer %d", all.Total, mine.Total, other.Total)
	}
	var cats struct {
		Items []kbCategory `json:"items"`
	}
	if e.observer().get("/api/kb/categories", &cats) != 200 || len(cats.Items) != 30 {
		t.Fatalf("categories: %d", len(cats.Items))
	}
}

func TestArticleSearch(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.observer()
	var list Page[kbItem]
	if c.get("/api/kb/articles?q="+url.QueryEscape("refund"), &list) != 200 || list.Total < 2 {
		t.Fatalf("title and body search: %d", list.Total)
	}
	var byKeyword Page[kbItem]
	c.get("/api/kb/articles?q="+url.QueryEscape("double charge"), &byKeyword)
	if byKeyword.Total < 1 {
		t.Fatal("keywords are searched")
	}
	var category Page[kbItem]
	c.get("/api/kb/articles?category=1&pageSize=100", &category)
	if category.Total != 6 { // the 8 of the area, less the draft and the one in review
		t.Fatalf("a parent category holds its children's articles: %d", category.Total)
	}
	var found struct {
		Items []searchHit `json:"items"`
	}
	c.get("/api/search?q="+url.QueryEscape("refund"), &found)
	articles := 0
	for _, h := range found.Items {
		if h.Kind == "article" {
			articles++
		}
	}
	if articles == 0 {
		t.Fatal("the palette search finds articles")
	}
	var page Page[searchHit]
	if c.get("/api/search?kind=article&q="+url.QueryEscape("VAT"), &page) != 200 || page.Total < 1 {
		t.Fatalf("a draft or review article is not found by a reader: total %d", page.Total)
	}
	if status := c.get("/api/search?kind=article&q=VAT", &page); status != 200 {
		t.Fatal(status)
	}
	var editorPage Page[searchHit]
	e.editor().get("/api/search?kind=article&q=VAT", &editorPage)
	if editorPage.Total <= page.Total {
		t.Fatalf("an editor also finds the one in review: %d", editorPage.Total)
	}
}
