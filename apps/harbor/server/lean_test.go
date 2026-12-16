package main

import (
	"strings"
	"testing"
)

// TestLeanSeedReadsAsWhole seeds the small company twice, once with whole documents and once
// lean (plan section 12, cut 1), and requires every record to read the same, the ledger reasons
// to read the same, the lean documents to be much smaller, and a saved record to be whole again.
func TestLeanSeedReadsAsWhole(t *testing.T) {
	seedLean = false
	whole := seededStore(t, seedToday, smallSeed)
	seedLean = true
	lean := seededStore(t, seedToday, smallSeed)

	all := func(s *Store) []Record {
		list, e := recordsWhere(s.db, `1=1 ORDER BY id`)
		if e != nil {
			t.Fatal(e)
		}
		return list
	}
	a, b := all(whole), all(lean)
	if len(a) != len(b) {
		t.Fatalf("records: whole %d, lean %d", len(a), len(b))
	}
	for i := range a {
		if encoded(a[i]) != encoded(b[i]) {
			t.Fatalf("%s reads differently:\nwhole %s\nlean  %s", a[i].ID, encoded(a[i]), encoded(b[i]))
		}
	}

	size := func(s *Store, where string) (n, bytes int) {
		if e := s.db.QueryRow(`SELECT count(*), coalesce(sum(length(data)),0) FROM records WHERE `+where).Scan(&n, &bytes); e != nil {
			t.Fatal(e)
		}
		return
	}
	_, wholeBytes := size(whole, `1=1`)
	_, leanBytes := size(lean, `1=1`)
	if leanBytes*10 > wholeBytes*6 {
		t.Errorf("lean documents %d bytes, whole %d: less than 40 %% saved", leanBytes, wholeBytes)
	}
	for _, kind := range []string{"orders", "purchases", "shipments", "stock", "invoices"} {
		if n, _ := size(lean, `kind='`+kind+`' AND data LIKE '%"~"%'`); n == 0 {
			t.Errorf("no lean %s", kind)
		}
	}
	if n, _ := size(lean, `kind='shipments' AND json_extract(data,'$."~"') LIKE '%A%' AND json_extract(data,'$."~"') LIKE '%L%'`); n == 0 {
		t.Error("no shipment reads its lines and allocations back")
	}

	reasons := func(s *Store, expression string) string {
		rows, e := s.db.Query(`SELECT ` + expression + ` FROM movements ORDER BY id`)
		if e != nil {
			t.Fatal(e)
		}
		defer rows.Close()
		var out strings.Builder
		for rows.Next() {
			var r string
			_ = rows.Scan(&r)
			out.WriteString(r + "\n")
		}
		return out.String()
	}
	if reasons(whole, "reason") != reasons(lean, movementReason) {
		t.Error("the ledger reasons read differently")
	}

	// One read through getRecord, then a save: the stored document is whole again.
	var id string
	if e := lean.db.QueryRow(`SELECT id FROM records WHERE org='harbor' AND kind='orders' AND json_extract(data,'$."~"') LIKE '%L%' ORDER BY id LIMIT 1`).Scan(&id); e != nil {
		t.Fatal(e)
	}
	order, e := getRecord(lean.db, "harbor", id)
	if e != nil {
		t.Fatal(e)
	}
	before := encoded(order.Data)
	if e = saveRecord(lean.db, &order); e != nil {
		t.Fatal(e)
	}
	var stored string
	_ = lean.db.QueryRow(`SELECT data FROM records WHERE id=?`, id).Scan(&stored)
	if strings.Contains(stored, `"~"`) || stored != before {
		t.Fatalf("saved document is not whole: %s", stored)
	}
	again, _ := getRecord(lean.db, "harbor", id)
	if encoded(again.Data) != before {
		t.Fatal("the saved order reads differently")
	}
}
