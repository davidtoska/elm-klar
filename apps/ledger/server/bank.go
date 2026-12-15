package main

import (
	"database/sql"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// BankRow is one imported bank transaction.
type BankRow struct {
	ID          int64  `json:"id"`
	Date        string `json:"date"`
	Description string `json:"description"`
	Reference   string `json:"reference"`
	Amount      int64  `json:"amount"`
	Currency    string `json:"currency"`
	PaymentID   *int64 `json:"paymentId"`
	Suggested   *int64 `json:"suggestedInvoiceId"`
}

func listBank(c *Ctx) (any, error) {
	l := &klar.List{
		Columns: `b.id,b.txn_date,b.description,b.reference,b.amount,b.currency,b.payment_id,
 (SELECT i.id FROM invoices i WHERE b.payment_id IS NULL AND i.status='issued' AND i.kind='invoice' AND b.reference LIKE '%' || i.number || '%' LIMIT 1)`,
		From:  `bank_transactions b`,
		Sorts: map[string]string{"date": "b.txn_date", "amount": "b.amount", "description": "b.description COLLATE NOCASE"},
		Sort:  "date", Desc: true, Key: "b.id",
	}
	l.Search(c.str("q"), "b.description", "b.reference")
	c.dateFilter(l, "b.txn_date")
	if c.oneOf("reconciled", "true", "false") {
		if c.str("reconciled") == "true" {
			l.Where("b.payment_id IS NOT NULL")
		} else {
			l.Where("b.payment_id IS NULL")
		}
	}
	return c.paged(l, func(r *sql.Rows) (any, error) {
		var b BankRow
		err := r.Scan(&b.ID, &b.Date, &b.Description, &b.Reference, &b.Amount, &b.Currency, &b.PaymentID, &b.Suggested)
		return b, err
	})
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
