package main

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func TestCleanupOldRows(t *testing.T) {
	a := newApp(t, smallSeed.Issues)
	srv := a.h.(*Server)
	now := time.Now()
	srv.now = func() time.Time { return now }
	ada := a.admin()

	old := a.newIssue(ada, a.projectID("WEB"), map[string]any{"title": "Old in the trash"})
	fresh := a.newIssue(ada, a.projectID("WEB"), map[string]any{"title": "Fresh in the trash"})
	for _, d := range []IssueDetail{old, fresh} {
		expect(t, a.send(ada, "DELETE", "/api/issues/"+itoa(d.ID), nil), 204)
	}
	parent := a.newIssue(ada, a.projectID("WEB"), map[string]any{"title": "Old epic", "type": "epic"})
	child := a.newIssue(ada, a.projectID("WEB"), map[string]any{"title": "Its child", "parentId": parent.ID})
	expect(t, a.send(ada, "POST", "/api/issues/"+itoa(old.ID)+"/restore", nil), 200) // restore works before the 30 days
	expect(t, a.send(ada, "DELETE", "/api/issues/"+itoa(old.ID), nil), 204)
	set := func(id int64, age time.Duration) {
		if _, err := a.store.db.Exec(`UPDATE issues SET deleted_at=? WHERE id=?`, stamp(now.Add(-age)), id); err != nil {
			t.Fatal(err)
		}
	}
	day := 24 * time.Hour
	set(old.ID, 31*day)
	set(fresh.ID, 29*day)
	set(parent.ID, 40*day)
	set(child.ID, 35*day)

	expect(t, a.sendCSV(ada, "WEB", "clean-old", "Title\nOne\n"), 201)
	expect(t, a.sendCSV(ada, "WEB", "clean-new", "Title\nTwo\n"), 201)
	if _, err := a.store.db.Exec(`UPDATE imports SET created_at=? WHERE id=(SELECT min(id) FROM imports)`, stamp(now.Add(-25*time.Hour))); err != nil {
		t.Fatal(err)
	}
	if _, err := a.store.db.Exec(`UPDATE klar_idempotency SET at=? WHERE key='clean-old'`, stamp(now.Add(-25*time.Hour))); err != nil {
		t.Fatal(err)
	}

	if err := srv.cleanUp(); err != nil {
		t.Fatal(err)
	}
	left := func(id int64) int { return a.count(`SELECT count(*) FROM issues WHERE id=?`, id) }
	if left(old.ID) != 0 || left(child.ID) != 0 {
		t.Error("an issue over 30 days in the trash is still there")
	}
	if left(fresh.ID) != 1 {
		t.Error("an issue of 29 days is gone")
	}
	// The epic waited for its child; the next round takes it.
	if err := srv.cleanUp(); err != nil {
		t.Fatal(err)
	}
	if left(parent.ID) != 0 {
		t.Error("the epic is still there after its child went")
	}
	if n := a.count(`SELECT count(*) FROM klar_audit WHERE action='purge' AND entity_id IN(?,?,?) AND user_id IS NULL`, old.ID, child.ID, parent.ID); n != 3 {
		t.Errorf("%d audit rows for three purges", n)
	}
	if n := a.count(`SELECT count(*) FROM imports`); n != 1 {
		t.Errorf("%d imports left, want the new one", n)
	}
	if n := a.count(`SELECT count(*) FROM klar_idempotency WHERE key='clean-old'`); n != 0 {
		t.Error("an old idempotency key is still there")
	}
	if n := a.count(`SELECT count(*) FROM klar_idempotency WHERE key='clean-new'`); n != 1 {
		t.Error("a new idempotency key is gone")
	}
	if n := a.count(`SELECT count(*) FROM issues WHERE deleted_at=''`); n < 300 {
		t.Errorf("only %d live issues left", n)
	}
}

// Without --public the server gives the files that were compiled into it.
func TestEmbeddedClient(t *testing.T) {
	srv, err := newServer(t.TempDir()+"/embedded.sqlite", "", false)
	if err != nil {
		t.Fatal(err)
	}
	defer srv.app.Close()
	for path, want := range map[string]string{"/": "<!doctype html>", "/issues/WEB-1": "<!doctype html>", "/print.css": "@page", "/boot.js": "Elm"} {
		w := httptest.NewRecorder()
		srv.ServeHTTP(w, httptest.NewRequest("GET", path, nil))
		if w.Code != http.StatusOK || !strings.Contains(strings.ToLower(w.Body.String()), strings.ToLower(want)) {
			t.Errorf("%s: %d without %q", path, w.Code, want)
		}
	}
	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest("GET", "/embed.go", nil))
	if w.Code != http.StatusNotFound {
		t.Errorf("/embed.go: %d", w.Code)
	}
}

// A body over the cap is refused before it is read into memory.
func TestBodySizeCap(t *testing.T) {
	a := newApp(t, smallSeed.Issues)
	r := a.send(a.member(), "POST", "/api/issues", map[string]any{"projectId": 1, "title": "x", "description": strings.Repeat("a", 1<<20)})
	expect(t, r, 413)
}
