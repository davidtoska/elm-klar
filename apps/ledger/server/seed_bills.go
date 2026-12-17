package main

import (
	"fmt"
	"time"
)

// seedBills puts six bills awaiting approval into the demo (plan S26): entered by the first
// actor, submitted, not yet posted, so no balance changes. The posting of approved bills and the
// payment of purchases from the bank stay with the earlier seed (S17).
func (e *seedEnv) seedBills() error {
	rows, err := e.db.Query(`SELECT id,payment_days,default_account_id,default_vat_code FROM suppliers WHERE active=1 AND default_account_id IS NOT NULL AND country='NO' ORDER BY id LIMIT 6`)
	if err != nil {
		return err
	}
	type pick struct {
		id, days, account int64
		vat               string
	}
	var picks []pick
	for rows.Next() {
		var p pick
		if err := rows.Scan(&p.id, &p.days, &p.account, &p.vat); err != nil {
			rows.Close()
			return err
		}
		picks = append(picks, p)
	}
	rows.Close()
	at := e.today.AddDate(0, 0, -3)
	for i, p := range picks {
		number, err := nextNumber(e.db, "bill", "BL", 6)
		if err != nil {
			return err
		}
		net, tax := int64(250000+i*137000)/4*4, int64(0)
		if p.vat != "" {
			if info, found, err := loadVat(e.db, p.vat); err != nil {
				return err
			} else if found && info.Direction == "input" {
				tax = taxOnNet(net, info.RateBp)
			} else {
				p.vat = ""
			}
		}
		date := at.AddDate(0, 0, -i).Format("2006-01-02")
		due := at.AddDate(0, 0, int(p.days)-i).Format("2006-01-02")
		stamp := at.Format(time.RFC3339)
		res, err := e.db.Exec(`INSERT INTO bills(number,supplier_id,supplier_ref,bill_date,due_date,memo,net,vat,gross,status,entered_by,created_at,updated_at)
 VALUES(?,?,?,?,?,?,?,?,?,'submitted',?,?,?)`, number, p.id, fmt.Sprintf("F-%d", 5000+i), date, due, "Awaiting approval", net, tax, net+tax, e.actors[0], stamp, stamp)
		if err != nil {
			return err
		}
		id, _ := res.LastInsertId()
		if _, err := e.db.Exec(`INSERT INTO bill_lines(bill_id,line_no,description,account_id,vat_code,net,vat) VALUES(?,1,?,?,?,?,?)`, id, "Purchase", p.account, p.vat, net, tax); err != nil {
			return err
		}
		if _, err := e.db.Exec(`INSERT INTO bill_approvals(bill_id,step,status) VALUES(?,1,'pending')`, id); err != nil {
			return err
		}
	}
	return nil
}
