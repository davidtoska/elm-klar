package main

import (
	"net/http/httptest"
	"testing"
)

// The recovery plan (H41).

type recoveryAnswer struct {
	Line    string `json:"line"`
	Margin  *int64 `json:"margin"`
	Missing []struct {
		ID    string `json:"id"`
		Short int64  `json:"short"`
		Due   string `json:"due"`
	} `json:"missing"`
	Options     []recoveryOption     `json:"options"`
	Suggestions []recoverySuggestion `json:"suggestions"`
	Change      string               `json:"change"`
	Status      string               `json:"changeStatus"`
	CanChange   bool                 `json:"canChange"`
	CanReview   bool                 `json:"canReview"`
	Approval    *struct {
		Current int `json:"current"`
		Steps   []struct {
			Seats     []Object `json:"seats"`
			Decisions []Object `json:"decisions"`
		} `json:"steps"`
	} `json:"approval"`
}

func recoveryOf(t *testing.T, base, who, order string) recoveryAnswer {
	t.Helper()
	var out recoveryAnswer
	if status := getJSON(t, clientFor(t, base, who, "harbor"), base+"/api/v1/scope/harbor/"+who+"/orders/"+order+"/recovery", &out); status != 200 {
		t.Fatalf("%s: %d", who, status)
	}
	return out
}

func (r recoveryAnswer) option(id string) recoveryOption {
	for _, o := range r.Options {
		if o.ID == id {
			return o
		}
	}
	return recoveryOption{}
}

func TestRecoveryOptions(t *testing.T) {
	s, _ := testStore(t)
	order := approvedOrder(t, s) // 120 docks, 80 reserved in Trondheim, 40 missing
	app := httptest.NewServer(newServer(s, "../public", true))
	defer app.Close()

	got := recoveryOf(t, app.URL, "morgan", order.ID)
	if len(got.Missing) == 0 || got.Line != got.Missing[0].ID || len(got.Options) != 4 {
		t.Fatalf("%+v", got)
	}
	short, due := got.Missing[0].Short, got.Missing[0].Due
	if o := got.option("transfer"); o.Possible {
		t.Fatalf("no other warehouse has docks: %+v", o)
	}
	wait := got.option("wait")
	if !wait.Possible || wait.Date <= todayString() || wait.Extra == nil || *wait.Extra != 0 || *wait.Margin != *got.Margin {
		t.Fatalf("wait %+v margin %v", wait, got.Margin)
	}

	// An offer of another supplier gives a day from its lead time and the cost above the cost price.
	asked := newRfq(t, s, "notes", "Quickly")
	answers(t, s, "lin", asked, "harbor-supplier-east", "130000", "NOK", deadline(0))
	supplier := record(t, s, "harbor-supplier-east")
	got = recoveryOf(t, app.URL, "morgan", order.ID)
	other := got.option("supplier")
	if other.SourceID == "harbor-supplier-east" {
		if want := workday(clock(), int(num(supplier.Data, "leadDays"))).Format("2006-01-02"); other.Date != want {
			t.Fatalf("supplier date %s, want %s", other.Date, want)
		}
	}
	if !other.Possible || *other.Margin != *got.Margin-*other.Extra {
		t.Fatalf("supplier %+v", other)
	}

	// Forty docks in Bergen make the transfer possible, on the day of the lane, at no extra cost.
	bergen := Record{ID: "harbor-bergen-docks", Org: "harbor", Kind: "stock", Title: "Bergen docks", Status: "available", Data: Object{"product": dock, "warehouse": "harbor-warehouse-1"}}
	if e := insertRecord(s.db, &bergen); e != nil {
		t.Fatal(e)
	}
	command(t, s, "jamie", bergen, "adjust", fields("difference", "39", "reason", "Found"))
	if recoveryOf(t, app.URL, "morgan", order.ID).option("transfer").Possible && short > 39 {
		t.Fatal("39 units do not cover 40")
	}
	command(t, s, "jamie", record(t, s, bergen.ID), "adjust", fields("difference", "11", "reason", "Found more"))
	got = recoveryOf(t, app.URL, "morgan", order.ID)
	days, _, e := laneDays(s.db, "harbor", "harbor-warehouse-1", "harbor-warehouse-0")
	if e != nil {
		t.Fatal(e)
	}
	transfer := got.option("transfer")
	if !transfer.Possible || transfer.SourceID != "harbor-warehouse-1" || transfer.Date != workday(clock(), days).Format("2006-01-02") || *transfer.Extra != 0 {
		t.Fatalf("transfer %+v", transfer)
	}
	for _, o := range got.Options {
		if o.Possible && (o.Change != (o.Date > due) || o.Late > 0 != o.Change) {
			t.Fatalf("%s: change and late units follow the promised day %s: %+v", o.ID, due, o)
		}
	}

	// Who may read it, and who sees money.
	if sam := recoveryOf(t, app.URL, "sam", order.ID); sam.Margin != nil || sam.option("wait").Extra != nil || sam.CanChange || sam.CanReview {
		t.Fatalf("the warehouse sees no margin and no buttons: %+v", sam)
	}
	for _, who := range []string{"riley", "casey"} {
		if status := getJSON(t, clientFor(t, app.URL, who, "harbor"), app.URL+"/api/v1/scope/harbor/"+who+"/orders/"+order.ID+"/recovery", &Object{}); status != 403 && status != 404 {
			t.Fatalf("%s: %d", who, status)
		}
	}

	// A proposed change shows its approvals step by step.
	later := workday(clock(), 40).Format("2006-01-02")
	change := command(t, s, "morgan", record(t, s, order.ID), "change", fields("line", got.Line, "quantity", "10", "due", later, "reason", "Wait for the supplier"))
	command(t, s, "noor", change, "commercial-review", fields("reason", "No extra cost"))
	got = recoveryOf(t, app.URL, "morgan", order.ID)
	if got.Change != change.ID || got.Status != "planning review" || got.Approval == nil || got.Approval.Current != 1 || len(got.Approval.Steps) != 3 {
		t.Fatalf("approval %+v", got.Approval)
	}
	if step := got.Approval.Steps[0]; len(step.Decisions) != 1 || str(step.Decisions[0], "actor") != "noor" {
		t.Fatalf("first step %+v", step)
	}
	for _, seat := range got.Approval.Steps[1].Seats {
		if str(seat, "actor") == "morgan" {
			t.Fatal("the proposer has no seat")
		}
	}
}

func TestWrongProposalCannotBeApplied(t *testing.T) {
	s, _ := testStore(t)
	order := approvedOrder(t, s)
	// A held batch is what the second suggestion wants to use.
	if n, e := countWhere(s.db, "harbor", "stock", func() (string, []any) { return `status='quarantined'`, nil }); e != nil || n == 0 {
		t.Fatalf("held batches %d %v", n, e)
	}
	app := httptest.NewServer(newServer(s, "../public", true))
	defer app.Close()
	got := recoveryOf(t, app.URL, "morgan", order.ID)
	if len(got.Suggestions) != 2 {
		t.Fatalf("%+v", got.Suggestions)
	}
	decide := func(who string, r Record, approved bool, reason string, list ...recoverySuggestion) error {
		out := []recoveryDecision{}
		for _, x := range list {
			out = append(out, recoveryDecision{x.ID, x.Revision, approved, reason})
		}
		return tryCommand(s, who, r, "review-recovery", fields("decisions", encoded(out)))
	}
	before := encoded(record(t, s, order.ID))
	for _, x := range got.Suggestions {
		mustError(t, decide("morgan", order, true, "Looks fine", x), "unsafeProposal")
	}
	fieldProblem(t, decide("morgan", order, false, " ", got.Suggestions[0]), "decisions")
	fieldProblem(t, decide("morgan", order, false, "None"), "decisions")
	stale := got.Suggestions[0]
	stale.Revision = "0.0"
	mustError(t, decide("morgan", order, false, "Old", stale), "outdatedEvidence")
	for _, who := range []string{"sam", "lin", "noor", "ellis", "riley", "casey"} {
		if decide(who, order, false, "No", got.Suggestions[0]) == nil {
			t.Fatalf("%s may not decide", who)
		}
	}
	// One yes among the no's stops them all.
	mixed := encoded([]recoveryDecision{{got.Suggestions[0].ID, got.Suggestions[0].Revision, false, "Discontinued"}, {got.Suggestions[1].ID, got.Suggestions[1].Revision, true, ""}})
	mustError(t, tryCommand(s, "morgan", order, "review-recovery", fields("decisions", mixed)), "unsafeProposal")
	if left := recoveryOf(t, app.URL, "morgan", order.ID).Suggestions; len(left) != 2 {
		t.Fatalf("a refused review stores nothing: %+v", left)
	}
	for i, who := range []string{"morgan", "alex"} {
		if e := decide(who, record(t, s, order.ID), false, "It cannot be delivered", got.Suggestions[i]); e != nil {
			t.Fatal(e)
		}
	}
	if left := recoveryOf(t, app.URL, "morgan", order.ID).Suggestions; len(left) != 0 {
		t.Fatalf("rejected suggestions stay away: %+v", left)
	}
	if encoded(record(t, s, order.ID)) != before {
		t.Fatal("the order changed")
	}
	rejected, e := recordsWhere(s.db, `org='harbor' AND kind='proposals' AND parent=?`, order.ID)
	if e != nil || len(rejected) != 2 || str(rejected[0].Data, "decision") != "It cannot be delivered" {
		t.Fatalf("%v %v", rejected, e)
	}
	for _, r := range rejected {
		if tryCommand(s, "morgan", r, "apply", fields("reason", "After all")) == nil {
			t.Fatal("a rejected suggestion cannot be applied")
		}
	}
}
