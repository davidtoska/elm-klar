package main

import (
	"strings"
	"testing"
)

// What a person is offered on a record, and what its form starts with.

func offeredAction(answer Object, id string) Object {
	for _, a := range objects(answer, "actions") {
		if str(a, "id") == id {
			return a
		}
	}
	return nil
}

func fieldNamed(action Object, key string) Object {
	for _, f := range objects(action, "fields") {
		if str(f, "key") == key {
			return f
		}
	}
	return nil
}

// harbor-g1-3. A shipment starts with what is left to ship on its line, not with what the order is short of.
func TestAShipmentStartsWithWhatIsLeft(t *testing.T) {
	s, _ := testStore(t)
	get := reader(t, s)
	form := func(id string) (Object, Object) {
		t.Helper()
		_, answer := get("alex", "orders/"+id, 200)
		action := offeredAction(answer, "shipment")
		if action == nil {
			t.Fatal("no shipment is offered")
		}
		return fieldNamed(action, "line"), fieldNamed(action, "quantity")
	}
	// 12 lines of 10, 80 reserved: 40 are missing, more than any line. Nothing is filled in before a line
	// is chosen, and every choice says what is left on it.
	order := approvedOrder(t, s)
	line, quantity := form(order.ID)
	if options := objects(line, "options"); len(options) != 12 || str(quantity, "value") != "" || !strings.HasSuffix(str(options[0], "label"), " · 10 units") {
		t.Fatalf("%v, %q", options, str(quantity, "value"))
	}
	plan := func(line Object, quantity string) {
		t.Helper()
		command(t, s, "alex", record(t, s, order.ID), "shipment", fields("line", str(line, "id"), "quantity", quantity))
	}
	lines := objects(order.Data, "lines")
	plan(lines[0], "4")
	line, _ = form(order.ID)
	if options := objects(line, "options"); len(options) != 12 || !strings.HasSuffix(str(options[0], "label"), " · 6 units") {
		t.Fatalf("4 of 10 are planned: %v", options)
	}
	plan(lines[0], "6")
	line, _ = form(order.ID)
	if options := objects(line, "options"); len(options) != 11 {
		t.Fatalf("a line that is planned is not a choice: %v", options)
	}
	for _, l := range lines[1:] {
		plan(l, "10")
	}
	if _, answer := get("alex", "orders/"+order.ID, 200); offeredAction(answer, "shipment") != nil {
		t.Fatal("a delivery is offered with every line planned")
	}
	// Every order that is offered a shipment: one open line starts with what is left, more with nothing.
	_, answer := get("alex", "orders?pageSize=100&status=confirmed", 200)
	one := 0
	for _, row := range objects(answer, "items") {
		_, page := get("alex", "orders/"+str(row, "id"), 200)
		action := offeredAction(page, "shipment")
		if action == nil {
			continue
		}
		options, value := objects(fieldNamed(action, "line"), "options"), str(fieldNamed(action, "quantity"), "value")
		switch {
		case len(options) != 1 && value != "":
			t.Fatalf("%s: %d lines and %q", str(row, "id"), len(options), value)
		case len(options) == 0:
			t.Fatalf("%s: nothing to choose", str(row, "id"))
		case len(options) == 1:
			one++
			if want := " · " + value + " unit"; value == "" || !strings.Contains(str(options[0], "label"), want) {
				t.Fatalf("%s: %q for %v", str(row, "id"), value, options)
			}
		}
	}
	if one == 0 {
		t.Fatal("no order with one open line was read")
	}
}

// harbor-g1-4. Goods are handled in one's own warehouses: nothing else is offered, and the command is refused.
func TestWorkIsOfferedInOnesOwnWarehouses(t *testing.T) {
	s, _ := testStore(t)
	get := reader(t, s)
	order := approvedOrder(t, s)
	placed := placedPurchase(t, s, order)
	line := objects(order.Data, "lines")[0]
	oslo := command(t, s, "sam", record(t, s, order.ID), "shipment", fields("line", str(line, "id"), "quantity", "10"))
	at := func(r Record, warehouse string) Record {
		t.Helper()
		r.Data["warehouse"] = warehouse
		if _, e := s.db.Exec(`UPDATE records SET data=?, warehouse=? WHERE id=?`, encoded(r.Data), warehouse, r.ID); e != nil {
			t.Fatal(e)
		}
		return record(t, s, r.ID)
	}
	oslo = at(oslo, "harbor-warehouse-0")
	bergen := at(placed, "harbor-warehouse-1")
	for _, c := range []struct {
		who, path, action string
		offered           bool
	}{
		{"ingrid", "shipments/" + oslo.ID, "start-pick", false},
		{"sam", "shipments/" + oslo.ID, "start-pick", true},
		{"sam", "purchases/" + bergen.ID, "receive", false},
		{"ingrid", "purchases/" + bergen.ID, "receive", true},
		{"ingrid", "stock/harbor-batch-000", "adjust", true}, // off on its page, with the reason (J6)
	} {
		_, answer := get(c.who, c.path, 200)
		action := offeredAction(answer, c.action)
		if (action != nil) != c.offered {
			t.Errorf("%s on %s: %s offered is %v", c.who, c.path, c.action, action != nil)
		}
	}
	mustError(t, tryCommand(s, "ingrid", oslo, "start-pick", nil), "forbidden")
	mustError(t, tryCommand(s, "sam", bergen, "receive", fields("quantity", "1", "warehouse", "harbor-warehouse-1", "reason", "Counted")), "forbidden")
}

// harbor-g1-6. The log names the person and the role in the reader's language, and a code never stands alone.
func TestTheLogSaysWhoSwitchedInBothLanguages(t *testing.T) {
	for _, c := range [][3]string{
		{"Sam switched to Ellis (auditor)", "Sam switched to Ellis (auditor)", "Sam byttet til Ellis (revisor)"},
		{"Alex switched to Drew (admin)", "Alex switched to Drew (administrator)", "Alex byttet til Drew (administrator)"},
	} {
		said := summaryText("auth.switch", c[0])
		if en, nb := inLanguage(said, "en"), inLanguage(said, "nb"); en != c[1] || nb != c[2] {
			t.Errorf("%q and %q", en, nb)
		}
	}
	if nb := inLanguage(codeName("hold"), "nb"); nb != "Kvalitetssperre" {
		t.Error(nb)
	}
}
