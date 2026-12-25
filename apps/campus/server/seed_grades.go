package main

import "fmt"

// The seeded gradebooks (3.4, F8, F9): the grade scale, then categories, assessments and scores for
// the sections of the term that is in grading. The small seed fills eight sections: Ingrid
// Solberg's, English 9-2 and Yusuf Farah's; the full seed fills every section of the term.

type seedCat struct {
	name   string
	single string
	weight int
	drop   int
	max    int // tenths of a point
}

var seedCats3 = []seedCat{{"Homework", "Homework", 20, 1, 200}, {"Quizzes", "Quiz", 20, 0, 100}, {"Tests", "Test", 60, 0, 600}}
var seedCats4 = []seedCat{{"Homework", "Homework", 15, 1, 200}, {"Quizzes", "Quiz", 15, 0, 100}, {"Project", "Project", 20, 0, 500}, {"Tests", "Test", 50, 0, 600}}

func (sd *seeder) gradeScale() {
	scale := sd.exec(`INSERT INTO grade_scales(name,pass_mark) VALUES('Norwegian 1-6','2')`)
	for _, b := range defaultBands {
		sd.exec(`INSERT INTO grade_bands(scale_id,mark,min_bp) VALUES(?,?,?)`, scale, b.Mark, b.MinBp)
	}
	sd.exec(`UPDATE school_settings SET grade_scale_id=? WHERE id=1`, scale)
}

func (sd *seeder) gradebooks() {
	if sd.err != nil {
		return
	}
	sd.gradeScale()
	var term int64
	for _, t := range sd.terms {
		if t.latest && t.status == "grading" {
			term = t.id
		}
	}
	if term == 0 {
		return
	}
	var sections []int64
	if sd.size == smallSeed {
		rows, err := sd.tx.Query(`SELECT id FROM (
			SELECT s.id,0 AS pri FROM sections s JOIN section_teachers t ON t.section_id=s.id JOIN staff f ON f.id=t.staff_id
				WHERE s.term_id=? AND f.first_name='Ingrid' AND f.last_name='Solberg'
			UNION SELECT s.id,1 FROM sections s WHERE s.term_id=? AND s.name='English 9-2'
			UNION SELECT e.section_id,2 FROM enrollments e JOIN sections s ON s.id=e.section_id WHERE s.term_id=? AND e.status='enrolled'
				AND e.student_id=(SELECT id FROM students WHERE number='S-20006')) GROUP BY id ORDER BY min(pri),id LIMIT 8`, term, term, term)
		if err != nil {
			sd.err = err
			return
		}
		for rows.Next() {
			var id int64
			if err = rows.Scan(&id); err != nil {
				rows.Close()
				sd.err = err
				return
			}
			sections = append(sections, id)
		}
		rows.Close()
	} else {
		rows, err := sd.tx.Query(`SELECT id FROM sections WHERE term_id=? ORDER BY id`, term)
		if err != nil {
			sd.err = err
			return
		}
		for rows.Next() {
			var id int64
			if err = rows.Scan(&id); err != nil {
				rows.Close()
				sd.err = err
				return
			}
			sections = append(sections, id)
		}
		rows.Close()
	}
	set := map[int64]bool{}
	for _, id := range sections {
		set[id] = true
	}
	students := sd.enrolledStudents(set)
	ability := map[int64]int{}
	for _, id := range sections {
		sd.gradebookOf(id, students[id], ability)
	}
	if sd.size == smallSeed {
		sd.shortGradebooks(term, set, ability)
	}
	// F9: the grade status of three named sections
	sd.exec(`UPDATE sections SET grade_status='open', grade_note='' WHERE term_id=? AND name='Mathematics 10-2'`, term)
	sd.exec(`UPDATE sections SET grade_status='returned', grade_note='Two students have no mark for the lab report' WHERE term_id=? AND name='Physics 11-1'`, term)
	sd.exec(`UPDATE sections SET grade_status='submitted', grade_note='' WHERE term_id=? AND name='English 9-2'`, term)
	sd.finalMarks(term)
}

func (sd *seeder) gradebookOf(section int64, students []int64, ability map[int64]int) {
	n := 6
	if sd.size != smallSeed {
		n = 6 + sd.rng.IntN(5)
	}
	sd.gradebookWith(section, students, ability, n)
}

// gradebookWith writes the categories, n assessments and their scores of one section.
func (sd *seeder) gradebookWith(section int64, students []int64, ability map[int64]int, n int) {
	var name string
	if sd.err != nil {
		return
	}
	if sd.tx.QueryRow(`SELECT name FROM sections WHERE id=?`, section).Scan(&name) != nil {
		return
	}
	cats := seedCats3
	if sd.size != smallSeed && section%3 == 0 {
		cats = seedCats4
	}
	pattern := make([]int, n)
	for i := range pattern {
		pattern[i] = i % len(cats)
	}
	if n == shortBook {
		pattern = []int{1, 2} // a quiz and a test
	}
	if name == "Mathematics 10-2" { // F8: four tests, the last one not yet scored
		n = 6
		pattern = []int{0, 1, 2, 2, 2, 2}
	}
	ids := make([]int64, len(cats))
	for i, k := range cats {
		ids[i] = sd.exec(`INSERT INTO grade_categories(section_id,name,weight,drop_lowest,position) VALUES(?,?,?,?,?)`, section, k.name, k.weight, k.drop, i+1)
	}
	counts := make([]int, len(cats))
	for i := 0; i < n; i++ {
		cat := pattern[i]
		counts[cat]++
		title := fmt.Sprintf("%s %d", cats[cat].single, counts[cat])
		last := name == "Mathematics 10-2" && title == "Test 4"
		published := 1
		if last {
			published = 0
		}
		due := day(sd.today.AddDate(0, 0, -7*(n-i)))
		aid := sd.exec(`INSERT INTO assessments(section_id,category_id,title,max_points_x10,due_on,counts,published,position) VALUES(?,?,?,?,?,1,?,?)`,
			section, ids[cat], title, cats[cat].max, due, published, i+1)
		if last {
			continue
		}
		top := cats[cat].max
		for _, st := range students {
			a, ok := ability[st]
			if !ok {
				a = 45 + sd.rng.IntN(50)
				ability[st] = a
			}
			roll := sd.rng.IntN(100)
			switch {
			case roll < 2:
				sd.exec(`INSERT INTO scores(assessment_id,student_id,points_x10,flag) VALUES(?,?,NULL,'missing')`, aid, st)
			case roll < 3:
				sd.exec(`INSERT INTO scores(assessment_id,student_id,points_x10,flag) VALUES(?,?,NULL,'excused')`, aid, st)
			default:
				pct := a + sd.rng.IntN(25) - 12
				pct = min(100, max(0, pct))
				pts := (pct*top + 50) / 100
				flag := "none"
				if sd.rng.IntN(100) < 4 {
					flag = "late"
				}
				sd.exec(`INSERT INTO scores(assessment_id,student_id,points_x10,flag) VALUES(?,?,?,?)`, aid, st, pts, flag)
			}
		}
	}
}
