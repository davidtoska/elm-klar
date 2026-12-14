package main

import (
	"database/sql"
	"errors"
	"strings"
	"time"
)

// ---- reference data ----

func (s *Server) listTerms(c *Ctx) (any, error) {
	return simpleList(c, `SELECT id,name,starts_on,ends_on FROM terms ORDER BY starts_on`, func(r *sql.Rows) (any, error) {
		var id int64
		var name, from, to string
		err := r.Scan(&id, &name, &from, &to)
		return map[string]any{"id": id, "name": name, "startsOn": from, "endsOn": to}, err
	})
}

func (s *Server) listSubjects(c *Ctx) (any, error) {
	return simpleList(c, `SELECT id,code,name FROM subjects ORDER BY name`, func(r *sql.Rows) (any, error) {
		var id int64
		var code, name string
		err := r.Scan(&id, &code, &name)
		return map[string]any{"id": id, "code": code, "name": name}, err
	})
}

func (s *Server) listRooms(c *Ctx) (any, error) {
	return simpleList(c, `SELECT id,name,kind,capacity FROM rooms ORDER BY name`, func(r *sql.Rows) (any, error) {
		var id int64
		var name, kind string
		var capacity int
		err := r.Scan(&id, &name, &kind, &capacity)
		return map[string]any{"id": id, "name": name, "kind": kind, "capacity": capacity}, err
	})
}

func (s *Server) listClasses(c *Ctx) (any, error) {
	return simpleList(c, `SELECT c.id,c.name,c.year_level,COALESCE(u.name,''),(SELECT count(*) FROM students s WHERE s.class=c.id AND s.status='active') FROM classes c LEFT JOIN users u ON u.id=c.homeroom ORDER BY c.year_level,c.name`, func(r *sql.Rows) (any, error) {
		var id int64
		var name, homeroom string
		var level, students int
		err := r.Scan(&id, &name, &level, &homeroom, &students)
		return map[string]any{"id": id, "name": name, "yearLevel": level, "homeroom": homeroom, "students": students}, err
	})
}

func (s *Server) listTeachers(c *Ctx) (any, error) {
	return simpleList(c, `SELECT id,name,team FROM users WHERE role IN('teacher','admin') AND active=1 ORDER BY name`, func(r *sql.Rows) (any, error) {
		var id int64
		var name, team string
		err := r.Scan(&id, &name, &team)
		return map[string]any{"id": id, "name": name, "department": team}, err
	})
}

func simpleList(c *Ctx, query string, scan func(*sql.Rows) (any, error)) (any, error) {
	rows, err := c.db.Query(query)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []any{}
	for rows.Next() {
		item, err := scan(rows)
		if err != nil {
			return nil, err
		}
		items = append(items, item)
	}
	return map[string]any{"items": items}, rows.Err()
}

// ---- courses ----

type Course struct {
	ID        int64  `json:"id"`
	Code      string `json:"code"`
	Name      string `json:"name"`
	Subject   int64  `json:"subject"`
	Class     int64  `json:"class"`
	ClassName string `json:"className"`
	Teacher   int64  `json:"teacher"`
	TeacherN  string `json:"teacherName"`
	Term      int64  `json:"term"`
	Capacity  int    `json:"capacity"`
	Enrolled  int    `json:"enrolled"`
	Active    bool   `json:"active"`
	Version   int    `json:"version"`
}

const courseCols = `co.id,co.code,co.name,co.subject,co.class,cl.name,co.teacher,u.name,co.term,co.capacity,(SELECT count(*) FROM enrolments e WHERE e.course=co.id AND e.status='enrolled'),co.active,co.version`
const courseFrom = `courses co JOIN classes cl ON cl.id=co.class JOIN users u ON u.id=co.teacher`

func scanCourse(r interface{ Scan(...any) error }) (Course, error) {
	var co Course
	var active int
	err := r.Scan(&co.ID, &co.Code, &co.Name, &co.Subject, &co.Class, &co.ClassName, &co.Teacher, &co.TeacherN, &co.Term, &co.Capacity, &co.Enrolled, &active, &co.Version)
	co.Active = active == 1
	return co, err
}

func (s *Server) listCourses(c *Ctx) (any, error) {
	w := &where{}
	w.search(c.q("q"), "co.code", "co.name", "u.name")
	for _, f := range [][2]string{{"class", "co.class"}, {"teacher", "co.teacher"}, {"subject", "co.subject"}, {"term", "co.term"}} {
		if err := c.intFilter(w, f[0], f[1]); err != nil {
			return nil, err
		}
	}
	if v := c.q("active"); v == "true" || v == "false" {
		w.add("co.active = ?", map[string]int{"true": 1, "false": 0}[v])
	}
	return c.paged(courseCols, courseFrom, w, map[string]string{"code": "co.code", "name": "co.name", "class": "cl.name", "teacher": "u.name", "enrolled": "11", "capacity": "co.capacity"}, "co.code", func(r *sql.Rows) (any, error) { return scanCourse(r) })
}

func (s *Server) getCourse(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	co, err := scanCourse(c.db.QueryRow(`SELECT `+courseCols+` FROM `+courseFrom+` WHERE co.id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return nil, errNotFound
	}
	if err != nil {
		return nil, err
	}
	slots, err := c.slots(`WHERE ts.course=?`, id)
	if err != nil {
		return nil, err
	}
	return map[string]any{"course": co, "slots": slots}, nil
}

type courseInput struct {
	Code     string `json:"code"`
	Name     string `json:"name"`
	Subject  int64  `json:"subject"`
	Class    int64  `json:"class"`
	Teacher  int64  `json:"teacher"`
	Term     int64  `json:"term"`
	Capacity int    `json:"capacity"`
	Active   *bool  `json:"active"`
	Version  int    `json:"version"`
}

func (c *Ctx) validateCourse(in *courseInput) error {
	f := map[string]string{}
	in.Code, in.Name = strings.TrimSpace(in.Code), strings.TrimSpace(in.Name)
	required(f, "code", in.Code, "Enter a course code.")
	required(f, "name", in.Name, "Enter a course name.")
	if in.Capacity < 1 || in.Capacity > 60 {
		f["capacity"] = "Capacity must be between 1 and 60."
	}
	for _, ref := range []struct {
		field, table string
		id           int64
		extra        string
	}{{"subject", "subjects", in.Subject, ""}, {"class", "classes", in.Class, ""}, {"teacher", "users", in.Teacher, " AND role IN('teacher','admin')"}, {"term", "terms", in.Term, ""}} {
		var n int
		if err := c.db.QueryRow(`SELECT count(*) FROM `+ref.table+` WHERE id=?`+ref.extra, ref.id).Scan(&n); err != nil {
			return err
		}
		if n == 0 {
			f[ref.field] = "Choose one of the listed values."
		}
	}
	if len(f) > 0 {
		return invalid(f)
	}
	return nil
}

func (s *Server) createCourse(c *Ctx) (int, any, error) {
	var in courseInput
	if err := c.decode(&in); err != nil {
		return 0, nil, err
	}
	if err := c.validateCourse(&in); err != nil {
		return 0, nil, err
	}
	res, err := c.db.Exec(`INSERT INTO courses(code,name,subject,class,teacher,term,capacity) VALUES(?,?,?,?,?,?,?)`, in.Code, in.Name, in.Subject, in.Class, in.Teacher, in.Term, in.Capacity)
	if err != nil {
		if strings.Contains(err.Error(), "UNIQUE") {
			return 0, nil, fieldError("code", "That course code is already in use.")
		}
		return 0, nil, err
	}
	id, _ := res.LastInsertId()
	c.note("create", "course", id, "Created course "+in.Code)
	co, err := scanCourse(c.db.QueryRow(`SELECT `+courseCols+` FROM `+courseFrom+` WHERE co.id=?`, id))
	return 201, co, err
}

func (s *Server) updateCourse(c *Ctx) (int, any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return 0, nil, err
	}
	var in courseInput
	if err = c.decode(&in); err != nil {
		return 0, nil, err
	}
	if err = c.validateCourse(&in); err != nil {
		return 0, nil, err
	}
	active := 1
	if in.Active != nil && !*in.Active {
		active = 0
	}
	res, err := c.db.Exec(`UPDATE courses SET code=?,name=?,subject=?,class=?,teacher=?,term=?,capacity=?,active=?,version=version+1 WHERE id=? AND version=?`, in.Code, in.Name, in.Subject, in.Class, in.Teacher, in.Term, in.Capacity, active, id, in.Version)
	if err != nil {
		if strings.Contains(err.Error(), "UNIQUE") {
			return 0, nil, fieldError("code", "That course code is already in use.")
		}
		return 0, nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return 0, nil, c.conflict("course", `SELECT `+courseCols+` FROM `+courseFrom+` WHERE co.id=?`, id)
	}
	c.note("update", "course", id, "Updated course "+in.Code)
	co, err := scanCourse(c.db.QueryRow(`SELECT `+courseCols+` FROM `+courseFrom+` WHERE co.id=?`, id))
	return 200, co, err
}

// conflict is a 404 when the row is gone and a 409 carrying the current row when the version is stale.
func (c *Ctx) conflict(entity, currentQuery string, id int64) error {
	co, err := scanCourse(c.db.QueryRow(currentQuery, id))
	if entity != "course" {
		return fail(409, "version_conflict", "Someone else changed this record. Reload and try again.")
	}
	if errors.Is(err, sql.ErrNoRows) {
		return errNotFound
	}
	if err != nil {
		return err
	}
	return &Problem{Status: 409, Code: "version_conflict", Message: "Someone else changed this course. Review the current values and save again.", Fields: map[string]string{}, Current: co}
}

// ---- students ----

type Student struct {
	ID        int64  `json:"id"`
	Number    string `json:"number"`
	Name      string `json:"name"`
	Class     int64  `json:"class"`
	ClassName string `json:"className"`
	BornOn    string `json:"bornOn"`
	Status    string `json:"status"`
	Notes     string `json:"notes"`
	Version   int    `json:"version"`
}

const studentCols = `s.id,s.number,s.name,s.class,cl.name,s.born_on,s.status,s.notes,s.version`
const studentFrom = `students s JOIN classes cl ON cl.id=s.class`

func scanStudent(r interface{ Scan(...any) error }) (Student, error) {
	var s Student
	err := r.Scan(&s.ID, &s.Number, &s.Name, &s.Class, &s.ClassName, &s.BornOn, &s.Status, &s.Notes, &s.Version)
	return s, err
}

func (s *Server) listStudents(c *Ctx) (any, error) {
	w := &where{}
	w.search(c.q("q"), "s.name", "s.number")
	if err := c.intFilter(w, "class", "s.class"); err != nil {
		return nil, err
	}
	w.in("s.status", c.csv("status"))
	c.wards(w, "s.id")
	return c.paged(studentCols, studentFrom, w, map[string]string{"name": "s.name", "number": "s.number", "class": "cl.name", "status": "s.status", "bornOn": "s.born_on"}, "s.name, s.id", func(r *sql.Rows) (any, error) { return scanStudent(r) })
}

func (s *Server) getStudent(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	if !c.isWard(id) {
		return nil, errNotFound
	}
	st, err := scanStudent(c.db.QueryRow(`SELECT `+studentCols+` FROM `+studentFrom+` WHERE s.id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return nil, errNotFound
	}
	if err != nil {
		return nil, err
	}
	out := map[string]any{"student": st}
	guardians := []any{}
	rows, err := c.db.Query(`SELECT u.id,u.name,u.email,u.phone,g.relation FROM guardian_links g JOIN users u ON u.id=g.user WHERE g.student=? ORDER BY u.name`, id)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var uid int64
		var name, email, phone, relation string
		if err = rows.Scan(&uid, &name, &email, &phone, &relation); err != nil {
			rows.Close()
			return nil, err
		}
		if c.actor.Role == roleGuardian && uid != c.actor.ID {
			continue
		}
		guardians = append(guardians, map[string]any{"id": uid, "name": name, "email": email, "phone": phone, "relation": relation})
	}
	rows.Close()
	out["guardians"] = guardians
	enrolments := []any{}
	rows, err = c.db.Query(`SELECT e.id,e.status,co.id,co.code,co.name FROM enrolments e JOIN courses co ON co.id=e.course WHERE e.student=? ORDER BY co.code`, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var eid, cid int64
		var status, code, name string
		if err = rows.Scan(&eid, &status, &cid, &code, &name); err != nil {
			return nil, err
		}
		enrolments = append(enrolments, map[string]any{"id": eid, "status": status, "course": cid, "courseCode": code, "courseName": name})
	}
	out["enrolments"] = enrolments
	return out, rows.Err()
}

type studentInput struct {
	Name    string `json:"name"`
	Class   int64  `json:"class"`
	BornOn  string `json:"bornOn"`
	Status  string `json:"status"`
	Notes   string `json:"notes"`
	Version int    `json:"version"`
}

func (c *Ctx) validateStudent(in *studentInput) error {
	f := map[string]string{}
	in.Name = strings.TrimSpace(in.Name)
	required(f, "name", in.Name, "Enter the student's name.")
	if in.Status == "" {
		in.Status = "active"
	}
	switch in.Status {
	case "active", "withdrawn", "graduated":
	default:
		f["status"] = "Must be one of: active, withdrawn, graduated."
	}
	if t, ok := parseDate(in.BornOn); !ok || t.After(time.Now()) {
		f["bornOn"] = "Enter a date of birth as YYYY-MM-DD."
	}
	var n int
	if err := c.db.QueryRow(`SELECT count(*) FROM classes WHERE id=?`, in.Class).Scan(&n); err != nil {
		return err
	}
	if n == 0 {
		f["class"] = "Choose a class."
	}
	if len(f) > 0 {
		return invalid(f)
	}
	return nil
}

func (s *Server) createStudent(c *Ctx) (int, any, error) {
	var in studentInput
	if err := c.decode(&in); err != nil {
		return 0, nil, err
	}
	if err := c.validateStudent(&in); err != nil {
		return 0, nil, err
	}
	var next int
	if err := c.db.QueryRow(`SELECT COALESCE(MAX(CAST(substr(number,2) AS INTEGER)),1000)+1 FROM students`).Scan(&next); err != nil {
		return 0, nil, err
	}
	res, err := c.db.Exec(`INSERT INTO students(number,name,class,born_on,status,notes) VALUES(?,?,?,?,?,?)`, "S"+itoa(next), in.Name, in.Class, in.BornOn, in.Status, in.Notes)
	if err != nil {
		return 0, nil, err
	}
	id, _ := res.LastInsertId()
	c.note("create", "student", id, "Registered student "+in.Name)
	st, err := scanStudent(c.db.QueryRow(`SELECT `+studentCols+` FROM `+studentFrom+` WHERE s.id=?`, id))
	return 201, st, err
}

func (s *Server) updateStudent(c *Ctx) (int, any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return 0, nil, err
	}
	var in studentInput
	if err = c.decode(&in); err != nil {
		return 0, nil, err
	}
	if err = c.validateStudent(&in); err != nil {
		return 0, nil, err
	}
	res, err := c.db.Exec(`UPDATE students SET name=?,class=?,born_on=?,status=?,notes=?,version=version+1 WHERE id=? AND version=?`, in.Name, in.Class, in.BornOn, in.Status, in.Notes, id, in.Version)
	if err != nil {
		return 0, nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		cur, e := scanStudent(c.db.QueryRow(`SELECT `+studentCols+` FROM `+studentFrom+` WHERE s.id=?`, id))
		if errors.Is(e, sql.ErrNoRows) {
			return 0, nil, errNotFound
		}
		return 0, nil, &Problem{Status: 409, Code: "version_conflict", Message: "Someone else changed this student. Review the current values and save again.", Fields: map[string]string{}, Current: cur}
	}
	c.note("update", "student", id, "Updated student "+in.Name)
	st, err := scanStudent(c.db.QueryRow(`SELECT `+studentCols+` FROM `+studentFrom+` WHERE s.id=?`, id))
	return 200, st, err
}

func (s *Server) listGuardians(c *Ctx) (any, error) {
	w := &where{parts: []string{"u.role='guardian'"}}
	w.search(c.q("q"), "u.name", "u.email", "u.phone")
	return c.paged(`u.id,u.name,u.email,u.phone,(SELECT count(*) FROM guardian_links g WHERE g.user=u.id),COALESCE((SELECT group_concat(s.name,', ') FROM guardian_links g JOIN students s ON s.id=g.student WHERE g.user=u.id),'')`,
		`users u`, w, map[string]string{"name": "u.name", "email": "u.email", "wards": "5"}, "u.name, u.id", func(r *sql.Rows) (any, error) {
			var id int64
			var name, email, phone, wards string
			var n int
			err := r.Scan(&id, &name, &email, &phone, &n, &wards)
			return map[string]any{"id": id, "name": name, "email": email, "phone": phone, "wardCount": n, "wards": wards}, err
		})
}

func itoa(n int) string {
	if n == 0 {
		return "0"
	}
	var b []byte
	for n > 0 {
		b = append([]byte{byte('0' + n%10)}, b...)
		n /= 10
	}
	return string(b)
}

// ---- enrolment ----

func (s *Server) listEnrolments(c *Ctx) (any, error) {
	w := &where{}
	c.wards(w, "e.student")
	if err := c.intFilter(w, "course", "e.course"); err != nil {
		return nil, err
	}
	if err := c.intFilter(w, "student", "e.student"); err != nil {
		return nil, err
	}
	w.in("e.status", c.csv("status"))
	w.search(c.q("q"), "s.name", "co.code")
	return c.paged(`e.id,e.status,e.enrolled_at,s.id,s.name,co.id,co.code,co.name`, `enrolments e JOIN students s ON s.id=e.student JOIN courses co ON co.id=e.course`, w,
		map[string]string{"student": "s.name", "course": "co.code", "status": "e.status", "enrolledAt": "e.enrolled_at"}, "e.id", func(r *sql.Rows) (any, error) {
			var id, sid, cid int64
			var status, at, sname, code, cname string
			err := r.Scan(&id, &status, &at, &sid, &sname, &cid, &code, &cname)
			return map[string]any{"id": id, "status": status, "enrolledAt": at, "student": sid, "studentName": sname, "course": cid, "courseCode": code, "courseName": cname}, err
		})
}

func (s *Server) createEnrolment(c *Ctx) (int, any, error) {
	var in struct {
		Student int64 `json:"student"`
		Course  int64 `json:"course"`
	}
	if err := c.decode(&in); err != nil {
		return 0, nil, err
	}
	f := map[string]string{}
	var capacity, enrolled int
	if err := c.db.QueryRow(`SELECT capacity,(SELECT count(*) FROM enrolments WHERE course=courses.id AND status='enrolled') FROM courses WHERE id=? AND active=1`, in.Course).Scan(&capacity, &enrolled); err != nil {
		f["course"] = "Choose an active course."
	}
	var n int
	if err := c.db.QueryRow(`SELECT count(*) FROM students WHERE id=? AND status='active'`, in.Student).Scan(&n); err != nil {
		return 0, nil, err
	}
	if n == 0 {
		f["student"] = "Choose an active student."
	}
	if len(f) == 0 {
		if err := c.db.QueryRow(`SELECT count(*) FROM enrolments WHERE student=? AND course=? AND status<>'withdrawn'`, in.Student, in.Course).Scan(&n); err != nil {
			return 0, nil, err
		}
		if n > 0 {
			f["student"] = "The student is already enrolled in this course."
		}
	}
	if len(f) > 0 {
		return 0, nil, invalid(f)
	}
	status := "enrolled"
	if enrolled >= capacity {
		status = "waitlist"
	}
	res, err := c.db.Exec(`INSERT INTO enrolments(student,course,status,enrolled_at) VALUES(?,?,?,?) ON CONFLICT(student,course) DO UPDATE SET status=excluded.status,enrolled_at=excluded.enrolled_at`, in.Student, in.Course, status, now())
	if err != nil {
		return 0, nil, err
	}
	id, _ := res.LastInsertId()
	c.note("create", "enrolment", id, "Enrolled student "+itoa(int(in.Student))+" in course "+itoa(int(in.Course))+" ("+status+")")
	return 201, map[string]any{"id": id, "student": in.Student, "course": in.Course, "status": status}, nil
}

func (s *Server) updateEnrolment(c *Ctx) (int, any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return 0, nil, err
	}
	var in struct {
		Status string `json:"status"`
	}
	if err = c.decode(&in); err != nil {
		return 0, nil, err
	}
	switch in.Status {
	case "enrolled", "waitlist", "withdrawn":
	default:
		return 0, nil, fieldError("status", "Must be one of: enrolled, waitlist, withdrawn.")
	}
	res, err := c.db.Exec(`UPDATE enrolments SET status=? WHERE id=?`, in.Status, id)
	if err != nil {
		return 0, nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return 0, nil, errNotFound
	}
	c.note("update", "enrolment", id, "Set enrolment status to "+in.Status)
	return 200, map[string]any{"id": id, "status": in.Status}, nil
}
