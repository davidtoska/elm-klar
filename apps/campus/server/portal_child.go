package main

import (
	"database/sql"
	"errors"
)

// The read tabs of the child page (S20): grades, attendance, report cards. Published data only.

// portalGrades: the child's sections with the published assessments and the child's scores on
// them. The running percent and mark appear only when the school setting says so, and are computed
// from the published assessments alone. A final mark appears once a published report card holds it.
func (s *Server) portalGrades(c *Ctx) (any, error) {
	id, err := c.portalChild()
	if err != nil {
		return nil, err
	}
	var showing int
	_ = c.DB.QueryRow(`SELECT portal_shows_running_average FROM school_settings WHERE id=1`).Scan(&showing)
	type sec struct {
		id                  int64
		name, term, termSt  string
		final               string
		cardPublished       bool
		sectionGradeVisible bool
	}
	rows, err := c.DB.Query(`SELECT s.id,s.name,t.name,t.status,COALESCE((SELECT l.mark FROM report_card_lines l JOIN report_cards r ON r.id=l.report_card_id WHERE r.student_id=e.student_id AND r.term_id=s.term_id
		 AND r.superseded_by IS NULL AND r.corrected_on IS NOT NULL AND l.course_code=c.code),e.final_mark,''),
		EXISTS (SELECT 1 FROM report_cards r WHERE r.student_id=e.student_id AND r.term_id=s.term_id AND r.superseded_by IS NULL AND r.status='published')
		FROM enrollments e JOIN sections s ON s.id=e.section_id JOIN courses c ON c.id=s.course_id JOIN terms t ON t.id=s.term_id
		WHERE e.student_id=? AND e.status IN ('enrolled','completed') ORDER BY t.starts_on DESC, s.name`, id)
	if err != nil {
		return nil, err
	}
	var secs []sec
	for rows.Next() {
		var x sec
		if err = rows.Scan(&x.id, &x.name, &x.term, &x.termSt, &x.final, &x.cardPublished); err != nil {
			rows.Close()
			return nil, err
		}
		secs = append(secs, x)
	}
	rows.Close()
	scale := loadScale(c.DB)
	out := []map[string]any{}
	for _, x := range secs {
		d, err := loadGbStructure(c.DB, x.id)
		if err != nil {
			return nil, err
		}
		scores := map[int64]gradeScore{}
		cells := map[int64]map[string]any{}
		srows, err := c.DB.Query(`SELECT sc.assessment_id,sc.points_x10,sc.flag FROM scores sc JOIN assessments a ON a.id=sc.assessment_id
			WHERE a.section_id=? AND a.published=1 AND sc.student_id=?`, x.id, id)
		if err != nil {
			return nil, err
		}
		for srows.Next() {
			var aid int64
			var points sql.NullInt64
			var flag string
			if err = srows.Scan(&aid, &points, &flag); err != nil {
				srows.Close()
				return nil, err
			}
			sc := gradeScore{Flag: flag}
			cell := map[string]any{"pointsX10": nil, "flag": flag}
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
		published := gbData{cats: d.cats}
		for i, a := range d.assRows {
			if a["published"] != true {
				continue
			}
			published.assessments = append(published.assessments, d.assessments[i])
			row := map[string]any{"id": a["id"], "title": a["title"], "category": catName[a["categoryId"].(int64)],
				"maxPointsX10": a["maxPointsX10"], "counts": a["counts"], "pointsX10": nil, "flag": "none"}
			if due, ok := a["dueOn"]; ok {
				row["dueOn"] = due
			}
			if cell := cells[a["id"].(int64)]; cell != nil {
				row["pointsX10"], row["flag"] = cell["pointsX10"], cell["flag"]
			}
			list = append(list, row)
		}
		item := map[string]any{"sectionId": x.id, "section": x.name, "term": x.term, "termStatus": x.termSt,
			"finalMark": "", "assessments": list, "percentBp": nil, "mark": ""}
		if x.cardPublished {
			item["finalMark"] = x.final
		}
		if showing == 1 {
			resultOf(item, published, scale, scores)
		}
		out = append(out, item)
	}
	return map[string]any{"studentId": id, "showsRunningAverage": showing == 1, "sections": out, "scale": map[string]any{"passMark": scale.PassMark}}, nil
}

// portalAttendance is the student's attendance answer for the guardian's own child.
func (s *Server) portalAttendance(c *Ctx) (any, error) {
	id, err := c.portalChild()
	if err != nil {
		return nil, err
	}
	var year int
	if err = c.DB.QueryRow(`SELECT year_level FROM students WHERE id=?`, id).Scan(&year); err != nil {
		return nil, err
	}
	return c.attendanceBody(id, year)
}

// portalCards lists the child's published report cards, newest first.
func (s *Server) portalCards(c *Ctx) (any, error) {
	id, err := c.portalChild()
	if err != nil {
		return nil, err
	}
	rows, err := rowsToList(c.DB, `SELECT r.id,t.name,r.issued_on,r.published_at,r.corrected_on FROM report_cards r JOIN terms t ON t.id=r.term_id
		WHERE r.student_id=? AND r.status='published' AND r.superseded_by IS NULL ORDER BY t.starts_on DESC`, []string{"id", "term", "issuedOn", "publishedAt", "correctedOn"}, id)
	if err != nil {
		return nil, err
	}
	return map[string]any{"items": rows, "total": len(rows)}, nil
}

// portalCard is one published card of the guardian's own child; a draft card is 404.
func (s *Server) portalCard(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	h, err := c.loadCard(id)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	if h.status != "published" || h.supersededBy.Valid || !c.guardianOf(h.student) {
		return nil, c.NotFound()
	}
	return c.cardBody(id, h)
}
