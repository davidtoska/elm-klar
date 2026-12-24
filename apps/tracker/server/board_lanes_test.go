package main

import (
	"testing"
)

type lanesAnswer struct {
	Columns []BoardColumn
	Lanes   []BoardLane
}

// Every card of a column is in exactly one lane: the lane counts add up to the column's count, in
// both scopes, with and without a filter, also when some people share the lane "others".
func TestBoardLanesSumEqualsTotal(t *testing.T) {
	a := newApp(t, 300)
	mia := a.member()
	check := func(query string) lanesAnswer {
		t.Helper()
		r := a.get(mia, "/api/board?project=WEB&lanes=assignee"+query)
		expect(t, r, 200)
		var b lanesAnswer
		r.into(t, &b)
		seen := map[int64]bool{}
		for i, col := range b.Columns {
			sum := 0
			for _, lane := range b.Lanes {
				part := lane.Columns[i]
				if part.Key != col.Key || part.Count != part.More+len(part.Items) || len(part.Items) > laneCardCap {
					t.Errorf("%s lane %s column %s: %d cards, %d more, count %d", query, lane.Key, part.Key, len(part.Items), part.More, part.Count)
				}
				sum += part.Count
				for _, card := range part.Items {
					if seen[card.ID] || card.Status != col.Key {
						t.Errorf("%s: %s is in two lanes or in the wrong column", query, card.Key)
					}
					seen[card.ID] = true
				}
			}
			if sum != col.Count {
				t.Errorf("%s: the lanes of %s add up to %d, the column has %d", query, col.Key, sum, col.Count)
			}
		}
		return b
	}
	b := check("")
	if len(b.Lanes) < 3 || b.Lanes[0].Name != "Mia Dahl" {
		t.Fatalf("the caller's lane is first: %+v", b.Lanes)
	}
	check("&scope=all")
	check("&scope=all&q=the")
	if one := check("&assignee=me"); len(one.Lanes) != 1 {
		t.Errorf("one person, one lane: %d", len(one.Lanes))
	}

	// Without the parameter there are no lanes, and another division is refused.
	var plain map[string]any
	a.get(mia, "/api/board?project=WEB").into(t, &plain)
	if _, has := plain["lanes"]; has {
		t.Error("a board without lanes=assignee has no lanes")
	}
	expect(t, a.get(mia, "/api/board?project=WEB&lanes=epic"), 422)

	// Give every open card a person of its own: twelve lanes, the rest share one.
	if _, err := a.store.db.Exec(`UPDATE issues SET assignee=1+(id % (SELECT count(*) FROM users)) WHERE project=(SELECT id FROM projects WHERE key='WEB')`); err != nil {
		t.Fatal(err)
	}
	many := check("&scope=all")
	if len(many.Lanes) != maxBoardLanes+1 || many.Lanes[maxBoardLanes].Key != laneOthers {
		t.Errorf("%d lanes, want %d and the others", len(many.Lanes), maxBoardLanes)
	}
}
