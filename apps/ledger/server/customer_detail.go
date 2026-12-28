package main

import (
	"database/sql"
	"time"
)

// monthRevenue is one bar of the customer's revenue chart.
type monthRevenue struct {
	Month  string `json:"month"`
	Amount int64  `json:"amount"`
}

// CustomerDetail is the customer with the figures and the trail of the detail page.
type CustomerDetail struct {
	*Customer
	AvgDaysToPay *float64       `json:"avgDaysToPay"`
	Revenue12    int64          `json:"revenue12"` // base currency, last 12 months, credit notes subtracted
	ByMonth      []monthRevenue `json:"byMonth"`
	OverLimit    bool           `json:"overLimit"`
	Trail        []AuditRow     `json:"trail"`
}

func getCustomer(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	cu, err := loadCustomer(c.db, c.today, id)
	if err != nil {
		return nil, err
	}
	d := &CustomerDetail{Customer: cu, ByMonth: []monthRevenue{}}
	var avg sql.NullFloat64
	if err := c.db.QueryRow(`SELECT AVG(julianday(p.pay_date)-julianday(i.issue_date)) FROM payments p JOIN invoices i ON i.id=p.invoice_id
 WHERE i.customer_id=? AND i.kind='invoice'`, id).Scan(&avg); err != nil {
		return nil, err
	}
	if avg.Valid {
		d.AvgDaysToPay = &avg.Float64
	}
	today, _ := time.Parse("2006-01-02", c.today)
	first := time.Date(today.Year(), today.Month(), 1, 0, 0, 0, 0, time.UTC).AddDate(0, -11, 0)
	byMonth := map[string]int64{}
	rows, err := c.db.Query(`SELECT substr(issue_date,1,7), SUM(CASE WHEN kind='credit_note' THEN -net ELSE net END*rate_ppm/1000000)
 FROM invoices WHERE customer_id=? AND status IN ('issued','paid','credited') AND issue_date >= ? GROUP BY 1`, id, first.Format("2006-01-02"))
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var m string
		var a int64
		if err := rows.Scan(&m, &a); err != nil {
			_ = rows.Close()
			return nil, err
		}
		byMonth[m] = a
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	_ = rows.Close()
	for i := 0; i < 12; i++ {
		m := first.AddDate(0, i, 0).Format("2006-01")
		d.ByMonth = append(d.ByMonth, monthRevenue{m, byMonth[m]})
		d.Revenue12 += byMonth[m]
	}
	d.OverLimit = cu.CreditLimit > 0 && cu.Outstanding > cu.CreditLimit
	d.Trail, err = trailOf(c.db, "customer", id)
	if err != nil {
		return nil, err
	}
	return d, nil
}

// statementItem is one open item of the customer statement.
type statementItem struct {
	InvoiceID   int64  `json:"invoiceId"`
	Number      string `json:"number"`
	Kind        string `json:"kind"`
	IssueDate   string `json:"issueDate"`
	DueDate     string `json:"dueDate"`
	Currency    string `json:"currency"`
	Gross       int64  `json:"gross"`
	Outstanding int64  `json:"outstanding"`
	Base        int64  `json:"base"`    // outstanding in NOK
	Running     int64  `json:"running"` // running NOK balance, oldest first
}

type statement struct {
	From    string          `json:"from"`
	To      string          `json:"to"`
	Items   []statementItem `json:"items"`
	Balance int64           `json:"balance"`
}

// customerStatement lists the issued invoices of the customer with something outstanding,
// dated within the range, oldest first, with a running balance in NOK.
func customerStatement(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	if _, err := loadCustomer(c.db, c.today, id); err != nil {
		return nil, err
	}
	cond, bounds := c.dateBounds("i.issue_date")
	if err := c.bad.err(); err != nil {
		return nil, err
	}
	where := ""
	if cond != "" {
		where = " AND " + cond
	}
	args := append([]any{id}, bounds...)
	rows, err := c.db.Query(`SELECT i.id,COALESCE(i.number,''),i.kind,i.issue_date,i.due_date,i.currency,i.gross,i.outstanding,
 i.base_claim-i.base_settled FROM invoices i WHERE i.customer_id=? AND i.kind='invoice' AND i.base_claim<>i.base_settled`+where+` ORDER BY i.issue_date, i.id`, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := &statement{From: c.str("from"), To: c.str("to"), Items: []statementItem{}}
	for rows.Next() {
		var it statementItem
		if err := rows.Scan(&it.InvoiceID, &it.Number, &it.Kind, &it.IssueDate, &it.DueDate, &it.Currency, &it.Gross, &it.Outstanding, &it.Base); err != nil {
			return nil, err
		}
		out.Balance += it.Base
		it.Running = out.Balance
		out.Items = append(out.Items, it)
	}
	return out, rows.Err()
}
