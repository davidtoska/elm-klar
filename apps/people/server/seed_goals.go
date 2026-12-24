package main

import (
	"database/sql"
	"time"
)

var seedGoalTexts = []struct{ title, description, note string }{
	{"Cut the time to first review by a third", "Measured from the pull request to the first comment, median over a month.", "Down to 9 hours with the new rota."},
	{"Mentor a new colleague through the first quarter", "One talk a week and a shared list of first tasks.", "Six talks held; the list is half done."},
	{"Take the safety course and share it with the team", "Certificate in the documents, one hour with the team after.", "The course is booked."},
	{"Bring the monthly report to one page", "The readers asked for the three figures they act on.", "Finance and Sales have agreed on the figures."},
	{"Reach a customer satisfaction of 4.5", "Average of the quarterly survey.", "4.3 in the last survey."},
}

// seedGoals gives the ten named people of the demo teams and a sample of the others one to three
// goals each, with updates of the progress. The due dates lie around the seed's day.
func seedGoals(tx *sql.Tx, today string) error {
	day, err := time.Parse("2006-01-02", today)
	if err != nil {
		return err
	}
	rows, err := tx.Query(`SELECT id,COALESCE(manager_id,id) FROM employees WHERE status<>'terminated' AND hire_date<=? AND (id BETWEEN 10 AND 28 OR id%3=0) ORDER BY id`, day.AddDate(0, -2, 0).Format("2006-01-02"))
	if err != nil {
		return err
	}
	type person struct{ id, manager int64 }
	people := []person{}
	for rows.Next() {
		var p person
		if err := rows.Scan(&p.id, &p.manager); err != nil {
			rows.Close()
			return err
		}
		people = append(people, p)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return err
	}
	insert, err := tx.Prepare(`INSERT INTO goals(employee_id,title,description,status,progress,due_date) VALUES(?,?,?,?,?,?)`)
	if err != nil {
		return err
	}
	defer insert.Close()
	update, err := tx.Prepare(`INSERT INTO goal_updates(goal_id,progress,status,note,by_id,at) VALUES(?,?,?,?,?,?)`)
	if err != nil {
		return err
	}
	defer update.Close()
	at := func(days int) string { return day.AddDate(0, 0, days).Format("2006-01-02") + "T09:00:00Z" }
	for _, p := range people {
		count := 1 + int(p.id%3)
		if p.id == 20 { // Maja has one of each: in progress, not started, achieved
			count = 3
		}
		for n := 0; n < count; n++ {
			text := seedGoalTexts[(int(p.id)+n)%len(seedGoalTexts)]
			status, progress, due := "open", 20+int((p.id*7+int64(n)*30)%60), day.AddDate(0, 1+n, int(p.id%25))
			switch n {
			case 1:
				progress = 0
			case 2:
				status, progress, due = "achieved", 100, day.AddDate(0, -1, -int(p.id%20))
			}
			res, err := insert.Exec(p.id, text.title, text.description, status, progress, due.Format("2006-01-02"))
			if err != nil {
				return err
			}
			if progress == 0 {
				continue
			}
			id, _ := res.LastInsertId()
			if _, err := update.Exec(id, progress/2, "open", "", p.manager, at(-60-n)); err != nil {
				return err
			}
			if _, err := update.Exec(id, progress, status, text.note, p.id, at(-35-n)); err != nil {
				return err
			}
		}
	}
	return nil
}
