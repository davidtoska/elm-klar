package main

import (
	"encoding/json"
	"fmt"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

// Price lists (H37).

const standardList = "harbor-pricelist-standard"

func priceDraft(t *testing.T, s *Store, who, list string, days int) Record {
	t.Helper()
	out, e := s.execute(actor(who), "price-changes", "", Command{ID: newID("test-price"), Action: "create", Fields: fields("list", list, "validFrom", clock().AddDate(0, 0, days).Format("2006-01-02"))})
	if e != nil {
		t.Fatal(e)
	}
	return record(t, s, out.Record)
}

func linesOf(t *testing.T, s *Store, list, change string, changed bool) []priceLine {
	t.Helper()
	l := record(t, s, list)
	out, e := priceLines(s.db, "harbor", list, str(l.Data, "currency"), change, "", changed, 1000)
	if e != nil || (!changed && len(out) == 0) {
		t.Fatal(len(out), e)
	}
	return out
}

func pricesJSON(pairs ...any) string {
	rows := []Object{}
	for i := 0; i < len(pairs); i += 2 {
		rows = append(rows, Object{"product": pairs[i], "price": pairs[i+1]})
	}
	raw, _ := json.Marshal(rows)
	return string(raw)
}

func TestSetPricesBelowCostRefused(t *testing.T) {
	s, _ := testStore(t)
	draft := priceDraft(t, s, "lin", standardList, 3)
	all := linesOf(t, s, standardList, "", false)
	a, b := all[0], all[1]
	e := tryCommand(s, "lin", draft, "set-prices", fields("lines", pricesJSON(a.Product, a.Price+1000, b.Product, b.Cost-1)))
	p, ok := e.(*Problem)
	if !ok || p.Status != 422 || !strings.HasPrefix(inLanguage(p.Fields["lines.2.price"], "en"), "Below cost") || len(p.Fields) != 1 {
		t.Fatalf("%#v", e)
	}
	if n := len(linesOf(t, s, standardList, draft.ID, true)); n != 0 {
		t.Fatalf("a refused save wrote %d prices", n)
	}
	draft = command(t, s, "lin", draft, "set-prices", fields("lines", pricesJSON(a.Product, a.Price+1000, b.Product, b.Price)))
	if got := linesOf(t, s, standardList, draft.ID, true); len(got) != 1 || got[0].Next != a.Price+1000 || num(draft.Data, "changed") != 1 {
		t.Fatalf("a price as today's is no change: %+v", got)
	}
	draft = command(t, s, "lin", draft, "set-prices", fields("lines", pricesJSON(a.Product, a.Price)))
	if num(draft.Data, "changed") != 0 {
		t.Fatal("today's price takes the change back")
	}
	mustError(t, tryCommand(s, "lin", draft, "request-approval", nil), "validation")
	mustError(t, tryCommand(s, "lin", draft, "set-prices", fields("lines", pricesJSON(a.Product, 0))), "validation")
	mustError(t, tryCommand(s, "lin", draft, "set-prices", fields("lines", pricesJSON("harbor-supplier-north", 100))), "validation")
	for _, who := range []string{"morgan", "sam", "ellis", "drew", "riley", "priya"} {
		_, e := s.execute(actor(who), "price-changes", "", Command{ID: newID("test-price"), Action: "create", Fields: fields("list", standardList, "validFrom", clock().AddDate(0, 0, 3).Format("2006-01-02"))})
		mustError(t, e, "forbidden")
	}
	_, e = s.execute(actor("lin"), "price-changes", "", Command{ID: newID("test-price"), Action: "create", Fields: fields("list", standardList, "validFrom", todayString())})
	mustError(t, e, "validation")
}

func TestAdjustWritesDraftVersion(t *testing.T) {
	s, _ := testStore(t)
	draft := priceDraft(t, s, "lin", standardList, 3)
	tabs, e := priceTabs(s.db, "harbor", standardList, draft.ID)
	if e != nil || len(tabs) < 2 {
		t.Fatal(len(tabs), e)
	}
	category := tabs[0].(Object)
	draft = command(t, s, "lin", draft, "adjust", fields("category", str(category, "id"), "mode", "percent", "value", "400", "rounding", "5"))
	lines := linesOf(t, s, standardList, draft.ID, true)
	if len(lines) == 0 || len(lines) > category["products"].(int) {
		t.Fatalf("%d changed of %v", len(lines), category["products"])
	}
	for _, l := range lines {
		if l.CategoryEN != str(category, "nameEn") || l.Next%500 != 0 || l.Next < l.Price*102/100 || l.Next > l.Price*106/100+500 {
			t.Fatalf("%+v", l)
		}
		if p, _, _ := resolvePrice(s.db, "harbor", standardList, l.Product, todayString()); p.Price != l.Price {
			t.Fatal("a draft changed the price of today")
		}
	}
	// A second adjustment goes on from the draft, and below cost it writes nothing.
	first := lines[0]
	draft = command(t, s, "lin", draft, "adjust", fields("category", str(category, "id"), "mode", "amount", "value", "10000", "rounding", "none"))
	if again := linesOf(t, s, standardList, draft.ID, true); again[0].Next != first.Next+10000 {
		t.Fatalf("%d after %d", again[0].Next, first.Next)
	}
	mustError(t, tryCommand(s, "lin", draft, "adjust", fields("mode", "percent", "value", "-9000", "rounding", "none")), "validation")
	mustError(t, tryCommand(s, "lin", draft, "adjust", fields("mode", "percent", "value", "0", "rounding", "7")), "validation")
	if again := linesOf(t, s, standardList, draft.ID, true); again[0].Next != first.Next+10000 {
		t.Fatal("a refused adjustment wrote prices")
	}
}

// cheaper lowers one well-priced product by percent, and gives it with its new price.
func cheaper(t *testing.T, s *Store, percent int64) (priceLine, int64) {
	t.Helper()
	for _, l := range linesOf(t, s, standardList, "", false) {
		if next := l.Price * (100 - percent) / 100; next > l.Cost*115/100 {
			return l, next
		}
	}
	t.Fatal("no product with that margin")
	return priceLine{}, 0
}

func TestPriceDecreaseNeedsApproval(t *testing.T) {
	s, _ := testStore(t)
	small, price := cheaper(t, s, 5)
	draft := command(t, s, "lin", priceDraft(t, s, "lin", standardList, 3), "set-prices", fields("lines", pricesJSON(small.Product, price)))
	if r := command(t, s, "lin", draft, "request-approval", nil); r.Status != "approved" {
		t.Fatalf("5 %% down needs nobody: %s", r.Status)
	}
	large, price := cheaper(t, s, 12)
	draft = command(t, s, "lin", priceDraft(t, s, "lin", standardList, 3), "set-prices", fields("lines", pricesJSON(large.Product, price)))
	review := command(t, s, "lin", draft, "request-approval", nil)
	if review.Status != "in review" {
		t.Fatal(review.Status)
	}
	waiting := false
	for _, item := range workOf(t, s, "noor") {
		waiting = waiting || item.ID == review.ID && len(item.Actions) == 2
	}
	if !waiting {
		t.Fatal("not in Noor's work")
	}
	mustError(t, tryCommand(s, "lin", review, "approve", fields("reason", "x")), "forbidden")
	mustError(t, tryCommand(s, "taylor", review, "approve", fields("reason", "x")), "notASeat")
	mustError(t, tryCommand(s, "lin", review, "set-prices", fields("lines", pricesJSON(large.Product, price+100))), "transition")
	back := command(t, s, "noor", review, "reject", fields("reason", "Too much at once."))
	if back.Status != "draft" || str(back.Data, "reviewReason") == "" {
		t.Fatal(back.Status, back.Data)
	}
	review = command(t, s, "lin", back, "request-approval", nil)
	if r := command(t, s, "noor", review, "approve", fields("reason", "Agreed.")); r.Status != "approved" {
		t.Fatal(r.Status)
	}
	// Noor is the only commercial member: what she prepares herself nobody could approve.
	own := command(t, s, "noor", priceDraft(t, s, "noor", standardList, 3), "set-prices", fields("lines", pricesJSON(large.Product, price)))
	mustError(t, tryCommand(s, "noor", own, "request-approval", nil), "validation")
	if r := command(t, s, "noor", own, "withdraw", fields("reason", "Not now.")); r.Status != "withdrawn" {
		t.Fatal(r.Status)
	}
}

func TestPublishOnDate(t *testing.T) {
	s, _ := testStore(t)
	line, price := cheaper(t, s, 5)
	change := command(t, s, "lin", priceDraft(t, s, "lin", standardList, 3), "set-prices", fields("lines", pricesJSON(line.Product, price)))
	change = command(t, s, "lin", change, "request-approval", nil)
	quotes, e := recordsWhere(s.db, `org='harbor' AND kind='quotations' AND instr(data,?)>0`, line.Product)
	if e != nil {
		t.Fatal(e)
	}
	before := map[string]string{}
	for _, q := range quotes {
		before[q.ID] = encoded(q.Data)
	}
	if n, e := s.publishDuePrices(); n != 0 || e != nil {
		t.Fatal(n, e)
	}
	real := clock
	defer func() { clock = real }()
	clock = func() time.Time { return real().AddDate(0, 0, 3) }
	if n, e := s.publishDuePrices(); n != 1 || e != nil {
		t.Fatal(n, e)
	}
	if n, e := s.publishDuePrices(); n != 0 || e != nil {
		t.Fatal("published twice", n, e)
	}
	if got := record(t, s, change.ID); got.Status != "published" || str(got.Data, "publishedFrom") != todayString() {
		t.Fatal(got.Status, got.Data)
	}
	if p, ok, e := resolvePrice(s.db, "harbor", "", line.Product, todayString()); !ok || e != nil || p.Price != price {
		t.Fatal(p, ok, e)
	}
	if p, _, _ := resolvePrice(s.db, "harbor", "", line.Product, real().Format("2006-01-02")); p.Price != line.Price {
		t.Fatal("the price of three days ago changed")
	}
	if p := record(t, s, line.Product); num(p.Data, "price") != price {
		t.Fatal("the product keeps the old standard price")
	}
	for id, data := range before {
		if encoded(record(t, s, id).Data) != data {
			t.Fatalf("quotation %s changed", id)
		}
	}
}

func TestPriceRoutes(t *testing.T) {
	s, _ := testStore(t)
	server := httptest.NewServer(newServer(s, "../public", true))
	defer server.Close()
	change := priceDraft(t, s, "lin", "harbor-pricelist-partner", 3)
	for who, status := range map[string]int{"lin": 200, "noor": 200, "ellis": 200, "sam": 403, "jamie": 403, "riley": 403, "casey": 403, "drew": 403} {
		c := clientFor(t, server.URL, who, "harbor")
		at := fmt.Sprintf("%s/api/v1/scope/harbor/%s/", server.URL, who)
		for _, path := range []string{"price-lists", "price-lists/harbor-pricelist-partner", "price-changes/" + change.ID, "price-changes/" + change.ID + "/prices?changed=true"} {
			// An external contact is not told that a record outside the scope exists.
			if r := httpCall(t, c, "GET", at+path, nil); r.StatusCode != status && !(status == 403 && r.StatusCode == 404 && external(actor(who))) {
				t.Errorf("%s %s: %d, not %d %s", who, path, r.StatusCode, status, bodyText(t, r))
			}
		}
	}
	lin := clientFor(t, server.URL, "lin", "harbor")
	at := server.URL + "/api/v1/scope/harbor/lin/"
	if r := httpCall(t, lin, "GET", at+"price-lists/harbor-pricelist-partner/prices", nil); r.StatusCode != 422 {
		t.Fatal(r.StatusCode)
	}
	if r := httpCall(t, lin, "GET", at+"price-lists/"+change.ID+"/prices?category=x", nil); r.StatusCode != 404 {
		t.Fatal(r.StatusCode)
	}
	tabs, _ := priceTabs(s.db, "harbor", "harbor-pricelist-partner", "")
	r := httpCall(t, lin, "GET", at+"price-lists/harbor-pricelist-partner/prices?category="+str(tabs[0].(Object), "id"), nil)
	var out struct {
		Items    []priceLine
		Currency string
	}
	if e := json.NewDecoder(r.Body).Decode(&out); e != nil || out.Currency != "EUR" || len(out.Items) != tabs[0].(Object)["products"].(int) {
		t.Fatal(e, out.Currency, len(out.Items))
	}
	for _, l := range out.Items {
		if l.Cost <= 0 || l.Cost > l.Price*2 {
			t.Fatalf("a cost in euro beside a price in euro: %+v", l)
		}
	}
}
