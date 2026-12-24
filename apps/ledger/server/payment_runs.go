package main

import (
	"database/sql"
	"fmt"
	"maps"
	"slices"
	"strings"
)

// Payment runs (plan S36): approved bills are chosen for payment on a day, and the run gives the file
// the bank is told by. A run posts nothing. The bill is paid when the bank line arrives, which the match
// engine then suggests with score 95; until then the bill cannot be put in another run.

const paymentRunsSQL = `
CREATE TABLE payment_runs(
  id INTEGER PRIMARY KEY, number TEXT NOT NULL UNIQUE, pay_date TEXT NOT NULL,
  bank_account_id INTEGER NOT NULL REFERENCES bank_accounts(id), total INTEGER NOT NULL CHECK(total>0),
  created_by INTEGER NOT NULL REFERENCES users(id), created_at TEXT NOT NULL,
  cancelled_by INTEGER REFERENCES users(id), cancelled_at TEXT NOT NULL DEFAULT '');
CREATE TABLE payment_run_items(
  run_id INTEGER NOT NULL REFERENCES payment_runs(id), bill_id INTEGER NOT NULL REFERENCES bills(id),
  amount INTEGER NOT NULL CHECK(amount>0), PRIMARY KEY(run_id,bill_id));
CREATE INDEX payment_run_items_bill ON payment_run_items(bill_id);
`

const (
	maxRunBills = 200
	// scheduledRun is the number of the run a bill b waits in, '' for none.
	scheduledRun = `COALESCE((SELECT r.number FROM payment_run_items x JOIN payment_runs r ON r.id=x.run_id WHERE x.bill_id=b.id AND r.cancelled_at='' ORDER BY r.id DESC LIMIT 1),'')`
	payableBills = `b.status='approved' AND b.gross>b.paid_amount`
)

// PayableBill is an approved bill with something left to pay. Problem is why it cannot be put in a run:
// noAccount when the supplier has no bank account, else empty.
type PayableBill struct {
	ID           int64  `json:"id"`
	Number       string `json:"number"`
	SupplierID   int64  `json:"supplierId"`
	SupplierName string `json:"supplierName"`
	SupplierRef  string `json:"supplierRef"`
	DueDate      string `json:"dueDate"`
	Overdue      bool   `json:"overdue"`
	Account      string `json:"account"`
	Kid          string `json:"kid"`
	Outstanding  int64  `json:"outstanding"`
	Problem      string `json:"problem"`
}

// RunItem is one bill of a run. State is waiting, paid, or gone when the bill was reversed.
type RunItem struct {
	BillID       int64  `json:"billId"`
	Number       string `json:"number"`
	SupplierName string `json:"supplierName"`
	SupplierRef  string `json:"supplierRef"`
	Account      string `json:"account"`
	Kid          string `json:"kid"`
	Amount       int64  `json:"amount"`
	State        string `json:"state"`
}

// PaymentRun is a run with its bills. State is waiting while a bill waits for the bank, else paid; a
// run that was taken back is cancelled.
type PaymentRun struct {
	ID        int64     `json:"id"`
	Number    string    `json:"number"`
	PayDate   string    `json:"payDate"`
	BankName  string    `json:"bankName"`
	BankNb    string    `json:"bankNameNb"`
	BankNo    string    `json:"bankAccountNo"`
	Total     int64     `json:"total"`
	CreatedBy string    `json:"createdBy"`
	State     string    `json:"state"`
	Paid      int       `json:"paidCount"`
	Items     []RunItem `json:"items"`
}

// payableNow answers what can be paid: the approved bills in no run, the first due first, and the bank
// accounts in kroner with their balance and what earlier runs will still take from them.
func payableNow(c *Ctx) (any, error) {
	rows, err := c.db.Query(`SELECT b.id,b.number,b.supplier_id,s.name,b.supplier_ref,b.due_date,b.due_date<?,CASE WHEN s.bank_account_no<>'' THEN s.bank_account_no ELSE s.iban END,b.kid,b.gross-b.paid_amount
 FROM bills b JOIN suppliers s ON s.id=b.supplier_id WHERE `+payableBills+` AND `+scheduledRun+`='' ORDER BY b.due_date,b.id LIMIT 500`, c.today)
	if err != nil {
		return nil, err
	}
	bills := []PayableBill{}
	for rows.Next() {
		var b PayableBill
		if err := rows.Scan(&b.ID, &b.Number, &b.SupplierID, &b.SupplierName, &b.SupplierRef, &b.DueDate, &b.Overdue, &b.Account, &b.Kid, &b.Outstanding); err != nil {
			rows.Close()
			return nil, err
		}
		if b.Account == "" {
			b.Problem = "noAccount"
		}
		bills = append(bills, b)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return nil, err
	}
	type payer struct {
		ID        int64  `json:"id"`
		Name      string `json:"name"`
		NameNb    string `json:"nameNb"`
		Balance   int64  `json:"balance"`
		Scheduled int64  `json:"scheduled"`
	}
	accounts := []payer{}
	banks, err := c.db.Query(`SELECT k.id,k.name,k.name_nb,(SELECT COALESCE(SUM(base_debit-base_credit),0) FROM journal_lines WHERE account_id=k.account_id),
 (SELECT COALESCE(SUM(MIN(x.amount,b.gross-b.paid_amount)),0) FROM payment_runs r JOIN payment_run_items x ON x.run_id=r.id JOIN bills b ON b.id=x.bill_id
  WHERE r.bank_account_id=k.id AND r.cancelled_at='' AND ` + payableBills + `)
 FROM bank_accounts k WHERE k.active=1 AND k.currency='NOK' ORDER BY k.id`)
	if err != nil {
		return nil, err
	}
	defer banks.Close()
	for banks.Next() {
		var p payer
		if err := banks.Scan(&p.ID, &p.Name, &p.NameNb, &p.Balance, &p.Scheduled); err != nil {
			return nil, err
		}
		accounts = append(accounts, p)
	}
	return map[string]any{"today": c.today, "bills": bills, "accounts": accounts}, banks.Err()
}

func createPaymentRun(c *Ctx) (any, error) {
	var in struct {
		PayDate       string  `json:"payDate"`
		BankAccountID int64   `json:"bankAccountId"`
		BillIDs       []int64 `json:"billIds"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	v := fieldErrors{}
	switch {
	case !validDate(in.PayDate):
		v.add("payDate", "Enter a date as YYYY-MM-DD.")
	case in.PayDate < c.today:
		v.add("payDate", "The payment date cannot be in the past.")
	case in.PayDate > parseDay(c.today).AddDate(1, 0, 0).Format(dayFormat):
		v.add("payDate", "The payment date is at most a year ahead.")
	}
	var ok int
	if err := c.db.QueryRow(`SELECT COUNT(*) FROM bank_accounts WHERE id=? AND active=1 AND currency='NOK'`, in.BankAccountID).Scan(&ok); err != nil {
		return nil, err
	}
	if ok == 0 {
		v.add("bankAccountId", "Choose the bank account to pay from.")
	}
	if len(in.BillIDs) == 0 {
		v.add("billIds", "Choose at least one bill.")
	} else if len(in.BillIDs) > maxRunBills {
		v.add("billIds", "Pay at most 200 bills in one run.")
	}
	if e := v.err(); e != nil {
		return nil, e
	}
	var total int64
	amounts := map[int64]int64{}
	for _, id := range in.BillIDs {
		if _, twice := amounts[id]; twice {
			continue
		}
		b, err := loadBill(c.db, id, c.today)
		if err != nil {
			return nil, err
		}
		var account, run string
		if err := c.db.QueryRow(`SELECT s.bank_account_no||s.iban,`+scheduledRun+` FROM bills b JOIN suppliers s ON s.id=b.supplier_id WHERE b.id=?`, id).Scan(&account, &run); err != nil {
			return nil, err
		}
		switch {
		case b.Status != "approved" || b.Outstanding <= 0:
			return nil, fail(409, "notPayable", c.say("Bill ", "Regning ")+b.Number+c.say(" is not waiting for payment.", " venter ikke på betaling."))
		case run != "":
			return nil, fail(409, "alreadyScheduled", c.say("Bill ", "Regning ")+b.Number+c.say(" is in payment run ", " er i betalingskjøring ")+run+".")
		case account == "":
			return nil, fail(409, "noAccount", b.SupplierName+c.say(" has no bank account number.", " har ikke noe kontonummer."))
		}
		amounts[id] = b.Outstanding
		total += b.Outstanding
	}
	id, number, err := paymentRunCore(c.db, c.user.ID, c.stamp(), in.PayDate, in.BankAccountID, amounts)
	if err != nil {
		return nil, err
	}
	for bill, amount := range amounts {
		if err := c.audit("bill.schedule", "bill", bill, number+", "+in.PayDate+", "+minor(amount)+" NOK"); err != nil {
			return nil, err
		}
	}
	bills := "bills"
	if len(amounts) == 1 {
		bills = "bill"
	}
	if err := c.audit("paymentrun.create", "payment_run", id, fmt.Sprintf("%s, %d %s, %s NOK", number, len(amounts), bills, minor(total))); err != nil {
		return nil, err
	}
	c.status = 201
	return loadPaymentRun(c.db, id)
}

// paymentRunCore writes a run of checked bills, by bill id, for the handler and the seed.
func paymentRunCore(db DB, userID int64, at, payDate string, bankAccount int64, amounts map[int64]int64) (int64, string, error) {
	number, err := nextNumber(db, "payment_run", "PR", 6)
	if err != nil {
		return 0, "", err
	}
	var total int64
	for _, amount := range amounts {
		total += amount
	}
	res, err := db.Exec(`INSERT INTO payment_runs(number,pay_date,bank_account_id,total,created_by,created_at) VALUES(?,?,?,?,?,?)`,
		number, payDate, bankAccount, total, userID, at)
	if err != nil {
		return 0, "", err
	}
	id, _ := res.LastInsertId()
	for _, bill := range slices.Sorted(maps.Keys(amounts)) {
		if _, err := db.Exec(`INSERT INTO payment_run_items(run_id,bill_id,amount) VALUES(?,?,?)`, id, bill, amounts[bill]); err != nil {
			return 0, "", err
		}
	}
	return id, number, nil
}

const runSelect = `SELECT r.id,r.number,r.pay_date,k.name,k.name_nb,k.bank_account_no,r.total,u.name,r.cancelled_at<>''
 FROM payment_runs r JOIN bank_accounts k ON k.id=r.bank_account_id JOIN users u ON u.id=r.created_by `

// paymentRuns reads runs by the end of a query, each with its bills.
func paymentRuns(db DB, where string, args ...any) ([]PaymentRun, error) {
	rows, err := db.Query(runSelect+where, args...)
	if err != nil {
		return nil, err
	}
	out := []PaymentRun{}
	for rows.Next() {
		var r PaymentRun
		var cancelled bool
		if err := rows.Scan(&r.ID, &r.Number, &r.PayDate, &r.BankName, &r.BankNb, &r.BankNo, &r.Total, &r.CreatedBy, &cancelled); err != nil {
			rows.Close()
			return nil, err
		}
		if r.State = "paid"; cancelled {
			r.State = "cancelled"
		}
		out = append(out, r)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return nil, err
	}
	for i := range out {
		if err := fillRun(db, &out[i]); err != nil {
			return nil, err
		}
	}
	return out, nil
}

func fillRun(db DB, r *PaymentRun) error {
	rows, err := db.Query(`SELECT b.id,b.number,s.name,b.supplier_ref,CASE WHEN s.bank_account_no<>'' THEN s.bank_account_no ELSE s.iban END,b.kid,x.amount,
 CASE WHEN b.status<>'approved' THEN 'gone' WHEN b.paid_amount>=b.gross THEN 'paid' ELSE 'waiting' END
 FROM payment_run_items x JOIN bills b ON b.id=x.bill_id JOIN suppliers s ON s.id=b.supplier_id WHERE x.run_id=? ORDER BY s.name COLLATE NOCASE,b.id`, r.ID)
	if err != nil {
		return err
	}
	defer rows.Close()
	r.Items = []RunItem{}
	for rows.Next() {
		var x RunItem
		if err := rows.Scan(&x.BillID, &x.Number, &x.SupplierName, &x.SupplierRef, &x.Account, &x.Kid, &x.Amount, &x.State); err != nil {
			return err
		}
		switch x.State {
		case "paid":
			r.Paid++
		case "waiting":
			if r.State != "cancelled" {
				r.State = "waiting"
			}
		}
		r.Items = append(r.Items, x)
	}
	return rows.Err()
}

func loadPaymentRun(db DB, id int64) (*PaymentRun, error) {
	runs, err := paymentRuns(db, `WHERE r.id=?`, id)
	if err != nil {
		return nil, err
	}
	if len(runs) == 0 {
		return nil, fail(404, "notFound", "That payment run does not exist.")
	}
	return &runs[0], nil
}

// listPaymentRuns answers the fifty newest runs.
func listPaymentRuns(c *Ctx) (any, error) {
	runs, err := paymentRuns(c.db, `ORDER BY r.id DESC LIMIT 50`)
	return map[string]any{"items": runs}, err
}

func pathRun(c *Ctx) (*PaymentRun, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	return loadPaymentRun(c.db, id)
}

func getPaymentRun(c *Ctx) (any, error) { return pathRun(c) }

// cancelPaymentRun takes a run back while the bank has paid none of it, so its bills can be paid
// another way.
func cancelPaymentRun(c *Ctx) (any, error) {
	r, err := pathRun(c)
	if err != nil {
		return nil, err
	}
	if r.State != "waiting" || r.Paid > 0 {
		return nil, fail(409, "notCancellable", "Only a payment run that nothing of is paid can be cancelled.")
	}
	if _, err := c.db.Exec(`UPDATE payment_runs SET cancelled_by=?,cancelled_at=? WHERE id=?`, c.user.ID, c.stamp(), r.ID); err != nil {
		return nil, err
	}
	if err := c.audit("paymentrun.cancel", "payment_run", r.ID, r.Number); err != nil {
		return nil, err
	}
	return loadPaymentRun(c.db, r.ID)
}

// remittance is the file of a run: a line for each bill, with the account, the amount and the
// reference the supplier knows the payment by.
func remittance(c *Ctx) (any, error) {
	r, err := pathRun(c)
	if err != nil {
		return nil, err
	}
	if r.State == "cancelled" {
		return nil, fail(409, "cancelled", "This payment run is cancelled.")
	}
	header := []string{c.say("Payment date", "Betalingsdato"), c.say("From account", "Fra konto"), c.say("To account", "Til konto"), c.say("Supplier", "Leverandør"),
		"KID", c.say("Message", "Melding"), c.say("Amount (NOK)", "Beløp (NOK)")}
	rows := make([][]string, 0, len(r.Items))
	for _, x := range r.Items {
		message := ""
		if x.Kid == "" {
			message = c.say("Invoice ", "Faktura ") + x.SupplierRef
		}
		rows = append(rows, []string{r.PayDate, r.BankNo, x.Account, x.SupplierName, x.Kid, message, decimal(x.Amount)})
	}
	return c.statementCSV("payment-"+strings.ToLower(r.Number), header, rows)
}

// scheduledFor is the run a bill waits in, for its page; nil when it is in none.
func scheduledFor(db DB, bill int64) (*BillRun, error) {
	var r BillRun
	err := db.QueryRow(`SELECT r.id,r.number,r.pay_date FROM payment_run_items x JOIN payment_runs r ON r.id=x.run_id JOIN bills b ON b.id=x.bill_id
 WHERE x.bill_id=? AND r.cancelled_at='' AND `+payableBills+` ORDER BY r.id DESC LIMIT 1`, bill).Scan(&r.ID, &r.Number, &r.PayDate)
	if err == sql.ErrNoRows {
		return nil, nil
	}
	return &r, err
}

// BillRun names the payment run a bill waits in.
type BillRun struct {
	ID      int64  `json:"id"`
	Number  string `json:"number"`
	PayDate string `json:"payDate"`
}
