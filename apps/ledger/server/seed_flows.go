package main

import (
	"fmt"
	"math/rand"
	"sort"
	"time"
)

// seedEnv is what the seed's flows share. Every document is posted through the cores the
// handlers call (issueCore, payCoreFx through matchCore, postEntry), so the seed cannot hold a
// state the rules forbid (S17).
type seedEnv struct {
	db        DB
	today     time.Time
	rng       *rand.Rand
	size      seedSize
	ids       map[string]int64
	periodIDs map[string]int64
	actors    []int64
	anna, ola int64
	rolf      int64
	at        string
	lineNo    int
	allocated bool
	// bills (seed_bills.go)
	suppliers map[string]int64
	billLimit int64
	billNo    int
	admin     int64
}

func (e *seedEnv) day(t time.Time) string { return t.Format("2006-01-02") }

// weekday moves a Saturday or Sunday to the Monday after, or the Friday before when that is
// after today.
func (e *seedEnv) weekday(t time.Time) time.Time {
	for t.Weekday() == time.Saturday || t.Weekday() == time.Sunday {
		t = t.AddDate(0, 0, 1)
	}
	for t.After(e.today) {
		t = t.AddDate(0, 0, -1)
		for t.Weekday() == time.Saturday || t.Weekday() == time.Sunday {
			t = t.AddDate(0, 0, -1)
		}
		break
	}
	return t
}

// addLine inserts an open bank line on a bank account (1 operating, 2 savings).
func (e *seedEnv) addLine(account int64, date string, amount int64, desc, ref, kid, who string) (*lineCtx, error) {
	e.lineNo++
	res, err := e.db.Exec(`INSERT INTO bank_transactions(txn_date,description,reference,amount,currency,bank_account_id,kid,counterparty,fingerprint) VALUES(?,?,?,?,'NOK',?,?,?,?)`,
		date, desc, ref, amount, account, kid, who, fmt.Sprintf("seed-%d", e.lineNo))
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	return loadLine(e.db, id)
}

// bankEntry is a purchase, a salary, a fee: a bank line matched at once with kind entry.
func (e *seedEnv) bankEntry(date string, amount int64, desc, who, account, vatCode string, user int64) error {
	if err := e.tick(date, 1); err != nil {
		return err
	}
	ln, err := e.addLine(1, date, amount, desc, "", "", who)
	if err != nil {
		return err
	}
	if err := matchCore(e.db, user, e.at, ln, []matchPart{{Kind: "entry", AccountID: e.ids[account], Amount: amount, VatCode: vatCode, Memo: desc}}, 0); err != nil {
		return seedErr(fmt.Sprintf("%s %s %d", date, desc, amount), err)
	}
	return nil
}

// bankParts matches one line with several entry parts.
func (e *seedEnv) bankParts(date string, desc, who string, parts []matchPart, user int64) error {
	if err := e.tick(date, len(parts)); err != nil {
		return err
	}
	var sum int64
	for i := range parts {
		parts[i].Kind = "entry"
		parts[i].AccountID = e.ids[parts[i].AccountCode]
		parts[i].AccountCode = ""
		sum += parts[i].Amount
	}
	ln, err := e.addLine(1, date, sum, desc, "", "", who)
	if err != nil {
		return err
	}
	return matchCore(e.db, user, e.at, ln, parts, 0)
}

func (e *seedEnv) transfer(date string, amount int64, user int64) error {
	if err := e.tick(date, 1); err != nil {
		return err
	}
	out, err := e.addLine(1, date, -amount, "Transfer to savings", "", "", "")
	if err != nil {
		return err
	}
	in, err := e.addLine(2, date, amount, "Transfer from operating account", "", "", "")
	if err != nil {
		return err
	}
	return matchCore(e.db, user, e.at, out, []matchPart{{Kind: "transfer", OtherLine: in.ID, Amount: -amount}}, 0)
}

type seedCustomer struct {
	id       int64
	number   string
	name     string
	currency string
	country  string
	days     int
	habit    int // 0 early, 1 on time, 2 late, 3 very late, 4 chronic
}

type invSpec struct {
	customer int
	date     time.Time
	lines    []invoiceLineInput
	reserve  bool
}

// issueSpec creates the draft row and issues it through issueCore. It returns the invoice.
func (e *seedEnv) issueSpec(i int, sp invSpec, c seedCustomer, catalogue []catalogueProduct) (*Invoice, error) {
	actor := e.actors[i%2]
	date := e.day(sp.date)
	if err := e.tick(date, 1); err != nil {
		return nil, err
	}
	rate, _, _, err := rateOnOrBefore(e.db, c.currency, date)
	if err != nil {
		return nil, err
	}
	lines, net, vat := priced(sp.lines)
	useProducts(lines, catalogue, i)
	due := sp.date.AddDate(0, 0, c.days)
	res, err := e.db.Exec(`INSERT INTO invoices(kind,customer_id,issue_date,due_date,currency,rate_ppm,status,net,vat,gross,created_by,created_at,updated_at)
VALUES('invoice',?,?,?,?,?,'draft',?,?,?,?,?,?)`, c.id, date, e.day(due), c.currency, rate, net, vat, net+vat, actor, e.at, e.at)
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err := saveLines(e.db, id, lines); err != nil {
		return nil, err
	}
	inv, err := loadInvoice(e.db, id, "")
	if err != nil {
		return nil, err
	}
	number, err := issueCore(e.db, actor, e.at, inv, e.periodIDs[date[:7]])
	if err != nil {
		return nil, err
	}
	if err := writeAudit(e.db, &User{ID: actor, Name: nameOf(actor, e.anna, e.ola)}, e.today, "invoice.issue", "invoice", id, number); err != nil {
		return nil, err
	}
	// The issued invoice differs from the draft just loaded only in what issueCore wrote; read
	// those columns back instead of a second loadInvoice (lines, payments, trail), which was a
	// third of the full seed's reads (S17 speed).
	var entryID int64
	if err := e.db.QueryRow(`SELECT entry_id,kid,base_claim,status FROM invoices WHERE id=?`, id).Scan(&entryID, &inv.Kid, &inv.BaseClaim, &inv.Status); err != nil {
		return nil, err
	}
	inv.Number, inv.EntryID, inv.BaseSettle, inv.Revision = number, &entryID, 0, inv.Revision+1
	inv.Outstanding, inv.Overdue = inv.Gross-inv.Paid, inv.DueDate < e.day(e.today)
	return inv, nil
}

// credit posts a full credit note for an unpaid invoice, as the handler does.
func (e *seedEnv) credit(inv *Invoice, date time.Time, user int64) error {
	d := e.day(date)
	if err := e.tick(d, 1); err != nil {
		return err
	}
	number, err := nextNumber(e.db, "credit", "CN", 6)
	if err != nil {
		return err
	}
	res, err := e.db.Exec(`INSERT INTO invoices(number,kind,customer_id,issue_date,due_date,currency,rate_ppm,status,net,vat,gross,credit_of,note,created_by,created_at,updated_at)
VALUES(?,'credit_note',?,?,?,?,?,'issued',?,?,?,?,?,?,?,?)`, number, inv.CustomerID, d, d, inv.Currency, inv.RatePpm, -inv.Net, -inv.Vat, -inv.Gross, inv.ID, "Agreed reduction", user, e.at, e.at)
	if err != nil {
		return err
	}
	cid, _ := res.LastInsertId()
	neg := make([]InvoiceLine, len(inv.Lines))
	for i, l := range inv.Lines {
		neg[i] = InvoiceLine{Description: l.Description, Quantity: -l.Quantity, UnitPrice: l.UnitPrice, VatBp: l.VatBp, Net: -l.Net, Vat: -l.Vat, VatCode: l.VatCode,
			Unit: l.Unit, DiscountBp: l.DiscountBp, ProductID: l.ProductID, AccountID: l.AccountID}
	}
	if err := saveLines(e.db, cid, neg); err != nil {
		return err
	}
	orig, err := loadEntry(e.db, *inv.EntryID)
	if err != nil {
		return err
	}
	mirror := make([]postLine, len(orig.Rows))
	for i, l := range orig.Rows {
		mirror[i] = postLine{Account: l.AccountID, Debit: l.Credit, Credit: l.Debit, BaseDebit: l.BaseCredit, BaseCredit: l.BaseDebit, VatCode: l.VatCode, Generated: l.Generated}
	}
	entryID, _, err := postEntry(e.db, entryHeader{At: e.at, Date: d, PeriodID: e.periodIDs[d[:7]], Memo: "Credit note " + number + " for " + inv.Number,
		Currency: inv.Currency, RatePpm: inv.RatePpm, Source: "credit_note", SourceID: &cid, UserID: user, CustomerID: inv.CustomerID}, mirror)
	if err != nil {
		return err
	}
	if _, err := e.db.Exec(`UPDATE invoices SET entry_id=? WHERE id=?`, entryID, cid); err != nil {
		return err
	}
	if _, err := e.db.Exec(`UPDATE invoices SET status='credited',credited_amount=gross,base_settled=base_claim WHERE id=?`, inv.ID); err != nil {
		return err
	}
	return writeAudit(e.db, &User{ID: user, Name: nameOf(user, e.anna, e.ola)}, e.today, "invoice.credit", "invoice", inv.ID, number)
}

// pay settles an invoice through a bank line and matchCore. A foreign invoice is paid in NOK at the
// rate of the day, within 2 % of the invoice rate, so the match books the exchange difference.
// how: 0 KID (85 %), 1 invoice number in the text (10 %), 2 nothing but the name (5 %).
func (e *seedEnv) pay(inv *Invoice, date time.Time, amount int64, how int, user int64) error {
	d := e.day(date)
	if err := e.tick(d, 1); err != nil {
		return err
	}
	amt := amount
	if inv.Currency != "NOK" {
		rate, _, found, err := rateOnOrBefore(e.db, inv.Currency, d)
		if err != nil || !found {
			return err
		}
		amt = toBase(inv.Outstanding, rate)
		amt += amt * int64(e.rng.Intn(41)-20) / 1000
		amount = amt
	}
	kid, ref := "", ""
	switch how {
	case 0:
		kid = inv.Kid
	case 1:
		ref = inv.Number
	}
	ln, err := e.addLine(1, d, amt, "Incoming payment "+inv.CustomerName, ref, kid, inv.CustomerName)
	if err != nil {
		return err
	}
	return matchCore(e.db, user, e.at, ln, []matchPart{{Kind: "payment", InvoiceID: inv.ID, Amount: amount}}, 0)
}

var habitDelay = [5][2]int{{-8, -1}, {0, 3}, {10, 25}, {30, 45}, {55, 95}}

// seedInvoices posts the invoices, their payments and credit notes in date order.
func (e *seedEnv) seedInvoices(customers []seedCustomer, catalogue []catalogueProduct) ([]*Invoice, error) {
	scale := e.size.scale
	n, nTop := 40, 5
	if scale == 1 {
		n, nTop = 16000, 20
	}
	first := monthStart(e.today).AddDate(0, -23, 0)
	round := func(v int64) int64 { return v / 100 * 100 }
	mkLines := func(c seedCustomer, domestic bool) []invoiceLineInput {
		var lines []invoiceLineInput
		for k := 0; k < 1+e.rng.Intn(4); k++ {
			bp := 2500
			switch {
			case c.country != "NO":
				bp = 0
			case e.rng.Intn(10) == 0:
				bp = []int{0, 1200, 1500}[e.rng.Intn(3)]
			}
			price := round(20_000 + e.rng.Int63n(480_000))
			if c.currency != "NOK" {
				price = round(price / 10)
			}
			lines = append(lines, invoiceLineInput{Description: lineTexts[e.rng.Intn(len(lineTexts))], Quantity: int64(1 + e.rng.Intn(5)), UnitPrice: price, VatBp: bp})
		}
		return lines
	}
	pick := func() int {
		for {
			var i int
			if e.rng.Intn(100) < 60 {
				i = e.rng.Intn(nTop)
			} else {
				i = nTop + e.rng.Intn(len(customers)-nTop)
			}
			if i != 4 && i != 5 {
				return i
			}
		}
	}
	var specs []invSpec
	for i := 0; i < n; i++ {
		ci := pick()
		switch i % 12 {
		case 3:
			ci = 7 // C-00008, USD
		case 5:
			ci = 6 // C-00007, EUR
		}
		// Every month has revenue; it rises in November and December and falls in July. The small
		// seed walks the months in turn, the full one draws them with these weights.
		mi := i % 24
		if e.size.scale == 1 {
			for {
				mi = e.rng.Intn(24)
				w := 10
				switch first.AddDate(0, mi, 0).Month() {
				case time.July:
					w = 5
				case time.November, time.December:
					w = 15
				}
				if e.rng.Intn(15) < w {
					break
				}
			}
		}
		ms := first.AddDate(0, mi, 0)
		d := ms.AddDate(0, 0, e.rng.Intn(28))
		if d.After(e.today) {
			d = e.today
		}
		specs = append(specs, invSpec{customer: ci, date: e.weekday(d), lines: mkLines(customers[ci], false)})
	}
	// Open receivables the demo state needs (README): invoices of C-00005 (two), nine for the KID
	// lines, one overpaid, three registered by hand. They stay unpaid until the state step.
	for k := 0; k < 17; k++ {
		ci := 4
		if k >= 2 {
			for ci = pick(); customers[ci].country != "NO"; ci = pick() {
			}
		}
		specs = append(specs, invSpec{customer: ci, date: e.weekday(e.today.AddDate(0, 0, -(4 + 2*k))), lines: mkLines(customers[ci], true), reserve: true})
	}
	sort.SliceStable(specs, func(i, j int) bool { return specs[i].date.Before(specs[j].date) })
	var reserve []*Invoice
	for i, sp := range specs {
		c := customers[sp.customer]
		inv, err := e.issueSpec(i, sp, c, catalogue)
		if err != nil {
			return nil, err
		}
		if sp.reserve {
			reserve = append(reserve, inv)
			continue
		}
		user := e.actors[i%2]
		due := sp.date.AddDate(0, 0, c.days)
		age := int(e.today.Sub(due).Hours() / 24)
		if age > 25 && (e.rng.Intn(100) < 3 || i%13 == 4) {
			if err := e.credit(inv, e.weekday(sp.date.AddDate(0, 0, 5+e.rng.Intn(15))), user); err != nil {
				return nil, err
			}
			continue
		}
		hd := habitDelay[c.habit]
		pay := due.AddDate(0, 0, hd[0]+e.rng.Intn(hd[1]-hd[0]+1))
		if pay.Before(sp.date) {
			pay = sp.date
		}
		pay = e.weekday(pay)
		if pay.After(e.today) {
			continue
		}
		how := 0
		switch r := e.rng.Intn(100); {
		case r >= 95:
			how = 2
		case r >= 85:
			how = 1
		}
		if inv.Currency == "NOK" && inv.Gross > 200_000 && e.rng.Intn(5) == 0 {
			half := inv.Gross / 2 / 100 * 100
			if err := e.pay(inv, pay, half, how, user); err != nil {
				return nil, err
			}
			if pay2 := e.weekday(pay.AddDate(0, 0, 5+e.rng.Intn(25))); !pay2.After(e.today) {
				inv2, err := loadInvoice(e.db, inv.ID, e.day(e.today))
				if err != nil {
					return nil, err
				}
				if err := e.pay(inv2, pay2, inv2.Outstanding, how, user); err != nil {
					return nil, err
				}
			}
			continue
		}
		if err := e.pay(inv, pay, inv.Outstanding, how, user); err != nil {
			return nil, err
		}
	}
	// C-00005's two invoices first, then the rest by date.
	sort.SliceStable(reserve, func(i, j int) bool {
		return reserve[i].CustomerID == customers[4].id && reserve[j].CustomerID != customers[4].id
	})
	return reserve, nil
}

// seedErr shows the field messages of a refused core call.
func seedErr(what string, err error) error {
	if p, ok := err.(*Problem); ok {
		return fmt.Errorf("%s: %s %v", what, p.Message, p.Fields)
	}
	return fmt.Errorf("%s: %w", what, err)
}
