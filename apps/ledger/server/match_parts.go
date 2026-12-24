package main

import (
	"sort"
	"strings"
	"time"
	"unicode/utf8"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// The parts of plan S16: an entry to an account (with a VAT code), an advance (the rest of an
// overpayment), a transfer between two bank accounts, and a foreign-currency invoice paid in
// NOK with the implied rate.

// lineRate is the rate to NOK that a posting for the line uses: 1 for NOK, else the day's rate.
func lineRate(db DB, ln *lineCtx) (int64, error) {
	if ln.Currency == "NOK" {
		return ppm, nil
	}
	rate, _, found, err := rateOnOrBefore(db, ln.Currency, ln.Date)
	if err != nil {
		return 0, err
	}
	if !found {
		return 0, fail(422, "validation", "There is no exchange rate for "+ln.Currency+" on "+ln.Date+".")
	}
	return rate, nil
}

// foreignPart checks a NOK amount against a foreign-currency invoice: it has to be within 10 % of
// the outstanding amount at the day's rate. It answers the amount to settle (the whole
// outstanding) and the NOK that arrived; msg is the refusal.
func foreignPart(db DB, ln *lineCtx, currency string, outstanding, nok int64) (settle, bankBase int64, msg string, err error) {
	if ln.Currency != "NOK" {
		return 0, 0, "The invoice currency (" + currency + ") differs from the bank line (" + ln.Currency + ").", nil
	}
	rate, _, found, err := rateOnOrBefore(db, currency, ln.Date)
	if err != nil {
		return 0, 0, "", err
	}
	if !found {
		return 0, 0, "There is no exchange rate for " + currency + " on " + ln.Date + ".", nil
	}
	expected := toBase(outstanding, rate)
	diff := nok - expected
	if diff < 0 {
		diff = -diff
	}
	if diff*10 > expected {
		return 0, 0, "The amount is more than 10 % away from " + minor(expected) + " NOK, the outstanding " + minor(outstanding) + " " + currency + " at the rate of the day.", nil
	}
	return outstanding, nok, "", nil
}

func firstMessage(v fieldErrors) string {
	keys := make([]string, 0, len(v))
	for k := range v {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	return v[keys[0]]
}

// matchOtherPart posts one part of kind entry, advance or transfer and links it to the line.
func matchOtherPart(db DB, userID int64, at string, ln *lineCtx, i int, p matchPart, batchID any) error {
	if p.Amount == 0 || (p.Amount > 0) != (ln.Amount > 0) {
		return partFail(i, "The part has to have the same direction as the line.")
	}
	rate, err := lineRate(db, ln)
	if err != nil {
		return err
	}
	if p.Kind == "transfer" {
		return matchTransfer(db, userID, at, ln, i, p, rate, batchID)
	}
	other := p.AccountID
	if p.Kind == "advance" {
		if ln.Amount < 0 {
			return partFail(i, "Only incoming money can be an advance.")
		}
		if other, err = accountIDByKey(db, "customer_advance"); err != nil {
			return err
		}
	}
	if other == 0 {
		return partFail(i, "Choose an account.")
	}
	if other == ln.LedgerAccountID {
		return partFail(i, "Choose another account than the bank account itself.")
	}
	memo := strings.TrimSpace(p.Memo)
	if memo == "" {
		memo = strings.TrimSpace(ln.Description)
	}
	if memo == "" {
		memo = "Bank line " + ln.Date
	}
	if utf8.RuneCountInString(memo) > 200 {
		memo = string([]rune(memo)[:200])
	}
	amt := p.Amount
	in := entryInput{Date: ln.Date, Memo: memo, Currency: ln.Currency, RatePpm: rate}
	if amt > 0 {
		in.Lines = []lineInput{{AccountID: ln.LedgerAccountID, Debit: amt}, {AccountID: other, Credit: amt, VatCode: p.VatCode}}
	} else {
		in.Lines = []lineInput{{AccountID: ln.LedgerAccountID, Credit: -amt}, {AccountID: other, Debit: -amt, VatCode: p.VatCode}}
	}
	period, lines, v, err := validateEntry(db, &in)
	if err != nil {
		return err
	}
	if len(v) > 0 {
		return partFail(i, firstMessage(v))
	}
	src := ln.ID
	id, _, err := postEntry(db, entryHeader{At: at, Date: ln.Date, PeriodID: period, Memo: memo, Currency: ln.Currency, RatePpm: rate,
		Source: "bank", SourceID: &src, UserID: userID, CustomerID: p.CustomerID}, lines)
	if err != nil {
		return err
	}
	_, err = db.Exec(`INSERT INTO bank_matches(bank_txn_id,batch_id,kind,entry_id,amount,created_by,created_at) VALUES(?,?,?,?,?,?,?)`,
		ln.ID, batchID, "entry", id, p.Amount, userID, at)
	if err != nil {
		return err
	}
	if p.RuleID != 0 {
		if err := ruleHit(db, p.RuleID, at); err != nil {
			return err
		}
	}
	return markVatPaid(db, other, p.Amount, id)
}

// matchTransfer posts one entry between the two bank accounts and matches both lines with it.
func matchTransfer(db DB, userID int64, at string, ln *lineCtx, i int, p matchPart, rate int64, batchID any) error {
	other, err := loadLine(db, p.OtherLine)
	if err != nil {
		if pr, ok := err.(*Problem); ok && pr.Status == 404 {
			return partFail(i, "That bank line does not exist.")
		}
		return err
	}
	switch {
	case other.Status != "open":
		return partFail(i, "The other line is not open.")
	case other.BankAccountID == ln.BankAccountID:
		return partFail(i, "A transfer is between two bank accounts.")
	case other.Amount != -ln.Amount || other.Currency != ln.Currency:
		return partFail(i, "The other line has to have the opposite amount in the same currency.")
	case p.Amount != ln.Amount:
		return partFail(i, "A transfer takes the whole line.")
	}
	v := fieldErrors{}
	period, err := checkPostingDate(db, ln.Date, v)
	if err != nil {
		return err
	}
	if m, bad := v["date"]; bad {
		return partFail(i, m)
	}
	amt := ln.Amount
	from, to := other.LedgerAccountID, ln.LedgerAccountID
	if amt < 0 {
		from, to, amt = ln.LedgerAccountID, other.LedgerAccountID, -amt
	}
	base := toBase(amt, rate)
	src := ln.ID
	id, _, err := postEntry(db, entryHeader{At: at, Date: ln.Date, PeriodID: period, Memo: "Transfer between bank accounts", Currency: ln.Currency, RatePpm: rate,
		Source: "bank", SourceID: &src, UserID: userID},
		[]postLine{{Account: to, Debit: amt, BaseDebit: base}, {Account: from, Credit: amt, BaseCredit: base}})
	if err != nil {
		return err
	}
	for _, l := range []*lineCtx{ln, other} {
		if _, err := db.Exec(`INSERT INTO bank_matches(bank_txn_id,batch_id,kind,entry_id,amount,created_by,created_at) VALUES(?,?,?,?,?,?,?)`,
			l.ID, batchID, "transfer", id, l.Amount, userID, at); err != nil {
			return err
		}
	}
	_, err = db.Exec(`UPDATE bank_transactions SET status='matched',matched_at=?,matched_by=?,version=version+1 WHERE id=?`, at, userID, other.ID)
	return err
}

// reverseBankEntry undoes an entry a match posted: a mirror entry dated like the original (so its
// period has to be open). A transfer also frees the other line it matched.
func reverseBankEntry(db DB, userID int64, at string, entryID, thisLine int64, transfer bool) error {
	var date, number, currency, status string
	var rate int64
	if err := db.QueryRow(`SELECT entry_date,number,currency,rate_ppm,status FROM journal_entries WHERE id=?`, entryID).Scan(&date, &number, &currency, &rate, &status); err != nil {
		return err
	}
	if status == "posted" {
		v := fieldErrors{}
		period, err := checkPostingDate(db, date, v)
		if err != nil {
			return err
		}
		if _, bad := v["date"]; bad {
			return fail(409, "periodClosed", "The entry "+number+" was posted in "+date[:7]+", which is not open, so it cannot be undone.")
		}
		rows, err := db.Query(`SELECT account_id,debit,credit,base_debit,base_credit,memo,vat_code,vat_base,generated FROM journal_lines WHERE entry_id=? ORDER BY line_no`, entryID)
		if err != nil {
			return err
		}
		var lines []postLine
		var customer int64
		for rows.Next() {
			var l postLine
			var gen int
			if err := rows.Scan(&l.Account, &l.Credit, &l.Debit, &l.BaseCredit, &l.BaseDebit, &l.Memo, &l.VatCode, &l.VatBase, &gen); err != nil {
				rows.Close()
				return err
			}
			l.Generated = gen != 0
			lines = append(lines, l)
		}
		rows.Close()
		_ = db.QueryRow(`SELECT COALESCE(MAX(customer_id),0) FROM journal_lines WHERE entry_id=?`, entryID).Scan(&customer)
		rid, _, err := postEntry(db, entryHeader{At: at, Date: date, PeriodID: period, Memo: "Reversal of " + number + ": bank match undone", Currency: currency,
			RatePpm: rate, Source: "bank", ReversesID: &entryID, UserID: userID, CustomerID: customer}, lines)
		if err != nil {
			return err
		}
		if _, err := db.Exec(`UPDATE journal_entries SET status='reversed',reversed_by_id=? WHERE id=?`, rid, entryID); err != nil {
			return err
		}
	}
	if !transfer {
		return nil
	}
	rows, err := db.Query(`SELECT DISTINCT bank_txn_id FROM bank_matches WHERE entry_id=? AND bank_txn_id<>?`, entryID, thisLine)
	if err != nil {
		return err
	}
	var others []int64
	for rows.Next() {
		var id int64
		if err := rows.Scan(&id); err != nil {
			rows.Close()
			return err
		}
		others = append(others, id)
	}
	rows.Close()
	for _, id := range others {
		if _, err := db.Exec(`DELETE FROM bank_matches WHERE bank_txn_id=?`, id); err != nil {
			return err
		}
		if _, err := db.Exec(`UPDATE bank_transactions SET status='open',payment_id=NULL,matched_at=NULL,matched_by=NULL,version=version+1 WHERE id=?`, id); err != nil {
			return err
		}
	}
	return nil
}

// suggestTransfer finds an open line of the opposite amount on another bank account within three
// days (score 40).
func suggestTransfer(db DB, ln *lineCtx) ([]Suggestion, error) {
	day, err := time.Parse("2006-01-02", ln.Date)
	if err != nil {
		return nil, nil
	}
	rows, err := db.Query(`SELECT b.id,b.txn_date,b.description,a.name FROM bank_transactions b JOIN bank_accounts a ON a.id=b.bank_account_id
 WHERE b.status='open' AND b.bank_account_id<>? AND b.amount=? AND b.currency=? AND b.txn_date BETWEEN ? AND ?
 ORDER BY ABS(julianday(b.txn_date)-julianday(?)),b.id LIMIT 2`,
		ln.BankAccountID, -ln.Amount, ln.Currency, day.AddDate(0, 0, -3).Format("2006-01-02"), day.AddDate(0, 0, 3).Format("2006-01-02"), ln.Date)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []Suggestion
	for rows.Next() {
		s := Suggestion{Score: 40, Kind: "transfer", Badge: "transfer", Acceptable: true}
		if err := rows.Scan(&s.OtherLineID, &s.OtherDate, &s.OtherText, &s.OtherAccount); err != nil {
			return nil, err
		}
		out = append(out, s)
	}
	return out, rows.Err()
}

// suggestForeign finds the foreign-currency invoice a NOK line with a KID pays: the amount has to
// be within 10 % of the outstanding amount at the day's rate. The score is 95 (the amount is
// never exact) and the suggestion carries the implied rate.
func suggestForeign(db DB, ln *lineCtx) ([]Suggestion, error) {
	if ln.Currency != "NOK" || ln.Amount <= 0 || ln.KID == "" {
		return nil, nil
	}
	rows, err := db.Query(`SELECT i.id,i.number,c.name,i.due_date,i.gross-i.paid_amount,i.currency
 FROM invoices i JOIN customers c ON c.id=i.customer_id
 WHERE i.kind='invoice' AND i.status='issued' AND i.number IS NOT NULL AND i.gross-i.paid_amount>0 AND i.currency<>'NOK' AND i.kid=?`, ln.KID)
	if err != nil {
		return nil, err
	}
	var invs []SugInvoice
	for rows.Next() {
		var s SugInvoice
		if err := rows.Scan(&s.ID, &s.Number, &s.CustomerName, &s.DueDate, &s.Outstanding, &s.InvoiceCurrency); err != nil {
			rows.Close()
			return nil, err
		}
		s.Apply = s.Outstanding
		invs = append(invs, s)
	}
	rows.Close()
	var out []Suggestion
	for _, inv := range invs {
		settle, base, msg, err := foreignPart(db, ln, inv.InvoiceCurrency, inv.Outstanding, ln.Amount)
		if err != nil {
			return nil, err
		}
		if msg != "" || settle == 0 {
			continue
		}
		out = append(out, Suggestion{Score: 95, Kind: "invoices", Badge: "kid", Invoices: []SugInvoice{inv}, Acceptable: true,
			ImpliedRatePpm: base * ppm / settle})
	}
	return out, nil
}

// searchWithAmount is List.Search that also finds a number typed as an amount: 1234,50 matches a
// row whose amount column is 1234.50 (in or out).
func searchWithAmount(l *klar.List, q, amountColumn string, columns ...string) {
	amount, ok := parseAmount(q)
	if !ok || amount == 0 {
		l.Search(q, columns...)
		return
	}
	esc := strings.NewReplacer(`\`, `\\`, `%`, `\%`, `_`, `\_`).Replace(q)
	parts := make([]string, 0, len(columns)+1)
	args := make([]any, 0, len(columns)+2)
	for _, col := range columns {
		parts = append(parts, col+` LIKE ? ESCAPE '\'`)
		args = append(args, "%"+esc+"%")
	}
	parts = append(parts, "ABS("+amountColumn+") = ?")
	args = append(args, amount)
	l.Where("("+strings.Join(parts, " OR ")+")", args...)
}

// resolveTyped turns a typed invoice number or account code of a part into its id. A number that
// names no invoice, or a code that names no account, is a refusal of that part.
func resolveTyped(db DB, i int, p *matchPart) error {
	if n := strings.TrimSpace(p.InvoiceNumber); n != "" && p.InvoiceID == 0 {
		err := db.QueryRow(`SELECT id FROM invoices WHERE kind='invoice' AND lower(number)=lower(?)`, n).Scan(&p.InvoiceID)
		if err != nil {
			return partFail(i, "There is no invoice "+n+".")
		}
		p.Kind = "payment"
	}
	if n := strings.TrimSpace(p.BillNumber); n != "" && p.BillID == 0 {
		if err := db.QueryRow(`SELECT id FROM bills WHERE lower(number)=lower(?)`, n).Scan(&p.BillID); err != nil {
			return partFail(i, "There is no bill "+n+".")
		}
		p.Kind = "bill_payment"
	}
	if c := strings.TrimSpace(p.AccountCode); c != "" && p.AccountID == 0 {
		err := db.QueryRow(`SELECT id FROM accounts WHERE code=?`, c).Scan(&p.AccountID)
		if err != nil {
			return partFail(i, "There is no account "+c+".")
		}
		p.Kind = "entry"
	}
	return nil
}
