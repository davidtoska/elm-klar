package main

import (
	"database/sql"
	"encoding/json"
	"io"
	"net/http"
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
	l := &listSpec{}
	c.dateFilter(l, "i.issue_date")
	if err := c.bad.err(); err != nil {
		return nil, err
	}
	where := ""
	for _, w := range l.where {
		where += " AND " + w
	}
	args := append([]any{id}, l.args...)
	rows, err := c.db.Query(`SELECT i.id,COALESCE(i.number,''),i.kind,i.issue_date,i.due_date,i.currency,i.gross,i.gross-i.paid_amount,
 (i.gross-i.paid_amount)*i.rate_ppm/1000000 FROM invoices i WHERE i.customer_id=? AND i.status='issued'`+where+` ORDER BY i.issue_date, i.id`, args...)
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

// savedViewLists are the lists whose views a person may keep.
var savedViewLists = map[string]bool{"journal": true, "customers": true, "invoices": true}

type viewsBody struct {
	Views json.RawMessage `json:"views"`
}

func getViews(c *Ctx) (any, error) {
	list := c.r.PathValue("list")
	if !savedViewLists[list] {
		return nil, fail(404, "notFound", "Not found.")
	}
	var raw string
	err := c.db.QueryRow(`SELECT json FROM saved_views WHERE user_id=? AND list=?`, c.user.ID, list).Scan(&raw)
	if err == sql.ErrNoRows {
		return viewsBody{Views: json.RawMessage("null")}, nil
	}
	if err != nil {
		return nil, err
	}
	return viewsBody{Views: json.RawMessage(raw)}, nil
}

func putViews(c *Ctx) (any, error) {
	list := c.r.PathValue("list")
	if !savedViewLists[list] {
		return nil, fail(404, "notFound", "Not found.")
	}
	body, err := io.ReadAll(http.MaxBytesReader(c.w, c.r.Body, 64<<10))
	if err != nil {
		return nil, fail(413, "payloadTooLarge", "The request body is too large or unreadable.")
	}
	var in viewsBody
	if err := json.Unmarshal(body, &in); err != nil || len(in.Views) == 0 {
		return nil, fail(400, "badRequest", "The request body is not valid JSON for this request.")
	}
	if _, err := c.db.Exec(`INSERT INTO saved_views(user_id,list,json,updated_at) VALUES(?,?,?,?)
 ON CONFLICT(user_id,list) DO UPDATE SET json=excluded.json, updated_at=excluded.updated_at`, c.user.ID, list, string(in.Views), c.stamp()); err != nil {
		return nil, err
	}
	if err := c.audit("views.save", "views", 0, list); err != nil {
		return nil, err
	}
	return in, nil
}
