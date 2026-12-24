package main

import (
	"strings"
	"testing"
	"time"
)

// The three full-seed tests (section 9), skipped by -short. A change that adds a server list adds
// its row to the tables below.

var budgetLists = []struct {
	path   string
	budget time.Duration
}{
	{"/api/tenants?pageSize=25", 300 * time.Millisecond},
	{"/api/audit?pageSize=25", 300 * time.Millisecond},
	{"/api/audit?pageSize=25&entity=invitation&actorKind=user", 300 * time.Millisecond},
	{"/api/audit?pageSize=25&impersonated=true", 300 * time.Millisecond},
	{"/api/impersonations?pageSize=25", 300 * time.Millisecond},
	{"/api/reports/usage/tenants?pageSize=25", 300 * time.Millisecond},
	{"/api/reports/usage/tenants?pageSize=25&metric=storage_gb&overQuota=true", 300 * time.Millisecond},
	{"/api/reports/usage?from=2025-01&to=2026-12", 300 * time.Millisecond},
	{"/api/reports/revenue?from=2025-01&to=2026-12&currency=each", 300 * time.Millisecond},
	{"/api/flags?pageSize=25", 300 * time.Millisecond},
	{"/api/deliveries?pageSize=25", 300 * time.Millisecond},
	{"/api/deliveries?pageSize=25&tenant=1", 300 * time.Millisecond},
	{"/api/deliveries?pageSize=25&sort=code", 300 * time.Millisecond},
	{"/api/events?pageSize=25", 300 * time.Millisecond},
	{"/api/invoices?pageSize=25", 300 * time.Millisecond},
	{"/api/outbox?pageSize=25", 300 * time.Millisecond},
	{"/api/attention", 300 * time.Millisecond},
}

func TestListBudgets(t *testing.T) {
	if testing.Short() {
		t.Skip("the full seed runs only for the orchestrator")
	}
	ts := seedFresh(t, testToday, fullSeed)
	in := ts.as(ingrid)
	for _, b := range budgetLists {
		in.get(b.path) // warm
		started := time.Now()
		r := in.get(b.path)
		if took := time.Since(started); r.code != 200 || took > b.budget {
			t.Errorf("%s: %d in %s, budget %s", b.path, r.code, took, b.budget)
		}
	}
}

// TestDefaultListsUseIndexes: the default query of each list never reads the whole table.
func TestDefaultListsUseIndexes(t *testing.T) {
	if testing.Short() {
		t.Skip("the full seed runs only for the orchestrator")
	}
	ts := seedFresh(t, testToday, fullSeed)
	for name, q := range map[string]string{
		"audit":   `SELECT ` + auditColumns + ` FROM ` + auditFrom + ` ORDER BY a.at DESC, a.id DESC LIMIT 25`,
		"audit/t": `SELECT ` + auditColumns + ` FROM ` + auditFrom + ` WHERE a.tenant_id=1 ORDER BY a.at DESC, a.id DESC LIMIT 25`,
		"usage":   `SELECT u.tenant_id,u.quantity FROM usage_monthly u WHERE u.metric='api_calls' AND u.month='2026-11' ORDER BY u.quantity DESC LIMIT 25`,
	} {
		rows, err := ts.store.db.Query("EXPLAIN QUERY PLAN " + q)
		if err != nil {
			t.Fatal(err)
		}
		for rows.Next() {
			var id, parent, unused int
			var detail string
			if err := rows.Scan(&id, &parent, &unused, &detail); err != nil {
				t.Fatal(err)
			}
			if strings.Contains(detail, "SCAN") && !strings.Contains(detail, "INDEX") {
				t.Errorf("%s: table scan: %s", name, detail)
			}
		}
		_ = rows.Close()
	}
}

func TestFullSeedTimeAndSize(t *testing.T) {
	if testing.Short() {
		t.Skip("the full seed runs only for the orchestrator")
	}
	started := time.Now()
	ts := seedFresh(t, testToday, fullSeed)
	took := time.Since(started)
	if took > 60*time.Second {
		t.Errorf("full seed took %s", took)
	}
	var pages, size int64
	if err := ts.store.db.QueryRow(`SELECT p.page_count, s.page_size FROM pragma_page_count p, pragma_page_size s`).Scan(&pages, &size); err != nil {
		t.Fatal(err)
	}
	if mb := float64(pages*size) / 1e6; mb > 80 {
		t.Errorf("the full database is %.1f MB, the budget is 80", mb)
	} else {
		t.Logf("the full database is %.1f MB", mb)
	}
	if n := ts.count("klar_audit"); n < 20000 {
		t.Errorf("%d audit rows", n)
	}
	t.Logf("full seed %s, %d audit rows", took.Round(time.Millisecond), ts.count("klar_audit"))
}
