package main

import (
	"database/sql"
	"fmt"
	"strings"
	"unicode/utf8"
)

// Approvals (5.5): GET /api/grades/approvals, POST /api/sections/{id}/grades/approve and /return.

var markOrder = []string{"1", "2", "3", "4", "5", "6", "IV"}

func distributionOf(counts map[string]int) []map[string]any {
	out := []map[string]any{}
	for _, m := range markOrder {
		out = append(out, map[string]any{"mark": m, "count": counts[m]})
	}
	return out
}

// gradingTermID is the term in grading, or the latest term that has sections to approve.
func gradingTermID(db DB) int64 {
	var id int64
	_ = db.QueryRow(`SELECT id FROM terms WHERE status='grading' ORDER BY starts_on DESC LIMIT 1`).Scan(&id)
	return id
}

// lastTermDistribution counts the final marks of the same course in the term before this one.
func lastTermDistribution(db DB, section int64) []map[string]any {
	rows, err := db.Query(`SELECT e.final_mark,count(*) FROM enrollments e JOIN sections p ON p.id=e.section_id
		WHERE e.final_mark IS NOT NULL AND p.course_id=(SELECT course_id FROM sections WHERE id=?)
		AND p.term_id=(SELECT t2.id FROM terms t2 JOIN sections s ON s.id=? JOIN terms t ON t.id=s.term_id
		  WHERE t2.starts_on<t.starts_on ORDER BY t2.starts_on DESC LIMIT 1) GROUP BY 1`, section, section)
	if err != nil {
		return distributionOf(nil)
	}
	defer rows.Close()
	counts := map[string]int{}
	for rows.Next() {
		var m string
		var n int
		if rows.Scan(&m, &n) == nil {
			counts[m] = n
		}
	}
	return distributionOf(counts)
}

func (s *Server) approvalsList(c *Ctx) (any, error) {
	term := gradingTermID(c.DB)
	if v := c.Param("term"); v != "" {
		if _, err := fmt.Sscan(v, &term); err != nil {
			return nil, c.Invalid("term", "The term is a number.", "Terminen er et tall.")
		}
	}
	counts := map[string]int{"open": 0, "submitted": 0, "returned": 0, "approved": 0}
	crows, err := c.DB.Query(`SELECT grade_status,count(*) FROM sections WHERE term_id=? AND status<>'cancelled' GROUP BY 1`, term)
	if err != nil {
		return nil, err
	}
	for crows.Next() {
		var st string
		var n int
		if err = crows.Scan(&st, &n); err == nil {
			counts[st] = n
		}
	}
	crows.Close()
	type head struct {
		id, version             int64
		name, teachers, student string
	}
	hrows, err := c.DB.Query(`SELECT s.id,s.version,s.name,COALESCE((SELECT group_concat(st.first_name||' '||st.last_name,', ')
		FROM section_teachers x JOIN staff st ON st.id=x.staff_id WHERE x.section_id=s.id),'')
		FROM sections s WHERE s.term_id=? AND s.status<>'cancelled' AND s.grade_status='submitted' ORDER BY s.name,s.id`, term)
	if err != nil {
		return nil, err
	}
	var heads []head
	for hrows.Next() {
		var h head
		if err = hrows.Scan(&h.id, &h.version, &h.name, &h.teachers); err != nil {
			hrows.Close()
			return nil, err
		}
		heads = append(heads, h)
	}
	hrows.Close()
	items := []map[string]any{}
	for _, h := range heads {
		book, err := c.buildFinalGrades(h.id)
		if err != nil {
			return nil, err
		}
		rows, _ := book["rows"].([]map[string]any)
		current := map[string]int{}
		overrides := []map[string]any{}
		iv := []map[string]any{}
		for _, r := range rows {
			mark, _ := r["finalMark"].(string)
			current[mark]++
			name := fmt.Sprintf("%s %s", r["firstName"], r["lastName"])
			if r["finalMark"] != "" && r["finalMark"] != r["suggestion"] {
				overrides = append(overrides, map[string]any{"studentId": r["studentId"], "name": name, "finalMark": r["finalMark"],
					"suggestion": r["suggestion"], "reason": r["reason"]})
			}
			if mark == "IV" {
				iv = append(iv, map[string]any{"studentId": r["studentId"], "name": name, "absenceBp": r["absenceBp"],
					"absentLessons": r["absentLessons"], "heldLessons": r["heldLessons"]})
			}
		}
		items = append(items, map[string]any{"id": h.id, "version": h.version, "name": h.name, "teachers": h.teachers,
			"students": len(rows), "distribution": distributionOf(current), "lastDistribution": lastTermDistribution(c.DB, h.id),
			"overrides": overrides, "ivList": iv})
	}
	return map[string]any{"termId": term, "counts": counts, "items": items}, nil
}

// gradeStateChange moves the grades of a section one step. `version` is that of the section the person looked at:
// grades that were returned and submitted again meanwhile are not decided unseen. Left out, nothing is compared.
func (c *Ctx) gradeStateChange(from, to, action string, version int64, note string) (map[string]any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	g, err := loadGbSection(c.DB, id)
	if err == sql.ErrNoRows {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	if g.termStatus != "grading" {
		return nil, c.Fail(409, "termNotGrading", "The term is not in grading.", "Terminen er ikke i karaktersetting.")
	}
	if g.gradeStatus != from {
		return nil, c.Fail(409, "notSubmitted", "Only a submitted section can be approved or returned.", "Bare en levert undervisningsgruppe kan godkjennes eller sendes tilbake.")
	}
	if version != 0 && version != g.version {
		return nil, changedFirst(c, "section", nil)
	}
	if to == "approved" {
		missing, err := missingMarks(c.DB, id)
		if err != nil {
			return nil, err
		}
		if missing > 0 {
			return nil, c.Fail(409, "marksMissing", plural(missing, "student has", "students have")+" no final mark. Return the section to the teacher.",
				plural(missing, "elev mangler", "elever mangler")+" standpunkt. Send undervisningsgruppen tilbake til læreren.")
		}
	}
	if _, err = c.DB.Exec(`UPDATE sections SET grade_status=?,grade_note=?,version=version+1 WHERE id=?`, to, note, id); err != nil {
		return nil, err
	}
	if err = c.Audit("gradebook."+action, "section", id, fmt.Sprintf("Grades of %s %s", g.name, map[string]string{"approve": "approved", "return": "returned"}[action]), map[string]any{"note": note}); err != nil {
		return nil, err
	}
	if to == "returned" {
		rows, qerr := c.DB.Query(`SELECT u.id FROM section_teachers x JOIN users u ON u.staff_id=x.staff_id WHERE x.section_id=? AND u.active=1`, id)
		if qerr != nil {
			return nil, qerr
		}
		var users []int64
		for rows.Next() {
			var u int64
			if rows.Scan(&u) == nil {
				users = append(users, u)
			}
		}
		rows.Close()
		for _, u := range users {
			if err = notify(c.DB, c.Now(), u, "gradesReturned", map[string]any{"section": g.name, "note": note}, "gradebook", id); err != nil {
				return nil, err
			}
		}
	}
	return map[string]any{"id": id, "name": g.name, "gradeStatus": to, "gradeNote": note, "version": g.version + 1}, nil
}

// missingMarks counts the students of a section that have no final mark.
func missingMarks(db DB, section int64) (int, error) {
	var n int
	err := db.QueryRow(`SELECT count(*) FROM enrollments WHERE section_id=? AND status IN ('enrolled','completed') AND final_mark IS NULL`, section).Scan(&n)
	return n, err
}

// versionShown reads {version} of a decision that has nothing else to say. No body is no version: 0.
func (c *Ctx) versionShown() (int64, error) {
	var in struct {
		Version int64 `json:"version"`
	}
	if c.R.ContentLength == 0 {
		return 0, nil
	}
	err := c.Decode(&in)
	return in.Version, err
}

func (s *Server) gradesApprove(c *Ctx) (any, error) {
	shown, err := c.versionShown()
	if err != nil {
		return nil, err
	}
	return c.gradeStateChange("submitted", "approved", "approve", shown, "")
}

type returnIn struct {
	Note    string `json:"note"`
	Version int64  `json:"version"`
}

func (s *Server) gradesReturn(c *Ctx) (any, error) {
	var in returnIn
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	in.Note = strings.TrimSpace(in.Note)
	if in.Note == "" || utf8.RuneCountInString(in.Note) > 500 {
		return nil, c.Invalid("note", "Write a note for the teacher (up to 500 characters).", "Skriv en merknad til læreren (opptil 500 tegn).")
	}
	return c.gradeStateChange("submitted", "returned", "return", in.Version, in.Note)
}

// sectionsToApprove is the dashboard tile: sections submitted in the term that is in grading.
func (c *Ctx) sectionsToApprove() (int, error) {
	var n int
	err := c.DB.QueryRow(`SELECT count(*) FROM sections s JOIN terms t ON t.id=s.term_id
		WHERE t.status='grading' AND s.status<>'cancelled' AND s.grade_status='submitted'`).Scan(&n)
	return n, err
}
