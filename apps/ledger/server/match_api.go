package main

import (
	"database/sql"
	"strconv"
)

// MatchRow is one link of a bank line, with what it points at.
type MatchRow struct {
	ID           int64  `json:"id"`
	Kind         string `json:"kind"`
	Amount       int64  `json:"amount"`
	BatchID      *int64 `json:"batchId"`
	PaymentID    *int64 `json:"paymentId"`
	InvoiceID    *int64 `json:"invoiceId"`
	InvoiceNo    string `json:"invoiceNumber"`
	CustomerName string `json:"customerName"`
	EntryID      *int64 `json:"entryId"`
	EntryNo      string `json:"entryNumber"`
	BillID       *int64 `json:"billId"`
	BillNo       string `json:"billNumber"`
	SupplierName string `json:"supplierName"`
	By           string `json:"createdBy"`
	At           string `json:"createdAt"`
}

// BankDetail is GET /api/bank/transactions/:id: the line, its links and the entries they post.
type BankDetail struct {
	BankRow
	BankAccountName string     `json:"bankAccountName"`
	BankAccountNb   string     `json:"bankAccountNameNb"`
	MatchedAt       string     `json:"matchedAt"`
	Matches         []MatchRow `json:"matches"`
}

func loadDetail(db DB, id int64) (*BankDetail, error) {
	var d BankDetail
	var matchedAt sql.NullString
	err := db.QueryRow(`SELECT b.id,b.txn_date,b.description,b.reference,b.amount,b.currency,b.payment_id,b.bank_account_id,b.status,b.kid,b.counterparty,b.version,
 COALESCE((SELECT u.name FROM users u WHERE u.id=b.matched_by),''),a.name,a.name_nb,b.matched_at
 FROM bank_transactions b JOIN bank_accounts a ON a.id=b.bank_account_id WHERE b.id=?`, id).
		Scan(&d.ID, &d.Date, &d.Description, &d.Reference, &d.Amount, &d.Currency, &d.PaymentID, &d.BankAccountID, &d.Status, &d.KID, &d.Counterparty, &d.Version,
			&d.MatchedBy, &d.BankAccountName, &d.BankAccountNb, &matchedAt)
	if err == sql.ErrNoRows {
		return nil, fail(404, "notFound", "That bank transaction does not exist.")
	}
	if err != nil {
		return nil, err
	}
	d.MatchedAt = matchedAt.String
	rows, err := db.Query(`SELECT m.id,m.kind,m.amount,m.batch_id,m.payment_id,p.invoice_id,COALESCE(i.number,''),COALESCE(c.name,''),m.entry_id,COALESCE(e.number,''),bp.bill_id,COALESCE(bl.number,''),COALESCE(su.name,''),u.name,m.created_at
 FROM bank_matches m JOIN users u ON u.id=m.created_by
 LEFT JOIN payments p ON p.id=m.payment_id LEFT JOIN invoices i ON i.id=p.invoice_id LEFT JOIN customers c ON c.id=i.customer_id
 LEFT JOIN journal_entries e ON e.id=m.entry_id LEFT JOIN bill_payments bp ON bp.id=m.bill_payment_id LEFT JOIN bills bl ON bl.id=bp.bill_id LEFT JOIN suppliers su ON su.id=bl.supplier_id
 WHERE m.bank_txn_id=? ORDER BY m.id`, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	d.Matches = []MatchRow{}
	for rows.Next() {
		var m MatchRow
		if err := rows.Scan(&m.ID, &m.Kind, &m.Amount, &m.BatchID, &m.PaymentID, &m.InvoiceID, &m.InvoiceNo, &m.CustomerName, &m.EntryID, &m.EntryNo, &m.BillID, &m.BillNo, &m.SupplierName, &m.By, &m.At); err != nil {
			return nil, err
		}
		d.Matches = append(d.Matches, m)
	}
	return &d, rows.Err()
}

func getBankLine(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	return loadDetail(c.db, id)
}

func bankSuggestions(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	ln, err := loadLine(c.db, id)
	if err != nil {
		return nil, err
	}
	out := []Suggestion{}
	if ln.Status == "open" {
		if out, err = suggest(c.db, ln); err != nil {
			return nil, err
		}
	}
	return map[string]any{"items": out, "total": len(out)}, nil
}

// lineForWrite loads the line a write names and checks the version the client saw. A line
// somebody else matched in the meantime is 409 alreadyMatched, naming who.
func lineForWrite(c *Ctx, id, version int64, want string) (*lineCtx, error) {
	ln, err := loadLine(c.db, id)
	if err != nil {
		return nil, err
	}
	if ln.Status != want {
		by := ""
		_ = c.db.QueryRow(`SELECT COALESCE((SELECT u.name FROM users u WHERE u.id=b.matched_by),'') FROM bank_transactions b WHERE b.id=?`, id).Scan(&by)
		switch {
		case want == "open" && ln.Status == "matched":
			msg := "This line is already matched"
			if by != "" {
				msg += " by " + by
			}
			return nil, fail(409, "alreadyMatched", msg+".")
		case want == "open":
			return nil, fail(409, "alreadyIgnored", "This line is ignored. Restore it first.")
		default:
			return nil, fail(409, "notInState", "This line is "+ln.Status+", not "+want+".")
		}
	}
	if version != 0 && version != ln.Version {
		return nil, fail(409, "conflict", "Someone else changed this line. Review it before saving.")
	}
	return ln, nil
}

func matchLine(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	var in struct {
		Version int64       `json:"version"`
		Parts   []matchPart `json:"parts"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	ln, err := lineForWrite(c, id, in.Version, "open")
	if err != nil {
		return nil, err
	}
	if err := matchCore(c.db, c.user.ID, c.stamp(), ln, in.Parts, 0); err != nil {
		return nil, err
	}
	if err := c.audit("bank.match", "bank_transaction", id, minor(ln.Amount)+" "+ln.Currency); err != nil {
		return nil, err
	}
	return loadDetail(c.db, id)
}

func unmatchLine(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	var in struct {
		Version int64 `json:"version"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	ln, err := lineForWrite(c, id, in.Version, "matched")
	if err != nil {
		return nil, err
	}
	if err := unmatchCore(c.db, c.user.ID, c.stamp(), ln); err != nil {
		return nil, err
	}
	if err := c.audit("bank.unmatch", "bank_transaction", id, minor(ln.Amount)+" "+ln.Currency); err != nil {
		return nil, err
	}
	return loadDetail(c.db, id)
}

// setStatus is ignore (open to ignored) and restore (ignored to open).
func setStatus(from, to, action string) handler {
	return func(c *Ctx) (any, error) {
		id, err := c.id()
		if err != nil {
			return nil, err
		}
		var in struct {
			Version int64 `json:"version"`
		}
		if err := c.decode(&in); err != nil {
			return nil, err
		}
		ln, err := lineForWrite(c, id, in.Version, from)
		if err != nil {
			return nil, err
		}
		if _, err := c.db.Exec(`UPDATE bank_transactions SET status=?,matched_at=NULL,matched_by=?,version=version+1 WHERE id=?`, to, ignoredBy(to, c.user.ID), ln.ID); err != nil {
			return nil, err
		}
		if err := c.audit(action, "bank_transaction", id, ln.Description); err != nil {
			return nil, err
		}
		return loadDetail(c.db, id)
	}
}

func ignoredBy(to string, user int64) any {
	if to == "ignored" {
		return user
	}
	return nil
}

func acceptExactLines(c *Ctx) (any, error) {
	var in struct {
		BankAccountID int64 `json:"bankAccountId"`
		ImportID      int64 `json:"importId"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	if in.BankAccountID == 0 {
		return nil, fieldErrors{"bankAccountId": "Choose a bank account."}.err()
	}
	batch, count, sum, err := acceptExact(c.db, c.user.ID, c.stamp(), in.BankAccountID, in.ImportID)
	if err != nil {
		return nil, err
	}
	if count > 0 {
		if err := c.audit("bank.acceptExact", "bank_batch", batch, strconv.FormatInt(count, 10)+" lines, "+minor(sum)); err != nil {
			return nil, err
		}
	} else {
		c.NoAudit()
	}
	c.status = 201
	return map[string]any{"batchId": batch, "count": count, "sum": sum}, nil
}

// undoBatch unmatches every line of a batch that is still matched, all or none.
func undoBatch(c *Ctx) (any, error) {
	batch, err := c.id()
	if err != nil {
		return nil, err
	}
	rows, err := c.db.Query(`SELECT DISTINCT bank_txn_id FROM bank_matches WHERE batch_id=? ORDER BY bank_txn_id`, batch)
	if err != nil {
		return nil, err
	}
	var ids []int64
	for rows.Next() {
		var id int64
		if err := rows.Scan(&id); err != nil {
			rows.Close()
			return nil, err
		}
		ids = append(ids, id)
	}
	rows.Close()
	if len(ids) == 0 {
		return nil, fail(404, "notFound", "That batch has nothing left to undo.")
	}
	var sum int64
	for _, id := range ids {
		ln, err := loadLine(c.db, id)
		if err != nil {
			return nil, err
		}
		if err := unmatchCore(c.db, c.user.ID, c.stamp(), ln); err != nil {
			return nil, err
		}
		sum += ln.Amount
	}
	if err := c.audit("bank.undoBatch", "bank_batch", batch, strconv.Itoa(len(ids))+" lines"); err != nil {
		return nil, err
	}
	return map[string]any{"batchId": batch, "count": len(ids), "sum": sum}, nil
}

// exactSummary is GET /api/bank/exact?account=: how many open lines of the account have a
// score-100 match and what they add up to, for the button of the workbench.
func exactSummary(c *Ctx) (any, error) {
	account, ok := parseID(c.str("account"))
	if !ok || account == 0 {
		c.badParam("account", "Choose a bank account.", "Velg en bankkonto.")
		return nil, c.refused()
	}
	rows, err := c.db.Query(`SELECT MIN(b.amount) FROM bank_transactions b JOIN invoices i ON i.kid=b.kid
 WHERE b.bank_account_id=? AND b.status='open' AND b.amount>0 AND b.kid<>'' AND i.kind='invoice' AND i.status='issued' AND i.currency=b.currency
   AND i.outstanding=b.amount GROUP BY i.id`, account)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var count, sum int64
	for rows.Next() {
		var amount int64
		if err := rows.Scan(&amount); err != nil {
			return nil, err
		}
		count++
		sum += amount
	}
	return map[string]any{"count": count, "sum": sum}, rows.Err()
}
