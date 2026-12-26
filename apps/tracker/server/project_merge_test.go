package main

import (
	"slices"
	"testing"
)

func TestProjectChangesMerge(t *testing.T) {
	a := newApp(t, 100)
	ada, ivar := a.admin(), a.lead()
	read := func() ProjectDetail {
		var d ProjectDetail
		a.get(ada, "/api/projects/WEB").into(t, &d)
		return d
	}
	opened := read()
	expect(t, a.send(ivar, "PUT", "/api/projects/WEB", map[string]any{"description": "Ivar", "base": map[string]any{"description": opened.Description}}), 200)

	// Another field: both changes stay.
	expect(t, a.send(ada, "PUT", "/api/projects/WEB", map[string]any{"name": "Ada", "base": map[string]any{"name": opened.Name}}), 200)
	if d := read(); d.Name != "Ada" || d.Description != "Ivar" {
		t.Fatalf("%q %q", d.Name, d.Description)
	}

	// The same field: 409 with the project as it is, and nothing is written.
	r := a.send(ada, "PUT", "/api/projects/WEB", map[string]any{"name": "Second", "description": "Ada", "base": map[string]any{"name": "Ada", "description": opened.Description}})
	expect(t, r, 409)
	var p problemBody
	r.into(t, &p)
	if p.Code != "conflict" || p.Current == nil || !slices.Equal(p.ChangedFields, []string{"description"}) {
		t.Fatalf("%s", r.Raw)
	}
	if d := read(); d.Name != "Ada" || d.Description != "Ivar" {
		t.Fatalf("%q %q", d.Name, d.Description)
	}

	// Two people who want the same are not in conflict, and no lead is a value like another.
	expect(t, a.send(ada, "PUT", "/api/projects/WEB", map[string]any{"description": "Ivar", "base": map[string]any{"description": opened.Description}}), 200)
	expect(t, a.send(ada, "PUT", "/api/projects/WEB", map[string]any{"leadId": opened.LeadID, "base": map[string]any{"leadId": nil}}), 200)
	expect(t, a.send(ada, "PUT", "/api/projects/WEB", map[string]any{"leadId": 1, "base": map[string]any{"leadId": nil}}), 409)
	expect(t, a.send(ada, "PUT", "/api/projects/WEB", map[string]any{"leadId": nil, "base": map[string]any{"leadId": opened.LeadID}}), 200)
	expect(t, a.send(ada, "PUT", "/api/projects/WEB", map[string]any{"leadId": 1, "base": map[string]any{"leadId": opened.LeadID}}), 409)
}

func TestMembersAreAddedAndRemovedOneByOne(t *testing.T) {
	a := newApp(t, 100)
	ada := a.admin()
	members := func() []int64 {
		var d ProjectDetail
		a.get(ada, "/api/projects/WEB").into(t, &d)
		ids := []int64{}
		for _, m := range d.Members {
			ids = append(ids, m.ID)
		}
		slices.Sort(ids)
		return ids
	}
	before := members()
	var added []int64
	for id := int64(1); len(added) < 2; id++ {
		if !slices.Contains(before, id) && a.count(`SELECT count(*) FROM users WHERE id=? AND active=1`, id) == 1 {
			added = append(added, id)
		}
	}
	for _, id := range added {
		expect(t, a.send(ada, "PUT", "/api/projects/WEB/members", map[string]any{"add": []int64{id}}), 200)
	}
	want := append(slices.Clone(before), added...)
	slices.Sort(want)
	if got := members(); !slices.Equal(got, want) {
		t.Fatalf("%v, want %v", got, want)
	}
	for _, id := range added {
		expect(t, a.send(ada, "PUT", "/api/projects/WEB/members", map[string]any{"remove": []int64{id}}), 200)
	}
	if got := members(); !slices.Equal(got, before) {
		t.Fatalf("%v, want %v", got, before)
	}
	expect(t, a.send(ada, "PUT", "/api/projects/WEB/members", map[string]any{"add": []int64{99999}}), 422)
}
