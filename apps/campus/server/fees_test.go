package main

import (
	"fmt"
	"strings"
	"testing"
)

func (a *testApp) bursar() string { return a.login("Henrik Dahl", roleBursar, 1) }

// draft makes a draft invoice for a student through the API and answers its body.
func (a *testApp) draft(cookie, number, currency string, lines ...map[string]any) map[string]any {
	a.t.Helper()
	student := a.studentID(number)
	payer := a.one(`SELECT guardian_id FROM student_guardians WHERE student_id=? AND is_billing=1`, student)
	r := a.do("POST", "/api/invoices", map[string]any{"studentId": student, "guardianId": payer, "termId": nil, "kind": "other",
		"currency": currency, "note": "", "lines": lines}, opts{cookie: cookie})
	if r.status != 201 {
		a.t.Fatalf("draft: %d %s", r.status, r.body)
	}
	return r.json()
}

func line(text string, quantity, unit int64) map[string]any {
	return map[string]any{"feeItemId": nil, "description": text, "quantity": quantity, "unitMinor": unit}
}

func (a *testApp) act(cookie string, inv map[string]any, what string, body map[string]any) reply {
	a.t.Helper()
	if body == nil {
		body = map[string]any{}
	}
	body["version"] = inv["version"]
	return a.do("POST", fmt.Sprintf("/api/invoices/%.0f/%s", inv["id"], what), body, opts{cookie: cookie})
}

func pay(amount int64) map[string]any {
	return map[string]any{"receivedOn": "2026-12-14", "amountMinor": amount, "method": "bank", "reference": "R1"}
}

func TestInvoiceStatusDerived(t *testing.T) {
	a := newApp(t, true)
	c := a.bursar()
	inv := a.draft(c, "S-20006", "NOK", line("Trip", 2, 150_000), line("Discount", 1, -50_000))
	if inv["status"] != "draft" || inv["totalMinor"].(float64) != 250_000 || inv["number"] != "" || inv["balanceMinor"].(float64) != 0 {
		t.Fatalf("draft: %v", inv)
	}
	if r := a.act(c, inv, "payments", pay(100)); r.status != 409 || r.json()["code"] != "notPayable" {
		t.Errorf("a payment on a draft: %d %s", r.status, r.body)
	}
	r := a.act(c, inv, "issue", nil)
	inv = r.json()
	if r.status != 200 || inv["status"] != "issued" || !strings.HasPrefix(inv["number"].(string), "INV-2026-") || inv["dueOn"] != "2027-01-13" || inv["kid"] != kidOf(inv["number"].(string)) {
		t.Fatalf("issue: %d %s", r.status, r.body)
	}
	if r = a.act(c, inv, "issue", nil); r.status != 409 || r.json()["code"] != "notDraft" {
		t.Errorf("issued twice: %d", r.status)
	}
	edit := map[string]any{"version": inv["version"], "studentId": inv["studentId"], "guardianId": inv["guardianId"], "kind": "other", "currency": "NOK", "lines": []any{line("x", 1, 1)}}
	if r = a.do("PUT", fmt.Sprintf("/api/invoices/%.0f", inv["id"]), edit, opts{cookie: c}); r.status != 409 || r.json()["code"] != "notDraft" {
		t.Errorf("an issued invoice was changed: %d", r.status)
	}
	stale := inv
	inv = a.act(c, inv, "payments", pay(100_000)).json()
	if inv["status"] != "partly_paid" || inv["balanceMinor"].(float64) != 150_000 {
		t.Fatalf("part payment: %v", inv)
	}
	if r = a.act(c, stale, "payments", pay(1)); r.status != 409 || r.json()["code"] != "conflict" {
		t.Errorf("an old version: %d %s", r.status, r.body)
	}
	inv = a.act(c, inv, "payments", pay(150_000)).json()
	if inv["status"] != "paid" || inv["balanceMinor"].(float64) != 0 || len(inv["payments"].([]any)) != 2 {
		t.Fatalf("paid: %v", inv)
	}
	for _, x := range []struct {
		total, credited, paid int64
		want                  string
	}{{100, 0, 0, "issued"}, {100, 100, 0, "credited"}, {100, 40, 0, "issued"}, {100, 40, 60, "paid"}, {100, 40, 30, "partly_paid"}, {0, 0, 0, "paid"}} {
		if got := invoiceStatus(x.total, x.credited, x.paid); got != x.want {
			t.Errorf("%+v is %s", x, got)
		}
	}
}

func TestZeroInvoiceIsPaid(t *testing.T) {
	a := newApp(t, true)
	c := a.bursar()
	inv := a.act(c, a.draft(c, "S-20006", "NOK", line("Fee", 1, 1000), line("Scholarship", 1, -1000)), "issue", nil).json()
	if inv["status"] != "paid" {
		t.Errorf("%v", inv["status"])
	}
	if a.one(`SELECT count(*) FROM invoices WHERE total_minor=0 AND status='paid'`) < 2 {
		t.Error("the seed has a full scholarship too")
	}
}

func TestPaymentOverBalanceRefused(t *testing.T) {
	a := newApp(t, true)
	c := a.bursar()
	inv := a.act(c, a.draft(c, "S-20006", "EUR", line("Trip", 1, 5000)), "issue", nil).json()
	r := a.act(c, inv, "payments", pay(5001))
	if r.status != 422 || !strings.Contains(string(r.body), "Only EUR\u00a050.00 is open") {
		t.Fatalf("%d %s", r.status, r.body)
	}
	later := pay(100)
	later["receivedOn"] = "2026-12-15"
	if r = a.act(c, inv, "payments", later); r.status != 422 || !strings.Contains(string(r.body), "receivedOn") {
		t.Errorf("tomorrow: %d %s", r.status, r.body)
	}
	if a.one(`SELECT count(*) FROM payments WHERE invoice_id=?`, int64(inv["id"].(float64))) != 0 {
		t.Error("a refused payment was written")
	}
}

func TestReversalRestoresStatus(t *testing.T) {
	a := newApp(t, true)
	c := a.bursar()
	inv := a.act(c, a.draft(c, "S-20006", "NOK", line("Trip", 1, 5000)), "issue", nil).json()
	inv = a.act(c, inv, "payments", pay(5000)).json()
	path := fmt.Sprintf("/api/payments/%.0f/reverse", inv["payments"].([]any)[0].(map[string]any)["id"])
	if r := a.do("POST", path, map[string]any{"reason": " "}, opts{cookie: c}); r.status != 422 {
		t.Errorf("without a reason: %d", r.status)
	}
	r := a.do("POST", path, map[string]any{"reason": "Bounced"}, opts{cookie: c})
	if r.status != 200 || r.json()["status"] != "issued" || r.json()["balanceMinor"].(float64) != 5000 {
		t.Fatalf("%d %s", r.status, r.body)
	}
	if r = a.do("POST", path, map[string]any{"reason": "Again"}, opts{cookie: c}); r.status != 409 {
		t.Errorf("reversed twice: %d", r.status)
	}
}

func TestVoidWithPaymentRefused(t *testing.T) {
	a := newApp(t, true)
	c := a.bursar()
	inv := a.act(c, a.draft(c, "S-20006", "NOK", line("Trip", 1, 5000)), "issue", nil).json()
	paid := a.act(c, inv, "payments", pay(10)).json()
	if r := a.act(c, paid, "void", map[string]any{"reason": "Wrong"}); r.status != 409 || r.json()["code"] != "hasPayments" {
		t.Errorf("%d %s", r.status, r.body)
	}
	other := a.act(c, a.draft(c, "S-20006", "NOK", line("Trip", 1, 5000)), "issue", nil).json()
	if r := a.act(c, other, "void", map[string]any{"reason": ""}); r.status != 422 {
		t.Errorf("without a reason: %d", r.status)
	}
	if r := a.act(c, other, "void", map[string]any{"reason": "Wrong student"}); r.status != 200 || r.json()["status"] != "void" || r.json()["balanceMinor"].(float64) != 0 {
		t.Errorf("%d %s", r.status, r.body)
	}
}

func TestTotalsPerCurrency(t *testing.T) {
	a := newApp(t, true)
	c := a.bursar()
	totals := func(query string) map[string][2]float64 {
		out := map[string][2]float64{}
		for _, x := range a.get("/api/invoices?pageSize=1"+query, c).json()["totals"].([]any) {
			m := x.(map[string]any)
			out[m["currency"].(string)] = [2]float64{m["totalMinor"].(float64), m["balanceMinor"].(float64)}
		}
		return out
	}
	before := totals("")
	if len(before) != 2 {
		t.Fatalf("the seed bills in two currencies: %v", before)
	}
	a.act(c, a.draft(c, "S-20006", "EUR", line("Trip", 1, 5000)), "issue", nil)
	after := totals("")
	if after["NOK"] != before["NOK"] || after["EUR"] != [2]float64{before["EUR"][0] + 5000, before["EUR"][1] + 5000} {
		t.Errorf("before %v, after %v", before, after)
	}
	if only := totals("&currency=EUR"); len(only) != 1 || only["EUR"] != after["EUR"] {
		t.Errorf("the EUR filter: %v", only)
	}
	overdue := a.get("/api/invoices?overdue=true&pageSize=200", c)
	if len(overdue.items()) == 0 {
		t.Fatal("no overdue invoice in the seed")
	}
	for _, x := range overdue.items() {
		if m := x.(map[string]any); m["overdue"] != true || m["dueOn"].(string) >= "2026-12-14" || m["balanceMinor"].(float64) <= 0 {
			t.Errorf("%v", m)
		}
	}
	if tile := a.get("/api/dashboard/invoicesOverdue", c).json()["value"]; tile != overdue.json()["total"] {
		t.Errorf("tile %v, list %v", tile, overdue.json()["total"])
	}
}

func TestKidCheckDigit(t *testing.T) {
	for number, want := range map[string]string{"INV-2026-00412": "2026004123", "INV-2026-00001": "2026000014", "7992739871": "79927398713"} {
		if got := kidOf(number); got != want {
			t.Errorf("%s: %s, want %s", number, got, want)
		}
	}
}

func TestTeacherListHasNoBalance(t *testing.T) {
	a := newApp(t, true)
	ingrid, office := a.ingrid(), a.registrar()
	for _, path := range []string{"/api/students?pageSize=100", "/api/guardians?pageSize=100"} {
		if r := a.get(path, ingrid); r.status != 200 || strings.Contains(strings.ToLower(string(r.body)), "balance") {
			t.Errorf("%s for a teacher: %d", path, r.status)
		}
		if r := a.get(path, office); !strings.Contains(strings.ToLower(string(r.body)), "balance") {
			t.Errorf("%s for the office has no balance", path)
		}
	}
	if r := a.get("/api/students?sort=balance", ingrid); r.status != 422 {
		t.Errorf("sort by balance for a teacher: %d", r.status)
	}
	r := a.get("/api/students?sort=balance&dir=desc&pageSize=5", office)
	if r.status != 200 || r.items()[0].(map[string]any)["balance"].(map[string]any)["minor"].(float64) <= 0 {
		t.Errorf("sort by balance: %d %s", r.status, r.body)
	}
}

// The registrar reads fees and changes none; a teacher and a guardian see nothing of them.
func TestFeePermissions(t *testing.T) {
	a := newApp(t, true)
	reads := []string{"/api/invoices", "/api/invoices/1", "/api/invoices/export.csv", "/api/payments", "/api/fee-items", "/api/students/1/invoices", "/api/guardians/1/statement"}
	writes := []string{"POST /api/invoices", "PUT /api/invoices/1", "POST /api/invoices/issue", "POST /api/invoices/1/issue", "POST /api/invoices/1/void",
		"POST /api/invoices/1/payments", "POST /api/payments/1/reverse", "PUT /api/fee-items/1"}
	for who, cookie := range map[string]string{"registrar": a.registrar(), "bursar": a.bursar(), "administrator": a.admin()} {
		for _, path := range reads {
			if r := a.get(path, cookie); r.status != 200 {
				t.Errorf("%s reads %s: %d", who, path, r.status)
			}
		}
		for _, w := range writes {
			method, path, _ := strings.Cut(w, " ")
			if r := a.do(method, path, map[string]any{}, opts{cookie: cookie}); (r.status == 403) != (who == "registrar") {
				t.Errorf("%s %s: %d", who, w, r.status)
			}
		}
	}
	for who, cookie := range map[string]string{"teacher": a.ingrid(), "guardian": a.kari()} {
		for _, path := range reads {
			if r := a.get(path, cookie); r.status != 403 {
				t.Errorf("%s reads %s: %d", who, path, r.status)
			}
		}
		for _, w := range writes {
			method, path, _ := strings.Cut(w, " ")
			if r := a.do(method, path, map[string]any{}, opts{cookie: cookie}); r.status != 403 {
				t.Errorf("%s %s: %d", who, w, r.status)
			}
		}
	}
}

// What the bursar sees of the school: names, not marks, absence, notes or addresses.
func TestBursarSeesNoPupilRecords(t *testing.T) {
	a := newApp(t, true)
	c, emma := a.bursar(), a.emma()
	r := a.get(fmt.Sprintf("/api/students/%d", emma), c)
	if r.status != 200 || r.json()["view"] != "limited" || strings.Contains(string(r.body), "medicalNote") {
		t.Errorf("student: %d %s", r.status, r.body)
	}
	for _, path := range []string{"grades", "attendance", "transcript"} {
		if r = a.get(fmt.Sprintf("/api/students/%d/%s", emma, path), c); r.status != 403 {
			t.Errorf("%s: %d", path, r.status)
		}
	}
	if r = a.get(fmt.Sprintf("/api/students/%d/notes", emma), c); r.status != 404 {
		t.Errorf("notes: %d", r.status)
	}
	if r = a.get("/api/notifications", c); r.status != 200 {
		t.Errorf("the bell: %d", r.status)
	}
	// a payment somebody else records is told to the bursar
	id := a.one(`SELECT id FROM invoices WHERE student_id=? AND status='issued'`, emma)
	admin := a.admin()
	if r = a.act(admin, a.get(fmt.Sprintf("/api/invoices/%d", id), admin).json(), "payments", pay(1000)); r.status != 200 {
		t.Fatalf("%d %s", r.status, r.body)
	}
	if a.one(`SELECT count(*) FROM klar_notifications n JOIN users u ON u.id=n.user_id WHERE u.role='bursar' AND n.kind='paymentReceived'`) != 1 {
		t.Error("no notification")
	}
}

func TestDraftIsChecked(t *testing.T) {
	a := newApp(t, true)
	c := a.bursar()
	emma := a.emma()
	kari := a.one(`SELECT guardian_id FROM users WHERE name='Kari Haugen'`)
	omar := a.one(`SELECT guardian_id FROM users WHERE name='Omar Farah'`)
	term := a.one(`SELECT id FROM terms WHERE starts_on<='2026-12-14' AND ends_on>='2026-12-14'`)
	eur := a.one(`SELECT id FROM fee_items WHERE currency='EUR' LIMIT 1`)
	body := func(change map[string]any) map[string]any {
		b := map[string]any{"studentId": emma, "guardianId": kari, "termId": nil, "kind": "other", "currency": "NOK", "lines": []any{line("Trip", 1, 100)}}
		for k, v := range change {
			b[k] = v
		}
		return b
	}
	for field, change := range map[string]map[string]any{
		"guardianId":        {"guardianId": omar},
		"kind":              {"kind": "credit"},
		"currency":          {"currency": "USD"},
		"termId":            {"kind": "tuition", "termId": term}, // Emma is billed for this term
		"lines":             {"lines": []any{line("Trip", 1, -100)}},
		"lines.0.quantity":  {"lines": []any{line("Trip", 0, 100)}},
		"lines.0.feeItemId": {"lines": []any{map[string]any{"feeItemId": eur, "description": "Trip", "quantity": 1, "unitMinor": 1}}},
	} {
		r := a.do("POST", "/api/invoices", body(change), opts{cookie: c})
		fields, _ := r.json()["fields"].(map[string]any)
		if r.status != 422 || fields[field] == nil {
			t.Errorf("%s: %d %s", field, r.status, r.body)
		}
	}
	one := a.draft(c, "S-20006", "NOK", line("A", 1, 1))
	two := a.act(c, a.draft(c, "S-20006", "NOK", line("B", 1, 1)), "issue", nil).json()
	r := a.do("POST", "/api/invoices/issue", map[string]any{"ids": []any{one["id"], two["id"], one["id"]}}, opts{cookie: c})
	if r.status != 200 || r.json()["issued"].(float64) != 1 || r.json()["skipped"].(float64) != 1 {
		t.Errorf("bulk issue: %d %s", r.status, r.body)
	}
}

func TestFeeItemPrice(t *testing.T) {
	a := newApp(t, true)
	c := a.bursar()
	total := a.one(`SELECT sum(total_minor) FROM invoices`)
	body := map[string]any{"version": 1, "name": "Tuition Year 8", "amountMinor": 123_400, "active": true}
	if r := a.do("PUT", "/api/fee-items/1", body, opts{cookie: c}); r.status != 200 {
		t.Fatalf("%d %s", r.status, r.body)
	}
	if r := a.do("PUT", "/api/fee-items/1", body, opts{cookie: c}); r.status != 409 {
		t.Errorf("an old version: %d", r.status)
	}
	if a.one(`SELECT sum(total_minor) FROM invoices`) != total {
		t.Error("a price moved an invoice")
	}
}
