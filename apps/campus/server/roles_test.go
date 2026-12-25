package main

import (
	"fmt"
	"net/url"
	"strings"
	"testing"
)

// What each role may see and do, and what the pages promise: the cases two testers found by driving the
// app with every role.

func TestStudentSearchKnowsNamesAsTheListWritesThem(t *testing.T) {
	a := newApp(t, true)
	c := a.registrar()
	id := a.studentID("S-20026")
	a.mustExec(`UPDATE students SET first_name='Tobias',last_name='Ødegård',sort_name='Ødegård tobias' WHERE id=?`, id)
	for _, q := range []string{"Ødegård, Tobias", "Tobias Ødegård", "odegard", "ØDEGÅRD", "ødega", "S-20026", "tobias s-20026"} {
		found := false
		for _, x := range a.get("/api/students?q="+url.QueryEscape(q), c).items() {
			found = found || x.(map[string]any)["number"] == "S-20026"
		}
		if !found {
			t.Errorf("%q does not find Tobias Ødegård", q)
		}
	}
	if r := a.get("/api/search?q="+url.QueryEscape("odegard, tobias"), c); !strings.Contains(string(r.body), "Ødegård") {
		t.Errorf("the palette does not find him: %s", r.body)
	}
	if n := len(a.get("/api/students?q=%2C", c).items()); n != 0 {
		t.Errorf("a comma alone finds %d students", n)
	}
	a.mustExec(`UPDATE guardians SET first_name='Zoë',last_name='Quality',sort_name='quality zoë' WHERE id=1`)
	if n := len(a.get("/api/guardians?q=zoe", c).items()); n != 1 {
		t.Errorf("zoe finds %d guardians", n)
	}
}

func TestChronicFilterNeedsAttendance(t *testing.T) {
	a := newApp(t, true)
	bursar := a.bursar()
	for _, path := range []string{"/api/students?chronic=true", "/api/students/export.csv?chronic=true", "/api/students?chronic=false"} {
		if r := a.get(path, bursar); r.status != 403 {
			t.Errorf("bursar on %s: %d", path, r.status)
		}
	}
	if r := a.get("/api/students?sort=attendance", bursar); r.status != 422 {
		t.Errorf("a bursar sorts by attendance: %d", r.status)
	}
	if r := a.get("/api/students", bursar); r.status != 200 {
		t.Errorf("bursar on the plain list: %d", r.status)
	}
	// a teacher sees absence only for the students they see in full
	for _, x := range a.get("/api/students?chronic=true&pageSize=100", a.ingrid()).items() {
		if m := x.(map[string]any); m["view"] != "full" {
			t.Errorf("the filter names %v, whose absence the teacher may not read", m["lastName"])
		}
	}
}

func TestLimitedViewHasNoMarks(t *testing.T) {
	a := newApp(t, true)
	emma := a.emma()
	path := fmt.Sprintf("/api/students/%d/enrolments", emma)
	marks := func(cookie string) (n int) {
		for _, x := range a.get(path, cookie).items() {
			if m, _ := x.(map[string]any)["finalMark"].(string); m != "" {
				n++
			}
		}
		return n
	}
	if marks(a.registrar()) == 0 {
		t.Fatal("Emma has no final marks to hide")
	}
	if r := a.get(fmt.Sprintf("/api/students/%d", emma), a.ingrid()); r.json()["view"] != "limited" {
		t.Fatalf("Ingrid sees Emma in full: %s", r.body)
	}
	for name, cookie := range map[string]string{"teacher": a.ingrid(), "bursar": a.bursar()} {
		if n := marks(cookie); n != 0 {
			t.Errorf("the %s sees %d marks", name, n)
		}
	}
	// the roster of a section somebody else teaches
	section := a.one(`SELECT e.section_id FROM enrollments e WHERE e.final_mark IS NOT NULL AND e.section_id NOT IN
		(SELECT section_id FROM section_teachers x JOIN staff s ON s.id=x.staff_id WHERE s.first_name='Ingrid') LIMIT 1`)
	roster := string(a.get(fmt.Sprintf("/api/sections/%d/roster", section), a.ingrid()).body)
	if strings.Contains(roster, `"finalMark":"1"`) || strings.Contains(roster, `"finalMark":"4"`) || strings.Contains(roster, `"finalMark":"5"`) {
		t.Error("the roster of another teacher's section shows its marks")
	}
}

func TestRegisterKeepsTheNoticeWhenItIsStored(t *testing.T) {
	a := newApp(t, true)
	c := a.ingrid()
	id := a.dueLesson()
	excused := func(note string) map[string]any {
		t.Helper()
		for _, x := range a.register(id, c).json()["rows"].([]any) {
			if m := x.(map[string]any); m["noticeId"] != nil {
				if m["status"] != "excused" || m["note"] != note {
					t.Errorf("the student with a notice: %v", m)
				}
				return m
			}
		}
		t.Fatal("no row carries a notice")
		return nil
	}
	excused("Illness")
	first := a.register(id, c).json()
	if r := a.putRegister(id, first["lesson"].(map[string]any)["version"], allPresent(first["rows"].([]any), nil), c); r.status != 200 {
		t.Fatalf("save: %d %s", r.status, r.body)
	}
	excused("Illness") // the saved row still says which notice covers it
}

func TestNoticeReasonIsWrittenAsAWord(t *testing.T) {
	a := newApp(t, true)
	r := a.do("GET", fmt.Sprintf("/api/lessons/%d/register", a.dueLesson()), nil, opts{cookie: a.ingrid(), lang: "nb"})
	if !strings.Contains(string(r.body), `"note":"Sykdom"`) || strings.Contains(string(r.body), "illness") {
		t.Errorf("the Norwegian note: %s", r.body)
	}
}

func TestTheSameAbsenceIsReportedOnce(t *testing.T) {
	a := newApp(t, true)
	kari, path := a.kari(), fmt.Sprintf("/api/portal/children/%d/absence", a.emma())
	if r := a.do("POST", path, absenceBody("2026-12-16", "2026-12-17", "family"), opts{cookie: kari}); r.status != 201 {
		t.Fatalf("first: %d %s", r.status, r.body)
	}
	before := a.count("absence_notices")
	for _, days := range [][2]string{{"2026-12-16", "2026-12-17"}, {"2026-12-17", "2026-12-17"}} {
		r := a.do("POST", path, absenceBody(days[0], days[1], "family"), opts{cookie: kari})
		if f, _ := r.json()["fields"].(map[string]any); r.status != 422 || f["from"] == nil {
			t.Errorf("%v again: %d %s", days, r.status, r.body)
		}
	}
	office := map[string]any{"studentId": a.emma(), "from": "2026-12-16", "to": "2026-12-16", "reason": "illness", "text": "", "reportedBy": ""}
	if r := a.do("POST", "/api/absence-notices", office, opts{cookie: a.registrar()}); r.status != 422 {
		t.Errorf("the office records the same day: %d", r.status)
	}
	if n := a.count("absence_notices"); n != before {
		t.Errorf("%d notices, was %d", n, before)
	}
	// one day more is something new
	if r := a.do("POST", path, absenceBody("2026-12-17", "2026-12-18", "family"), opts{cookie: kari}); r.status != 201 {
		t.Errorf("a longer absence: %d %s", r.status, r.body)
	}
}

func TestCardAndTranscriptAgreeOnCredits(t *testing.T) {
	a := newApp(t, true)
	c := a.registrar()
	card := a.one(`SELECT r.id FROM report_cards r JOIN terms t ON t.id=r.term_id JOIN report_card_lines l ON l.report_card_id=r.id
		WHERE r.status='published' AND r.superseded_by IS NULL AND t.status='closed' AND l.mark='1' LIMIT 1`)
	if card == 0 {
		t.Fatal("no published card with the mark 1")
	}
	body := a.get(fmt.Sprintf("/api/report-cards/%d", card), c).json()
	onCard := map[string]float64{}
	for _, x := range body["lines"].([]any) {
		l := x.(map[string]any)
		onCard[l["courseCode"].(string)] = l["credits"].(float64)
		if l["mark"] == "1" && l["credits"].(float64) != 0 {
			t.Errorf("the mark 1 gives credits: %v", l)
		}
	}
	for _, x := range a.get(fmt.Sprintf("/api/students/%.0f/transcript", body["studentId"]), c).json()["terms"].([]any) {
		term := x.(map[string]any)
		if term["cardId"] != body["id"] {
			continue
		}
		for _, y := range term["lines"].([]any) {
			if l := y.(map[string]any); onCard[l["courseCode"].(string)] != l["credits"] {
				t.Errorf("%v: %v on the card, %v on the transcript", l["courseCode"], onCard[l["courseCode"].(string)], l["credits"])
			}
		}
	}
}

func TestBandsMustFall(t *testing.T) {
	a := newApp(t, true)
	admin := a.admin()
	school := a.get("/api/school", admin).json()
	put := func(change map[string]float64) reply {
		var bands []map[string]any
		for _, x := range school["bands"].([]any) {
			b := x.(map[string]any)
			bp := b["minBp"]
			if v, ok := change[b["mark"].(string)]; ok {
				bp = v
			}
			bands = append(bands, map[string]any{"mark": b["mark"], "minBp": bp})
		}
		body := map[string]any{"bands": bands}
		for _, k := range []string{"version", "registerLockDays", "absenceLimitBp", "absenceWarnBp", "absenceLimitFromYear", "portalShowsRunningAverage"} {
			body[k] = school[k]
		}
		return a.do("PUT", "/api/school", body, opts{cookie: admin})
	}
	for name, c := range map[string]struct {
		change map[string]float64
		field  string
	}{
		"5 above 6":    {map[string]float64{"5": 9500}, "bands.5"},
		"5 equal to 6": {map[string]float64{"5": 9000}, "bands.5"},
		"over 100":     {map[string]float64{"6": 13000}, "bands.6"},
		"not a number": {map[string]float64{"4": -1}, "bands.4"},
		"4 above 5":    {map[string]float64{"4": 8900}, "bands.4"},
	} {
		r := put(c.change)
		if f, _ := r.json()["fields"].(map[string]any); r.status != 422 || f[c.field] == nil {
			t.Errorf("%s: %d %s", name, r.status, r.body)
		}
	}
	if r := put(map[string]float64{"5": 8000}); r.status != 200 {
		t.Errorf("bands in order: %d %s", r.status, r.body)
	}
}

func TestLessonCannotMoveIntoThePast(t *testing.T) {
	a := newApp(t, true)
	id, version := a.plainLesson()
	r := a.patchLesson(id, map[string]any{"version": version, "date": "2026-12-01"}, a.registrar())
	past := false
	for _, k := range clashKinds(r) {
		past = past || k == "past"
	}
	if r.status != 409 || !past {
		t.Fatalf("a move to 1 December: %d %s", r.status, r.body)
	}
	for _, x := range r.json()["current"].(map[string]any)["suggestions"].([]any) {
		if day := x.(map[string]any)["date"].(string); day < "2026-12-14" {
			t.Errorf("a day that has passed is suggested: %s", day)
		}
	}
	if a.one(`SELECT count(*) FROM lessons WHERE id=? AND date='2026-12-16'`, id) != 1 {
		t.Error("the lesson moved")
	}
}

func TestCoverMarksTeachersAtTheMaximum(t *testing.T) {
	a := newApp(t, true)
	j := a.coverOf(coverDay)
	for _, x := range j["lessons"].([]any) {
		l := x.(map[string]any)
		full := false
		for _, y := range l["free"].([]any) {
			f := y.(map[string]any)
			if want := f["load"].(float64)+l["length"].(float64) > f["max"].(float64); f["full"] != want {
				t.Errorf("%v: full is %v", f, f["full"])
			}
			if full && f["full"] == false {
				t.Errorf("%v comes after a teacher at the maximum", f["name"])
			}
			full = full || f["full"] == true
		}
	}
}

func TestReminderSaysWhyTeachersAreSkipped(t *testing.T) {
	a := newApp(t, true)
	var ids []int64
	for _, x := range a.get("/api/attendance/day", a.registrar()).items() {
		if l := x.(map[string]any); l["state"] == "missing" {
			ids = append(ids, int64(l["id"].(float64)))
		}
	}
	remind := func() map[string]any {
		return a.do("POST", "/api/attendance/remind", map[string]any{"lessonIds": ids}, opts{cookie: a.registrar()}).json()
	}
	first := remind()
	if first["recentlyReminded"].(float64) != 0 || first["noAccount"].(float64) == 0 || first["reminded"].(float64) == 0 {
		t.Errorf("the first reminder ever: %v", first)
	}
	if second := remind(); second["recentlyReminded"] != first["reminded"] || second["noAccount"] != first["noAccount"] {
		t.Errorf("the second: %v after %v", second, first)
	}
}

func TestIssueEveryMatchingDraft(t *testing.T) {
	a := newApp(t, true)
	c := a.bursar()
	if r := a.bill(c, "run", 8, 9, 10); r.status != 200 && r.status != 201 {
		t.Fatalf("billing run: %d %s", r.status, r.body)
	}
	drafts := a.one(`SELECT count(*) FROM invoices WHERE status='draft'`)
	except := a.one(`SELECT id FROM invoices WHERE status='draft' LIMIT 1`)
	r := a.do("POST", "/api/invoices/issue?status=draft", map[string]any{"matching": true, "except": []int64{except}}, opts{cookie: c})
	if r.status != 200 || int64(r.json()["issued"].(float64)) != drafts-1 {
		t.Fatalf("%d drafts: %d %s", drafts, r.status, r.body)
	}
	if n := a.one(`SELECT count(*) FROM invoices WHERE status='draft'`); n != 1 {
		t.Errorf("%d drafts are left, want the one left out", n)
	}
}

func TestCloseStatusIsForTheOffice(t *testing.T) {
	a := newApp(t, true)
	path := fmt.Sprintf("/api/terms/%d/close-status", a.gradingTerm())
	if r := a.get(path, a.ingrid()); r.status != 403 {
		t.Errorf("teacher: %d", r.status)
	}
	if r := a.get(path, a.registrar()); r.status != 200 {
		t.Errorf("registrar: %d", r.status)
	}
}

func TestRatesAreRounded(t *testing.T) {
	for _, c := range [][3]int{{19, 21, 9048}, {41, 42, 9762}, {2, 3, 6667}, {1, 3, 3333}, {0, 0, 0}, {5, 5, 10000}} {
		if got := rateBp(c[0], c[1]); got != c[2] {
			t.Errorf("%d of %d: %d, want %d", c[0], c[1], got, c[2])
		}
	}
	if plural(1, "mark", "marks") != "1 mark" || plural(0, "mark", "marks") != "0 marks" {
		t.Error("plural")
	}
}

func TestPortalHomeCountsUnreadMessages(t *testing.T) {
	a := newApp(t, true)
	kari := a.kari()
	home, inbox := a.get("/api/portal/children", kari).json(), a.get("/api/portal/messages", kari).json()
	if home["unreadMessages"] == nil || home["unreadMessages"] != inbox["unread"] {
		t.Errorf("home says %v, the inbox %v", home["unreadMessages"], inbox["unread"])
	}
}
