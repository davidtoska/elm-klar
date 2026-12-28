package main

import (
	"encoding/json"
	"fmt"
	"strings"
	"testing"
)

type importReply struct {
	Batch importBatch `json:"batch"`
	Items []importRow `json:"items"`
}

func importOf(t *testing.T, r reply, status int) importReply {
	t.Helper()
	expect(t, r, status)
	var out importReply
	if err := json.Unmarshal(r.raw, &out); err != nil {
		t.Fatal(err)
	}
	return out
}

// osloShipper is a customer whose first site is served by Oslo, with that site's address.
func osloShipper(t *testing.T, app *testApp) (id int64, street, postal string) {
	t.Helper()
	err := app.store.db.QueryRow(`SELECT c.id,a.street,a.postal_code FROM customers c JOIN addresses a ON a.customer_id=c.id
		WHERE c.active=1 AND a.kind='site' AND a.depot_id=1 AND a.active=1 AND a.id=(SELECT MIN(id) FROM addresses WHERE customer_id=c.id AND kind='site') ORDER BY c.id LIMIT 1`).Scan(&id, &street, &postal)
	if err != nil {
		t.Fatal(err)
	}
	return
}

func (c *client) importFile(customer int64, name, body string) reply {
	return c.upload(fmt.Sprintf("/api/imports?customer=%d", customer), fmt.Sprintf("import-%d", keyCounter.Add(1)), name, []byte(body))
}

const enHeader = "Recipient,Phone,Street,Postal code,Due,Window from,Window to,Weight (kg),Parcels,Cooled,Reference\n"

func TestImportParsesSeparatorsAndBom(t *testing.T) {
	for name, body := range map[string]string{
		"comma":         "Street,Postal code,Due,Window from,Window to,Weight,Parcels\n\"Kirkeveien 1, inngang B\",0366,2026-12-14,08:00,12:00,12.5,2\n",
		"semicolon":     "Street;Postal code;Due;Window from;Window to;Weight;Parcels\nKirkeveien 1, inngang B;0366;2026-12-14;08:00;12:00;12.5;2\n",
		"bom and CRLF":  "\xEF\xBB\xBFStreet;Postal code;Due;Window from;Window to;Weight;Parcels\r\nKirkeveien 1, inngang B;0366;2026-12-14;08:00;12:00;12,5;2\r\n\r\n",
		"other columns": "Colour,Street,Postal code,Due,From,To,Weight,Parcels\nred,\"Kirkeveien 1, inngang B\",0366,2026-12-14,8:00,12:00,12.5,2\n",
	} {
		lines, err := splitImport([]byte(body))
		if err != nil || len(lines) != 1 {
			t.Errorf("%s: %d lines, %v", name, len(lines), err)
			continue
		}
		in, found := parseCells(lines[0].cells, 1, "nb")
		if len(found) > 0 || lines[0].cells.Street != "Kirkeveien 1, inngang B" || in.WeightG != 12500 || in.Parcels != 2 || in.WindowFromMin != 480 {
			t.Errorf("%s: %+v %+v", name, in, found)
		}
	}
	tooMany := enHeader + strings.Repeat("A,,Kirkeveien 1,0366,2026-12-14,08:00,12:00,5,1,,\n", maxImportRows+1)
	for name, body := range map[string]string{
		"2001 rows": tooMany, "empty": "", "header only": enHeader, "missing column": "Street,Due\nA,2026-12-14\n", "latin-1": "Street\nStorgata \xe6\n",
	} {
		if _, err := splitImport([]byte(body)); err == nil || err.(*apiErr).Fields["file"] == "" || err.(*apiErr).FieldsNB["file"] == "" {
			t.Errorf("%s: %v", name, err)
		}
	}
	if lines, err := splitImport([]byte(strings.TrimSuffix(tooMany, "A,,Kirkeveien 1,0366,2026-12-14,08:00,12:00,5,1,,\n"))); err != nil || len(lines) != maxImportRows {
		t.Errorf("2000 rows: %d, %v", len(lines), err)
	}
}

func TestImportNorwegianHeaders(t *testing.T) {
	body := "Mottaker;Telefon;Gateadresse;Postnummer;Leveringsdato;Vindu fra;Vindu til;Vekt (kg);Kolli;Kjølt;Pris (kr)\n" +
		"Åse Bø;'+47 90000000;Kirkeveien 1;0366;14.12.2026;08.00;12.30;12,5;2;ja;149,50\n" +
		"Per;;Kirkeveien 1;0366;14.12.2026;08.00;12.30;1.234;2;;\n"
	lines, err := splitImport([]byte(body))
	if err != nil {
		t.Fatal(err)
	}
	in, found := parseCells(lines[0].cells, 1, "nb")
	if len(found) > 0 || in.DueOn != "2026-12-14" || in.WindowFromMin != 480 || in.WindowToMin != 750 || in.WeightG != 12500 || !in.Cooled || in.PriceMinor != 14950 || in.RecipientPhone != "+47 90000000" {
		t.Fatalf("%+v %+v", in, found)
	}
	_, found = parseCells(lines[1].cells, 1, "nb")
	if len(found) != 1 || found[0].Field != "weight" || !strings.Contains(found[0].NB, "uklart") || !strings.Contains(found[0].En, "1234") {
		t.Fatalf("1.234: %+v", found)
	}
	for text, want := range map[string]int{"0,500": 500, "1.2340": 1234, "1234": 1234000, "1 200": 1200000, "7,25": 7250} {
		if got, _, ok := importNumber(text); !ok || got != want {
			t.Errorf("%q: %d %v, want %d", text, got, ok, want)
		}
	}
	for _, text := range []string{"1.234", "12,345", "-1", "1e3", "abc", "1.2.3"} {
		if _, _, ok := importNumber(text); ok {
			t.Errorf("%q was read", text)
		}
	}
}

func TestImportRowProblems(t *testing.T) {
	app := newServer(t)
	shipper, street, postal := osloShipper(t, app)
	c := app.dispatcher()
	got := importOf(t, c.importFile(shipper, "rows.csv", enHeader+
		"Good,,"+street+","+postal+",2026-12-14,08:00,12:00,10,1,no,\n"+
		"Past,,"+street+","+postal+",2026-12-01,08:00,12:00,10,1,no,\n"+
		"Far,,Fjellveien 1,9990,2026-12-14,08:00,12:00,10,1,no,\n"+
		"Night,,"+street+","+postal+",2026-12-14,02:00,03:00,10,1,no,\n"+
		"Heavy,,"+street+","+postal+",2026-12-14,08:00,12:00,90000,1,perhaps,\n"+
		"Unread,,"+street+","+postal+",tomorrow,eight,12:00,x,0,no,\n"), 201)
	if got.Batch.Rows != 6 || got.Batch.Problems != 5 || got.Batch.NewAddresses != 0 || got.Batch.Status != "parsed" {
		t.Fatalf("batch: %+v", got.Batch)
	}
	for i, want := range [][]string{{}, {"dueOn"}, {"postalCode"}, {"windowFrom"}, {"weight", "cooled"}, {"dueOn", "windowFrom", "weight", "parcels"}} {
		if len(got.Items[i].Problems) != len(want) {
			t.Errorf("%s: %v, want %v", got.Items[i].RecipientName, got.Items[i].Problems, want)
		}
		for _, field := range want {
			if got.Items[i].Problems[field] == "" {
				t.Errorf("%s: no problem on %s: %v", got.Items[i].RecipientName, field, got.Items[i].Problems)
			}
		}
	}
	path := fmt.Sprintf("/api/imports/%d", got.Batch.ID)
	nb := importOf(t, c.send("GET", path, nil, "", "Accept-Language", "nb"), 200)
	if text := nb.Items[1].Problems["dueOn"]; !strings.Contains(text, "Leveringsdatoen er passert") {
		t.Errorf("in Norwegian: %q", text)
	}
	file := c.send("GET", path+"/problems.csv", nil, "", "Accept-Language", "nb")
	expect(t, file, 200)
	if text := string(file.raw); !strings.Contains(text, ";Problemer") || strings.Contains(text, "Good") || len(csvLines(file.raw)) != 6 {
		t.Errorf("problems file: %s", text)
	}
	if _, err := splitImport(file.raw); err != nil {
		t.Errorf("the problems file cannot be uploaded again: %v", err)
	}
	for _, lang := range []string{"en", "nb"} {
		template := c.send("GET", "/api/imports/template.csv", nil, "", "Accept-Language", lang)
		expect(t, template, 200)
		if lines, err := splitImport(template.raw); err != nil || len(lines) != 1 {
			t.Errorf("template %s: %v", lang, err)
		} else if _, found := parseCells(lines[0].cells, 1, lang); len(found) > 0 {
			t.Errorf("template %s: %+v", lang, found)
		}
	}
	// the whole file refused, and nothing kept
	before := scalar(t, app.store.db, "SELECT COUNT(*) FROM imports")
	expect(t, c.importFile(shipper, "rows.xlsx", enHeader), 422)
	expect(t, c.importFile(999999, "rows.csv", enHeader), 422)
	expect(t, c.importFile(shipper, "rows.csv", "a,b\n1,2\n"), 422)
	if after := scalar(t, app.store.db, "SELECT COUNT(*) FROM imports"); after != before {
		t.Errorf("a refused file left %d batches", after-before)
	}
}

func TestImportCreatesAddresses(t *testing.T) {
	app := newServer(t)
	shipper, street, postal := osloShipper(t, app)
	c := app.dispatcher()
	row := func(name, street string) string {
		return name + ",," + street + "," + postal + ",2026-12-14,08:00,12:00,10,1,no,\n"
	}
	count := func() int {
		return scalar(t, app.store.db, fmt.Sprintf("SELECT COUNT(*) FROM addresses WHERE customer_id=%d", shipper))
	}
	before := count()
	got := importOf(t, c.importFile(shipper, "new.csv", enHeader+row("Known", strings.ToUpper(street))+row("One", "Nyveien 77")+row("Two", " nyveien  77 ")+row("Three", "Nyveien 78")), 201)
	if got.Batch.NewAddresses != 2 || count() != before {
		t.Fatalf("new addresses %d, stored %d", got.Batch.NewAddresses, count()-before)
	}
	done := importOf(t, c.write("POST", fmt.Sprintf("/api/imports/%d/commit", got.Batch.ID), map[string]any{"version": got.Batch.Version}), 200)
	if done.Batch.Orders != 4 || count() != before+2 {
		t.Fatalf("orders %d, new addresses %d", done.Batch.Orders, count()-before)
	}
	if n := scalar(t, app.store.db, fmt.Sprintf("SELECT COUNT(DISTINCT address_id) FROM orders WHERE import_id=%d", got.Batch.ID)); n != 3 {
		t.Errorf("%d addresses in use, want 3", n)
	}
	if n := scalar(t, app.store.db, fmt.Sprintf("SELECT COUNT(*) FROM addresses WHERE customer_id=%d AND kind='recipient' AND (area_id IS NULL OR city='')", shipper)); n != 0 {
		t.Errorf("%d addresses without a place", n)
	}
}

func TestImportCommitOnce(t *testing.T) {
	app := newServer(t)
	shipper, street, postal := osloShipper(t, app)
	c := app.dispatcher()
	body := enHeader + "A,," + street + "," + postal + ",2026-12-14,08:00,12:00,10,1,no,\nB,,Nyveien 5," + postal + ",2026-12-15,08:00,12:00,3,1,yes,\n"
	got := importOf(t, c.importFile(shipper, "twice.csv", body), 201)
	path := fmt.Sprintf("/api/imports/%d", got.Batch.ID)
	send := map[string]any{"version": got.Batch.Version}
	expect(t, c.write("POST", path+"/commit", map[string]any{"version": got.Batch.Version + 5}), 409)
	first := importOf(t, c.send("POST", path+"/commit", send, "commit-once"), 200)
	importOf(t, c.send("POST", path+"/commit", send, "commit-once"), 200) // the replay
	if r := c.write("POST", path+"/commit", send); r.status != 409 || !strings.Contains(string(r.raw), "alreadyCommitted") {
		t.Fatalf("second commit: %d %s", r.status, r.raw)
	}
	for _, write := range []reply{c.write("PUT", path+"/rows", map[string]any{"version": first.Batch.Version, "rows": []any{}}), c.write("POST", path+"/discard", map[string]any{"version": first.Batch.Version})} {
		if write.status != 409 {
			t.Errorf("a write after the commit: %d %s", write.status, write.raw)
		}
	}
	if n := scalar(t, app.store.db, fmt.Sprintf("SELECT COUNT(*) FROM orders WHERE import_id=%d AND status='new'", got.Batch.ID)); n != 2 {
		t.Fatalf("%d orders", n)
	}
	list := c.get(fmt.Sprintf("/api/orders?import=%d", got.Batch.ID))
	expect(t, list, 200)
	if !strings.Contains(string(list.raw), `"total":2`) {
		t.Errorf("filtered list: %.300s", list.raw)
	}
	if n := scalar(t, app.store.db, fmt.Sprintf("SELECT COUNT(*) FROM klar_notifications WHERE kind='import' AND entity_id=%d", got.Batch.ID)); n != 1 {
		t.Errorf("%d notifications", n)
	}

	// who may, and in which depot
	for _, role := range []string{"viewer", "mechanic", "driver"} {
		who := app.withRole(role)
		expect(t, who.importFile(shipper, "a.csv", body), 403)
		for _, p := range []string{"/api/imports", path, path + "/problems.csv", "/api/imports/template.csv"} {
			expect(t, who.get(p), 403)
		}
		for _, p := range []string{"/commit", "/discard"} {
			expect(t, who.write("POST", path+p, send), 403)
		}
		expect(t, who.write("PUT", path+"/rows", send), 403)
	}
	bjorn := app.as("bjorn@fleet.test", "fleet-dispatcher-2")
	expect(t, bjorn.importFile(shipper, "a.csv", body), 403)
	other := importOf(t, app.manager().importFile(shipper, "manager.csv", body), 201)
	expect(t, bjorn.write("POST", fmt.Sprintf("/api/imports/%d/commit", other.Batch.ID), map[string]any{"version": other.Batch.Version}), 403)
	gone := importOf(t, app.manager().write("POST", fmt.Sprintf("/api/imports/%d/discard", other.Batch.ID), map[string]any{"version": other.Batch.Version}), 200)
	if gone.Batch.Status != "discarded" || gone.Batch.Orders != 0 {
		t.Errorf("discarded: %+v", gone.Batch)
	}
	expect(t, app.manager().write("POST", fmt.Sprintf("/api/imports/%d/commit", other.Batch.ID), map[string]any{"version": gone.Batch.Version}), 409)
}

func TestImportFixThenCommit(t *testing.T) {
	app := newServer(t)
	shipper, street, postal := osloShipper(t, app)
	c := app.dispatcher()
	got := importOf(t, c.importFile(shipper, "fix.csv", enHeader+
		"A,,"+street+","+postal+",2026-12-14,08:00,12:00,10,1,no,\nB,,"+street+","+postal+",2026-12-14,08:00,12:00,1.234,1,no,\nC,,"+street+","+postal+",2026-12-14,08:00,08:10,5,1,no,\n"), 201)
	path := fmt.Sprintf("/api/imports/%d", got.Batch.ID)
	if got.Batch.Problems != 2 || got.Items[1].Line != 3 {
		t.Fatalf("%+v", got)
	}
	fixed := got.Items[1].importCells
	fixed.Weight = "1.2340"
	row := map[string]any{"line": 3, "recipientName": fixed.RecipientName, "recipientPhone": "", "street": fixed.Street, "postalCode": fixed.PostalCode, "dueOn": fixed.DueOn,
		"windowFrom": fixed.WindowFrom, "windowTo": fixed.WindowTo, "weight": fixed.Weight, "volume": "", "parcels": "1", "cooled": "no", "price": "", "reference": "", "instructions": ""}
	after := importOf(t, c.write("PUT", path+"/rows", map[string]any{"version": got.Batch.Version, "rows": []any{row}}), 200)
	if after.Batch.Problems != 1 || len(after.Items[1].Problems) != 0 || after.Items[2].Problems["windowTo"] == "" {
		t.Fatalf("after the correction: %+v", after)
	}
	expect(t, c.write("PUT", path+"/rows", map[string]any{"version": got.Batch.Version, "rows": []any{row}}), 409)
	row["line"] = 99
	expect(t, c.write("PUT", path+"/rows", map[string]any{"version": after.Batch.Version, "rows": []any{row}}), 422)
	done := importOf(t, c.write("POST", path+"/commit", map[string]any{"version": after.Batch.Version}), 200)
	if done.Batch.Orders != 2 || done.Items[2].OrderID != nil || done.Items[1].OrderID == nil {
		t.Fatalf("committed: %+v", done)
	}
	if n := scalar(t, app.store.db, fmt.Sprintf("SELECT weight_g FROM orders WHERE id=%d", *done.Items[1].OrderID)); n != 1234 {
		t.Errorf("weight %d g", n)
	}
	// nothing valid is left to import
	none := importOf(t, c.importFile(shipper, "none.csv", enHeader+"A,,"+street+","+postal+",x,08:00,12:00,10,1,no,\n"), 201)
	expect(t, c.write("POST", fmt.Sprintf("/api/imports/%d/commit", none.Batch.ID), map[string]any{"version": none.Batch.Version}), 422)
}
