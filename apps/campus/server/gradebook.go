package main

import (
	"database/sql"
	"errors"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// The gradebook of one section (5.3): categories, assessments, the enrolled students with their
// scores, and the percent and mark the server computes with grading.go.

type gbSection struct {
	id                                        int64
	name, term, termStatus, gradeStatus, note string
	version                                   int64
}

func loadGbSection(db DB, id int64) (gbSection, error) {
	g := gbSection{id: id}
	err := db.QueryRow(`SELECT s.name,t.name,t.status,s.grade_status,s.grade_note,s.version FROM sections s JOIN terms t ON t.id=s.term_id WHERE s.id=?`, id).
		Scan(&g.name, &g.term, &g.termStatus, &g.gradeStatus, &g.note, &g.version)
	return g, err
}

// editable says whether categories, assessments and scores may change, and if not why (409 code).
func (g gbSection) lockedReason() string {
	if g.termStatus == "closed" {
		return "termClosed"
	}
	if g.gradeStatus == "submitted" || g.gradeStatus == "approved" {
		return "gradesSubmitted"
	}
	return ""
}

type gbData struct {
	cats        []gradeCategory
	catRows     []map[string]any
	assessments []gradeAssessment
	assRows     []map[string]any
}

func loadGbStructure(db DB, section int64) (gbData, error) {
	var d gbData
	rows, err := db.Query(`SELECT id,version,name,weight,drop_lowest,position FROM grade_categories WHERE section_id=? ORDER BY position,id`, section)
	if err != nil {
		return d, err
	}
	for rows.Next() {
		var id, version int64
		var name string
		var weight, drop, position int
		if err = rows.Scan(&id, &version, &name, &weight, &drop, &position); err != nil {
			rows.Close()
			return d, err
		}
		d.cats = append(d.cats, gradeCategory{ID: id, Weight: weight, DropLowest: drop})
		d.catRows = append(d.catRows, map[string]any{"id": id, "version": version, "name": name, "weight": weight, "dropLowest": drop, "position": position})
	}
	rows.Close()
	rows, err = db.Query(`SELECT id,version,category_id,title,max_points_x10,COALESCE(due_on,''),counts,published,position FROM assessments WHERE section_id=? ORDER BY position,id`, section)
	if err != nil {
		return d, err
	}
	defer rows.Close()
	for rows.Next() {
		var id, version, cat int64
		var title, due string
		var max, position int
		var counts, published bool
		if err = rows.Scan(&id, &version, &cat, &title, &max, &due, &counts, &published, &position); err != nil {
			return d, err
		}
		d.assessments = append(d.assessments, gradeAssessment{ID: id, CategoryID: cat, MaxX10: max, Position: position, Counts: counts})
		row := map[string]any{"id": id, "version": version, "categoryId": cat, "title": title, "maxPointsX10": max,
			"counts": counts, "published": published, "position": position}
		if due != "" {
			row["dueOn"] = due
		}
		d.assRows = append(d.assRows, row)
	}
	return d, rows.Err()
}

type gbStudent struct {
	id                  int64
	number, first, last string
	scores              map[int64]gradeScore
	cells               []map[string]any
}

func loadGbStudents(db DB, section int64) ([]*gbStudent, error) {
	rows, err := db.Query(`SELECT st.id,st.number,st.first_name,st.last_name FROM enrollments e JOIN students st ON st.id=e.student_id
		WHERE e.section_id=? AND e.status IN ('enrolled','completed') ORDER BY st.sort_name, st.id`, section)
	if err != nil {
		return nil, err
	}
	var out []*gbStudent
	byID := map[int64]*gbStudent{}
	for rows.Next() {
		s := &gbStudent{scores: map[int64]gradeScore{}, cells: []map[string]any{}}
		if err = rows.Scan(&s.id, &s.number, &s.first, &s.last); err != nil {
			rows.Close()
			return nil, err
		}
		out = append(out, s)
		byID[s.id] = s
	}
	rows.Close()
	srows, err := db.Query(`SELECT sc.id,sc.version,sc.assessment_id,sc.student_id,sc.points_x10,sc.flag,sc.comment
		FROM scores sc JOIN assessments a ON a.id=sc.assessment_id WHERE a.section_id=? ORDER BY a.position, sc.id`, section)
	if err != nil {
		return nil, err
	}
	defer srows.Close()
	for srows.Next() {
		var id, version, aid, sid int64
		var points sql.NullInt64
		var flag, comment string
		if err = srows.Scan(&id, &version, &aid, &sid, &points, &flag, &comment); err != nil {
			return nil, err
		}
		s := byID[sid]
		if s == nil {
			continue
		}
		sc := gradeScore{Flag: flag}
		cell := map[string]any{"assessmentId": aid, "version": version, "pointsX10": nil, "flag": flag, "comment": comment}
		if points.Valid {
			p := int(points.Int64)
			sc.Points = &p
			cell["pointsX10"] = p
		}
		s.scores[aid] = sc
		s.cells = append(s.cells, cell)
	}
	return out, srows.Err()
}

// resultOf adds the percent, the shown tenths and the mark to a row.
func resultOf(row map[string]any, d gbData, scale gradeScale, scores map[int64]gradeScore) (bp int, ok bool) {
	bp, ok = courseBp(d.cats, d.assessments, scores)
	if !ok {
		row["percentBp"], row["shownTenths"], row["mark"] = nil, nil, ""
		return 0, false
	}
	shown := shownTenths(bp)
	row["percentBp"], row["shownTenths"], row["mark"] = bp, shown, markOf(scale.Bands, shown)
	return bp, true
}

// teacherMayRead: a teacher reads only the gradebooks of the sections they teach.
func (c *Ctx) gradebookAccess(section int64) error {
	if c.User.Role == roleTeacher && !c.teachesSection(section) {
		return notYours(c, "You do not teach this section. Its gradebook is for its teachers and the office.",
			"Du underviser ikke denne gruppen. Karakterboken er for lærerne i gruppen og kontoret.")
	}
	return nil
}

// buildGradebook is the answer of GET /api/sections/{id}/gradebook; the setup PUT returns it too.
func (c *Ctx) buildGradebook(id int64) (map[string]any, error) {
	g, err := loadGbSection(c.DB, id)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	d, err := loadGbStructure(c.DB, id)
	if err != nil {
		return nil, err
	}
	students, err := loadGbStudents(c.DB, id)
	if err != nil {
		return nil, err
	}
	scale := loadScale(c.DB)
	weightSum := 0
	for _, k := range d.cats {
		weightSum += k.Weight
	}
	rows := []map[string]any{}
	sum, n := 0, 0
	for _, s := range students {
		row := map[string]any{"studentId": s.id, "number": s.number, "firstName": s.first, "lastName": s.last, "scores": s.cells}
		if bp, ok := resultOf(row, d, scale, s.scores); ok {
			sum += bp
			n++
		}
		rows = append(rows, row)
	}
	var average any
	if n > 0 {
		average = (2*sum + n) / (2 * n)
	}
	locked := g.lockedReason()
	bands := []map[string]any{}
	for _, b := range scale.Bands {
		bands = append(bands, map[string]any{"mark": b.Mark, "minBp": b.MinBp})
	}
	return map[string]any{"sectionId": id, "name": g.name, "term": g.term, "termStatus": g.termStatus, "version": g.version,
		"gradeStatus": g.gradeStatus, "gradeNote": g.note, "editable": locked == "", "lockedReason": locked,
		"teaches": c.teachesSection(id), "categories": nilEmpty(d.catRows), "assessments": nilEmpty(d.assRows), "students": rows,
		"weightSum": weightSum, "classAverageBp": average,
		"scale": map[string]any{"name": scale.Name, "passMark": scale.PassMark, "bands": bands}}, nil
}

func nilEmpty(rows []map[string]any) []map[string]any {
	if rows == nil {
		return []map[string]any{}
	}
	return rows
}

func (s *Server) gradebookGet(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	if err = c.gradebookAccess(id); err != nil {
		return nil, err
	}
	return c.buildGradebook(id)
}

// gradebooksList is GET /api/gradebooks?term&teacher: the sections of a term with their progress.
// A teacher sees their own sections only.
func (s *Server) gradebooksList(c *Ctx) (any, error) {
	l := &klar.List{
		Columns: `s.id,s.name,c.code,s.enrolled_count,s.grade_status,s.version,
			(SELECT count(*) FROM assessments a WHERE a.section_id=s.id),
			(SELECT count(*) FROM assessments a WHERE a.section_id=s.id AND EXISTS (SELECT 1 FROM scores x WHERE x.assessment_id=a.id AND (x.points_x10 IS NOT NULL OR x.flag<>'none'))),
			(SELECT count(*) FROM grade_categories k WHERE k.section_id=s.id),
			COALESCE((SELECT group_concat(st.first_name||' '||st.last_name, ', ') FROM section_teachers t JOIN staff st ON st.id=t.staff_id WHERE t.section_id=s.id),'')`,
		From:  `sections s JOIN courses c ON c.id=s.course_id`,
		Sorts: map[string]string{"name": "s.name", "course": "c.code", "gradeStatus": "s.grade_status", "students": "s.enrolled_count"},
		Sort:  "name", Key: "s.id", PageSize: 50, MaxPageSize: 100,
	}
	terms, err := c.Ints("term")
	if err != nil {
		return nil, err
	}
	if len(terms) == 0 {
		terms = []int64{currentTermID(c.DB, schoolDate(c.Now()))}
	}
	klar.In(l, "s.term_id", terms)
	teachers, err := c.Ints("teacher")
	if err != nil {
		return nil, err
	}
	if c.User.Role == roleTeacher {
		teachers = []int64{c.User.StaffID}
	}
	if len(teachers) > 0 {
		args := make([]any, len(teachers))
		for i, t := range teachers {
			args[i] = t
		}
		l.Where(`EXISTS (SELECT 1 FROM section_teachers t WHERE t.section_id=s.id AND t.staff_id IN (`+placeholders(len(args))+`))`, args...)
	}
	grades, err := c.Values("gradeStatus", gradeStatuses...)
	if err != nil {
		return nil, err
	}
	klar.In(l, "s.grade_status", grades)
	l.Search(c.Param("q"), "s.name", "c.code")
	scale := loadScale(c.DB)
	type pending struct {
		row map[string]any
		id  int64
	}
	var later []pending
	page, err := c.Page(l, func(rows *sql.Rows) (any, error) {
		var id, enrolled, version int64
		var name, code, status, teachers string
		var assessments, graded, categories int
		if err := rows.Scan(&id, &name, &code, &enrolled, &status, &version, &assessments, &graded, &categories, &teachers); err != nil {
			return nil, err
		}
		row := map[string]any{"id": id, "name": name, "courseCode": code, "students": enrolled, "gradeStatus": status, "version": version,
			"assessments": assessments, "graded": graded, "categories": categories, "teachers": teachers, "classAverageBp": nil}
		later = append(later, pending{row, id})
		return row, nil
	})
	if err != nil {
		return nil, err
	}
	for _, p := range later { // the rows are closed now: one query at a time
		d, err := loadGbStructure(c.DB, p.id)
		if err != nil {
			return nil, err
		}
		if len(d.cats) == 0 {
			continue
		}
		students, err := loadGbStudents(c.DB, p.id)
		if err != nil {
			return nil, err
		}
		sum, n := 0, 0
		for _, s := range students {
			if bp, ok := resultOf(map[string]any{}, d, scale, s.scores); ok {
				sum += bp
				n++
			}
		}
		if n > 0 {
			p.row["classAverageBp"] = (2*sum + n) / (2 * n)
		}
	}
	return page, nil
}
