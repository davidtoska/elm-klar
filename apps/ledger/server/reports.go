package main

import (
	"time"
)

// MonthFigure is one month on the dashboard chart (base currency minor units).
type MonthFigure struct {
	Month    string `json:"month"`
	Revenue  int64  `json:"revenue"`
	Expenses int64  `json:"expenses"`
}

func monthStart(t time.Time) time.Time {
	return time.Date(t.Year(), t.Month(), 1, 0, 0, 0, 0, time.UTC)
}

func parseDay(s string) time.Time {
	t, err := time.Parse("2006-01-02", s)
	if err != nil {
		return time.Unix(0, 0).UTC()
	}
	return t
}

func dashboard(c *Ctx) (any, error) {
	today := parseDay(c.today)
	first := monthStart(today).AddDate(0, -11, 0)
	months := make([]MonthFigure, 12)
	index := map[string]int{}
	for i := range months {
		label := first.AddDate(0, i, 0).Format("2006-01")
		months[i].Month = label
		index[label] = i
	}
	rows, err := c.db.Query(`SELECT substr(e.entry_date,1,7), a.kind, SUM(l.base_credit-l.base_debit)
FROM journal_lines l JOIN journal_entries e ON e.id=l.entry_id JOIN accounts a ON a.id=l.account_id
WHERE a.kind IN ('revenue','expense') AND e.entry_date>=? GROUP BY 1,2`, first.Format("2006-01-02"))
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var m, kind string
		var sum int64
		if err := rows.Scan(&m, &kind, &sum); err != nil {
			rows.Close()
			return nil, err
		}
		if i, ok := index[m]; ok {
			if kind == "revenue" {
				months[i].Revenue = sum
			} else {
				months[i].Expenses = -sum
			}
		}
	}
	rows.Close()

	aged, err := computeAged(c.db, c.today)
	if err != nil {
		return nil, err
	}
	var cash int64
	if err := c.db.QueryRow(`SELECT COALESCE(SUM(l.base_debit-l.base_credit),0) FROM journal_lines l JOIN accounts a ON a.id=l.account_id WHERE a.code=?`, codeBank).Scan(&cash); err != nil {
		return nil, err
	}
	var overdueCount, overdueTotal int64
	if err := c.db.QueryRow(`SELECT COUNT(*),COALESCE(SUM((gross-paid_amount)*rate_ppm/1000000),0) FROM invoices WHERE kind='invoice' AND status='issued' AND due_date<?`, c.today).Scan(&overdueCount, &overdueTotal); err != nil {
		return nil, err
	}
	counts := map[string]int{}
	for name, query := range map[string]string{
		"openPeriods":     `SELECT COUNT(*) FROM periods WHERE status='open' AND start_date<='` + c.today + `'`,
		"closingPeriods":  `SELECT COUNT(*) FROM periods WHERE status='closing'`,
		"draftInvoices":   `SELECT COUNT(*) FROM invoices WHERE status='draft'`,
		"unmatchedBank":   `SELECT COUNT(*) FROM bank_transactions WHERE payment_id IS NULL AND amount>0`,
		"entriesThisYear": `SELECT COUNT(*) FROM journal_entries WHERE substr(entry_date,1,4)='` + c.today[:4] + `'`,
	} {
		var n int
		if err := c.db.QueryRow(query).Scan(&n); err != nil {
			return nil, err
		}
		counts[name] = n
	}
	return map[string]any{"months": months, "aged": aged, "cash": cash, "receivables": aged.Totals.Total,
		"overdueCount": overdueCount, "overdueTotal": overdueTotal, "counts": counts, "asOf": c.today}, nil
}

// AgedRow is one customer's receivables by age, in base currency.
type AgedRow struct {
	CustomerID   int64  `json:"customerId"`
	CustomerName string `json:"customerName"`
	Current      int64  `json:"current"`
	Days1to30    int64  `json:"days1to30"`
	Days31to60   int64  `json:"days31to60"`
	Days61to90   int64  `json:"days61to90"`
	Over90       int64  `json:"over90"`
	Total        int64  `json:"total"`
}

// Aged is the aged receivables report.
type Aged struct {
	AsOf   string    `json:"asOf"`
	Rows   []AgedRow `json:"rows"`
	Totals AgedRow   `json:"totals"`
}

func computeAged(db DB, asOf string) (*Aged, error) {
	rows, err := db.Query(`SELECT c.id,c.name,
 SUM(CASE WHEN d<=0 THEN v ELSE 0 END),
 SUM(CASE WHEN d BETWEEN 1 AND 30 THEN v ELSE 0 END),
 SUM(CASE WHEN d BETWEEN 31 AND 60 THEN v ELSE 0 END),
 SUM(CASE WHEN d BETWEEN 61 AND 90 THEN v ELSE 0 END),
 SUM(CASE WHEN d>90 THEN v ELSE 0 END), SUM(v)
FROM (SELECT customer_id, CAST(julianday(?)-julianday(due_date) AS INTEGER) AS d, (gross-paid_amount)*rate_ppm/1000000 AS v
      FROM invoices WHERE kind='invoice' AND status='issued' AND issue_date<=?) x
JOIN customers c ON c.id=x.customer_id GROUP BY c.id,c.name ORDER BY 8 DESC, c.name LIMIT 500`, asOf, asOf)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := &Aged{AsOf: asOf, Rows: []AgedRow{}, Totals: AgedRow{CustomerName: "Total"}}
	for rows.Next() {
		var r AgedRow
		if err := rows.Scan(&r.CustomerID, &r.CustomerName, &r.Current, &r.Days1to30, &r.Days31to60, &r.Days61to90, &r.Over90, &r.Total); err != nil {
			return nil, err
		}
		out.Rows = append(out.Rows, r)
		t := &out.Totals
		t.Current += r.Current
		t.Days1to30 += r.Days1to30
		t.Days31to60 += r.Days31to60
		t.Days61to90 += r.Days61to90
		t.Over90 += r.Over90
		t.Total += r.Total
	}
	return out, rows.Err()
}

func agedReceivables(c *Ctx) (any, error) {
	asOf := c.str("asOf")
	if !validDate(asOf) {
		asOf = c.today
	}
	return computeAged(c.db, asOf)
}

// VatRow is the VAT of one rate on issued invoices and credit notes (base currency).
type VatRow struct {
	RateBp int   `json:"rateBp"`
	Net    int64 `json:"net"`
	Vat    int64 `json:"vat"`
}

func vatReport(c *Ctx) (any, error) {
	from, to := c.str("from"), c.str("to")
	if !validDate(from) || !validDate(to) {
		t := parseDay(c.today)
		from = monthStart(t).Format("2006-01-02")
		to = monthStart(t).AddDate(0, 1, -1).Format("2006-01-02")
	}
	rows, err := c.db.Query(`SELECT l.vat_bp, SUM(l.net*i.rate_ppm/1000000), SUM(l.vat*i.rate_ppm/1000000)
FROM invoice_lines l JOIN invoices i ON i.id=l.invoice_id
WHERE i.status<>'draft' AND i.issue_date>=? AND i.issue_date<=? GROUP BY l.vat_bp ORDER BY l.vat_bp`, from, to)
	if err != nil {
		return nil, err
	}
	out := []VatRow{}
	var output int64
	for rows.Next() {
		var r VatRow
		if err := rows.Scan(&r.RateBp, &r.Net, &r.Vat); err != nil {
			rows.Close()
			return nil, err
		}
		output += r.Vat
		out = append(out, r)
	}
	rows.Close()
	var input int64
	if err := c.db.QueryRow(`SELECT COALESCE(SUM(l.base_debit-l.base_credit),0) FROM journal_lines l
JOIN journal_entries e ON e.id=l.entry_id JOIN accounts a ON a.id=l.account_id
WHERE a.code='2710' AND e.entry_date>=? AND e.entry_date<=?`, from, to).Scan(&input); err != nil {
		return nil, err
	}
	return map[string]any{"from": from, "to": to, "rows": out, "outputVat": output, "inputVat": input, "payable": output - input}, nil
}

// TrialRow is one account's activity in the trial balance (base currency).
type TrialRow struct {
	AccountID int64  `json:"accountId"`
	Code      string `json:"code"`
	Name      string `json:"name"`
	Kind      string `json:"kind"`
	Debit     int64  `json:"debit"`
	Credit    int64  `json:"credit"`
}

func trialBalance(c *Ctx) (any, error) {
	to := c.str("to")
	if !validDate(to) {
		to = "9999-12-31"
	}
	rows, err := c.db.Query(`SELECT a.id,a.code,a.name,a.kind,SUM(l.base_debit),SUM(l.base_credit)
FROM journal_lines l JOIN journal_entries e ON e.id=l.entry_id JOIN accounts a ON a.id=l.account_id
WHERE e.entry_date<=? GROUP BY a.id ORDER BY a.code`, to)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []TrialRow{}
	var debit, credit int64
	for rows.Next() {
		var r TrialRow
		if err := rows.Scan(&r.AccountID, &r.Code, &r.Name, &r.Kind, &r.Debit, &r.Credit); err != nil {
			return nil, err
		}
		debit += r.Debit
		credit += r.Credit
		out = append(out, r)
	}
	return map[string]any{"to": to, "rows": out, "debit": debit, "credit": credit}, rows.Err()
}

// SearchHit is one result of the global search.
type SearchHit struct {
	Kind     string `json:"kind"`
	ID       int64  `json:"id"`
	Title    string `json:"title"`
	Subtitle string `json:"subtitle"`
}

func search(c *Ctx) (any, error) {
	q := c.str("q")
	hits := []SearchHit{}
	if len([]rune(q)) < 2 {
		return map[string]any{"items": hits}, nil
	}
	like := "%" + q + "%"
	queries := []struct {
		kind, sql string
		args      []any
	}{
		{"account", `SELECT id,code,name FROM accounts WHERE code LIKE ? OR name LIKE ? ORDER BY code LIMIT 5`, []any{like, like}},
		{"customer", `SELECT id,name,number FROM customers WHERE name LIKE ? OR number LIKE ? OR email LIKE ? ORDER BY name LIMIT 5`, []any{like, like, like}},
		{"invoice", `SELECT i.id,COALESCE(i.number,'(draft)'),c.name FROM invoices i JOIN customers c ON c.id=i.customer_id WHERE i.number LIKE ? OR c.name LIKE ? ORDER BY i.id DESC LIMIT 5`, []any{like, like}},
		{"journal", `SELECT id,number,memo FROM journal_entries WHERE number LIKE ? OR memo LIKE ? ORDER BY id DESC LIMIT 5`, []any{like, like}},
	}
	for _, s := range queries {
		rows, err := c.db.Query(s.sql, s.args...)
		if err != nil {
			return nil, err
		}
		for rows.Next() {
			h := SearchHit{Kind: s.kind}
			if err := rows.Scan(&h.ID, &h.Title, &h.Subtitle); err != nil {
				rows.Close()
				return nil, err
			}
			hits = append(hits, h)
		}
		rows.Close()
	}
	return map[string]any{"items": hits}, nil
}
