package main

import (
	"database/sql"
	"fmt"
	"strings"
	"time"
	"unicode/utf8"
)

// PUT /api/sections/{id}/gradebook/setup: the categories and assessments of a section in one body.
// A row with an id is changed (its version must match), a row without one is added, a row that is
// left out is deleted. An assessment names its category by position in the categories array.

type categoryIn struct {
	ID         int64  `json:"id"`
	Version    int64  `json:"version"`
	Name       string `json:"name"`
	Weight     int    `json:"weight"`
	DropLowest int    `json:"dropLowest"`
}

type assessmentIn struct {
	ID           int64  `json:"id"`
	Version      int64  `json:"version"`
	Title        string `json:"title"`
	Category     int    `json:"category"`
	MaxPointsX10 int    `json:"maxPointsX10"`
	DueOn        string `json:"dueOn"`
	Counts       bool   `json:"counts"`
	Published    bool   `json:"published"`
}

type setupIn struct {
	Categories    []categoryIn   `json:"categories"`
	Assessments   []assessmentIn `json:"assessments"`
	ConfirmDelete bool           `json:"confirmDelete"`
}

const maxAssessmentsPerCategory = 50

func (c *Ctx) validateSetup(in *setupIn) error {
	f := c.Fields()
	sum := 0
	for i, k := range in.Categories {
		key := fmt.Sprintf("categories.%d.", i)
		if strings.TrimSpace(k.Name) == "" {
			f.Add(key+"name", "Give the category a name.", "Gi kategorien et navn.")
		} else if utf8.RuneCountInString(k.Name) > 60 {
			f.Add(key+"name", "At most 60 characters.", "Høyst 60 tegn.")
		}
		if k.Weight < 0 || k.Weight > 100 {
			f.Add(key+"weight", "The weight is 0 to 100 percent.", "Vekten er 0 til 100 prosent.")
		}
		if k.DropLowest < 0 || k.DropLowest > 9 {
			f.Add(key+"dropLowest", "Drop 0 to 9 assessments.", "Fjern 0 til 9 vurderinger.")
		}
		sum += k.Weight
	}
	if len(in.Categories) > 0 && sum != 100 {
		f.Add("categories", fmt.Sprintf("The weights add up to %d percent; they must add up to 100.", sum),
			fmt.Sprintf("Vektene blir til sammen %d prosent; de må bli 100.", sum))
	}
	per := map[int]int{}
	for i, a := range in.Assessments {
		key := fmt.Sprintf("assessments.%d.", i)
		if strings.TrimSpace(a.Title) == "" {
			f.Add(key+"title", "Give the assessment a title.", "Gi vurderingen en tittel.")
		} else if utf8.RuneCountInString(a.Title) > 80 {
			f.Add(key+"title", "At most 80 characters.", "Høyst 80 tegn.")
		}
		if a.Category < 0 || a.Category >= len(in.Categories) {
			f.Add(key+"category", "Choose a category.", "Velg en kategori.")
		} else {
			per[a.Category]++
			if per[a.Category] == maxAssessmentsPerCategory+1 {
				f.Add(key+"category", "A category holds at most 50 assessments.", "En kategori har høyst 50 vurderinger.")
			}
		}
		if a.MaxPointsX10 < 10 || a.MaxPointsX10 > 2000 {
			f.Add(key+"maxPointsX10", "The maximum is 1 to 200 points.", "Maksimum er 1 til 200 poeng.")
		}
		if a.DueOn != "" {
			if _, err := time.Parse("2006-01-02", a.DueOn); err != nil {
				f.Add(key+"dueOn", "Use a date as 2026-12-14.", "Bruk en dato som 2026-12-14.")
			}
		}
	}
	return f.Err()
}

func (s *Server) gradebookSetup(c *Ctx) (any, error) {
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
	var in setupIn
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	if err = c.validateSetup(&in); err != nil {
		return nil, err
	}
	if reason := g.lockedReason(); reason != "" {
		return nil, c.Fail(409, reason, "Grades are submitted: the setup can no longer change.", "Karakterene er levert: oppsettet kan ikke endres.")
	}
	// every row that carries an id must be the section's own and at its version
	stored, err := loadGbStructure(c.DB, id)
	if err != nil {
		return nil, err
	}
	current := func() any { out, _ := c.buildGradebook(id); return out }
	catVersion, assVersion := map[int64]int64{}, map[int64]int64{}
	for _, r := range stored.catRows {
		catVersion[r["id"].(int64)] = r["version"].(int64)
	}
	for _, r := range stored.assRows {
		assVersion[r["id"].(int64)] = r["version"].(int64)
	}
	keepCat, keepAss := map[int64]bool{}, map[int64]bool{}
	f := c.Fields()
	for i, k := range in.Categories {
		if k.ID == 0 {
			continue
		}
		v, ok := catVersion[k.ID]
		if !ok {
			f.Add(fmt.Sprintf("categories.%d.name", i), "This category is not in the section.", "Kategorien hører ikke til denne undervisningsgruppen.")
		} else if v != k.Version {
			return nil, conflictOf(c, "gradebook", current())
		}
		keepCat[k.ID] = true
	}
	for i, a := range in.Assessments {
		if a.ID == 0 {
			continue
		}
		v, ok := assVersion[a.ID]
		if !ok {
			f.Add(fmt.Sprintf("assessments.%d.title", i), "This assessment is not in the section.", "Vurderingen hører ikke til denne undervisningsgruppen.")
		} else if v != a.Version {
			return nil, conflictOf(c, "gradebook", current())
		}
		keepAss[a.ID] = true
	}
	if err = f.Err(); err != nil {
		return nil, err
	}
	// assessments that are left out, with their scores
	var drop []int64
	scores := 0
	for aid := range assVersion {
		if keepAss[aid] {
			continue
		}
		drop = append(drop, aid)
		var n int
		if err = c.DB.QueryRow(`SELECT count(*) FROM scores WHERE assessment_id=? AND (points_x10 IS NOT NULL OR flag<>'none')`, aid).Scan(&n); err != nil {
			return nil, err
		}
		scores += n
	}
	if scores > 0 && !in.ConfirmDelete {
		return nil, c.Fail(409, "hasScores", fmt.Sprintf("%d scores would be deleted with the assessments you removed. Confirm to delete them.", scores),
			fmt.Sprintf("%d poeng slettes sammen med vurderingene du fjernet. Bekreft for å slette dem.", scores))
	}
	for _, aid := range drop {
		if _, err = c.DB.Exec(`DELETE FROM assessments WHERE id=?`, aid); err != nil {
			return nil, err
		}
	}
	for cid := range catVersion {
		if !keepCat[cid] {
			if _, err = c.DB.Exec(`DELETE FROM grade_categories WHERE id=?`, cid); err != nil {
				return nil, err
			}
		}
	}
	ids := make([]int64, len(in.Categories))
	for i, k := range in.Categories {
		if k.ID == 0 {
			res, err := c.DB.Exec(`INSERT INTO grade_categories(section_id,name,weight,drop_lowest,position) VALUES(?,?,?,?,?)`,
				id, strings.TrimSpace(k.Name), k.Weight, k.DropLowest, i+1)
			if err != nil {
				return nil, err
			}
			ids[i], _ = res.LastInsertId()
			continue
		}
		ids[i] = k.ID
		if _, err = c.DB.Exec(`UPDATE grade_categories SET name=?,weight=?,drop_lowest=?,position=?,version=version+1 WHERE id=?`,
			strings.TrimSpace(k.Name), k.Weight, k.DropLowest, i+1, k.ID); err != nil {
			return nil, err
		}
	}
	for i, a := range in.Assessments {
		var due any
		if a.DueOn != "" {
			due = a.DueOn
		}
		if a.ID == 0 {
			_, err = c.DB.Exec(`INSERT INTO assessments(section_id,category_id,title,max_points_x10,due_on,counts,published,position) VALUES(?,?,?,?,?,?,?,?)`,
				id, ids[a.Category], strings.TrimSpace(a.Title), a.MaxPointsX10, due, a.Counts, a.Published, i+1)
		} else {
			_, err = c.DB.Exec(`UPDATE assessments SET category_id=?,title=?,max_points_x10=?,due_on=?,counts=?,published=?,position=?,version=version+1 WHERE id=?`,
				ids[a.Category], strings.TrimSpace(a.Title), a.MaxPointsX10, due, a.Counts, a.Published, i+1, a.ID)
		}
		if err != nil {
			return nil, err
		}
	}
	summary := fmt.Sprintf("Gradebook setup of %s: %d categories, %d assessments", g.name, len(in.Categories), len(in.Assessments))
	if err = c.Audit("gradebook.setup", "section", id, summary, map[string]any{"deletedScores": scores}); err != nil {
		return nil, err
	}
	return c.buildGradebook(id)
}
