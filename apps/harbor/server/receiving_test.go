package main

import (
	"encoding/json"
	"strings"
	"testing"
)

// receivable is a placed purchase of 40 units and the id of its one line.
func receivable(t *testing.T, s *Store) (Record, string) {
	t.Helper()
	p := placedPurchase(t, s, approvedOrder(t, s))
	lines := purchaseLinesOf(p)
	id := str(lines[0], "id")
	if id == "" {
		id = "line-1"
	}
	return p, id
}

func receiveFields(line string, received, damaged int64, extra ...string) map[string]string {
	rows := []Object{{"line": line, "received": received, "damaged": damaged, "bin": "A-01"}}
	return fields(append([]string{"lines", encoded(rows), "warehouse", "harbor-warehouse-0"}, extra...)...)
}

func stageEvidence(t *testing.T, s *Store, p Record) string {
	t.Helper()
	a := Record{ID: newID("harbor-upload"), Org: "harbor", Kind: "attachments", Title: "photo.jpg", Status: "staged", Data: Object{"target": p.ID, "targetRevision": p.Revision}}
	if e := insertRecord(s.db, &a); e != nil {
		t.Fatal(e)
	}
	return a.ID
}

func TestReceiveLinesPostsBatchesPerLine(t *testing.T) {
	s, _ := testStore(t)
	p, line := receivable(t, s)
	evidence := stageEvidence(t, s, p)
	p = command(t, s, "sam", p, "receive-lines", receiveFields(line, 30, 5, "evidence", encoded([]string{evidence})))
	if p.Status != "partially received" || num(p.Data, "received") != 30 {
		t.Fatalf("%s %v", p.Status, p.Data["received"])
	}
	var usable, held, rows int64
	_ = s.db.QueryRow(`SELECT count(*) FROM movements m JOIN records b ON b.id=m.batch WHERE b.data LIKE ? AND m.kind='receipt'`, "%"+p.ID+"%").Scan(&rows)
	_ = s.db.QueryRow(`SELECT coalesce(sum(m.quantity),0) FROM movements m JOIN records b ON b.id=m.batch WHERE b.data LIKE ? AND b.status='available'`, "%"+p.ID+"%").Scan(&usable)
	_ = s.db.QueryRow(`SELECT coalesce(sum(m.quantity),0) FROM movements m JOIN records b ON b.id=m.batch WHERE b.data LIKE ? AND b.status='quarantined'`, "%"+p.ID+"%").Scan(&held)
	if rows != 2 || usable != 25 || held != 5 {
		t.Fatalf("movements %d usable %d held %d", rows, usable, held)
	}
	var projected int64
	_ = s.db.QueryRow(`SELECT received FROM purchase_lines WHERE purchase_id=?`, p.ID).Scan(&projected)
	if projected != 30 {
		t.Fatalf("projected received %d", projected)
	}
	if a := record(t, s, evidence); a.Status != "attached" || a.Parent != p.ID {
		t.Fatalf("evidence %s %s", a.Status, a.Parent)
	}
	p = command(t, s, "sam", p, "receive-lines", receiveFields(line, 10, 0))
	if p.Status != "received" {
		t.Fatalf("complete: %s", p.Status)
	}
	if broken := checkInvariants(s.db); len(broken) > 0 {
		t.Fatalf("%v", broken)
	}
}

func TestOverReceiptNeedsManagerReason(t *testing.T) {
	s, _ := testStore(t)
	p, line := receivable(t, s)
	// One unit above is within the tolerance (2 %, at least one).
	_, e := s.execute(actor("sam"), "purchases", p.ID, Command{ID: newID("test"), Action: "receive-lines", Revision: p.Revision, Fields: receiveFields(line, 45, 0)})
	problem, ok := e.(*Problem)
	if !ok || problem.Status != 422 || problem.Fields[lineKey(1, "received")] == "" {
		t.Fatalf("%v", e)
	}
	p = command(t, s, "sam", p, "receive-lines", receiveFields(line, 45, 0, "reason", "Supplier shipped a full pallet; manager agreed by phone."))
	if p.Status != "received" || !truthy(p.Data, "overReceipt") {
		t.Fatalf("%s %v", p.Status, p.Data)
	}
	if broken := checkInvariants(s.db); len(broken) > 0 {
		t.Fatalf("%v", broken)
	}
}

func TestDamagedNeedsEvidence(t *testing.T) {
	s, _ := testStore(t)
	p, line := receivable(t, s)
	_, e := s.execute(actor("sam"), "purchases", p.ID, Command{ID: newID("test"), Action: "receive-lines", Revision: p.Revision, Fields: receiveFields(line, 10, 2)})
	mustError(t, e, "validation")
	var n int
	_ = s.db.QueryRow(`SELECT count(*) FROM records WHERE kind='receipts' AND parent=?`, p.ID).Scan(&n)
	if n != 0 {
		t.Fatal("a refused receipt was posted")
	}
	// A file staged on another record is no evidence.
	other := stageEvidence(t, s, record(t, s, "harbor-customer-beacon"))
	_, e = s.execute(actor("sam"), "purchases", p.ID, Command{ID: newID("test"), Action: "receive-lines", Revision: p.Revision, Fields: receiveFields(line, 10, 2, "evidence", encoded([]string{other}))})
	mustError(t, e, "validation")
	// Damaged above received is refused on the row.
	_, e = s.execute(actor("sam"), "purchases", p.ID, Command{ID: newID("test"), Action: "receive-lines", Revision: p.Revision, Fields: receiveFields(line, 2, 3)})
	if pr, ok := e.(*Problem); !ok || pr.Fields[lineKey(1, "damaged")] == "" {
		t.Fatalf("%v", e)
	}
}

func TestScanResolvesEanAndSku(t *testing.T) {
	s, base := listServer(t)
	products, e := recordsWhere(s.db, `org='harbor' AND kind='products'`)
	if e != nil || len(products) < 8 {
		t.Fatal(e)
	}
	id, sku := products[7].ID, str(products[7].Data, "sku")
	ean := eanOf(sku)
	if len(ean) != 13 {
		t.Fatalf("ean %q", ean)
	}
	for _, code := range []string{ean, sku, strings.ToLower(sku)} {
		status, body := httpGetBody(t, base, "sam", "scan?code="+code)
		var got Object
		if status != 200 || json.Unmarshal([]byte(body), &got) != nil || str(got, "product") != id {
			t.Fatalf("%q: %d %s", code, status, body)
		}
	}
	if status, _ := httpGetBody(t, base, "sam", "scan?code=0000000000000"); status != 404 {
		t.Fatalf("unknown code: %d", status)
	}
}

func TestReceivingListScopedToWarehouses(t *testing.T) {
	s, base := listServer(t)
	p, _ := receivable(t, s)
	p.Data["warehouse"] = "harbor-warehouse-0"
	if e := saveRecord(s.db, &p); e != nil {
		t.Fatal(e)
	}
	warehouse := str(p.Data, "warehouse")
	ids := func(who string) map[string]bool {
		status, body := httpGetBody(t, base, who, "receiving?to=2099-01-01")
		var all struct {
			Items []expectedItem `json:"items"`
		}
		if status != 200 || json.Unmarshal([]byte(body), &all) != nil {
			t.Fatalf("%s: %d %s", who, status, body)
		}
		out := map[string]bool{}
		for _, it := range all.Items {
			out[it.ID] = true
			if who != "lin" && !contains(memberWarehouses(s.db, actor(who)), it.Warehouse) {
				t.Fatalf("%s sees %s in %s", who, it.ID, it.Warehouse)
			}
			if it.Kind == "purchases" && len(it.Lines) == 0 {
				t.Fatalf("%s has no open lines", it.ID)
			}
		}
		return out
	}
	lin := ids("lin")
	if !lin[p.ID] {
		t.Fatal("procurement does not see the new purchase")
	}
	sam, ingrid := ids("sam"), ids("ingrid")
	if sam[p.ID] != contains(memberWarehouses(s.db, actor("sam")), warehouse) || ingrid[p.ID] != contains(memberWarehouses(s.db, actor("ingrid")), warehouse) {
		t.Fatalf("scope of %s: sam %v ingrid %v", warehouse, sam[p.ID], ingrid[p.ID])
	}
	// A member outside the warehouse is refused the command with the warehouse named.
	if !sam[p.ID] || ingrid[p.ID] {
		t.Fatal("the Oslo purchase must be Sam's and not Ingrid's")
	}
	p = record(t, s, p.ID)
	_, e := s.execute(actor("ingrid"), "purchases", p.ID, Command{ID: newID("test"), Action: "receive-lines", Revision: p.Revision, Fields: receiveFields("line-1", 1, 0)})
	mustError(t, e, "forbidden")
}
