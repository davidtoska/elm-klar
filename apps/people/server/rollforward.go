package main

import (
	"database/sql"
	"fmt"
	"os"
)

// Roll-forward (plan 3.3): idempotent, remembers the day it reached in
// meta.rolled_to. It applies the records that became due to the snapshot columns
// of the employees and marks people whose last day has passed as terminated.

func metaValue(db DB, key string) string {
	var v string
	_ = db.QueryRow(`SELECT value FROM meta WHERE key=?`, key).Scan(&v)
	return v
}

// rollForward brings the database up to today.
func rollForward(db *sql.DB, today, now string) error {
	tx, err := db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	from := metaValue(tx, "rolled_to")
	if from == "" {
		from = today // a database that never rolled: its snapshots already hold today
	}
	if from < today {
		ids, err := dueEmployees(tx, from, today)
		if err != nil {
			return err
		}
		for _, id := range ids {
			if err := applySnapshot(tx, id, today, now); err != nil {
				return err
			}
		}
	}
	if _, err := tx.Exec(`UPDATE employees SET status='terminated',updated_at=?,version=version+1 WHERE termination_date<>'' AND termination_date<? AND status<>'terminated'`, now, today); err != nil {
		return err
	}
	if _, err := tx.Exec(`INSERT INTO meta(key,value) VALUES('rolled_to',?) ON CONFLICT(key) DO UPDATE SET value=excluded.value`, today); err != nil {
		return err
	}
	return tx.Commit()
}

// dueEmployees are the people with a record that starts after from, up to today.
func dueEmployees(db DB, from, today string) ([]int64, error) {
	rows, err := db.Query(`SELECT employee_id FROM employment_records WHERE cancelled_at IS NULL AND effective_from>? AND effective_from<=?
		UNION SELECT employee_id FROM compensation_records WHERE cancelled_at IS NULL AND effective_from>? AND effective_from<=?`, from, today, from, today)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var ids []int64
	for rows.Next() {
		var id int64
		if err := rows.Scan(&id); err != nil {
			return nil, err
		}
		ids = append(ids, id)
	}
	return ids, rows.Err()
}

// ensureRolled is the check that runs before every request: one string compare,
// and the roll-forward itself once when the day has changed.
func (s *Server) ensureRolled() {
	today := s.today()
	s.rollMu.Lock()
	defer s.rollMu.Unlock()
	if s.rolledTo == today {
		return
	}
	if err := rollForward(s.db, today, s.stamp()); err != nil {
		fmt.Fprintln(os.Stderr, "roll-forward:", err)
		return
	}
	s.rolledTo = today
}
