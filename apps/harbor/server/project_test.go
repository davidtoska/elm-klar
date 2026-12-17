package main

import (
	"encoding/json"
	"fmt"
	"strings"
	"testing"
	"time"
)

type levelRow struct{ OnHand, Held, Reserved, Incoming, Value int64 }

func levelRows(t *testing.T, s *Store) map[pair]levelRow {
	t.Helper()
	rows, e := s.db.Query(`SELECT product,warehouse,on_hand,held,reserved,incoming,value FROM stock_levels WHERE org='harbor'`)
	if e != nil {
		t.Fatal(e)
	}
	defer rows.Close()
	out := map[pair]levelRow{}
	for rows.Next() {
		var p pair
		var l levelRow
		if e = rows.Scan(&p[0], &p[1], &l.OnHand, &l.Held, &l.Reserved, &l.Incoming, &l.Value); e != nil {
			t.Fatal(e)
		}
		out[p] = l
	}
	return out
}

func TestStockLevelsEqualLedger(t *testing.T) {
	s, _ := testStore(t)
	dock := pair{"harbor-product-dock", "harbor-warehouse-0"}
	if l := levelRows(t, s)[dock]; l.OnHand != 80 || l.Held != 0 || l.Value != 80*133000 {
		t.Fatalf("seeded level %+v", l)
	}
	order := approvedOrder(t, s)
	if l := levelRows(t, s)[dock]; l.Reserved != 80 {
		t.Fatalf("reserved after allocation %+v", l)
	}
	p := placedPurchase(t, s, order)
	if l := levelRows(t, s)[pair{"harbor-product-dock", ""}]; l.Incoming != 40 {
		t.Fatalf("incoming after placing %+v", l)
	}
	command(t, s, "sam", p, "receive", fields("quantity", "40", "damaged", "5", "warehouse", "harbor-warehouse-0", "reason", "Counted forty kits, five damaged."))
	if l := levelRows(t, s)[dock]; l.OnHand != 120 || l.Held != 5 {
		t.Fatalf("after receipt %+v", l)
	}
	if l := levelRows(t, s)[pair{"harbor-product-dock", ""}]; l.Incoming != 0 {
		t.Fatalf("incoming after receipt %+v", l)
	}
	command(t, s, "jamie", record(t, s, "harbor-batch-000"), "split-hold", fields("quantity", "5", "reason", "Five units failed inspection"))
	incremental := levelRows(t, s)
	// The ledger is the truth: a full rebuild must give the same rows as the incremental ones.
	if e := recomputeAllLevels(s.db, "harbor"); e != nil {
		t.Fatal(e)
	}
	rebuilt := levelRows(t, s)
	if len(rebuilt) != len(incremental) {
		t.Fatalf("rows: incremental %d, rebuilt %d", len(incremental), len(rebuilt))
	}
	for p, l := range rebuilt {
		if incremental[p] != l {
			t.Fatalf("%v: incremental %+v, ledger %+v", p, incremental[p], l)
		}
		var sum int64
		if e := s.db.QueryRow(`SELECT COALESCE(sum(quantity),0) FROM movements WHERE org='harbor' AND product=? AND warehouse=?`, p[0], p[1]).Scan(&sum); e != nil || sum != l.OnHand {
			t.Fatalf("%v: ledger %d, level %d (%v)", p, sum, l.OnHand, e)
		}
	}
	if l := rebuilt[dock]; l.Held != 10 {
		t.Fatalf("held after the split: %+v", l)
	}
}

func TestTransferCountsAsIncomingOnly(t *testing.T) {
	s, _ := testStore(t)
	transfer := command(t, s, "sam", record(t, s, "harbor-batch-000"), "transfer", fields("quantity", "5", "warehouse", "harbor-warehouse-1", "reason", "Rebalance regional stock"))
	levels := levelRows(t, s)
	if l := levels[pair{"harbor-product-dock", "harbor-warehouse-0"}]; l.OnHand != 75 {
		t.Fatalf("source %+v", l)
	}
	if l := levels[pair{"harbor-product-dock", "harbor-warehouse-1"}]; l.OnHand != 0 || l.Incoming != 5 {
		t.Fatalf("destination in transit %+v", l)
	}
	command(t, s, "ingrid", transfer, "receive", fields("reason", "Five kits received"))
	if l := levelRows(t, s)[pair{"harbor-product-dock", "harbor-warehouse-1"}]; l.OnHand != 5 || l.Incoming != 0 {
		t.Fatalf("destination received %+v", l)
	}
}

func TestProjectionMatchesData(t *testing.T) {
	s, _ := testStore(t)
	order := approvedOrder(t, s)
	order = record(t, s, order.ID)
	var number, product, currency, search, created, date string
	var amount, amountNOK int64
	if e := s.db.QueryRow(`SELECT number,product,currency,search,created,date,amount,amount_nok FROM records WHERE id=?`, order.ID).Scan(&number, &product, &currency, &search, &created, &date, &amount, &amountNOK); e != nil {
		t.Fatal(e)
	}
	if !strings.HasPrefix(number, "ORD-") || amount != num(order.Data, "total") || amountNOK != amount || currency != "NOK" || created == "" || date == "" {
		t.Fatalf("order columns: %s %d %d %s %s %s", number, amount, amountNOK, currency, created, date)
	}
	if !strings.Contains(search, strings.ToLower(number)) || !strings.Contains(search, "beacon offices") {
		t.Fatalf("search %q", search)
	}
	if product != "harbor-product-dock" {
		t.Fatalf("order with one product: %q", product)
	}
	// Every record of the fixture has the columns its data implies.
	rows, e := s.db.Query(`SELECT kind,number,title,search,created FROM records WHERE org='harbor'`)
	if e != nil {
		t.Fatal(e)
	}
	for rows.Next() {
		var kind, number, title, search, created string
		if e = rows.Scan(&kind, &number, &title, &search, &created); e != nil {
			t.Fatal(e)
		}
		if created == "" || !strings.Contains(search, strings.ToLower(title)) {
			t.Fatalf("%s %q: created %q search %q", kind, title, created, search)
		}
		if numberPrefix[kind] != "" && number == "" {
			t.Fatalf("%s %q has no number", kind, title)
		}
	}
	rows.Close()
	var sku string
	if e = s.db.QueryRow(`SELECT number FROM records WHERE id='harbor-product-dock'`).Scan(&sku); e != nil || sku != "KIT-0000" {
		t.Fatalf("a product's number is its SKU: %q %v", sku, e)
	}
	// A change of the document changes the columns; an amount in euros is converted at the rate.
	eur := Record{Org: "harbor", Kind: "quotations", Title: "EUR offer", Status: "draft", CreatedBy: "test", Data: Object{"total": 1000, "currency": "EUR", "validUntil": "2026-12-01"}}
	if e = insertRecord(s.db, &eur); e != nil {
		t.Fatal(e)
	}
	eur.Data["total"] = 2000
	eur.Data["rush"] = true
	if e = saveRecord(s.db, &eur); e != nil {
		t.Fatal(e)
	}
	var flags string
	if e = s.db.QueryRow(`SELECT amount,amount_nok,date,flags FROM records WHERE id=?`, eur.ID).Scan(&amount, &amountNOK, &date, &flags); e != nil {
		t.Fatal(e)
	}
	// The seeded rate of December 2026 is 11,35 NOK per euro (the table, not the fallback of 11,50).
	if amount != 2000 || amountNOK != 22700 || date != "2026-12-01" {
		t.Fatalf("eur columns %d %d %s", amount, amountNOK, date)
	}
	delayed := record(t, s, order.ID)
	delayed.Data["exception"] = "supplier delay"
	delayed.Data["rush"] = true
	if e = saveRecord(s.db, &delayed); e != nil {
		t.Fatal(e)
	}
	if e = s.db.QueryRow(`SELECT flags FROM records WHERE id=?`, order.ID).Scan(&flags); e != nil || flags != " exc:delay rush pinned " { // the order carries the pinned flag of its request
		t.Fatalf("flags %q %v", flags, e)
	}
}

func TestOrderLinesFollowOrder(t *testing.T) {
	s, _ := testStore(t)
	order := approvedOrder(t, s)
	count := func() (n int, net, reserved int64) {
		if e := s.db.QueryRow(`SELECT count(*),COALESCE(sum(net),0),COALESCE(sum(reserved),0) FROM order_lines WHERE order_id=?`, order.ID).Scan(&n, &net, &reserved); e != nil {
			t.Fatal(e)
		}
		return
	}
	n, net, reserved := count()
	if n != 12 || net != num(order.Data, "total") || reserved != 80 {
		t.Fatalf("lines %d net %d reserved %d", n, net, reserved)
	}
	var due, status string
	if e := s.db.QueryRow(`SELECT due,status FROM order_lines WHERE order_id=? AND position=1`, order.ID).Scan(&due, &status); e != nil || due == "" || status != order.Status {
		t.Fatalf("line 1: %q %q %v", due, status, e)
	}
	// The reservations of an order change without the order being saved: the lines follow.
	command(t, s, "jamie", record(t, s, "harbor-batch-000"), "split-hold", fields("quantity", "70", "reason", "Seventy units failed inspection"))
	if _, _, r := count(); r >= 80 {
		t.Fatalf("reserved after the hold %d", r)
	}
	current := record(t, s, order.ID)
	lines := objects(current.Data, "lines")
	current.Data["lines"] = lines[:10]
	if e := saveRecord(s.db, &current); e != nil {
		t.Fatal(e)
	}
	if n, _, _ := count(); n != 10 {
		t.Fatalf("lines after removing two: %d", n)
	}
}

func TestPurchaseLinesFollowPurchase(t *testing.T) {
	s, _ := testStore(t)
	order := approvedOrder(t, s)
	p := placedPurchase(t, s, order)
	row := func() (n int, quantity, received, cost int64, due string) {
		if e := s.db.QueryRow(`SELECT count(*),COALESCE(sum(quantity),0),COALESCE(sum(received),0),COALESCE(sum(cost),0),COALESCE(max(due),'') FROM purchase_lines WHERE purchase_id=?`, p.ID).Scan(&n, &quantity, &received, &cost, &due); e != nil {
			t.Fatal(e)
		}
		return
	}
	if n, q, r, c, due := row(); n != 1 || q != 40 || r != 0 || c != 140000 || due != deadline(-2) {
		t.Fatalf("one line from the product fields: %d %d %d %d %s", n, q, r, c, due)
	}
	command(t, s, "sam", p, "receive", fields("quantity", "25", "damaged", "0", "warehouse", "harbor-warehouse-0", "reason", "Counted twenty-five kits."))
	if _, q, r, _, _ := row(); q != 40 || r != 25 {
		t.Fatalf("after a partial receipt: %d of %d", r, q)
	}
	current := record(t, s, p.ID)
	current.Data["lines"] = []Object{{"id": "a", "product": "harbor-product-dock", "quantity": 10, "cost": 100}, {"id": "b", "product": "harbor-product-000", "quantity": 5, "cost": 200}}
	if e := saveRecord(s.db, &current); e != nil {
		t.Fatal(e)
	}
	if n, q, _, _, _ := row(); n != 2 || q != 15 {
		t.Fatalf("a purchase with lines: %d lines, quantity %d", n, q)
	}
}

func TestNumbersFromCounters(t *testing.T) {
	s, _ := testStore(t)
	next := func(org string) (string, func()) {
		tx, e := s.db.Begin()
		if e != nil {
			t.Fatal(e)
		}
		n, e := nextNumber(tx, org, "orders")
		if e != nil {
			t.Fatal(e)
		}
		return n, func() { tx.Rollback() }
	}
	a, rollback := next("harbor")
	rollback()
	again, commit := next("harbor")
	commit()
	if !strings.HasPrefix(a, "ORD-1") || again != a {
		t.Fatalf("a rolled back command gives its number back: %s then %s", a, again)
	}
	tx, _ := s.db.Begin()
	b, _ := nextNumber(tx, "harbor", "orders")
	c, _ := nextNumber(tx, "harbor", "orders")
	other, _ := nextNumber(tx, "cove", "orders")
	var first, second int
	fmt.Sscanf(b, "ORD-%d", &first)
	fmt.Sscanf(c, "ORD-%d", &second)
	if e := tx.Commit(); e != nil || b != a || second != first+1 || other != a {
		t.Fatalf("numbers %s %s %s %v", b, c, other, e)
	}
	if n, e := nextNumber(s.db, "harbor", "memberships"); n != "" || e != nil {
		t.Fatalf("a kind without numbers: %q %v", n, e)
	}
	// A record created by a command gets the next number of its kind.
	out, e := s.execute(actor("morgan"), "customers", "", Command{ID: newID("test"), Action: "create", Fields: fields("title", "Numbered customer", "orgNumber", "987654007", "email", "n@example.invalid")})
	if e != nil {
		t.Fatal(e)
	}
	var number string
	if e = s.db.QueryRow(`SELECT number FROM records WHERE id=?`, out.Record).Scan(&number); e != nil || !strings.HasPrefix(number, "C-") {
		t.Fatalf("customer number %q %v", number, e)
	}
	var same int
	if e = s.db.QueryRow(`SELECT count(*) FROM records WHERE org='harbor' AND kind='customers' AND number=?`, number).Scan(&same); e != nil || same != 1 {
		t.Fatalf("number %s is used %d times (%v)", number, same, e)
	}
}

func TestAuditDetailHasChanges(t *testing.T) {
	s, _ := testStore(t)
	command(t, s, "morgan", record(t, s, "harbor-customer-beacon"), "edit-site", fields("site", "site-12", "contact", "Ada, facilities", "access", "Weekdays 09:00–16:00"))
	quote := command(t, s, "morgan", record(t, s, "harbor-request-beacon"), "quote", fields("discount", "500"))
	submitted := command(t, s, "morgan", quote, "submit", nil)
	entries, e := auditEntries(s.db, "harbor", submitted.ID, 10)
	if e != nil || len(entries) == 0 {
		t.Fatalf("%v %d", e, len(entries))
	}
	last := entries[0]
	if last.Action != "submit" || last.Kind != "quotations" || last.Number == "" || last.ActorName != "Morgan" || last.Origin != "human" {
		t.Fatalf("entry %+v", last)
	}
	var detail struct {
		Changes []struct {
			Field    string `json:"field"`
			From, To any
		} `json:"changes"`
	}
	if e = json.Unmarshal(last.Detail, &detail); e != nil || len(detail.Changes) == 0 {
		t.Fatalf("detail %s %v", last.Detail, e)
	}
	found := false
	for _, c := range detail.Changes {
		if c.Field == "status" && c.From == "draft" && c.To == submitted.Status {
			found = true
		}
	}
	if !found {
		t.Fatalf("the status change is missing: %s", last.Detail)
	}
	// A creation lists the fields it set, from nothing.
	created := entries[len(entries)-1]
	if !strings.Contains(string(created.Detail), `"from":null`) {
		t.Fatalf("creation detail %s", created.Detail)
	}
}

func TestTimeFlagsFollowTheClock(t *testing.T) {
	s, _ := testStore(t)
	saved := clock
	defer func() { clock = saved }()
	at := func(day string) {
		d, e := time.Parse("2006-01-02", day)
		if e != nil {
			t.Fatal(e)
		}
		clock = func() time.Time { return d.Add(9 * time.Hour) }
	}
	count := func(kind string, p func() (string, []any)) int {
		n, e := countWhere(s.db, "harbor", kind, p)
		if e != nil {
			t.Fatal(e)
		}
		return n
	}
	expiring := func() (string, []any) { return expiringSQL(7) }
	// The seed has its own open documents: the test measures what its three offers and invoices add.
	days := []string{"2026-12-01", "2026-12-10", "2027-02-01"}
	baseExpiring, baseOverdue := map[string]int{}, map[string]int{}
	for _, d := range days {
		at(d)
		baseExpiring[d], baseOverdue[d] = count("quotations", expiring), count("invoices", overdueSQL)
	}
	for i, d := range []string{"2026-12-05", "2026-12-12", "2027-01-30"} {
		q := Record{Org: "harbor", Kind: "quotations", Title: fmt.Sprintf("Offer %d", i), Status: "sent", CreatedBy: "test", Data: Object{"validUntil": d}}
		i := Record{Org: "harbor", Kind: "invoices", Title: fmt.Sprintf("Invoice %d", i), Status: "issued", CreatedBy: "test", Data: Object{"due": d, "direction": "customer"}}
		for _, r := range []*Record{&q, &i} {
			if e := insertRecord(s.db, r); e != nil {
				t.Fatal(e)
			}
		}
	}
	for i, d := range days {
		at(d)
		wantExpiring, wantOverdue := []int{1, 1, 0}[i], []int{0, 1, 3}[i]
		if n := count("quotations", expiring) - baseExpiring[d]; n != wantExpiring {
			t.Fatalf("expiring offers added on %s: %d, want %d", d, n, wantExpiring)
		}
		if n := count("invoices", overdueSQL) - baseOverdue[d]; n != wantOverdue {
			t.Fatalf("overdue invoices added on %s: %d, want %d", d, n, wantOverdue)
		}
	}
	// The seed's draft orders are due after seedToday: not late before it, late long after.
	at("2026-01-02")
	early := count("orders", lateSQL)
	at("2027-06-01")
	if late := count("orders", lateSQL); late < early+15 {
		t.Fatalf("late orders: %d in January 2026, %d in June 2027", early, late)
	}
}

func TestProjectionBackfillOfAnOlderFile(t *testing.T) {
	s, path := testStore(t)
	approvedOrder(t, s)
	var before int
	if e := s.db.QueryRow(`SELECT count(*) FROM order_lines`).Scan(&before); e != nil {
		t.Fatal(e)
	}
	// A v2 file written by H3 has the columns (migration 3 adds them) but no values, and whole
	// documents (the lean seed of H8 came later): the fixture's documents are written whole first.
	all, e := recordsWhere(s.db, `1=1`)
	if e != nil {
		t.Fatal(e)
	}
	for _, r := range all {
		if _, e = s.db.Exec(`UPDATE records SET data=? WHERE id=?`, encoded(r.Data), r.ID); e != nil {
			t.Fatal(e)
		}
	}
	for _, q := range []string{`UPDATE records SET created='',number='',search=''`, `DELETE FROM order_lines`, `DELETE FROM stock_levels`} {
		if _, e := s.db.Exec(q); e != nil {
			t.Fatal(e)
		}
	}
	s.db.Close()
	reopened, e2 := openStore(path)
	if e2 != nil {
		t.Fatal(e2)
	}
	s.db = reopened.db
	var empty, lines, levels int
	_ = s.db.QueryRow(`SELECT count(*) FROM records WHERE created='' OR search=''`).Scan(&empty)
	_ = s.db.QueryRow(`SELECT count(*) FROM order_lines`).Scan(&lines)
	_ = s.db.QueryRow(`SELECT count(*) FROM stock_levels`).Scan(&levels)
	if empty != 0 || lines != before || levels == 0 {
		t.Fatalf("after the backfill: %d empty rows, %d of %d lines, %d levels", empty, lines, before, levels)
	}
}
