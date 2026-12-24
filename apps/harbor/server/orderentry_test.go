package main

import (
	"encoding/json"
	"strings"
	"testing"
)

// inputsOf are the lines of an order as the editor sends them.
func inputsOf(r Record) []lineInput {
	out := []lineInput{}
	for _, l := range objects(r.Data, "lines") {
		out = append(out, lineInput{ID: str(l, "id"), Product: str(l, "product"), Site: str(l, "site"), Quantity: num(l, "quantity"), Price: num(l, "price"), Discount: num(l, "discount"), Due: day(str(l, "due"))})
	}
	return out
}

func amendWith(t *testing.T, lines []lineInput) map[string]string {
	t.Helper()
	b, e := json.Marshal(lines)
	if e != nil {
		t.Fatal(e)
	}
	return fields("lines", string(b))
}

// draftOrder is an order of ten docks for Beacon, entered without a quotation.
func draftOrder(t *testing.T, s *Store, quantity int64) Record {
	t.Helper()
	command(t, s, "morgan", record(t, s, "harbor-customer-beacon"), "edit-site", fields("site", "site-12", "contact", "Ada, facilities", "access", "Weekdays 09:00–16:00"))
	out, e := s.execute(actor("morgan"), "orders", "", Command{ID: newID("test"), Action: "create", Fields: fields("customer", "harbor-customer-beacon", "due", deadline(20))})
	if e != nil {
		t.Fatal(e)
	}
	r := record(t, s, out.Record)
	if r.Status != "draft" || len(objects(r.Data, "lines")) != 0 {
		t.Fatalf("%s %v", r.Status, r.Data)
	}
	mustError(t, run(s, "morgan", r, "confirm", nil), "lines")
	return command(t, s, "morgan", r, "amend-lines", amendWith(t, []lineInput{{ID: "new-1", Product: "harbor-product-dock", Site: "site-01", Quantity: quantity}}))
}

func setLimit(t *testing.T, s *Store, limit int64) {
	t.Helper()
	if _, e := s.db.Exec(`UPDATE records SET data=json_set(data,'$.creditLimit',?) WHERE org='harbor' AND id='harbor-customer-beacon'`, limit); e != nil {
		t.Fatal(e)
	}
}

func reservedFor(t *testing.T, s *Store, order string) (n int64) {
	t.Helper()
	if e := s.db.QueryRow(`SELECT COALESCE(sum(quantity),0) FROM reservations WHERE order_id=?`, order).Scan(&n); e != nil {
		t.Fatal(e)
	}
	return
}

func TestConfirmOverCreditLimitHolds(t *testing.T) {
	s, _ := testStore(t)
	newServer(s, "../public", true)
	r := draftOrder(t, s, 10)
	if num(objects(r.Data, "lines")[0], "price") == 0 || reservedFor(t, s, r.ID) != 0 {
		t.Fatalf("the price comes from the list and a draft reserves nothing: %v", r.Data["lines"])
	}
	setLimit(t, s, 100)
	held := command(t, s, "morgan", r, "confirm", nil)
	var flags string
	if e := s.db.QueryRow(`SELECT flags FROM records WHERE id=?`, r.ID).Scan(&flags); e != nil {
		t.Fatal(e)
	}
	if held.Status != "on hold" || str(held.Data, "exception") != "credit" || !strings.Contains(flags, "exc:credit") || reservedFor(t, s, r.ID) != 0 {
		t.Fatalf("%s %v %q", held.Status, held.Data["exception"], flags)
	}
	item := itemFor(workOf(t, s, "priya"), r.ID)
	if item == nil || item.Why != "credit" || len(item.Actions) != 1 || item.Actions[0].ID != "release-credit" {
		t.Fatalf("finance has no work item: %+v", item)
	}
	// The accepted quotation meets the same rule, and a limit of 0 is no limit.
	quote := command(t, s, "morgan", record(t, s, "harbor-request-beacon"), "quote", fields("discount", "500"))
	quote = command(t, s, "morgan", quote, "submit", nil)
	quote = command(t, s, "noor", quote, "approve", because)
	order := command(t, s, "riley", command(t, s, "morgan", quote, "send", nil), "accept", because)
	if order.Kind != "orders" || order.Status != "on hold" || reservedFor(t, s, order.ID) != 0 {
		t.Fatalf("%s %s", order.Kind, order.Status)
	}
	setLimit(t, s, 0)
	if free := command(t, s, "morgan", draftOrder(t, s, 2), "confirm", nil); free.Status != "confirmed" {
		t.Fatal(free.Status)
	}
	// A customer on hold waits whatever the sum.
	if _, e := s.db.Exec(`UPDATE records SET status='on hold' WHERE id='harbor-customer-beacon'`); e != nil {
		t.Fatal(e)
	}
	again := command(t, s, "morgan", held, "copy", nil)
	if again = command(t, s, "morgan", again, "confirm", nil); again.Status != "on hold" {
		t.Fatal(again.Status)
	}
	if broken := checkInvariants(s.db); len(broken) > 0 {
		t.Fatal(broken)
	}
}

func TestReleaseCreditReserves(t *testing.T) {
	s, _ := testStore(t)
	setLimit(t, s, 100)
	held := command(t, s, "morgan", draftOrder(t, s, 10), "confirm", nil)
	for _, who := range []string{"morgan", "noor", "sam", "drew", "ellis"} {
		mustError(t, run(s, who, held, "release-credit", because), "forbidden")
	}
	if e := run(s, "priya", held, "release-credit", nil); e == nil {
		t.Fatal("released without a reason")
	}
	free := command(t, s, "priya", held, "release-credit", because)
	if free.Status != "confirmed" || str(free.Data, "exception") != "none" || reservedFor(t, s, free.ID) != 10 || str(objectOf(free.Data, "creditRelease"), "by") != "priya" {
		t.Fatalf("%s %v, %d reserved", free.Status, free.Data["exception"], reservedFor(t, s, free.ID))
	}
	// Another hold is not finance's to release.
	if _, e := s.db.Exec(`UPDATE records SET status='on hold', data=json_set(data,'$.exception','hold') WHERE id=?`, free.ID); e != nil {
		t.Fatal(e)
	}
	mustError(t, run(s, "priya", record(t, s, free.ID), "release-credit", because), "notOnCreditHold")
	if broken := checkInvariants(s.db); len(broken) > 0 {
		t.Fatal(broken)
	}
}

func TestAmendLinesRebalancesReservations(t *testing.T) {
	s, _ := testStore(t)
	order := command(t, s, "morgan", draftOrder(t, s, 10), "confirm", nil)
	if reservedFor(t, s, order.ID) != 10 {
		t.Fatal(reservedFor(t, s, order.ID))
	}
	lines := inputsOf(order)
	lines[0].Quantity = 4
	order = command(t, s, "morgan", order, "amend-lines", amendWith(t, lines))
	if order.Status != "confirmed" || reservedFor(t, s, order.ID) != 4 || num(order.Data, "total") != 4*lines[0].Price {
		t.Fatalf("%s, %d reserved, total %v", order.Status, reservedFor(t, s, order.ID), order.Data["total"])
	}
	lines[0].Quantity = 7
	lines = append(lines, lineInput{ID: "new-2", Product: "harbor-product-dock", Site: "site-02", Quantity: 3})
	order = command(t, s, "morgan", order, "amend-lines", amendWith(t, lines))
	if reservedFor(t, s, order.ID) != 10 || len(objects(order.Data, "lines")) != 2 {
		t.Fatalf("%d reserved", reservedFor(t, s, order.ID))
	}
	// An order has no approval behind it, so a deep discount is refused on its field.
	deep := inputsOf(order)
	deep[0].Discount = 2000
	fieldProblem(t, run(s, "morgan", order, "amend-lines", amendWith(t, deep)), "lines.1.discount")
	deep = inputsOf(order)
	deep[1].Price = deep[1].Price * 8 / 10
	fieldProblem(t, run(s, "morgan", order, "amend-lines", amendWith(t, deep)), "lines.2.price")
	for _, who := range []string{"noor", "alex", "taylor", "ellis"} {
		mustError(t, run(s, who, order, "amend-lines", amendWith(t, lines)), "forbidden")
	}
	// Grown over the limit it waits, with what it already had; smaller again it stays confirmed.
	setLimit(t, s, 100)
	smaller := inputsOf(order)[:1]
	order = command(t, s, "morgan", order, "amend-lines", amendWith(t, smaller))
	if order.Status != "confirmed" || reservedFor(t, s, order.ID) != 7 {
		t.Fatalf("%s, %d reserved", order.Status, reservedFor(t, s, order.ID))
	}
	smaller[0].Quantity = 9
	order = command(t, s, "morgan", order, "amend-lines", amendWith(t, smaller))
	if order.Status != "on hold" || str(order.Data, "exception") != "credit" || reservedFor(t, s, order.ID) != 7 {
		t.Fatalf("%s, %d reserved", order.Status, reservedFor(t, s, order.ID))
	}
	if broken := checkInvariants(s.db); len(broken) > 0 {
		t.Fatal(broken)
	}
}

func TestAmendRefusedForShippedLine(t *testing.T) {
	s, _ := testStore(t)
	order := draftOrder(t, s, 5)
	lines := append(inputsOf(order), lineInput{ID: "new-2", Product: "harbor-product-dock", Site: "site-02", Quantity: 3})
	order = command(t, s, "morgan", command(t, s, "morgan", order, "amend-lines", amendWith(t, lines)), "confirm", nil)
	first := inputsOf(order)[0].ID
	command(t, s, "sam", order, "shipment", fields("line", first, "quantity", "5"))
	order = record(t, s, order.ID)
	lines = inputsOf(order)
	lines[0].Quantity = 6
	fieldProblem(t, run(s, "morgan", order, "amend-lines", amendWith(t, lines)), "lines.1.quantity")
	fieldProblem(t, run(s, "morgan", order, "amend-lines", amendWith(t, lines[1:])), "lines")
	// The other line is free.
	lines = inputsOf(order)
	lines[1].Quantity = 2
	order = command(t, s, "morgan", order, "amend-lines", amendWith(t, lines))
	if num(objects(order.Data, "lines")[1], "quantity") != 2 || num(objects(order.Data, "lines")[0], "quantity") != 5 {
		t.Fatal(order.Data["lines"])
	}
}

func TestCopyOrderUsesCurrentPrices(t *testing.T) {
	s, _ := testStore(t)
	order := approvedOrder(t, s)
	copied := command(t, s, "morgan", order, "copy", nil)
	from, to := objects(order.Data, "lines"), objects(copied.Data, "lines")
	if copied.ID == order.ID || copied.Status != "draft" || copied.Parent != "" || len(to) != len(from) || str(copied.Data, "due") <= clock().Format("2006-01-02") {
		t.Fatalf("%s %v", copied.Status, copied.Data)
	}
	customer := record(t, s, "harbor-customer-beacon")
	for i, l := range to {
		now, ok, e := resolvePrice(s.db, "harbor", str(customer.Data, "priceList"), str(l, "product"), clock().Format("2006-01-02"))
		if e != nil || ok && num(l, "price") != now.Price || num(l, "discount") != 0 || num(l, "delivered") != 0 || str(l, "id") == str(from[i], "id") || num(l, "quantity") != num(from[i], "quantity") {
			t.Fatalf("line %d: %v, the price now is %v %v", i, l, now, e)
		}
	}
	mustError(t, run(s, "noor", order, "copy", nil), "forbidden")
	if _, e := getRecord(s.db, "harbor", copied.ID); e != nil {
		t.Fatal(e)
	}
	if canRead(actor("riley"), copied) {
		t.Fatal("the customer sees a draft order")
	}
	// Under its limit Beacon's repeat order is confirmed as it stands.
	if copied = command(t, s, "morgan", copied, "confirm", nil); copied.Status != "confirmed" {
		t.Fatal(copied.Status, copied.Data["exception"])
	}
}
