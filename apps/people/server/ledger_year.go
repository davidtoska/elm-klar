package main

import "fmt"

// The postings of the leave year (plan 3.2): grants on 1 January or the hire date,
// monthly accruals, the year end (carry_over and expired) and the carry expiry.
// roll-forward, the seed and the backfill of an old database all call postDay, one
// day at a time, so the ledger of the demo company is made the way the live one is.

// policyCache holds the policies of a run, found by type and country.
type policyCache struct {
	db     DB
	byKey  map[string]*leavePolicy
	types  []string // the types with a balance
	expiry map[string]bool
	hires  map[string]bool // the hire dates of the days being posted; nil = ask the table
}

func newPolicyCache(db DB) (*policyCache, error) {
	pc := &policyCache{db: db, byKey: map[string]*leavePolicy{}, expiry: map[string]bool{}}
	ts, err := loadTypes(db)
	if err != nil {
		return nil, err
	}
	for _, t := range ts {
		if t.HasBalance {
			pc.types = append(pc.types, t.Code)
		}
	}
	rows, err := db.Query(policySelect)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		p, err := scanPolicy(rows)
		if err != nil {
			rows.Close()
			return nil, err
		}
		pc.byKey[p.TypeCode+"/"+p.Country] = p
		if p.CarryExpiry != "" {
			pc.expiry[p.CarryExpiry] = true
		}
	}
	rows.Close()
	return pc, nil
}

// of is the policy of a type in a country; a country without one follows Norway.
func (pc *policyCache) of(typ, country string) *leavePolicy {
	if p := pc.byKey[typ+"/"+country]; p != nil {
		return p
	}
	return pc.byKey[typ+"/NO"]
}

// postDay posts what falls due on one day, for every person.
func postDay(db DB, pc *policyCache, day, now string) error {
	year := 0
	fmt.Sscanf(day[:4], "%d", &year)
	jan := day[5:] == "01-01"
	if jan {
		if err := postYearEnd(db, pc, year-1, now); err != nil {
			return err
		}
	}
	if jan || day[8:] == "01" || pc.hires == nil || pc.hires[day] {
		if err := postGrants(db, pc, day, year, now); err != nil {
			return err
		}
	}
	if pc.expiry[day[5:]] {
		return postCarryExpiry(db, pc, day, year, now)
	}
	return nil
}

// postGrants posts the grants and accruals due on a day: every grant on 1 January,
// every accrual on the first of a month, and both on the hire date for a person
// who joins during the year.
func postGrants(db DB, pc *policyCache, day string, year int, now string) error {
	jan, first := day[5:] == "01-01", day[8:] == "01"
	// The first of a month concerns everyone; any other day only the people hired on it, which
	// the index on the hire date finds (the seed asks this for a thousand days).
	hired := `hire_date=?`
	if jan || first {
		hired = `hire_date<=?`
	}
	rows, err := db.Query(`SELECT id,country,birth_date,hire_date,work_days FROM employees
		WHERE `+hired+` AND (termination_date='' OR termination_date>=?)
		AND (status<>'terminated' OR termination_date>=?) ORDER BY id`, day, day, day)
	if err != nil {
		return err
	}
	var people []*leaveEmployee
	for rows.Next() {
		e := &leaveEmployee{}
		if err := rows.Scan(&e.ID, &e.Country, &e.BirthDate, &e.HireDate, &e.WorkDays); err != nil {
			rows.Close()
			return err
		}
		people = append(people, e)
	}
	rows.Close()
	month := 0
	fmt.Sscanf(day[5:7], "%d", &month)
	batch := &ledgerBatch{db: db, now: now}
	for _, e := range people {
		if err := postGrantsFor(db, pc, batch, e, day, year, month, jan, first); err != nil {
			return err
		}
	}
	return batch.flush()
}

// postGrantsFor posts what one person is due on a day. A grant or accrual already
// posted on the hire date (the hire wizard posts them when it creates the person)
// is not posted again.
func postGrantsFor(db DB, pc *policyCache, batch *ledgerBatch, e *leaveEmployee, day string, year, month int, jan, first bool) error {
	hired := e.HireDate == day
	for _, typ := range pc.types {
		p := pc.of(typ, e.Country)
		if p == nil {
			continue
		}
		if hired && count(db, `SELECT COUNT(*) FROM leave_ledger WHERE employee_id=? AND type_code=? AND leave_year=? AND effective=? AND kind IN ('grant','accrual')`, e.ID, typ, year, day) > 0 {
			continue
		}
		switch p.Method {
		case "grant":
			if !(hired || jan) {
				continue
			}
			if c := entitlementC(e, p, year); c > 0 {
				if err := batch.add(e.ID, typ, year, day, "grant", c, nil); err != nil {
					return err
				}
			}
		case "monthly":
			if !(hired || first) {
				continue
			}
			whole := *e
			whole.HireDate = "2000-01-01"
			if c := accrualC(entitlementC(&whole, p, year), month); c > 0 && entitlementC(e, p, year) > 0 {
				if err := batch.add(e.ID, typ, year, day, "accrual", c, nil); err != nil {
					return err
				}
			}
		}
	}
	return nil
}

// postYearEnd closes a leave year: the unused balance carries over up to the cap
// (a carry_over row in the new year) and the rest expires (an expired row on
// 31 December of the old year).
func postYearEnd(db DB, pc *policyCache, year int, now string) error {
	rows, err := db.Query(`SELECT l.employee_id,l.type_code,SUM(l.amount_c),e.country FROM leave_ledger l JOIN employees e ON e.id=l.employee_id
		WHERE l.leave_year=? AND e.status<>'terminated' GROUP BY l.employee_id,l.type_code HAVING SUM(l.amount_c)>0`, year)
	if err != nil {
		return err
	}
	type unused struct {
		emp     int64
		typ     string
		c       int
		country string
	}
	var list []unused
	for rows.Next() {
		var u unused
		if err := rows.Scan(&u.emp, &u.typ, &u.c, &u.country); err != nil {
			rows.Close()
			return err
		}
		list = append(list, u)
	}
	rows.Close()
	batch := &ledgerBatch{db: db, now: now}
	for _, u := range list {
		p := pc.of(u.typ, u.country)
		if p == nil || p.Method == "none" {
			continue
		}
		carry, lost := carryAndLost(u.c, p)
		if carry > 0 {
			if err := batch.addNoted(u.emp, u.typ, year+1, fmt.Sprintf("%04d-01-01", year+1), "carry_over", carry, nil, "Carried over from the previous year"); err != nil {
				return err
			}
		}
		if lost > 0 {
			if err := batch.addNoted(u.emp, u.typ, year, fmt.Sprintf("%04d-12-31", year), "expired", -lost, nil, "Over the carry-over cap"); err != nil {
				return err
			}
		}
	}
	return batch.flush()
}

// carryAndLost splits an unused balance at the policy's cap.
func carryAndLost(unusedC int, p *leavePolicy) (carry, lost int) {
	unusedC = max(0, unusedC)
	carry = min(unusedC, p.CarryCapC)
	return carry, unusedC - carry
}

// postCarryExpiry expires, on the policy's day, the carried days that were not
// used: the carry_over amount minus the days taken from 1 January up to and
// including the day, counted from leave_days (so a leave that straddles the day
// counts only its days before it).
func postCarryExpiry(db DB, pc *policyCache, day string, year int, now string) error {
	rows, err := db.Query(`SELECT l.employee_id,l.type_code,SUM(l.amount_c),e.country FROM leave_ledger l JOIN employees e ON e.id=l.employee_id
		WHERE l.leave_year=? AND l.kind='carry_over' GROUP BY l.employee_id,l.type_code`, year)
	if err != nil {
		return err
	}
	type carried struct {
		emp     int64
		typ     string
		c       int
		country string
	}
	var list []carried
	for rows.Next() {
		var c carried
		if err := rows.Scan(&c.emp, &c.typ, &c.c, &c.country); err != nil {
			rows.Close()
			return err
		}
		list = append(list, c)
	}
	rows.Close()
	jan := fmt.Sprintf("%04d-01-01", year)
	batch := &ledgerBatch{db: db, now: now}
	for _, c := range list {
		p := pc.of(c.typ, c.country)
		if p == nil || p.CarryExpiry != day[5:] {
			continue
		}
		used := count(db, `SELECT COALESCE(SUM(part_c),0) FROM leave_days WHERE employee_id=? AND type_code=? AND day>=? AND day<=?`, c.emp, c.typ, jan, day)
		if left := c.c - used; left > 0 {
			if err := batch.addNoted(c.emp, c.typ, year, day, "carry_expired", -left, nil, "Carried days expired"); err != nil {
				return err
			}
		}
	}
	return batch.flush()
}

// postDays runs postDay for every day after from up to and including to.
func postDays(db DB, from, to, now string) error {
	pc, err := newPolicyCache(db)
	if err != nil {
		return err
	}
	start, ok1 := parseDate(from)
	end, ok2 := parseDate(to)
	if !ok1 || !ok2 {
		return nil
	}
	pc.hires = map[string]bool{}
	hrows, err := db.Query(`SELECT DISTINCT hire_date FROM employees WHERE hire_date>? AND hire_date<=?`, from, to)
	if err != nil {
		return err
	}
	for hrows.Next() {
		var h string
		if err := hrows.Scan(&h); err != nil {
			hrows.Close()
			return err
		}
		pc.hires[h] = true
	}
	hrows.Close()
	for d := start.AddDate(0, 0, 1); !d.After(end); d = d.AddDate(0, 0, 1) {
		if err := postDay(db, pc, d.Format(dateLayout), now); err != nil {
			return err
		}
	}
	return nil
}

// updateOnLeave sets the stored status: an approved leave of 30 or more calendar
// days in progress makes a person on_leave, and the day after the last such leave
// ends (with none in progress) makes them active again.
func updateOnLeave(db DB, from, today string) error {
	// INDEXED BY: without statistics the planner reads all approved requests per person.
	const long = `SELECT 1 FROM leave_requests r INDEXED BY leave_employee WHERE r.employee_id=employees.id AND r.status='approved'
		AND julianday(r.end_date)-julianday(r.start_date)>=29`
	if _, err := db.Exec(`UPDATE employees SET status='on_leave' WHERE status='active' AND EXISTS (`+long+` AND r.start_date<=? AND r.end_date>=?)`, today, today); err != nil {
		return err
	}
	_, err := db.Exec(`UPDATE employees SET status='active' WHERE status='on_leave' AND EXISTS (`+long+` AND r.end_date>=? AND r.end_date<?)
		AND NOT EXISTS (`+long+` AND r.start_date<=? AND r.end_date>=?)`, from, today, today, today)
	return err
}

// endOnLeave makes a person active again when a leave was cut short: nothing long is in
// progress any more, and roll-forward would not find the shortened leave.
func endOnLeave(db DB, employee int64, today string) error {
	_, err := db.Exec(`UPDATE employees SET status='active' WHERE id=? AND status='on_leave' AND NOT EXISTS (SELECT 1 FROM leave_requests r
		WHERE r.employee_id=employees.id AND r.status='approved' AND julianday(r.end_date)-julianday(r.start_date)>=29 AND r.start_date<=? AND r.end_date>=?)`, employee, today, today)
	return err
}
