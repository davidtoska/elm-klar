package main

import "database/sql"

// seedReminders sends one run of first reminders 16 days ago, so its invoices are due for the
// second one, and holds one late invoice.
func (e *seedEnv) seedReminders() error {
	day := daysBefore(e.day(e.today), 16)
	rows, err := e.db.Query(`SELECT i.id,i.number,i.customer_id,c.name,i.due_date,i.currency,i.outstanding FROM `+invoiceFrom+`
 WHERE i.kind='invoice' AND i.status='issued' AND i.currency='NOK' AND i.outstanding>0 AND i.due_date<=? ORDER BY i.due_date,i.id LIMIT 3`, daysBefore(day, reminderDays))
	if err != nil {
		return err
	}
	picked, err := lateRows(rows)
	if err != nil || len(picked) == 0 {
		return err
	}
	period, found := e.periodIDs[day[:7]]
	if !found {
		return nil
	}
	at := day + "T08:00:00Z"
	res, err := e.db.Exec(`INSERT INTO reminder_runs(created_by,created_at,count,total_fee) VALUES(?,?,0,0)`, e.anna, at)
	if err != nil {
		return err
	}
	run, _ := res.LastInsertId()
	for i := range picked {
		if i == len(picked)-1 && i > 0 {
			if _, err := e.db.Exec(`UPDATE invoices SET hold_until=?,hold_reason=? WHERE id=?`, e.day(e.today.AddDate(0, 0, 21)), "The customer disputes the delivery", picked[i].ID); err != nil {
				return err
			}
			break
		}
		picked[i].Level = 1
		if _, err := remindCore(e.db, e.anna, at, day, period, run, picked[i], 3500); err != nil {
			return err
		}
	}
	return closeRun(e.db, run)
}

func lateRows(rows *sql.Rows) ([]*candidate, error) {
	defer rows.Close()
	var out []*candidate
	for rows.Next() {
		var x candidate
		if err := rows.Scan(&x.ID, &x.Number, &x.CustomerID, &x.CustomerName, &x.DueDate, &x.Currency, &x.Outstanding); err != nil {
			return nil, err
		}
		out = append(out, &x)
	}
	return out, rows.Err()
}
