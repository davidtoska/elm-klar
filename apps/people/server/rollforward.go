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
			if err := applySnapshot(tx, id, "", today, now); err != nil {
				return err
			}
		}
		// A database without a ledger yet gets it all at once from ensureLedger.
		if count(tx, `SELECT COUNT(*) FROM leave_ledger`) > 0 {
			if err := postDays(tx, from, today, now); err != nil {
				return err
			}
		}
		if err := growOpenSpells(tx, today, now); err != nil {
			return err
		}
		if err := makeFollowUps(tx, today, now); err != nil {
			return err
		}
		if err := updateOnLeave(tx, from, today); err != nil {
			return err
		}
		if err := rollNotify(tx, from, today, now); err != nil {
			return err
		}
	}
	if err := advanceWaits(tx, today, now); err != nil {
		return err
	}
	if err := seatDeputies(tx, today, now); err != nil {
		return err
	}
	if err := escalateOverdue(tx, today, now); err != nil {
		return err
	}
	if _, err := tx.Exec(`UPDATE employees SET status='terminated',updated_at=?,version=version+1 WHERE termination_date<>'' AND termination_date<? AND status<>'terminated'`, now, today); err != nil {
		return err
	}
	if _, err := tx.Exec(`INSERT INTO meta(key,value) VALUES('rolled_to',?) ON CONFLICT(key) DO UPDATE SET value=excluded.value`, today); err != nil {
		return err
	}
	return tx.Commit()
}

// escalateOverdue adds an approver to the step being decided when its due day has
// passed (plan 3.2): the manager of the first approver still pending, or, with none
// above, the HR fallback. It does so once per step and notifies the new approver.
func escalateOverdue(db DB, today, now string) error {
	rows, err := db.Query(`SELECT s.id,s.subject_id FROM approval_steps s JOIN leave_requests r ON r.id=s.subject_id
		WHERE s.subject='leave' AND r.status='pending' AND s.due<>'' AND s.due<?
		AND NOT EXISTS (SELECT 1 FROM approval_approvers a WHERE a.step_id=s.id AND a.escalated=1) ORDER BY s.id`, today)
	if err != nil {
		return err
	}
	type due struct{ step, request int64 }
	var list []due
	for rows.Next() {
		var d due
		if err := rows.Scan(&d.step, &d.request); err != nil {
			rows.Close()
			return err
		}
		list = append(list, d)
	}
	rows.Close()
	for _, d := range list {
		steps, err := loadSteps(db, d.request)
		if err != nil {
			return err
		}
		_, cur := flowStatus(steps)
		if cur < 0 || steps[cur].ID != d.step {
			continue
		}
		step := steps[cur]
		var requester int64
		var typ, start string
		if err := db.QueryRow(`SELECT employee_id,kind,start_date FROM leave_requests WHERE id=?`, d.request).Scan(&requester, &typ, &start); err != nil {
			return err
		}
		inStep := func(id int64) bool {
			for _, a := range step.Approvers {
				if a.EmployeeID == id {
					return true
				}
			}
			return false
		}
		var boss int64
		for _, a := range step.Approvers {
			if a.Decision != "pending" {
				continue
			}
			boss = managerOf(db, a.EmployeeID)
			for i := 0; i < 12 && boss != 0 && (inStep(boss) || !canAct(db, boss, requester)); i++ {
				boss = managerOf(db, boss)
			}
			break
		}
		if boss == 0 || inStep(boss) || !canAct(db, boss, requester) {
			boss = 0
			if v := metaSetting(db, "hr_fallback_id"); v != "" {
				var id int64
				for _, c := range v {
					id = id*10 + int64(c-'0')
				}
				if !inStep(id) && canAct(db, id, requester) {
					boss = id
				}
			}
		}
		if boss == 0 {
			continue
		}
		if _, err := db.Exec(`INSERT INTO approval_approvers(step_id,employee_id,escalated) VALUES(?,?,1)`, d.step, boss); err != nil {
			return err
		}
		if err := notify(db, boss, "leave.escalated", map[string]any{"type": typ, "startDate": start}, "leave", d.request, now); err != nil {
			return err
		}
	}
	return nil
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
