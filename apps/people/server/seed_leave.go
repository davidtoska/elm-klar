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
func seedLeave(tx *sql.Tx, today time.Time) error {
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
	used := map[string]int{} // employee/type/year -> centidays of balance types already seeded

	insert := func(e *leaveEmployee, typ, start, end string, hs, he bool, status, reason string, days []workDay, cert bool) error {
		amount := sumParts(days)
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
			if created > todayS+"T08:00:00Z" {
				created = todayS + "T08:00:00Z"
			}
		}
		res, err := tx.Exec(`INSERT INTO leave_requests(employee_id,kind,start_date,end_date,days,status,reason,created_at,decided_by,decided_at,decision_comment,half_start,half_end,amount_c,needs_certificate,updated_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`,
			e.ID, typ, start, end, wholeDays(amount), status, reason, created, decidedBy, decidedAt, comment, boolInt(hs), boolInt(he), amount, boolInt(cert), created)
		if err != nil {
			return err
		}
		if status == "approved" {
			id, _ := res.LastInsertId()
			return insertLeaveDays(tx, id, e, typ, days)
		}
		return nil
	}

	kinds := []string{"vacation", "vacation", "vacation", "vacation", "sick", "sick", "care", "parental", "unpaid"}
	for _, e := range people {
		hire, _ := parseDate(e.HireDate)
		if hire.After(today) {
			continue
		}
		cursor := time.Date(today.Year()-1, 1, 6, 0, 0, 0, 0, time.UTC)
		if cursor.Before(hire) {
			cursor = hire
		}
		for k, n := 0, r.intn(5); k < n; k++ {
			start := cursor.AddDate(0, 0, 20+r.intn(110))
			if start.After(today.AddDate(0, 3, 0)) {
				break
			}
			typ := r.pick(kinds)
			length := 1 + r.intn(9)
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
			days, _, err := workingDays(tx, e, start.Format(dateLayout), end.Format(dateLayout), half, false)
			if err != nil {
				return err
			}
			cursor = end.AddDate(0, 0, 1)
			if len(days) == 0 {
				continue
			}
			status := "approved"
			switch roll := r.intn(100); {
			case start.After(today):
				if roll < 70 {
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
		{20, monday, monday.AddDate(0, 0, 4), ""},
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
	return backfillLedger(tx, todayS, todayS+"T07:00:00Z")
}
