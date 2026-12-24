package main

import (
	"fmt"
	"strings"
	"testing"
)

type duplicatesAnswer struct{ Items []IssueRow }

// The eight near-duplicates of the seed ("URGENT <title>", "<title> - again" ...) get their original as
// the first suggestion.
func TestTriageSuggestionFindsSeededDuplicates(t *testing.T) {
	a := newApp(t, 600)
	ada := a.admin()
	rows, err := a.store.db.Query(`SELECT i.id,i.title,i.project FROM issues i WHERE i.triaged_at='' AND i.deleted_at='' ORDER BY i.id`)
	if err != nil {
		t.Fatal(err)
	}
	type waiting struct {
		id, project int64
		title       string
	}
	var queue []waiting
	for rows.Next() {
		var w waiting
		if err = rows.Scan(&w.id, &w.title, &w.project); err != nil {
			t.Fatal(err)
		}
		queue = append(queue, w)
	}
	rows.Close()
	found := 0
	for _, w := range queue {
		original := ""
		switch {
		case strings.HasPrefix(w.title, "URGENT "):
			original = strings.TrimPrefix(w.title, "URGENT ")
		case strings.HasSuffix(w.title, " - again"):
			original = strings.TrimSuffix(w.title, " - again")
		case strings.HasPrefix(w.title, "Same as '"):
			original = strings.TrimSuffix(strings.TrimPrefix(w.title, "Same as '"), "'?")
		case w.title[:1] == strings.ToLower(w.title[:1]):
			original = strings.ToUpper(w.title[:1]) + w.title[1:]
		}
		if original == "" || a.count(`SELECT count(*) FROM issues WHERE project=? AND title=? AND triaged_at<>'' AND deleted_at=''`, w.project, original) == 0 {
			continue
		}
		found++
		r := a.get(ada, fmt.Sprintf("/api/issues/%d/duplicates", w.id))
		expect(t, r, 200)
		var got duplicatesAnswer
		r.into(t, &got)
		if len(got.Items) == 0 || len(got.Items) > maxSuggestions || got.Items[0].Title != original {
			t.Errorf("%q: first suggestion is not %q: %+v", w.title, original, got.Items)
		}
	}
	if found != 8 {
		t.Errorf("%d near-duplicates in the seed's queue, want 8", found)
	}
}

func TestRankTitles(t *testing.T) {
	titles := map[int64]string{1: "Add a button to the page", 2: "Add a filter to the page", 3: "Checkout crashes", 4: "Checkout crashes on the courier page", 5: "Checkout crashes", 6: "Add the thing"}
	got := rankTitles("URGENT: checkout crashes!", titles)
	if len(got) != 3 || got[0] != 5 || got[1] != 3 || got[2] != 4 {
		t.Errorf("rare words first, shortest title, then newest: %v", got)
	}
	if got = rankTitles("Zebra", titles); len(got) != 0 {
		t.Errorf("nothing shared: %v", got)
	}
}

func TestTriageQueueScope(t *testing.T) {
	a := newApp(t, 600)
	queue := func(token string) TriageQueue {
		t.Helper()
		r := a.get(token, "/api/triage")
		expect(t, r, 200)
		var q TriageQueue
		r.into(t, &q)
		return q
	}
	mia := a.member()
	q := queue(mia)
	if q.Total == 0 || len(q.Items) != q.Total {
		t.Fatalf("mia: %d of %d", len(q.Items), q.Total)
	}
	last := ""
	for _, item := range q.Items {
		if a.count(`SELECT count(*) FROM issues i WHERE i.id=? AND i.triaged_at='' AND i.deleted_at='' AND (i.project IN (SELECT project FROM project_members WHERE user=?) OR i.project IN (SELECT id FROM projects WHERE lead=?))`, item.ID, a.userID("mia@northwind.test"), a.userID("mia@northwind.test")) != 1 {
			t.Errorf("%s is not waiting in a project of Mia's", item.Key)
		}
		if string(item.CreatedAt) < last || item.ReporterName == "" {
			t.Errorf("%s: oldest first, with its reporter", item.Key)
		}
		last = string(item.CreatedAt)
	}
	var changes struct{ Untriaged int }
	a.get(mia, "/api/changes").into(t, &changes)
	if changes.Untriaged != q.Total {
		t.Errorf("the navigation says %d, the queue has %d", changes.Untriaged, q.Total)
	}

	// An accepted issue leaves the queue and counts as handled today, for the person who did it only.
	expect(t, a.send(mia, "POST", fmt.Sprintf("/api/issues/%d/triage", q.Items[0].ID), map[string]any{"action": "accept"}), 200)
	after := queue(mia)
	if after.Total != q.Total-1 || after.HandledToday != q.HandledToday+1 || after.Items[0].ID == q.Items[0].ID {
		t.Errorf("after an accept: %d waiting, %d handled", after.Total, after.HandledToday)
	}

	// Who may not edit issues has no queue, and no number in the navigation.
	gus, vera := a.login("gus@fjordbank.test", "tracker-guest-1"), a.viewer()
	for _, token := range []string{gus, vera} {
		expect(t, a.get(token, "/api/triage"), 403)
		expect(t, a.get(token, fmt.Sprintf("/api/issues/%d/duplicates", q.Items[1].ID)), 403)
		a.get(token, "/api/changes").into(t, &changes)
		if changes.Untriaged != 0 {
			t.Error("a number for someone who may not triage")
		}
	}
	expect(t, a.get("", "/api/triage"), 401)
	expect(t, a.get(mia, "/api/issues/999999/duplicates"), 404)
	expect(t, queueOf(a, a.lead()), 200)
}

func queueOf(a *app, token string) reply { return a.get(token, "/api/triage") }
