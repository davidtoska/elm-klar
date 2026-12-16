package main

import (
	"fmt"
	"strings"
	"testing"
)

func TestPortalChildren(t *testing.T) {
	a := newApp(t, true)
	r := a.get("/api/portal/children", a.kari())
	if r.status != 200 || len(r.items()) != 2 {
		t.Fatalf("Kari has two children: %d %s", r.status, r.body)
	}
	first := r.items()[0].(map[string]any)
	for _, k := range []string{"id", "number", "firstName", "yearLevel", "group"} {
		if _, ok := first[k]; !ok {
			t.Errorf("child lacks %s", k)
		}
	}
	omar := a.login("Omar Farah", roleGuardian, 2)
	if r = a.get("/api/portal/children", omar); len(r.items()) != 1 {
		t.Fatalf("Omar has one child: %s", r.body)
	}
	if got := a.get("/api/portal/children", a.admin()).status; got != 403 {
		t.Errorf("staff on the portal route: %d", got)
	}
	a.store.db.Exec(`UPDATE student_guardians SET portal_access=0 WHERE guardian_id=?`, a.one(`SELECT guardian_id FROM users WHERE email=?`, demoEmail("Omar Farah")))
	if r = a.get("/api/portal/children", omar); len(r.items()) != 0 {
		t.Errorf("without portal access: %s", r.body)
	}
}

func (a *testApp) portalPaths(child int64) []string {
	return []string{
		fmt.Sprintf("/api/portal/children/%d/timetable", child),
		fmt.Sprintf("/api/portal/children/%d/grades", child),
		fmt.Sprintf("/api/portal/children/%d/attendance", child),
		fmt.Sprintf("/api/portal/children/%d/report-cards", child),
	}
}

func absenceBody(from, to, reason string) map[string]any {
	return map[string]any{"from": from, "to": to, "reason": reason, "text": "Home with a cold"}
}

func TestGuardianSeesOnlyOwnChildren(t *testing.T) {
	a := newApp(t, true)
	kari := a.kari()
	other := a.one(`SELECT sg.student_id FROM student_guardians sg JOIN guardians g ON g.id=sg.guardian_id WHERE g.last_name='Farah' LIMIT 1`)
	for _, p := range a.portalPaths(other) {
		if r := a.get(p, kari); r.status != 404 {
			t.Errorf("%s: %d", p, r.status)
		}
	}
	if r := a.do("POST", fmt.Sprintf("/api/portal/children/%d/absence", other), absenceBody("2026-12-14", "2026-12-14", "illness"), opts{cookie: kari}); r.status != 404 {
		t.Errorf("absence for another child: %d", r.status)
	}
	for _, p := range a.portalPaths(a.emma()) {
		if r := a.get(p, kari); r.status != 200 {
			t.Errorf("own child %s: %d %s", p, r.status, r.body)
		}
	}
	if r := a.get("/api/students", kari); r.status != 403 {
		t.Errorf("/api/students: %d", r.status)
	}
	if r := a.do("PUT", "/api/students/1", map[string]any{"version": 1}, opts{cookie: kari}); r.status != 403 {
		t.Errorf("PUT /api/students/1: %d", r.status)
	}
	if r := a.get(fmt.Sprintf("/api/portal/report-cards/%d", a.one(`SELECT id FROM report_cards WHERE student_id=? LIMIT 1`, other)), kari); r.status != 404 {
		t.Errorf("another child's card: %d", r.status)
	}
}

func TestPortalShowsPublishedOnly(t *testing.T) {
	a := newApp(t, true)
	kari := a.kari()
	emma := a.emma()
	sec := a.one(`SELECT e.section_id FROM enrollments e WHERE e.student_id=? AND e.status='enrolled' LIMIT 1`, emma)
	a.store.db.Exec(`INSERT INTO grade_categories(section_id,name,weight,position) VALUES(?,'Tests',100,1)`, sec)
	cat := a.one(`SELECT id FROM grade_categories WHERE section_id=?`, sec)
	a.store.db.Exec(`INSERT INTO assessments(section_id,category_id,title,max_points_x10,due_on,counts,published,position) VALUES(?,?,'PUBLISHEDTEST',100,'2026-11-01',1,1,1),(?,?,'SECRETQUIZ',100,'2026-12-01',1,0,2)`, sec, cat, sec, cat)
	for _, t := range []string{"PUBLISHEDTEST", "SECRETQUIZ"} {
		a.store.db.Exec(`INSERT INTO scores(assessment_id,student_id,points_x10,flag,comment) VALUES((SELECT id FROM assessments WHERE title=?),?,55,'none','SECRETNOTE')`, t, emma)
	}
	card := a.one(`SELECT id FROM report_cards WHERE student_id=? AND status='published' LIMIT 1`, emma)
	a.store.db.Exec(`INSERT INTO report_cards(student_id,term_id,status,issued_on,signatory,homeroom_comment,lessons_total) SELECT student_id,(SELECT id FROM terms WHERE status<>'closed' LIMIT 1),'draft','2026-12-18','DRAFTSIGN','DRAFTTEXT',0 FROM report_cards WHERE id=?`, card)
	draft := a.one(`SELECT id FROM report_cards WHERE signatory='DRAFTSIGN'`)
	paths := append(a.portalPaths(emma), "/api/portal/children", fmt.Sprintf("/api/portal/report-cards/%d", card))
	for _, on := range []int{0, 1} {
		a.store.db.Exec(`UPDATE school_settings SET portal_shows_running_average=?`, on)
		for _, p := range paths {
			r := a.get(p, kari)
			if r.status != 200 {
				t.Fatalf("%s: %d %s", p, r.status, r.body)
			}
			for _, bad := range []string{"SECRETQUIZ", "SECRETNOTE", "DRAFTSIGN", "DRAFTTEXT", "homeroomComment\":\"DRAFT"} {
				if strings.Contains(string(r.body), bad) {
					t.Errorf("%s leaks %s", p, bad)
				}
			}
		}
		g := a.get(fmt.Sprintf("/api/portal/children/%d/grades", emma), kari).json()
		shown := false
		for _, s := range g["sections"].([]any) {
			shown = shown || s.(map[string]any)["percentBp"] != nil
		}
		if shown != (on == 1) {
			t.Errorf("running average switch %d: shown %v", on, shown)
		}
	}
	if r := a.get(fmt.Sprintf("/api/portal/report-cards/%d", draft), kari); r.status != 404 {
		t.Errorf("draft card: %d", r.status)
	}
	if n := len(a.get(fmt.Sprintf("/api/portal/children/%d/report-cards", emma), kari).items()); n != 1 {
		t.Errorf("published cards of Emma: %d", n)
	}
}

func TestGuardianReportsOnlyOwnChild(t *testing.T) {
	a := newApp(t, true)
	path := fmt.Sprintf("/api/portal/children/%d/absence", a.emma())
	if r := a.do("POST", path, absenceBody("2026-12-14", "2026-12-14", "illness"), opts{cookie: a.admin()}); r.status != 403 {
		t.Errorf("staff: %d", r.status)
	}
	omar := a.login("Omar Farah", roleGuardian, 2)
	if r := a.do("POST", path, absenceBody("2026-12-14", "2026-12-14", "illness"), opts{cookie: omar}); r.status != 404 {
		t.Errorf("another guardian: %d", r.status)
	}
	if a.count("absence_notices") != 0 && a.one(`SELECT count(*) FROM absence_notices WHERE source='guardian'`) != 0 {
		t.Error("a refused report left a notice")
	}
}

func TestGuardianAbsenceBecomesNotice(t *testing.T) {
	a := newApp(t, true)
	if st, _ := a.emmaMark(); st != "absent" {
		t.Fatalf("Emma starts absent, got %s", st)
	}
	r := a.do("POST", fmt.Sprintf("/api/portal/children/%d/absence", a.emma()), absenceBody("2026-12-14", "2026-12-15", "illness"), opts{cookie: a.kari()})
	if r.status != 201 || r.json()["marksChanged"] != 1.0 {
		t.Fatalf("report: %d %s", r.status, r.body)
	}
	if st, link := a.emmaMark(); st != "excused" || link == 0 {
		t.Errorf("the mark is %s, link %d", st, link)
	}
	if a.one(`SELECT count(*) FROM absence_notices WHERE source='guardian' AND guardian_id=(SELECT guardian_id FROM users WHERE email=?)`, demoEmail("Kari Haugen")) != 1 {
		t.Error("one notice with source guardian and the guardian's id")
	}
	if a.one(`SELECT count(*) FROM klar_audit WHERE action='notice.create'`) != 1 {
		t.Error("one audit row")
	}
	a.checkCounters("after a guardian report")
}

func TestPortalAbsenceDateLimits(t *testing.T) {
	a := newApp(t, true)
	kari := a.kari()
	path := fmt.Sprintf("/api/portal/children/%d/absence", a.emma())
	for name, b := range map[string]map[string]any{
		"yesterday":  absenceBody("2026-12-13", "2026-12-14", "illness"),
		"too far":    absenceBody("2026-12-20", "2026-12-20", "illness"),
		"too long":   absenceBody("2026-12-14", "2026-12-19", "illness"),
		"backwards":  absenceBody("2026-12-16", "2026-12-15", "illness"),
		"bad reason": absenceBody("2026-12-14", "2026-12-14", "holiday"),
		"no date":    absenceBody("", "", "illness"),
		"long text":  {"from": "2026-12-14", "to": "2026-12-14", "reason": "illness", "text": strings.Repeat("x", 501)},
	} {
		if r := a.do("POST", path, b, opts{cookie: kari}); r.status != 422 {
			t.Errorf("%s: %d %s", name, r.status, r.body)
		}
	}
	for _, ok := range [][2]string{{"2026-12-14", "2026-12-18"}, {"2026-12-19", "2026-12-19"}} {
		if r := a.do("POST", path, absenceBody(ok[0], ok[1], "appointment"), opts{cookie: kari}); r.status != 201 {
			t.Errorf("%v: %d %s", ok, r.status, r.body)
		}
	}
}

func TestHomeroomTeacherSeesOwnGroupOnly(t *testing.T) {
	a := newApp(t, true)
	a.closeGrading()
	ing := a.ingrid()
	own := a.one(`SELECT id FROM groups WHERE name='10B'`)
	other := a.one(`SELECT id FROM groups WHERE name='10A'`)
	list := a.get("/api/report-cards", ing).json()
	for _, g := range list["groups"].([]any) {
		if g.(map[string]any)["groupId"] != float64(own) {
			t.Errorf("a foreign group in the list: %v", g)
		}
	}
	if r := a.get(fmt.Sprintf("/api/report-cards?group=%d", own), ing); r.status != 200 || len(r.json()["items"].([]any)) == 0 {
		t.Errorf("own group: %d %s", r.status, r.body)
	}
	if r := a.get(fmt.Sprintf("/api/report-cards?group=%d", other), ing); r.status != 403 {
		t.Errorf("another group: %d", r.status)
	}
	card := a.one(`SELECT r.id FROM report_cards r JOIN students s ON s.id=r.student_id WHERE s.group_id=? AND r.status='draft' LIMIT 1`, other)
	if r := a.get(fmt.Sprintf("/api/report-cards/%d", card), ing); r.status != 403 {
		t.Errorf("another group's card: %d", r.status)
	}
}

func TestSessionCarriesGuardianLanguage(t *testing.T) {
	a := newApp(t, true)
	for who, want := range map[string]any{"Kari Haugen": "en", "Omar Farah": "nb"} {
		n := 1
		if who == "Omar Farah" {
			n = 2
		}
		if got := a.get("/api/session", a.login(who, roleGuardian, n)).json()["language"]; got != want {
			t.Errorf("%s: %v", who, got)
		}
	}
	if got := a.get("/api/session", a.admin()).json()["language"]; got != nil {
		t.Errorf("staff have no guardian language: %v", got)
	}
}
