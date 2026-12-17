package main

import (
	"strings"
	"testing"
)

func TestEventsList(t *testing.T) {
	ts := newTestServer(t)
	staff := ts.as("astrid@fjordbase.example")
	all := staff.get("/api/events?pageSize=200")
	if all.code != 200 {
		t.Fatalf("list: %d %s", all.code, all.body)
	}
	total := all.obj(t)["total"].(float64)
	if int64(total) != ts.one(`SELECT COUNT(*) FROM events`) || total == 0 {
		t.Fatalf("total %v", total)
	}
	items := all.items(t)
	for i := 1; i < len(items); i++ {
		if items[i]["createdAt"].(float64) > items[i-1]["createdAt"].(float64) {
			t.Fatalf("not newest first at %d", i)
		}
	}
	// type filter
	var typ string
	_ = ts.store.db.QueryRow(`SELECT type FROM events GROUP BY type ORDER BY COUNT(*) DESC LIMIT 1`).Scan(&typ)
	want := ts.one(`SELECT COUNT(*) FROM events WHERE type='` + typ + `'`)
	r := staff.get("/api/events?type=" + typ)
	if r.code != 200 || int64(r.obj(t)["total"].(float64)) != want {
		t.Errorf("type filter: %d %s want %d", r.code, r.body, want)
	}
	for _, it := range r.items(t) {
		if it["type"] != typ {
			t.Errorf("row of type %v", it["type"])
		}
	}
	// tenant filter
	tid := ts.tenantID("nordlys")
	r = staff.get("/api/events?tenant=" + itoa(tid))
	if int64(r.obj(t)["total"].(float64)) != ts.one(`SELECT COUNT(*) FROM events WHERE tenant_id=?`, tid) {
		t.Errorf("tenant filter: %s", r.body)
	}
	// range
	if r := staff.get("/api/events?from=2999-01-01"); r.code != 200 || r.obj(t)["total"].(float64) != 0 {
		t.Errorf("future range: %d %s", r.code, r.body)
	}
	if r := staff.get("/api/events?from=nope"); r.code != 422 {
		t.Errorf("bad date: %d", r.code)
	}
	// paging
	p := staff.get("/api/events?pageSize=5&page=2")
	if p.code != 200 || len(p.items(t)) != 5 {
		t.Errorf("paging: %d %d", p.code, len(p.items(t)))
	}
	// detail
	id := items[0]["id"].(string)
	d := staff.get("/api/events/" + id)
	if d.code != 200 {
		t.Fatalf("detail: %d %s", d.code, d.body)
	}
	out := d.obj(t)
	if out["payload"] == nil || !strings.Contains(out["body"].(string), id) {
		t.Errorf("detail: %s", d.body)
	}
	if int(out["event"].(map[string]any)["deliveries"].(float64)) != len(out["deliveries"].([]any)) {
		t.Errorf("deliveries count differs from the list")
	}
	if r := staff.get("/api/events/evt_nope"); r.code != 404 {
		t.Errorf("unknown: %d", r.code)
	}
	// a member and a role without delivery.read
	kari := ts.as("kari@nordlys.example")
	if r := kari.get("/api/events"); r.code != 403 {
		t.Errorf("member list: %d", r.code)
	}
	if r := kari.get("/api/events/" + id); r.code != 403 {
		t.Errorf("member detail: %d", r.code)
	}
	// the index is used
	for name, q := range map[string]string{
		"default": `SELECT ` + eventColumns + ` FROM ` + eventFrom + ` ORDER BY e.created_at DESC, e.id DESC LIMIT 25`,
		"type":    `SELECT ` + eventColumns + ` FROM ` + eventFrom + ` WHERE e.type IN ('x') ORDER BY e.created_at DESC, e.id DESC LIMIT 25`,
		"count":   `SELECT COUNT(*) FROM events e WHERE e.tenant_id=1`,
	} {
		rows, err := ts.store.db.Query("EXPLAIN QUERY PLAN " + q)
		if err != nil {
			t.Fatal(err)
		}
		for rows.Next() {
			var a, b, c int
			var detail string
			if err := rows.Scan(&a, &b, &c, &detail); err != nil {
				t.Fatal(err)
			}
			if strings.Contains(detail, "SCAN") && !strings.Contains(detail, "INDEX") && !strings.Contains(detail, "SUBQUERY") {
				t.Errorf("%s: table scan: %s", name, detail)
			}
		}
		_ = rows.Close()
	}
}
