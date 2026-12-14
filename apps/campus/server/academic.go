package main

import (
	"database/sql"
	"errors"
	"fmt"
	"net/http"
	"strings"
)

// ---- gradebook ----

type Assessment struct {
	ID      int64  `json:"id"`
	Course  int64  `json:"course"`
	Title   string `json:"title"`
	Kind    string `json:"kind"`
	Weight  int    `json:"weight"`
	Max     int    `json:"maxScore"`
	HeldOn  string `json:"heldOn"`
	Graded  int    `json:"graded"`
	Average any    `json:"average"`
}

type GradeCell struct {
	Assessment int64    `json:"assessment"`
	Score      *float64 `json:"score"`
	Note       string   `json:"note"`
}

type GradeRow struct {
	Student int64       `json:"student"`
	Name    string      `json:"name"`
	Number  string      `json:"number"`
	Cells   []GradeCell `json:"cells"`
	Percent *float64    `json:"percent"`
}

// canGrade lets admins and the course's own teacher change grades.
func (c *Ctx) canGrade(course int64) error {
	if c.actor.Role == roleAdmin {
		return nil
	}
	var teacher int64
	err := c.db.QueryRow(`SELECT teacher FROM courses WHERE id=?`, course).Scan(&teacher)
	if errors.Is(err, sql.ErrNoRows) {
		return errNotFound
	}
	if err != nil {
		return err
	}
	if teacher != c.actor.ID {
		return fail(403, "forbidden", "Only the teacher of this course or an admin may change its grades.")
	}
	return nil
}

func (s *Server) gradebook(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	var code string
	if err = c.db.QueryRow(`SELECT code FROM courses WHERE id=?`, id).Scan(&code); errors.Is(err, sql.ErrNoRows) {
		return nil, errNotFound
	} else if err != nil {
		return nil, err
	}
	assessments := []Assessment{}
	rows, err := c.db.Query(`SELECT a.id,a.course,a.title,a.kind,a.weight,a.max_score,a.held_on,(SELECT count(score) FROM grades g WHERE g.assessment=a.id),(SELECT round(avg(score*100.0/a.max_score),1) FROM grades g WHERE g.assessment=a.id AND score IS NOT NULL) FROM assessments a WHERE a.course=? ORDER BY a.held_on,a.id`, id)
	if err != nil {
		return nil, err
	}
	index := map[int64]int{}
	for rows.Next() {
		var a Assessment
		if err = rows.Scan(&a.ID, &a.Course, &a.Title, &a.Kind, &a.Weight, &a.Max, &a.HeldOn, &a.Graded, &a.Average); err != nil {
			rows.Close()
			return nil, err
		}
		index[a.ID] = len(assessments)
		assessments = append(assessments, a)
	}
	rows.Close()
	w := &where{parts: []string{"e.course=?", "e.status='enrolled'"}, args: []any{id}}
	w.search(c.q("q"), "s.name", "s.number")
	srows, err := c.db.Query(`SELECT s.id,s.name,s.number FROM enrolments e JOIN students s ON s.id=e.student`+w.sql()+` ORDER BY s.name,s.id`, w.args...)
	if err != nil {
		return nil, err
	}
	var table []GradeRow
	pos := map[int64]int{}
	for srows.Next() {
		var r GradeRow
		if err = srows.Scan(&r.Student, &r.Name, &r.Number); err != nil {
			srows.Close()
			return nil, err
		}
		r.Cells = make([]GradeCell, len(assessments))
		for i, a := range assessments {
			r.Cells[i].Assessment = a.ID
		}
		pos[r.Student] = len(table)
		table = append(table, r)
	}
	srows.Close()
	grows, err := c.db.Query(`SELECT g.assessment,g.student,g.score,g.note FROM grades g JOIN assessments a ON a.id=g.assessment WHERE a.course=?`, id)
	if err != nil {
		return nil, err
	}
	defer grows.Close()
	sum := map[int64]float64{}
	weights := map[int64]float64{}
	for grows.Next() {
		var aid, sid int64
		var score sql.NullFloat64
		var note string
		if err = grows.Scan(&aid, &sid, &score, &note); err != nil {
			return nil, err
		}
		p, ok := pos[sid]
		if !ok {
			continue
		}
		cell := &table[p].Cells[index[aid]]
		cell.Note = note
		if score.Valid {
			v := score.Float64
			cell.Score = &v
			a := assessments[index[aid]]
			sum[sid] += v / float64(a.Max) * 100 * float64(a.Weight)
			weights[sid] += float64(a.Weight)
		}
	}
	for i := range table {
		if wt := weights[table[i].Student]; wt > 0 {
			v := float64(int(sum[table[i].Student]/wt*10+0.5)) / 10
			table[i].Percent = &v
		}
	}
	if table == nil {
		table = []GradeRow{}
	}
	return map[string]any{"course": id, "code": code, "assessments": assessments, "rows": table}, grows.Err()
}

func (s *Server) createAssessment(c *Ctx) (int, any, error) {
	var in struct {
		Course int64  `json:"course"`
		Title  string `json:"title"`
		Kind   string `json:"kind"`
		Weight int    `json:"weight"`
		Max    int    `json:"maxScore"`
		HeldOn string `json:"heldOn"`
	}
	if err := c.decode(&in); err != nil {
		return 0, nil, err
	}
	if err := c.canGrade(in.Course); err != nil {
		return 0, nil, err
	}
	f := map[string]string{}
	in.Title = strings.TrimSpace(in.Title)
	required(f, "title", in.Title, "Enter a title.")
	switch in.Kind {
	case "test", "homework", "project", "exam":
	default:
		f["kind"] = "Must be one of: test, homework, project, exam."
	}
	if in.Weight < 1 || in.Weight > 10 {
		f["weight"] = "Weight must be between 1 and 10."
	}
	if in.Max < 1 || in.Max > 1000 {
		f["maxScore"] = "Maximum score must be between 1 and 1000."
	}
	if _, ok := parseDate(in.HeldOn); !ok {
		f["heldOn"] = "Enter a date as YYYY-MM-DD."
	}
	if len(f) > 0 {
		return 0, nil, invalid(f)
	}
	res, err := c.db.Exec(`INSERT INTO assessments(course,title,kind,weight,max_score,held_on) VALUES(?,?,?,?,?,?)`, in.Course, in.Title, in.Kind, in.Weight, in.Max, in.HeldOn)
	if err != nil {
		return 0, nil, err
	}
	id, _ := res.LastInsertId()
	if _, err = c.db.Exec(`INSERT INTO grades(assessment,student,score,graded_by,updated_at) SELECT ?,student,NULL,?,? FROM enrolments WHERE course=? AND status='enrolled'`, id, c.actor.ID, now(), in.Course); err != nil {
		return 0, nil, err
	}
	c.note("create", "assessment", id, "Added assessment "+in.Title)
	return 201, Assessment{ID: id, Course: in.Course, Title: in.Title, Kind: in.Kind, Weight: in.Weight, Max: in.Max, HeldOn: in.HeldOn}, nil
}

func (s *Server) putGrade(c *Ctx) (int, any, error) {
	var in struct {
		Assessment int64    `json:"assessment"`
		Student    int64    `json:"student"`
		Score      *float64 `json:"score"`
		Note       string   `json:"note"`
	}
	if err := c.decode(&in); err != nil {
		return 0, nil, err
	}
	var course int64
	var max int
	if err := c.db.QueryRow(`SELECT course,max_score FROM assessments WHERE id=?`, in.Assessment).Scan(&course, &max); errors.Is(err, sql.ErrNoRows) {
		return 0, nil, fieldError("assessment", "Choose an assessment.")
	} else if err != nil {
		return 0, nil, err
	}
	if err := c.canGrade(course); err != nil {
		return 0, nil, err
	}
	if in.Score != nil && (*in.Score < 0 || *in.Score > float64(max)) {
		return 0, nil, fieldError("score", fmt.Sprintf("The score must be between 0 and %d.", max))
	}
	var n int
	if err := c.db.QueryRow(`SELECT count(*) FROM enrolments WHERE course=? AND student=? AND status='enrolled'`, course, in.Student).Scan(&n); err != nil {
		return 0, nil, err
	}
	if n == 0 {
		return 0, nil, fieldError("student", "The student is not enrolled in this course.")
	}
	if _, err := c.db.Exec(`INSERT INTO grades(assessment,student,score,note,graded_by,updated_at) VALUES(?,?,?,?,?,?) ON CONFLICT(assessment,student) DO UPDATE SET score=excluded.score,note=excluded.note,graded_by=excluded.graded_by,updated_at=excluded.updated_at`, in.Assessment, in.Student, in.Score, in.Note, c.actor.ID, now()); err != nil {
		return 0, nil, err
	}
	c.note("grade", "assessment", in.Assessment, fmt.Sprintf("Graded student %d", in.Student))
	return 200, GradeCell{Assessment: in.Assessment, Score: in.Score, Note: in.Note}, nil
}

// listGrades is the flat, paged grade list (10 000+ rows) for DataGrid.
func (s *Server) listGrades(c *Ctx) (any, error) {
	w := &where{}
	c.wards(w, "g.student")
	for _, f := range [][2]string{{"course", "a.course"}, {"student", "g.student"}, {"assessment", "g.assessment"}} {
		if err := c.intFilter(w, f[0], f[1]); err != nil {
			return nil, err
		}
	}
	if c.q("graded") == "true" {
		w.add("g.score IS NOT NULL")
	} else if c.q("graded") == "false" {
		w.add("g.score IS NULL")
	}
	w.search(c.q("q"), "s.name", "a.title", "co.code")
	return c.paged(`g.id,g.assessment,a.title,co.id,co.code,s.id,s.name,g.score,a.max_score,a.held_on`,
		`grades g JOIN assessments a ON a.id=g.assessment JOIN courses co ON co.id=a.course JOIN students s ON s.id=g.student`, w,
		map[string]string{"student": "s.name", "course": "co.code", "assessment": "a.title", "score": "g.score", "heldOn": "a.held_on"}, "a.held_on DESC, g.id", func(r *sql.Rows) (any, error) {
			var id, aid, cid, sid int64
			var title, code, sname, held string
			var score sql.NullFloat64
			var max int
			if err := r.Scan(&id, &aid, &title, &cid, &code, &sid, &sname, &score, &max, &held); err != nil {
				return nil, err
			}
			var sc any
			if score.Valid {
				sc = score.Float64
			}
			return map[string]any{"id": id, "assessment": aid, "assessmentTitle": title, "course": cid, "courseCode": code, "student": sid, "studentName": sname, "score": sc, "maxScore": max, "heldOn": held}, nil
		})
}

// ---- attendance ----

func (s *Server) listAttendance(c *Ctx) (any, error) {
	w := &where{}
	c.wards(w, "a.student")
	for _, f := range [][2]string{{"student", "a.student"}, {"class", "s.class"}} {
		if err := c.intFilter(w, f[0], f[1]); err != nil {
			return nil, err
		}
	}
	for _, p := range [][2]string{{"day", "a.day = ?"}, {"from", "a.day >= ?"}, {"to", "a.day <= ?"}} {
		if v := c.q(p[0]); v != "" {
			if _, ok := parseDate(v); !ok {
				return nil, fieldError(p[0], "Enter a date as YYYY-MM-DD.")
			}
			w.add(p[1], v)
		}
	}
	w.in("a.status", c.csv("status"))
	w.search(c.q("q"), "s.name", "s.number")
	return c.paged(`a.id,a.student,s.name,cl.name,a.day,a.status,a.note`, `attendance a JOIN students s ON s.id=a.student JOIN classes cl ON cl.id=s.class`, w,
		map[string]string{"student": "s.name", "class": "cl.name", "day": "a.day", "status": "a.status"}, "a.day DESC, s.name, a.id", func(r *sql.Rows) (any, error) {
			var id, sid int64
			var name, class, d, status, note string
			err := r.Scan(&id, &sid, &name, &class, &d, &status, &note)
			return map[string]any{"id": id, "student": sid, "studentName": name, "className": class, "day": d, "status": status, "note": note}, err
		})
}

// attendanceSummary counts statuses for one class on one day (the register screen's header).
func (s *Server) attendanceSummary(c *Ctx) (any, error) {
	w := &where{}
	c.wards(w, "a.student")
	if err := c.intFilter(w, "class", "s.class"); err != nil {
		return nil, err
	}
	if v := c.q("day"); v != "" {
		if _, ok := parseDate(v); !ok {
			return nil, fieldError("day", "Enter a date as YYYY-MM-DD.")
		}
		w.add("a.day = ?", v)
	}
	rows, err := c.db.Query(`SELECT a.status,count(*) FROM attendance a JOIN students s ON s.id=a.student`+w.sql()+` GROUP BY a.status`, w.args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := map[string]int{"present": 0, "absent": 0, "late": 0, "excused": 0}
	for rows.Next() {
		var st string
		var n int
		if err = rows.Scan(&st, &n); err != nil {
			return nil, err
		}
		out[st] = n
	}
	return out, rows.Err()
}

type attendanceEntry struct {
	Student int64  `json:"student"`
	Status  string `json:"status"`
	Note    string `json:"note"`
}

// markAttendance saves a whole register for one day; it fails as a unit and lists bad rows.
func (s *Server) markAttendance(c *Ctx) (int, any, error) {
	var in struct {
		Day     string            `json:"day"`
		Entries []attendanceEntry `json:"entries"`
	}
	if err := c.decode(&in); err != nil {
		return 0, nil, err
	}
	if t, ok := parseDate(in.Day); !ok || t.Weekday() == 0 || t.Weekday() == 6 {
		return 0, nil, fieldError("day", "Enter a school day (Monday to Friday) as YYYY-MM-DD.")
	}
	if len(in.Entries) == 0 || len(in.Entries) > 200 {
		return 0, nil, fieldError("entries", "Send between 1 and 200 entries.")
	}
	var bad []BulkFailure
	for _, e := range in.Entries {
		switch e.Status {
		case "present", "absent", "late", "excused":
		default:
			bad = append(bad, BulkFailure{ID: e.Student, Fields: map[string]string{"status": "Must be one of: present, absent, late, excused."}})
			continue
		}
		var n int
		if err := c.db.QueryRow(`SELECT count(*) FROM students WHERE id=?`, e.Student).Scan(&n); err != nil {
			return 0, nil, err
		}
		if n == 0 {
			bad = append(bad, BulkFailure{ID: e.Student, Fields: map[string]string{"student": "No such student."}})
		}
	}
	if len(bad) > 0 {
		return 0, nil, &Problem{Status: 422, Code: "validation", Message: "Some rows need attention.", Fields: map[string]string{}, Failures: bad}
	}
	for _, e := range in.Entries {
		if _, err := c.db.Exec(`INSERT INTO attendance(student,day,status,note,marked_by) VALUES(?,?,?,?,?) ON CONFLICT(student,day) DO UPDATE SET status=excluded.status,note=excluded.note,marked_by=excluded.marked_by`, e.Student, in.Day, e.Status, e.Note, c.actor.ID); err != nil {
			return 0, nil, err
		}
	}
	c.note("mark", "attendance", 0, fmt.Sprintf("Marked %d students for %s", len(in.Entries), in.Day))
	return 200, map[string]any{"day": in.Day, "saved": len(in.Entries)}, nil
}

// ---- report cards ----

type ReportCard struct {
	ID        int64  `json:"id"`
	Student   int64  `json:"student"`
	Name      string `json:"studentName"`
	ClassName string `json:"className"`
	Term      int64  `json:"term"`
	TermName  string `json:"termName"`
	Status    string `json:"status"`
	Comment   string `json:"comment"`
	Conduct   string `json:"conduct"`
	Version   int    `json:"version"`
	UpdatedAt string `json:"updatedAt"`
}

const cardCols = `rc.id,rc.student,s.name,cl.name,rc.term,t.name,rc.status,rc.comment,rc.conduct,rc.version,rc.updated_at`
const cardFrom = `report_cards rc JOIN students s ON s.id=rc.student JOIN classes cl ON cl.id=s.class JOIN terms t ON t.id=rc.term`

func scanCard(r interface{ Scan(...any) error }) (ReportCard, error) {
	var x ReportCard
	err := r.Scan(&x.ID, &x.Student, &x.Name, &x.ClassName, &x.Term, &x.TermName, &x.Status, &x.Comment, &x.Conduct, &x.Version, &x.UpdatedAt)
	return x, err
}

func (s *Server) listReportCards(c *Ctx) (any, error) {
	w := &where{}
	c.wards(w, "rc.student")
	if c.actor.Role == roleGuardian {
		w.add("rc.status='published'")
	}
	for _, f := range [][2]string{{"term", "rc.term"}, {"class", "s.class"}, {"student", "rc.student"}} {
		if err := c.intFilter(w, f[0], f[1]); err != nil {
			return nil, err
		}
	}
	w.in("rc.status", c.csv("status"))
	w.search(c.q("q"), "s.name", "s.number")
	return c.paged(cardCols, cardFrom, w, map[string]string{"student": "s.name", "class": "cl.name", "status": "rc.status", "conduct": "rc.conduct", "updatedAt": "rc.updated_at"}, "s.name, rc.id", func(r *sql.Rows) (any, error) { return scanCard(r) })
}

func (s *Server) getReportCard(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	card, err := scanCard(c.db.QueryRow(`SELECT `+cardCols+` FROM `+cardFrom+` WHERE rc.id=?`, id))
	if errors.Is(err, sql.ErrNoRows) || (err == nil && (!c.isWard(card.Student) || (c.actor.Role == roleGuardian && card.Status != "published"))) {
		return nil, errNotFound
	}
	if err != nil {
		return nil, err
	}
	rows, err := c.db.Query(`SELECT co.id,co.code,co.name,u.name,count(g.score),COALESCE(round(sum(g.score*100.0/a.max_score*a.weight)/sum(CASE WHEN g.score IS NULL THEN 0 ELSE a.weight END),1),-1)
FROM enrolments e JOIN courses co ON co.id=e.course JOIN users u ON u.id=co.teacher
LEFT JOIN assessments a ON a.course=co.id LEFT JOIN grades g ON g.assessment=a.id AND g.student=e.student
WHERE e.student=? AND e.status='enrolled' AND co.term=? GROUP BY co.id ORDER BY co.name`, card.Student, card.Term)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	lines := []any{}
	for rows.Next() {
		var cid int64
		var code, name, teacher string
		var graded int
		var pct float64
		if err = rows.Scan(&cid, &code, &name, &teacher, &graded, &pct); err != nil {
			return nil, err
		}
		var p any
		mark := 0
		if pct >= 0 {
			p = pct
			mark = markFor(pct)
		}
		lines = append(lines, map[string]any{"course": cid, "code": code, "name": name, "teacher": teacher, "graded": graded, "percent": p, "mark": mark})
	}
	if err = rows.Err(); err != nil {
		return nil, err
	}
	var present, total int
	_ = c.db.QueryRow(`SELECT COALESCE(sum(status IN('present','late')),0),count(*) FROM attendance a JOIN terms t ON t.id=? WHERE a.student=? AND a.day BETWEEN t.starts_on AND t.ends_on`, card.Term, card.Student).Scan(&present, &total)
	return map[string]any{"card": card, "lines": lines, "attendance": map[string]int{"present": present, "total": total}}, nil
}

// markFor maps a percentage to the 1 to 6 Norwegian mark.
func markFor(p float64) int {
	switch {
	case p >= 90:
		return 6
	case p >= 80:
		return 5
	case p >= 60:
		return 4
	case p >= 40:
		return 3
	case p >= 20:
		return 2
	}
	return 1
}

func (s *Server) updateReportCard(c *Ctx) (int, any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return 0, nil, err
	}
	var in struct {
		Comment string `json:"comment"`
		Conduct string `json:"conduct"`
		Status  string `json:"status"`
		Version int    `json:"version"`
	}
	if err = c.decode(&in); err != nil {
		return 0, nil, err
	}
	f := map[string]string{}
	if len(in.Comment) > 2000 {
		f["comment"] = "Keep the comment under 2000 characters."
	}
	switch in.Conduct {
	case "very good", "good", "satisfactory", "unsatisfactory":
	default:
		f["conduct"] = "Must be one of: very good, good, satisfactory, unsatisfactory."
	}
	switch in.Status {
	case "draft", "published":
	default:
		f["status"] = "Must be draft or published."
	}
	if in.Status == "published" && c.actor.Role != roleAdmin {
		return 0, nil, fail(403, "forbidden", "Only an admin may publish a report card.")
	}
	if in.Status == "published" && strings.TrimSpace(in.Comment) == "" {
		f["comment"] = "Write a comment before publishing."
	}
	if len(f) > 0 {
		return 0, nil, invalid(f)
	}
	res, err := c.db.Exec(`UPDATE report_cards SET comment=?,conduct=?,status=?,version=version+1,updated_at=? WHERE id=? AND version=?`, in.Comment, in.Conduct, in.Status, now(), id, in.Version)
	if err != nil {
		return 0, nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		cur, e := scanCard(c.db.QueryRow(`SELECT `+cardCols+` FROM `+cardFrom+` WHERE rc.id=?`, id))
		if errors.Is(e, sql.ErrNoRows) {
			return 0, nil, errNotFound
		}
		return 0, nil, &Problem{Status: 409, Code: "version_conflict", Message: "Someone else changed this report card. Review the current text and save again.", Fields: map[string]string{}, Current: cur}
	}
	c.note("update", "report_card", id, "Saved report card ("+in.Status+")")
	card, err := scanCard(c.db.QueryRow(`SELECT `+cardCols+` FROM `+cardFrom+` WHERE rc.id=?`, id))
	return 200, card, err
}

// ---- overview, audit, routes ----

func (s *Server) overview(c *Ctx) (any, error) {
	out := map[string]any{}
	for key, q := range map[string]string{
		"students": `SELECT count(*) FROM students WHERE status='active'`, "courses": `SELECT count(*) FROM courses WHERE active=1`,
		"classes": `SELECT count(*) FROM classes`, "draftReportCards": `SELECT count(*) FROM report_cards WHERE status='draft'`,
		"ungradedCells": `SELECT count(*) FROM grades WHERE score IS NULL`,
	} {
		var n int
		if err := c.db.QueryRow(q).Scan(&n); err != nil {
			return nil, err
		}
		out[key] = n
	}
	var last string
	_ = c.db.QueryRow(`SELECT COALESCE(MAX(day),'') FROM attendance`).Scan(&last)
	out["lastRegisterDay"] = last
	var absent int
	_ = c.db.QueryRow(`SELECT count(*) FROM attendance WHERE day=? AND status='absent'`, last).Scan(&absent)
	out["absentOnLastDay"] = absent
	return out, nil
}

func (s *Server) listAudit(c *Ctx) (any, error) {
	w := &where{}
	w.in("a.entity", c.csv("entity"))
	w.in("a.action", c.csv("action"))
	w.search(c.q("q"), "a.summary", "u.name")
	return c.paged(`a.id,a.at,COALESCE(u.name,''),a.method,a.path,a.action,a.entity,a.entity_id,a.summary`, `audit a LEFT JOIN users u ON u.id=a.user`, w,
		map[string]string{"at": "a.id", "user": "u.name", "action": "a.action", "entity": "a.entity"}, "a.id DESC", func(r *sql.Rows) (any, error) {
			var id, eid int64
			var at, user, method, path, action, entity, summary string
			err := r.Scan(&id, &at, &user, &method, &path, &action, &entity, &eid, &summary)
			return map[string]any{"id": id, "at": at, "user": user, "method": method, "path": path, "action": action, "entity": entity, "entityId": eid, "summary": summary}, err
		})
}

func (s *Server) routes() {
	m := s.mux
	m.HandleFunc("POST /api/v1/session", s.signIn)
	m.HandleFunc("DELETE /api/v1/session", s.signOut)
	m.HandleFunc("GET /api/v1/health", func(w http.ResponseWriter, r *http.Request) {
		respond(w, 200, map[string]any{"ok": true, "schema": s.store.schemaVersion()})
	})
	if s.demo {
		m.HandleFunc("GET /api/v1/demo-users", s.demoUsers)
	}
	s.read("/api/v1/session", s.getSession)
	s.write("PUT /api/v1/preferences", roleGuardian, s.putPreferences)

	s.read("/api/v1/terms", s.listTerms)
	s.read("/api/v1/subjects", s.listSubjects)
	s.read("/api/v1/classes", s.listClasses)
	s.readAs(roleTeacher, "/api/v1/rooms", s.listRooms)
	s.readAs(roleTeacher, "/api/v1/teachers", s.listTeachers)
	s.readAs(roleTeacher, "/api/v1/overview", s.overview)

	s.readAs(roleTeacher, "/api/v1/courses", s.listCourses)
	s.readAs(roleTeacher, "/api/v1/courses/{id}", s.getCourse)
	s.write("POST /api/v1/courses", roleAdmin, s.createCourse)
	s.write("PUT /api/v1/courses/{id}", roleAdmin, s.updateCourse)

	s.read("/api/v1/students", s.listStudents)
	s.read("/api/v1/students/{id}", s.getStudent)
	s.write("POST /api/v1/students", roleAdmin, s.createStudent)
	s.write("PUT /api/v1/students/{id}", roleAdmin, s.updateStudent)
	s.readAs(roleTeacher, "/api/v1/guardians", s.listGuardians)

	s.read("/api/v1/enrolments", s.listEnrolments)
	s.write("POST /api/v1/enrolments", roleAdmin, s.createEnrolment)
	s.write("PUT /api/v1/enrolments/{id}", roleAdmin, s.updateEnrolment)

	s.readAs(roleTeacher, "/api/v1/timetable", s.timetable)
	s.write("POST /api/v1/timetable/slots", roleAdmin, s.createSlot)
	s.write("PUT /api/v1/timetable/slots/{id}", roleAdmin, s.updateSlot)
	s.write("DELETE /api/v1/timetable/slots/{id}", roleAdmin, s.deleteSlot)

	s.readAs(roleTeacher, "/api/v1/courses/{id}/gradebook", s.gradebook)
	s.read("/api/v1/grades", s.listGrades)
	s.write("POST /api/v1/assessments", roleTeacher, s.createAssessment)
	s.write("PUT /api/v1/grades", roleTeacher, s.putGrade)

	s.read("/api/v1/attendance", s.listAttendance)
	s.read("/api/v1/attendance/summary", s.attendanceSummary)
	s.write("PUT /api/v1/attendance", roleTeacher, s.markAttendance)

	s.read("/api/v1/report-cards", s.listReportCards)
	s.read("/api/v1/report-cards/{id}", s.getReportCard)
	s.write("PUT /api/v1/report-cards/{id}", roleTeacher, s.updateReportCard)

	s.readAs(roleAdmin, "/api/v1/audit", s.listAudit)
}
