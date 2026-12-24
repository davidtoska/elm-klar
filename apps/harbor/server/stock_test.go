package main

import (
	"encoding/json"
	"testing"
)

// batchIn is an available batch of the warehouse with a positive balance.
func batchIn(t *testing.T, s *Store, warehouse string, reserved bool) Record {
	t.Helper()
	query := `SELECT b.id FROM records b WHERE b.org='harbor' AND b.kind='stock' AND b.status='available' AND b.warehouse=?`
	if reserved {
		query += ` AND EXISTS (SELECT 1 FROM reservations x WHERE x.batch=b.id AND x.quantity>0)`
	} else {
		query += ` AND NOT EXISTS (SELECT 1 FROM reservations x WHERE x.batch=b.id) AND (SELECT sum(quantity) FROM movements m WHERE m.batch=b.id)>5`
	}
	var id string
	if e := s.db.QueryRow(query+` ORDER BY b.id LIMIT 1`, warehouse).Scan(&id); e != nil {
		t.Fatalf("no batch in %s (reserved %v): %v", warehouse, reserved, e)
	}
	return record(t, s, id)
}

func TestWarehouseScopeRefusesOtherWarehouse(t *testing.T) {
	s, _ := testStore(t)
	oslo := batchIn(t, s, "harbor-warehouse-0", false)
	// Ingrid works in Bergen only: the count of an Oslo batch is refused, naming the warehouse.
	_, e := s.execute(actor("ingrid"), "stock", oslo.ID, Command{ID: newID("test"), Action: "adjust", Revision: oslo.Revision, Fields: fields("difference", "1", "reason", "Counted again.")})
	mustError(t, e, "forbidden")
	var title string
	_ = s.db.QueryRow(`SELECT title FROM records WHERE id='harbor-warehouse-0'`).Scan(&title)
	if p := e.(*Problem); p.Status != 403 || title == "" || !contains([]string{inLanguage(p.Message, "en")}, "Your warehouse list does not include "+title+".") {
		t.Fatalf("message %q, warehouse %q", p.Message, title)
	}
	var rows int
	_ = s.db.QueryRow(`SELECT count(*) FROM klar_audit WHERE entity_id=? AND action='adjust'`, oslo.ID).Scan(&rows)
	if rows != 0 {
		t.Fatal("a refused command left an audit row")
	}
	// Sam works in Oslo: the same command goes through.
	command(t, s, "sam", oslo, "adjust", fields("difference", "1", "reason", "Counted again."))
	// Receiving a purchase names the warehouse in the command's own field.
	var pid string
	if e := s.db.QueryRow(`SELECT id FROM records WHERE org='harbor' AND kind='purchases' AND status IN ('placed','acknowledged','partially received','delayed') ORDER BY id LIMIT 1`).Scan(&pid); e != nil {
		t.Fatal(e)
	}
	purchase := record(t, s, pid)
	_, e = s.execute(actor("ingrid"), "purchases", purchase.ID, Command{ID: newID("test"), Action: "receive", Revision: purchase.Revision, Fields: fields("quantity", "40", "warehouse", "harbor-warehouse-0", "reason", "Counted.")})
	mustError(t, e, "forbidden")
}

func TestHoldShowsAffectedReservations(t *testing.T) {
	s, base := listServer(t)
	batch := batchIn(t, s, "harbor-warehouse-0", true)
	var want, units int64
	if e := s.db.QueryRow(`SELECT count(*),coalesce(sum(quantity),0) FROM reservations WHERE batch=? AND quantity>0`, batch.ID).Scan(&want, &units); e != nil {
		t.Fatal(e)
	}
	view := func() map[string]any {
		_, out := httpGetBody(t, base, "jamie", "stock/"+batch.ID)
		var all map[string]any
		if e := json.Unmarshal([]byte(out), &all); e != nil {
			t.Fatal(e)
		}
		return all["view"].(map[string]any)
	}
	v := view()
	affected := v["affected"].(map[string]any)
	if int64(affected["orders"].(float64)) != want || int64(affected["units"].(float64)) != units || want == 0 {
		t.Fatalf("affected %v, reservations %d units %d", affected, want, units)
	}
	if len(v["reservations"].([]any)) != int(want) {
		t.Fatalf("reservations %v", v["reservations"])
	}
	ledger := v["ledger"].([]any)
	if len(ledger) == 0 || int64(ledger[len(ledger)-1].(map[string]any)["balance"].(float64)) != int64(v["onHand"].(float64)) {
		t.Fatalf("the last running balance is not the balance: %v", v["onHand"])
	}
	held := command(t, s, "jamie", batch, "hold", fields("reason", "Supplier recall notice."))
	if held.Status != "quarantined" {
		t.Fatal(held.Status)
	}
	// Holding keeps the reservations visible (the catalogue promises it).
	if got := int64(view()["affected"].(map[string]any)["orders"].(float64)); got != want {
		t.Fatalf("after the hold %d, before %d", got, want)
	}
	var level int64
	if e := s.db.QueryRow(`SELECT held FROM stock_levels WHERE org='harbor' AND product=? AND warehouse=?`, str(batch.Data, "product"), "harbor-warehouse-0").Scan(&level); e != nil || level <= 0 {
		t.Fatalf("the levels row did not change: %d %v", level, e)
	}
}

func TestLedgerFilteredSum(t *testing.T) {
	s, base := listServer(t)
	for _, filter := range []string{"kind=receipt", "kind=count", "warehouse=harbor-warehouse-0&kind=shipment"} {
		_, out := getList(t, base, "taylor", "movements?limit=5&"+filter)
		var want int64
		query := `SELECT coalesce(sum(quantity),0) FROM movements WHERE org='harbor' AND kind=?`
		args := []any{}
		switch filter {
		case "kind=receipt":
			args = append(args, "receipt")
		case "kind=count":
			args = append(args, "count")
		default:
			query += ` AND warehouse='harbor-warehouse-0'`
			args = append(args, "shipment")
		}
		if e := s.db.QueryRow(query, args...).Scan(&want); e != nil {
			t.Fatal(e)
		}
		if out.Sum == nil || *out.Sum != want || out.Total == 0 {
			t.Fatalf("%s: sum %v, want %d, total %d", filter, out.Sum, want, out.Total)
		}
	}
}
