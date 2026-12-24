package main

import (
	"database/sql"
	"errors"
)

// GET /api/students/{id}/grades: the student's sections with the running percent and mark, and the
// assessments behind them. A teacher sees the sections they teach, and all of them for a student of
// their homeroom group.

func (s *Server) studentGrades(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var n int
	if err = c.DB.QueryRow(`SELECT count(*) FROM students WHERE id=?`, id).Scan(&n); err != nil || n == 0 {
		if err == nil || errors.Is(err, sql.ErrNoRows) {
			return nil, c.NotFound()
		}
		return nil, err
	}
	all := c.User.Role != roleTeacher || c.homeroomOf(id)
	type sec struct {
		id                         int64
		name, term, termStatus, st string
		final                      string
	}
	rows, err := c.DB.Query(`SELECT s.id,s.name,t.name,t.status,s.grade_status,COALESCE((SELECT l.mark FROM report_card_lines l JOIN report_cards r ON r.id=l.report_card_id WHERE r.student_id=e.student_id AND r.term_id=s.term_id
		 AND r.superseded_by IS NULL AND r.corrected_on IS NOT NULL AND l.course_code=c.code),e.final_mark,'') FROM enrollments e
		JOIN sections s ON s.id=e.section_id JOIN courses c ON c.id=s.course_id JOIN terms t ON t.id=s.term_id
		WHERE e.student_id=? AND e.status IN ('enrolled','completed') ORDER BY t.starts_on DESC, s.name`, id)
	if err != nil {
		return nil, err
	}
	var secs []sec
	for rows.Next() {
		var x sec
		if err = rows.Scan(&x.id, &x.name, &x.term, &x.termStatus, &x.st, &x.final); err != nil {
			rows.Close()
			return nil, err
		}
		secs = append(secs, x)
	}
	rows.Close()
	scale := loadScale(c.DB)
	out := []map[string]any{}
	for _, x := range secs {
		if !all && !c.teachesSection(x.id) {
			continue
		}
		d, err := loadGbStructure(c.DB, x.id)
		if err != nil {
			return nil, err
		}
		scores := map[int64]gradeScore{}
		cells := map[int64]map[string]any{}
		srows, err := c.DB.Query(`SELECT sc.assessment_id,sc.points_x10,sc.flag,sc.comment FROM scores sc JOIN assessments a ON a.id=sc.assessment_id
			WHERE a.section_id=? AND sc.student_id=?`, x.id, id)
		if err != nil {
			return nil, err
		}
		for srows.Next() {
			var aid int64
			var points sql.NullInt64
			var flag, comment string
			if err = srows.Scan(&aid, &points, &flag, &comment); err != nil {
				srows.Close()
				return nil, err
			}
			sc := gradeScore{Flag: flag}
			cell := map[string]any{"pointsX10": nil, "flag": flag, "comment": comment}
			if points.Valid {
				p := int(points.Int64)
				sc.Points = &p
				cell["pointsX10"] = p
			}
			scores[aid] = sc
			cells[aid] = cell
		}
		srows.Close()
		catName := map[int64]string{}
		for _, k := range d.catRows {
			catName[k["id"].(int64)] = k["name"].(string)
		}
		list := []map[string]any{}
		for _, a := range d.assRows {
			row := map[string]any{"id": a["id"], "title": a["title"], "category": catName[a["categoryId"].(int64)],
				"maxPointsX10": a["maxPointsX10"], "counts": a["counts"], "published": a["published"], "pointsX10": nil, "flag": "none", "comment": ""}
			if cell := cells[a["id"].(int64)]; cell != nil {
				row["pointsX10"], row["flag"], row["comment"] = cell["pointsX10"], cell["flag"], cell["comment"]
			}
			list = append(list, row)
		}
		item := map[string]any{"sectionId": x.id, "section": x.name, "term": x.term, "termStatus": x.termStatus,
			"gradeStatus": x.st, "finalMark": x.final, "assessments": list}
		resultOf(item, d, scale, scores)
		out = append(out, item)
	}
	return map[string]any{"studentId": id, "sections": out, "scale": map[string]any{"passMark": scale.PassMark}}, nil
}
