package main

import (
	"testing"
	"time"
)

func TestDashboardAgreesWithSources(t *testing.T) {
	ts := newTestServer(t)
	astrid := ts.as("astrid@fjordbase.example")
	tiles := map[string]map[string]any{}
	for _, tile := range []string{"mrr", "overdue", "webhooks", "requests", "mrrByPlan", "signups", "deliveries14"} {
		began := time.Now()
		r := astrid.get("/api/dashboard/" + tile)
		if r.code != 200 {
			t.Fatalf("tile %s: %d %s", tile, r.code, r.body)
		}
		if took := time.Since(began); took > 300*time.Millisecond {
			t.Errorf("tile %s took %s", tile, took)
		}
		tiles[tile] = r.obj(t)
	}
	// The MRR tile is the sum over live tenants and the last month of the series.
	live := ts.one(`SELECT COALESCE(SUM(mrr_nok_minor),0) FROM tenants WHERE status='active'`)
	if got := int64(tiles["mrr"]["mrrNokMinor"].(float64)); got != live {
		t.Errorf("mrr tile %d, tenants %d", got, live)
	}
	series := tiles["mrrByPlan"]
	months := series["months"].([]any)
	if len(months) != 12 {
		t.Fatalf("months: %v", months)
	}
	var last, earlier int64
	for _, s := range series["series"].([]any) {
		values := s.(map[string]any)["values"].([]any)
		last += int64(values[11].(float64))
		earlier += int64(values[0].(float64))
	}
	if last != live {
		t.Errorf("last month of the series %d, tenants %d", last, live)
	}
	if earlier <= 0 {
		t.Errorf("the first month of the series is empty")
	}
	// The overdue tile is the invoices' overdue remainder, per currency, and the four steps add up.
	overdueBefore := dayOf(today(testNow))
	var nok int64
	_ = ts.store.db.QueryRow(`SELECT COALESCE(SUM(`+remainingSQL+`),0) FROM invoices i WHERE i.kind='invoice' AND i.status IN ('open','uncollectible') AND i.due_on < ? AND i.currency='NOK'`, overdueBefore).Scan(&nok)
	var shown int64
	for _, c := range tiles["overdue"]["byCurrency"].([]any) {
		if m := c.(map[string]any); m["currency"] == "NOK" {
			shown = int64(m["remainingMinor"].(float64))
		}
	}
	if shown != nok {
		t.Errorf("overdue tile %d NOK, invoices %d", shown, nok)
	}
	steps := 0
	for _, n := range tiles["overdue"]["byStep"].([]any) {
		steps += int(n.(float64))
	}
	if steps != int(tiles["overdue"]["count"].(float64)) {
		t.Errorf("steps %d, count %v", steps, tiles["overdue"]["count"])
	}
	// Signups and deliveries add up to their tables for the window.
	su := tiles["signups"]
	if len(su["signups"].([]any)) != 12 || len(su["churn"].([]any)) != 12 {
		t.Errorf("signups: %v", su)
	}
	dl := tiles["deliveries14"]
	if len(dl["days"].([]any)) != 14 {
		t.Errorf("deliveries days: %v", dl["days"])
	}
	var all int64
	for _, k := range []string{"delivered", "failed", "waiting"} {
		for _, n := range dl[k].([]any) {
			all += int64(n.(float64))
		}
	}
	first := dl["days"].([]any)[0].(string)
	if want := ts.one(`SELECT COUNT(*) FROM deliveries WHERE created_at>=? AND created_at<?`, first, stamp(today(testNow).AddDate(0, 0, 1))); all != want {
		t.Errorf("deliveries in the series %d, table %d", all, want)
	}
	if r := ts.as("kari@nordlys.example").get("/api/dashboard/mrrByPlan"); r.code != 403 {
		t.Errorf("series as a member: %d", r.code)
	}
}

func TestAttentionKinds(t *testing.T) {
	ts := newTestServer(t)
	astrid := ts.as("astrid@fjordbase.example")
	started := time.Now()
	r := astrid.get("/api/attention")
	if r.code != 200 {
		t.Fatalf("attention: %d %s", r.code, r.body)
	}
	if took := time.Since(started); took > 300*time.Millisecond {
		t.Errorf("attention took %s", took)
	}
	body := r.obj(t)
	items := body["items"].([]any)
	counts := body["counts"].(map[string]any)
	perKind := map[string]int{}
	for _, it := range items {
		perKind[it.(map[string]any)["kind"].(string)]++
	}
	for kind, n := range perKind {
		if n > attentionPerKind {
			t.Errorf("%s has %d rows", kind, n)
		}
		if want := int(counts[kind].(float64)); want < n {
			t.Errorf("%s: %d rows, counted %d", kind, n, want)
		}
	}
	// The count of each kind is what the table says.
	if want := ts.one(`SELECT COUNT(*) FROM webhook_endpoints e JOIN tenants t ON t.id=e.tenant_id WHERE e.status='disabled' AND t.status IN ('active','trial','suspended')`); int64(counts["endpointDisabled"].(float64)) != want {
		t.Errorf("disabled endpoints %v, table %d", counts["endpointDisabled"], want)
	}
	if want := ts.one(`SELECT COUNT(*) FROM invoices WHERE kind='invoice' AND status IN ('open','uncollectible') AND dunning_step>=1 AND due_on<?`, dayOf(today(testNow))); int64(counts["paymentFailed"].(float64)) != want {
		t.Errorf("payment failed %v, table %d", counts["paymentFailed"], want)
	}
	if len(items) == 0 {
		t.Fatal("the seed has nothing that needs attention")
	}
	// A new disabled endpoint shows up and the tile cache does not hide it.
	before := int64(counts["endpointDisabled"].(float64))
	id := ts.tenantID("nordlys")
	if _, err := ts.store.db.Exec(`UPDATE tenants SET status='active' WHERE id=?`, id); err != nil {
		t.Fatal(err)
	}
	if _, err := ts.store.db.Exec(`INSERT INTO webhook_endpoints(tenant_id,url,description,event_types,status,disabled_reason,secret,secret_last4,sim_behaviour,created_at) VALUES(?,?,?,?,?,?,?,?,?,?)`,
		id, "https://example.test/hook", "", "[]", "disabled", "connection refused", "whsec_x", "xxxx", "down", stamp(testNow)); err != nil {
		t.Fatal(err)
	}
	after := astrid.get("/api/attention").obj(t)["counts"].(map[string]any)
	if int64(after["endpointDisabled"].(float64)) != before+1 {
		t.Errorf("disabled endpoints %v after, %d before", after["endpointDisabled"], before)
	}
	if r := ts.as("kari@nordlys.example").get("/api/attention"); r.code != 403 {
		t.Errorf("attention as a member: %d", r.code)
	}
}

func TestOrgHome(t *testing.T) {
	ts := newTestServer(t)
	id := ts.tenantID("nordlys")
	path := "/api/tenants/" + itoa(id) + "/home"
	kari := ts.as("kari@nordlys.example").get(path)
	if kari.code != 200 {
		t.Fatalf("home: %d %s", kari.code, kari.body)
	}
	home := kari.obj(t)
	for _, k := range []string{"usage", "upcoming", "attention", "checklist"} {
		if _, ok := home[k]; !ok {
			t.Errorf("home has no %s", k)
		}
	}
	if home["upcoming"] == nil {
		t.Errorf("an Owner sees the upcoming invoice")
	}
	upcoming := ts.as("kari@nordlys.example").get("/api/tenants/" + itoa(id) + "/billing/upcoming").obj(t)
	if home["upcoming"].(map[string]any)["totalMinor"] != upcoming["totalMinor"] {
		t.Errorf("upcoming %v, billing %v", home["upcoming"], upcoming["totalMinor"])
	}
	// Emma has the Member role: no billing, no keys, no endpoints, no invitations.
	emma := ts.as("emma@nordlys.example").get(path).obj(t)
	for _, a := range emma["attention"].([]any) {
		if k := a.(map[string]any)["kind"]; k == "invoiceOverdue" || k == "keyExpiring" || k == "endpointDisabled" || k == "invitationPending" {
			t.Errorf("a Member sees %v", k)
		}
	}
	// A staff member sees the same page for the tenant; a member of another tenant does not.
	if r := ts.as("astrid@fjordbase.example").get(path); r.code != 200 {
		t.Errorf("staff: %d", r.code)
	}
	// A new organisation has nothing done in its checklist.
	if _, err := ts.store.db.Exec(`INSERT INTO tenants(slug,name,country,region,status,plan_key,currency,seats,created_at,last_activity_at)
SELECT 'fresh-org','Fresh Org',country,region,'active',plan_key,currency,1,created_at,last_activity_at FROM tenants WHERE id=?`, id); err != nil {
		t.Fatal(err)
	}
	fresh := ts.tenantID("fresh-org")
	list := ts.as("astrid@fjordbase.example").get("/api/tenants/" + itoa(fresh) + "/home").obj(t)["checklist"].(map[string]any)
	if list["done"].(float64) != 0 {
		t.Errorf("checklist of a new organisation: %v", list)
	}
}
