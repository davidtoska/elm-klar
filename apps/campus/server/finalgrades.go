package main

import (
	"database/sql"
	"fmt"
	"strings"
	"unicode/utf8"
)

// Final grades of a section (5.5): GET and PUT /api/sections/{id}/final-grades and POST
// /api/sections/{id}/grades/submit. The suggestion is the mark of the weighted percent, or IV when the
// student's year is at or over `absence_limit_from_year` and the absence share is over `absence_limit_bp`.

var finalMarks = []string{"1", "2", "3", "4", "5", "6", "IV"}

type finalRow struct {
	enrollment, student, version int64
	number, first, last          string
	year                         int
	mark, reason, comment        string
	storedBp                     sql.NullInt64
}

func loadFinalRows(db DB, section int64) ([]*finalRow, error) {
	rows, err := db.Query(`SELECT e.id,e.version,st.id,st.number,st.first_name,st.last_name,st.year_level,
			COALESCE(e.final_mark,''),COALESCE(e.final_override_reason,''),e.final_comment,e.final_percent_bp
		FROM enrollments e JOIN students st ON st.id=e.student_id
		WHERE e.section_id=? AND e.status IN ('enrolled','completed') ORDER BY st.sort_name, st.id`, section)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []*finalRow
	for rows.Next() {
		r := &finalRow{}
		if err = rows.Scan(&r.enrollment, &r.version, &r.student, &r.number, &r.first, &r.last, &r.year, &r.mark, &r.reason, &r.comment, &r.storedBp); err != nil {
			return nil, err
		}
		out = append(out, r)
	}
	return out, rows.Err()
}

// finalSuggestion is the suggested mark and the figures behind it for one student.
type finalFigures struct {
	percentBp           any
	shown               any
	suggestion          string
	absent, held, absBp int
	overLimit           bool
}

// finalAbsence is what the absence rule needs for a whole section: the limit, the first year level it holds for,
// and the absence of each student.
type finalAbsence struct {
	limit, fromYear int
	of              map[int64]absence
}

func (c *Ctx) finalAbsence(section int64) (finalAbsence, error) {
	return loadFinalAbsence(c.DB, section, schoolDate(c.Now()))
}

func loadFinalAbsence(db DB, section int64, today string) (finalAbsence, error) {
	var a finalAbsence
	err := db.QueryRow(`SELECT absence_limit_bp,absence_limit_from_year FROM school_settings WHERE id=1`).Scan(&a.limit, &a.fromYear)
	if err == nil {
		a.of, err = sectionAbsence(db, section, today)
	}
	return a, err
}

func figuresOf(d gbData, scale gradeScale, students map[int64]*gbStudent, r *finalRow, away finalAbsence) finalFigures {
	f := finalFigures{percentBp: nil, shown: nil}
	if s := students[r.student]; s != nil {
		if bp, ok := courseBp(d.cats, d.assessments, s.scores); ok {
			f.percentBp, f.shown = bp, shownTenths(bp)
			f.suggestion = markOf(scale.Bands, shownTenths(bp))
		}
	}
	a := away.of[r.student]
	f.absent, f.held, f.absBp = a.absent, a.held, a.bp
	f.overLimit = r.year >= away.fromYear && f.absBp > away.limit
	if f.overLimit {
		f.suggestion = "IV"
	}
	return f
}

func (c *Ctx) buildFinalGrades(id int64) (map[string]any, error) {
	g, err := loadGbSection(c.DB, id)
	if err == sql.ErrNoRows {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	d, err := loadGbStructure(c.DB, id)
	if err != nil {
		return nil, err
	}
	list, err := loadGbStudents(c.DB, id)
	if err != nil {
		return nil, err
	}
	students := map[int64]*gbStudent{}
	for _, s := range list {
		students[s.id] = s
	}
	rows, err := loadFinalRows(c.DB, id)
	if err != nil {
		return nil, err
	}
	scale := loadScale(c.DB)
	away, err := c.finalAbsence(id)
	if err != nil {
		return nil, err
	}
	out := []map[string]any{}
	for _, r := range rows {
		f := figuresOf(d, scale, students, r, away)
		out = append(out, map[string]any{"enrollmentId": r.enrollment, "studentId": r.student, "number": r.number,
			"firstName": r.first, "lastName": r.last, "yearLevel": r.year, "version": r.version,
			"percentBp": f.percentBp, "shownTenths": f.shown, "suggestion": f.suggestion,
			"absentLessons": f.absent, "heldLessons": f.held, "absenceBp": f.absBp, "overAbsenceLimit": f.overLimit,
			"finalMark": r.mark, "reason": r.reason, "comment": r.comment})
	}
	locked := g.lockedReason()
	return map[string]any{"sectionId": id, "name": g.name, "term": g.term, "termStatus": g.termStatus, "version": g.version,
		"gradeStatus": g.gradeStatus, "gradeNote": g.note, "editable": locked == "", "lockedReason": locked,
		"teaches": c.teachesSection(id), "rows": out}, nil
}

func (s *Server) finalGradesGet(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	if err = c.gradebookAccess(id); err != nil {
		return nil, err
	}
	return c.buildFinalGrades(id)
}

type finalRowIn struct {
	StudentID int64  `json:"studentId"`
	Mark      string `json:"finalMark"`
	Reason    string `json:"reason"`
	Comment   string `json:"comment"`
	Version   int64  `json:"version"`
}

type finalGradesIn struct {
	Rows []finalRowIn `json:"rows"`
}

func (s *Server) finalGradesPut(c *Ctx) (any, error) {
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
	if err = c.gradebookAccess(id); err != nil {
		return nil, err
	}
	var in finalGradesIn
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	if len(in.Rows) == 0 {
		return nil, c.Invalid("rows", "Send at least one row.", "Send minst én rad.")
	}
	if reason := g.lockedReason(); reason != "" {
		return nil, c.Fail(409, reason, "Grades are submitted: final marks can no longer change.", "Karakterene er levert: standpunkt kan ikke endres.")
	}
	d, err := loadGbStructure(c.DB, id)
	if err != nil {
		return nil, err
	}
	list, err := loadGbStudents(c.DB, id)
	if err != nil {
		return nil, err
	}
	students := map[int64]*gbStudent{}
	for _, s := range list {
		students[s.id] = s
	}
	stored, err := loadFinalRows(c.DB, id)
	if err != nil {
		return nil, err
	}
	byStudent := map[int64]*finalRow{}
	for _, r := range stored {
		byStudent[r.student] = r
	}
	scale := loadScale(c.DB)
	away, err := c.finalAbsence(id)
	if err != nil {
		return nil, err
	}
	f := c.Fields()
	seen := map[int64]bool{}
	suggestions := map[int64]finalFigures{}
	for i, row := range in.Rows {
		key := fmt.Sprintf("rows.%d.", i)
		cur := byStudent[row.StudentID]
		if cur == nil || seen[row.StudentID] {
			f.Add(key+"studentId", "This student is not enrolled in the section, or is sent twice.", "Eleven er ikke meldt på i undervisningsgruppen, eller er sendt to ganger.")
			continue
		}
		seen[row.StudentID] = true
		fig := figuresOf(d, scale, students, cur, away)
		suggestions[row.StudentID] = fig
		known := row.Mark == ""
		for _, m := range finalMarks {
			known = known || m == row.Mark
		}
		if !known {
			f.Add(key+"finalMark", "The final mark is 1 to 6 or IV.", "Standpunkt er 1 til 6 eller IV.")
		}
		row.Reason = strings.TrimSpace(row.Reason)
		if row.Mark != "" && row.Mark != fig.suggestion && row.Reason == "" {
			f.Add(key+"finalOverrideReason", "A mark that differs from the suggestion needs a reason.", "Et standpunkt som avviker fra forslaget trenger en begrunnelse.")
		}
		if utf8.RuneCountInString(row.Reason) > 500 || utf8.RuneCountInString(row.Comment) > 2000 {
			f.Add(key+"comment", "The text is too long.", "Teksten er for lang.")
		}
	}
	if err = f.Err(); err != nil {
		return nil, err
	}
	conflicts := []map[string]any{}
	for _, row := range in.Rows {
		if cur := byStudent[row.StudentID]; cur.version != row.Version {
			conflicts = append(conflicts, map[string]any{"studentId": cur.student, "finalMark": cur.mark, "reason": cur.reason, "comment": cur.comment, "version": cur.version})
		}
	}
	if len(conflicts) > 0 {
		return nil, changedFirst(c, "final grades", map[string]any{"rows": conflicts})
	}
	written := 0
	for _, row := range in.Rows {
		cur := byStudent[row.StudentID]
		reason := strings.TrimSpace(row.Reason)
		if row.Mark == "" || row.Mark == suggestions[row.StudentID].suggestion {
			reason = ""
		}
		if row.Mark == cur.mark && reason == cur.reason && row.Comment == cur.comment {
			continue
		}
		var mark, bp any
		if row.Mark != "" {
			mark = row.Mark
		}
		bp = suggestions[row.StudentID].percentBp
		if _, err = c.DB.Exec(`UPDATE enrollments SET final_mark=?,final_percent_bp=?,final_override_reason=?,final_comment=?,version=version+1 WHERE id=?`,
			mark, bp, nullText(reason), row.Comment, cur.enrollment); err != nil {
			return nil, err
		}
		written++
	}
	if err = c.Audit("gradebook.finals", "section", id, "Final grades of "+g.name+": "+plural(written, "row", "rows")+" saved", map[string]any{"rows": written}); err != nil {
		return nil, err
	}
	return c.buildFinalGrades(id)
}

func nullText(s string) any {
	if s == "" {
		return nil
	}
	return s
}

// gradesSubmit is POST /api/sections/{id}/grades/submit: open or returned -> submitted, when every enrolled
// student has a final mark and every mark that differs from the suggestion has a reason. `version` is that of the
// section the person looked at; left out, nothing is compared.
func (s *Server) gradesSubmit(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	shown, err := c.versionShown()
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
	if err = c.gradebookAccess(id); err != nil {
		return nil, err
	}
	if reason := g.lockedReason(); reason != "" {
		return nil, c.Fail(409, reason, "The grades are already submitted.", "Karakterene er allerede levert.")
	}
	if shown != 0 && shown != g.version {
		return nil, changedFirst(c, "section", nil)
	}
	book, err := c.buildFinalGrades(id)
	if err != nil {
		return nil, err
	}
	var missing, noReason []string
	for _, r := range book["rows"].([]map[string]any) {
		name := fmt.Sprintf("%s %s", r["firstName"], r["lastName"])
		if r["finalMark"] == "" {
			missing = append(missing, name)
		} else if r["finalMark"] != r["suggestion"] && r["reason"] == "" {
			noReason = append(noReason, name)
		}
	}
	if len(missing) > 0 {
		return nil, c.Invalid("finalMark", "These students have no final mark: "+strings.Join(missing, ", ")+".", "Disse elevene mangler standpunkt: "+strings.Join(missing, ", ")+".")
	}
	if len(noReason) > 0 {
		return nil, c.Invalid("finalOverrideReason", "These marks differ from the suggestion and need a reason: "+strings.Join(noReason, ", ")+".", "Disse standpunktene avviker fra forslaget og trenger en begrunnelse: "+strings.Join(noReason, ", ")+".")
	}
	if _, err = c.DB.Exec(`UPDATE sections SET grade_status='submitted',grade_note='',version=version+1 WHERE id=?`, id); err != nil {
		return nil, err
	}
	if err = c.Audit("gradebook.submit", "section", id, "Grades of "+g.name+" submitted to the office", nil); err != nil {
		return nil, err
	}
	if err = notifyRole(c.DB, c.Now(), roleRegistrar, "gradesSubmitted", map[string]any{"section": g.name}, "gradeApprovals", 0); err != nil {
		return nil, err
	}
	return c.buildFinalGrades(id)
}
