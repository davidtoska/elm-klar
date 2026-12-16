package main

import (
	"database/sql"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// BankRow is one bank transaction (a line of a statement).
type BankRow struct {
	ID            int64  `json:"id"`
	Date          string `json:"date"`
	Description   string `json:"description"`
	Reference     string `json:"reference"`
	Amount        int64  `json:"amount"`
	Currency      string `json:"currency"`
	PaymentID     *int64 `json:"paymentId"`
	Suggested     *int64 `json:"suggestedInvoiceId"`
	BankAccountID int64  `json:"bankAccountId"`
	Status        string `json:"status"`
	KID           string `json:"kid"`
	Counterparty  string `json:"counterparty"`
}

// listBank is GET /api/bank/transactions: filters account, status, direction and import.
func listBank(c *Ctx) (any, error) {
	l := &klar.List{
		Columns: `b.id,b.txn_date,b.description,b.reference,b.amount,b.currency,b.payment_id,
 (SELECT i.id FROM invoices i WHERE b.status='open' AND i.status='issued' AND i.kind='invoice' AND b.reference LIKE '%' || i.number || '%' LIMIT 1),
 b.bank_account_id,b.status,b.kid,b.counterparty`,
		From:  `bank_transactions b`,
		Sorts: map[string]string{"date": "b.txn_date", "amount": "b.amount", "description": "b.description COLLATE NOCASE"},
		Sort:  "date", Desc: true, Key: "b.id",
	}
	l.Search(c.str("q"), "b.description", "b.reference", "b.kid", "b.counterparty")
	c.dateFilter(l, "b.txn_date")
	if c.oneOf("status", "open", "matched", "ignored") {
		l.Where("b.status = ?", c.str("status"))
	}
	if c.oneOf("direction", "in", "out") {
		if c.str("direction") == "in" {
			l.Where("b.amount > 0")
		} else {
			l.Where("b.amount < 0")
		}
	}
	for _, name := range []string{"account", "import"} {
		if v := c.str(name); v != "" {
			id, ok := parseID(v)
			if !ok {
				c.badParam(name, "Enter a number.", "Skriv et tall.")
				continue
			}
			if name == "account" {
				l.Where("b.bank_account_id = ?", id)
			} else {
				l.Where("b.import_id = ?", id)
			}
		}
	}
	return c.paged(l, func(r *sql.Rows) (any, error) {
		var b BankRow
		err := r.Scan(&b.ID, &b.Date, &b.Description, &b.Reference, &b.Amount, &b.Currency, &b.PaymentID, &b.Suggested,
			&b.BankAccountID, &b.Status, &b.KID, &b.Counterparty)
		return b, err
	})
}

func parseID(s string) (int64, bool) {
	var n int64
	if s == "" {
		return 0, false
	}
	for _, r := range s {
		if r < '0' || r > '9' || n > 1<<40 {
			return 0, false
		}
		n = n*10 + int64(r-'0')
	}
	return n, true
}

// reconcileBank matches a bank transaction to an invoice and registers the payment.
func reconcileBank(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	var in struct {
		InvoiceID int64 `json:"invoiceId"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	var b BankRow
	err = c.db.QueryRow(`SELECT id,txn_date,description,reference,amount,currency,payment_id FROM bank_transactions WHERE id=?`, id).
		Scan(&b.ID, &b.Date, &b.Description, &b.Reference, &b.Amount, &b.Currency, &b.PaymentID)
	if err == sql.ErrNoRows {
		return nil, fail(404, "notFound", "That bank transaction does not exist.")
	}
	if err != nil {
		return nil, err
	}
	if b.PaymentID != nil {
		return nil, fail(409, "alreadyReconciled", "This bank transaction is already matched.")
	}
	v := fieldErrors{}
	var inv *Invoice
	if in.InvoiceID == 0 {
		v.add("invoiceId", "Choose an invoice to match.")
	} else if inv, err = loadInvoice(c.db, in.InvoiceID, c.today); err != nil {
		if p, ok := err.(*Problem); ok && p.Status == 404 {
			v.add("invoiceId", "That invoice does not exist.")
		} else {
			return nil, err
		}
	} else if inv.Currency != b.Currency {
		v.add("invoiceId", "The invoice currency ("+inv.Currency+") differs from the bank transaction ("+b.Currency+").")
	} else if b.Amount <= 0 {
		v.add("invoiceId", "Only incoming money can be matched to an invoice.")
	}
	if e := v.err(); e != nil {
		return nil, e
	}
	if _, err := registerPayment(c, inv, b.Date, b.Amount, &id, "invoiceId"); err != nil {
		if p, ok := err.(*Problem); ok && p.Code == "validation" {
			if m, has := p.Fields["amount"]; has {
				p.Fields = map[string]string{"invoiceId": "The bank amount does not fit: " + m}
			}
		}
		return nil, err
	}
	c.status = 201
	return map[string]any{"bankTxnId": id, "invoice": mustInvoice(c, in.InvoiceID)}, nil
}
