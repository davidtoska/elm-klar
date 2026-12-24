package main

import (
	"database/sql"
	"encoding/json"
	"fmt"
	"time"
)

// seedProposals makes one proposal of Henrik's that waits for his manager, and one new
// bank account that waits for Payroll, so both kinds stand in an Inbox of the demo.
func seedProposals(tx *sql.Tx, today time.Time) error {
	const lead, person, mover = 21, 13, 10
	at := today.AddDate(0, 0, -1).Add(9 * time.Hour).UTC().Format(time.RFC3339)
	day := today.Format(dateLayout)
	e, err := loadLeaveEmployee(tx, person)
	if err != nil {
		return err
	}
	cur, err := openJob(tx, person, day)
	if err != nil || cur.Level > 6 {
		return err
	}
	title, level := "Lead "+cur.Title, cur.Level+1
	in := changeInput{EffectiveFrom: today.AddDate(0, 2, 1-today.Day()).Format(dateLayout), Reason: "promotion", PayReason: "promotion", Title: &title, Level: &level,
		Note: "Has led the work on the new release since the spring."}
	change := proposalPayload{Change: &in, Diff: []diffRow{{"job", "title", cur.Title, title}, {"job", "level", fmt.Sprint(cur.Level), fmt.Sprint(level)}}}
	plan := withoutPerson(chainFrom(tx, e, managerOf(tx, lead), "manager_hr", true, day), lead)
	if err := seedRequest(tx, person, lead, "change", change, plan, at, day); err != nil {
		return err
	}
	var old string
	if err := tx.QueryRow(`SELECT bank_account FROM employees WHERE id=?`, mover).Scan(&old); err != nil || old == "" {
		return err
	}
	account := bankAccount("18134009127")
	bank := proposalPayload{BankAccount: account, Diff: []diffRow{{"bank", "bankAccount", old, account}}}
	return seedRequest(tx, mover, mover, "bank", bank, []planStep{{label: "Payroll", approvers: []planApprover{{id: 24}}}}, at, day)
}

func seedRequest(tx *sql.Tx, employee, by int64, kind string, p proposalPayload, plan []planStep, at, day string) error {
	raw, err := json.Marshal(p)
	if err != nil {
		return err
	}
	res, err := tx.Exec(`INSERT INTO change_requests(employee_id,kind,payload,requested_by,created_at) VALUES(?,?,?,?,?)`, employee, kind, string(raw), by, at)
	if err != nil {
		return err
	}
	id, _ := res.LastInsertId()
	_, err = insertChainOf(tx, kind, id, plan, day)
	return err
}
