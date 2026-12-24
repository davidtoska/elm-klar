package main

// seedChecklists starts the runs of the seed (plan 3.1): onboarding for everyone hired in
// the last 60 days or starting soon, offboarding for those whose last day is near. Tasks
// that fell due before today are done, a few of the recent ones are left open, so the
// list has stages, overdue work and a run that waits for the probation decision.
func seedChecklists(rawTx *seedTx, today string) error {
	tx := newStmtCache(rawTx) // the same few statements for every run
	defer tx.Close()
	now := today + "T07:00:00Z"
	type row struct {
		id   int64
		date string
		kind string
	}
	var list []row
	rows, err := tx.Query(`SELECT id,hire_date,'onboarding' FROM employees WHERE status<>'terminated' AND hire_date>=? UNION ALL
		SELECT id,termination_date,'offboarding' FROM employees WHERE termination_date<>'' AND termination_date>=? ORDER BY 1`, dayShift(today, -60), dayShift(today, -30))
	if err != nil {
		return err
	}
	for rows.Next() {
		var r row
		if err := rows.Scan(&r.id, &r.date, &r.kind); err != nil {
			rows.Close()
			return err
		}
		list = append(list, r)
	}
	rows.Close()
	// Someone who has not started has not given bank details yet.
	if _, err := tx.Exec(`UPDATE employees SET bank_account='' WHERE hire_date>?`, today); err != nil {
		return err
	}
	for _, r := range list {
		run, err := startRun(tx, r.kind, r.id, r.date, today, now, 0)
		if err != nil || run == 0 {
			return err
		}
		if r.date > today && r.kind == "onboarding" {
			// A person who has not started: the contract is signed, the rest waits.
			if _, err := tx.Exec(`UPDATE checklist_tasks SET status='done',done_at=? WHERE run_id=? AND item_id='contract'`, now, run); err != nil {
				return err
			}
			continue
		}
		recent := r.date > dayShift(today, -35)
		for i := 0; i < 12; i++ {
			res, err := tx.Exec(`UPDATE checklist_tasks SET status='done',done_at=? WHERE run_id=? AND status='open' AND due_date<? AND (?=0 OR id%7<>0)`, now, run, today, boolInt(recent))
			if err != nil {
				return err
			}
			n, _ := res.RowsAffected()
			if err := advance(tx, run, today, now, 0); err != nil {
				return err
			}
			if n == 0 {
				break
			}
		}
	}
	return nil
}
