package main

import (
	"fmt"
	"strings"
	"testing"
)

func (a *testApp) applicant(stage string, level, offset int) (id, version int64) {
	a.t.Helper()
	id = a.one(`SELECT id FROM applications WHERE stage=? AND year_level=? ORDER BY position LIMIT 1 OFFSET ?`, stage, level, offset)
	return id, a.one(`SELECT version FROM applications WHERE id=?`, id)
}

func (a *testApp) moveTo(cookie string, id int64, stage string, more map[string]any) reply {
	body := map[string]any{"version": a.one(`SELECT version FROM applications WHERE id=?`, id), "stage": stage, "position": 0}
	for k, v := range more {
		body[k] = v
	}
	return a.do("POST", fmt.Sprintf("/api/applications/%d/move", id), body, opts{cookie: cookie})
}

func newApplicant(a *testApp) map[string]any {
	return map[string]any{"intakeYearId": a.one(`SELECT max(academic_year_id) FROM intakes`), "yearLevel": 9, "firstName": "Tiril", "lastName": "Sunde", "source": "web"}
}

// TestStageTransitions walks one application from the first call to a student, with the fields each stage needs.
func TestStageTransitions(t *testing.T) {
	a := newApp(t, true)
	reg, admin := a.registrar(), a.admin()
	r := a.do("POST", "/api/applications", newApplicant(a), opts{cookie: reg})
	if r.status != 201 {
		t.Fatalf("create: %d %s", r.status, r.body)
	}
	app := r.json()["application"].(map[string]any)
	id := int64(app["id"].(float64))
	if app["stage"] != "inquiry" || !strings.HasPrefix(app["number"].(string), "A-2027-") {
		t.Fatalf("%v", app)
	}
	r = a.moveTo(reg, id, "applied", nil)
	if f, _ := r.json()["fields"].(map[string]any); r.status != 422 || f["dateOfBirth"] == nil || f["guardianName"] == nil || f["guardianEmail"] == nil {
		t.Fatalf("applied without its fields: %d %s", r.status, r.body)
	}
	if r = a.moveTo(reg, id, "applied", map[string]any{"dateOfBirth": "2013-04-02", "guardianName": "Unni Sunde", "guardianEmail": "unni.sunde@example.org"}); r.status != 200 {
		t.Fatalf("applied: %d %s", r.status, r.body)
	}
	docs := []map[string]any{}
	for _, k := range documentKinds {
		docs = append(docs, map[string]any{"kind": k, "receivedOn": "2026-12-10"})
	}
	if r = a.do("PUT", fmt.Sprintf("/api/applications/%d/documents", id), map[string]any{"version": 2, "documents": docs}, opts{cookie: reg}); r.status != 200 {
		t.Fatalf("documents: %d %s", r.status, r.body)
	}
	if r = a.moveTo(reg, id, "reviewing", nil); r.status != 200 {
		t.Fatalf("reviewing: %d %s", r.status, r.body)
	}
	if r = a.moveTo(reg, id, "interview", nil); r.status != 422 || r.json()["fields"].(map[string]any)["interviewAt"] == nil {
		t.Fatalf("interview without a time: %d %s", r.status, r.body)
	}
	if r = a.moveTo(reg, id, "interview", map[string]any{"interviewAt": "2026-12-01T10:00"}); r.status != 422 {
		t.Fatalf("an interview in the past: %d", r.status)
	}
	if r = a.moveTo(reg, id, "interview", map[string]any{"interviewAt": "2026-12-16T10:00"}); r.status != 200 {
		t.Fatalf("interview: %d %s", r.status, r.body)
	}
	offer := map[string]any{"score": 81, "decisionNote": "Strong interview."}
	if r = a.moveTo(reg, id, "offered", offer); r.status != 403 {
		t.Fatalf("the registrar does not decide: %d", r.status)
	}
	if r = a.moveTo(admin, id, "offered", nil); r.status != 422 || r.json()["fields"].(map[string]any)["score"] == nil || r.json()["fields"].(map[string]any)["decisionNote"] == nil {
		t.Fatalf("offer without score and note: %d %s", r.status, r.body)
	}
	if r = a.moveTo(admin, id, "offered", offer); r.status != 200 || r.json()["application"].(map[string]any)["offerExpiresOn"] != "2026-12-28" {
		t.Fatalf("offer: %d %s", r.status, r.body)
	}
	for _, stage := range []string{"accepted", "enrolled"} {
		if r = a.moveTo(reg, id, stage, nil); r.status != 200 {
			t.Fatalf("%s: %d %s", stage, r.status, r.body)
		}
	}
	if n := len(r.json()["events"].([]any)); n != 7 {
		t.Errorf("%d events, want 7", n)
	}
	// declined goes back to reviewing only for who decides
	declined, _ := a.applicant("declined", 8, 0)
	if r = a.moveTo(reg, declined, "reviewing", nil); r.status != 403 {
		t.Errorf("registrar reopens a declined application: %d", r.status)
	}
	if r = a.moveTo(admin, declined, "reviewing", nil); r.status != 422 {
		t.Errorf("a declined application without its documents: %d", r.status)
	}
}

func TestInvalidTransition(t *testing.T) {
	a := newApp(t, true)
	id, version := a.applicant("applied", 8, 0)
	r := a.moveTo(a.admin(), id, "offered", map[string]any{"score": 90, "decisionNote": "x"})
	if r.status != 409 || r.json()["code"] != "invalidTransition" || !strings.Contains(r.json()["message"].(string), "Applied to Offered") {
		t.Fatalf("%d %s", r.status, r.body)
	}
	if a.one(`SELECT count(*) FROM applications WHERE id=? AND stage='applied' AND version=?`, id, version) != 1 {
		t.Error("a refused move changed the application")
	}
	if r = a.do("POST", fmt.Sprintf("/api/applications/%d/move", id), map[string]any{"version": version + 3, "stage": "withdrawn"}, opts{cookie: a.admin()}); r.status != 409 || r.json()["code"] != "conflict" {
		t.Errorf("an old version: %d %s", r.status, r.body)
	}
	// the order within a stage is a move too
	last, _ := a.applicant("applied", 8, 2)
	if r = a.moveTo(a.registrar(), last, "applied", nil); r.status != 200 || a.one(`SELECT position FROM applications WHERE id=?`, last) != 0 || a.one(`SELECT position FROM applications WHERE id=?`, id) != 1 {
		t.Errorf("reorder: %d %s", r.status, r.body)
	}
}

func TestInterviewLimit(t *testing.T) {
	a := newApp(t, true)
	if n := a.one(`SELECT count(*) FROM applications WHERE stage='interview' AND year_level=8`); n != 12 {
		t.Fatalf("F11: %d interviews in Year 8, want 12", n)
	}
	id, _ := a.applicant("reviewing", 8, 0)
	r := a.moveTo(a.registrar(), id, "interview", map[string]any{"interviewAt": "2026-12-16T10:00"})
	if r.status != 409 || r.json()["code"] != "columnFull" {
		t.Fatalf("%d %s", r.status, r.body)
	}
}

func TestOfferNeedsPlace(t *testing.T) {
	a := newApp(t, true)
	admin := a.admin()
	board := a.get("/api/applications?yearLevel=8", admin).json()
	taken := int(board["taken"].(float64))
	put := map[string]any{"version": board["intakeVersion"], "yearId": board["intakeYearId"], "yearLevel": 8, "places": taken - 1}
	if r := a.do("PUT", "/api/intakes", put, opts{cookie: admin}); r.status != 422 {
		t.Fatalf("fewer places than promised: %d", r.status)
	}
	put["places"] = taken
	if r := a.do("PUT", "/api/intakes", put, opts{cookie: a.registrar()}); r.status != 403 {
		t.Fatalf("registrar sets places: %d", r.status)
	}
	if r := a.do("PUT", "/api/intakes", put, opts{cookie: admin}); r.status != 200 {
		t.Fatalf("places: %d %s", r.status, r.body)
	}
	id, _ := a.applicant("interview", 8, 0)
	r := a.moveTo(admin, id, "offered", map[string]any{"score": 90, "decisionNote": "x"})
	if r.status != 409 || r.json()["code"] != "noPlaces" {
		t.Fatalf("%d %s", r.status, r.body)
	}
}

func TestEnrolCreatesAdmittedStudent(t *testing.T) {
	a := newApp(t, true)
	reg := a.registrar()
	aksel := a.one(`SELECT id FROM applications WHERE first_name='Aksel' AND last_name='Brenna' AND stage='accepted' AND year_level=8`)
	// the guardian is matched on the email address, in any case
	a.store.db.Exec(`UPDATE applications SET guardian_email=(SELECT upper(email) FROM guardians WHERE last_name='Haugen' AND first_name='Kari') WHERE id=?`, aksel)
	guardians, active := a.count("guardians"), a.get("/api/dashboard/students", reg).json()["value"]
	if r := a.moveTo(reg, aksel, "enrolled", nil); r.status != 200 {
		t.Fatalf("%d %s", r.status, r.body)
	}
	st := a.one(`SELECT student_id FROM applications WHERE id=?`, aksel)
	if a.one(`SELECT count(*) FROM students WHERE id=? AND status='admitted' AND group_id IS NULL AND enrolled_on='2027-08-09' AND year_level=8`, st) != 1 {
		t.Error("the student is admitted from the first day of the intake year, without a group")
	}
	if a.count("guardians") != guardians || a.one(`SELECT count(*) FROM student_guardians sg JOIN guardians g ON g.id=sg.guardian_id WHERE sg.student_id=? AND g.first_name='Kari' AND sg.is_primary=1`, st) != 1 {
		t.Error("the guardian with that email address is used again")
	}
	if got := a.get("/api/dashboard/students", reg).json()["value"]; got != active {
		t.Errorf("active students %v, was %v", got, active)
	}
	list := a.get("/api/students?status=admitted", reg)
	if list.status != 200 || len(list.items()) != 1 {
		t.Errorf("the list of admitted students: %d %s", list.status, list.body)
	}
	if r := a.moveTo(reg, aksel, "withdrawn", nil); r.status != 409 {
		t.Errorf("an enrolled application is closed: %d", r.status)
	}
	// an unknown guardian is added
	other, _ := a.applicant("accepted", 8, 0)
	if r := a.moveTo(reg, other, "enrolled", nil); r.status != 200 || a.count("guardians") != guardians+1 {
		t.Errorf("a new guardian: %d %s", r.status, r.body)
	}
}

func TestAdmittedStudentNotInRegisters(t *testing.T) {
	a := newApp(t, true)
	reg := a.registrar()
	id, _ := a.applicant("accepted", 9, 0)
	if r := a.moveTo(reg, id, "enrolled", nil); r.status != 200 {
		t.Fatalf("%d %s", r.status, r.body)
	}
	st := a.one(`SELECT student_id FROM applications WHERE id=?`, id)
	section := a.one(`SELECT s.id FROM sections s JOIN courses c ON c.id=s.course_id JOIN terms t ON t.id=s.term_id WHERE c.year_level=9 AND t.status='open' ORDER BY s.id LIMIT 1`)
	r := a.do("PUT", fmt.Sprintf("/api/sections/%d/roster", section), map[string]any{"version": a.one(`SELECT version FROM sections WHERE id=?`, section), "add": []int64{st}, "remove": []int64{}}, opts{cookie: reg})
	if a.one(`SELECT count(*) FROM enrollments WHERE student_id=?`, st) != 0 {
		t.Errorf("an admitted student got into a section: %d %s", r.status, r.body)
	}
	for _, x := range a.get(fmt.Sprintf("/api/sections/%d/eligible", section), reg).items() {
		if m := x.(map[string]any); int64(m["studentId"].(float64)) == st {
			t.Error("an admitted student is offered in the roster editor")
		}
	}
	// the student form does not make anyone admitted: that is what an accepted application does
	body := newStudentBody(a)
	body["status"] = "admitted"
	if r = a.do("POST", "/api/students", body, opts{cookie: reg}); r.status != 422 {
		t.Errorf("the student form made an admitted student: %d %s", r.status, r.body)
	}
	n := a.do("POST", "/api/messages/audience-count", map[string]any{"audience": []map[string]any{{"kind": "year", "id": 9}}}, opts{cookie: reg}).json()
	want := a.one(`SELECT count(DISTINCT sg.guardian_id) FROM student_guardians sg JOIN students s ON s.id=sg.student_id WHERE sg.receives_messages=1 AND s.status='active' AND s.year_level=9`)
	if n["guardians"] != float64(want) {
		t.Errorf("messages count %v, want %d", n["guardians"], want)
	}
}

func TestReviewingNeedsDocuments(t *testing.T) {
	a := newApp(t, true)
	reg := a.registrar()
	id, version := a.applicant("applied", 8, 0)
	r := a.moveTo(reg, id, "reviewing", nil)
	if f, _ := r.json()["fields"].(map[string]any); r.status != 422 || !strings.Contains(fmt.Sprint(f["documents"]), "photo") || strings.Contains(fmt.Sprint(f["documents"]), "application form") {
		t.Fatalf("the missing documents are named: %d %s", r.status, r.body)
	}
	docs := []map[string]any{}
	for _, k := range documentKinds {
		docs = append(docs, map[string]any{"kind": k, "receivedOn": "2026-12-14"})
	}
	path := fmt.Sprintf("/api/applications/%d/documents", id)
	future := []map[string]any{{"kind": "photo", "receivedOn": "2026-12-15"}}
	if r = a.do("PUT", path, map[string]any{"version": version, "documents": future}, opts{cookie: reg}); r.status != 422 {
		t.Errorf("a day to come: %d", r.status)
	}
	if r = a.do("PUT", path, map[string]any{"version": version, "documents": docs}, opts{cookie: reg}); r.status != 200 {
		t.Fatalf("documents: %d %s", r.status, r.body)
	}
	if r = a.moveTo(reg, id, "reviewing", nil); r.status != 200 {
		t.Fatalf("reviewing: %d %s", r.status, r.body)
	}
	back := []map[string]any{{"kind": "photo", "receivedOn": nil}}
	if r = a.do("PUT", path, map[string]any{"version": version + 2, "documents": back}, opts{cookie: reg}); r.status != 422 {
		t.Errorf("a document taken back in review: %d %s", r.status, r.body)
	}
}

func TestBulkOfferAllOrNothing(t *testing.T) {
	a := newApp(t, true)
	admin := a.admin()
	board := a.get("/api/applications?yearLevel=8", admin).json()
	left := int64(board["places"].(float64) - board["taken"].(float64))
	ids := []int64{}
	rows, _ := a.store.db.Query(`SELECT id FROM applications WHERE year_level=8 AND stage IN ('interview','waitlisted') AND score IS NOT NULL ORDER BY score DESC,id`)
	for rows.Next() {
		var id int64
		rows.Scan(&id)
		ids = append(ids, id)
	}
	rows.Close()
	if int64(len(ids)) <= left || left < 1 {
		t.Fatalf("the seed needs more scored applicants (%d) than places left (%d)", len(ids), left)
	}
	r := a.do("POST", "/api/applications/offer", map[string]any{"ids": ids[:left+1], "decisionNote": "Best scores"}, opts{cookie: admin})
	if r.status != 409 || r.json()["code"] != "noPlaces" || !strings.Contains(r.json()["message"].(string), fmt.Sprint(left)) {
		t.Fatalf("%d %s", r.status, r.body)
	}
	if n := a.one(`SELECT count(*) FROM applications WHERE year_level=8 AND stage='offered'`); n != 3 {
		t.Errorf("a refused bulk offer left %d offers, want 3", n)
	}
	if r = a.do("POST", "/api/applications/offer", map[string]any{"ids": ids[:left], "decisionNote": "Best scores"}, opts{cookie: a.registrar()}); r.status != 403 {
		t.Errorf("the registrar offers: %d", r.status)
	}
	if r = a.do("POST", "/api/applications/offer", map[string]any{"ids": ids[:left], "decisionNote": "Best scores"}, opts{cookie: admin}); r.status != 200 || r.json()["offered"] != float64(left) {
		t.Errorf("%d %s", r.status, r.body)
	}
	noScore := a.one(`SELECT id FROM applications WHERE year_level=8 AND stage='interview' AND score IS NULL LIMIT 1`)
	if r = a.do("POST", "/api/applications/offer", map[string]any{"ids": []int64{noScore}, "decisionNote": "x"}, opts{cookie: admin}); r.status != 422 {
		t.Errorf("an applicant without a score: %d", r.status)
	}
}

func TestLapsedOfferFreesPlace(t *testing.T) {
	a := newApp(t, true)
	admin := a.admin()
	if v := a.get("/api/dashboard/offersLapsed", a.registrar()).json()["value"]; v != float64(1) {
		t.Errorf("tile offersLapsed %v, want 1", v)
	}
	lapsed := a.one(`SELECT id FROM applications WHERE stage='offered' AND offer_expires_on<'2026-12-14'`)
	open := a.one(`SELECT id FROM applications WHERE stage='offered' AND offer_expires_on>='2026-12-14' AND year_level=8 LIMIT 1`)
	taken := a.get("/api/applications?yearLevel=8", admin).json()["taken"].(float64)
	if r := a.do("POST", fmt.Sprintf("/api/applications/%d/lapse", open), map[string]any{"version": 1}, opts{cookie: admin}); r.status != 409 {
		t.Errorf("an offer that still stands: %d", r.status)
	}
	if r := a.do("POST", fmt.Sprintf("/api/applications/%d/lapse", lapsed), map[string]any{"version": 1}, opts{cookie: admin}); r.status != 200 {
		t.Fatalf("%d %s", r.status, r.body)
	}
	if got := a.get("/api/applications?yearLevel=8", admin).json()["taken"].(float64); got != taken-1 {
		t.Errorf("places taken %v, was %v", got, taken)
	}
	if v := a.get("/api/dashboard/offersLapsed", admin).json()["value"]; v != float64(0) {
		t.Errorf("tile after: %v", v)
	}
	if r := a.get("/api/dashboard/offersLapsed", a.ingrid()); r.status != 403 {
		t.Errorf("a teacher on the tile: %d", r.status)
	}
}

func TestBoardHasAtMost200Cards(t *testing.T) {
	a := newApp(t, true)
	year := a.one(`SELECT max(academic_year_id) FROM intakes`)
	for i := 0; i < 220; i++ {
		if _, err := a.store.db.Exec(`INSERT INTO applications(number,intake_year_id,year_level,first_name,last_name,stage,position,stage_since,source) VALUES(?,?,8,'Q','R','inquiry',?,'2026-12-01','web')`, fmt.Sprintf("X-%d", i), year, 10+i); err != nil {
			t.Fatal(err)
		}
	}
	cards, total := 0, 0
	for _, st := range a.get("/api/applications?yearLevel=8", a.registrar()).json()["stages"].([]any) {
		m := st.(map[string]any)
		cards += len(m["cards"].([]any))
		total += int(m["total"].(float64))
	}
	if cards != 200 || total != 220+32 {
		t.Errorf("%d cards of %d", cards, total)
	}
}
