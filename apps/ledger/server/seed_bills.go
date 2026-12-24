package main

import (
	"fmt"
	"time"
)

// The seed's bills (plan S26 and S27). Every second domestic
// goods purchase is a bill, approved and paid by its bank line; five approved bills of this month
// are unpaid, one of them overdue; six await approval. All of them go through the cores the
// handlers call.

// seedBill is one bill to write. A decided bill is approved by a controller, and by an
// administrator too when it reaches the threshold.
type seedBill struct {
	supplier      int64
	name          string
	ref           string
	date, due     string
	text          string
	account       int64
	vat           string
	net           int64
	kid           string
	author        int64
	memo          string
	at            string
	approve       bool
	firstApproved bool // submitted, and step 1 of 2 is decided
}

func (e *seedEnv) writeBill(in seedBill) (*Bill, error) {
	number, err := nextNumber(e.db, "bill", "BL", 6)
	if err != nil {
		return nil, err
	}
	tax := int64(0)
	if in.vat != "" {
		info, found, err := loadVat(e.db, in.vat)
		if err != nil {
			return nil, err
		}
		if found && info.Direction == "input" {
			tax = taxOnNet(in.net, info.RateBp)
		}
	}
	res, err := e.db.Exec(`INSERT INTO bills(number,supplier_id,supplier_ref,bill_date,due_date,memo,kid,net,vat,gross,status,entered_by,created_at,updated_at)
 VALUES(?,?,?,?,?,?,?,?,?,?,'draft',?,?,?)`, number, in.supplier, in.ref, in.date, in.due, in.memo, in.kid, in.net, tax, in.net+tax, in.author, in.at, in.at)
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	line := BillLine{Description: in.text, AccountID: in.account, VatCode: in.vat, Net: in.net, Vat: tax}
	if _, _, err := saveBillLines(e.db, id, []BillLine{line}); err != nil {
		return nil, err
	}
	b := &Bill{ID: id, Number: number, SupplierID: in.supplier, SupplierName: in.name, SupplierRef: in.ref, BillDate: in.date, DueDate: in.due,
		Net: in.net, Vat: tax, Gross: in.net + tax, Status: "draft", EnteredBy: in.author, Lines: []BillLine{line}}
	steps := 1
	if b.Gross >= e.billLimit {
		steps = 2
	}
	for step := 1; step <= steps; step++ {
		status, approver, decided := "pending", any(nil), ""
		if in.approve || (step == 1 && in.firstApproved) {
			status, approver, decided = "approved", e.ids["_kari"], in.at
			if step == 2 {
				approver = e.admin
			}
		}
		if _, err := e.db.Exec(`INSERT INTO bill_approvals(bill_id,step,round,approver_id,status,decided_at) VALUES(?,?,1,?,?,?)`, id, step, approver, status, decided); err != nil {
			return nil, err
		}
	}
	if err := writeAudit(e.db, &User{ID: in.author, Name: e.userName(in.author)}, e.today, "bill.submit", "bill", id, number); err != nil {
		return nil, err
	}
	if !in.approve {
		_, err := e.db.Exec(`UPDATE bills SET status='submitted' WHERE id=?`, id)
		b.Status = "submitted"
		return b, err
	}
	if err := approveBillCore(e.db, e.ids["_kari"], in.at, b); err != nil {
		return nil, seedErr("bill "+number, err)
	}
	b.Status, b.Outstanding = "approved", b.Gross
	return b, nil
}

func (e *seedEnv) userName(id int64) string {
	if id == e.ids["_kari"] {
		return demoUsers[2].Name
	}
	return nameOf(id, e.anna, e.ola)
}

// billPurchase is a goods purchase as a bill of the same month, paid by a bank line on date.
func (e *seedEnv) billPurchase(date time.Time, net int64, account, who string, author int64) error {
	if err := e.tick(e.day(date), 2); err != nil {
		return err
	}
	e.billNo++
	billed := date.AddDate(0, 0, -(2 + e.billNo%12))
	if start := monthStart(date); billed.Before(start) {
		billed = start
	}
	kid := ""
	if e.billNo%10 < 7 {
		kid = fmt.Sprintf("%07d", 4_000_000+e.billNo*37)
		kid += mod10(kid)
	}
	b, err := e.writeBill(seedBill{supplier: e.suppliers[who], name: who, ref: fmt.Sprintf("%d", 20_000+e.billNo), date: e.day(billed), due: e.day(date.AddDate(0, 0, e.billNo%3)),
		text: "Goods for resale", account: e.ids[account], vat: "1", net: net, kid: kid, author: author, at: billed.Add(10 * time.Hour).Format(time.RFC3339), approve: true})
	if err != nil {
		return err
	}
	ln, err := e.addLine(1, e.day(date), -b.Gross, who+" invoice", b.SupplierRef, kid, who)
	if err != nil {
		return err
	}
	return matchCore(e.db, author, e.at, ln, []matchPart{{Kind: "bill_payment", BillID: b.ID, Amount: -b.Gross}}, 0)
}

// seedBills adds the bills around today: five approved and unpaid, six awaiting approval. One of
// the six was entered by Kari herself, one waits for its first of two approvals and one for its
// second.
func (e *seedEnv) seedBills() error {
	stamp := e.today.AddDate(0, 0, -3).Format(time.RFC3339)
	start := monthStart(e.today)
	run := map[int64]int64{} // two of the five wait in payment run PR-000001
	for i, dueIn := range []int{-2, 2, 5, 14, 30} {
		who := domesticSuppliers[(i*3+1)%len(domesticSuppliers)]
		billed := e.today.AddDate(0, 0, -(4 + 2*i))
		if billed.Before(start) {
			billed = start
		}
		due := e.today.AddDate(0, 0, dueIn)
		if due.Before(billed) {
			due = billed
		}
		kid := fmt.Sprintf("%07d", 7_100_000+i*411)
		b, err := e.writeBill(seedBill{supplier: e.suppliers[who], name: who, ref: fmt.Sprintf("U-%d", 3100+i), date: e.day(billed), due: e.day(due), text: "Goods for resale",
			account: e.ids["4300"], vat: "1", net: int64(184_000+i*96_000) / 4 * 4, kid: kid + mod10(kid), author: e.actors[i%2], at: stamp, approve: true})
		if err != nil {
			return err
		}
		if i == 1 || i == 2 {
			run[b.ID] = b.Gross
		}
	}
	if _, _, err := paymentRunCore(e.db, e.anna, stamp, e.day(e.today.AddDate(0, 0, 2)), 1, run); err != nil {
		return err
	}
	for i := 0; i < 6; i++ {
		who := domesticSuppliers[i]
		in := seedBill{supplier: e.suppliers[who], name: who, ref: fmt.Sprintf("F-%d", 5000+i), date: e.day(e.today.AddDate(0, 0, -3-i)), due: e.day(e.today.AddDate(0, 0, 11+i)),
			text: "Goods for resale", account: e.ids["4300"], vat: "1", net: int64(250_000+i*137_000) / 4 * 4, author: e.actors[0], memo: "Awaiting approval", at: stamp}
		switch i {
		case 3:
			in.author = e.ids["_kari"]
		case 4:
			in.net, in.memo = e.billLimit, "Winter stock, needs two approvals"
		case 5:
			in.net, in.memo, in.firstApproved = e.billLimit*3/2, "Deck equipment, waits for the second approval", true
		}
		if _, err := e.writeBill(in); err != nil {
			return err
		}
	}
	return nil
}

// loadBillFacts reads what the bills of the seed need: the supplier ids by name, the threshold and
// the administrator who decides the second step.
func (e *seedEnv) loadBillFacts() error {
	e.suppliers = map[string]int64{}
	rows, err := e.db.Query(`SELECT name,MIN(id) FROM suppliers GROUP BY name`)
	if err != nil {
		return err
	}
	for rows.Next() {
		var name string
		var id int64
		if err := rows.Scan(&name, &id); err != nil {
			rows.Close()
			return err
		}
		e.suppliers[name] = id
	}
	rows.Close()
	if e.billLimit, err = billThreshold(e.db); err != nil {
		return err
	}
	return e.db.QueryRow(`SELECT id FROM users WHERE role=? AND active=1 ORDER BY id LIMIT 1`, roleAdmin).Scan(&e.admin)
}
