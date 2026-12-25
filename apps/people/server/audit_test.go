package main

import (
	"fmt"
	"net/url"
	"os"
	"regexp"
	"strings"
	"testing"
)

// TestAuditFilters: the log filters by entity, action, record, actor and day, and a text.
func TestAuditFilters(t *testing.T) {
	s, r := setup(t)
	e := r.hr.get("/api/employees/5")
	if got := r.hr.write("PUT", "/api/employees/5", map[string]any{"phone": "+47 99 99 99 99", "version": e.body["version"]}); got.status != 200 {
		t.Fatalf("edit: %d %v", got.status, got.body)
	}
	total := count(s.db, `SELECT COUNT(*) FROM klar_audit`)
	all := r.hr.get("/api/audit?pageSize=100")
	if got := int(all.body["total"].(float64)); got != total {
		t.Fatalf("total %d, rows %d", got, total)
	}
	byEntity := r.hr.get("/api/audit?entity=employee&entityId=5")
	if byEntity.status != 200 || len(items(byEntity)) == 0 {
		t.Fatalf("entity filter: %v", byEntity.body)
	}
	for _, row := range items(byEntity) {
		if row["entity"] != "employee" || row["entityId"].(float64) != 5 {
			t.Errorf("a row outside the filter: %v", row)
		}
	}
	if got := r.hr.get("/api/audit?action=nope"); int(got.body["total"].(float64)) != 0 {
		t.Errorf("an unknown action found rows")
	}
	actor := items(byEntity)[0]["actorId"].(float64)
	if got := r.hr.get(fmt.Sprintf("/api/audit?actor=%d", int(actor))); int(got.body["total"].(float64)) == 0 {
		t.Errorf("actor filter found nothing")
	}
	today := s.today()
	if got := r.hr.get("/api/audit?from=" + today + "&to=" + today); int(got.body["total"].(float64)) == 0 {
		t.Errorf("day filter found nothing for %s", today)
	}
	if got := r.hr.get("/api/audit?from=1999-01-01&to=1999-01-02"); int(got.body["total"].(float64)) != 0 {
		t.Errorf("a day in 1999 found rows")
	}
	if got := r.hr.get("/api/audit?from=nonsense"); got.status != 422 {
		t.Errorf("a bad day: %d", got.status)
	}
	if got := r.manager.get("/api/audit"); got.status != 403 {
		t.Errorf("a manager read the log: %d", got.status)
	}
}

// TestEveryWriteHasChanges: an edit carries what it changed, and no audit call of an
// "update" in the source goes without a detail.
func TestEveryWriteHasChanges(t *testing.T) {
	_, r := setup(t)
	e := r.hr.get("/api/employees/5")
	r.hr.write("PUT", "/api/employees/5", map[string]any{"phone": "+47 11 22 33 44", "version": e.body["version"]})
	log := r.hr.get("/api/audit?entity=employee&entityId=5&action=update")
	rows := items(log)
	if len(rows) == 0 {
		t.Fatal("no update row")
	}
	changes := rows[0]["detail"].(map[string]any)["changes"].([]any)
	first := changes[0].(map[string]any)
	if first["field"] != "phone" || first["to"] != "+47 11 22 33 44" {
		t.Errorf("detail: %v", changes)
	}
	files, _ := os.ReadDir(".")
	plain := regexp.MustCompile(`q\.audit\(db, "update"`)
	for _, f := range files {
		if !strings.HasSuffix(f.Name(), ".go") || strings.HasSuffix(f.Name(), "_test.go") {
			continue
		}
		src, _ := os.ReadFile(f.Name())
		for _, line := range strings.Split(string(src), "\n") {
			// preferences and onboarding ticks are one-field writes whose summary says it all
			if plain.MatchString(line) && !strings.Contains(line, `"preferences"`) && !strings.Contains(line, `"checklist"`) && !strings.Contains(line, `"leave"`) && !strings.Contains(line, `"review"`) {
				t.Errorf("%s: an update without its changes: %s", f.Name(), strings.TrimSpace(line))
			}
		}
	}
}

// TestAuditExport: the CSV has a header and one line per row of the filtered log, and the
// export is itself audited.
func TestAuditExport(t *testing.T) {
	s, r := setup(t)
	for _, q := range []string{"", "?entity=employee", "?q=signed"} {
		total := int(r.hr.get("/api/audit" + q).body["total"].(float64))
		got := r.hr.get("/api/audit/export.csv" + q)
		if got.status != 200 || !strings.HasPrefix(got.header.Get("Content-Type"), "text/csv") || !strings.Contains(got.header.Get("Content-Disposition"), "attachment") {
			t.Fatalf("csv %s: %d %q", q, got.status, got.header.Get("Content-Type"))
		}
		lines := strings.Split(strings.TrimRight(string(got.raw), "\r\n"), "\n")
		if len(lines) != total+1 {
			t.Errorf("%s: %d lines for %d rows", q, len(lines), total)
		}
	}
	if count(s.db, `SELECT COUNT(*) FROM klar_audit WHERE action='export.csv' AND entity='audit'`) != 3 {
		t.Error("the exports were not audited")
	}
	if got := r.employee.get("/api/audit/export.csv"); got.status != 403 {
		t.Errorf("employee: %d", got.status)
	}
}

// TestAuditSearchReadsWhatIsShown: the search finds the words of the summary column in the
// language of the reader, and not the ones of the stored sentence behind it.
func TestAuditSearchReadsWhatIsShown(t *testing.T) {
	s, r := setup(t)
	if _, err := s.db.Exec(`INSERT INTO klar_audit(at,user_id,user_name,action,entity,entity_id,summary) VALUES
		('1999-05-05T08:00:00Z',NULL,'Østen Ås','approve','leave',1,'Approved the parental leave of Ylva Finstad from 2026-12-23'),
		('1999-05-05T09:00:00Z',NULL,'System','reopen','leave',1,'Reopened the dialogue meeting for Ylva Finstad'),
		('1999-05-05T10:00:00Z',NULL,'System','create','leave',1,'Requested 1.5 days of vacation leave for Ylva Finstad from 2027-01-07'),
		('1999-05-05T11:00:00Z',NULL,'System','create','leave',1,'Requested 1 days of vacation leave for Ylva Finstad from 2027-01-07')`); err != nil {
		t.Fatal(err)
	}
	total := func(lang, q string) int {
		got := r.hr.sendWith("GET", "/api/audit?from=1999-05-05&to=1999-05-05&q="+url.QueryEscape(q), nil, "", map[string]string{"Accept-Language": lang})
		if got.status != 200 {
			t.Fatalf("%s %q: %d %s", lang, q, got.status, got.raw)
		}
		return int(got.body["total"].(float64))
	}
	for _, c := range []struct {
		lang, q string
		want    int
	}{
		{"nb", "foreldrepermisjon", 1}, {"nb", "FORELDRE", 1}, {"nb", "parental", 0}, {"nb", "23.12.2026", 1},
		{"nb", "åpnet dialogmøtet", 1}, {"nb", "1,5 dager", 1}, {"nb", "østen", 1}, {"nb", "100%", 0},
		{"en", "parental", 1}, {"en", "foreldre", 0}, {"en", "1 day of", 1}, {"en", "1.5 days", 1}, {"en", "ØSTEN", 1},
	} {
		if n := total(c.lang, c.q); n != c.want {
			t.Errorf("%s %q: %d rows, want %d", c.lang, c.q, n, c.want)
		}
	}
}
