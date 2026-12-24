package main

import (
	"fmt"
	"strings"
	"testing"
)

// planned is the term of the seed that nobody is billed for yet.
func (a *testApp) planned() int64 { return a.one(`SELECT id FROM terms WHERE name='Term 2 2026/27'`) }

func (a *testApp) mustExec(query string, args ...any) {
	a.t.Helper()
	if _, err := a.store.db.Exec(query, args...); err != nil {
		a.t.Fatal(err)
	}
}

func (a *testApp) bill(cookie, what string, levels ...int) reply {
	a.t.Helper()
	return a.do("POST", "/api/billing/"+what, map[string]any{"termId": a.planned(), "yearLevels": levels}, opts{cookie: cookie})
}

var everyYear = []int{8, 9, 10, 11, 12, 13}

func TestBillingRunTwiceCreatesOnce(t *testing.T) {
	a := newApp(t, true)
	c := a.bursar()
	active := float64(a.one(`SELECT count(*) FROM students WHERE status='active'`))
	r := a.bill(c, "preview", everyYear...)
	p := r.json()
	if r.status != 200 || p["toInvoice"].(float64)+p["withoutPayer"].(float64) != active || p["alreadyInvoiced"].(float64) != 0 {
		t.Fatalf("preview of %v students: %d %v", active, r.status, p["toInvoice"])
	}
	if a.one(`SELECT count(*) FROM invoices WHERE term_id=?`, a.planned()) != 0 {
		t.Fatal("the preview wrote an invoice")
	}
	r = a.bill(c, "run", everyYear...)
	if r.status != 200 || r.json()["created"] != p["toInvoice"] {
		t.Fatalf("run: %d %s", r.status, r.body)
	}
	// what was previewed is what was written, per currency
	for _, x := range p["totals"].([]any) {
		sum := x.(map[string]any)
		if got := a.one(`SELECT sum(total_minor) FROM invoices WHERE term_id=? AND currency=? AND status='draft'`, a.planned(), sum["currency"]); float64(got) != sum["totalMinor"] {
			t.Errorf("%v: %d written, %v previewed", sum["currency"], got, sum["totalMinor"])
		}
	}
	if a.one(`SELECT count(*) FROM invoices i WHERE total_minor<>(SELECT sum(amount_minor) FROM invoice_lines WHERE invoice_id=i.id)`) != 0 {
		t.Error("a total is not the sum of its lines")
	}
	again := a.bill(c, "run", everyYear...).json()
	if again["created"].(float64) != 0 || again["alreadyInvoiced"] != p["toInvoice"] {
		t.Errorf("a second run: %v", again)
	}
	for _, bad := range []map[string]any{{"termId": 0, "yearLevels": everyYear}, {"termId": a.planned(), "yearLevels": []int{}}, {"termId": a.one(`SELECT id FROM terms WHERE status='closed' LIMIT 1`), "yearLevels": everyYear}} {
		if r = a.do("POST", "/api/billing/run", bad, opts{cookie: c}); r.status != 422 {
			t.Errorf("%v: %d", bad, r.status)
		}
	}
}

func TestSiblingDiscountEldestPaysFull(t *testing.T) {
	a := newApp(t, true)
	c := a.bursar()
	kari := a.one(`SELECT guardian_id FROM users WHERE name='Kari Haugen'`)
	a.mustExec(`UPDATE student_guardians SET is_billing=0 WHERE student_id IN (SELECT id FROM students WHERE last_name='Haugen' AND first_name IN ('Emma','Magnus'))`)
	a.mustExec(`UPDATE student_guardians SET is_billing=1 WHERE guardian_id=? AND student_id IN (SELECT id FROM students WHERE last_name='Haugen' AND first_name IN ('Emma','Magnus'))`, kari)
	if r := a.bill(c, "run", everyYear...); r.status != 200 {
		t.Fatalf("run: %s", r.body)
	}
	of := func(name, what string) int64 {
		return a.one(`SELECT COALESCE(sum(l.unit_minor),0) FROM invoices i JOIN invoice_lines l ON l.invoice_id=i.id JOIN students s ON s.id=i.student_id
			WHERE i.term_id=? AND s.last_name='Haugen' AND s.first_name=? AND l.description LIKE ?`, a.planned(), name, what)
	}
	if got := of("Magnus", "Sibling%"); got != 0 {
		t.Errorf("the eldest has a discount of %d", got)
	}
	if tuition, got := of("Emma", "Tuition%"), of("Emma", "Sibling%"); tuition == 0 || got != -tuition/10 {
		t.Errorf("Emma: tuition %d, discount %d", tuition, got)
	}
	for amount, want := range map[int64]int64{5: 1, 4: 0, 15: 2, -5: -1, 4_500_000: 450_000} { // half away from zero
		if got := percentOf(amount, 10); got != want {
			t.Errorf("10 %% of %d is %d", amount, got)
		}
	}
}

func TestRunUsesBillingCurrency(t *testing.T) {
	a := newApp(t, true)
	c := a.bursar()
	if r := a.bill(c, "run", 8, 9); r.status != 200 {
		t.Fatalf("run: %s", r.body)
	}
	if a.one(`SELECT count(*) FROM invoices i JOIN students s ON s.id=i.student_id WHERE i.term_id=? AND s.year_level>9`, a.planned()) != 0 {
		t.Error("a year level that was not chosen is billed")
	}
	if r := a.bill(c, "run", everyYear...); r.status != 200 {
		t.Fatalf("run: %s", r.body)
	}
	if a.one(`SELECT count(*) FROM invoices i JOIN students s ON s.id=i.student_id WHERE i.term_id=? AND i.currency<>s.billing_currency`, a.planned()) != 0 {
		t.Error("an invoice is not in the student's billing currency")
	}
	if a.one(`SELECT count(*) FROM invoice_lines l JOIN invoices i ON i.id=l.invoice_id JOIN fee_items f ON f.id=l.fee_item_id WHERE f.currency<>i.currency`) != 0 {
		t.Error("a line has a price in another currency")
	}
	if a.one(`SELECT count(*) FROM invoices WHERE term_id=? AND currency='EUR'`, a.planned()) == 0 {
		t.Error("nobody is billed in euro")
	}
	// a price that is not in use stops the run before anything is written
	a.mustExec(`UPDATE invoices SET status='void' WHERE term_id=?`, a.planned())
	a.mustExec(`UPDATE fee_items SET active=0 WHERE code='ACT' AND currency='EUR'`)
	if r := a.bill(c, "run", everyYear...); r.status != 422 || r.json()["code"] != "noPrice" {
		t.Errorf("without a price: %d %s", r.status, r.body)
	}
	if a.one(`SELECT count(*) FROM invoices WHERE term_id=? AND status='draft'`, a.planned()) != 0 {
		t.Error("the refused run left invoices")
	}
}

func TestReminderOncePer14Days(t *testing.T) {
	a := newApp(t, true)
	c := a.bursar()
	remind := func(body map[string]any, query string) reply {
		return a.do("POST", "/api/invoices/remind"+query, body, opts{cookie: c})
	}
	late := a.get("/api/invoices?overdue=true", c).json()["items"].([]any)[0].(map[string]any)
	id := int64(late["id"].(float64))
	if r := remind(map[string]any{"ids": []int64{id}}, ""); r.status != 200 || r.json()["sent"].(float64) != 1 {
		t.Fatalf("remind: %d %s", r.status, r.body)
	}
	inv := a.get(fmt.Sprintf("/api/invoices/%d", id), c).json()
	if inv["reminderLevel"].(float64) != 1 || inv["lastRemindedOn"] != "2026-12-14" {
		t.Errorf("after a reminder: %v %v", inv["reminderLevel"], inv["lastRemindedOn"])
	}
	if a.one(`SELECT count(*) FROM messages m JOIN message_recipients r ON r.message_id=m.id WHERE m.status='sent' AND m.subject=? AND r.guardian_id=?`, "Reminder: invoice "+inv["number"].(string), int64(inv["guardianId"].(float64))) != 1 {
		t.Error("the payer got no message")
	}
	r := remind(map[string]any{"ids": []int64{id}}, "")
	if r.status != 409 || r.json()["code"] != "remindedRecently" || !strings.Contains(string(r.body), "2026-12-14") {
		t.Errorf("a second reminder: %d %s", r.status, r.body)
	}
	a.mustExec(`UPDATE invoices SET last_reminded_on='2026-12-01' WHERE id=?`, id) // 13 days ago
	if r = remind(map[string]any{"ids": []int64{id}}, ""); r.status != 409 {
		t.Errorf("after 13 days: %d", r.status)
	}
	a.mustExec(`UPDATE invoices SET last_reminded_on='2026-11-30' WHERE id=?`, id)
	if r = remind(map[string]any{"ids": []int64{id}}, ""); r.status != 200 {
		t.Errorf("after 14 days: %d %s", r.status, r.body)
	}
	// every match of the list's query: those not due and those just reminded are counted, not reminded
	overdue := a.one(`SELECT count(*) FROM invoices WHERE status IN ('issued','partly_paid') AND due_on<'2026-12-14'`)
	open := a.one(`SELECT count(*) FROM invoices WHERE status IN ('issued','partly_paid')`)
	got := remind(map[string]any{"matching": true, "except": []int64{a.one(`SELECT max(id) FROM invoices WHERE status='issued' AND due_on>='2026-12-14'`)}}, "?status=issued,partly_paid").json()
	if got["sent"].(float64) != float64(overdue-1) || got["recentlyReminded"].(float64) != 1 || got["notOverdue"].(float64) != float64(open-overdue-1) {
		t.Errorf("every match (%d overdue of %d): %v", overdue, open, got)
	}
	paid := a.one(`SELECT min(id) FROM invoices WHERE status='paid'`)
	if r = remind(map[string]any{"ids": []int64{paid}}, ""); r.status != 409 || r.json()["code"] != "notOverdue" {
		t.Errorf("a paid invoice: %d %s", r.status, r.body)
	}
	if r = remind(map[string]any{"ids": []int64{}}, ""); r.status != 422 {
		t.Errorf("no invoice: %d", r.status)
	}
}

func TestCreditNoteNetsOut(t *testing.T) {
	a := newApp(t, true)
	c := a.bursar()
	inv := a.act(c, a.draft(c, "S-20006", "EUR", line("Trip", 1, 10_000)), "issue", nil).json()
	credit := func(from map[string]any, amount int64, reason string) reply {
		return a.act(c, from, "credit", map[string]any{"reason": reason, "lines": []any{map[string]any{"description": "Trip cancelled", "amountMinor": amount}}})
	}
	if r := credit(inv, 10_001, "too much"); r.status != 422 || !strings.Contains(string(r.body), "100.00") {
		t.Errorf("more than is open: %d %s", r.status, r.body)
	}
	if r := credit(inv, 0, "nothing"); r.status != 422 {
		t.Errorf("nothing: %d", r.status)
	}
	if r := credit(inv, 100, " "); r.status != 422 {
		t.Errorf("without a reason: %d", r.status)
	}
	inv = credit(inv, 4_000, "Half the trip").json()
	if inv["status"] != "issued" || inv["creditedMinor"].(float64) != 4_000 || inv["balanceMinor"].(float64) != 6_000 || len(inv["credits"].([]any)) != 1 {
		t.Fatalf("a part credited: %v", inv)
	}
	note := a.get(fmt.Sprintf("/api/invoices/%.0f", inv["credits"].([]any)[0].(map[string]any)["id"]), c).json()
	if note["kind"] != "credit" || note["totalMinor"].(float64) != -4_000 || note["creditsNumber"] != inv["number"] || note["balanceMinor"].(float64) != 0 || note["currency"] != "EUR" {
		t.Errorf("the credit note: %v", note)
	}
	// the invoice and its credit note add up to what is asked for
	if got := a.one(`SELECT sum(total_minor) FROM invoices WHERE id=? OR credits_invoice_id=?`, inv["id"], inv["id"]); got != 6_000 {
		t.Errorf("together they are %d", got)
	}
	if r := a.act(c, inv, "void", map[string]any{"reason": "x"}); r.status != 409 || r.json()["code"] != "hasPayments" {
		t.Errorf("a credited invoice was voided: %d", r.status)
	}
	inv = a.act(c, inv, "payments", pay(6_000)).json()
	if inv["status"] != "paid" {
		t.Errorf("the rest is paid: %v", inv["status"])
	}
	if r := credit(inv, 1, "late"); r.status != 409 {
		t.Errorf("a credit on a paid invoice: %d", r.status)
	}
	whole := a.act(c, a.draft(c, "S-20006", "EUR", line("Trip", 1, 500)), "issue", nil).json()
	if whole = credit(whole, 500, "All of it").json(); whole["status"] != "credited" || whole["balanceMinor"].(float64) != 0 {
		t.Errorf("all credited: %v", whole["status"])
	}
}

func TestFeeReportAddsUp(t *testing.T) {
	a := newApp(t, true)
	c := a.bursar()
	r := a.get("/api/reports/fees", c).json()
	sum := float64(0)
	for _, x := range r["aged"].([]any) {
		row, buckets := x.(map[string]any), float64(0)
		for _, b := range row["bucketsMinor"].([]any) {
			buckets += b.(float64)
		}
		if buckets != row["totalMinor"] {
			t.Errorf("year %v: %v in the columns, %v in all", row["yearLevel"], buckets, row["totalMinor"])
		}
		sum += buckets
	}
	list := a.get("/api/invoices?currency=NOK", c).json()["totals"].([]any)[0].(map[string]any)
	if sum != r["totalMinor"] || sum != list["balanceMinor"] || sum == 0 {
		t.Errorf("report %v, rows %v, invoice list %v", r["totalMinor"], sum, list["balanceMinor"])
	}
	if n := len(r["collected"].([]any)); n != 12 {
		t.Errorf("%d months", n)
	}
	if r = a.get("/api/reports/fees?currency=EUR", c).json(); r["currency"] != "EUR" {
		t.Errorf("euro: %v", r["currency"])
	}
	for late, want := range map[int]int{-5: 0, 0: 0, 1: 1, 30: 1, 31: 2, 60: 2, 90: 3, 91: 4} {
		if got := ageBucket(late); got != want {
			t.Errorf("%d days late is column %d", late, got)
		}
	}
	csv := a.get("/api/reports/fees.csv", c)
	if csv.status != 200 || !strings.Contains(string(csv.body), "Not due") {
		t.Errorf("csv: %d %s", csv.status, csv.body)
	}
}

func TestFeeRunPermissions(t *testing.T) {
	a := newApp(t, true)
	remind := map[string]any{"ids": []int64{}}
	for _, x := range []struct {
		cookie string
		run    int
		remind int
		report int
	}{{a.bursar(), 200, 422, 200}, {a.admin(), 200, 422, 200}, {a.registrar(), 403, 403, 200}, {a.ingrid(), 403, 403, 403}, {a.kari(), 403, 403, 403}} {
		if got := a.bill(x.cookie, "preview", 8).status; got != x.run {
			t.Errorf("preview: %d, want %d", got, x.run)
		}
		if got := a.bill(x.cookie, "run", 8).status; got != x.run {
			t.Errorf("run: %d, want %d", got, x.run)
		}
		if got := a.do("POST", "/api/invoices/remind", remind, opts{cookie: x.cookie}).status; got != x.remind {
			t.Errorf("remind: %d, want %d", got, x.remind)
		}
		for _, path := range []string{"/api/reports/fees", "/api/reports/fees.csv", "/api/invoices/1/document"} {
			if got := a.get(path, x.cookie).status; got != x.report {
				t.Errorf("%s: %d, want %d", path, got, x.report)
			}
		}
		if x.remind == 403 {
			if got := a.do("POST", "/api/invoices/1/credit", map[string]any{"version": 1}, opts{cookie: x.cookie}).status; got != 403 {
				t.Errorf("credit: %d", got)
			}
		}
	}
}

func TestGuardianSeesOnlyOwnInvoices(t *testing.T) {
	a := newApp(t, true)
	c := a.kari()
	kari := a.one(`SELECT guardian_id FROM users WHERE name='Kari Haugen'`)
	emma := a.one(`SELECT id FROM students WHERE first_name='Emma' AND last_name='Haugen'`)
	a.mustExec(`UPDATE invoices SET guardian_id=? WHERE student_id=?`, kari, emma)
	path := fmt.Sprintf("/api/portal/children/%d/invoices", emma)
	items := a.get(path, c).json()["items"].([]any)
	if len(items) == 0 {
		t.Fatal("no invoice of the child")
	}
	id := int64(items[0].(map[string]any)["id"].(float64))
	doc := a.get(fmt.Sprintf("/api/portal/invoices/%d", id), c)
	if doc.status != 200 || doc.json()["head"].(map[string]any)["payer"] != "Kari Haugen" || strings.Contains(string(doc.body), "Henrik Dahl") {
		t.Errorf("the document: %d %s", doc.status, doc.body)
	}
	// billed to the other guardian, a draft, and somebody else's child
	other := a.one(`SELECT min(id) FROM guardians WHERE id<>?`, kari)
	a.mustExec(`UPDATE invoices SET guardian_id=? WHERE id=?`, other, id)
	if got := a.get(fmt.Sprintf("/api/portal/invoices/%d", id), c).status; got != 404 {
		t.Errorf("the other guardian's invoice: %d", got)
	}
	if got := len(a.get(path, c).json()["items"].([]any)); got != len(items)-1 {
		t.Errorf("%d in the list", got)
	}
	a.mustExec(`UPDATE invoices SET guardian_id=?,status='draft' WHERE id=?`, kari, id)
	if got := a.get(fmt.Sprintf("/api/portal/invoices/%d", id), c).status; got != 404 {
		t.Errorf("a draft: %d", got)
	}
	stranger := a.one(`SELECT min(id) FROM students WHERE id NOT IN (SELECT student_id FROM student_guardians WHERE guardian_id=?)`, kari)
	if got := a.get(fmt.Sprintf("/api/portal/children/%d/invoices", stranger), c).status; got != 404 {
		t.Errorf("another child: %d", got)
	}
	if got := a.get(path, a.bursar()).status; got != 403 {
		t.Errorf("staff on the portal: %d", got)
	}
}
