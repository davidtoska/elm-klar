package main

import "testing"

func cond(field, op string, values ...string) Object {
	return Object{"type": "condition", "field": field, "operator": op, "values": values}
}

func group(combinator string, not bool, children ...Object) Object {
	return Object{"type": "group", "combinator": combinator, "not": not, "children": children}
}

func TestRuleEvaluatorOperators(t *testing.T) {
	facts := map[string]any{"total": 600000.0, "discount": 15.0, "segment": "Public", "underFloor": true, "note": ""}
	cases := []struct {
		name string
		rule Object
		want bool
	}{
		{"gt", cond("total", "gt", "500000"), true},
		{"gt equal is false", cond("discount", "gt", "15"), false},
		{"gte equal", cond("discount", "gte", "15"), true},
		{"lt", cond("discount", "lt", "15"), false},
		{"lte", cond("discount", "lte", "15"), true},
		{"is number", cond("discount", "is", "15"), true},
		{"isNot number", cond("discount", "isNot", "15"), false},
		{"between includes both ends", cond("discount", "between", "15", "20"), true},
		{"notBetween", cond("discount", "notBetween", "16", "20"), true},
		{"text is ignores case", cond("segment", "is", "public"), true},
		{"anyOf", cond("segment", "anyOf", "private", "PUBLIC"), true},
		{"noneOf", cond("segment", "noneOf", "private", "partner"), true},
		{"contains", cond("segment", "contains", "ubl"), true},
		{"empty text", cond("note", "empty"), true},
		{"notEmpty text", cond("segment", "notEmpty"), true},
		{"true", cond("underFloor", "true"), true},
		{"false", cond("underFloor", "false"), false},
		{"missing fact satisfies empty", cond("other", "empty"), true},
		{"missing fact fails gt", cond("other", "gt", "1"), false},
		{"missing fact satisfies isNot", cond("other", "isNot", "1"), true},
		{"empty group holds", group("all", false), true},
		{"all", group("all", false, cond("total", "gt", "1"), cond("discount", "gt", "99")), false},
		{"any", group("any", false, cond("total", "gt", "1"), cond("discount", "gt", "99")), true},
		{"not", group("any", true, cond("total", "gt", "1")), false},
	}
	for _, c := range cases {
		got, e := evalRule(c.rule, facts, seedToday)
		if e != nil || got != c.want {
			t.Errorf("%s: got %v %v, want %v", c.name, got, e, c.want)
		}
	}
	if _, e := evalRule(cond("total", "gt", "abc"), facts, seedToday); e == nil {
		t.Error("a number operand that is not a number is refused")
	}
	mustError(t, validateRule(cond("total", "startsWith", "x"), "quotation"), "validation")
	mustError(t, validateRule(group("all", false, cond("decrease", "gt", "1")), "quotation"), "validation")
	if e := validateRule(group("all", false, cond("total", "gt", "1")), "quotation"); e != nil {
		t.Errorf("a known operator on a known fact: %v", e)
	}
}

func TestPolicyFactsUnits(t *testing.T) {
	s, _ := testStore(t)
	q := draftQuote(t, s)
	facts, e := quotationFacts(s.db, q)
	if e != nil {
		t.Fatal(e)
	}
	if facts["total"] != float64(num(q.Data, "total"))/100 {
		t.Errorf("total is NOK major units: %v of %d", facts["total"], num(q.Data, "total"))
	}
	if facts["discount"] != 5.0 || facts["lines"] != 12.0 || facts["segment"] != "private" || facts["customerOnHold"] != false {
		t.Errorf("discount in percent, line count, segment, hold: %v", facts)
	}
	if m, _ := facts["margin"].(float64); m <= 0 || m >= 100 {
		t.Errorf("margin is a percent of net: %v", facts["margin"])
	}
	for _, f := range policyFacts {
		if f.Kind == "" || len(f.Targets) == 0 {
			t.Errorf("fact %s needs a kind and targets", f.ID)
		}
	}
}

func submitAs(t *testing.T, s *Store, q Record, discount int64) Record {
	t.Helper()
	lines := twelveLines(q)
	for i := range lines {
		lines[i].Discount = discount
	}
	out, e := setLines(s, "morgan", q, linesJSON(t, lines))
	if e != nil {
		t.Fatal(e)
	}
	return command(t, s, "morgan", record(t, s, out.Record), "submit", nil)
}

func TestPolicyAddsManagerStepOverDiscount(t *testing.T) {
	s, _ := testStore(t)
	q := submitAs(t, s, draftQuote(t, s), 500)
	if steps := objects(objectOf(q.Data, "approval"), "steps"); len(steps) != 1 || str(steps[0], "role") != "commercial" {
		t.Fatalf("5 %% discount: the commercial step only: %v", q.Data["approval"])
	}
	s2, _ := testStore(t)
	q = submitAs(t, s2, draftQuote(t, s2), 2000)
	steps := objects(objectOf(q.Data, "approval"), "steps")
	if len(steps) != 2 || str(steps[1], "role") != "manager" {
		t.Fatalf("20 %% discount: commercial then manager: %v", q.Data["approval"])
	}
	if seats := objects(steps[1], "seats"); len(seats) != 1 || str(seats[0], "name") != "Taylor" {
		t.Fatalf("the manager seat is Taylor: %v", seats)
	}
	// Taylor is not a seat of the first step; Noor decides it, then Taylor the second.
	_, e := s2.execute(actor("taylor"), "quotations", q.ID, Command{ID: newID("test"), Action: "approve", Revision: q.Revision, Fields: fields("reason", "Out of order.")})
	mustError(t, e, "notASeat")
	q = command(t, s2, "noor", q, "approve", fields("reason", "Commercial terms are right."))
	if q.Status != "in review" {
		t.Fatalf("one step is not enough: %s", q.Status)
	}
	_, e = s2.execute(actor("noor"), "quotations", q.ID, Command{ID: newID("test"), Action: "approve", Revision: q.Revision, Fields: fields("reason", "Again.")})
	mustError(t, e, "notASeat")
	q = command(t, s2, "taylor", q, "approve", fields("reason", "The discount is justified."))
	if q.Status != "approved" || str(q.Data, "approvedBy") != "taylor" {
		t.Fatalf("both steps approved: %s %v", q.Status, q.Data["approvedBy"])
	}
}

func TestPreparerIsNeverASeat(t *testing.T) {
	s, _ := testStore(t)
	q := draftQuote(t, s)
	steps, e := approvalSteps(s.db, q, seedToday)
	if e != nil || len(steps) == 0 || len(objects(steps[0], "seats")) != 1 {
		t.Fatalf("Noor is the commercial seat of Morgan's quotation: %v %v", steps, e)
	}
	q.CreatedBy = "noor"
	steps, _ = approvalSteps(s.db, q, seedToday)
	if len(objects(steps[0], "seats")) != 0 || noSeat(steps) == nil {
		t.Fatalf("the preparer is never a seat: %v", steps)
	}
	view, e := approvalView(s.db, q, seedToday)
	if e != nil || view["problem"] == "" {
		t.Fatalf("the workspace says why nobody can decide: %v %v", view, e)
	}
}

func TestApprovalLimitExcludesSeat(t *testing.T) {
	s, _ := testStore(t)
	if seats, e := seatsOf(s.db, "harbor", "commercial", 75_000_000, nil); e != nil || len(seats) != 1 {
		t.Fatalf("exactly the limit is allowed: %v %v", seats, e)
	}
	if seats, _ := seatsOf(s.db, "harbor", "commercial", 75_000_001, nil); len(seats) != 0 {
		t.Fatalf("over the limit Noor is no seat: %v", seats)
	}
	if seats, _ := seatsOf(s.db, "harbor", "manager", 75_000_001, nil); len(seats) != 1 {
		t.Fatalf("Taylor's limit is higher: %v", seats)
	}
}

func TestNoSeatIsRefusedAtSubmit(t *testing.T) {
	s, _ := testStore(t)
	q := draftQuote(t, s)
	if _, e := s.db.Exec(`UPDATE memberships SET active=0 WHERE org='harbor' AND actor='noor'`); e != nil {
		t.Fatal(e)
	}
	_, e := s.execute(actor("morgan"), "quotations", q.ID, Command{ID: newID("test"), Action: "submit", Revision: q.Revision})
	mustError(t, e, "validation")
	if p := e.(*Problem); p.Fields["approval"] == "" {
		t.Fatalf("the problem names the step: %v", p)
	}
	if after := record(t, s, q.ID); after.Status != "draft" {
		t.Fatalf("nothing was submitted: %s", after.Status)
	}
}
