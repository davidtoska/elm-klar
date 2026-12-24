package main

import (
	"database/sql"
	"math"
	"time"
)

// The dashboard (S18, screen 2): one endpoint per tile, so each loads and fails alone. Money is
// base currency minor units. Receivables and "for you" need invoice.read (a sales user sees
// them); every other tile needs ledger.read.

func scalar(db DB, query string, args ...any) (int64, error) {
	var n int64
	err := db.QueryRow(query, args...).Scan(&n)
	return n, err
}

// bankBalance is the sum of the bank accounts (19xx) up to a date.
func bankBalance(db DB, asOf string) (int64, error) {
	return scalar(db, `SELECT COALESCE(SUM(l.base_debit-l.base_credit),0) FROM journal_lines l
JOIN journal_entries e ON e.id=l.entry_id JOIN accounts a ON a.id=l.account_id
WHERE a.code LIKE '19%' AND e.entry_date<=?`, asOf)
}

func dashCash(c *Ctx) (any, error) {
	n, err := bankBalance(c.db, c.today)
	return map[string]any{"asOf": c.today, "balance": n}, err
}

func dashReceivables(c *Ctx) (any, error) {
	aged, err := computeAged(c.db, c.today)
	if err != nil {
		return nil, err
	}
	var count, overdue int64
	if err := c.db.QueryRow(`SELECT COUNT(*),COALESCE(SUM((gross-paid_amount)*rate_ppm/1000000),0) FROM invoices
WHERE kind='invoice' AND status='issued' AND due_date<?`, c.today).Scan(&count, &overdue); err != nil {
		return nil, err
	}
	return map[string]any{"total": aged.Totals.Total, "overdue": overdue, "overdueCount": count}, nil
}

func vatPayable(db DB, from, to string) (int64, error) {
	return scalar(db, `SELECT COALESCE(SUM(l.base_credit-l.base_debit),0) FROM journal_lines l
JOIN journal_entries e ON e.id=l.entry_id JOIN accounts a ON a.id=l.account_id
WHERE a.code IN ('2700','2710') AND e.entry_date>=? AND e.entry_date<=?`, from, to)
}

func dashVat(c *Ctx) (any, error) {
	t := termContaining(parseDay(c.today))
	ret, err := computeVatReturn(c.db, t)
	if err != nil {
		return nil, err
	}
	return map[string]any{"term": t.Label, "from": t.From, "to": t.To, "dueDate": t.Due, "payable": ret.Payable}, nil
}

// monthResult is revenue, expenses and cost of goods (class 4) of one month.
func monthResult(db DB, month string) (revenue, expenses, goods int64, err error) {
	rows, err := db.Query(`SELECT a.kind, substr(a.code,1,1), SUM(l.base_credit-l.base_debit)
FROM journal_lines l JOIN journal_entries e ON e.id=l.entry_id JOIN accounts a ON a.id=l.account_id
WHERE a.kind IN ('revenue','expense') AND substr(e.entry_date,1,7)=? GROUP BY 1,2`, month)
	if err != nil {
		return
	}
	defer rows.Close()
	for rows.Next() {
		var kind, class string
		var sum int64
		if err = rows.Scan(&kind, &class, &sum); err != nil {
			return
		}
		if kind == "revenue" {
			revenue += sum
		} else {
			expenses -= sum
			if class == "4" {
				goods -= sum
			}
		}
	}
	err = rows.Err()
	return
}

func dashResult(c *Ctx) (any, error) {
	this := monthStart(parseDay(c.today))
	rev, exp, goods, err := monthResult(c.db, this.Format("2006-01"))
	if err != nil {
		return nil, err
	}
	prevRev, prevExp, _, err := monthResult(c.db, this.AddDate(0, -1, 0).Format("2006-01"))
	if err != nil {
		return nil, err
	}
	margin := int64(0)
	if rev > 0 {
		margin = (rev - goods) * 10000 / rev
	}
	return map[string]any{"month": this.Format("2006-01"), "result": rev - exp, "previous": prevRev - prevExp,
		"marginBp": margin, "revenue": rev}, nil
}

func dashBank(c *Ctx) (any, error) {
	n, err := scalar(c.db, `SELECT COUNT(*) FROM bank_transactions WHERE status='open'`)
	return map[string]any{"open": n}, err
}

func dashInvoiced(c *Ctx) (any, error) {
	this := monthStart(parseDay(c.today))
	sum := func(from, to time.Time) (n, count int64, err error) {
		err = c.db.QueryRow(`SELECT COALESCE(SUM(gross*rate_ppm/1000000),0),COUNT(*) FROM invoices
WHERE kind='invoice' AND status<>'draft' AND issue_date>=? AND issue_date<?`, from.Format("2006-01-02"), to.Format("2006-01-02")).Scan(&n, &count)
		return
	}
	n, count, err := sum(this, this.AddDate(0, 1, 0))
	if err != nil {
		return nil, err
	}
	prev, _, err := sum(this.AddDate(0, -1, 0), this)
	return map[string]any{"amount": n, "count": count, "previous": prev, "from": this.Format("2006-01-02"),
		"to": this.AddDate(0, 1, -1).Format("2006-01-02")}, err
}

func dashRevenueCosts(c *Ctx) (any, error) {
	first := monthStart(parseDay(c.today)).AddDate(0, -11, 0)
	months := make([]MonthFigure, 12)
	for i := range months {
		months[i].Month = first.AddDate(0, i, 0).Format("2006-01")
		rev, exp, _, err := monthResult(c.db, months[i].Month)
		if err != nil {
			return nil, err
		}
		months[i].Revenue, months[i].Expenses = rev, exp
	}
	return map[string]any{"months": months}, nil
}

// AgedBucket is one bar of the aged receivables chart; the due dates are what the invoice list
// takes (dueFrom, dueTo) to show exactly the invoices of the bar.
type AgedBucket struct {
	Key     string `json:"key"`
	Amount  int64  `json:"amount"`
	DueFrom string `json:"dueFrom"`
	DueTo   string `json:"dueTo"`
}

func agedBuckets(db DB, today string) ([]AgedBucket, error) {
	aged, err := computeAged(db, today)
	if err != nil {
		return nil, err
	}
	day := func(offset int) string { return parseDay(today).AddDate(0, 0, offset).Format("2006-01-02") }
	t := aged.Totals
	return []AgedBucket{
		{"current", t.Current, today, ""},
		{"1-30", t.Days1to30, day(-30), day(-1)},
		{"31-60", t.Days31to60, day(-60), day(-31)},
		{"61-90", t.Days61to90, day(-90), day(-61)},
		{"90+", t.Over90, "", day(-91)},
	}, nil
}

func dashAged(c *Ctx) (any, error) {
	b, err := agedBuckets(c.db, c.today)
	return map[string]any{"buckets": b}, err
}

// ForecastWeek is one week of the cash forecast.
type ForecastWeek struct {
	Start    string `json:"start"`
	Receipts int64  `json:"receipts"`
	Payments int64  `json:"payments"`
	Balance  int64  `json:"balance"`
}

// cashForecast is the eight weeks from today: receipts by due date shifted by the customer's
// average days late (overdue ones fall in week one), payments for salaries on the 25th, rent on
// the 1st, VAT of the last ended term on its due date and purchases as the average of the last
// eight weeks.
func cashForecast(db DB, today string) ([]ForecastWeek, error) {
	day0 := parseDay(today)
	weeks := make([]ForecastWeek, 8)
	for i := range weeks {
		weeks[i].Start = day0.AddDate(0, 0, 7*i).Format("2006-01-02")
	}
	weekOf := func(d time.Time) int {
		i := int(math.Floor(d.Sub(day0).Hours() / 24 / 7))
		if i < 0 {
			return 0
		}
		return i
	}
	rows, err := db.Query(`SELECT i.due_date, COALESCE(late.days,0), (i.gross-i.paid_amount)*i.rate_ppm/1000000
FROM invoices i LEFT JOIN (SELECT i2.customer_id AS customer_id, CAST(AVG(julianday(p.pay_date)-julianday(i2.due_date)) AS INTEGER) AS days
  FROM payments p JOIN invoices i2 ON i2.id=p.invoice_id WHERE i2.status='paid' GROUP BY i2.customer_id) late ON late.customer_id=i.customer_id
WHERE i.kind='invoice' AND i.status='issued'`)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var due string
		var late, amount int64
		if err := rows.Scan(&due, &late, &amount); err != nil {
			rows.Close()
			return nil, err
		}
		if late < 0 {
			late = 0
		}
		if i := weekOf(parseDay(due).AddDate(0, 0, int(late))); i < len(weeks) {
			weeks[i].Receipts += amount
		}
	}
	rows.Close()

	spent := func(codePattern string, from, to time.Time) (int64, error) {
		return scalar(db, `SELECT COALESCE(SUM(l.base_debit-l.base_credit),0) FROM journal_lines l
JOIN journal_entries e ON e.id=l.entry_id JOIN accounts a ON a.id=l.account_id
WHERE a.kind='expense' AND a.code LIKE ? AND e.entry_date>=? AND e.entry_date<?`, codePattern, from.Format("2006-01-02"), to.Format("2006-01-02"))
	}
	back3 := monthStart(day0).AddDate(0, -3, 0)
	payroll, err := spent("5%", back3, monthStart(day0))
	if err != nil {
		return nil, err
	}
	rent, err := spent("6300%", back3, monthStart(day0))
	if err != nil {
		return nil, err
	}
	var purchases int64
	for _, pattern := range []string{"4%", "6%", "7%"} {
		n, err := spent(pattern, day0.AddDate(0, 0, -56), day0)
		if err != nil {
			return nil, err
		}
		purchases += n
	}
	purchases -= rent / 3 * 8 * 7 / 30 // the rent is its own line
	if purchases < 0 {
		purchases = 0
	}
	for i := range weeks {
		weeks[i].Payments += purchases / 8
	}
	for d := day0; d.Before(day0.AddDate(0, 0, 56)); d = d.AddDate(0, 0, 1) {
		switch d.Day() {
		case 25:
			weeks[weekOf(d)].Payments += payroll / 3
		case 1:
			weeks[weekOf(d)].Payments += rent / 3
		}
	}
	lastTerm := previousTerm(termContaining(day0))
	lastDue := parseDay(lastTerm.Due)
	lastStart, lastEnd := parseDay(lastTerm.From), parseDay(lastTerm.To)
	if lastDue.Before(day0.AddDate(0, 0, 56)) && !lastDue.Before(day0) {
		vat, err := vatPayable(db, lastStart.Format("2006-01-02"), lastEnd.Format("2006-01-02"))
		if err != nil {
			return nil, err
		}
		if vat > 0 {
			weeks[weekOf(lastDue)].Payments += vat
		}
	}
	balance, err := bankBalance(db, today)
	if err != nil {
		return nil, err
	}
	for i := range weeks {
		balance += weeks[i].Receipts - weeks[i].Payments
		weeks[i].Balance = balance
	}
	return weeks, nil
}

func dashCashForecast(c *Ctx) (any, error) {
	weeks, err := cashForecast(c.db, c.today)
	if err != nil {
		return nil, err
	}
	now, err := bankBalance(c.db, c.today)
	return map[string]any{"now": now, "weeks": weeks}, err
}

// ClassCost is the cost of one account class (4 goods, 5 payroll, 6 and 7 operations, 8 finance).
type ClassCost struct {
	Class  string `json:"class"`
	Amount int64  `json:"amount"`
}

func dashCostClasses(c *Ctx) (any, error) {
	rows, err := c.db.Query(`SELECT substr(a.code,1,1), SUM(l.base_debit-l.base_credit)
FROM journal_lines l JOIN journal_entries e ON e.id=l.entry_id JOIN accounts a ON a.id=l.account_id
WHERE a.kind='expense' AND substr(e.entry_date,1,4)=? GROUP BY 1 ORDER BY 1`, c.today[:4])
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []ClassCost{}
	for rows.Next() {
		var k ClassCost
		if err := rows.Scan(&k.Class, &k.Amount); err != nil {
			return nil, err
		}
		if k.Amount > 0 {
			out = append(out, k)
		}
	}
	return map[string]any{"year": c.today[:4], "classes": out}, rows.Err()
}

// dashForYou is what waits for this user; "empty" says the company has no entries at all.
func dashForYou(c *Ctx) (any, error) {
	drafts, err := scalar(c.db, `SELECT COUNT(*) FROM invoices WHERE status='draft' AND created_by=?`, c.user.ID)
	if err != nil {
		return nil, err
	}
	customers, err := scalar(c.db, `SELECT COUNT(DISTINCT customer_id) FROM invoices WHERE kind='invoice' AND status='issued' AND due_date<? AND created_by=?`, c.today, c.user.ID)
	if err != nil {
		return nil, err
	}
	var approvals, approvalPeriod int64
	if c.user.can("period.approve") {
		const mine = `FROM periods p WHERE p.status='closing' AND EXISTS(SELECT 1 FROM period_approvals a WHERE a.period_id=p.id AND a.step='controller'
  AND a.approver_id=? AND a.decision='pending' AND a.round=(SELECT MAX(round) FROM period_approvals WHERE period_id=p.id))`
		if approvals, err = scalar(c.db, `SELECT COUNT(*) `+mine, c.user.ID); err != nil {
			return nil, err
		}
		if approvals > 0 {
			if approvalPeriod, err = scalar(c.db, `SELECT p.id `+mine+` ORDER BY p.label LIMIT 1`, c.user.ID); err != nil {
				return nil, err
			}
		}
	}
	var bills, billsGross int64
	if c.user.can("bill.approve") {
		if bills, billsGross, err = countAwaiting(c.db, c.user); err != nil {
			return nil, err
		}
	}
	entries, err := scalar(c.db, `SELECT COUNT(*) FROM journal_entries`)
	return map[string]any{"bills": bills, "billsGross": billsGross, "drafts": drafts, "overdueCustomers": customers, "approvals": approvals, "approvalPeriod": approvalPeriod, "empty": entries == 0}, err
}

// dashClose is the "Close status" card: the oldest period that is not closed and has ended, with
// the failing items of its checklist and whether the close is overdue. period is null when nothing waits.
func dashClose(c *Ctx) (any, error) {
	var id int64
	err := c.db.QueryRow(`SELECT id FROM periods WHERE status<>'closed' AND end_date<? ORDER BY label LIMIT 1`, c.today).Scan(&id)
	if err == sql.ErrNoRows {
		return map[string]any{"period": nil}, nil
	}
	if err != nil {
		return nil, err
	}
	p, err := loadPeriod(c.db, id)
	if err != nil {
		return nil, err
	}
	items, err := periodChecklist(c.db, p)
	if err != nil {
		return nil, err
	}
	failing := 0
	for _, it := range items {
		if it.Failing {
			failing++
		}
	}
	return map[string]any{"period": map[string]any{"id": p.ID, "label": p.Label, "status": p.Status, "failing": failing, "total": len(items),
		"due": p.CloseDue, "overdue": p.CloseDue < c.today}}, nil
}

func (s *Server) dashboardRoutes() {
	a, h := s.app, s.handle
	for tile, f := range map[string]handler{"cash": dashCash, "vat": dashVat, "result": dashResult, "bank": dashBank,
		"invoiced": dashInvoiced, "revenue-costs": dashRevenueCosts, "aged": dashAged, "cash-forecast": dashCashForecast,
		"cost-classes": dashCostClasses} {
		a.Route("GET /api/reports/dashboard/"+tile, "ledger.read", h(f))
	}
	a.Route("GET /api/reports/dashboard/receivables", "invoice.read", h(dashReceivables))
	a.Route("GET /api/reports/dashboard/close", "ledger.read", h(dashClose))
	a.Route("GET /api/reports/dashboard/payables", "bill.read", h(dashPayables))
	a.Route("GET /api/reports/dashboard/for-you", "invoice.read", h(dashForYou))
}
