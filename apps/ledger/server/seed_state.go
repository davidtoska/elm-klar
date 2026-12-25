package main

import "fmt"

// seedDemoState builds the state around today (plan 3.5): three payments registered by hand,
// an advance, last month's one open bank line and the thirteen open lines of this month, in
// that date order. Nothing else is left open, so no closed month holds an open line.
func (e *seedEnv) seedDemoState(reserve []*Invoice, customers []seedCustomer) error {
	user := e.actors[0]
	// Three payments registered by hand: in the ledger, not on a statement. The last one is dated
	// the day before today and has a bank line of the same amount (below).
	handDays := []int{-20, -9, -1}
	hand := reserve[12:15]
	var handAmount int64
	var handDay string
	for k, inv := range hand {
		d := e.day(e.today.AddDate(0, 0, handDays[k]))
		if d < inv.IssueDate {
			d = inv.IssueDate
		}
		if _, err := payCore(e.db, user, e.at, inv, d, inv.Outstanding, nil, "date", 0); err != nil {
			return err
		}
		handAmount, handDay = inv.Gross, d
	}
	// A credit balance: C-00006 paid money on account.
	adv := e.day(e.weekday(e.today.AddDate(0, 0, -20)))
	ln, err := e.addLine(1, adv, 25_000_00, "Advance "+customers[5].name, "", "", customers[5].name)
	if err != nil {
		return err
	}
	if err := matchCore(e.db, user, e.at, ln, []matchPart{{Kind: "advance", CustomerID: customers[5].id, Amount: 25_000_00}}, 0); err != nil {
		return err
	}

	// Two statement lines that were put aside (a duplicate and a test transfer), two months back.
	for k, desc := range []string{"Duplicate statement line", "Bank test transfer"} {
		l, err := e.addLine(1, e.day(e.weekday(e.today.AddDate(0, -2, -k))), -1_00*int64(k+1), desc, "", "", "")
		if err != nil {
			return err
		}
		if _, err := e.db.Exec(`UPDATE bank_transactions SET status='ignored',matched_at=?,matched_by=? WHERE id=?`, e.at, user, l.ID); err != nil {
			return err
		}
	}

	// Last month's one open line: bank charges.
	lastMonth := monthStart(e.today).AddDate(0, -1, 0)
	if _, err := e.addLine(1, e.day(e.weekday(lastMonth.AddDate(0, 0, 26))), -350_00, "Bank charges", "", "", ""); err != nil {
		return err
	}
	// This month: nine KID lines with exact amounts, one line for both invoices of C-00005, one
	// Telenor line, one line equal to the hand payment, one overpayment.
	this := monthStart(e.today)
	maxOff := e.today.Day() - 1
	n := 0
	// date is the day of the next line: one day after the other from the first of the month, but
	// never before notBefore. Late in a month the invoices a line pays are younger than that.
	date := func(notBefore string) string {
		off := n
		if off > maxOff {
			off = maxOff
		}
		n++
		return max(e.day(this.AddDate(0, 0, off)), notBefore)
	}
	for _, inv := range reserve[2:11] {
		if _, err := e.addLine(1, date(inv.IssueDate), inv.Outstanding, "Incoming payment "+inv.CustomerName, "", inv.Kid, inv.CustomerName); err != nil {
			return err
		}
	}
	two := reserve[0].Outstanding + reserve[1].Outstanding
	if _, err := e.addLine(1, date(max(reserve[0].IssueDate, reserve[1].IssueDate)), two, "Incoming payment "+reserve[0].CustomerName, fmt.Sprintf("%s %s", reserve[0].Number, reserve[1].Number), "", reserve[0].CustomerName); err != nil {
		return err
	}
	if _, err := e.addLine(1, date(""), -2_350_00, "Telenor Norge AS mobile subscriptions", "", "", "Telenor Norge AS"); err != nil {
		return err
	}
	if _, err := e.addLine(1, date(handDay), handAmount, "Incoming payment "+hand[2].CustomerName, "", "", hand[2].CustomerName); err != nil {
		return err
	}
	over := reserve[11]
	if err := e.seedEdgeInvoices(customers, reserve[15]); err != nil {
		return err
	}
	if _, err := e.addLine(1, date(over.IssueDate), over.Outstanding+500_00, "Incoming payment "+over.CustomerName, "", over.Kid, over.CustomerName); err != nil {
		return err
	}
	return nil
}

// closePeriods closes every month before last month through closeCore, with the approvals written. It refuses to close a month that holds an open bank line or an unbalanced entry.
func (e *seedEnv) closePeriods() error {
	lastMonth := monthStart(e.today).AddDate(0, -1, 0).Format("2006-01")
	var bad int
	if err := e.db.QueryRow(`SELECT COUNT(*) FROM bank_transactions WHERE status='open' AND substr(txn_date,1,7)<?`, lastMonth).Scan(&bad); err != nil {
		return err
	}
	if bad > 0 {
		return fmt.Errorf("seed: %d open bank lines before %s", bad, lastMonth)
	}
	if err := e.db.QueryRow(`SELECT COUNT(*) FROM (SELECT entry_id FROM journal_lines GROUP BY entry_id HAVING SUM(debit)<>SUM(credit) OR SUM(base_debit)<>SUM(base_credit))`).Scan(&bad); err != nil {
		return err
	}
	if bad > 0 {
		return fmt.Errorf("seed: %d unbalanced entries", bad)
	}
	rows, err := e.db.Query(`SELECT id FROM periods WHERE label<? ORDER BY label`, lastMonth)
	if err != nil {
		return err
	}
	var ids []int64
	for rows.Next() {
		var id int64
		if err := rows.Scan(&id); err != nil {
			rows.Close()
			return err
		}
		ids = append(ids, id)
	}
	rows.Close()
	snaps, err := e.snapshots()
	if err != nil {
		return err
	}
	for _, id := range ids {
		p, err := loadPeriod(e.db, id)
		if err != nil {
			return err
		}
		if err := closeCore(e.db, p, snaps[p.Label], e.ids["_anna"], e.ids["_kari"], closedAt(p.End, e.at), true); err != nil {
			return err
		}
	}
	return nil
}

// closedAt is when a demo month was closed: five days after its end, or the seed's own time when
// that has not come yet.
func closedAt(end, at string) string {
	return min(parseDay(end).AddDate(0, 0, 5).Format(dayFormat)+"T09:00:00Z", at)
}

// snapshots is totalsThrough for the end of every month, from one reading of the journal.
func (e *seedEnv) snapshots() (map[string]closeSnapshot, error) {
	out := map[string]closeSnapshot{}
	entries := map[string]int64{}
	months, err := e.db.Query(`SELECT substr(entry_date,1,7),COUNT(*) FROM journal_entries GROUP BY 1`)
	if err != nil {
		return nil, err
	}
	defer months.Close()
	for months.Next() {
		var month string
		var n int64
		if err := months.Scan(&month, &n); err != nil {
			return nil, err
		}
		entries[month] = n
	}
	rows, err := e.db.Query(`SELECT substr(entry_date,1,7),account_id,SUM(base_debit),SUM(base_credit) FROM journal_lines GROUP BY 1,2 ORDER BY 1`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var sum closeSnapshot
	last, accounts := "", map[int64]bool{}
	for rows.Next() {
		var month string
		var account, debit, credit int64
		if err := rows.Scan(&month, &account, &debit, &credit); err != nil {
			return nil, err
		}
		if month != last {
			sum.Entries += entries[month]
			last = month
		}
		accounts[account] = true
		sum.Debit, sum.Credit, sum.Accounts = sum.Debit+debit, sum.Credit+credit, int64(len(accounts))
		out[month] = sum
	}
	return out, rows.Err()
}

// seedDrafts adds the unissued drafts: three by demo users in the last 30 days, the rest older
// ones by a former employee.
func (e *seedEnv) seedDrafts(customers []seedCustomer, catalogue []catalogueProduct) error {
	n := 3
	if e.size.scale == 1 {
		n = 40
	}
	for i := 0; i < n; i++ {
		c := customers[6+e.rng.Intn(len(customers)-6)]
		actor, date := e.rolf, e.today.AddDate(0, 0, -(31+e.rng.Intn(200)))
		if i < 3 {
			actor, date = e.actors[i%2], e.today.AddDate(0, 0, -(2+i*4))
		}
		var lines []invoiceLineInput
		for k := 0; k < 1+e.rng.Intn(3); k++ {
			bp := 2500
			if c.country != "NO" {
				bp = 0
			}
			lines = append(lines, invoiceLineInput{Description: lineTexts[e.rng.Intn(len(lineTexts))], Quantity: int64(1 + e.rng.Intn(5)), UnitPrice: int64(20_000+e.rng.Intn(400_000)) / 100 * 100, VatBp: bp})
		}
		pl, net, vat := priced(lines)
		useProducts(pl, catalogue, i)
		rate, _, _, err := rateOnOrBefore(e.db, c.currency, e.day(date))
		if err != nil {
			return err
		}
		res, err := e.db.Exec(`INSERT INTO invoices(kind,customer_id,issue_date,due_date,currency,rate_ppm,status,net,vat,gross,created_by,created_at,updated_at)
VALUES('invoice',?,?,?,?,?,'draft',?,?,?,?,?,?)`, c.id, e.day(date), e.day(date.AddDate(0, 0, c.days)), c.currency, rate, net, vat, net+vat, actor, e.at, e.at)
		if err != nil {
			return err
		}
		id, _ := res.LastInsertId()
		if err := saveLines(e.db, id, pl); err != nil {
			return err
		}
		if err := writeAudit(e.db, &User{ID: actor, Name: nameOf(actor, e.anna, e.ola)}, e.today, "invoice.draft", "invoice", id, "seed"); err != nil {
			return err
		}
	}
	return nil
}
