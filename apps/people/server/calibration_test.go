package main

import (
	"fmt"
	"testing"
)

// calibrationRowsOf reads the rows of the first department of cycle 4 (H2 2026, in calibration).
func calibrationRowsOf(t *testing.T, c *client) (int64, []map[string]any) {
	t.Helper()
	got := c.get("/api/review-cycles/4/calibration")
	if got.status != 200 {
		t.Fatalf("calibration: %d %s", got.status, got.raw)
	}
	rows := []map[string]any{}
	for _, r := range got.body["rows"].([]any) {
		rows = append(rows, r.(map[string]any))
	}
	if len(rows) < 2 {
		t.Fatalf("only %d rows: %s", len(rows), got.raw)
	}
	return int64(got.body["department"].(float64)), rows
}

func rowBody(r map[string]any, final int, potential string) map[string]any {
	return map[string]any{"employeeId": r["employeeId"], "final": final, "potential": potential, "note": "", "version": r["version"]}
}

func TestCalibrationAllOrNothing(t *testing.T) {
	s, r := setup(t)
	_, rows := calibrationRowsOf(t, r.hr)
	good := rowBody(rows[0], 5, "high")
	bad := rowBody(rows[1], 9, "")
	got := r.hr.write("PUT", "/api/review-cycles/4/calibration", map[string]any{"rows": []any{good, bad}})
	if got.status != 422 || fieldOf(got, "rows.1.final") == "" {
		t.Fatalf("a bad row: %d %s", got.status, got.raw)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM review_results WHERE cycle_id=4 AND potential='high' AND employee_id=?`, int64(rows[0]["employeeId"].(float64))); n != 0 {
		t.Fatal("the good row was saved although another was refused")
	}
	good2 := rowBody(rows[1], 2, "low")
	got = r.hr.write("PUT", "/api/review-cycles/4/calibration", map[string]any{"rows": []any{good, good2}})
	if got.status != 200 {
		t.Fatalf("save: %d %s", got.status, got.raw)
	}
	_, again := calibrationRowsOf(t, r.hr)
	if again[0]["final"].(float64) != 5 || again[1]["final"].(float64) != 2 || again[0]["potential"] != "high" {
		t.Fatalf("reload: %v %v", again[0], again[1])
	}
	if got := r.employee.write("PUT", "/api/review-cycles/4/calibration", map[string]any{"rows": []any{good}}); got.status != 403 {
		t.Fatalf("employee calibrated: %d", got.status)
	}
}

func TestCalibrationStaleRowReturnsCurrent(t *testing.T) {
	_, r := setup(t)
	_, rows := calibrationRowsOf(t, r.hr)
	first := r.hr.write("PUT", "/api/review-cycles/4/calibration", map[string]any{"rows": []any{rowBody(rows[0], 4, "medium")}})
	if first.status != 200 {
		t.Fatalf("first save: %d %s", first.status, first.raw)
	}
	// a second session still holds the old version of row 0 and saves row 1 beside it
	got := r.hr.write("PUT", "/api/review-cycles/4/calibration", map[string]any{"rows": []any{rowBody(rows[0], 2, ""), rowBody(rows[1], 3, "")}})
	if got.status != 409 || got.body["code"] != "conflict" {
		t.Fatalf("stale save: %d %s", got.status, got.raw)
	}
	fields := got.body["fields"].(map[string]any)
	if fields["rows.0.final"] == nil || fields["rows.0.version"] == nil || fields["rows.1.final"] != nil {
		t.Fatalf("fields: %v", fields)
	}
	current := got.body["current"].(map[string]any)["rows"].([]any)
	if len(current) != 1 || current[0].(map[string]any)["final"].(float64) != 4 {
		t.Fatalf("current: %v", current)
	}
	_, after := calibrationRowsOf(t, r.hr)
	if after[1]["final"] != rows[1]["final"] {
		t.Fatal("the fresh row was saved although the save was refused")
	}
}

func TestCalibrationOnlyInPhase(t *testing.T) {
	_, r := setup(t)
	row := map[string]any{"employeeId": 1, "final": 3, "potential": "", "note": "", "version": 1}
	for _, id := range []int{3, 5} {
		got := r.hr.write("PUT", fmt.Sprintf("/api/review-cycles/%d/calibration", id), map[string]any{"rows": []any{row}})
		if got.status != 409 || got.body["code"] != "wrongPhase" {
			t.Fatalf("cycle %d: %d %s", id, got.status, got.raw)
		}
	}
}
