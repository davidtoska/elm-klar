package main

import "math/rand/v2"

// The final marks of the seeded term in grading: a section that is with the office has a mark for every
// student, as the submit of a real section requires.

// shortBook is the number of assessments of a section that only needs its marks explained.
const shortBook = 2

// shortGradebooks gives the approved and submitted sections of the small seed that have no gradebook a quiz
// and a test, so their marks have figures behind them. It draws from its own random source: the
// rest of the seed stays as it was.
func (sd *seeder) shortGradebooks(term int64, have map[int64]bool, ability map[int64]int) {
	if sd.err != nil {
		return
	}
	set := map[int64]bool{}
	ids := sd.officeSections(term)
	for _, id := range ids {
		if !have[id] {
			set[id] = true
		}
	}
	students := sd.enrolledStudents(set)
	rest := sd.rng
	sd.rng = rand.New(rand.NewPCG(20260101, 11))
	for _, id := range ids {
		if set[id] && len(students[id]) > 0 {
			sd.gradebookWith(id, students[id], ability, shortBook)
		}
	}
	sd.rng = rest
}

// officeSections are the sections of a term whose grades are submitted or approved.
func (sd *seeder) officeSections(term int64) []int64 {
	if sd.err != nil {
		return nil
	}
	rows, err := sd.tx.Query(`SELECT id FROM sections WHERE term_id=? AND grade_status IN ('submitted','approved') ORDER BY id`, term)
	if err != nil {
		sd.err = err
		return nil
	}
	defer rows.Close()
	var ids []int64
	for rows.Next() {
		var id int64
		if sd.err = rows.Scan(&id); sd.err != nil {
			return nil
		}
		ids = append(ids, id)
	}
	sd.err = rows.Err()
	return ids
}

// finalMarks stores the suggestion as the final mark of every student in the sections that are with the office.
func (sd *seeder) finalMarks(term int64) {
	ids := sd.officeSections(term)
	if sd.err != nil {
		return
	}
	scale, today := loadScale(sd.tx), schoolDate(sd.today)
	for _, id := range ids {
		if sd.err = sd.finalMarksOf(id, scale, today); sd.err != nil {
			return
		}
	}
}

func (sd *seeder) finalMarksOf(section int64, scale gradeScale, today string) error {
	d, err := loadGbStructure(sd.tx, section)
	if err != nil {
		return err
	}
	list, err := loadGbStudents(sd.tx, section)
	if err != nil {
		return err
	}
	students := map[int64]*gbStudent{}
	for _, s := range list {
		students[s.id] = s
	}
	rows, err := loadFinalRows(sd.tx, section)
	if err != nil {
		return err
	}
	away, err := loadFinalAbsence(sd.tx, section, today)
	if err != nil {
		return err
	}
	for _, r := range rows {
		f := figuresOf(d, scale, students, r, away)
		mark, reason := f.suggestion, any(nil)
		if mark == "" { // every score is excused: the teacher sets the mark
			mark, reason = "3", "Assessed in conversation: no score counts."
		}
		sd.exec(`UPDATE enrollments SET final_mark=?,final_percent_bp=?,final_override_reason=? WHERE id=?`, mark, f.percentBp, reason, r.enrollment)
	}
	return sd.err
}
