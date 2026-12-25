package main

import (
	"database/sql"
	"sort"
	"strings"
	"time"
)

// The matching engine of plan 5.2, run for one open line on request. The scores are the whole
// specification: 100 KID and amount, 95 KID and another amount, 90 invoice number in the text
// and amount, 85 already in the ledger, 80 two to four of the customer's oldest open invoices
// add up, 70 amount and a customer name in the text; for money out, 90 and 60 for an approved bill
// (bill_payments.go); 50 for a bank rule (bank_rules.go). Nothing is fuzzier than "contains".

// SugInvoice is one invoice a suggestion would settle, and by how much.
type SugInvoice struct {
	ID              int64  `json:"id"`
	Number          string `json:"number"`
	CustomerName    string `json:"customerName"`
	DueDate         string `json:"dueDate"`
	Outstanding     int64  `json:"outstanding"`
	Apply           int64  `json:"apply"`
	InvoiceCurrency string `json:"invoiceCurrency"`
}

// Suggestion is one scored candidate for a bank line.
type Suggestion struct {
	Score          int          `json:"score"`
	Kind           string       `json:"kind"`  // invoices | existing
	Badge          string       `json:"badge"` // kid | number | invoices | name | ledger
	Invoices       []SugInvoice `json:"invoices"`
	EntryID        int64        `json:"entryId"`
	EntryNumber    string       `json:"entryNumber"`
	EntryDate      string       `json:"entryDate"`
	EntryMemo      string       `json:"entryMemo"`
	EntryMemoNb    string       `json:"entryMemoNb,omitempty"`
	Difference     int64        `json:"difference"`
	Acceptable     bool         `json:"acceptable"`
	Currency       string       `json:"currency"`
	OtherLineID    int64        `json:"otherLineId"`
	OtherDate      string       `json:"otherDate"`
	OtherText      string       `json:"otherText"`
	OtherAccount   string       `json:"otherAccount"`
	ImpliedRatePpm int64        `json:"impliedRatePpm"`
	// kind bill: the approved bill an outgoing line pays
	BillID       int64  `json:"billId"`
	BillNumber   string `json:"billNumber"`
	SupplierName string `json:"supplierName"`
	SupplierRef  string `json:"supplierRef"`
	BillDue      string `json:"billDue"`
	// kind rule: the bank rule and the account it posts to; the memo is EntryMemo
	RuleID      int64  `json:"ruleId"`
	RuleName    string `json:"ruleName"`
	AccountID   int64  `json:"accountId"`
	AccountCode string `json:"accountCode"`
	VatCode     string `json:"vatCode"`
}

// lineCtx is the bank line a suggestion is made for.
type lineCtx struct {
	ID, Amount, BankAccountID, LedgerAccountID, Version int64
	Date, Description, Reference, KID, Counterparty     string
	Currency, Status                                    string
}

var foldNames = strings.NewReplacer("æ", "ae", "ø", "o", "å", "a", "é", "e", "è", "e", "ê", "e", "ë", "e",
	"ü", "u", "ö", "o", "ä", "a", "á", "a", "à", "a", "í", "i", "ó", "o", "ú", "u", "ç", "c", "ñ", "n")

// fold makes a text comparable without case and accents.
func fold(s string) string { return foldNames.Replace(strings.ToLower(s)) }

func loadLine(db DB, id int64) (*lineCtx, error) {
	var l lineCtx
	err := db.QueryRow(`SELECT b.id,b.amount,b.bank_account_id,a.account_id,b.version,b.txn_date,b.description,b.reference,b.kid,b.counterparty,b.currency,b.status
 FROM bank_transactions b JOIN bank_accounts a ON a.id=b.bank_account_id WHERE b.id=+?`, id).
		Scan(&l.ID, &l.Amount, &l.BankAccountID, &l.LedgerAccountID, &l.Version, &l.Date, &l.Description, &l.Reference, &l.KID, &l.Counterparty, &l.Currency, &l.Status)
	if err == sql.ErrNoRows {
		return nil, fail(404, "notFound", "That bank transaction does not exist.")
	}
	return &l, err
}

const openInvoiceSelect = `SELECT i.id,i.number,i.customer_id,c.name,i.due_date,i.outstanding
 FROM invoices i JOIN customers c ON c.id=i.customer_id
 WHERE i.kind='invoice' AND i.status='issued' AND i.number IS NOT NULL AND i.outstanding>0 AND i.currency=? `

func scanSugInvoices(rows *sql.Rows, err error) ([]SugInvoice, []int64, error) {
	if err != nil {
		return nil, nil, err
	}
	defer rows.Close()
	var out []SugInvoice
	var customers []int64
	for rows.Next() {
		var s SugInvoice
		var cust int64
		if err := rows.Scan(&s.ID, &s.Number, &cust, &s.CustomerName, &s.DueDate, &s.Outstanding); err != nil {
			return nil, nil, err
		}
		s.Apply = s.Outstanding
		out = append(out, s)
		customers = append(customers, cust)
	}
	return out, customers, rows.Err()
}

func badgeFor(n int, rule string) string {
	if n > 1 {
		return "invoices"
	}
	return rule
}

// suggest scores the candidates for a line, best first, at most five.
func suggest(db DB, ln *lineCtx) ([]Suggestion, error) {
	var out []Suggestion
	seen := map[int64]bool{}
	add := func(s Suggestion) {
		for _, inv := range s.Invoices {
			if seen[inv.ID] && s.Kind == "invoices" && len(s.Invoices) == 1 {
				return
			}
		}
		for _, inv := range s.Invoices {
			seen[inv.ID] = true
		}
		out = append(out, s)
	}
	text := ln.Description + " " + ln.Reference
	if ln.Amount > 0 {
		if ln.KID != "" {
			invs, _, err := scanSugInvoices(db.Query(openInvoiceSelect+`AND i.kid=?`, ln.Currency, ln.KID))
			if err != nil {
				return nil, err
			}
			for _, inv := range invs {
				switch {
				case ln.Amount == inv.Outstanding:
					add(Suggestion{Score: 100, Kind: "invoices", Badge: "kid", Invoices: []SugInvoice{inv}, Acceptable: true})
				case ln.Amount < inv.Outstanding:
					inv.Apply = ln.Amount
					add(Suggestion{Score: 95, Kind: "invoices", Badge: "kid", Invoices: []SugInvoice{inv}, Difference: ln.Amount - inv.Outstanding, Acceptable: true})
				default:
					add(Suggestion{Score: 95, Kind: "invoices", Badge: "kid", Invoices: []SugInvoice{inv}, Difference: ln.Amount - inv.Outstanding})
				}
			}
		}
		invs, _, err := scanSugInvoices(db.Query(openInvoiceSelect+`AND i.outstanding=? AND instr(lower(?),lower(i.number))>0`, ln.Currency, ln.Amount, text))
		if err != nil {
			return nil, err
		}
		for _, inv := range invs {
			add(Suggestion{Score: 90, Kind: "invoices", Badge: "number", Invoices: []SugInvoice{inv}, Acceptable: true})
		}
	}
	foreign, err := suggestForeign(db, ln)
	if err != nil {
		return nil, err
	}
	out = append(out, foreign...)
	existing, err := suggestExisting(db, ln)
	if err != nil {
		return nil, err
	}
	for _, s := range existing {
		out = append(out, s)
	}
	if ln.Amount > 0 {
		customers, err := customersOf(db, ln)
		if err != nil {
			return nil, err
		}
		for _, cust := range customers {
			if s, ok, err := combination(db, ln, cust); err != nil {
				return nil, err
			} else if ok {
				out = append(out, s)
			}
		}
		invs, custIDs, err := scanSugInvoices(db.Query(openInvoiceSelect+`AND i.outstanding=? ORDER BY i.id LIMIT 200`, ln.Currency, ln.Amount))
		if err != nil {
			return nil, err
		}
		who := fold(ln.Counterparty + " " + ln.Description)
		for i, inv := range invs {
			name := fold(inv.CustomerName)
			if seen[inv.ID] || custIDs[i] == 0 || name == "" {
				continue
			}
			cp := fold(ln.Counterparty)
			if strings.Contains(who, name) || (len(cp) >= 4 && strings.Contains(name, cp)) {
				add(Suggestion{Score: 70, Kind: "invoices", Badge: "name", Invoices: []SugInvoice{inv}, Acceptable: true})
			}
		}
	}
	bills, err := suggestBills(db, ln)
	if err != nil {
		return nil, err
	}
	out = append(out, bills...)
	transfers, err := suggestTransfer(db, ln)
	if err != nil {
		return nil, err
	}
	out = append(out, transfers...)
	vat, err := suggestVat(db, ln)
	if err != nil {
		return nil, err
	}
	out = append(out, vat...)
	rule, err := suggestRule(db, ln)
	if err != nil {
		return nil, err
	}
	out = append(out, rule...)
	if out == nil {
		out = []Suggestion{}
	}
	sort.SliceStable(out, func(i, j int) bool { return out[i].Score > out[j].Score })
	if len(out) > 5 {
		out = out[:5]
	}
	for i := range out {
		out[i].Currency = ln.Currency
		if out[i].Invoices == nil {
			out[i].Invoices = []SugInvoice{}
		}
	}
	return out, nil
}

// suggestExisting finds ledger entries on the line's bank account that no line is linked to,
// with the line's amount and dated within five days (score 85): accepting links, posts nothing.
func suggestExisting(db DB, ln *lineCtx) ([]Suggestion, error) {
	day, err := time.Parse("2006-01-02", ln.Date)
	if err != nil {
		return nil, nil
	}
	rows, err := db.Query(`SELECT e.id,e.number,e.entry_date,e.memo,SUM(l.base_debit-l.base_credit)
 FROM journal_lines l JOIN journal_entries e ON e.id=l.entry_id
 WHERE l.account_id=? AND e.status='posted' AND e.reverses_id IS NULL AND l.entry_date BETWEEN ? AND ?
   AND e.id NOT IN (SELECT entry_id FROM bank_matches WHERE entry_id IS NOT NULL)
 GROUP BY e.id HAVING SUM(l.base_debit-l.base_credit)=? ORDER BY e.entry_date,e.id LIMIT 3`,
		ln.LedgerAccountID, day.AddDate(0, 0, -5).Format("2006-01-02"), day.AddDate(0, 0, 5).Format("2006-01-02"), ln.Amount)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []Suggestion
	for rows.Next() {
		s := Suggestion{Score: 85, Kind: "existing", Badge: "ledger", Acceptable: true}
		var net int64
		if err := rows.Scan(&s.EntryID, &s.EntryNumber, &s.EntryDate, &s.EntryMemo, &net); err != nil {
			return nil, err
		}
		s.EntryMemoNb = memoNb(s.EntryMemo)
		out = append(out, s)
	}
	return out, rows.Err()
}

// customersOf finds the customers a line may belong to: by the KID prefix (the customer
// number), else by a customer name in the text.
func customersOf(db DB, ln *lineCtx) ([]int64, error) {
	var ids []int64
	if len(ln.KID) >= 13 {
		rows, err := db.Query(`SELECT id FROM customers WHERE substr(number,-6)=? LIMIT 2`, ln.KID[:6])
		if err != nil {
			return nil, err
		}
		for rows.Next() {
			var id int64
			if err := rows.Scan(&id); err != nil {
				rows.Close()
				return nil, err
			}
			ids = append(ids, id)
		}
		rows.Close()
		if len(ids) > 0 {
			return ids, nil
		}
	}
	who := fold(ln.Counterparty + " " + ln.Description)
	rows, err := db.Query(`SELECT id,name FROM customers WHERE active=1`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var id int64
		var name string
		if err := rows.Scan(&id, &name); err != nil {
			return nil, err
		}
		if n := fold(name); len(n) >= 4 && strings.Contains(who, n) && len(ids) < 2 {
			ids = append(ids, id)
		}
	}
	return ids, rows.Err()
}

// combination looks for two to four of the customer's 12 oldest open invoices that add up to
// the line (at most 781 sums), score 80.
func combination(db DB, ln *lineCtx, customer int64) (Suggestion, bool, error) {
	invs, _, err := scanSugInvoices(db.Query(openInvoiceSelect+`AND i.customer_id=? ORDER BY i.issue_date,i.id LIMIT 12`, ln.Currency, customer))
	if err != nil || len(invs) < 2 {
		return Suggestion{}, false, err
	}
	n := len(invs)
	var pick []int
	var walk func(start, size int, sum int64) bool
	walk = func(start, size int, sum int64) bool {
		if size == 0 {
			return sum == ln.Amount
		}
		for i := start; i < n; i++ {
			pick = append(pick, i)
			if walk(i+1, size-1, sum+invs[i].Outstanding) {
				return true
			}
			pick = pick[:len(pick)-1]
		}
		return false
	}
	for size := 2; size <= 4 && size <= n; size++ {
		pick = pick[:0]
		if walk(0, size, 0) {
			s := Suggestion{Score: 80, Kind: "invoices", Badge: "invoices", Acceptable: true}
			for _, i := range pick {
				s.Invoices = append(s.Invoices, invs[i])
			}
			return s, true, nil
		}
	}
	return Suggestion{}, false, nil
}
