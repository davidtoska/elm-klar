package main

import (
	"testing"
)

func TestDashboard(t *testing.T) {
	e := newEnv(t)
	var d Dashboard
	if e.agent().get("/api/dashboard?days=14", &d) != 200 {
		t.Fatal("dashboard")
	}
	if d.Open != count(t, e, `SELECT COUNT(*) FROM tickets WHERE status IN ('new','open','pending')`) || len(d.Daily) != 14 || len(d.Queues) != 5 || d.Breached == 0 {
		t.Fatalf("dashboard: open %d daily %d queues %d breached %d", d.Open, len(d.Daily), len(d.Queues), d.Breached)
	}
	sum := 0
	for _, q := range d.Queues {
		sum += q.Open
	}
	if sum != d.Open {
		t.Fatalf("queue loads add up to %d, open is %d", sum, d.Open)
	}
	if e.agent().get("/api/dashboard?days=1", nil) != 422 {
		t.Fatal("days out of range")
	}
}
