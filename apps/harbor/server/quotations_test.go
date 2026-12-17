package main

import (
	"encoding/json"
	"fmt"
	"testing"
)

// draftQuote is the Beacon quotation prepared from the twelve-location request (5 % discount).
func draftQuote(t *testing.T, s *Store) Record {
	t.Helper()
	customer := record(t, s, "harbor-customer-beacon")
	command(t, s, "morgan", customer, "edit-site", fields("site", "site-12", "contact", "Ada, facilities", "access", "Weekdays 09:00–16:00"))
	return command(t, s, "morgan", record(t, s, "harbor-request-beacon"), "quote", fields("discount", "500"))
}

func linesJSON(t *testing.T, lines []lineInput) string {
	t.Helper()
	b, e := json.Marshal(lines)
	if e != nil {
		t.Fatal(e)
	}
	return string(b)
}

func twelveLines(q Record) []lineInput {
	out := []lineInput{}
	for _, l := range objects(q.Data, "lines") {
		out = append(out, lineInput{ID: str(l, "id"), Product: str(l, "product"), Site: str(l, "site"), Quantity: num(l, "quantity"), Price: num(l, "price"), Discount: num(l, "discount")})
	}
	return out
}

func setLines(s *Store, who string, q Record, body string) (Outcome, error) {
	return s.execute(actor(who), "quotations", q.ID, Command{ID: newID("test"), Action: "set-lines", Revision: q.Revision, Fields: fields("lines", body)})
}

func TestPriceResolutionByListAndDate(t *testing.T) {
	s, _ := testStore(t)
	dock := "harbor-product-dock"
	public := "harbor-pricelist-public"
	if _, e := s.db.Exec(`INSERT INTO prices(org,list,product,price,currency,valid_from) VALUES('harbor',?,?,?,?,?)`, public, dock, 180000, "NOK", "2026-10-01"); e != nil {
		t.Fatal(e)
	}
	if _, e := s.db.Exec(`INSERT INTO prices(org,list,product,price,currency,valid_from) VALUES('harbor',?,?,?,?,?)`, public, dock, 170000, "NOK", "2027-02-01"); e != nil {
		t.Fatal(e)
	}
	p, ok, e := resolvePrice(s.db, "harbor", public, dock, "2026-12-01")
	if e != nil || !ok || p.Price != 180000 || p.List != "Public sector" || p.ValidFrom != "2026-10-01" {
		t.Fatalf("the public list at 1 Dec: %+v %v %v", p, ok, e)
	}
	if p, _, _ = resolvePrice(s.db, "harbor", public, dock, "2027-03-01"); p.Price != 170000 {
		t.Fatalf("the later price applies from its date: %+v", p)
	}
	// A list without the product falls back to the standard list.
	if _, e := s.db.Exec(`DELETE FROM prices WHERE list=? AND product=?`, public, dock); e != nil {
		t.Fatal(e)
	}
	if p, ok, _ = resolvePrice(s.db, "harbor", public, dock, "2026-12-01"); !ok || p.Price != 200000 || p.List != "Standard" {
		t.Fatalf("standard fallback: %+v", p)
	}
	// set-lines copies the list's name onto a new line, and it stays.
	q := draftQuote(t, s)
	lines := twelveLines(q)
	lines = append(lines, lineInput{ID: "new-1", Product: dock, Site: "site-01", Quantity: 2, Discount: 0})
	out, e := setLines(s, "morgan", q, linesJSON(t, lines))
	if e != nil {
		t.Fatal(e)
	}
	saved := objects(record(t, s, out.Record).Data, "lines")
	last := saved[len(saved)-1]
	if str(last, "priceList") != "Standard" || num(last, "price") != 200000 || str(last, "id") == "new-1" {
		t.Fatalf("new line: %#v", last)
	}
}

func TestSetLinesReportsEveryBadLine(t *testing.T) {
	s, _ := testStore(t)
	q := draftQuote(t, s)
	lines := twelveLines(q)
	lines[0].Quantity = 0
	lines[1].Price = 100000 // under cost 133 000
	lines[2].Site = "site-99"
	lines[3].Due = "2020-01-01"
	_, e := setLines(s, "morgan", q, linesJSON(t, lines))
	mustError(t, e, "validation")
	got := e.(*Problem).Fields
	for _, k := range []string{"lines.1.quantity", "lines.2.price", "lines.3.site", "lines.4.due"} {
		if got[k] == "" {
			t.Errorf("missing %s in %v", k, got)
		}
	}
	if len(got) != 4 {
		t.Fatalf("exactly four problems: %v", got)
	}
	// Under cost + 8 % is accepted and becomes the fact underFloor.
	lines = twelveLines(q)
	lines[1].Price, lines[1].Discount = 140000, 0
	out, e := setLines(s, "morgan", q, linesJSON(t, lines))
	if e != nil {
		t.Fatal(e)
	}
	saved := record(t, s, out.Record)
	if saved.Data["underFloor"] != true || len(objects(saved.Data, "underFloorLines")) != 1 {
		t.Fatalf("underFloor: %#v", saved.Data["underFloorLines"])
	}
}

func TestLineRoundingHalfAwayFromZero(t *testing.T) {
	for _, c := range []struct{ q, price, disc, want int64 }{
		{10, 200000, 500, 1900000},
		{1, 333, 5000, 167}, // 166,5 rounds up
		{3, 1, 1667, 2},     // 2,4999 rounds down
		{1, 1, 5000, 1},     // 0,5 rounds away from zero
	} {
		if got := lineNet(c.q, c.price, c.disc); got != c.want {
			t.Errorf("lineNet(%d,%d,%d) = %d, want %d", c.q, c.price, c.disc, got, c.want)
		}
	}
	if roundHalfAway(-5, 10) != -1 || roundHalfAway(-4, 10) != 0 || roundHalfAway(15, 10) != 2 {
		t.Fatal("negative and positive halves round away from zero")
	}
}

func TestVatPerRateGroup(t *testing.T) {
	lines := []Object{{"net": int64(3), "vatBp": int64(2500)}, {"net": int64(3), "vatBp": int64(2500)}, {"net": int64(1000), "vatBp": int64(1500)}, {"net": int64(50), "vatBp": int64(0)}}
	groups := vatByRate(lines)
	// 6 x 25 % = 1,5 -> 2 once per group, not 1 + 1 per line.
	want := []vatGroup{{2500, 6, 2}, {1500, 1000, 150}, {0, 50, 0}}
	if fmt.Sprint(groups) != fmt.Sprint(want) {
		t.Fatalf("groups %v, want %v", groups, want)
	}
	s, _ := testStore(t)
	q := draftQuote(t, s)
	view, e := quotationView(s.db, "harbor", q, seedToday)
	if e != nil {
		t.Fatal(e)
	}
	if view["net"] != int64(22800000) || view["vatTotal"] != int64(5700000) || view["gross"] != int64(28500000) {
		t.Fatalf("flagship net %v vat %v gross %v", view["net"], view["vatTotal"], view["gross"])
	}
	if margin := view["margin"].(int64); margin*1000/view["net"].(int64) != 300 {
		t.Fatalf("flagship margin 30,0 %%: %d", margin)
	}
}

func TestDiscontinuedProductRefusedOnLine(t *testing.T) {
	s, _ := testStore(t)
	q := draftQuote(t, s)
	var gone string
	if e := s.db.QueryRow(`SELECT id FROM records WHERE org='harbor' AND kind='products' AND status='discontinued' LIMIT 1`).Scan(&gone); e != nil {
		t.Fatal(e)
	}
	lines := twelveLines(q)
	lines = append(lines, lineInput{ID: "new-1", Product: gone, Site: "site-01", Quantity: 1, Price: 9_999_999})
	_, e := setLines(s, "morgan", q, linesJSON(t, lines))
	mustError(t, e, "validation")
	if e.(*Problem).Fields["lines.13.product"] == "" {
		t.Fatalf("the discontinued product lands on line 13: %v", e.(*Problem).Fields)
	}
}

func TestApprovedQuotationEditReturnsToDraft(t *testing.T) {
	s, _ := testStore(t)
	q := draftQuote(t, s)
	q = command(t, s, "morgan", q, "submit", nil)
	q = command(t, s, "noor", q, "approve", fields("reason", "Reviewed all twelve sites and exact price."))
	lines := twelveLines(q)
	lines[0].Quantity = 11
	out, e := setLines(s, "morgan", q, linesJSON(t, lines))
	if e != nil {
		t.Fatal(e)
	}
	q = record(t, s, out.Record)
	if q.Status != "draft" || str(q.Data, "approvedBy") != "" {
		t.Fatalf("an edit after approval returns to draft: %s %v", q.Status, q.Data["approvedBy"])
	}
	_, e = s.execute(actor("morgan"), "quotations", q.ID, Command{ID: newID("test"), Action: "send", Revision: q.Revision})
	if e == nil {
		t.Fatal("a draft cannot be sent")
	}
}

func TestAcceptedRevisionIsImmutable(t *testing.T) {
	s, _ := testStore(t)
	approvedOrder(t, s)
	var id string
	if e := s.db.QueryRow(`SELECT id FROM records WHERE org='harbor' AND kind='quotations' AND status='accepted' AND parent='harbor-request-beacon'`).Scan(&id); e != nil {
		t.Fatal(e)
	}
	q := record(t, s, id)
	for _, action := range []string{"set-lines", "edit-header", "new-revision"} {
		_, e := s.execute(actor("morgan"), "quotations", q.ID, Command{ID: newID("test"), Action: action, Revision: q.Revision, Fields: fields("lines", linesJSON(t, twelveLines(q)), "validUntil", "2027-02-01", "paymentTerms", "30")})
		mustError(t, e, "transition")
	}
	if after := record(t, s, id); after.Revision != q.Revision || lineTotal(objects(after.Data, "lines")) != 22800000 {
		t.Fatal("the accepted revision changed")
	}
	// A sent offer gets a new revision; the sent one is superseded and keeps its content.
	s2, _ := testStore(t)
	sent := draftQuote(t, s2)
	sent = command(t, s2, "morgan", sent, "submit", nil)
	sent = command(t, s2, "noor", sent, "approve", fields("reason", "Reviewed all twelve sites and exact price."))
	sent = command(t, s2, "morgan", sent, "send", nil)
	next := command(t, s2, "morgan", sent, "new-revision", nil)
	if next.ID == sent.ID || next.Status != "draft" || record(t, s2, sent.ID).Status != "superseded" || str(next.Data, "previous") != sent.ID {
		t.Fatalf("new revision: %s %s", next.ID, next.Status)
	}
}

func TestQuotationListMarginOnlyWithMarginRead(t *testing.T) {
	s, _ := testStore(t)
	q := draftQuote(t, s)
	rows, e := quotationRows(s.db, actor("morgan"), []any{Row{ID: q.ID}})
	if e != nil {
		t.Fatal(e)
	}
	got := rows.([]any)[0].(quotationRow).MarginBp
	// The flagship: 30,0 %, the same number the workspace shows.
	if got == nil || *got != 3000 {
		t.Fatalf("sales reads the flagship margin: %v", got)
	}
	rows, _ = quotationRows(s.db, actor("sam"), []any{Row{ID: q.ID}})
	if rows.([]any)[0].(quotationRow).MarginBp != nil {
		t.Fatal("a warehouse operator has no margin.read")
	}
}

func TestRejectNeedsReasonCode(t *testing.T) {
	s, _ := testStore(t)
	q := command(t, s, "morgan", draftQuote(t, s), "submit", nil)
	try := func(who string, r Record, action string, f map[string]string) error {
		_, e := s.execute(actor(who), "quotations", r.ID, Command{ID: newID("test"), Action: action, Revision: r.Revision, Fields: f})
		return e
	}
	mustError(t, try("noor", q, "reject", fields("reason", "Prices too low.")), "validation")
	mustError(t, try("noor", q, "reject", fields("reasonCode", "weather", "reason", "Prices too low.")), "validation")
	if p, ok := try("noor", q, "reject", fields("reasonCode", "other", "reason", " ")).(*Problem); !ok || p.Fields["reason"] == "" {
		t.Fatalf("Other needs the text: %v", p)
	}
	rejected := command(t, s, "noor", q, "reject", fields("reasonCode", "price", "reason", "The discount is above the list."))
	if rejected.Status != "rejected" || str(rejected.Data, "lostReason") != "price" {
		t.Fatalf("rejected with its code: %s %v", rejected.Status, rejected.Data["lostReason"])
	}
	// Decline of a sent offer: the customer's contact (or sales) records it with a code.
	q = command(t, s, "morgan", rejected, "submit", nil)
	q = command(t, s, "noor", q, "approve", fields("reason", "Reviewed all twelve sites and exact price."))
	q = command(t, s, "morgan", q, "send", nil)
	mustError(t, try("riley", q, "decline", fields()), "validation")
	declined := command(t, s, "riley", q, "decline", fields("reasonCode", "chose competitor"))
	if declined.Status != "declined" || str(declined.Data, "lostReason") != "chose competitor" {
		t.Fatalf("declined with its code: %s %v", declined.Status, declined.Data["lostReason"])
	}
}

func TestQuotationListLostReason(t *testing.T) {
	s, _ := testStore(t)
	q := command(t, s, "morgan", draftQuote(t, s), "submit", nil)
	q = command(t, s, "noor", q, "reject", fields("reasonCode", "delivery date", "reason", "Too late for the site."))
	rows, e := quotationRows(s.db, actor("sam"), []any{Row{ID: q.ID}})
	if e != nil || rows.([]any)[0].(quotationRow).LostReason != "delivery date" {
		t.Fatalf("the lost reason of a rejected quotation: %v %v", rows, e)
	}
}

func TestRevisionsListAndSnapshot(t *testing.T) {
	s, _ := testStore(t)
	srv := &Server{store: s}
	q := draftQuote(t, s)
	q = command(t, s, "morgan", q, "submit", nil)
	list, e := srv.revisions(actor("noor"), "quotations", q.ID, "")
	if e != nil {
		t.Fatal(e)
	}
	items := list.(Object)["items"].([]RevisionEntry)
	if len(items) < 2 || items[len(items)-1].Revision != q.Revision || items[len(items)-1].Actor != "morgan" || items[len(items)-1].Status != "in review" {
		t.Fatalf("the revisions with actor and state: %+v", items)
	}
	one, e := srv.revisions(actor("noor"), "quotations", q.ID, fmt.Sprint(items[0].Revision))
	if e != nil || one.(Object)["record"].(Record).Status != "draft" {
		t.Fatalf("the first snapshot is the draft: %v %v", one, e)
	}
	if _, e := srv.revisions(actor("noor"), "quotations", q.ID, "999"); e == nil {
		t.Fatal("an unknown revision is 404")
	}
	if _, e := srv.revisions(actor("noor"), "orders", q.ID, ""); e == nil {
		t.Fatal("the kind must match")
	}
}
