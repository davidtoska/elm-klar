package main

import (
	"encoding/json"
	"strings"
	"testing"
)

func createCustomer(s *Store, who string, f map[string]string) (Outcome, error) {
	return s.execute(actor(who), "customers", "", Command{ID: newID("test"), Action: "create", Fields: f})
}

func TestCustomerDuplicateOrganisationNumber(t *testing.T) {
	s, _ := testStore(t)
	_, e := createCustomer(s, "morgan", fields("title", "Bad number AS", "orgNumber", "987654008"))
	mustError(t, e, "validation")
	if e.(*Problem).Fields["orgNumber"] == "" {
		t.Fatalf("the check digit lands on orgNumber: %#v", e)
	}
	out, e := createCustomer(s, "morgan", fields("title", "Fjell Kontor AS", "orgNumber", "987 654 007", "segment", "public", "creditLimit", "50000000", "paymentTerms", "30"))
	if e != nil {
		t.Fatal(e)
	}
	created := record(t, s, out.Record)
	if str(created.Data, "orgNumber") != "987654007" || created.Customer != created.ID || num(created.Data, "creditLimit") != 50_000_000 {
		t.Fatalf("created %#v", created)
	}
	_, e = createCustomer(s, "noor", fields("title", "Fjell Kontor Two AS", "orgNumber", "987654007"))
	mustError(t, e, "validation")
	if !strings.Contains(e.(*Problem).Fields["orgNumber"], "already") {
		t.Fatalf("duplicate lands on orgNumber: %#v", e)
	}
	// The seed's own number is a duplicate too, and an edit keeps the customer's own number.
	beacon := record(t, s, "harbor-customer-beacon")
	_, e = createCustomer(s, "morgan", fields("title", "Copy AS", "orgNumber", str(beacon.Data, "orgNumber")))
	mustError(t, e, "validation")
	edited := command(t, s, "morgan", beacon, "edit", fields("title", "Beacon Offices AS", "orgNumber", str(beacon.Data, "orgNumber"), "segment", "private"))
	if edited.Title != "Beacon Offices AS" || edited.Revision != beacon.Revision+1 {
		t.Fatalf("edit %#v", edited)
	}
	// Ellis (auditor) may not create.
	_, e = createCustomer(s, "ellis", fields("title", "Nope AS", "orgNumber", "987654015"))
	if p, ok := e.(*Problem); !ok || p.Status != 403 {
		t.Fatalf("auditor create: %#v", e)
	}
}

func TestCustomerConflictReturnsCurrent(t *testing.T) {
	s, _ := testStore(t)
	beacon := record(t, s, "harbor-customer-beacon")
	command(t, s, "noor", beacon, "edit", fields("title", "Beacon Offices (Noor)", "orgNumber", str(beacon.Data, "orgNumber")))
	_, e := s.execute(actor("morgan"), "customers", beacon.ID, Command{ID: newID("test"), Action: "edit", Revision: beacon.Revision, Fields: fields("title", "Beacon (Morgan)", "orgNumber", str(beacon.Data, "orgNumber"))})
	mustError(t, e, "conflict")
	p := e.(*Problem)
	if p.Status != 409 || p.Current == nil {
		t.Fatalf("conflict %#v", p)
	}
	if current, ok := p.Current.(*Record); !ok || current.Title != "Beacon Offices (Noor)" || current.Revision != beacon.Revision+1 {
		t.Fatalf("current %#v", p.Current)
	}
	held := command(t, s, "priya", record(t, s, beacon.ID), "hold", fields("reason", "Unpaid since October"))
	if held.Status != "on hold" || !contains(strings.Fields(flagsFor(held)), "hold") {
		t.Fatalf("hold %#v", held)
	}
	released := command(t, s, "priya", held, "release", fields("reason", "Paid"))
	if released.Status != "active" {
		t.Fatalf("release %#v", released)
	}
}

func TestSiteAccessParsesOldText(t *testing.T) {
	for _, c := range []struct {
		text     string
		days     []int
		from, to int
	}{
		{"Weekdays 09:00–16:00", []int{1, 2, 3, 4, 5}, 540, 960},
		{"09–16", []int{1, 2, 3, 4, 5}, 540, 960},
		{"Mon-Sat 7-15", []int{1, 2, 3, 4, 5, 6}, 420, 900},
		{"Daily 08.00-20.30", []int{1, 2, 3, 4, 5, 6, 7}, 480, 1230},
		{"Tue, Thu 10:00-12:00", []int{2, 4}, 600, 720},
	} {
		days, from, to, ok := parseAccess(c.text)
		if !ok || from != c.from || to != c.to || len(days) != len(c.days) {
			t.Fatalf("%q: %v %d %d %v", c.text, days, from, to, ok)
		}
		for i := range days {
			if days[i] != c.days[i] {
				t.Fatalf("%q: days %v", c.text, days)
			}
		}
	}
	for _, bad := range []string{"", "whenever", "16-09", "Someday 09-16"} {
		if _, _, _, ok := parseAccess(bad); ok {
			t.Fatalf("%q parsed", bad)
		}
	}
	s, _ := testStore(t)
	beacon := record(t, s, "harbor-customer-beacon")
	after := command(t, s, "morgan", beacon, "edit-site", fields("site", "site-12", "contact", "Ada", "access", "Mon-Fri 07:30-15:00"))
	for _, site := range objects(after.Data, "sites") {
		if str(site, "id") == "site-12" && (num(site, "accessFrom") != 450 || num(site, "accessTo") != 900) {
			t.Fatalf("site-12 %#v", site)
		}
	}
	_, e := s.execute(actor("morgan"), "customers", beacon.ID, Command{ID: newID("test"), Action: "edit-site", Revision: after.Revision, Fields: fields("site", "site-01", "contact", "Ada", "access", "whenever")})
	mustError(t, e, "validation")
	// set-sites: a site without a contact is refused while the customer has open quotations.
	command(t, s, "morgan", record(t, s, "harbor-request-beacon"), "quote", fields("discount", "500"))
	current := record(t, s, beacon.ID)
	sites, _ := json.Marshal([]Object{{"name": "HQ", "postcode": "0150", "contact": "Ada", "access": "Weekdays 08-16"}, {"name": "Store", "postcode": "0151", "contact": "", "access": "Weekdays 08-16"}})
	_, e = s.execute(actor("morgan"), "customers", beacon.ID, Command{ID: newID("test"), Action: "set-sites", Revision: current.Revision, Fields: fields("sites", string(sites))})
	mustError(t, e, "validation")
	if e.(*Problem).Fields["sites.1.contact"] == "" {
		t.Fatalf("the problem names the row: %#v", e)
	}
}

func TestCustomerExposure(t *testing.T) {
	s, base := listServer(t)
	beacon := record(t, s, "harbor-customer-beacon")
	want, e := customerExposure(s.db, "harbor", beacon)
	if e != nil {
		t.Fatal(e)
	}
	var invoices, orders int64
	_ = s.db.QueryRow(`SELECT COALESCE(SUM(COALESCE(json_extract(data,'$.gross'),0)-COALESCE(json_extract(data,'$.paid'),0)),0) FROM records WHERE org='harbor' AND kind='invoices' AND customer=? AND status NOT IN ('settled','cancelled','draft','rejected','paid')`, beacon.ID).Scan(&invoices)
	_ = s.db.QueryRow(`SELECT COALESCE(SUM(amount_nok),0) FROM records WHERE org='harbor' AND kind='orders' AND customer=? AND status IN ('confirmed','fulfilling','on hold') AND flags NOT LIKE '%fin:invoiced%'`, beacon.ID).Scan(&orders)
	if want != invoices+orders+orders/4 {
		t.Fatalf("exposure %d, want %d + %d * 1.25", want, invoices, orders)
	}
	client := clientFor(t, base, "morgan", "harbor")
	response := httpCall(t, client, "GET", base+"/api/v1/scope/harbor/morgan/customers/"+beacon.ID, nil)
	var detail struct {
		View map[string]any `json:"view"`
	}
	_ = json.NewDecoder(response.Body).Decode(&detail)
	response.Body.Close()
	if detail.View == nil || int64(detail.View["exposure"].(float64)) != want || int64(detail.View["creditLimit"].(float64)) != num(beacon.Data, "creditLimit") {
		t.Fatalf("view %#v", detail.View)
	}
	// The list: computed columns on the page and the overdue filter.
	status, page := getList(t, base, "morgan", "scope/harbor/morgan/customers?q=Beacon&pageSize=10")
	if status != 200 || page.Total < 1 || page.Items[0]["city"] == nil || page.Items[0]["openOrders"] == nil || page.Items[0]["balanceDue"] == nil {
		t.Fatalf("list %d %#v", status, page.Items)
	}
	status, overdue := getList(t, base, "morgan", "scope/harbor/morgan/customers?overdue=true&pageSize=100")
	if status != 200 || overdue.Total < 1 {
		t.Fatalf("overdue %d %d %v", status, overdue.Total, overdue.Code)
	}
	for _, row := range overdue.Items {
		where, args := overdueSQL()
		var n int
		_ = s.db.QueryRow(`SELECT count(*) FROM records WHERE org='harbor' AND customer=? AND `+where, append([]any{row["id"]}, args...)...).Scan(&n)
		if n == 0 {
			t.Fatalf("%v has no overdue invoice", row["id"])
		}
	}
}
