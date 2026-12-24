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
	Version       int64  `json:"version"`
	MatchedBy     string `json:"matchedBy"`
	BestBadge     string `json:"bestBadge"`
	BestScore     int    `json:"bestScore"`
	BestCount     int    `json:"bestCount"`
}

// listBank is GET /api/bank/transactions: filters account, status, direction and import.
func listBank(c *Ctx) (any, error) {
	l := &klar.List{
		Columns: `b.id,b.txn_date,b.description,b.reference,b.amount,b.currency,b.payment_id,
 (SELECT i.id FROM invoices i WHERE b.status='open' AND i.status='issued' AND i.kind='invoice' AND i.number=substr(b.reference,instr(b.reference,'INV-'),10) LIMIT 1),
 b.bank_account_id,b.status,b.kid,b.counterparty,b.version,COALESCE((SELECT u.name FROM users u WHERE u.id=b.matched_by),'')`,
		From:  `bank_transactions b`,
		Sorts: map[string]string{"date": "b.txn_date", "amount": "b.amount", "description": "b.description COLLATE NOCASE"},
		Sort:  "date", Desc: true, Key: "b.id",
	}
	searchWithAmount(l, c.str("q"), "b.amount", "b.description", "b.reference", "b.kid", "b.counterparty")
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
	page, err := c.paged(l, func(r *sql.Rows) (any, error) {
		var b BankRow
		err := r.Scan(&b.ID, &b.Date, &b.Description, &b.Reference, &b.Amount, &b.Currency, &b.PaymentID, &b.Suggested,
			&b.BankAccountID, &b.Status, &b.KID, &b.Counterparty, &b.Version, &b.MatchedBy)
		return b, err
	})
	if err != nil {
		return nil, err
	}
	if c.str("suggest") == "1" {
		items, _ := page.Items.([]any)
		for i, it := range items {
			row := it.(BankRow)
			if row.Status == "open" {
				ln, err := loadLine(c.db, row.ID)
				if err != nil {
					return nil, err
				}
				best, err := suggest(c.db, ln)
				if err != nil {
					return nil, err
				}
				if len(best) > 0 {
					row.BestBadge, row.BestScore, row.BestCount = best[0].Badge, best[0].Score, len(best[0].Invoices)
				}
			}
			items[i] = row
		}
	}
	return page, nil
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
