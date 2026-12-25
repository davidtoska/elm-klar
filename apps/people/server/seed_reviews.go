package main

import (
	"fmt"
)

// competencies are the five rows of every review form (plan 3.1).
var competencies = []string{"delivery", "collaboration", "craft", "ownership", "leadership"}

// competencyNames are the words of the form for them, English and Norwegian.
var competencyNames = [][2]string{{"Delivery", "Levering"}, {"Collaboration", "Samarbeid"}, {"Craft", "Håndverk"}, {"Ownership", "Eierskap"}, {"Leadership", "Lederskap"}}

type seedCycle struct {
	name, from, to, selfDue, managerDue, calibrationDue, status string
}

// seedReviews makes the review cycles of the demo company: three closed, "H2 2026" in
// calibration with every manager form submitted and the proposed rating filled, and
// "2027 goals check-in" in its self phase (Maja has a draft self form). Everything is
// SQL over the employees, so the full seed takes a moment, not a loop.
func seedReviews(tx *seedTx, today string) error {
	cycles := []seedCycle{
		{"H1 2025", "2025-01-01", "2025-06-30", "2025-07-15", "2025-07-31", "2025-08-15", "closed"},
		{"H2 2025", "2025-07-01", "2025-12-31", "2026-01-15", "2026-01-31", "2026-02-15", "closed"},
		{"H1 2026", "2026-01-01", "2026-06-30", "2026-07-15", "2026-07-31", "2026-08-15", "closed"},
		{"H2 2026", "2026-07-01", "2026-12-31", "2026-11-15", "2026-11-30", "2026-12-10", "calibration"},
		{"2027 goals check-in", "2027-01-01", "2027-06-30", "2026-12-15", "2026-12-31", "2027-01-15", "self"},
	}
	at := today + "T09:00:00Z"
	for i, c := range cycles {
		id := i + 1
		if _, err := tx.Exec(`INSERT INTO review_cycles(id,name,period_from,period_to,self_due,manager_due,calibration_due,audience,status) VALUES(?,?,?,?,?,?,?,'',?)`,
			id, c.name, c.from, c.to, c.selfDue, c.managerDue, c.calibrationDue, c.status); err != nil {
			return err
		}
		// who took part: not terminated, hired before the period began (the newest cycle: before today)
		bound := c.from
		if c.status == "self" {
			bound = today
		}
		who := fmt.Sprintf(`e.status<>'terminated' AND e.hire_date<'%s'`, bound)
		selfStatus, managerStatus := "'submitted'", "'submitted'"
		switch c.status {
		case "calibration":
			selfStatus = "CASE WHEN e.id%10=0 THEN 'draft' ELSE 'submitted' END"
		case "self":
			selfStatus = "CASE WHEN e.id=20 THEN 'draft' WHEN e.id%9=0 THEN 'submitted' ELSE 'not_started' END"
			managerStatus = "'not_started'"
		}
		overall := fmt.Sprintf("(1+((e.id*7+%d)%%5))", id)
		submittedAt := "'" + at + "'"
		if _, err := tx.Exec(`INSERT INTO review_forms(cycle_id,employee_id,kind,author_id,status,overall,summary,strengths,growth,submitted_at)
			SELECT ?,e.id,'self',e.id,`+selfStatus+`,
				CASE WHEN `+selfStatus+`='not_started' THEN 0 ELSE `+overall+` END,
				CASE WHEN `+selfStatus+`='not_started' THEN '' ELSE 'I delivered what I planned and asked for help early.' END,
				CASE WHEN `+selfStatus+`='submitted' THEN 'Steady delivery and good teamwork.' ELSE '' END,
				CASE WHEN `+selfStatus+`='submitted' THEN 'Plan larger pieces of work further ahead.' ELSE '' END,
				CASE WHEN `+selfStatus+`='submitted' THEN `+submittedAt+` ELSE '' END
			FROM employees e WHERE `+who, id); err != nil {
			return err
		}
		if _, err := tx.Exec(`INSERT INTO review_forms(cycle_id,employee_id,kind,author_id,status,overall,summary,strengths,growth,submitted_at)
			SELECT ?,e.id,'manager',e.manager_id,`+managerStatus+`,
				CASE WHEN `+managerStatus+`='not_started' THEN 0 ELSE `+overall+` END,
				CASE WHEN `+managerStatus+`='not_started' THEN '' ELSE 'Reliable delivery and good collaboration across the team.' END,
				CASE WHEN `+managerStatus+`='submitted' THEN 'Clear communication and quality.' ELSE '' END,
				CASE WHEN `+managerStatus+`='submitted' THEN 'Take on larger topics and share progress earlier.' ELSE '' END,
				CASE WHEN `+managerStatus+`='submitted' THEN `+submittedAt+` ELSE '' END
			FROM employees e WHERE e.manager_id IS NOT NULL AND `+who, id); err != nil {
			return err
		}
		if c.status != "self" {
			shared := ""
			if c.status == "closed" {
				shared = at
			}
			if _, err := tx.Exec(`INSERT INTO review_results(cycle_id,employee_id,department_id,manager_id,proposed,final,shared_at,acknowledged_at)
				SELECT f.cycle_id,e.id,e.department_id,COALESCE(e.manager_id,0),f.overall,?,?,?
				FROM review_forms f JOIN employees e ON e.id=f.employee_id WHERE f.cycle_id=? AND f.kind='manager'`,
				0, shared, "", id); err != nil {
				return err
			}
			if c.status == "closed" {
				if _, err := tx.Exec(`UPDATE review_results SET final=proposed, acknowledged_at=CASE WHEN employee_id%3=0 THEN ? ELSE '' END WHERE cycle_id=?`, at, id); err != nil {
					return err
				}
			}
		}
		// ratings for the two newest cycles that have submitted forms
		if id == 3 || id == 4 {
			if _, err := tx.Exec(`INSERT INTO review_ratings(form_id,competency,rating,comment)
				SELECT f.id,c.k,1+((f.id+c.n)%5),'' FROM review_forms f
				JOIN (SELECT 'delivery' k,0 n UNION ALL SELECT 'collaboration',1 UNION ALL SELECT 'craft',2 UNION ALL SELECT 'ownership',3 UNION ALL SELECT 'leadership',4) c
				WHERE f.cycle_id=? AND f.status='submitted'`, id); err != nil {
				return err
			}
		}
	}
	return nil
}
