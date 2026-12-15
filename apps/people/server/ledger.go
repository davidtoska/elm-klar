package main

import (
	"fmt"
	"sort"
)

// The leave ledger (plan 3.2): every posting is one row; the balance of a type in
// a leave year is the sum of that year's rows. Postings live in this file so the
// handlers, the seed and the tests post the same way.

func postLedger(db DB, emp int64, typ string, year int, effective, kind string, amountC int, request int64, note string, by int64, now string) error {
	_, err := db.Exec(`INSERT INTO leave_ledger(employee_id,type_code,leave_year,effective,kind,amount_c,request_id,note,created_by,created_at) VALUES(?,?,?,?,?,?,?,?,?,?)`,
		emp, typ, year, effective, kind, amountC, nullable(request), note, by, now)
	return err
}

// firstDays maps each leave year of a day list to its first day.
func firstDays(days []workDay) map[int]string {
	out := map[int]string{}
	for _, d := range days {
		y := 0
		fmt.Sscanf(d.Day[:4], "%d", &y)
		if _, ok := out[y]; !ok || d.Day < out[y] {
			out[y] = d.Day
		}
	}
	return out
}

// postTaken posts the days of an approved request: one row per leave year, dated
// the first day in that year. Rows may precede the year's grant row.
func postTaken(db DB, req int64, emp int64, typ string, days []workDay, by int64, now string) error {
	sums, firsts := byYear(days), firstDays(days)
	for _, y := range sortedYears(sums) {
		if err := postLedger(db, emp, typ, y, firsts[y], "taken", -sums[y], req, "", by, now); err != nil {
			return err
		}
	}
	return nil
}

// insertLeaveDays writes the day rows of an approved request.
func insertLeaveDays(db DB, req int64, e *leaveEmployee, typ string, days []workDay) error {
	for _, d := range days {
		if _, err := db.Exec(`INSERT INTO leave_days(request_id,employee_id,day,type_code,department_id,part_c) VALUES(?,?,?,?,?,?)`, req, e.ID, d.Day, typ, e.DepartmentID, d.PartC); err != nil {
			return err
		}
	}
	return nil
}

// reverseDays gives back the days of an approved request from a day on (the
// empty string means all of them): leave_days rows are deleted and one reversal
// row per leave year is posted. It answers the amount returned.
func reverseDays(db DB, req int64, emp int64, typ, from, today, note string, by int64, now string) (int, error) {
	rows, err := db.Query(`SELECT day,part_c FROM leave_days WHERE request_id=? AND day>=? ORDER BY day`, req, from)
	if err != nil {
		return 0, err
	}
	var days []workDay
	for rows.Next() {
		var d workDay
		if err := rows.Scan(&d.Day, &d.PartC); err != nil {
			rows.Close()
			return 0, err
		}
		days = append(days, d)
	}
	rows.Close()
	sums, firsts := byYear(days), firstDays(days)
	for _, y := range sortedYears(sums) {
		eff := firsts[y]
		if from != "" && fmt.Sprint(y) == today[:4] {
			eff = today
		}
		if err := postLedger(db, emp, typ, y, eff, "reversal", sums[y], req, note, by, now); err != nil {
			return 0, err
		}
	}
	if _, err := db.Exec(`DELETE FROM leave_days WHERE request_id=? AND day>=?`, req, from); err != nil {
		return 0, err
	}
	return sumParts(days), nil
}

// backfillLedger gives a database the ledger of its leave: the grants (and
// monthly accruals) of last year and this year, a carry-over between them, and
// the taken rows of every approved request. It runs once, when the ledger is empty
// (a seeded company, or a database from before migration 6).
func backfillLedger(db DB, today, now string) error {
	if count(db, `SELECT COUNT(*) FROM leave_ledger`) > 0 {
		return nil
	}
	cur := 0
	fmt.Sscanf(today[:4], "%d", &cur)
	pol := map[string]*leavePolicy{}
	prows, err := db.Query(policySelect)
	if err != nil {
		return err
	}
	for prows.Next() {
		p, err := scanPolicy(prows)
		if err != nil {
			prows.Close()
			return err
		}
		pol[p.TypeCode+"/"+p.Country] = p
	}
	prows.Close()
	types, err := loadTypes(db)
	if err != nil {
		return err
	}
	rows, err := db.Query(`SELECT id,status,country,birth_date,hire_date,work_days,termination_date FROM employees WHERE status<>'terminated' ORDER BY id`)
	if err != nil {
		return err
	}
	var people []*leaveEmployee
	for rows.Next() {
		e := &leaveEmployee{}
		if err := rows.Scan(&e.ID, &e.Status, &e.Country, &e.BirthDate, &e.HireDate, &e.WorkDays, &e.TerminationDate); err != nil {
			rows.Close()
			return err
		}
		people = append(people, e)
	}
	rows.Close()
	for _, e := range people {
		for _, y := range []int{cur - 1, cur} {
			for _, t := range types {
				if !t.HasBalance {
					continue
				}
				p := pol[t.Code+"/"+e.Country]
				if p == nil {
					p = pol[t.Code+"/NO"]
				}
				if p == nil || p.Method == "none" {
					continue
				}
				total := entitlementC(e, p, y)
				if total == 0 {
					continue
				}
				jan := fmt.Sprintf("%04d-01-01", y)
				if p.Method == "grant" {
					if err := postLedger(db, e.ID, t.Code, y, jan, "grant", total, 0, "", 0, now); err != nil {
						return err
					}
					continue
				}
				first := 1
				if hire, ok := parseDate(e.HireDate); ok && hire.Year() == y {
					first = int(hire.Month())
				}
				last := 12
				if y == cur {
					fmt.Sscanf(today[5:7], "%d", &last)
				}
				for m := first; m <= last; m++ {
					if err := postLedger(db, e.ID, t.Code, y, fmt.Sprintf("%04d-%02d-01", y, m), "accrual", accrualC(total, m), 0, "", 0, now); err != nil {
						return err
					}
				}
			}
		}
	}
	// Taken rows: one per request and leave year, dated the first day in it.
	trows, err := db.Query(`SELECT request_id,employee_id,type_code,substr(day,1,4),SUM(part_c),MIN(day) FROM leave_days GROUP BY request_id,substr(day,1,4) ORDER BY request_id,substr(day,1,4)`)
	if err != nil {
		return err
	}
	type taken struct {
		req, emp int64
		typ, eff string
		year, c  int
	}
	var all []taken
	for trows.Next() {
		var t taken
		if err := trows.Scan(&t.req, &t.emp, &t.typ, &t.year, &t.c, &t.eff); err != nil {
			trows.Close()
			return err
		}
		all = append(all, t)
	}
	trows.Close()
	sort.SliceStable(all, func(i, j int) bool { return all[i].req < all[j].req })
	for _, t := range all {
		if err := postLedger(db, t.emp, t.typ, t.year, t.eff, "taken", -t.c, t.req, "", 0, now); err != nil {
			return err
		}
	}
	// Last year's unused days carry over (up to the cap); the rest expire.
	prev := cur - 1
	janCur, decPrev := fmt.Sprintf("%04d-01-01", cur), fmt.Sprintf("%04d-12-31", prev)
	const group = ` FROM leave_ledger l JOIN employees e ON e.id=l.employee_id JOIN leave_policies p ON p.type_code=l.type_code AND p.country=e.country
		WHERE l.leave_year=? AND p.carry_cap_c>0 AND e.status<>'terminated' GROUP BY l.employee_id,l.type_code HAVING SUM(l.amount_c)>0`
	if _, err := db.Exec(`INSERT INTO leave_ledger(employee_id,type_code,leave_year,effective,kind,amount_c,note,created_by,created_at)
		SELECT l.employee_id,l.type_code,?,?,'carry_over',MIN(SUM(l.amount_c),p.carry_cap_c),'Carried over from the previous year',0,?`+group, cur, janCur, now, prev); err != nil {
		return err
	}
	if _, err := db.Exec(`INSERT INTO leave_ledger(employee_id,type_code,leave_year,effective,kind,amount_c,note,created_by,created_at)
		SELECT l.employee_id,l.type_code,?,?,'expired',-(SUM(l.amount_c)-MIN(SUM(l.amount_c),p.carry_cap_c)),'Over the carry-over cap',0,?`+group+` AND SUM(l.amount_c)>p.carry_cap_c`, prev, decPrev, now, prev); err != nil {
		return err
	}
	_, err = db.Exec(`INSERT INTO meta(key,value) VALUES('ledger_built',?) ON CONFLICT(key) DO UPDATE SET value=excluded.value`, today)
	return err
}

// ensureLedger gives a database from before migration 6 its ledger, once.
func (s *Server) ensureLedger() error {
	if count(s.db, `SELECT COUNT(*) FROM employees`) == 0 || count(s.db, `SELECT COUNT(*) FROM leave_ledger`) > 0 {
		return nil
	}
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if err := backfillLedger(tx, s.today(), s.stamp()); err != nil {
		return err
	}
	return tx.Commit()
}
