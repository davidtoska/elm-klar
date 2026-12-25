package main

import (
	"database/sql"
	"fmt"
	"math"
	"strings"
	"unicode/utf8"
)

// PUT /api/sections/{id}/scores (5.3): the changed cells of the gradebook grid in one body. All or
// nothing: every cell is checked before the first row is written, and a cell whose stored version
// differs from the one the client read answers 409 `conflict` with `current.cells`.

type scoreCellIn struct {
	StudentID    int64    `json:"studentId"`
	AssessmentID int64    `json:"assessmentId"`
	PointsX10    *float64 `json:"pointsX10"` // a number with a fraction is refused as a field problem, not as unreadable JSON
	Flag         string   `json:"flag"`
	Comment      string   `json:"comment"`
	Version      int64    `json:"version"`
}

type scoresIn struct {
	Cells []scoreCellIn `json:"cells"`
}

type storedScore struct {
	id      int64
	version int64
	points  sql.NullInt64
	flag    string
	comment string
}

var scoreFlags = []string{"none", "missing", "excused", "late"}

func (s storedScore) cell(student, assessment int64) map[string]any {
	cell := map[string]any{"studentId": student, "assessmentId": assessment, "version": s.version, "pointsX10": nil, "flag": s.flag, "comment": s.comment}
	if s.points.Valid {
		cell["pointsX10"] = s.points.Int64
	}
	return cell
}

func emptyScoreCell(student, assessment int64) map[string]any {
	return map[string]any{"studentId": student, "assessmentId": assessment, "version": 0, "pointsX10": nil, "flag": "none", "comment": ""}
}

func (c *Ctx) validateScores(in *scoresIn, d gbData, enrolled map[int64]bool) error {
	f := c.Fields()
	max := map[int64]int{}
	for _, a := range d.assessments {
		max[a.ID] = a.MaxX10
	}
	seen := map[[2]int64]bool{}
	for i, cell := range in.Cells {
		key := fmt.Sprintf("cells.%d.", i)
		m, known := max[cell.AssessmentID]
		if !known {
			f.Add(key+"assessmentId", "This assessment is not in the section.", "Vurderingen hører ikke til denne undervisningsgruppen.")
		}
		if !enrolled[cell.StudentID] {
			f.Add(key+"studentId", "This student is not enrolled in the section.", "Eleven er ikke meldt på i denne undervisningsgruppen.")
		}
		pair := [2]int64{cell.StudentID, cell.AssessmentID}
		if seen[pair] {
			f.Add(key+"studentId", "This cell is sent twice.", "Denne cellen er sendt to ganger.")
		}
		seen[pair] = true
		valid := false
		for _, fl := range scoreFlags {
			valid = valid || fl == cell.Flag
		}
		if !valid {
			f.Add(key+"flag", "Unknown flag.", "Ukjent merke.")
		}
		if utf8.RuneCountInString(cell.Comment) > 500 {
			f.Add(key+"comment", "At most 500 characters.", "Høyst 500 tegn.")
		}
		if cell.PointsX10 != nil {
			p := *cell.PointsX10
			switch {
			case p != math.Round(p):
				f.Add(key+"pointsX10", "Scores have at most one decimal.", "Poeng har høyst ett desimal.")
			case p < 0:
				f.Add(key+"pointsX10", "A score cannot be negative.", "Poeng kan ikke være negative.")
			case known && int(p) > m:
				f.Add(key+"pointsX10", fmt.Sprintf("The score is over the maximum of %s.", tenths(m)), fmt.Sprintf("Poengene er over maksimum %s.", tenths(m)))
			}
			if cell.Flag == "missing" || cell.Flag == "excused" {
				f.Add(key+"flag", "A missing or excused score has no points.", "Manglende eller fritatt vurdering har ingen poeng.")
			}
		}
	}
	return f.Err()
}

func tenths(x10 int) string {
	if x10%10 == 0 {
		return fmt.Sprint(x10 / 10)
	}
	return fmt.Sprintf("%d.%d", x10/10, x10%10)
}

func (s *Server) scoresPut(c *Ctx) (any, error) {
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
	if err = c.gradebookAccess(id, "gradebook.write"); err != nil {
		return nil, err
	}
	var in scoresIn
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	if len(in.Cells) == 0 {
		return nil, c.Invalid("cells", "Send at least one cell.", "Send minst én celle.")
	}
	if len(in.Cells) > 5000 {
		return nil, c.Invalid("cells", "At most 5000 cells in one save.", "Høyst 5000 celler i én lagring.")
	}
	for i := range in.Cells {
		if in.Cells[i].Flag == "" {
			in.Cells[i].Flag = "none"
		}
	}
	d, err := loadGbStructure(c.DB, id)
	if err != nil {
		return nil, err
	}
	students, err := loadGbStudents(c.DB, id)
	if err != nil {
		return nil, err
	}
	enrolled := map[int64]bool{}
	for _, st := range students {
		enrolled[st.id] = true
	}
	if err = c.validateScores(&in, d, enrolled); err != nil {
		return nil, err
	}
	if reason := g.lockedReason(); reason != "" {
		return nil, c.Fail(409, reason, "Grades are submitted: scores can no longer change.", "Karakterene er levert: poeng kan ikke endres.")
	}
	stored := map[[2]int64]storedScore{}
	rows, err := c.DB.Query(`SELECT sc.id,sc.version,sc.assessment_id,sc.student_id,sc.points_x10,sc.flag,sc.comment
		FROM scores sc JOIN assessments a ON a.id=sc.assessment_id WHERE a.section_id=?`, id)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var st storedScore
		var aid, sid int64
		if err = rows.Scan(&st.id, &st.version, &aid, &sid, &st.points, &st.flag, &st.comment); err != nil {
			rows.Close()
			return nil, err
		}
		stored[[2]int64{sid, aid}] = st
	}
	rows.Close()
	conflicts := []map[string]any{}
	for _, cell := range in.Cells {
		st, ok := stored[[2]int64{cell.StudentID, cell.AssessmentID}]
		switch {
		case ok && st.version != cell.Version:
			conflicts = append(conflicts, st.cell(cell.StudentID, cell.AssessmentID))
		case !ok && cell.Version != 0:
			conflicts = append(conflicts, emptyScoreCell(cell.StudentID, cell.AssessmentID))
		}
	}
	if len(conflicts) > 0 {
		return nil, conflictOf(c, "gradebook", map[string]any{"cells": conflicts})
	}
	written := 0
	for _, cell := range in.Cells {
		var points any
		if cell.PointsX10 != nil {
			points = int64(*cell.PointsX10)
		}
		comment := strings.TrimSpace(cell.Comment)
		st, ok := stored[[2]int64{cell.StudentID, cell.AssessmentID}]
		if ok {
			if _, err = c.DB.Exec(`UPDATE scores SET points_x10=?,flag=?,comment=?,version=version+1 WHERE id=?`, points, cell.Flag, comment, st.id); err != nil {
				return nil, err
			}
		} else if points != nil || cell.Flag != "none" || comment != "" {
			if _, err = c.DB.Exec(`INSERT INTO scores(assessment_id,student_id,points_x10,flag,comment) VALUES(?,?,?,?,?)`,
				cell.AssessmentID, cell.StudentID, points, cell.Flag, comment); err != nil {
				return nil, err
			}
		} else {
			continue
		}
		written++
	}
	if err = c.Audit("gradebook.scores", "section", id, "Scores of "+g.name+": "+plural(written, "cell", "cells")+" saved", map[string]any{"cells": written}); err != nil {
		return nil, err
	}
	return c.buildGradebook(id)
}
