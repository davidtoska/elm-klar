package main

import (
	"net/url"
	"strconv"
	"strings"
	"testing"
)

type patternAnswer struct {
	Items  []patternOut `json:"items"`
	Capped bool         `json:"capped"`
}

func TestPatterns(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	expect(t, x.get("viewer", "/api/logs/patterns"), 403)
	expect(t, x.get("engineer", "/api/logs/patterns?q=colour:red"), 422)
	until := testNow.UnixMilli()
	span := "since=" + strconv.FormatInt(until-3600_000, 10) + "&until=" + strconv.FormatInt(until, 10)
	var all patternAnswer
	decodeBody(t, x.get("engineer", "/api/logs/patterns?"+span), &all)
	if len(all.Items) < 5 || len(all.Items) > patternTop || all.Capped {
		t.Fatalf("%d patterns, capped %v", len(all.Items), all.Capped)
	}
	// The counts are of every line once.
	var sum int64
	for i, p := range all.Items {
		sum += p.Count
		if i > 0 && p.Count > all.Items[i-1].Count {
			t.Fatalf("pattern %d is commoner than the one before it", i)
		}
		if strings.Contains(p.Text, "%d") || p.First > p.Last || p.Services < 1 || p.Sample.Ts != p.Last {
			t.Fatalf("pattern %+v", p)
		}
		n := x.scalar(`SELECT COUNT(*) FROM logs WHERE template_id=? AND ts>=? AND ts<?`, p.Pattern, until-3600_000, until)
		if n != p.Count {
			t.Fatalf("%s: %d, the table has %d", p.Text, p.Count, n)
		}
	}
	if n := x.scalar(`SELECT COUNT(*) FROM logs WHERE ts>=? AND ts<?`, until-3600_000, until); n != sum {
		t.Fatalf("the patterns hold %d lines of %d", sum, n)
	}
	// The pattern as a filter finds its lines; one that does not exist is refused.
	p := all.Items[0]
	w := x.get("engineer", "/api/logs?limit=1&"+span+"&rule="+url.QueryEscape(ruleJSON("all", condJSON("pattern", "is", p.Pattern))))
	expect(t, w, 200)
	if got := int64(asMap(t, w)["total"].(float64)); got != p.Count {
		t.Fatalf("the list has %d lines of the pattern, want %d", got, p.Count)
	}
	expect(t, x.get("engineer", "/api/logs?rule="+url.QueryEscape(ruleJSON("all", condJSON("pattern", "is", "999")))), 422)
	// The list's filter holds for the patterns.
	var errs patternAnswer
	decodeBody(t, x.get("engineer", "/api/logs/patterns?"+span+"&q=level:error"), &errs)
	for _, p := range errs.Items {
		if p.Level != "error" && p.Level != "fatal" {
			t.Fatalf("%s is %s", p.Text, p.Level)
		}
	}
}
