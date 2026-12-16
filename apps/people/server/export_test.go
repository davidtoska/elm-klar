package main

import (
	"strings"
	"testing"
)

// TestLeaveCsvHasTotalPlusOneLines: the CSV of the leave requests is the list with the same
// filters, one line per request and a header (C15), scoped like the list.
func TestLeaveCsvHasTotalPlusOneLines(t *testing.T) {
	_, r := setup(t)
	for _, q := range []string{"", "?status=approved", "?status=pending,approved&type=vacation"} {
		list := r.hr.get("/api/leave/requests" + q)
		if list.status != 200 {
			t.Fatalf("list %s: %d", q, list.status)
		}
		total := int(list.body["total"].(float64))
		got := r.hr.get("/api/leave/requests/export.csv" + q)
		if got.status != 200 || !strings.HasPrefix(got.header.Get("Content-Type"), "text/csv") || !strings.Contains(got.header.Get("Content-Disposition"), "attachment") {
			t.Fatalf("csv %s: %d %q %q", q, got.status, got.header.Get("Content-Type"), got.header.Get("Content-Disposition"))
		}
		lines := strings.Split(strings.TrimRight(string(got.raw), "\r\n"), "\n")
		if len(lines) != total+1 {
			t.Errorf("%s: %d lines for %d requests", q, len(lines), total)
		}
	}
}

// The export needs export.csv; a manager's export is the list the manager sees.
func TestLeaveCsvNeedsPermission(t *testing.T) {
	_, r := setup(t)
	if got := r.employee.get("/api/leave/requests/export.csv"); got.status != 403 {
		t.Errorf("employee: %d", got.status)
	}
}
