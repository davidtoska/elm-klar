package main

import (
	csvfile "encoding/csv"
	"fmt"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
)

func csvRows(t *testing.T, r reply) [][]string {
	t.Helper()
	body := strings.TrimPrefix(string(r.Raw), "\xEF\xBB\xBF")
	rows, err := csvfile.NewReader(strings.NewReader(body)).ReadAll()
	if err != nil {
		t.Fatalf("csv: %v\n%.300s", err, body)
	}
	return rows
}

func TestExportRowsEqualTotal(t *testing.T) {
	a := newApp(t, 600)
	viewer := a.viewer()
	for _, q := range []string{"", "?project=WEB&category=open", "?q=cache&sort=key&dir=asc", "?assignee=none&priority=high,urgent"} {
		r := a.get(viewer, "/api/issues/export.csv"+q)
		expect(t, r, 200)
		if !strings.HasPrefix(r.Header.Get("Content-Type"), "text/csv") || !strings.HasPrefix(string(r.Raw), "\xEF\xBB\xBF") {
			t.Fatalf("headers: %v", r.Header)
		}
		if !strings.Contains(r.Header.Get("Content-Disposition"), "tracker-issues-") {
			t.Fatalf("disposition: %s", r.Header.Get("Content-Disposition"))
		}
		var list issueList
		a.get(viewer, "/api/issues"+q).into(t, &list)
		if got := len(csvRows(t, r)); got != list.Total+1 {
			t.Fatalf("%q: %d rows, want %d", q, got, list.Total+1)
		}
	}
	if a.count(`SELECT count(*) FROM klar_audit WHERE action='export.csv'`) != 4 {
		t.Fatal("each export is audited")
	}
	expect(t, a.get(viewer, "/api/issues/export.csv?nonsense=1"), 422)
	expect(t, a.get(viewer, "/api/issues/export.csv?sort=nonsense"), 422)
	expect(t, a.get(a.as(roleGuest), "/api/issues/export.csv"), 403)
	expect(t, a.get("", "/api/issues/export.csv"), 401)
	// The header row is in the language of the request.
	nb := httptestGet(a, viewer, "/api/issues/export.csv?project=WEB", "nb")
	if rows := csvRows(t, nb); rows[0][0] != "Nøkkel" {
		t.Fatalf("header: %v", rows[0])
	}
}

func TestExportFormulaGuard(t *testing.T) {
	a := newApp(t, 600)
	rows := csvRows(t, a.get(a.member(), "/api/issues/export.csv?q="+url.QueryEscape("WEB-6")))
	if len(rows) != 2 || rows[1][0] != "WEB-6" || !strings.HasPrefix(rows[1][1], "'=SUM") {
		t.Fatalf("rows: %v", rows)
	}
}

func TestSoftDeleteHidesEverywhere(t *testing.T) {
	a := newApp(t, 600)
	lead, member := a.lead(), a.member()
	web := a.projectID("WEB")
	id := a.newIssue(lead, web, map[string]any{"title": "Soft delete probe zebra"}).ID
	key := a.keyOf(id)
	var before struct{ Total int }
	a.get(member, "/api/issues/summary?project=WEB").into(t, &before)
	expect(t, a.send(member, "DELETE", fmt.Sprintf("/api/issues/%d", id), nil), 403)
	expect(t, a.send(lead, "DELETE", fmt.Sprintf("/api/issues/%d", id), nil), 204)
	if a.count(`SELECT count(*) FROM issues WHERE id=? AND deleted_at<>''`, id) != 1 {
		t.Fatal("the row is gone, not marked")
	}
	var after struct{ Total int }
	a.get(member, "/api/issues/summary?project=WEB").into(t, &after)
	if after.Total != before.Total-1 {
		t.Fatalf("summary %d, was %d", after.Total, before.Total)
	}
	var list issueList
	a.get(member, "/api/issues?q=zebra").into(t, &list)
	if list.Total != 0 {
		t.Fatal("the list shows a deleted issue")
	}
	for _, path := range []string{fmt.Sprintf("/api/issues/%d", id), "/api/issue-keys/" + key, fmt.Sprintf("/api/issues/%d/comments", id)} {
		expect(t, a.get(member, path), 404)
	}
	if r := a.get(member, "/api/search?q=zebra"); strings.Contains(string(r.Raw), "zebra") {
		t.Fatalf("search finds it: %s", r.Raw)
	}
	expect(t, a.send(member, "PATCH", fmt.Sprintf("/api/issues/%d", id), map[string]any{"version": 1, "set": map[string]any{"priority": "low"}}), 404)
	// The person who may restore it still reads it, marked as deleted.
	var d IssueDetail
	r := a.get(lead, "/api/issue-keys/"+key)
	expect(t, r, 200)
	r.into(t, &d)
	if !d.Deleted {
		t.Fatalf("not marked: %s", r.Raw)
	}
	// An issue with children is not deleted.
	epic := a.newIssue(lead, web, map[string]any{"title": "Epic with a child", "type": "epic"}).ID
	a.newIssue(lead, web, map[string]any{"title": "The child", "parentId": epic})
	r = a.send(lead, "DELETE", fmt.Sprintf("/api/issues/%d", epic), nil)
	expect(t, r, 409)
	var p problemBody
	r.into(t, &p)
	if p.Code != "hasChildren" {
		t.Fatalf("code %s", p.Code)
	}
	// A bulk delete skips it with the same reason and deletes the rest, and its undo brings them back.
	free := a.newIssue(lead, web, map[string]any{"title": "Bulk delete probe"}).ID
	got := a.bulkOf(a.bulk(lead, "/api/issues/bulk", []int64{epic, free}, map[string]any{"delete": true}))
	if got.WillChange != 1 || len(got.Skipped) != 1 || got.Skipped[0].Reason != "hasChildren" {
		t.Fatalf("answer: %+v", got)
	}
	expect(t, a.bulk(member, "/api/issues/bulk", []int64{free}, map[string]any{"delete": true}), 403)
	expect(t, a.send(lead, "POST", fmt.Sprintf("/api/bulk/%d/undo", got.OperationID), nil), 200)
	if a.count(`SELECT count(*) FROM issues WHERE id=? AND deleted_at=''`, free) != 1 {
		t.Fatal("the undo did not bring the issue back")
	}
}

func TestRestoreDeleted(t *testing.T) {
	a := newApp(t, 600)
	lead, member := a.lead(), a.member()
	id := a.newIssue(lead, a.projectID("WEB"), map[string]any{"title": "Restore probe"}).ID
	path := fmt.Sprintf("/api/issues/%d/restore", id)
	expect(t, a.send(lead, "POST", path, nil), 404) // not deleted
	expect(t, a.send(lead, "DELETE", fmt.Sprintf("/api/issues/%d", id), nil), 204)
	expect(t, a.send(member, "POST", path, nil), 403)
	r := a.send(lead, "POST", path, nil)
	expect(t, r, 200)
	var d IssueDetail
	r.into(t, &d)
	if d.Deleted || d.ID != id {
		t.Fatalf("answer: %s", r.Raw)
	}
	expect(t, a.get(member, fmt.Sprintf("/api/issues/%d", id)), 200)
	var list issueList
	a.get(member, "/api/issues?q=probe").into(t, &list)
	found := false
	for _, it := range list.Items {
		found = found || it.ID == id
	}
	if !found {
		t.Fatal("the restored issue is not in the list")
	}
	if a.count(`SELECT count(*) FROM klar_audit WHERE action IN ('delete','restore') AND entity_id=?`, id) != 2 {
		t.Fatal("delete and restore are audited")
	}
	// The row of the log names the issue, as the one of the delete does (tracker-f2-3).
	if a.count(`SELECT count(*) FROM klar_audit WHERE action='restore' AND entity_id=? AND summary=?`, id, "Restored "+a.keyOf(id)+" Restore probe") != 1 {
		t.Fatal("the restore does not name its issue")
	}
}

// httptestGet reads a path with an Accept-Language.
func httptestGet(a *app, token, path, lang string) reply {
	r := httptest.NewRequest("GET", path, nil)
	r.AddCookie(&http.Cookie{Name: sessionCookie, Value: token})
	r.Header.Set("Accept-Language", lang)
	w := httptest.NewRecorder()
	a.h.ServeHTTP(w, r)
	return reply{w.Code, w.Header(), w.Body.Bytes()}
}
