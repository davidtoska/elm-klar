package main

import (
	"bytes"
	"fmt"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

// sendCSV posts a file to the preview as the browser does.
func (a *app) sendCSV(token, project, key string, content string) reply {
	var body bytes.Buffer
	w := multipart.NewWriter(&body)
	part, _ := w.CreateFormFile("file", "issues.csv")
	_, _ = part.Write([]byte(content))
	_ = w.Close()
	r := httptest.NewRequest("POST", "/api/imports/preview?project="+project, &body)
	r.Header.Set("Content-Type", w.FormDataContentType())
	r.Header.Set(idempotencyKey, key)
	if token != "" {
		r.AddCookie(&http.Cookie{Name: sessionCookie, Value: token})
	}
	rec := httptest.NewRecorder()
	a.h.ServeHTTP(rec, r)
	return reply{rec.Code, rec.Header(), rec.Body.Bytes()}
}

func previewOf(t *testing.T, r reply, status int) ImportPreview {
	t.Helper()
	expect(t, r, status)
	var p ImportPreview
	r.into(t, &p)
	return p
}

func fieldsOf(t *testing.T, r reply) map[string]string {
	t.Helper()
	var p problemBody
	r.into(t, &p)
	return p.Fields
}

const sixRows = "Tittel;Type;Prioritet;Estimat;Ansvarlig;Frist;Status;Etiketter\n" +
	"First row;Bug;High;3;Mia Dahl;2026-12-20;To do;\n" +
	"Second row;feil;Blocker;;;;;\n" +
	"Third row;;;XL;Nobody Here;31.02.2026;Nowhere;nosuchlabel\n" +
	";task;low;5,0;ola@northwind.test;24.12.2026;;\n" +
	"\"Fifth; \"\"quoted\"\"\";story;urgent;200;;;;\n" +
	"'=SUM(A1);oppgave;lav;0;;;;\n"

func TestImportPreviewReportsRows(t *testing.T) {
	a := newApp(t, 100)
	ivar := a.lead()
	before := a.snapshot()
	p := previewOf(t, a.sendCSV(ivar, "WEB", "k1", "\xEF\xBB\xBF"+sixRows), 201)
	if len(p.Rows) != 6 || p.Problems != 4 || len(p.Columns) != 8 || p.Mapping["dueDate"] != 5 || p.Mapping["assigneeId"] != 4 {
		t.Fatalf("preview: %+v", p)
	}
	if n := a.count(`SELECT count(*) FROM issues`); n != before["issues"] {
		t.Fatal("the preview made issues")
	}
	if n := a.count(`SELECT count(*) FROM klar_audit`); n != before["klar_audit"]+1 {
		t.Fatal("the preview writes one audit row")
	}
	first, third, fourth, last := p.Rows[0], p.Rows[2], p.Rows[3], p.Rows[5]
	if len(first.Problems) != 0 || first.Type != "bug" || first.Priority != "high" || *first.Estimate != 3 || first.Status != "todo" || first.DueDate != "2026-12-20" || *first.AssigneeID != int64(a.userID("mia@northwind.test")) {
		t.Errorf("first row: %+v", first)
	}
	if second := p.Rows[1]; second.Type != "bug" || second.Unread["priority"] != "Blocker" || !strings.Contains(second.Problems["priority"], `"Blocker" is not a priority`) || len(second.Problems) != 1 {
		t.Errorf("second row: %+v", second)
	}
	for _, field := range []string{"estimate", "assigneeId", "dueDate", "status", "labels"} {
		if third.Problems[field] == "" {
			t.Errorf("third row has no problem of %s: %v", field, third.Problems)
		}
	}
	if third.Type != "task" || third.Priority != "medium" {
		t.Errorf("empty cells take the form's defaults: %+v", third)
	}
	if len(fourth.Problems) != 1 || fourth.Problems["title"] == "" || *fourth.Estimate != 5 || fourth.DueDate != "2026-12-24" {
		t.Errorf("fourth row: %+v", fourth)
	}
	if p.Rows[4].Title != `Fifth; "quoted"` || p.Rows[4].Problems["estimate"] == "" {
		t.Errorf("fifth row: %+v", p.Rows[4])
	}
	if last.Title != "=SUM(A1)" || len(last.Problems) != 0 || last.Line != 7 {
		t.Errorf("the export's quote before a formula is taken away: %+v", last)
	}

	// The same file with the same key is the same import; the mapping decides what a column means.
	if again := previewOf(t, a.sendCSV(ivar, "WEB", "k1", "\xEF\xBB\xBF"+sixRows), 201); again.ID != p.ID {
		t.Error("a repeated upload is a second import")
	}
	path := fmt.Sprintf("/api/imports/%d/mapping", p.ID)
	less := previewOf(t, a.send(ivar, "PUT", path, map[string]any{"mapping": map[string]int{"title": 0}}), 200)
	if less.Problems != 1 || less.Rows[1].Priority != "medium" {
		t.Errorf("only the title mapped: %d rows with problems", less.Problems)
	}
	for _, mapping := range []map[string]int{{}, {"title": 99}, {"title": 0, "nope": 1}} {
		expect(t, a.send(ivar, "PUT", path, map[string]any{"mapping": mapping}), 422)
	}

	// What concerns the whole file is said on the field file.
	many := "title\n" + strings.Repeat("row\n", importMaxRows+1)
	for name, content := range map[string]string{"empty": " \n", "no rows": "title\n\n", "not text": "title\n\xff\xfe\n", "quotes": "title\n\"open\n", "too many": many, "too large": "title\n" + strings.Repeat("x", importMaxBytes)} {
		r := a.sendCSV(ivar, "WEB", "bad-"+name, content)
		if r.Status != 422 || fieldsOf(t, r)["file"] == "" {
			t.Errorf("%s: %d %.200s", name, r.Status, r.Raw)
		}
	}
	if none := previewOf(t, a.sendCSV(ivar, "WEB", "k2", "What,Who\nA thing,Mia Dahl\n"), 201); len(none.Rows) != 0 || len(none.Columns) != 2 || none.Columns[0].Sample != "A thing" {
		t.Errorf("a file without a known title column: %+v", none)
	}
}

func TestImportAllOrNothing(t *testing.T) {
	a := newApp(t, 100)
	ivar, ada := a.lead(), a.admin()
	p := previewOf(t, a.sendCSV(ivar, "WEB", "k1", sixRows), 201)
	issues := a.count(`SELECT count(*) FROM issues`)
	next := a.count(`SELECT next_number FROM projects WHERE key='WEB'`)

	refused := a.send(ivar, "POST", "/api/imports", map[string]any{"id": p.ID})
	expect(t, refused, 422)
	if f := fieldsOf(t, refused); f["rows.3.priority"] == "" || f["rows.5.title"] == "" || f["rows.4.dueDate"] == "" {
		t.Errorf("the problems by row: %v", f)
	}
	if a.count(`SELECT count(*) FROM issues`) != issues || a.count(`SELECT next_number FROM projects WHERE key='WEB'`) != next {
		t.Fatal("a refused import left issues")
	}

	// Two rows corrected and two left out: four issues, waiting for triage.
	second, fifth := p.Rows[1], p.Rows[4]
	second.Priority = "urgent"
	five := 5
	fifth.Estimate, fifth.Status = &five, "done"
	body := map[string]any{"id": p.ID, "triage": true, "skip": []int{4, 5}, "rows": []ImportRow{second, fifth}}
	r := a.send(ivar, "POST", "/api/imports", body)
	expect(t, r, 201)
	if got := r.obj(t); got["created"] != 4.0 || got["firstKey"] != fmt.Sprintf("WEB-%d", next) || got["lastKey"] != fmt.Sprintf("WEB-%d", next+3) {
		t.Errorf("answer: %s", r.Raw)
	}
	if a.count(`SELECT count(*) FROM issues`) != issues+4 || a.count(`SELECT count(*) FROM issues WHERE number>=? AND project=1 AND triaged_at='' AND reporter=?`, next, a.userID("ivar@northwind.test")) != 4 {
		t.Error("four untriaged issues reported by Ivar")
	}
	if a.count(`SELECT count(*) FROM issues WHERE title='Fifth; "quoted"' AND closed_at<>'' AND resolution='done' AND estimate=5 AND has_estimate=1`) != 1 {
		t.Error("an issue imported as done is closed")
	}
	if a.count(`SELECT count(*) FROM activity ac JOIN issues i ON i.id=ac.issue WHERE i.number>=? AND i.project=1 AND ac.kind='created'`, next) != 4 {
		t.Error("the history starts with created")
	}
	if a.count(`SELECT count(*) FROM klar_audit WHERE action='import' AND summary LIKE 'Imported 4 issues from issues.csv, WEB-%'`) != 1 {
		t.Error("one audit row for the import")
	}
	if a.count(`SELECT count(*) FROM imports WHERE id=? AND state='done' AND cells='[]' AND created=4`, p.ID) != 1 {
		t.Error("a finished import keeps no cells")
	}
	done := a.send(ivar, "POST", "/api/imports", body)
	expect(t, done, 409)
	if done.obj(t)["code"] != "alreadyImported" {
		t.Errorf("second import: %s", done.Raw)
	}

	// Another person's import, a role without the permission, a project out of sight and an archived one.
	mine := previewOf(t, a.sendCSV(ivar, "WEB", "k2", "title\nMine\n"), 201)
	expect(t, a.send(ada, "POST", "/api/imports", map[string]any{"id": mine.ID}), 404)
	expect(t, a.send(ada, "PUT", fmt.Sprintf("/api/imports/%d/mapping", mine.ID), map[string]any{"mapping": map[string]int{"title": 0}}), 404)
	expect(t, a.send(ivar, "POST", "/api/imports", map[string]any{"id": mine.ID, "skip": []int{2}}), 422)
	for role, token := range map[string]string{"guest": a.as(roleGuest), "viewer": a.viewer(), "member": a.member()} {
		if r := a.sendCSV(token, "WEB", "r", "title\nx\n"); r.Status != 403 {
			t.Errorf("%s: %d", role, r.Status)
		}
		expect(t, a.send(token, "POST", "/api/imports", map[string]any{"id": mine.ID}), 403)
	}
	expect(t, a.sendCSV("", "WEB", "r", "title\nx\n"), 401)
	expect(t, a.sendCSV(ivar, "LAB", "r2", "title\nx\n"), 422)
	expect(t, a.sendCSV(ivar, "NOPE", "r3", "title\nx\n"), 422)
	expect(t, a.sendCSV(a.tora(), "LAB", "r4", "title\nx\n"), 201)
	a.store.db.Exec(`UPDATE projects SET archived=1 WHERE key='WEB'`)
	expect(t, a.send(ivar, "POST", "/api/imports", map[string]any{"id": mine.ID}), 409)
}

// Twenty issues exported from WEB come into API with the same titles, types, priorities and estimates.
func TestImportExportRoundTrip(t *testing.T) {
	a := newApp(t, 300)
	ivar := a.lead()
	file := a.get(ivar, "/api/issues/export.csv?project=WEB&sort=key&dir=asc")
	expect(t, file, 200)
	lines := strings.SplitAfter(string(file.Raw), "\r\n")
	if len(lines) < 21 {
		lines = strings.SplitAfter(string(file.Raw), "\n")
	}
	p := previewOf(t, a.sendCSV(ivar, "API", "k", strings.Join(lines[:21], "")), 201)
	if len(p.Rows) != 20 || p.Mapping["title"] != 1 || p.Mapping["assigneeId"] != 7 {
		t.Fatalf("%d rows, mapping %v", len(p.Rows), p.Mapping)
	}
	// API has other labels and may have another workflow: those columns stay behind.
	delete(p.Mapping, "labels")
	delete(p.Mapping, "status")
	p = previewOf(t, a.send(ivar, "PUT", fmt.Sprintf("/api/imports/%d/mapping", p.ID), map[string]any{"mapping": p.Mapping}), 200)
	if p.Problems != 0 {
		t.Fatalf("problems: %+v", p.Rows)
	}
	next := a.count(`SELECT next_number FROM projects WHERE key='API'`)
	expect(t, a.send(ivar, "POST", "/api/imports", map[string]any{"id": p.ID}), 201)
	same := a.count(`SELECT count(*) FROM issues n JOIN issues o ON o.title=n.title AND o.type=n.type AND o.priority=n.priority AND o.estimate=n.estimate AND COALESCE(o.assignee,0)=COALESCE(n.assignee,0) AND o.due_date=n.due_date
 WHERE n.project=(SELECT id FROM projects WHERE key='API') AND n.number>=? AND o.project=1 AND o.number BETWEEN 1 AND 20`, next)
	if same != 20 {
		t.Errorf("%d of 20 issues came over unchanged", same)
	}
}
