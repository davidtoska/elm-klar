package main

import (
	"database/sql"
	"fmt"
	"strings"
)

// Calibration (plan screen 21, S20): while a cycle is in `calibration` the people with
// `reviews.manage` settle the final rating, the potential and a note of each person of one
// department. A save carries every changed row and is all or nothing.

type calibrationRow struct {
	EmployeeID   int64  `json:"employeeId"`
	Name         string `json:"name"`
	Level        int    `json:"level"`
	TenureMonths int    `json:"tenureMonths"`
	ManagerID    int64  `json:"managerId"`
	ManagerName  string `json:"managerName"`
	Proposed     int    `json:"proposed"`
	Final        int    `json:"final"`
	Potential    string `json:"potential"`
	Note         string `json:"note"`
	Version      int    `json:"version"`
}

type calibrationDepartment struct {
	ID    int64  `json:"id"`
	Name  string `json:"name"`
	Count int    `json:"count"`
}

// calibrationRows reads the rows of one department (0: of the whole cycle, for a check).
// A person nobody has rated finally yet shows the manager's proposal.
func calibrationRows(db DB, cycle int64, department int64, today string, only []int64) ([]calibrationRow, error) {
	query := `SELECT r.employee_id,e.first_name||' '||e.last_name,e.level,e.hire_date,r.manager_id,
			COALESCE(m.first_name||' '||m.last_name,''),r.proposed,CASE WHEN r.final=0 THEN r.proposed ELSE r.final END,r.potential,r.note,r.version
		FROM review_results r JOIN employees e ON e.id=r.employee_id LEFT JOIN employees m ON m.id=r.manager_id
		WHERE r.cycle_id=?`
	args := []any{cycle}
	if department != 0 {
		query += ` AND r.department_id=?`
		args = append(args, department)
	}
	if len(only) > 0 {
		marks := strings.TrimSuffix(strings.Repeat("?,", len(only)), ",")
		query += ` AND r.employee_id IN (` + marks + `)`
		for _, id := range only {
			args = append(args, id)
		}
	}
	query += ` ORDER BY e.last_name COLLATE NOCASE,e.first_name COLLATE NOCASE,e.id`
	rows, err := db.Query(query, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []calibrationRow{}
	for rows.Next() {
		var r calibrationRow
		var hired string
		if err := rows.Scan(&r.EmployeeID, &r.Name, &r.Level, &hired, &r.ManagerID, &r.ManagerName, &r.Proposed, &r.Final, &r.Potential, &r.Note, &r.Version); err != nil {
			return nil, err
		}
		r.TenureMonths = monthsBetween(hired, today)
		out = append(out, r)
	}
	return out, rows.Err()
}

func monthsBetween(from, to string) int {
	a, ok1 := parseDate(from)
	b, ok2 := parseDate(to)
	if !ok1 || !ok2 || b.Before(a) {
		return 0
	}
	m := (b.Year()-a.Year())*12 + int(b.Month()) - int(a.Month())
	if b.Day() < a.Day() {
		m--
	}
	if m < 0 {
		m = 0
	}
	return m
}

func (s *Server) calibrationCycle(q *req, db DB) (*cycle, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	return loadCycle(db, id)
}

func (s *Server) getCalibration(q *req, db DB) (any, error) {
	c, err := s.calibrationCycle(q, db)
	if err != nil {
		return nil, err
	}
	rows, err := db.Query(`SELECT d.id,d.name,COUNT(*) FROM review_results r JOIN departments d ON d.id=r.department_id
		WHERE r.cycle_id=? GROUP BY d.id ORDER BY d.name COLLATE NOCASE`, c.ID)
	if err != nil {
		return nil, err
	}
	departments := []calibrationDepartment{}
	for rows.Next() {
		var d calibrationDepartment
		if err := rows.Scan(&d.ID, &d.Name, &d.Count); err != nil {
			rows.Close()
			return nil, err
		}
		departments = append(departments, d)
	}
	rows.Close()
	var selected int64
	if v := q.param("department"); v != "" {
		if _, err := fmt.Sscan(v, &selected); err != nil {
			return nil, fieldErrors(map[string]string{"department": q.say("The department must be a number.", "Avdelingen må være et tall.")})
		}
	}
	if selected == 0 && len(departments) > 0 {
		selected = departments[0].ID
	}
	list, err := calibrationRows(db, c.ID, selected, q.today(), nil)
	if err != nil {
		return nil, err
	}
	if selected == 0 {
		list = []calibrationRow{}
	}
	return map[string]any{
		"cycle":       map[string]any{"id": c.ID, "name": c.Name, "status": c.Status, "version": c.Version},
		"departments": departments,
		"department":  selected,
		"rows":        list,
		"editable":    c.Status == "calibration",
	}, nil
}

type calibrationInput struct {
	Rows []struct {
		EmployeeID int64  `json:"employeeId"`
		Final      int    `json:"final"`
		Potential  string `json:"potential"`
		Note       string `json:"note"`
		Version    int    `json:"version"`
	} `json:"rows"`
}

func (s *Server) putCalibration(q *req, db DB) (any, error) {
	c, err := s.calibrationCycle(q, db)
	if err != nil {
		return nil, err
	}
	var in calibrationInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	if c.Status != "calibration" {
		return nil, httpErr(409, "wrongPhase", q.say("Ratings can be calibrated only while the cycle is in calibration.", "Vurderinger kan bare kalibreres mens syklusen er i kalibrering."))
	}
	if len(in.Rows) == 0 {
		return nil, fieldErrors(map[string]string{"rows": q.say("Nothing to save.", "Ingenting å lagre.")})
	}
	problems := map[string]string{}
	seen := map[int64]bool{}
	for i, r := range in.Rows {
		key := func(f string) string { return fmt.Sprintf("rows.%d.%s", i, f) }
		if r.Final < 1 || r.Final > 5 {
			problems[key("final")] = q.say("Choose a rating from 1 to 5.", "Velg en vurdering fra 1 til 5.")
		}
		switch r.Potential {
		case "", "low", "medium", "high":
		default:
			problems[key("potential")] = q.say("Choose low, medium or high.", "Velg lav, middels eller høy.")
		}
		if len([]rune(strings.TrimSpace(r.Note))) > 500 {
			problems[key("note")] = q.say("The note can have at most 500 characters.", "Notatet kan ha høyst 500 tegn.")
		}
		if seen[r.EmployeeID] {
			problems[key("employeeId")] = q.say("This person is in the list twice.", "Personen står to ganger i listen.")
		}
		seen[r.EmployeeID] = true
	}
	if len(problems) > 0 {
		return nil, fieldErrors(problems)
	}
	// every row must be current before any is written
	stale := map[string]string{}
	var staleIDs []int64
	for i, r := range in.Rows {
		var version, final, proposed int
		err := db.QueryRow(`SELECT version,final,proposed FROM review_results WHERE cycle_id=? AND employee_id=?`, c.ID, r.EmployeeID).Scan(&version, &final, &proposed)
		if err == sql.ErrNoRows {
			return nil, fieldErrors(map[string]string{fmt.Sprintf("rows.%d.employeeId", i): q.say("This person is not in the cycle.", "Personen er ikke med i syklusen.")})
		}
		if err != nil {
			return nil, err
		}
		if version != r.Version {
			if final == 0 {
				final = proposed
			}
			stale[fmt.Sprintf("rows.%d.final", i)] = fmt.Sprintf(q.say("Someone else changed this row. The rating is now %d.", "Noen andre har endret raden. Vurderingen er nå %d."), final)
			stale[fmt.Sprintf("rows.%d.version", i)] = fmt.Sprint(version)
			staleIDs = append(staleIDs, r.EmployeeID)
		}
	}
	if len(stale) > 0 {
		current, err := calibrationRows(db, c.ID, 0, q.today(), staleIDs)
		if err != nil {
			return nil, err
		}
		e := httpErr(409, "conflict", q.say("Some rows were changed by someone else. Nothing was saved.", "Noen rader er endret av andre. Ingenting ble lagret."))
		e.Fields = stale
		e.Current = map[string]any{"rows": current}
		return nil, e
	}
	now := s.stamp()
	ids := []int64{}
	for _, r := range in.Rows {
		if _, err := db.Exec(`UPDATE review_results SET final=?,potential=?,note=?,calibrated_by=?,calibrated_at=?,version=version+1 WHERE cycle_id=? AND employee_id=?`,
			r.Final, r.Potential, strings.TrimSpace(r.Note), q.user.EmployeeID, now, c.ID, r.EmployeeID); err != nil {
			return nil, err
		}
		ids = append(ids, r.EmployeeID)
	}
	if err := q.audit(db, "calibrate", "review", c.ID, fmt.Sprintf("Calibrated %d ratings in %s", len(ids), c.Name)); err != nil {
		return nil, err
	}
	saved, err := calibrationRows(db, c.ID, 0, q.today(), ids)
	if err != nil {
		return nil, err
	}
	return map[string]any{"rows": saved}, nil
}
