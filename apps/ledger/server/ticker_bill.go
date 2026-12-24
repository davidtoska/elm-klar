package main

import "fmt"

// bill: a supplier's bill arrives, entered by System and submitted for approval (plan S27). It
// waits for a person, so at most eight may wait at a time; then the step is a web-shop order.
func (s *simulation) bill() error {
	waiting, err := scalar(s.db, `SELECT COUNT(*) FROM bills WHERE status='submitted'`)
	if err != nil {
		return err
	}
	if waiting >= 8 {
		return s.order()
	}
	var supplier, account int64
	var name string
	var days int
	err = s.db.QueryRow(`SELECT id,name,payment_days,default_account_id FROM suppliers WHERE active=1 AND country='NO' AND default_account_id IS NOT NULL AND default_vat_code='1'
 ORDER BY id LIMIT 1 OFFSET ?`, s.rng.Intn(8)).Scan(&supplier, &name, &days, &account)
	if err != nil {
		return s.order()
	}
	number, err := nextNumber(s.db, "bill", "BL", 6)
	if err != nil {
		return err
	}
	net := int64(4 * (20_000 + s.rng.Intn(120_000)))
	line := BillLine{Description: "Goods for resale", AccountID: account, VatCode: "1", Net: net, Vat: net / 4}
	due := parseDay(s.today).AddDate(0, 0, days).Format("2006-01-02")
	res, err := s.db.Exec(`INSERT INTO bills(number,supplier_id,supplier_ref,bill_date,due_date,net,vat,gross,status,entered_by,created_at,updated_at)
 VALUES(?,?,?,?,?,?,?,?,'draft',?,?,?)`, number, supplier, "E-"+number, s.today, due, net, net/4, net+net/4, s.sys.ID, s.at, s.at)
	if err != nil {
		return err
	}
	id, _ := res.LastInsertId()
	if _, _, err := saveBillLines(s.db, id, []BillLine{line}); err != nil {
		return err
	}
	b, err := loadBill(s.db, id, s.today)
	if err != nil {
		return err
	}
	if err := submitBillCore(s.db, s.at, b); err != nil {
		return fmt.Errorf("bill %s: %w", number, err)
	}
	pool, err := billPool(s.db, s.sys.ID, 1, 0)
	if err != nil {
		return err
	}
	var users []int64
	for _, p := range pool {
		users = append(users, p.UserID)
	}
	if err := s.notifyOnce(users, "bill.awaiting", map[string]any{"number": b.Number, "supplier": name, "amount": b.Gross}, "bill", id); err != nil {
		return err
	}
	return s.audit("bill.submit", "bill", id, number)
}
