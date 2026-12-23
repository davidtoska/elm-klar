package main

import "testing"

func TestBandsOrdering(t *testing.T) {
	s, ts := newTestServer(t, smallSeed.employees)
	payroll := signIn(t, ts.URL, "payroll@people.example", "people-payroll-1")
	hr := signIn(t, ts.URL, "hr@people.example", "people-hr-1")
	got := payroll.get("/api/pay/bands?currency=NOK")
	if got.status != 200 || got.body["editable"] != true {
		t.Fatalf("bands: %d %s", got.status, got.raw)
	}
	rows := got.body["rows"].([]any)
	if len(rows) != 56 {
		t.Fatalf("%d bands in NOK, want 56", len(rows))
	}
	first := rows[0].(map[string]any)
	row := func(lo, mid, hi float64) map[string]any {
		return map[string]any{"id": first["id"], "minMinor": lo, "midMinor": mid, "maxMinor": hi, "version": first["version"]}
	}
	put := func(r map[string]any) reply {
		return payroll.write("PUT", "/api/pay/bands", map[string]any{"currency": "NOK", "rows": []any{r}})
	}
	// min over mid
	bad := put(row(900000, 800000, 1000000))
	if bad.status != 422 || fieldOf(bad, "rows.0.min") == "" {
		t.Fatalf("min over mid: %d %s", bad.status, bad.raw)
	}
	// mid over max
	bad = put(row(700000, 800000, 750000))
	if bad.status != 422 || fieldOf(bad, "rows.0.mid") == "" {
		t.Fatalf("mid over max: %d %s", bad.status, bad.raw)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM salary_bands WHERE id=? AND version=1`, int64(first["id"].(float64))); n != 1 {
		t.Fatal("a refused save changed the band")
	}
	ok := put(row(700000, 800000, 900000))
	if ok.status != 200 {
		t.Fatalf("good save: %d %s", ok.status, ok.raw)
	}
	// the same version again is stale
	stale := put(row(710000, 800000, 900000))
	if stale.status != 409 || fieldOf(stale, "rows.0.min") == "" {
		t.Fatalf("stale: %d %s", stale.status, stale.raw)
	}
	// HR reads the bands and cannot change them
	if g := hr.get("/api/pay/bands?currency=SEK"); g.status != 200 || g.body["editable"] != false {
		t.Fatalf("hr bands: %d %s", g.status, g.raw)
	}
	if w := hr.write("PUT", "/api/pay/bands", map[string]any{"currency": "NOK", "rows": []any{row(1, 2, 3)}}); w.status != 403 {
		t.Fatalf("hr saved bands: %d", w.status)
	}
	if g := payroll.get("/api/pay/bands?currency=EUR"); g.status != 422 {
		t.Fatalf("EUR bands: %d", g.status)
	}
}

func TestPayPeopleNeedsPermission(t *testing.T) {
	s, r := setup(t)
	for name, c := range map[string]*client{"employee": r.employee, "manager": r.manager} {
		for _, path := range []string{"/api/pay/people", "/api/pay/people/export.csv", "/api/pay/bands"} {
			if got := c.get(path); got.status != 403 {
				t.Fatalf("%s read %s: %d", name, path, got.status)
			}
		}
	}
	got := r.hr.get("/api/pay/people?pageSize=100")
	if got.status != 200 {
		t.Fatalf("hr: %d %s", got.status, got.raw)
	}
	people := items(got)
	if len(people) == 0 || people[0]["salaryMinor"] == nil || people[0]["currency"] == nil {
		t.Fatalf("no pay in %s", got.raw)
	}
	totals, _ := got.body["totals"].([]any)
	if len(totals) == 0 {
		t.Fatalf("no totals per currency: %s", got.raw)
	}
	// totals are per currency: the sum of one currency is the sum of its people
	var sum float64
	var nok float64
	for _, tot := range totals {
		if m := tot.(map[string]any); m["currency"] == "NOK" {
			nok = m["salaryMinor"].(float64)
		}
	}
	all := r.hr.get("/api/pay/people?pageSize=200")
	for _, p := range items(all) {
		if p["currency"] == "NOK" {
			sum += p["salaryMinor"].(float64)
		}
	}
	if all.body["total"].(float64) <= 200 && sum != nok {
		t.Fatalf("NOK total %v, people sum %v", nok, sum)
	}
	// outside the band
	out := r.hr.get("/api/pay/people?outside=1&pageSize=100")
	for _, p := range items(out) {
		if p["outsideBand"] != true {
			t.Fatalf("not outside: %v", p)
		}
	}
	// sorted by salary, high to low, within one currency's page
	sorted := items(r.hr.get("/api/pay/people?sort=salary&dir=desc&pageSize=50"))
	for i := 1; i < len(sorted); i++ {
		if sorted[i]["salaryMinor"].(float64) > sorted[i-1]["salaryMinor"].(float64) {
			t.Fatal("not sorted by salary")
		}
	}
	// the export writes an audit row
	before := count(s.db, `SELECT COUNT(*) FROM klar_audit WHERE action='export.csv' AND entity='pay'`)
	if g := r.hr.get("/api/pay/people/export.csv"); g.status != 200 {
		t.Fatalf("export: %d", g.status)
	}
	if count(s.db, `SELECT COUNT(*) FROM klar_audit WHERE action='export.csv' AND entity='pay'`) != before+1 {
		t.Fatal("the export wrote no audit row")
	}
	// the record carries the band for the chart, only with the compensation group
	id := pick(t, s, plainNOK)
	rec := r.hr.get(jobPath(id, "/records"))
	if rec.status != 200 || rec.body["band"] == nil {
		t.Fatalf("records without band: %d %s", rec.status, rec.raw)
	}
	if mine := r.manager.get(jobPath(id, "/records")); mine.status == 200 && mine.body["band"] != nil {
		t.Fatal("manager got the band of a report without pay access")
	}
}
