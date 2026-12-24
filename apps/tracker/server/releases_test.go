package main

import (
	"strings"
	"testing"
)

// newRelease makes a planned release of WEB through the API and answers it.
func newRelease(t *testing.T, a *app, token, name string) ReleaseRow {
	t.Helper()
	r := a.send(token, "POST", "/api/releases", map[string]any{"projectId": 1, "name": name, "targetDate": "2027-01-15"})
	expect(t, r, 201)
	var out ReleaseRow
	r.into(t, &out)
	return out
}

// webIssue makes an issue of WEB in a release, moved to a status when one is given.
func webIssue(t *testing.T, a *app, token, typ, title string, release int64, status string) IssueDetail {
	t.Helper()
	r := a.send(token, "POST", "/api/issues", map[string]any{"projectId": 1, "type": typ, "title": title, "releaseId": release, "estimate": 3})
	expect(t, r, 201)
	var d IssueDetail
	r.into(t, &d)
	if status != "" {
		a.store.db.Exec(`UPDATE projects SET workflow_mode='free' WHERE id=1`)
		r = a.send(token, "PATCH", "/api/issues/"+itoa(d.ID), map[string]any{"version": d.Version, "set": map[string]any{"status": status}})
		expect(t, r, 200)
		r.into(t, &d)
	}
	return d
}

func releasePath(r ReleaseRow, tail string) string { return "/api/releases/" + itoa(r.ID) + tail }

func TestReleaseNeedsOpenIssuesMoved(t *testing.T) {
	a := newApp(t, 330)
	lead := a.lead()
	from, to := newRelease(t, a, lead, "web 9.0"), newRelease(t, a, lead, "web 9.1")
	open := webIssue(t, a, lead, "story", "Still open", from.ID, "")
	webIssue(t, a, lead, "bug", "Closed", from.ID, "done")

	r := a.send(lead, "POST", releasePath(from, "/release"), map[string]any{"version": from.Version})
	expect(t, r, 409)
	if !strings.Contains(string(r.Raw), "openIssues") || !strings.Contains(string(r.Raw), "Still open") {
		t.Errorf("the refusal names the open issues: %s", r.Raw)
	}
	// It cannot go to itself, to another project's release or to one that is out.
	var out int64
	_ = a.store.db.QueryRow(`SELECT id FROM releases WHERE project=1 AND state='released' LIMIT 1`).Scan(&out)
	for _, wrong := range []int64{from.ID, out, 999999} {
		expect(t, a.send(lead, "POST", releasePath(from, "/release"), map[string]any{"version": from.Version, "moveOpenTo": wrong}), 422)
	}
	expect(t, a.send(lead, "POST", releasePath(from, "/release"), map[string]any{"version": from.Version + 1, "moveOpenTo": to.ID}), 409)
	r = a.send(lead, "POST", releasePath(from, "/release"), map[string]any{"version": from.Version, "moveOpenTo": to.ID})
	expect(t, r, 200)
	var done ReleaseDetail
	r.into(t, &done)
	if done.State != "released" || done.Issues != 1 || done.DoneIssues != 1 {
		t.Errorf("after the release: %s", r.Raw)
	}
	var moved IssueDetail
	a.get(lead, "/api/issues/"+itoa(open.ID)).into(t, &moved)
	if moved.ReleaseName != "web 9.1" || moved.Version != open.Version+1 {
		t.Errorf("the open issue is in %q at version %d", moved.ReleaseName, moved.Version)
	}
	if n := a.count(`SELECT count(*) FROM activity WHERE field='release' AND old_value='web 9.0' AND new_value='web 9.1'`); n != 1 {
		t.Errorf("%d activity rows of the move", n)
	}
	// A released release is read-only and takes no issues.
	expect(t, a.send(lead, "PUT", releasePath(from, ""), map[string]any{"version": done.Version, "notes": "x"}), 409)
	expect(t, a.send(lead, "POST", releasePath(from, "/release"), map[string]any{"version": done.Version}), 409)
	expect(t, a.send(lead, "PATCH", "/api/issues/"+itoa(open.ID), map[string]any{"version": moved.Version, "set": map[string]any{"releaseId": from.ID}}), 422)
	// 0 takes them out of every release.
	r = a.send(lead, "POST", releasePath(to, "/release"), map[string]any{"version": to.Version, "moveOpenTo": 0})
	expect(t, r, 200)
	a.get(lead, "/api/issues/"+itoa(open.ID)).into(t, &moved)
	if moved.ReleaseID != nil {
		t.Errorf("the open issue is still in release %d", *moved.ReleaseID)
	}
}

func TestNotesDraftGroupsByType(t *testing.T) {
	a := newApp(t, 330)
	lead := a.lead()
	rel := newRelease(t, a, lead, "web 9.0")
	webIssue(t, a, lead, "bug", "A *starred* total", rel.ID, "done")
	webIssue(t, a, lead, "story", "Pay by invoice", rel.ID, "done")
	webIssue(t, a, lead, "story", "Not ready", rel.ID, "")
	dup := webIssue(t, a, lead, "bug", "Said before", rel.ID, "done")
	a.store.db.Exec(`UPDATE issues SET resolution='duplicate' WHERE id=?`, dup.ID)
	var draft struct{ Markdown string }
	r := a.get(a.viewer(), releasePath(rel, "/notes-draft"))
	expect(t, r, 200)
	r.into(t, &draft)
	news, fixed := strings.Index(draft.Markdown, "## New"), strings.Index(draft.Markdown, "## Fixed")
	if news < 0 || fixed < news || !strings.Contains(draft.Markdown[news:fixed], "- Pay by invoice (WEB-") || !strings.Contains(draft.Markdown[fixed:], `- A \*starred\* total (WEB-`) {
		t.Errorf("draft:\n%s", draft.Markdown)
	}
	if strings.Contains(draft.Markdown, "Not ready") || strings.Contains(draft.Markdown, "Said before") {
		t.Errorf("the draft holds an open issue or a duplicate:\n%s", draft.Markdown)
	}
}

func TestReleaseNameUnique(t *testing.T) {
	a := newApp(t, 330)
	lead := a.lead()
	first := newRelease(t, a, lead, "web 9.0")
	r := a.send(lead, "POST", "/api/releases", map[string]any{"projectId": 1, "name": " WEB 9.0 "})
	expect(t, r, 422)
	if !strings.Contains(string(r.Raw), `"name"`) {
		t.Errorf("the message belongs to the name: %s", r.Raw)
	}
	other := newRelease(t, a, lead, "web 9.1")
	expect(t, a.send(lead, "PUT", releasePath(other, ""), map[string]any{"version": other.Version, "name": "web 9.0"}), 422)
	expect(t, a.send(lead, "PUT", releasePath(first, ""), map[string]any{"version": first.Version, "name": "web 9.0", "targetDate": ""}), 200)
	expect(t, a.send(lead, "PUT", releasePath(first, ""), map[string]any{"version": first.Version, "name": "late"}), 409)
	expect(t, a.send(lead, "POST", "/api/releases", map[string]any{"projectId": 1, "name": "x", "targetDate": "soon"}), 422)
	// The same name in another project is fine.
	expect(t, a.send(a.admin(), "POST", "/api/releases", map[string]any{"projectId": 2, "name": "web 9.0"}), 201)
}

func TestReleasePermissionsAndFilter(t *testing.T) {
	a := newApp(t, 330)
	lead := a.lead()
	rel := newRelease(t, a, lead, "web 9.0")
	body := map[string]any{"projectId": 1, "name": "not mine"}
	for name, token := range map[string]string{"a lead of another project": a.tora(), "a member": a.member(), "a viewer": a.viewer(), "a guest": a.as(roleGuest)} {
		if r := a.send(token, "POST", "/api/releases", body); r.Status != 403 {
			t.Errorf("%s creates a release: %d", name, r.Status)
		}
		for _, w := range []struct{ method, tail string }{{"PUT", ""}, {"POST", "/release"}} {
			if r := a.send(token, w.method, releasePath(rel, w.tail), map[string]any{"version": rel.Version}); r.Status != 403 {
				t.Errorf("%s %s %s: %d", name, w.method, w.tail, r.Status)
			}
		}
	}
	for _, path := range []string{"/api/releases?project=WEB", releasePath(rel, ""), releasePath(rel, "/notes-draft"), "/api/print/release/" + itoa(rel.ID)} {
		expect(t, a.get(a.viewer(), path), 200)
		expect(t, a.get(a.as(roleGuest), path), 403)
	}
	expect(t, a.get(lead, "/api/releases"), 422)

	is := webIssue(t, a, a.member(), "task", "In the release", rel.ID, "")
	var list issueList
	a.get(lead, "/api/issues?release="+itoa(rel.ID)).into(t, &list)
	if list.Total != 1 || list.Items[0].ID != is.ID {
		t.Errorf("the filter finds %d issues", list.Total)
	}
	expect(t, a.get(lead, "/api/issues?release=x"), 422)
	// An estimate set later makes the issue an estimated one.
	a.store.db.Exec(`UPDATE issues SET estimate=0,has_estimate=0 WHERE id=?`, is.ID)
	expect(t, a.send(lead, "PATCH", "/api/issues/"+itoa(is.ID), map[string]any{"version": is.Version, "set": map[string]any{"estimate": 5}}), 200)
	if a.count(`SELECT has_estimate FROM issues WHERE id=`+itoa(is.ID)) != 1 {
		t.Error("the issue has an estimate now")
	}
}
