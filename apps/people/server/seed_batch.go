package main

import "strings"

// rowBatch writes the rows of one table many to a statement. A statement costs the seed
// more than the row it writes, and the leave of the full company is 180 000 rows.
type rowBatch struct {
	db   DB
	head string // INSERT INTO table(columns)
	cols int
	args []any
}

const rowsPerStatement = 60

func (b *rowBatch) add(values ...any) error {
	b.args = append(b.args, values...)
	if len(b.args) == rowsPerStatement*b.cols {
		return b.flush()
	}
	return nil
}

func (b *rowBatch) flush() error {
	if len(b.args) == 0 {
		return nil
	}
	row := "(?" + strings.Repeat(",?", b.cols-1) + ")"
	_, err := b.db.Exec(b.head+" VALUES"+row+strings.Repeat(","+row, len(b.args)/b.cols-1), b.args...)
	b.args = b.args[:0]
	return err
}

// leaveBatch collects the seeded requests with their days and approvals. It numbers the
// requests and the steps itself, so the rows that point at them need not wait.
type leaveBatch struct {
	requests, days, steps, approvers rowBatch
	request, step                    int64
}

func newLeaveBatch(db DB) *leaveBatch {
	return &leaveBatch{
		requests:  rowBatch{db: db, cols: 17, head: `INSERT INTO leave_requests(id,employee_id,kind,start_date,end_date,days,status,reason,created_at,decided_by,decided_at,decision_comment,half_start,half_end,amount_c,needs_certificate,updated_at)`},
		days:      rowBatch{db: db, cols: 6, head: `INSERT INTO leave_days(request_id,employee_id,day,type_code,department_id,part_c)`},
		steps:     rowBatch{db: db, cols: 7, head: `INSERT INTO approval_steps(id,subject,subject_id,position,label,quorum,due)`},
		approvers: rowBatch{db: db, cols: 6, head: `INSERT INTO approval_approvers(step_id,employee_id,acting_for,decision,decided_at,comment)`},
		request:   int64(count(db, `SELECT COALESCE(MAX(id),0) FROM leave_requests`)),
		step:      int64(count(db, `SELECT COALESCE(MAX(id),0) FROM approval_steps`)),
	}
}

// chain writes the steps of the newest request, as insertChain does for a live one.
func (b *leaveBatch) chain(plan []planStep, day string) error {
	due := addWorkingDays(day, 5)
	for i, st := range plan {
		b.step++
		if err := b.steps.add(b.step, "leave", b.request, i+1, st.label, "any", due); err != nil {
			return err
		}
		for _, a := range st.approvers {
			decision, at := "pending", any(nil)
			if a.decision != "" {
				decision, at = a.decision, a.at
			}
			if err := b.approvers.add(b.step, a.id, nullable(a.actingFor), decision, at, a.comment); err != nil {
				return err
			}
		}
	}
	return nil
}

// leave writes the days of the newest request.
func (b *leaveBatch) leave(e *leaveEmployee, typ string, days []workDay) error {
	for _, d := range days {
		if err := b.days.add(b.request, e.ID, d.Day, typ, e.DepartmentID, d.PartC); err != nil {
			return err
		}
	}
	return nil
}

func (b *leaveBatch) flush() error {
	for _, r := range []*rowBatch{&b.requests, &b.days, &b.steps, &b.approvers} {
		if err := r.flush(); err != nil {
			return err
		}
	}
	return nil
}
