package main

import (
	"fmt"
	"sort"
	"strings"
)

// The leave ledger (plan 3.2): every posting is one row; the balance of a type in
// a leave year is the sum of that year's rows. Postings live in this file so the
// handlers, the seed and the tests post the same way.

func postLedger(db DB, emp int64, typ string, year int, effective, kind string, amountC int, request int64, note string, by int64, now string) error {
	_, err := db.Exec(`INSERT INTO leave_ledger(employee_id,type_code,leave_year,effective,kind,amount_c,request_id,note,created_by,created_at) VALUES(?,?,?,?,?,?,?,?,?,?)`,
		emp, typ, year, effective, kind, amountC, nullable(request), note, by, now)
	return err
}

// ledgerBatch posts many rows of the system, fifty to a statement: the grants of everybody
// on one day, a year end, or the backfill of a whole company. The caller flushes it.
type ledgerBatch struct {
	db   DB
	now  string
	args []any
}

const ledgerBatchArgs = 9

func (b *ledgerBatch) add(emp int64, typ string, year int, effective, kind string, amountC int, request any) error {
	return b.addNoted(emp, typ, year, effective, kind, amountC, request, "")
}

func (b *ledgerBatch) addNoted(emp int64, typ string, year int, effective, kind string, amountC int, request any, note string) error {
	b.args = append(b.args, emp, typ, year, effective, kind, amountC, request, note, b.now)
	if len(b.args) == 50*ledgerBatchArgs {
		return b.flush()
	}
	return nil
}

func (b *ledgerBatch) flush() error {
	if len(b.args) == 0 {
		return nil
	}
	_, err := b.db.Exec(`INSERT INTO leave_ledger(employee_id,type_code,leave_year,effective,kind,amount_c,request_id,note,created_at) VALUES(?,?,?,?,?,?,?,?,?)`+
		strings.Repeat(`,(?,?,?,?,?,?,?,?,?)`, len(b.args)/ledgerBatchArgs-1), b.args...)
	b.args = b.args[:0]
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
	// Twenty rows a statement: a long leave is a few statements, a short one is one.
	for len(days) > 0 {
		part := days[:min(len(days), 20)]
		days = days[len(part):]
		args := make([]any, 0, len(part)*6)
		for _, d := range part {
			args = append(args, req, e.ID, d.Day, typ, e.DepartmentID, d.PartC)
		}
		if _, err := db.Exec(`INSERT INTO leave_days(request_id,employee_id,day,type_code,department_id,part_c) VALUES(?,?,?,?,?,?)`+strings.Repeat(`,(?,?,?,?,?,?)`, len(part)-1), args...); err != nil {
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

// backfillLedger gives a database the ledger of its leave: the taken rows of every
// approved request, then two years back the days through the same posting functions
// roll-forward uses (grants, accruals, year ends, carry expiry). It runs once, when
// the ledger is empty (a seeded company, or a database from before migration 6).
func backfillLedger(db DB, today, now string) error {
	if count(db, `SELECT COUNT(*) FROM leave_ledger`) > 0 {
		return nil
	}
	cur := 0
	fmt.Sscanf(today[:4], "%d", &cur)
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
	batch := &ledgerBatch{db: db, now: now}
	for _, t := range all {
		if err := batch.add(t.emp, t.typ, t.year, t.eff, "taken", -t.c, t.req); err != nil {
			return err
		}
	}
	if err := batch.flush(); err != nil {
		return err
	}
	if err := postDays(db, fmt.Sprintf("%04d-12-31", cur-3), today, now); err != nil {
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
