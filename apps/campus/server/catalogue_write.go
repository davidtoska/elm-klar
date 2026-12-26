package main

import (
	"database/sql"
	"errors"
	"fmt"
	"strings"
)

var roomTypes = []string{"classroom", "lab", "gym", "music", "art", "hall"}

func oneOfStrings(v string, allowed []string) bool {
	for _, a := range allowed {
		if a == v {
			return true
		}
	}
	return false
}

// conflictOf answers 409 with the current record for a write whose page compares the two versions (a
// ConflictResolver). Every other write answers changedFirst.
func conflictOf(c *Ctx, what string, current any) error {
	return c.conflict("Someone else changed this "+what+". Compare and choose.", "Noen andre har endret dette. Sammenlign og velg.", current)
}

// changedFirst is the same 409 where there is nothing to compare: it says that the change was not made.
func changedFirst(c *Ctx, what string, current any) error {
	return c.conflict("Someone else changed this "+what+" first. Your change was not saved. Look at it as it is now and try again.",
		"Noen andre endret dette først. Endringen din er ikke lagret. Se hvordan det er nå, og prøv igjen.", current)
}

func (c *Ctx) conflict(en, nb string, current any) error {
	p := c.Fail(409, "conflict", en, nb)
	p.Current = current
	return p
}

// ---- courses ----

type prerequisiteIn struct {
	CourseID        int64 `json:"courseId"`
	MinMark         int64 `json:"minMark"`
	AllowConcurrent bool  `json:"allowConcurrent"`
}

// courseIn is the body of POST and PUT /api/courses.
type courseIn struct {
	Version          int64            `json:"version"`
	Code             string           `json:"code"`
	Title            string           `json:"title"`
	DepartmentID     int64            `json:"departmentId"`
	YearLevel        int64            `json:"yearLevel"`
	Kind             string           `json:"kind"`
	Credits          int64            `json:"credits"`
	WeeklyLessons    int64            `json:"weeklyLessons"`
	DoubleLesson     bool             `json:"doubleLesson"`
	RequiresRoomType string           `json:"requiresRoomType"`
	Description      string           `json:"description"`
	Active           *bool            `json:"active"`
	Prerequisites    []prerequisiteIn `json:"prerequisites"`
}

// reaches says whether following "requires" edges from `from` arrives at `target`, where the
// edges of `skip` (the course being saved) are taken as already replaced.
func reaches(db DB, from, target, skip int64) bool {
	seen := map[int64]bool{}
	stack := []int64{from}
	for len(stack) > 0 {
		cur := stack[len(stack)-1]
		stack = stack[:len(stack)-1]
		if cur == target {
			return true
		}
		if seen[cur] || cur == skip {
			continue
		}
		seen[cur] = true
		rows, err := db.Query(`SELECT requires_course_id FROM course_prerequisites WHERE course_id=?`, cur)
		if err != nil {
			return false
		}
		for rows.Next() {
			var n int64
			if rows.Scan(&n) == nil {
				stack = append(stack, n)
			}
		}
		rows.Close()
	}
	return false
}

func (c *Ctx) validateCourse(in *courseIn, id int64) error {
	v := c.Fields()
	in.Code, in.Title = strings.ToUpper(strings.TrimSpace(in.Code)), strings.TrimSpace(in.Title)
	if in.Code == "" {
		v.Add("code", "Required.", "Må fylles ut.")
	} else if len([]rune(in.Code)) > 12 {
		v.Add("code", "At most 12 characters.", "Høyst 12 tegn.")
	} else {
		var n int
		_ = c.DB.QueryRow(`SELECT count(*) FROM courses WHERE code=? AND id<>?`, in.Code, id).Scan(&n)
		if n > 0 {
			v.Add("code", "Another course has this code.", "Et annet fag har denne koden.")
		}
	}
	if in.Title == "" {
		v.Add("title", "Required.", "Må fylles ut.")
	} else if len([]rune(in.Title)) > 120 {
		v.Add("title", "At most 120 characters.", "Høyst 120 tegn.")
	}
	var n int
	_ = c.DB.QueryRow(`SELECT count(*) FROM departments WHERE id=?`, in.DepartmentID).Scan(&n)
	if n == 0 {
		v.Add("departmentId", "Choose a department.", "Velg en avdeling.")
	}
	if in.YearLevel < 8 || in.YearLevel > 13 {
		v.Add("yearLevel", "Year 8 to 13.", "Trinn 8 til 13.")
	}
	if !oneOfStrings(in.Kind, courseKinds) {
		v.Add("kind", "Choose core or elective.", "Velg kjerne eller valgfag.")
	}
	if in.Credits < 1 || in.Credits > 10 {
		v.Add("credits", "1 to 10.", "1 til 10.")
	}
	if in.WeeklyLessons < 1 || in.WeeklyLessons > 12 {
		v.Add("weeklyLessons", "1 to 12.", "1 til 12.")
	}
	if in.RequiresRoomType != "" && !oneOfStrings(in.RequiresRoomType, roomTypes) {
		v.Add("requiresRoomType", "Not a room type.", "Ikke en romtype.")
	}
	seen := map[int64]bool{}
	for i, p := range in.Prerequisites {
		field := fmt.Sprintf("prerequisites.%d.courseId", i)
		var k int
		_ = c.DB.QueryRow(`SELECT count(*) FROM courses WHERE id=?`, p.CourseID).Scan(&k)
		switch {
		case k == 0:
			v.Add(field, "Choose a course.", "Velg et fag.")
		case p.CourseID == id && id != 0:
			v.Add(field, "A course cannot require itself.", "Et fag kan ikke kreve seg selv.")
		case seen[p.CourseID]:
			v.Add(field, "This course is listed twice.", "Dette faget er oppført to ganger.")
		case id != 0 && reaches(c.DB, p.CourseID, id, id):
			v.Add(field, "This would make a cycle: that course already requires this one.", "Dette gir en sirkel: det faget krever allerede dette.")
		}
		seen[p.CourseID] = true
		if p.MinMark < 1 || p.MinMark > 6 {
			v.Add(fmt.Sprintf("prerequisites.%d.minMark", i), "1 to 6.", "1 til 6.")
		}
	}
	return v.Err()
}

func courseState(db DB, id int64) (map[string]any, error) {
	var code, title, kind, desc string
	var roomType sql.NullString
	var dept, year, credits, weekly int64
	var double, active bool
	err := db.QueryRow(`SELECT code,title,department_id,year_level,kind,credits,weekly_lessons,double_lesson,requires_room_type,description,active FROM courses WHERE id=?`, id).
		Scan(&code, &title, &dept, &year, &kind, &credits, &weekly, &double, &roomType, &desc, &active)
	return map[string]any{"code": code, "title": title, "departmentId": dept, "yearLevel": year, "kind": kind, "credits": credits,
		"weeklyLessons": weekly, "doubleLesson": double, "requiresRoomType": nullString(roomType), "description": desc, "active": active}, err
}

func (c *Ctx) savePrerequisites(id int64, rows []prerequisiteIn) error {
	if _, err := c.DB.Exec(`DELETE FROM course_prerequisites WHERE course_id=?`, id); err != nil {
		return err
	}
	for _, p := range rows {
		if _, err := c.DB.Exec(`INSERT INTO course_prerequisites(course_id,requires_course_id,min_mark,allow_concurrent) VALUES(?,?,?,?)`,
			id, p.CourseID, p.MinMark, p.AllowConcurrent); err != nil {
			return err
		}
	}
	return nil
}

func roomTypeArg(s string) any {
	if s == "" {
		return nil
	}
	return s
}

func (s *Server) courseCreate(c *Ctx) (any, error) {
	var in courseIn
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if err := c.validateCourse(&in, 0); err != nil {
		return nil, err
	}
	active := in.Active == nil || *in.Active
	res, err := c.DB.Exec(`INSERT INTO courses(code,title,department_id,year_level,kind,credits,weekly_lessons,double_lesson,requires_room_type,description,active) VALUES(?,?,?,?,?,?,?,?,?,?,?)`,
		in.Code, in.Title, in.DepartmentID, in.YearLevel, in.Kind, in.Credits, in.WeeklyLessons, in.DoubleLesson, roomTypeArg(in.RequiresRoomType), in.Description, active)
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err = c.savePrerequisites(id, in.Prerequisites); err != nil {
		return nil, err
	}
	if err = c.Audit("course.create", "course", id, "Course added: "+in.Code+" "+in.Title, nil); err != nil {
		return nil, err
	}
	c.Status = 201
	return s.courseGet(c.withID(id))
}

func (s *Server) courseUpdate(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in courseIn
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	before, err := courseState(c.DB, id)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	if in.Version < 1 {
		return nil, c.Invalid("version", "Send the version you read.", "Send versjonen du leste.")
	}
	if err = c.validateCourse(&in, id); err != nil {
		return nil, err
	}
	active := in.Active == nil || *in.Active
	res, err := c.DB.Exec(`UPDATE courses SET code=?,title=?,department_id=?,year_level=?,kind=?,credits=?,weekly_lessons=?,double_lesson=?,requires_room_type=?,description=?,active=?,version=version+1 WHERE id=? AND version=?`,
		in.Code, in.Title, in.DepartmentID, in.YearLevel, in.Kind, in.Credits, in.WeeklyLessons, in.DoubleLesson, roomTypeArg(in.RequiresRoomType), in.Description, active, id, in.Version)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		current, err := s.courseGet(c.withID(id))
		if err != nil {
			return nil, err
		}
		return nil, conflictOf(c, "course", current)
	}
	if err = c.savePrerequisites(id, in.Prerequisites); err != nil {
		return nil, err
	}
	after, _ := courseState(c.DB, id)
	var changes []change
	for _, k := range []string{"code", "title", "departmentId", "yearLevel", "kind", "credits", "weeklyLessons", "doubleLesson", "requiresRoomType", "description", "active"} {
		if before[k] != after[k] {
			changes = append(changes, change{Field: k, From: before[k], To: after[k]})
		}
	}
	if err = c.Audit("course.update", "course", id, "Course changed: "+in.Code+" "+in.Title, changes); err != nil {
		return nil, err
	}
	return s.courseGet(c.withID(id))
}

// ---- staff ----

type staffIn struct {
	Version          int64  `json:"version"`
	Number           string `json:"number"`
	FirstName        string `json:"firstName"`
	LastName         string `json:"lastName"`
	Kind             string `json:"kind"`
	DepartmentID     int64  `json:"departmentId"`
	Email            string `json:"email"`
	Phone            string `json:"phone"`
	MaxWeeklyLessons int64  `json:"maxWeeklyLessons"`
	Active           *bool  `json:"active"`
}

func (c *Ctx) validateStaff(in *staffIn, id int64) error {
	v := c.Fields()
	in.Number, in.FirstName, in.LastName, in.Email = strings.TrimSpace(in.Number), strings.TrimSpace(in.FirstName), strings.TrimSpace(in.LastName), strings.TrimSpace(in.Email)
	if in.Number == "" {
		v.Add("number", "Required.", "Må fylles ut.")
	} else {
		var n int
		_ = c.DB.QueryRow(`SELECT count(*) FROM staff WHERE number=? AND id<>?`, in.Number, id).Scan(&n)
		if n > 0 {
			v.Add("number", "Another person has this staff number.", "En annen har dette ansattnummeret.")
		}
	}
	for field, val := range map[string]string{"firstName": in.FirstName, "lastName": in.LastName} {
		if val == "" {
			v.Add(field, "Required.", "Må fylles ut.")
		} else if len([]rune(val)) > 120 {
			v.Add(field, "At most 120 characters.", "Høyst 120 tegn.")
		}
	}
	if !oneOfStrings(in.Kind, staffKinds) {
		v.Add("kind", "Choose teacher or office.", "Velg lærer eller kontor.")
	}
	if in.DepartmentID != 0 {
		var n int
		_ = c.DB.QueryRow(`SELECT count(*) FROM departments WHERE id=?`, in.DepartmentID).Scan(&n)
		if n == 0 {
			v.Add("departmentId", "Choose a department.", "Velg en avdeling.")
		}
	}
	if in.Email != "" && !strings.Contains(in.Email, "@") {
		v.Add("email", "Not an email address.", "Ikke en e-postadresse.")
	}
	if in.MaxWeeklyLessons == 0 {
		in.MaxWeeklyLessons = 24
	}
	if in.MaxWeeklyLessons < 1 || in.MaxWeeklyLessons > 35 {
		v.Add("maxWeeklyLessons", "1 to 35.", "1 til 35.")
	}
	return v.Err()
}

func staffState(db DB, id int64) (map[string]any, error) {
	var number, first, last, kind, email, phone string
	var dept sql.NullInt64
	var maxLessons int64
	var active bool
	err := db.QueryRow(`SELECT number,first_name,last_name,kind,department_id,email,phone,max_weekly_lessons,active FROM staff WHERE id=?`, id).
		Scan(&number, &first, &last, &kind, &dept, &email, &phone, &maxLessons, &active)
	return map[string]any{"number": number, "firstName": first, "lastName": last, "kind": kind, "departmentId": nullInt(dept),
		"email": email, "phone": phone, "maxWeeklyLessons": maxLessons, "active": active}, err
}

func deptArg(id int64) any {
	if id == 0 {
		return nil
	}
	return id
}

func (s *Server) staffCreate(c *Ctx) (any, error) {
	var in staffIn
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if err := c.validateStaff(&in, 0); err != nil {
		return nil, err
	}
	active := in.Active == nil || *in.Active
	res, err := c.DB.Exec(`INSERT INTO staff(number,first_name,last_name,kind,department_id,email,phone,max_weekly_lessons,active) VALUES(?,?,?,?,?,?,?,?,?)`,
		in.Number, in.FirstName, in.LastName, in.Kind, deptArg(in.DepartmentID), in.Email, in.Phone, in.MaxWeeklyLessons, active)
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err = c.Audit("staff.create", "staff", id, "Staff added: "+in.FirstName+" "+in.LastName, nil); err != nil {
		return nil, err
	}
	c.Status = 201
	return s.staffGet(c.withID(id))
}

func (s *Server) staffUpdate(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in staffIn
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	before, err := staffState(c.DB, id)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	if in.Version < 1 {
		return nil, c.Invalid("version", "Send the version you read.", "Send versjonen du leste.")
	}
	if err = c.validateStaff(&in, id); err != nil {
		return nil, err
	}
	active := in.Active == nil || *in.Active
	res, err := c.DB.Exec(`UPDATE staff SET number=?,first_name=?,last_name=?,kind=?,department_id=?,email=?,phone=?,max_weekly_lessons=?,active=?,version=version+1 WHERE id=? AND version=?`,
		in.Number, in.FirstName, in.LastName, in.Kind, deptArg(in.DepartmentID), in.Email, in.Phone, in.MaxWeeklyLessons, active, id, in.Version)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		current, err := s.staffGet(c.withID(id))
		if err != nil {
			return nil, err
		}
		return nil, conflictOf(c, "person", current)
	}
	after, _ := staffState(c.DB, id)
	var changes []change
	for _, k := range []string{"number", "firstName", "lastName", "kind", "departmentId", "email", "phone", "maxWeeklyLessons", "active"} {
		if before[k] != after[k] {
			changes = append(changes, change{Field: k, From: before[k], To: after[k]})
		}
	}
	if err = c.Audit("staff.update", "staff", id, "Staff changed: "+in.FirstName+" "+in.LastName, changes); err != nil {
		return nil, err
	}
	return s.staffGet(c.withID(id))
}

// ---- rooms ----

type roomIn struct {
	Version  int64  `json:"version"`
	Code     string `json:"code"`
	Building string `json:"building"`
	Floor    int64  `json:"floor"`
	Capacity int64  `json:"capacity"`
	Type     string `json:"type"`
	Active   *bool  `json:"active"`
}

func (c *Ctx) validateRoom(in *roomIn, id int64) error {
	v := c.Fields()
	in.Code, in.Building = strings.ToUpper(strings.TrimSpace(in.Code)), strings.TrimSpace(in.Building)
	if in.Code == "" {
		v.Add("code", "Required.", "Må fylles ut.")
	} else {
		var n int
		_ = c.DB.QueryRow(`SELECT count(*) FROM rooms WHERE code=? AND id<>?`, in.Code, id).Scan(&n)
		if n > 0 {
			v.Add("code", "Another room has this code.", "Et annet rom har denne koden.")
		}
	}
	if in.Building == "" {
		v.Add("building", "Required.", "Må fylles ut.")
	}
	if in.Floor < -2 || in.Floor > 20 {
		v.Add("floor", "Floor -2 to 20.", "Etasje -2 til 20.")
	}
	if in.Capacity < 1 || in.Capacity > 1000 {
		v.Add("capacity", "1 to 1000.", "1 til 1000.")
	}
	if !oneOfStrings(in.Type, roomTypes) {
		v.Add("type", "Not a room type.", "Ikke en romtype.")
	}
	return v.Err()
}

func roomRecord(db DB, id int64) (map[string]any, error) {
	var code, building, typ string
	var floor, capacity, version int64
	var active bool
	err := db.QueryRow(`SELECT code,building,floor,capacity,type,active,version FROM rooms WHERE id=?`, id).Scan(&code, &building, &floor, &capacity, &typ, &active, &version)
	return map[string]any{"id": id, "code": code, "building": building, "floor": floor, "capacity": capacity, "type": typ, "active": active, "version": version}, err
}

func (s *Server) roomCreate(c *Ctx) (any, error) {
	var in roomIn
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if err := c.validateRoom(&in, 0); err != nil {
		return nil, err
	}
	active := in.Active == nil || *in.Active
	res, err := c.DB.Exec(`INSERT INTO rooms(code,building,floor,capacity,type,active) VALUES(?,?,?,?,?,?)`, in.Code, in.Building, in.Floor, in.Capacity, in.Type, active)
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err = c.Audit("room.create", "room", id, "Room added: "+in.Code, nil); err != nil {
		return nil, err
	}
	c.Status = 201
	return roomRecord(c.DB, id)
}

func (s *Server) roomUpdate(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in roomIn
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	before, err := roomRecord(c.DB, id)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	if in.Version < 1 {
		return nil, c.Invalid("version", "Send the version you read.", "Send versjonen du leste.")
	}
	if err = c.validateRoom(&in, id); err != nil {
		return nil, err
	}
	active := in.Active == nil || *in.Active
	res, err := c.DB.Exec(`UPDATE rooms SET code=?,building=?,floor=?,capacity=?,type=?,active=?,version=version+1 WHERE id=? AND version=?`,
		in.Code, in.Building, in.Floor, in.Capacity, in.Type, active, id, in.Version)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return nil, conflictOf(c, "room", before)
	}
	after, _ := roomRecord(c.DB, id)
	var changes []change
	for _, k := range []string{"code", "building", "floor", "capacity", "type", "active"} {
		if before[k] != after[k] {
			changes = append(changes, change{Field: k, From: before[k], To: after[k]})
		}
	}
	if err = c.Audit("room.update", "room", id, "Room changed: "+in.Code, changes); err != nil {
		return nil, err
	}
	return after, nil
}
