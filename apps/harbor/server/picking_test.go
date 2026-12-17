package main

import (
	"net/http"
	"net/http/httptest"
	"testing"
)

func httptestRequest(number string) *http.Request {
	r := httptest.NewRequest("GET", "/deliveries/"+number, nil)
	r.SetPathValue("number", number)
	return r
}

// releasedOrder is the approved order with its shipments created by `release`.
func releasedOrder(t *testing.T, s *Store) (Record, []Record) {
	t.Helper()
	order := approvedOrder(t, s)
	order = command(t, s, "sam", order, "release", nil)
	list, e := recordsWhere(s.db, `org='harbor' AND kind='shipments' AND parent=? ORDER BY id`, order.ID)
	if e != nil {
		t.Fatal(e)
	}
	return order, list
}

func TestReleaseCreatesShipmentsForReservedLines(t *testing.T) {
	s, _ := testStore(t)
	order, list := releasedOrder(t, s)
	if len(list) == 0 {
		t.Fatal("no shipment was created")
	}
	for _, sh := range list {
		if sh.Status != "planned" || str(sh.Data, "delivery") == "" || str(sh.Data, "delivery")[:4] != "DEL-" {
			t.Fatalf("%s %v", sh.Status, sh.Data)
		}
	}
	_, e := s.execute(actor("sam"), "orders", order.ID, Command{ID: newID("test"), Action: "release", Revision: record(t, s, order.ID).Revision})
	mustError(t, e, "nothingToRelease")
	if broken := checkInvariants(s.db); len(broken) > 0 {
		t.Fatalf("%v", broken)
	}
}

func TestPickLinesFirstInFirstOut(t *testing.T) {
	s, _ := testStore(t)
	_, list := releasedOrder(t, s)
	lines, e := pickLines(s.db, list[0])
	if e != nil || len(lines) == 0 {
		t.Fatalf("%v %v", lines, e)
	}
	var total int64
	for _, l := range lines {
		total += num(l, "toPick")
	}
	if total != num(list[0].Data, "quantity") {
		t.Fatalf("to pick %d of %d", total, num(list[0].Data, "quantity"))
	}
	// Oldest batch first: the first movement id of each listed batch never decreases.
	prev := int64(0)
	for _, l := range lines {
		var first int64
		_ = s.db.QueryRow(`SELECT COALESCE(min(id),0) FROM movements WHERE batch=?`, str(l, "batch")).Scan(&first)
		if first < prev {
			t.Fatalf("batch %s is newer than the one before it", str(l, "batch"))
		}
		prev = first
	}
	started := command(t, s, "sam", list[0], "start-pick", nil)
	if started.Status != "picking" || len(objects(started.Data, "pickLines")) != len(lines) {
		t.Fatalf("%s %v", started.Status, started.Data["pickLines"])
	}
}

func TestShortPickBackordersOrRefuses(t *testing.T) {
	s, _ := testStore(t)
	order, list := releasedOrder(t, s)
	sh := command(t, s, "sam", list[0], "start-pick", nil)
	lines, _ := pickLines(s.db, sh)
	q := num(sh.Data, "quantity")
	picks := encoded([]Object{{"batch": str(lines[0], "batch"), "quantity": q - 1}})
	_, e := s.execute(actor("sam"), "shipments", sh.ID, Command{ID: newID("test"), Action: "pack", Revision: sh.Revision, Fields: fields("reason", "Counted at the shelf.", "picks", picks)})
	mustError(t, e, "shortPick")
	if record(t, s, sh.ID).Status != "picking" {
		t.Fatal("a refused pick changed the shipment")
	}
	sh = command(t, s, "sam", sh, "pack", fields("reason", "Counted at the shelf.", "picks", picks, "short", "backorder"))
	if sh.Status != "packed" || num(sh.Data, "quantity") != q-1 {
		t.Fatalf("%s %v", sh.Status, sh.Data["quantity"])
	}
	rest, _ := recordsWhere(s.db, `org='harbor' AND kind='shipments' AND parent=? AND status='planned' AND json_extract(data,'$.backorderOf')=?`, order.ID, sh.ID)
	if len(rest) != 1 || num(rest[0].Data, "quantity") != 1 || !truthy(record(t, s, order.ID).Data, "short") {
		t.Fatalf("backorder %d", len(rest))
	}
	sh = command(t, s, "sam", sh, "dispatch", fields("reason", "Loaded."))
	if sh.Status != "dispatched" {
		t.Fatal(sh.Status)
	}
	if broken := checkInvariants(s.db); len(broken) > 0 {
		t.Fatalf("%v", broken)
	}
}

func holdBatchOf(t *testing.T, s *Store, sh Record) {
	t.Helper()
	lines, _ := pickLines(s.db, sh)
	if _, e := s.db.Exec(`UPDATE records SET status='quarantined' WHERE id=?`, str(lines[0], "batch")); e != nil {
		t.Fatal(e)
	}
}

func TestHeldBatchRefusesPack(t *testing.T) {
	s, _ := testStore(t)
	_, list := releasedOrder(t, s)
	holdBatchOf(t, s, list[0])
	_, e := s.execute(actor("sam"), "shipments", list[0].ID, Command{ID: newID("test"), Action: "pack", Revision: list[0].Revision, Fields: fields("reason", "Picked.")})
	if p, ok := e.(*Problem); !ok || (p.Code != "heldBatch" && p.Code != "stockUnavailable") {
		t.Fatalf("%#v", e)
	}
}

func TestDeliveryGroupMoveIsAllOrNothing(t *testing.T) {
	s, _ := testStore(t)
	_, list := releasedOrder(t, s)
	number := str(list[0].Data, "delivery")
	var group []Record
	for _, sh := range list {
		if str(sh.Data, "delivery") == number {
			group = append(group, sh)
		}
	}
	run := func(action string, f map[string]string) error {
		tx, e := s.db.Begin()
		if e != nil {
			t.Fatal(e)
		}
		defer tx.Rollback()
		if _, e = executeGroup(tx, actor("sam"), number, Command{ID: newID("test"), Action: action, Fields: f}); e != nil {
			return e
		}
		return tx.Commit()
	}
	if e := run("start-pick", nil); e != nil {
		t.Fatal(e)
	}
	for _, sh := range group {
		if record(t, s, sh.ID).Status != "picking" {
			t.Fatal("the group did not move together")
		}
	}
	if len(group) > 1 {
		holdBatchOf(t, s, group[len(group)-1])
		if e := run("pack", fields("reason", "Picked.")); e == nil {
			t.Fatal("a held batch did not refuse")
		}
		for _, sh := range group {
			if record(t, s, sh.ID).Status != "picking" {
				t.Fatal("a refused group move changed a shipment")
			}
		}
	}
}

func TestDeliveryNoteListsBatchesInCustomerLanguage(t *testing.T) {
	s, _ := testStore(t)
	_, list := releasedOrder(t, s)
	c := &Ctx{s: &Server{store: s}, a: actor("sam")}
	c.r = httptestRequest(str(list[0].Data, "delivery"))
	out, e := c.deliveryNote()
	if e != nil {
		t.Fatal(e)
	}
	note := out.(Object)
	lines := note["lines"].([]Object)
	if len(lines) == 0 || len(lines[0]["batches"].([]Object)) == 0 || (note["language"] != "en" && note["language"] != "nb") {
		t.Fatalf("%v", note)
	}
}
