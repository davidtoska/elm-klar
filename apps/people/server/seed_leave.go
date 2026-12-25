package main

import (
	"database/sql"
	"fmt"
	"math/rand/v2"
	"time"
)

// seedLeave writes the demo company's leave (plan 3.4, S9a): requests over the
// 14 months before today and a few weeks after, the day rows of the approved
// ones, and then the ledger through the same posting functions the handlers use,
// so the invariant holds by construction. It runs after the records, which hold
// the work patterns and the countries. Approval steps arrive with S9b.
func seedLeave(rawTx *seedTx, today time.Time) error {
	tx := newStmtCache(rawTx)
	defer tx.Close()
	r := &rng{rand.New(rand.NewPCG(20260101, 9))}
	todayS := today.Format(dateLayout)
	rows, err := tx.Query(`SELECT id,COALESCE(manager_id,0),department_id,hire_date,work_days,country,status,birth_date FROM employees WHERE status<>'terminated' ORDER BY id`)
	if err != nil {
		return err
	}
	var people []*leaveEmployee
	for rows.Next() {
		e := &leaveEmployee{}
		if err := rows.Scan(&e.ID, &e.ManagerID, &e.DepartmentID, &e.HireDate, &e.WorkDays, &e.Country, &e.Status, &e.BirthDate); err != nil {
			rows.Close()
			return err
		}
		people = append(people, e)
	}
	rows.Close()
	policies := map[string]*leavePolicy{}
	entitlement := func(e *leaveEmployee, typ string, year int) int {
		key := typ + "/" + e.Country
		if policies[key] == nil {
			p, err := policyFor(tx, typ, e.Country)
			if err != nil {
				return 0
			}
			policies[key] = p
		}
		return entitlementC(e, policies[key], year)
	}
	full := len(people) > 1000
	used := map[string]int{} // employee/type/year -> centidays of balance types already seeded

	if err := seedDelegations(rawTx, todayS); err != nil {
		return err
	}

	managerAt, err := managersByDay(tx)
	if err != nil {
		return err
	}
	type chainKey struct {
		employee, manager int64
		chain             string
		hr                bool
	}
	chains := map[chainKey][]planStep{}
	batch := newLeaveBatch(tx)
	insert := func(e *leaveEmployee, typ, start, end string, hs, he bool, status, reason string, days []workDay, cert bool) error {
		amount := sumParts(days)
		key := typ + "/" + e.Country
		if policies[key] == nil {
			p, err := policyFor(tx, typ, e.Country)
			if err != nil {
				return err
			}
			policies[key] = p
		}
		// Delegations hold today, so a manager's deputy is on the manager step of every request.
		// The chain of a person depends on the manager of the first day and on the HR step.
		var plan []planStep
		if p := policies[key]; p.Chain != "none" {
			k := chainKey{e.ID, managerAt(e, start), p.Chain, needsHR(p, amount)}
			kept, ok := chains[k]
			if !ok {
				kept = chainFrom(tx, e, k.manager, k.chain, k.hr, todayS)
				chains[k] = kept
			}
			for _, st := range kept { // the decisions below belong to this request alone
				plan = append(plan, planStep{st.label, append([]planApprover(nil), st.approvers...)})
			}
		}
		if status == "pending" && len(plan) == 0 {
			status = "approved" // nobody to ask: the request is approved when made
		}
		var decidedBy any
		decidedAt, comment := "", ""
		if status != "pending" && e.ManagerID != 0 {
			decidedBy = e.ManagerID
			decidedAt = start[:8] + "01T12:00:00Z"
			if t, ok := parseDate(start); ok {
				decidedAt = t.AddDate(0, 0, -10).Format(dateLayout) + "T12:00:00Z"
			}
			if status == "rejected" {
				comment = "The team is short-staffed in this period."
			}
		}
		created := todayS + "T08:00:00Z"
		if t, ok := parseDate(start); ok {
			created = t.AddDate(0, 0, -20).Format(dateLayout) + "T09:00:00Z"
			if typ == "sick" { // nobody is ill three weeks ahead
				created = start + "T07:30:00Z"
			}
			// Nothing in the demo happened later than the start of today: the clock may be early.
			if created >= todayS {
				created = dayBefore(todayS) + "T09:00:00Z"
			}
		}
		batch.request++
		if err := batch.requests.add(batch.request, e.ID, typ, start, end, wholeDays(amount), status, reason, created, decidedBy, decidedAt, comment, boolInt(hs), boolInt(he), amount, boolInt(cert), created); err != nil {
			return err
		}
		if len(plan) > 0 {
			when := decidedAt
			if when == "" {
				when = created
			}
			// The first approver of each step decided, or the first of the first step rejected.
			for i := range plan {
				if len(plan[i].approvers) == 0 {
					continue
				}
				switch first := &plan[i].approvers[0]; {
				case status == "approved" || status == "cancelled":
					first.decision, first.at = "approved", when
				case status == "rejected" && i == 0:
					first.decision, first.at, first.comment = "rejected", when, comment
				}
			}
			if err := batch.chain(plan, created[:10]); err != nil {
				return err
			}
		}
		if status == "approved" {
			return batch.leave(e, typ, days)
		}
		return nil
	}

	// The day and request rows are indexed once they are all written; one index stays
	// for the few overlap checks of the fixed cases.
	indexRequests, err := deferIndexes(rawTx, map[string]bool{"leave_employee": true}, "leave_requests", "leave_days", "approval_steps", "approval_approvers")
	if err != nil {
		return err
	}
	kinds := []string{"vacation", "vacation", "vacation", "vacation", "sick", "sick", "care", "parental", "unpaid"}
	holidays := map[string]map[string]holidayHit{} // by country, every year
	for _, e := range people {
		if holidays[e.Country] == nil {
			if holidays[e.Country], err = holidaysIn(tx, e.Country, "0000", "9999"); err != nil {
				return err
			}
		}
		spans, err := patternsIn(tx, e.ID, "0000-01-01", "9999-12-31")
		if err != nil {
			return err
		}
		hire, _ := parseDate(e.HireDate)
		if hire.After(today) {
			continue
		}
		// The small seed covers 14 months and a few weeks ahead; the full one 18 months back (the cut of plan 3.4: 24 months do not seed in 15 seconds)
		// and vacation up to 7 months ahead, with many short absences (plan 3.4).
		cursor, rounds, gap, gapMin, ahead := time.Date(today.Year()-1, 1, 6, 0, 0, 0, 0, time.UTC), 5, 110, 20, 3
		if full {
			cursor, rounds, gap, gapMin, ahead = today.AddDate(0, -18, 0), 19, 40, 5, 7
		}
		if cursor.Before(hire) {
			cursor = hire
		}
		for k, n := 0, r.intn(rounds); k < n; k++ {
			start := cursor.AddDate(0, 0, gapMin+r.intn(gap))
			if start.After(today.AddDate(0, ahead, 0)) {
				break
			}
			typ := r.pick(kinds)
			length := 1 + r.intn(9)
			if full {
				length = 4 + r.intn(12) // fewer, longer absences: the seed's time is spent per request
			}
			switch typ {
			case "sick":
				length = 1 + r.intn(3)
				if r.intn(6) == 0 {
					length = 4 + r.intn(7)
				}
			case "parental":
				length = 10 + r.intn(20)
			}
			end := start.AddDate(0, 0, length-1)
			if start.Year() != end.Year() {
				end = time.Date(start.Year(), 12, 31, 0, 0, 0, 0, time.UTC)
			}
			half := typ == "vacation" && r.intn(8) == 0
			days, _ := countDays(e, holidays[e.Country], spans, start.Format(dateLayout), end.Format(dateLayout), half, false)
			cursor = end.AddDate(0, 0, 1)
			if len(days) == 0 {
				continue
			}
			status := "approved"
			switch roll := r.intn(100); {
			case start.After(today):
				if roll < 70 && (!full || start.Before(today.AddDate(0, 0, 56))) {
					status = "pending"
				}
			case roll < 8:
				status = "rejected"
			case roll < 12:
				status = "cancelled"
			}
			if typ == "sick" || typ == "care" {
				status = "approved" // a type without a chain is registered
			}
			if typ == "parental" && status == "pending" {
				status = "approved"
			}
			if e.ManagerID == 0 && status != "pending" {
				status = "approved"
			}
			if typ == "sick" && start.After(today) {
				continue // nobody knows today who is ill next month
			}
			year := start.Year()
			if typ == "vacation" || typ == "care" {
				key := fmt.Sprintf("%d/%s/%d", e.ID, typ, year)
				limit := min(entitlement(e, typ, year), map[string]int{"vacation": 1500, "care": 600}[typ])
				if (status == "approved" || status == "pending") && used[key]+sumParts(days) > limit {
					continue
				}
				if status == "approved" || status == "pending" {
					used[key] += sumParts(days)
				}
			}
			reason := ""
			if typ == "unpaid" || typ == "care" {
				reason = "Planned in agreement with my manager."
			}
			cert := typ == "sick" && length > 3
			if err := insert(e, typ, start.Format(dateLayout), end.Format(dateLayout), half, false, status, reason, days, cert); err != nil {
				return err
			}
		}
	}

	// The fixed cases ask the table for overlaps.
	if err := batch.flush(); err != nil {
		return err
	}

	// Fixed cases of the plan: Maja's pending vacation, a request that starts today,
	// and a reason that starts with "=" (the CSV guard).
	monday := today.AddDate(0, 0, 35)
	for monday.Weekday() != time.Monday {
		monday = monday.AddDate(0, 0, 1)
	}
	fixed := []struct {
		id         int64
		start, end time.Time
		reason     string
	}{
		{20, monday, monday.AddDate(0, 0, 15), ""},                             // 12 working days: over the HR limit, so two steps
		{22, monday.AddDate(0, 0, 7), monday.AddDate(0, 0, 11), "Skiing week"}, // the CEO's deputy sits on the manager step
		{30, today, today.AddDate(0, 0, 1), "Family event"},
		{31, today.AddDate(0, 0, 10), today.AddDate(0, 0, 11), "=SUM(1+1)"},
	}
	for _, f := range fixed {
		var e *leaveEmployee
		for _, p := range people {
			if p.ID == f.id {
				e = p
			}
		}
		if e == nil {
			continue
		}
		start, end := f.start.Format(dateLayout), f.end.Format(dateLayout)
		days, _, err := workingDays(tx, e, start, end, false, false)
		if err != nil {
			return err
		}
		if len(days) == 0 || count(tx, `SELECT COUNT(*) FROM leave_requests WHERE employee_id=? AND status IN ('pending','approved') AND start_date<=? AND end_date>=?`, e.ID, end, start) > 0 {
			continue
		}
		if err := insert(e, "vacation", start, end, false, false, "pending", f.reason, days, false); err != nil {
			return err
		}
	}
	if err := batch.flush(); err != nil {
		return err
	}
	if err := indexRequests(); err != nil {
		return err
	}
	if err := seedComments(rawTx); err != nil {
		return err
	}
	indexLedger, err := deferIndexes(rawTx, map[string]bool{"leave_ledger_person": true}, "leave_ledger")
	if err != nil {
		return err
	}
	if err := backfillLedger(tx, todayS, todayS+"T07:00:00Z"); err != nil {
		return err
	}
	return indexLedger()
}

// seedDelegations writes the deputies of the demo company: three hold today (the CEO's
// deputy is the HR partner, so a request of the director shows a deputy; the `manager`
// demo user has none, the journey that sets one starts clean), and in the full seed
// some more that have ended.
func seedDelegations(tx *seedTx, today string) error {
	t, _ := parseDate(today)
	day := func(n int) string { return t.AddDate(0, 0, n).Format(dateLayout) }
	add := func(manager, delegate int64, from, to string) error {
		if count(tx, `SELECT COUNT(*) FROM employees WHERE id IN (?,?)`, manager, delegate) < 2 {
			return nil
		}
		_, err := tx.Exec(`INSERT INTO delegations(manager_id,delegate_id,from_date,to_date,created_at) VALUES(?,?,?,?,?)`, manager, delegate, from, to, from+"T08:00:00Z")
		return err
	}
	if err := add(1, 23, day(-3), day(10)); err != nil {
		return err
	}
	rows, err := tx.Query(`SELECT DISTINCT m.id FROM employees m JOIN employees r ON r.manager_id=m.id WHERE m.id NOT IN (1,21,22,23) AND m.status='active' ORDER BY m.id`)
	if err != nil {
		return err
	}
	var managers []int64
	for rows.Next() {
		var id int64
		if err := rows.Scan(&id); err != nil {
			rows.Close()
			return err
		}
		managers = append(managers, id)
	}
	rows.Close()
	if len(managers) >= 2 {
		if err := add(managers[0], managers[1], day(-1), day(7)); err != nil {
			return err
		}
		if err := add(managers[1], managers[0], day(0), day(14)); err != nil {
			return err
		}
	}
	if count(tx, `SELECT COUNT(*) FROM employees`) > 1000 {
		for k := 2; k < len(managers) && k < 24; k++ {
			if err := add(managers[k], managers[k-1], day(-300+k*9), day(-290+k*9)); err != nil {
				return err
			}
		}
	}
	return nil
}

// seedComments puts questions and answers on pending requests: the first approver asks,
// and every second request also has the requester's answer.
func seedComments(tx *seedTx) error {
	want := 6
	if count(tx, `SELECT COUNT(*) FROM employees`) > 1000 {
		want = 600
	}
	rows, err := tx.Query(`SELECT r.id,r.employee_id,a.employee_id,substr(r.created_at,1,10) FROM leave_requests r
		JOIN approval_steps s ON s.subject='leave' AND s.subject_id=r.id AND s.position=1
		JOIN approval_approvers a ON a.step_id=s.id AND a.rowid=(SELECT MIN(rowid) FROM approval_approvers WHERE step_id=s.id)
		WHERE r.status='pending' ORDER BY r.id LIMIT ?`, want)
	if err != nil {
		return err
	}
	type pending struct {
		id, requester, approver int64
		day                     string
	}
	var list []pending
	for rows.Next() {
		var p pending
		if err := rows.Scan(&p.id, &p.requester, &p.approver, &p.day); err != nil {
			rows.Close()
			return err
		}
		list = append(list, p)
	}
	rows.Close()
	written := 0
	post := func(p pending, author int64, body, hour string) error {
		written++
		_, err := tx.Exec(`INSERT INTO leave_comments(request_id,author_id,body,created_at) VALUES(?,?,?,?)`, p.id, author, body, p.day+"T"+hour+":00:00Z")
		return err
	}
	for k, p := range list {
		if written >= want {
			break
		}
		if err := post(p, p.approver, "Can we move this by a week? The team is thin in this period.", "13"); err != nil {
			return err
		}
		if k%2 == 1 && written < want {
			if err := post(p, p.requester, "I can move it by a few days; I will look at the dates.", "15"); err != nil {
				return err
			}
		}
	}
	return nil
}

// managersByDay reads the job records once and answers what managerOn answers, without a
// query per request.
func managersByDay(db DB) (func(*leaveEmployee, string) int64, error) {
	type span struct {
		from, to string
		manager  sql.NullInt64
	}
	spans := map[int64][]span{}
	rows, err := db.Query(`SELECT employee_id,effective_from,COALESCE(effective_to,'9999-12-31'),manager_id FROM employment_records WHERE cancelled_at IS NULL ORDER BY employee_id,effective_from DESC`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var id int64
		var s span
		if err := rows.Scan(&id, &s.from, &s.to, &s.manager); err != nil {
			return nil, err
		}
		spans[id] = append(spans[id], s)
	}
	return func(e *leaveEmployee, day string) int64 {
		for _, s := range spans[e.ID] {
			if s.from <= day && s.to >= day {
				if s.manager.Valid {
					return s.manager.Int64
				}
				break
			}
		}
		return e.ManagerID
	}, rows.Err()
}
