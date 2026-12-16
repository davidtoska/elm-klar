package main

import (
	"strings"
	"testing"
)

func TestSearchRanksExactKeyFirst(t *testing.T) {
	a := newApp(t, 200)
	token := a.admin()
	var list issueList
	a.get(token, "/api/issues?pageSize=5").into(t, &list)
	want := list.Items[len(list.Items)-1].Key
	var found struct {
		Issues []IssueRow
		People []UserRow
		Counts map[string]int
	}
	r := a.get(token, "/api/search?q="+strings.ToLower(want))
	expect(t, r, 200)
	r.into(t, &found)
	if len(found.Issues) == 0 || found.Issues[0].Key != want {
		t.Fatalf("exact key %s not first: %.300s", want, r.Raw)
	}
	r = a.get(token, "/api/search?q=ada&kind=people")
	expect(t, r, 200)
	r.into(t, &found)
	if len(found.People) == 0 || found.Counts["people"] == 0 {
		t.Fatalf("people for ada: %.300s", r.Raw)
	}
	expect(t, a.get(token, "/api/search?q=ada&kind=nope"), 422)
}

func TestSearchRespectsVisibility(t *testing.T) {
	a := newApp(t, 200)
	gus := a.login("gus@fjordbank.test", "tracker-guest-1")
	var key string
	if err := a.store.db.QueryRow(`SELECT p.key||'-'||i.number FROM issues i JOIN projects p ON p.id=i.project WHERE p.key='SUP' AND i.reporter<>(SELECT id FROM users WHERE email='gus@fjordbank.test') LIMIT 1`).Scan(&key); err != nil {
		t.Fatal(err)
	}
	r := a.get(gus, "/api/search?q="+key)
	expect(t, r, 200)
	if strings.Contains(string(r.Raw), `"key":"`+key+`"`) {
		t.Errorf("a guest finds another's request: %.200s", r.Raw)
	}
	r = a.get(gus, "/api/search?q=ada")
	var found struct{ People []UserRow }
	r.into(t, &found)
	if len(found.People) != 0 {
		t.Errorf("a guest finds people: %.200s", r.Raw)
	}
}

func TestCurrentProjectFallback(t *testing.T) {
	a := newApp(t, 200)
	token := a.member()
	var s struct{ CurrentProject *string }
	a.get(token, "/api/session").into(t, &s)
	if s.CurrentProject == nil {
		t.Fatal("a member has a current project by fallback")
	}
	fallback := *s.CurrentProject
	// A project the person cannot see is refused; one they can is stored and answered.
	expect(t, a.send(token, "PUT", "/api/session/project", map[string]any{"project": "NOPE"}), 422)
	var other string
	if err := a.store.db.QueryRow(`SELECT key FROM projects WHERE archived=0 AND visibility='workspace' AND key<>? ORDER BY key DESC LIMIT 1`, fallback).Scan(&other); err != nil {
		t.Fatal(err)
	}
	r := a.send(token, "PUT", "/api/session/project", map[string]any{"project": other})
	expect(t, r, 200)
	r.into(t, &s)
	if s.CurrentProject == nil || *s.CurrentProject != other {
		t.Fatalf("stored %s, answered %v", other, s.CurrentProject)
	}
	// Archiving it falls back again.
	if _, err := a.store.db.Exec(`UPDATE projects SET archived=1 WHERE key=?`, other); err != nil {
		t.Fatal(err)
	}
	a.get(token, "/api/session").into(t, &s)
	if s.CurrentProject != nil && *s.CurrentProject == other {
		t.Fatalf("archived project %s is still current", other)
	}
}
