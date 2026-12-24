package main

import (
	"database/sql"
	"strconv"
)

// matchPart is one thing a bank line settles: a payment on an invoice (kind payment) or a
// ledger entry that is already there (kind existing, which posts nothing).
type matchPart struct {
	Kind       string `json:"kind"`
	InvoiceID  int64  `json:"invoiceId"`
	EntryID    int64  `json:"entryId"`
	Amount     int64  `json:"amount"`
	AccountID  int64  `json:"accountId"` // kind entry: the other side of the bank line
	VatCode    string `json:"vatCode"`   // kind entry: the amount is gross, the code splits it
	Memo       string `json:"memo"`
	CustomerID int64  `json:"customerId"`  // kind advance: whose money it is, optional
	OtherLine  int64  `json:"otherLineId"` // kind transfer: the opposite line on the other bank account
	// The split modal types codes: an invoice number or an account code stands in for the id.
	InvoiceNumber string `json:"invoiceNumber"`
	AccountCode   string `json:"accountCode"`
	BillID        int64  `json:"billId"` // kind bill_payment
	BillNumber    string `json:"billNumber"`
	RuleID        int64  `json:"ruleId"` // kind entry: the bank rule that proposed it, whose hits it counts
}

// partFail collects the validation of one part under the key `parts.N`.
func partFail(i int, message string) error {
	return fieldErrors{"parts." + strconv.Itoa(i): message}.err()
}

// matchCore settles an open line by its parts, in the caller's transaction: payments through
// payCore on the line's own bank account, links to existing entries, the bank_matches rows and
// the status. A part that fails fails all (the request rolls back); the line has to be open and
// the parts have to add up to its amount. batch is the batch of accept-exact, or 0.
func matchCore(db DB, userID int64, at string, ln *lineCtx, parts []matchPart, batch int64) error {
	if ln.Status != "open" {
		return fail(409, "alreadyMatched", "This line is not open.")
	}
	if len(parts) == 0 {
		return fieldErrors{"parts": "Choose what the line settles."}.err()
	}
	var sum int64
	for _, p := range parts {
		sum += p.Amount
	}
	if sum != ln.Amount {
		return fieldErrors{"parts": "The parts add up to " + minor(sum) + ", the line is " + minor(ln.Amount) + "."}.err()
	}
	var firstPayment int64
	for i := range parts {
		if err := resolveTyped(db, i, &parts[i]); err != nil {
			return err
		}
		p := parts[i]
		var batchID any
		if batch != 0 {
			batchID = batch
		}
		switch p.Kind {
		case "payment":
			inv, err := loadInvoiceHead(db, p.InvoiceID, "")
			if err != nil {
				if pr, ok := err.(*Problem); ok && pr.Status == 404 {
					return partFail(i, "That invoice does not exist.")
				}
				return err
			}
			if p.Amount <= 0 {
				return partFail(i, "Only incoming money settles an invoice.")
			}
			payAmount, bankBase := p.Amount, int64(0)
			if inv.Currency != ln.Currency {
				var msg string
				if payAmount, bankBase, msg, err = foreignPart(db, ln, inv.Currency, inv.Outstanding, p.Amount); err != nil {
					return err
				} else if msg != "" {
					return partFail(i, msg)
				}
			}
			pid, err := payCoreFx(db, userID, at, inv, ln.Date, payAmount, nil, "date", ln.LedgerAccountID, bankBase)
			if err != nil {
				if pr, ok := err.(*Problem); ok && pr.Code == "validation" {
					msg := "The payment does not fit."
					for _, m := range pr.Fields {
						msg = m
					}
					return partFail(i, msg)
				}
				return err
			}
			var entryID int64
			if _, err := db.Exec(`UPDATE payments SET bank_txn_id=? WHERE id=?`, ln.ID, pid); err != nil {
				return err
			}
			if err := db.QueryRow(`SELECT entry_id FROM payments WHERE id=?`, pid).Scan(&entryID); err != nil {
				return err
			}
			if _, err := db.Exec(`INSERT INTO bank_matches(bank_txn_id,batch_id,kind,payment_id,entry_id,amount,created_by,created_at) VALUES(?,?,?,?,?,?,?,?)`,
				ln.ID, batchID, "payment", pid, entryID, p.Amount, userID, at); err != nil {
				return err
			}
			if firstPayment == 0 {
				firstPayment = pid
			}
		case "existing":
			var net int64
			var source string
			var sourceID sql.NullInt64
			err := db.QueryRow(`SELECT COALESCE(SUM(l.base_debit-l.base_credit),0),e.source,e.source_id
 FROM journal_entries e JOIN journal_lines l ON l.entry_id=e.id AND l.account_id=?
 WHERE e.id=? AND e.status='posted' AND e.reverses_id IS NULL
   AND e.id NOT IN (SELECT entry_id FROM bank_matches WHERE entry_id IS NOT NULL)`, ln.LedgerAccountID, p.EntryID).Scan(&net, &source, &sourceID)
			if err == sql.ErrNoRows || (err == nil && net != p.Amount) {
				return partFail(i, "That entry is not on this bank account, is already linked, or has another amount.")
			}
			if err != nil {
				return err
			}
			var payment any
			if source == "payment" && sourceID.Valid {
				payment = sourceID.Int64
			}
			if _, err := db.Exec(`INSERT INTO bank_matches(bank_txn_id,batch_id,kind,payment_id,entry_id,amount,created_by,created_at) VALUES(?,?,?,?,?,?,?,?)`,
				ln.ID, batchID, "existing", payment, p.EntryID, p.Amount, userID, at); err != nil {
				return err
			}
		case "bill_payment":
			if err := matchBill(db, userID, at, ln, i, p, batchID); err != nil {
				return err
			}
		case "entry", "advance", "transfer":
			if err := matchOtherPart(db, userID, at, ln, i, p, batchID); err != nil {
				return err
			}
		default:
			return partFail(i, "Unknown kind of part.")
		}
	}
	var legacy any
	if firstPayment != 0 {
		legacy = firstPayment
	}
	_, err := db.Exec(`UPDATE bank_transactions SET status='matched',payment_id=?,matched_at=?,matched_by=?,version=version+1 WHERE id=?`, legacy, at, userID, ln.ID)
	return err
}

// unmatchCore undoes a match: a payment is reversed by a mirror entry dated like the original
// (which therefore has to be in an open period) and the invoice owes it again; a link to an
// existing entry is only removed. The payment row stays, marked with its reversal.
func unmatchCore(db DB, userID int64, at string, ln *lineCtx) error {
	if ln.Status != "matched" {
		return fail(409, "notMatched", "This line is not matched.")
	}
	rows, err := db.Query(`SELECT kind,payment_id,entry_id,bill_payment_id FROM bank_matches WHERE bank_txn_id=? ORDER BY id`, ln.ID)
	if err != nil {
		return err
	}
	type link struct {
		kind    string
		payment sql.NullInt64
		entry   sql.NullInt64
		bill    sql.NullInt64
	}
	var links []link
	for rows.Next() {
		var l link
		if err := rows.Scan(&l.kind, &l.payment, &l.entry, &l.bill); err != nil {
			rows.Close()
			return err
		}
		links = append(links, l)
	}
	rows.Close()
	for _, l := range links {
		switch {
		case l.kind == "payment" && l.payment.Valid:
			if err := reversePayment(db, userID, at, l.payment.Int64); err != nil {
				return err
			}
		case l.kind == "bill_payment" && l.bill.Valid:
			if err := unpayBill(db, userID, at, l.bill.Int64); err != nil {
				return err
			}
		case (l.kind == "entry" || l.kind == "transfer") && l.entry.Valid:
			if err := vatPaymentUndone(db, l.entry.Int64); err != nil {
				return err
			}
			if err := reverseBankEntry(db, userID, at, l.entry.Int64, ln.ID, l.kind == "transfer"); err != nil {
				return err
			}
		}
	}
	if _, err := db.Exec(`DELETE FROM bank_matches WHERE bank_txn_id=?`, ln.ID); err != nil {
		return err
	}
	_, err = db.Exec(`UPDATE bank_transactions SET status='open',payment_id=NULL,matched_at=NULL,matched_by=NULL,version=version+1 WHERE id=?`, ln.ID)
	return err
}

func reversePayment(db DB, userID int64, at string, paymentID int64) error {
	var invoiceID, entryID, amount int64
	var reversed sql.NullInt64
	if err := db.QueryRow(`SELECT invoice_id,entry_id,amount,reversed_entry_id FROM payments WHERE id=?`, paymentID).Scan(&invoiceID, &entryID, &amount, &reversed); err != nil {
		return err
	}
	if reversed.Valid {
		return nil
	}
	var status string
	var customer int64
	if err := db.QueryRow(`SELECT status,customer_id FROM invoices WHERE id=?`, invoiceID).Scan(&status, &customer); err != nil {
		return err
	}
	if status != "issued" && status != "paid" {
		return fail(409, "notReversible", "The invoice has been credited or written off, so its payment cannot be undone.")
	}
	orig, err := loadEntry(db, entryID)
	if err != nil {
		return err
	}
	v := fieldErrors{}
	period, err := checkPostingDate(db, orig.Date, v)
	if err != nil {
		return err
	}
	if _, bad := v["date"]; bad {
		return fail(409, "periodClosed", "The payment was posted in "+orig.Date[:7]+", which is not open, so it cannot be undone.")
	}
	var release int64
	lines := make([]postLine, len(orig.Rows))
	for i, l := range orig.Rows {
		lines[i] = postLine{Account: l.AccountID, Debit: l.Credit, Credit: l.Debit, BaseDebit: l.BaseCredit, BaseCredit: l.BaseDebit, Memo: l.Memo}
		var key sql.NullString
		_ = db.QueryRow(`SELECT system_key FROM accounts WHERE id=?`, l.AccountID).Scan(&key)
		if key.String == "ar" {
			release += l.BaseCredit - l.BaseDebit
		}
	}
	rid, number, err := postEntry(db, entryHeader{At: at, Date: orig.Date, PeriodID: period, Memo: "Reversal of " + orig.Number + ": bank match undone",
		Currency: orig.Currency, RatePpm: orig.RatePpm, Source: "manual", ReversesID: &entryID, UserID: userID, CustomerID: customer}, lines)
	if err != nil {
		return err
	}
	_ = number
	if _, err := db.Exec(`UPDATE journal_entries SET status='reversed',reversed_by_id=? WHERE id=?`, rid, entryID); err != nil {
		return err
	}
	if _, err := db.Exec(`UPDATE payments SET reversed_entry_id=? WHERE id=?`, rid, paymentID); err != nil {
		return err
	}
	inv, err := loadInvoiceHead(db, invoiceID, "")
	if err != nil {
		return err
	}
	_, err = db.Exec(`UPDATE invoices SET paid_amount=paid_amount-?,base_settled=base_settled-?,status=?,version=version+1,updated_at=? WHERE id=?`,
		amount, release, invoiceStatus(inv.Gross, inv.Fees, inv.Credited, inv.Paid-amount), at, invoiceID)
	return err
}

// nextBatch gives the id of a new batch of matches.
func nextBatch(db DB) (int64, error) {
	if _, err := db.Exec(`INSERT INTO counters(name,value) VALUES('bank_batch',1) ON CONFLICT(name) DO UPDATE SET value=value+1`); err != nil {
		return 0, err
	}
	var v int64
	err := db.QueryRow(`SELECT value FROM counters WHERE name='bank_batch'`).Scan(&v)
	return v, err
}

// exactOf reads the line's top suggestion when it scores 100: the part that settles it.
func exactOf(db DB, ln *lineCtx) (*matchPart, error) {
	if ln.Amount <= 0 || ln.KID == "" || ln.Status != "open" {
		return nil, nil
	}
	invs, _, err := scanSugInvoices(db.Query(openInvoiceSelect+`AND i.kid=? AND i.outstanding=?`, ln.Currency, ln.KID, ln.Amount))
	if err != nil || len(invs) == 0 {
		return nil, err
	}
	return &matchPart{Kind: "payment", InvoiceID: invs[0].ID, Amount: ln.Amount}, nil
}

// acceptExact matches every open line of a bank account (optionally of one import) whose top
// suggestion scores 100, as one batch. It answers the batch, the count and the sum.
func acceptExact(db DB, userID int64, at string, bankAccount, importID int64) (batch, count, sum int64, err error) {
	q := `SELECT id FROM bank_transactions WHERE bank_account_id=? AND status='open' AND amount>0 AND kid<>''`
	args := []any{bankAccount}
	if importID != 0 {
		q += ` AND import_id=?`
		args = append(args, importID)
	}
	rows, err := db.Query(q+` ORDER BY txn_date,id`, args...)
	if err != nil {
		return 0, 0, 0, err
	}
	var ids []int64
	for rows.Next() {
		var id int64
		if err := rows.Scan(&id); err != nil {
			rows.Close()
			return 0, 0, 0, err
		}
		ids = append(ids, id)
	}
	rows.Close()
	for _, id := range ids {
		ln, err := loadLine(db, id)
		if err != nil {
			return 0, 0, 0, err
		}
		part, err := exactOf(db, ln)
		if err != nil {
			return 0, 0, 0, err
		}
		if part == nil {
			continue
		}
		if batch == 0 {
			if batch, err = nextBatch(db); err != nil {
				return 0, 0, 0, err
			}
		}
		if err := matchCore(db, userID, at, ln, []matchPart{*part}, batch); err != nil {
			if _, ok := err.(*Problem); ok {
				continue // a closed period or the like: the line stays open for a person to look at
			}
			return 0, 0, 0, err
		}
		count++
		sum += ln.Amount
	}
	return batch, count, sum, nil
}
