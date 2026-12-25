package main

import (
	"database/sql"
	"fmt"
	"sort"
	"strconv"
	"strings"
)

// mod10 is the Luhn-style check digit of a KID body: weights 2 and 1 from the right.
func mod10(digits string) string {
	sum, w := 0, 2
	for i := len(digits) - 1; i >= 0; i-- {
		d := int(digits[i] - '0')
		p := d * w
		if p > 9 {
			p -= 9
		}
		sum += p
		if w == 2 {
			w = 1
		} else {
			w = 2
		}
	}
	return strconv.Itoa((10 - sum%10) % 10)
}

func onlyDigits(s string) string {
	var b strings.Builder
	for _, r := range s {
		if r >= '0' && r <= '9' {
			b.WriteRune(r)
		}
	}
	return b.String()
}

// kidFor is the payment reference of an invoice: the customer number (6 digits), the invoice
// sequence (7 digits) and a MOD10 check digit (plan 3.4). Customer `K-000007` and invoice
// `INV-000123` give 0000070000123 and its check digit.
func kidFor(customerNumber, invoiceNumber string) string {
	c, n := onlyDigits(customerNumber), onlyDigits(invoiceNumber)
	body := fmt.Sprintf("%06s%07s", lastN(c, 6), lastN(n, 7))
	body = strings.ReplaceAll(body, " ", "0")
	return body + mod10(body)
}

func lastN(s string, n int) string {
	if len(s) > n {
		return s[len(s)-n:]
	}
	return s
}

// issueCore numbers a draft, gives it its KID and posts receivables, revenue per account and
// VAT per code (generated lines that carry the code, so the VAT return finds them). It sets
// base_claim, the NOK value posted to receivables. The handler, the seed and the ticker all
// call it; the caller has checked the posting date and passes the period.
func issueCore(db DB, userID int64, at string, inv *Invoice, period int64) (string, error) {
	number, err := nextNumber(db, "invoice", "INV", 6)
	if err != nil {
		return "", err
	}
	ar, err := accountIDByKey(db, "ar")
	if err != nil {
		return "", err
	}
	sold, err := salesLines(db, inv.ID)
	if err != nil {
		return "", err
	}
	lines := append([]lineInput{{AccountID: ar, Debit: inv.Gross}}, sold...)
	pl := baseLines(lines, inv.RatePpm)
	id := inv.ID
	entryID, _, err := postEntry(db, entryHeader{At: at, Date: inv.IssueDate, PeriodID: period, Memo: "Invoice " + number + " " + inv.CustomerName,
		Currency: inv.Currency, RatePpm: inv.RatePpm, Source: "invoice", SourceID: &id, UserID: userID, CustomerID: inv.CustomerID}, pl)
	if err != nil {
		return "", err
	}
	if _, err := db.Exec(`UPDATE invoices SET number=?,kid=?,status='issued',entry_id=?,base_claim=?,base_settled=0,version=version+1,updated_at=? WHERE id=?`,
		number, kidFor(inv.Reference, number), entryID, pl[0].BaseDebit, at, id); err != nil {
		return "", err
	}
	return number, nil
}

// salesLines are the credits of an invoice or credit note: the net per revenue account and code, and
// the VAT per code as generated lines. Those of a credit note are negative.
func salesLines(db DB, doc int64) ([]lineInput, error) {
	type key struct {
		account int64
		code    string
	}
	rev := map[key]int64{}
	vat := map[string]int64{}
	vatBase := map[string]int64{}
	rows, err := db.Query(`SELECT COALESCE(account_id,(SELECT id FROM accounts WHERE code=?)),vat_code,net,vat FROM invoice_lines WHERE invoice_id=?`, codeRevenue, doc)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var acc, net, v int64
		var code string
		if err := rows.Scan(&acc, &code, &net, &v); err != nil {
			rows.Close()
			return nil, err
		}
		rev[key{acc, code}] += net
		vat[code] += v
		vatBase[code] += net
	}
	rows.Close()
	var lines []lineInput
	var keys []key
	for k := range rev {
		keys = append(keys, k)
	}
	sort.Slice(keys, func(i, j int) bool {
		if keys[i].account != keys[j].account {
			return keys[i].account < keys[j].account
		}
		return keys[i].code < keys[j].code
	})
	for _, k := range keys {
		if rev[k] != 0 {
			lines = append(lines, lineInput{AccountID: k.account, Credit: rev[k], VatCode: k.code})
		}
	}
	var codes []string
	for code, v := range vat {
		if v != 0 {
			codes = append(codes, code)
		}
	}
	sort.Strings(codes)
	for _, code := range codes {
		var acc sql.NullInt64
		if err := db.QueryRow(`SELECT account_id FROM vat_codes WHERE code=?`, code).Scan(&acc); err != nil || !acc.Valid {
			return nil, fail(500, "chartIncomplete", "The VAT code "+code+" has no VAT account.")
		}
		lines = append(lines, lineInput{AccountID: acc.Int64, Credit: vat[code], VatCode: code, vatBase: vatBase[code], generated: true})
	}
	return lines, nil
}

// backfillInvoiceBases gives seeded invoices their KID, base_claim and base_settled; the
// migration runs the same SQL on an existing database.
func backfillInvoiceBases(db DB) error {
	if _, err := db.Exec(invoiceBasesSQL); err != nil {
		return err
	}
	rows, err := db.Query(`SELECT i.id,i.number,c.number FROM invoices i JOIN customers c ON c.id=i.customer_id WHERE i.kind='invoice' AND i.number IS NOT NULL AND i.kid=''`)
	if err != nil {
		return err
	}
	type pair struct {
		id  int64
		kid string
	}
	var all []pair
	for rows.Next() {
		var id int64
		var n, cn string
		if err := rows.Scan(&id, &n, &cn); err != nil {
			rows.Close()
			return err
		}
		all = append(all, pair{id, kidFor(cn, n)})
	}
	rows.Close()
	for _, p := range all {
		if _, err := db.Exec(`UPDATE invoices SET kid=? WHERE id=?`, p.kid, p.id); err != nil {
			return err
		}
	}
	return nil
}

func loadInvoice(db DB, id int64, today string) (*Invoice, error) {
	inv, err := loadInvoiceHead(db, id, today)
	if err != nil {
		return nil, err
	}
	return inv, loadInvoiceDetail(db, inv)
}

// loadInvoiceHead reads the invoice row without its lines, payments and trail: enough for
// matchCore and payCoreFx, which run once per bank line in the full seed.
func loadInvoiceHead(db DB, id int64, today string) (*Invoice, error) {
	var inv Invoice
	row := db.QueryRow(`SELECT `+invoiceColumns+`,i.rate_ppm,i.credit_of,(SELECT MAX(k.id) FROM invoices k WHERE k.credit_of=i.id),i.entry_id,i.note,i.version,u.name,i.created_by,i.created_at,i.kid,i.base_claim,i.base_settled,c.number,COALESCE((SELECT o.number FROM invoices o WHERE o.id=i.credit_of),'')
FROM `+invoiceFrom+` JOIN users u ON u.id=i.created_by WHERE i.id=+?`, id)
	x := &inv.InvoiceRow
	err := row.Scan(append(x.dest(), &inv.RatePpm, &inv.CreditOf, &inv.CreditedBy, &inv.EntryID, &inv.Note, &inv.Revision, &inv.CreatedBy, &inv.CreatedByID, &inv.CreatedAt,
		&inv.Kid, &inv.BaseClaim, &inv.BaseSettle, &inv.Reference, &inv.CreditOfNo)...)
	if err == sql.ErrNoRows {
		return nil, fail(404, "notFound", "That invoice does not exist.")
	}
	if err != nil {
		return nil, err
	}
	x.derive(today)
	if inv.Kid == "" && x.Kind == "invoice" && x.Number != "" {
		inv.Kid = kidFor(inv.Reference, x.Number)
	}
	return &inv, nil
}

func loadInvoiceLines(db DB, inv *Invoice) error {
	rows, err := db.Query(`SELECT id,COALESCE((SELECT -SUM(k.quantity) FROM invoice_lines k WHERE k.credits_line_id=l.id),0),
 COALESCE((SELECT -SUM(k.net) FROM invoice_lines k WHERE k.credits_line_id=l.id),0),COALESCE((SELECT -SUM(k.vat) FROM invoice_lines k WHERE k.credits_line_id=l.id),0),
 description,quantity,unit_price,vat_bp,net,vat,vat_code,unit,discount_bp,product_id,account_id FROM invoice_lines l WHERE invoice_id=+? ORDER BY line_no`, inv.ID)
	if err != nil {
		return err
	}
	inv.Lines = []InvoiceLine{}
	for rows.Next() {
		var l InvoiceLine
		if err := rows.Scan(&l.ID, &l.Credited, &l.CreditedNet, &l.CreditedVat, &l.Description, &l.Quantity, &l.UnitPrice, &l.VatBp, &l.Net, &l.Vat, &l.VatCode, &l.Unit, &l.DiscountBp, &l.ProductID, &l.AccountID); err != nil {
			rows.Close()
			return err
		}
		inv.Lines = append(inv.Lines, l)
	}
	rows.Close()
	return rows.Err()
}

func loadInvoiceDetail(db DB, inv *Invoice) error {
	id := inv.ID
	if err := loadInvoiceLines(db, inv); err != nil {
		return err
	}
	prows, err := db.Query(`SELECT p.id,p.pay_date,p.amount,u.name,p.bank_txn_id,p.kind FROM payments p JOIN users u ON u.id=p.created_by WHERE p.invoice_id=+? ORDER BY p.id`, id)
	if err != nil {
		return err
	}
	inv.Payments = []Payment{}
	for prows.Next() {
		var p Payment
		if err := prows.Scan(&p.ID, &p.Date, &p.Amount, &p.By, &p.BankTxn, &p.Kind); err != nil {
			prows.Close()
			return err
		}
		inv.Payments = append(inv.Payments, p)
	}
	prows.Close()
	if inv.CreditNotes, err = creditNotesOf(db, id); err != nil {
		return err
	}
	if inv.Advance, err = advanceOf(db, inv.CustomerID); err != nil {
		return err
	}
	if inv.Reminders, err = loadReminders(db, `WHERE r.invoice_id=? ORDER BY r.id`, id); err != nil {
		return err
	}
	inv.Trail, err = trailOf(db, "invoice", id)
	return err
}
