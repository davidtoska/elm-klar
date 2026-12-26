package main

import (
	"fmt"
	"testing"
)

func (a *testApp) followupOf(student, reason string) int64 {
	return a.one(`SELECT COALESCE((SELECT f.id FROM followups f JOIN students s ON s.id=f.student_id WHERE s.number=? AND f.reason=? ORDER BY f.id LIMIT 1),0)`, student, reason)
}

func TestFollowupOpensOnChronicAbsence(t *testing.T) {
	a := newApp(t, true)
	want := a.one(`SELECT count(*) FROM (SELECT d.student_id FROM student_days d JOIN students s ON s.id=d.student_id
		WHERE s.status='active' AND d.date>'2026-11-14' AND d.date<='2026-12-14'
		GROUP BY d.student_id HAVING SUM(d.marks)>=20 AND (SUM(d.absent)+SUM(d.excused))*10>=SUM(d.marks))`)
	got := a.one(`SELECT count(*) FROM followups WHERE reason='chronic'`)
	if got != want {
		t.Errorf("%d chronic follow-ups, %d students over 10 %%", got, want)
	}
	if id := a.followupOf("S-20006", "limitExceeded"); id == 0 {
		t.Fatal("Yusuf Farah has no limitExceeded follow-up")
	}
	r := a.get("/api/followups", a.registrar())
	if r.status != 200 || len(r.items()) == 0 {
		t.Fatalf("queue: %d %s", r.status, r.body)
	}
	if first := r.items()[0].(map[string]any); first["reason"] != "limitExceeded" {
		t.Errorf("the queue starts with %v, want limitExceeded", first["reason"])
	}
	// a register save opens a follow-up through the same function, and a notice does not hide it
	d := a.get(fmt.Sprintf("/api/followups/%d", a.followupOf("S-20006", "limitExceeded")), a.registrar())
	body := d.json()
	if d.status != 200 || len(body["courses"].([]any)) == 0 || len(body["contacts"].([]any)) == 0 {
		t.Errorf("detail: %d %s", d.status, d.body)
	}
	// a homeroom teacher sees only the own group
	for _, it := range a.get("/api/followups?status=open&status=contacted&status=resolved", a.ingrid()).items() {
		if g := it.(map[string]any)["group"]; g != "10B" {
			t.Errorf("Ingrid sees a follow-up of group %v", g)
		}
	}
	if r := a.get(fmt.Sprintf("/api/followups/%d", a.followupOf("S-20006", "limitExceeded")), a.ingrid()); r.status != 404 {
		t.Errorf("Ingrid on Yusuf's follow-up: %d, want 404", r.status)
	}
	if r := a.get("/api/followups", a.kari()); r.status != 403 {
		t.Errorf("guardian: %d, want 403", r.status)
	}
}

func TestWarningOpensOnceAtThreshold(t *testing.T) {
	a := newApp(t, true)
	yusuf := a.studentID("S-20006")
	before := a.count("followups")
	for i := 0; i < 3; i++ {
		if err := afterMarksChanged(a.store.db, testNow, []int64{yusuf}); err != nil {
			t.Fatal(err)
		}
	}
	if after := a.count("followups"); after != before {
		t.Errorf("%d follow-ups after repeated runs, %d before", after, before)
	}
	// a section below the warning level opens nothing, one at it opens one warning
	if n := a.one(`SELECT count(*) FROM followups WHERE student_id=? AND reason='limitWarning'`, yusuf); n > 1 {
		t.Errorf("%d warnings for Yusuf, want at most one per section", n)
	}
	if n := a.one(`SELECT count(*) FROM (SELECT student_id,section_id,reason FROM followups WHERE status<>'resolved' GROUP BY 1,2,3 HAVING count(*)>1)`); n != 0 {
		t.Errorf("%d duplicate open follow-ups", n)
	}
	// the limit warning drafts a message to the guardians
	id := a.followupOf("S-20006", "limitExceeded")
	msgs := a.count("messages")
	r := a.do("POST", fmt.Sprintf("/api/followups/%d/warning", id), map[string]any{}, opts{cookie: a.registrar()})
	if r.status != 201 || a.count("messages") != msgs+1 {
		t.Fatalf("warning: %d %s", r.status, r.body)
	}
	if st := a.oneString(`SELECT status FROM messages ORDER BY id DESC LIMIT 1`); st != "draft" {
		t.Errorf("message is %s, want draft", st)
	}
}

func TestActionWritesContactNote(t *testing.T) {
	a := newApp(t, true)
	reg := a.registrar()
	id := a.followupOf("S-20006", "limitExceeded")
	path := fmt.Sprintf("/api/followups/%d/action", id)
	version := a.one(`SELECT version FROM followups WHERE id=?`, id)
	if r := a.do("POST", path, map[string]any{"version": version, "action": "resolved"}, opts{cookie: reg}); r.status != 422 {
		t.Errorf("resolve without a note: %d, want 422", r.status)
	}
	r := a.do("POST", path, map[string]any{"version": version, "action": "contacted", "note": "Called Omar Farah."}, opts{cookie: reg})
	if r.status != 200 {
		t.Fatalf("contacted: %d %s", r.status, r.body)
	}
	if st := a.oneString(fmt.Sprintf(`SELECT status FROM followups WHERE id=%d`, id)); st != "contacted" {
		t.Errorf("status %s", st)
	}
	notes := a.get(fmt.Sprintf("/api/students/%d/notes", a.studentID("S-20006")), reg).json()["items"].([]any)
	if len(notes) == 0 || notes[0].(map[string]any)["category"] != "contact" || notes[0].(map[string]any)["body"] != "Called Omar Farah." {
		t.Errorf("notes: %v", notes)
	}
	if r := a.do("POST", path, map[string]any{"version": version, "action": "resolved", "note": "Agreed a plan."}, opts{cookie: reg}); r.status != 409 {
		t.Errorf("stale version: %d, want 409", r.status)
	}
	version++
	if r := a.do("POST", path, map[string]any{"version": version, "action": "resolved", "note": "Agreed a plan."}, opts{cookie: reg}); r.status != 200 {
		t.Errorf("resolve: %d %s", r.status, r.body)
	}
	if n := a.one(`SELECT count(*) FROM student_notes WHERE student_id=? AND category='contact'`, a.studentID("S-20006")); n != 2 {
		t.Errorf("%d contact notes, want 2", n)
	}
}

// campus-g2-3: the note the app writes itself is said in the reader's language, what a person typed is not touched.
func TestNoteOfTheAppIsInTheLanguageOfTheReader(t *testing.T) {
	a := newApp(t, true)
	reg := a.registrar()
	id := a.followupOf("S-20006", "limitExceeded")
	path := fmt.Sprintf("/api/followups/%d/action", id)
	first := func(lang string) any {
		r := a.do("GET", fmt.Sprintf("/api/students/%d/notes", a.studentID("S-20006")), nil, opts{cookie: reg, lang: lang})
		return r.json()["items"].([]any)[0].(map[string]any)["body"]
	}
	for _, x := range []struct{ action, note, en, nb string }{
		{"contacted", "", "Guardian contacted about absence.", "Foresatte kontaktet om fravær."},
		{"resolved", "Agreed a plan.", "Absence follow-up resolved: Agreed a plan.", "Fraværsoppfølging løst: Agreed a plan."},
	} {
		version := a.one(`SELECT version FROM followups WHERE id=?`, id)
		if r := a.do("POST", path, map[string]any{"version": version, "action": x.action, "note": x.note}, opts{cookie: reg}); r.status != 200 {
			t.Fatalf("%s: %d %s", x.action, r.status, r.body)
		}
		if en, nb := first("en"), first("nb"); en != x.en || nb != x.nb {
			t.Errorf("%s: %q and %q", x.action, en, nb)
		}
	}
}

func TestRestrictedNotesOfficeOnly(t *testing.T) {
	a := newApp(t, true)
	reg, ingrid := a.registrar(), a.ingrid()
	own := a.one(`SELECT s.id FROM students s JOIN groups g ON g.id=s.group_id WHERE g.name='10B' ORDER BY s.id LIMIT 1`)
	other := a.studentID("S-20006")
	path := func(id int64) string { return fmt.Sprintf("/api/students/%d/notes", id) }
	add := func(id int64, cookie string, restricted bool, body string) reply {
		return a.do("POST", path(id), map[string]any{"category": "pastoral", "body": body, "restricted": restricted}, opts{cookie: cookie})
	}
	if r := add(own, reg, true, "Family matter, office only."); r.status != 201 {
		t.Fatalf("restricted note: %d %s", r.status, r.body)
	}
	if r := add(own, ingrid, false, "Quiet this week."); r.status != 201 {
		t.Fatalf("homeroom note: %d %s", r.status, r.body)
	}
	if r := add(own, ingrid, true, "Should not be allowed."); r.status != 403 {
		t.Errorf("teacher restricted note: %d, want 403", r.status)
	}
	if r := add(other, ingrid, false, "Not my group."); r.status != 404 {
		t.Errorf("teacher on another group: %d, want 404", r.status)
	}
	if n := len(a.get(path(own), reg).json()["items"].([]any)); n != 2 {
		t.Errorf("office sees %d notes, want 2", n)
	}
	items := a.get(path(own), ingrid).json()["items"].([]any)
	if len(items) != 1 || items[0].(map[string]any)["restricted"] != false {
		t.Errorf("teacher sees %v, want only the unrestricted note", items)
	}
	if r := a.get(path(own), a.kari()); r.status != 403 {
		t.Errorf("guardian: %d, want 403", r.status)
	}
}
