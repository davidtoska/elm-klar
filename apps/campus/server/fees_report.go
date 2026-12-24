package main

// The fee report (S31): what is open by age and year level, and what was collected per month, for one
// currency at a time. The chart, the table and the file read the same rows.

import (
	"bytes"
	"encoding/csv"
	"fmt"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

const collectedMonths = 12

type agedRow struct {
	YearLevel int64    `json:"yearLevel"`
	Invoices  int64    `json:"invoices"`
	Buckets   [5]int64 `json:"bucketsMinor"` // not due, 1-30, 31-60, 61-90 and over 90 days late
	Total     int64    `json:"totalMinor"`
}

type monthSum struct {
	Month  string `json:"month"`
	Amount int64  `json:"amountMinor"`
}

type feesReport struct {
	Currency   string     `json:"currency"`
	Today      string     `json:"today"`
	Aged       []*agedRow `json:"aged"`
	Total      int64      `json:"totalMinor"`
	Overdue    int64      `json:"overdueMinor"`
	Collected  []monthSum `json:"collected"`
	ThisMonth  int64      `json:"thisMonthMinor"`
	LastMonth  int64      `json:"lastMonthMinor"`
	Currencies []string   `json:"currencies"`
}

// ageBucket is the column of an open amount by how many days it is late.
func ageBucket(late int) int {
	switch {
	case late <= 0:
		return 0
	case late > 90:
		return 4
	default:
		return (late-1)/30 + 1
	}
}

func (c *Ctx) buildFeesReport() (*feesReport, error) {
	wanted, err := c.Values("currency", feeCurrencies...)
	if err != nil {
		return nil, err
	}
	r := &feesReport{Currency: "NOK", Today: schoolDate(c.Now()), Aged: []*agedRow{}, Collected: []monthSum{}, Currencies: feeCurrencies}
	if len(wanted) == 1 {
		r.Currency = wanted[0]
	} else if len(wanted) > 1 {
		return nil, c.Invalid("currency", "One currency at a time.", "Én valuta om gangen.")
	}
	today, err := time.Parse("2006-01-02", r.Today)
	if err != nil {
		return nil, err
	}
	rows, err := c.DB.Query(`SELECT s.year_level,i.due_on,`+openSQL+` FROM invoices i JOIN students s ON s.id=i.student_id
		WHERE i.currency=? AND i.status IN ('issued','partly_paid') ORDER BY s.year_level`, r.Currency)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var level, open int64
		var due string
		if err = rows.Scan(&level, &due, &open); err != nil {
			return nil, err
		}
		day, err := time.Parse("2006-01-02", due)
		if err != nil {
			return nil, err
		}
		if n := len(r.Aged); n == 0 || r.Aged[n-1].YearLevel != level {
			r.Aged = append(r.Aged, &agedRow{YearLevel: level})
		}
		row, at := r.Aged[len(r.Aged)-1], ageBucket(int(today.Sub(day).Hours()/24))
		row.Invoices++
		row.Buckets[at] += open
		row.Total += open
		r.Total += open
		if at > 0 {
			r.Overdue += open
		}
	}
	if err = rows.Err(); err != nil {
		return nil, err
	}
	first := time.Date(today.Year(), today.Month(), 1, 0, 0, 0, 0, time.UTC)
	for back := collectedMonths - 1; back >= 0; back-- {
		m := monthSum{Month: first.AddDate(0, -back, 0).Format("2006-01")}
		if err = c.DB.QueryRow(`SELECT COALESCE(sum(amount_minor),0) FROM payments WHERE currency=? AND reversed_at IS NULL AND received_on>=? AND received_on<?`,
			r.Currency, m.Month+"-01", first.AddDate(0, 1-back, 0).Format("2006-01-02")).Scan(&m.Amount); err != nil {
			return nil, err
		}
		r.Collected = append(r.Collected, m)
	}
	r.ThisMonth, r.LastMonth = r.Collected[collectedMonths-1].Amount, r.Collected[collectedMonths-2].Amount
	return r, nil
}

func (s *Server) feesReport(c *Ctx) (any, error) { return c.buildFeesReport() }

func (s *Server) feesReportCSV(c *Ctx) (any, error) {
	r, err := c.buildFeesReport()
	if err != nil {
		return nil, err
	}
	if err = c.Audit("export.csv", "report", 0, "Exported the fee report as CSV", nil); err != nil {
		return nil, err
	}
	var buf bytes.Buffer
	buf.WriteString("\xEF\xBB\xBF")
	w := csv.NewWriter(&buf)
	_ = w.Write([]string{c.Say("Year", "Trinn"), c.Say("Currency", "Valuta"), c.Say("Invoices", "Fakturaer"), c.Say("Not due", "Ikke forfalt"),
		c.Say("1-30 days", "1-30 dager"), c.Say("31-60 days", "31-60 dager"), c.Say("61-90 days", "61-90 dager"), c.Say("Over 90 days", "Over 90 dager"), c.Say("Total", "Sum")})
	for _, row := range r.Aged {
		cells := []string{fmt.Sprint(row.YearLevel), r.Currency, fmt.Sprint(row.Invoices)}
		for _, amount := range row.Buckets {
			cells = append(cells, minor(amount))
		}
		_ = w.Write(append(cells, minor(row.Total)))
	}
	w.Flush()
	return klar.File{Name: "campus-fee-report-" + r.Currency + "-" + r.Today + ".csv", Type: "text/csv; charset=utf-8", Body: buf.Bytes()}, nil
}
