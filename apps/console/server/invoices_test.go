package main

import (
	"fmt"
	"net/url"
	"strings"
	"testing"
	"time"
)

func TestProrateVectors(t *testing.T) {
	for _, v := range []struct{ old, new, rem, days, credit, charge, net int64 }{
		{1000, 2000, 10, 30, 333, 667, 334},
		{1, 1, 1, 2, 1, 1, 0}, // half away from zero
		{149900, 499900, 17, 31, 82203, 274139, 191936},
		{2000, 1000, 10, 30, 667, 333, 0}, // a lower price never gives a negative net
		{0, 10000, 5, 31, 0, 1613, 1613},
	} {
		credit, charge, net := prorate(v.old, v.new, v.rem, v.days)
		if credit != v.credit || charge != v.charge || net != v.net {
			t.Errorf("prorate%v = %d %d %d, want %d %d %d", []int64{v.old, v.new, v.rem, v.days}, credit, charge, net, v.credit, v.charge, v.net)
		}
	}
	if roundDiv(-5, 2) != -3 || roundDiv(5, 2) != 3 || roundDiv(-4, 3) != -1 {
		t.Error("roundDiv is not half away from zero")
	}
}

func TestAddMonthsClamped(t *testing.T) {
	d := func(s string) time.Time { return mustDay(s) }
	for _, v := range []struct {
		from string
		n    int
		want string
	}{
		{"2026-01-31", 1, "2026-02-28"}, {"2028-01-31", 1, "2028-02-29"}, {"2026-03-31", -1, "2026-02-28"},
		{"2026-12-15", 2, "2027-02-15"}, {"2026-01-31", 2, "2026-03-31"}, {"2026-08-31", 6, "2027-02-28"}, {"2026-05-31", 12, "2027-05-31"},
	} {
		if got := addMonthsClamped(d(v.from), v.n).Format("2006-01-02"); got != v.want {
			t.Errorf("%s + %d months = %s, want %s", v.from, v.n, got, v.want)
		}
	}
}

func TestVatByCountry(t *testing.T) {
	rate, vat, note, lang := vatFor("NO", "", 10000)
	if rate != 2500 || vat != 2500 || note != "" || lang != "nb" {
		t.Fatalf("NO: %d %d %q %s", rate, vat, note, lang)
	}
	if _, vat, _, _ := vatFor("NO", "", 2); vat != 1 {
		t.Errorf("0.5 must round up, got %d", vat)
	}
	if _, vat, _, _ := vatFor("NO", "", 1); vat != 0 {
		t.Errorf("0.25 must round down, got %d", vat)
	}
	rate, vat, note, lang = vatFor("SE", "SE556000016701", 10000)
	if rate != 0 || vat != 0 || lang != "en" || !strings.Contains(note, "Reverse charge") || !strings.Contains(note, "SE556000016701") {
		t.Fatalf("SE: %d %d %q %s", rate, vat, note, lang)
	}
	for _, c := range []string{"US", "GB"} {
		if _, _, note, _ := vatFor(c, "XX123", 100); strings.Contains(note, "Reverse") || !strings.Contains(note, "outside Norwegian VAT") {
			t.Errorf("%s: %q", c, note)
		}
	}
	if _, _, note, _ := vatFor("DK", "", 100); strings.Contains(note, "Reverse") {
		t.Errorf("DK without a VAT id: %q", note)
	}
}

func TestInvoiceNumbersGapless(t *testing.T) {
	ts := newTestServer(t)
	for _, s := range []struct{ kind, prefix string }{{"invoice", "INV"}, {"creditNote", "CN"}} {
		rows, err := ts.store.db.Query(`SELECT number,issued_on FROM invoices WHERE kind=? ORDER BY id`, s.kind)
		if err != nil {
			t.Fatal(err)
		}
		n := 0
		for rows.Next() {
			var number, issued string
			if err := rows.Scan(&number, &issued); err != nil {
				t.Fatal(err)
			}
			n++
			if want := fmt.Sprintf("%s-%s-%06d", s.prefix, issued[:4], n); number != want {
				t.Fatalf("%s number %d is %s, want %s", s.kind, n, number, want)
			}
		}
		_ = rows.Close()
		if n == 0 {
			t.Fatalf("no %s in the seed", s.kind)
		}
		var next int64
		name := s.kind
		if err := ts.store.db.QueryRow(`SELECT next FROM number_series WHERE name=?`, name).Scan(&next); err != nil || next != int64(n+1) {
			t.Fatalf("series %s next is %d (%v), want %d", name, next, err, n+1)
		}
	}
}

func TestBillingInvariantsOnSeed(t *testing.T) {
	ts := newTestServer(t)
	for name, q := range map[string]string{
		"lines sum to net":                   `SELECT COUNT(*) FROM invoices i WHERE i.net_minor <> (SELECT COALESCE(SUM(amount_minor),0) FROM invoice_lines WHERE invoice_id=i.id)`,
		"total is net plus vat":              `SELECT COUNT(*) FROM invoices WHERE total_minor <> net_minor + vat_minor`,
		"no negative amounts":                `SELECT COUNT(*) FROM invoices WHERE net_minor<0 OR total_minor<0 OR vat_minor<0 OR balance_applied_minor<0 OR balance_applied_minor>total_minor`,
		"credited equals credit notes":       `SELECT COUNT(*) FROM invoices i WHERE i.kind='invoice' AND i.credited_minor <> (SELECT COALESCE(SUM(total_minor),0) FROM invoices c WHERE c.credits_invoice_id=i.id)`,
		"paid equals payments":               `SELECT COUNT(*) FROM invoices i WHERE i.paid_minor <> (SELECT COALESCE(SUM(amount_minor),0) FROM payments WHERE invoice_id=i.id AND status='succeeded')`,
		"balance equals entries":             `SELECT COUNT(*) FROM tenants t WHERE t.credit_balance_minor <> (SELECT COALESCE(SUM(amount_minor),0) FROM credit_entries WHERE tenant_id=t.id)`,
		"a credit note points at an invoice": `SELECT COUNT(*) FROM invoices WHERE kind='creditNote' AND credits_invoice_id IS NULL`,
		"one subscription per tenant":        `SELECT COUNT(*) FROM tenants t WHERE (SELECT COUNT(*) FROM subscriptions WHERE tenant_id=t.id) <> 1`,
		"paid invoices are covered":          `SELECT COUNT(*) FROM invoices WHERE kind='invoice' AND status='paid' AND paid_minor + balance_applied_minor <> total_minor`,
		"open ones owe something":            `SELECT COUNT(*) FROM invoices WHERE kind='invoice' AND status IN ('open','uncollectible') AND total_minor - balance_applied_minor - paid_minor - credited_minor <= 0`,
		"balance never negative":             `SELECT COUNT(*) FROM tenants WHERE credit_balance_minor < 0`,
	} {
		if bad := ts.one(q); bad != 0 {
			t.Errorf("%s: %d rows break it", name, bad)
		}
	}
	for _, c := range []struct{ name, q string }{
		{"a zero-amount invoice", `SELECT COUNT(*) FROM invoices WHERE kind='invoice' AND total_minor=0`},
		{"an uncollectible invoice", `SELECT COUNT(*) FROM invoices i JOIN tenants t ON t.id=i.tenant_id WHERE t.slug='dunning-demo' AND i.status='uncollectible' AND i.dunning_step=3`},
		{"an overdue invoice of Nordlys", `SELECT COUNT(*) FROM invoices i JOIN tenants t ON t.id=i.tenant_id WHERE t.slug='nordlys' AND i.status='open' AND i.due_on < '2026-12-13'`},
		{"a dunning step 1", `SELECT COUNT(*) FROM invoices WHERE status='open' AND dunning_step=1`},
		{"a dunning step 2", `SELECT COUNT(*) FROM invoices WHERE status='open' AND dunning_step=2`},
		{"a yearly subscription", `SELECT COUNT(*) FROM subscriptions WHERE interval='year'`},
		{"fourteen months at Nordlys", `SELECT COUNT(*) FROM invoices i JOIN tenants t ON t.id=i.tenant_id WHERE t.slug='nordlys' AND i.kind='invoice'`},
		{"a closed tenant's last invoices", `SELECT COUNT(*) FROM invoices i JOIN tenants t ON t.id=i.tenant_id WHERE t.slug='closed-org' AND i.status='paid'`},
		{"a trial without a card", `SELECT COUNT(*) FROM subscriptions s JOIN tenants t ON t.id=s.tenant_id WHERE t.slug='trial-ending' AND s.status='trialing' AND s.payment_method='none'`},
		{"mrr rows", `SELECT COUNT(*) FROM mrr_monthly`},
	} {
		if ts.one(c.q) == 0 {
			t.Errorf("the seed has no %s", c.name)
		}
	}
	if n := ts.one(`SELECT COUNT(*) FROM invoices i JOIN tenants t ON t.id=i.tenant_id WHERE t.slug='nordlys' AND i.kind='invoice'`); n < 13 {
		t.Errorf("Nordlys has %d invoices, want 14 months", n)
	}
}

func TestListCopiesMatchSubscription(t *testing.T) {
	ts := newTestServer(t)
	check := func() {
		t.Helper()
		bad := ts.one(`SELECT COUNT(*) FROM tenants t JOIN subscriptions s ON s.tenant_id=t.id JOIN plans p ON p.id=s.plan_id WHERE t.plan_key<>p.key OR t.seats<>s.seats OR t.currency<>s.currency`)
		if bad != 0 {
			t.Fatalf("%d tenants differ from their subscription", bad)
		}
	}
	check()
	before := map[int64]int64{}
	rows, _ := ts.store.db.Query(`SELECT id,mrr_nok_minor FROM tenants`)
	for rows.Next() {
		var id, m int64
		_ = rows.Scan(&id, &m)
		before[id] = m
	}
	_ = rows.Close()
	for id := range before {
		if err := applySubscription(ts.store.db, id, testNow); err != nil {
			t.Fatal(err)
		}
	}
	for id, m := range before {
		if got := ts.one(`SELECT mrr_nok_minor FROM tenants WHERE id=?`, id); got != m {
			t.Fatalf("tenant %d: mrr %d, recomputed %d", id, m, got)
		}
	}
	// a change of seats on the subscription reaches the copies through applySubscription
	id := ts.tenantID("nordlys")
	ts.store.db.Exec(`UPDATE subscriptions SET seats=seats+5 WHERE tenant_id=?`, id)
	if err := applySubscription(ts.store.db, id, testNow); err != nil {
		t.Fatal(err)
	}
	check()
	if ts.one(`SELECT mrr_nok_minor FROM tenants WHERE id=?`, id) <= before[id] {
		t.Fatal("five more seats did not raise the MRR")
	}
}

func TestInvoiceTwinScoped(t *testing.T) {
	ts := newTestServer(t)
	kari := ts.as("kari@nordlys.example")
	nordlys := ts.tenantID("nordlys")
	own := ts.one(`SELECT MAX(id) FROM invoices WHERE tenant_id=? AND kind='invoice'`, nordlys)
	other := ts.one(`SELECT MAX(id) FROM invoices WHERE tenant_id<>? AND kind='invoice'`, nordlys)
	if r := kari.get(fmt.Sprintf("/api/tenants/%d/invoices/%d", nordlys, own)); r.code != 200 {
		t.Fatalf("own invoice: %d %s", r.code, r.body)
	} else if o := r.obj(t); o["tenantSlug"] != "nordlys" || len(o["lines"].([]any)) == 0 || o["language"] != "nb" {
		t.Fatalf("detail: %v", o)
	}
	if r := kari.get(fmt.Sprintf("/api/tenants/%d/invoices/%d", nordlys, other)); r.code != 404 {
		t.Fatalf("another organisation's invoice: %d", r.code)
	}
	if r := kari.get("/api/invoices"); r.code != 403 {
		t.Fatalf("the platform list for a member: %d", r.code)
	}
	r := kari.get(fmt.Sprintf("/api/tenants/%d/invoices?pageSize=200", nordlys))
	if r.code != 200 {
		t.Fatalf("list: %d %s", r.code, r.body)
	}
	for _, it := range r.items(t) {
		if int64(it["tenantId"].(float64)) != nordlys {
			t.Fatalf("a foreign row in the twin: %v", it)
		}
	}
	emma := ts.as("emma@nordlys.example")
	if r := emma.get(fmt.Sprintf("/api/tenants/%d/subscription", nordlys)); r.code != 200 && r.code != 403 {
		t.Fatalf("subscription for a plain member: %d", r.code)
	}
	if r := kari.get(fmt.Sprintf("/api/tenants/%d/subscription", nordlys)); r.code != 200 {
		t.Fatalf("subscription: %d %s", r.code, r.body)
	} else if o := r.obj(t); o["planKey"] != "growth" || o["interval"] != "month" || len(o["changes"].([]any)) == 0 {
		t.Fatalf("subscription: %v", o)
	}
	if r := kari.get(fmt.Sprintf("/api/tenants/%d/billing/upcoming", nordlys)); r.code != 200 {
		t.Fatalf("upcoming: %d %s", r.code, r.body)
	} else if o := r.obj(t); o["vatRateBp"].(float64) != 2500 || len(o["lines"].([]any)) < 2 {
		t.Fatalf("upcoming: %v", o)
	}
}

func TestInvoiceListTotalsAndSearch(t *testing.T) {
	ts := newTestServer(t)
	jonas := ts.as("jonas@fjordbase.example")
	r := jonas.get("/api/invoices?pageSize=5&status=open,uncollectible")
	if r.code != 200 {
		t.Fatalf("%d %s", r.code, r.body)
	}
	totals := r.obj(t)["totals"].([]any)
	if len(totals) == 0 {
		t.Fatal("no totals")
	}
	for _, x := range totals {
		tt := x.(map[string]any)
		want := ts.one(`SELECT COALESCE(SUM(MAX(0,total_minor-balance_applied_minor-paid_minor-credited_minor)),0) FROM invoices WHERE status IN ('open','uncollectible') AND currency=?`, tt["currency"])
		if int64(tt["remainingMinor"].(float64)) != want {
			t.Fatalf("%v: remaining %v, SQL %d", tt["currency"], tt["remainingMinor"], want)
		}
	}
	if r := jonas.get("/api/invoices?overdue=true&pageSize=200"); r.code != 200 || len(r.items(t)) == 0 {
		t.Fatalf("overdue: %d %s", r.code, r.body)
	} else {
		for _, it := range r.items(t) {
			if it["overdue"] != true {
				t.Fatalf("not overdue: %v", it)
			}
		}
	}
	if r := jonas.get("/api/invoices?sort=bogus"); r.code != 422 {
		t.Fatalf("an unknown sort key: %d", r.code)
	}
	if r := jonas.get("/api/invoices?status=nope"); r.code != 422 {
		t.Fatalf("an unknown status: %d", r.code)
	}
	csv := jonas.get("/api/invoices/export.csv?status=open")
	if csv.code != 200 {
		t.Fatalf("csv: %d", csv.code)
	}
	open := ts.one(`SELECT COUNT(*) FROM invoices WHERE status='open'`)
	if lines := int64(strings.Count(strings.TrimSpace(string(csv.body)), "\n")); lines != open {
		t.Fatalf("csv has %d data lines for %d open invoices", lines, open)
	}
	number := fmt.Sprint(ts.oneText(`SELECT number FROM invoices WHERE kind='invoice' ORDER BY id LIMIT 1`))
	var id int64
	if rs := jonas.get("/api/search?q=" + number); rs.code != 200 || len(rs.items(t)) == 0 {
		t.Fatalf("search: %d %s", rs.code, rs.body)
	} else {
		id = int64(rs.items(t)[0]["id"].(float64))
	}
	if r := jonas.get(fmt.Sprintf("/api/invoices/%d", id)); r.code != 200 || r.obj(t)["number"] != number {
		t.Fatalf("detail: %d %s", r.code, r.body)
	}
	if r := jonas.get("/api/invoices/99999999"); r.code != 404 {
		t.Fatalf("missing: %d", r.code)
	}
	// the wizard's estimate
	est := ts.as("astrid@fjordbase.example").send("POST", "/api/tenants/estimate", map[string]any{"planKey": "growth", "seats": 10, "currency": "NOK", "country": "NO"})
	if est.code != 200 {
		t.Fatalf("estimate: %d %s", est.code, est.body)
	}
	fi := est.obj(t)["firstInvoice"].(map[string]any)
	if fi["netMinor"].(float64) != 149900+9900*10 || fi["vatMinor"].(float64) != float64((149900+9900*10)/4) {
		t.Fatalf("estimate: %v", fi)
	}
}

func (ts *testServer) oneText(query string, args ...any) string {
	var s string
	if err := ts.store.db.QueryRow(query, args...).Scan(&s); err != nil {
		ts.t.Fatalf("%s: %v", query, err)
	}
	return s
}

// The search finds an invoice by its number and by the organisation's name, and the totals follow it.
func TestInvoiceSearch(t *testing.T) {
	ts := newTestServer(t)
	in := ts.as("jonas@fjordbase.example")
	for _, q := range []string{"nordlys", "INV-", "CN-", "%", "_", "no-such-text"} {
		want := ts.one(`SELECT COUNT(*) FROM invoices i JOIN tenants t ON t.id=i.tenant_id WHERE instr(lower(i.number),lower(?1))>0 OR instr(lower(t.name),lower(?1))>0`, q)
		got := in.get("/api/invoices?pageSize=5&sort=tenant&dir=asc&q=" + url.QueryEscape(q)).obj(t)
		if got["total"] != float64(want) {
			t.Errorf("q=%q: %v rows, want %d", q, got["total"], want)
		}
		if empty := len(got["totals"].([]any)) == 0; empty != (want == 0) {
			t.Errorf("q=%q: totals %v with %d rows", q, got["totals"], want)
		}
	}
	first := in.get("/api/invoices?pageSize=1&q=nordlys").items(t)[0]
	if first["tenantName"] != "Nordlys Energi AS" || first["tenantSlug"] != "nordlys" {
		t.Errorf("the row lost its organisation: %v", first)
	}
}
