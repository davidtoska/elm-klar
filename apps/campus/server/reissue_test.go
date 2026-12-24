package main

import (
	"fmt"
	"path/filepath"
	"testing"
	"time"
)

// publishedCard is a published card of a closed term of a student in 10B, whole.
func (a *testApp) publishedCard(cookie string) map[string]any {
	a.t.Helper()
	id := a.one(`SELECT r.id FROM report_cards r JOIN students s ON s.id=r.student_id JOIN groups g ON g.id=s.group_id JOIN terms t ON t.id=r.term_id
		WHERE g.name='10B' AND r.status='published' AND t.status='closed' ORDER BY t.starts_on DESC,r.id LIMIT 1`)
	r := a.get(fmt.Sprintf("/api/report-cards/%d", id), cookie)
	if r.status != 200 {
		a.t.Fatalf("card: %d %s", r.status, r.body)
	}
	return r.json()
}

func (a *testApp) reissue(card map[string]any, body map[string]any, cookie string) reply {
	return a.do("POST", fmt.Sprintf("/api/report-cards/%.0f/reissue", card["id"]), body, opts{cookie: cookie})
}

func TestReissueKeepsOldCard(t *testing.T) {
	a := newApp(t, true)
	office := a.registrar()
	old := a.publishedCard(office)
	line := old["lines"].([]any)[0].(map[string]any)
	other := "2"
	if line["mark"] == "2" {
		other = "3"
	}
	change := func(mark string) []map[string]any {
		return []map[string]any{{"id": line["id"], "mark": mark, "percentBp": line["percentBp"], "comment": line["comment"]}}
	}
	body := func(reason, mark string) map[string]any {
		return map[string]any{"version": old["version"], "reason": reason, "lines": change(mark)}
	}
	for name, x := range map[string]struct {
		body   map[string]any
		cookie string
		status int
		field  string
	}{
		"a teacher":        {body("Wrong mark", other), a.ingrid(), 403, ""},
		"a guardian":       {body("Wrong mark", other), a.kari(), 403, ""},
		"no reason":        {body(" ", other), office, 422, "reason"},
		"nothing changed":  {body("Wrong mark", line["mark"].(string)), office, 422, "lines"},
		"an unknown mark":  {body("Wrong mark", "7"), office, 422, "lines.0.mark"},
		"another's line":   {map[string]any{"version": old["version"], "reason": "x", "lines": []map[string]any{{"id": 999999999, "mark": "4"}}}, office, 422, "lines.0.id"},
		"an older version": {map[string]any{"version": 99, "reason": "x", "lines": change(other)}, office, 409, ""},
	} {
		r := a.reissue(old, x.body, x.cookie)
		if r.status != x.status {
			t.Errorf("%s: %d %s, want %d", name, r.status, r.body, x.status)
		}
		if fields, _ := r.json()["fields"].(map[string]any); x.field != "" && fields[x.field] == nil {
			t.Errorf("%s: no message on %s: %s", name, x.field, r.body)
		}
	}
	r := a.reissue(old, body("The exam was marked twice", other), office)
	if r.status != 200 {
		t.Fatalf("reissue: %d %s", r.status, r.body)
	}
	card := r.json()
	if card["id"] == old["id"] || card["correctedOn"] != "2026-12-14" || card["issuedOn"] != old["issuedOn"] || card["replaces"] != old["id"] ||
		card["lines"].([]any)[0].(map[string]any)["mark"] != other || len(card["lines"].([]any)) != len(old["lines"].([]any)) {
		t.Errorf("the new card: %s", r.body)
	}
	kept := a.get(fmt.Sprintf("/api/report-cards/%.0f", old["id"]), office).json()
	if fmt.Sprint(kept["lines"]) != fmt.Sprint(old["lines"]) || kept["supersededBy"] != card["id"] {
		t.Errorf("the old card changed: %v", kept)
	}
	if r = a.reissue(old, map[string]any{"version": kept["version"], "reason": "again", "lines": change("5")}, office); r.status != 409 || r.json()["code"] != "cardSuperseded" {
		t.Errorf("reissue of a replaced card: %d %s", r.status, r.body)
	}
	// one current card in the lists; the closed term's enrolment is as it was
	student, term := int64(old["studentId"].(float64)), int64(old["termId"].(float64))
	if n := a.one(`SELECT count(*) FROM report_cards WHERE student_id=? AND term_id=? AND superseded_by IS NULL`, student, term); n != 1 {
		t.Errorf("%d current cards", n)
	}
	seen := 0
	for _, x := range a.get(fmt.Sprintf("/api/report-cards?term=%d&group=%d", term, a.one(`SELECT group_id FROM students WHERE id=?`, student)), office).items() {
		if x.(map[string]any)["studentId"] == old["studentId"] {
			seen++
			if x.(map[string]any)["id"] != card["id"] {
				t.Error("the group lists the old card")
			}
		}
	}
	if seen != 1 {
		t.Errorf("the student is %d times in the group", seen)
	}
}

func TestReissueInThePortal(t *testing.T) {
	a := newApp(t, true)
	office, kari := a.registrar(), a.kari()
	list := func() []any {
		return a.get(fmt.Sprintf("/api/portal/children/%d/report-cards", a.emma()), kari).items()
	}
	before := list()
	id := before[0].(map[string]any)["id"]
	old := a.get(fmt.Sprintf("/api/report-cards/%.0f", id), office).json()
	line := old["lines"].([]any)[0].(map[string]any)
	mark := "2"
	if line["mark"] == mark {
		mark = "3"
	}
	r := a.reissue(old, map[string]any{"version": old["version"], "reason": "Counted wrong", "lines": []map[string]any{{"id": line["id"], "mark": mark, "comment": ""}}}, office)
	if r.status != 200 {
		t.Fatalf("reissue: %d %s", r.status, r.body)
	}
	after := list()
	if len(after) != len(before) || after[0].(map[string]any)["correctedOn"] != "2026-12-14" || after[0].(map[string]any)["id"] == id {
		t.Errorf("the guardian's list: %v", after)
	}
	if r = a.get(fmt.Sprintf("/api/portal/report-cards/%.0f", id), kari); r.status != 404 {
		t.Errorf("the replaced card in the portal: %d", r.status)
	}
	card := a.get(fmt.Sprintf("/api/portal/report-cards/%.0f", after[0].(map[string]any)["id"]), kari).json()
	if card["correctedOn"] != "2026-12-14" || card["reissueReason"] != nil {
		t.Errorf("the guardian's card: %v", card)
	}
	// the grades pages show the corrected mark, not the one the term closed with
	found := false
	for _, x := range a.get(fmt.Sprintf("/api/portal/children/%d/grades", a.emma()), kari).json()["sections"].([]any) {
		s := x.(map[string]any)
		if s["term"] == old["term"] && s["finalMark"] == mark {
			found = true
		}
	}
	if !found {
		t.Error("the corrected mark is not on the grades page")
	}
}

func TestBatchPrintHasEveryStudent(t *testing.T) {
	a := newApp(t, true)
	card := a.publishedCard(a.admin())
	student := int64(card["studentId"].(float64))
	group := a.one(`SELECT group_id FROM students WHERE id=?`, student)
	path := fmt.Sprintf("/api/report-cards/print?term=%.0f&group=%d", card["termId"], group)
	r := a.get(path, a.ingrid())
	if r.status != 200 {
		t.Fatalf("the homeroom teacher: %d %s", r.status, r.body)
	}
	cards := r.json()["cards"].([]any)
	if want := a.one(`SELECT count(*) FROM students WHERE group_id=?`, group); int64(len(cards)) != want || want == 0 {
		t.Errorf("%d cards for %d students", len(cards), want)
	}
	for _, x := range cards {
		if len(x.(map[string]any)["lines"].([]any)) == 0 {
			t.Error("a card with no lines")
		}
	}
	other := a.one(`SELECT id FROM groups WHERE homeroom_teacher_id<>(SELECT homeroom_teacher_id FROM groups WHERE id=?) LIMIT 1`, group)
	for _, x := range []struct {
		query, cookie string
		status        int
	}{{fmt.Sprintf("?group=%d", other), a.ingrid(), 403}, {fmt.Sprintf("?group=%d", other), a.registrar(), 200}, {"", a.registrar(), 422}, {fmt.Sprintf("?group=%d", group), a.kari(), 403}} {
		if r = a.get("/api/report-cards/print"+x.query, x.cookie); r.status != x.status {
			t.Errorf("print%s: %d, want %d", x.query, r.status, x.status)
		}
	}
}

func TestTranscriptCreditsAddUp(t *testing.T) {
	a := newApp(t, true)
	student := int64(a.publishedCard(a.admin())["studentId"].(float64))
	path := fmt.Sprintf("/api/students/%d/transcript", student)
	r := a.get(path, a.ingrid())
	if r.status != 200 {
		t.Fatalf("the homeroom teacher: %d %s", r.status, r.body)
	}
	terms := r.json()["terms"].([]any)
	if want := a.one(`SELECT count(*) FROM report_cards WHERE student_id=? AND status='published'`, student); int64(len(terms)) != want {
		t.Errorf("%d terms, want %d", len(terms), want)
	}
	total := 0.0
	for _, x := range terms {
		sum := 0.0
		for _, l := range x.(map[string]any)["lines"].([]any) {
			line := l.(map[string]any)
			sum += line["credits"].(float64)
			if m := line["mark"]; (m == "1" || m == "IV") && line["credits"].(float64) != 0 {
				t.Errorf("credits for mark %v", m)
			}
		}
		if sum != x.(map[string]any)["credits"].(float64) {
			t.Errorf("term credits %v, lines %v", x.(map[string]any)["credits"], sum)
		}
		total += sum
	}
	if total != r.json()["credits"].(float64) || total == 0 {
		t.Errorf("total %v, lines %v", r.json()["credits"], total)
	}
	stranger := a.one(`SELECT id FROM students WHERE group_id<>(SELECT group_id FROM students WHERE id=?) LIMIT 1`, student)
	for _, x := range []struct {
		id     int64
		cookie string
		status int
	}{{stranger, a.ingrid(), 403}, {stranger, a.registrar(), 200}, {student, a.kari(), 403}, {99999999, a.admin(), 404}} {
		if r = a.get(fmt.Sprintf("/api/students/%d/transcript", x.id), x.cookie); r.status != x.status {
			t.Errorf("transcript of %d: %d, want %d", x.id, r.status, x.status)
		}
	}
}

func TestExcuseBatchRevertRestoresCounters(t *testing.T) {
	a := newApp(t, true)
	c := a.registrar()
	shot := func(where string) string {
		return a.oneString(`SELECT group_concat(id||status||COALESCE(minutes_late,'')||note) FROM (SELECT * FROM attendance_marks WHERE ` + where + ` ORDER BY id)`)
	}
	before := shot("1")
	excuse := func() int64 {
		r := a.do("POST", "/api/attendance/log/excuse", map[string]any{"query": map[string]string{"from": "2026-12-01", "to": "2026-12-14"}, "reason": "Office decision"}, opts{cookie: c})
		if r.status != 200 {
			t.Fatalf("excuse: %d %s", r.status, r.body)
		}
		return int64(r.json()["batchId"].(float64))
	}
	batch := excuse()
	revert := func(id int64, cookie string) reply {
		return a.do("POST", fmt.Sprintf("/api/attendance/batches/%d/revert", id), nil, opts{cookie: cookie})
	}
	if r := revert(batch, a.ingrid()); r.status != 403 {
		t.Errorf("a teacher: %d", r.status)
	}
	if r := revert(batch, c); r.status != 200 || r.json()["changedSince"].(float64) != 0 {
		t.Fatalf("revert: %d %s", r.status, r.body)
	}
	if shot("1") != before {
		t.Error("the marks are not what they were")
	}
	a.checkCounters("after a revert")
	if r := revert(batch, c); r.status != 409 || r.json()["code"] != "batchReverted" {
		t.Errorf("a second revert: %d %s", r.status, r.body)
	}
	if r := revert(999, c); r.status != 404 {
		t.Errorf("an unknown batch: %d", r.status)
	}

	// a mark a person has changed since stays; after a day the batch is closed
	batch = excuse()
	mark := a.one(`SELECT id FROM attendance_marks WHERE batch_id=? LIMIT 1`, batch)
	a.store.db.Exec(`UPDATE attendance_marks SET status='present',batch_id=NULL WHERE id=?`, mark)
	a.srv.now = func() time.Time { return testNow.Add(25 * time.Hour) }
	if r := revert(batch, a.registrar()); r.status != 409 || r.json()["code"] != "batchTooOld" {
		t.Errorf("after 25 hours: %d %s", r.status, r.body)
	}
	a.srv.now = func() time.Time { return testNow.Add(23 * time.Hour) }
	if r := revert(batch, a.registrar()); r.status != 200 || r.json()["changedSince"].(float64) != 1 {
		t.Errorf("with a changed mark: %d %s", r.status, r.body)
	}
	if a.oneString(fmt.Sprintf(`SELECT status FROM attendance_marks WHERE id=%d`, mark)) != "present" {
		t.Error("the changed mark was overwritten")
	}
}

// A database that holds cards from before migration 15 keeps them and their lines.
func TestReissueMigrationKeepsCards(t *testing.T) {
	all := migrations
	defer func() { migrations = all }()
	migrations = all[:14]
	path := filepath.Join(t.TempDir(), "campus.sqlite")
	now := func() time.Time { return testNow }
	srv, err := newServer(path, now, false, "")
	if err != nil {
		t.Fatal(err)
	}
	// rows by hand: the seed writes the newest schema only
	if _, err = srv.store.db.Exec(`
		INSERT INTO users(email,name,role) VALUES('old@campus.test','Old User','registrar');
		INSERT INTO academic_years(id,name,starts_on,ends_on) VALUES(1,'2025/26','2025-08-18','2026-06-19');
		INSERT INTO terms(id,academic_year_id,name,starts_on,ends_on,status) VALUES(1,1,'Term 1','2025-08-18','2025-12-19','closed'),(2,1,'Term 2','2026-01-05','2026-06-19','closed');
		INSERT INTO students(id,number,first_name,last_name,sort_name,date_of_birth,year_level,status,enrolled_on) VALUES(1,'S-1','Ada','Lie','lie ada','2011-01-01',10,'active','2025-08-18');
		INSERT INTO report_cards(id,student_id,term_id,status,issued_on,signatory,absent_days) VALUES(5,1,1,'published','2025-12-19','Astrid Lund',3),(9,1,2,'draft','2026-06-19','Astrid Lund',0);
		INSERT INTO report_card_lines(report_card_id,course_code,course_title,mark) VALUES(5,'MAT10','Mathematics','4'),(5,'ENG10','English','5'),(9,'MAT10','Mathematics','4');`); err != nil {
		t.Fatal(err)
	}
	count := func(s *Server) (cards, lines int) {
		s.store.db.QueryRow(`SELECT count(*) FROM report_cards`).Scan(&cards)
		s.store.db.QueryRow(`SELECT count(*) FROM report_card_lines l JOIN report_cards r ON r.id=l.report_card_id`).Scan(&lines)
		return
	}
	cards, lines := count(srv)
	srv.app.Close()
	migrations = all
	if srv, err = newServer(path, now, false, ""); err != nil {
		t.Fatal(err)
	}
	defer srv.app.Close()
	if c, l := count(srv); c != cards || l != lines || cards == 0 || lines == 0 {
		t.Errorf("%d cards and %d lines, were %d and %d", c, l, cards, lines)
	}
	var days int
	srv.store.db.QueryRow(`SELECT absent_days FROM report_cards WHERE id=5 AND status='published' AND superseded_by IS NULL`).Scan(&days)
	if days != 3 {
		t.Errorf("card 5 has %d days absent, had 3", days)
	}
	// migration 16 lets the same users table hold a bursar, and still no other role
	if _, err = srv.store.db.Exec(`INSERT INTO users(email,name,role) VALUES('b@campus.test','B','bursar')`); err != nil {
		t.Error(err)
	}
	if _, err = srv.store.db.Exec(`INSERT INTO users(email,name,role) VALUES('x@campus.test','X','owner')`); err == nil {
		t.Error("an unknown role was accepted")
	}
	var bad int
	srv.store.db.QueryRow(`SELECT count(*) FROM pragma_foreign_key_check`).Scan(&bad)
	if bad != 0 {
		t.Errorf("%d broken references", bad)
	}
}
