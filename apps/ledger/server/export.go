package main

import (
	"database/sql"
	"encoding/csv"
	"fmt"
	"strconv"
	"strings"
)

// rawAnswer is what a handler returns after it wrote the whole answer itself (a file).
type rawAnswer struct{}

const csvRowLimit = 100000

// csvGuard stops a spreadsheet from running a cell as a formula (COMMON 1.18).
func csvGuard(s string) string {
	if _, err := strconv.ParseFloat(s, 64); err == nil {
		return s // a plain number, such as a negative amount
	}
	if s != "" && strings.ContainsAny(s[:1], "=+-@\t") {
		return "'" + s
	}
	return s
}

// decimal writes minor units as a plain decimal with a dot.
func decimal(minor int64) string {
	sign := ""
	if minor < 0 {
		sign, minor = "-", -minor
	}
	return fmt.Sprintf("%s%d.%02d", sign, minor/100, minor%100)
}

// writeCSV streams the rows of a list, without paging, as an attachment: a byte order
// mark, a header row in the request's language, at most csvRowLimit rows.
func (c *Ctx) writeCSV(name string, header []string, l *listSpec, row func(*sql.Rows) ([]string, error)) (any, error) {
	if err := c.bad.err(); err != nil {
		return nil, err
	}
	where := ""
	if len(l.where) > 0 {
		where = " WHERE " + strings.Join(l.where, " AND ")
	}
	expr := l.sorts[l.defaultSort]
	if k := c.str("sort"); k != "" {
		e, ok := l.sorts[k]
		if !ok {
			return nil, &Problem{Status: 422, Code: "validation", Message: "Some fields need attention.", Fields: map[string]string{"sort": c.say("Unknown sort key.", "Ukjent sorteringsnøkkel.")}}
		}
		expr = e
	}
	dir := l.defaultDir
	if d := strings.ToLower(c.str("dir")); d == "asc" || d == "desc" {
		dir = d
	}
	rows, err := c.db.Query("SELECT "+l.columns+" FROM "+l.from+where+" ORDER BY "+expr+" "+dir+", 1 "+dir+" LIMIT "+strconv.Itoa(csvRowLimit+1), l.args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	h := c.w.Header()
	h.Set("Content-Type", "text/csv; charset=utf-8")
	h.Set("Content-Disposition", `attachment; filename="ledger-`+name+`-`+c.today+`.csv"`)
	h.Set("Cache-Control", "no-store")
	_, _ = c.w.Write([]byte("\xef\xbb\xbf"))
	w := csv.NewWriter(c.w)
	_ = w.Write(header)
	n := 0
	for rows.Next() {
		if n == csvRowLimit {
			_ = w.Write([]string{c.say("The export was cut at 100000 rows.", "Eksporten er kuttet ved 100000 rader.")})
			break
		}
		cells, err := row(rows)
		if err != nil {
			break // the headers are sent; the answer ends here
		}
		for i := range cells {
			cells[i] = csvGuard(cells[i])
		}
		_ = w.Write(cells)
		n++
	}
	w.Flush()
	if err := c.audit("export.csv", name, 0, strconv.Itoa(n)+" rows"); err != nil {
		return nil, err
	}
	return rawAnswer{}, nil
}

func exportCustomers(c *Ctx) (any, error) {
	header := []string{c.say("Number", "Nummer"), c.say("Name", "Navn"), c.say("Country", "Land"), c.say("Currency", "Valuta"),
		c.say("Email", "E-post"), c.say("Org. no.", "Org.nr."), c.say("Payment days", "Betalingsdager"), c.say("Language", "Språk"),
		c.say("Outstanding (NOK)", "Utestående (NOK)"), c.say("Overdue (NOK)", "Forfalt (NOK)"), c.say("Last invoice", "Siste faktura"), c.say("Active", "Aktiv")}
	return c.writeCSV("customers", header, customerList(c), func(r *sql.Rows) ([]string, error) {
		cu, err := scanCustomer(r)
		if err != nil {
			return nil, err
		}
		return []string{cu.Number, cu.Name, cu.Country, cu.Currency, cu.Email, cu.OrgNo, strconv.Itoa(cu.PaymentDays), cu.Language,
			decimal(cu.Outstanding), decimal(cu.Overdue), cu.LastInvoice, strconv.FormatBool(cu.Active)}, nil
	})
}
