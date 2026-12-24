package main

import (
	"encoding/json"
	"maps"
	"slices"
	"strconv"
	"strings"
)

// Aged receivables and payables at a date (plan S29), read from the journal: every line on the
// control account belongs to a document, so the total is the balance of the account on that day,
// to the ore, also for a day long past.

// agedSource is where one side reads its documents. owners name the invoice or bill behind each entry on
// the control account; rows are the documents of the ids in a JSON list, by party and due date.
type agedSource struct {
	key          string
	sign         int64
	owners, rows string
}

var agedSources = map[string]agedSource{
	"receivables": {key: "ar", sign: 1, owners: `SELECT entry_id,COALESCE(credit_of,id) FROM invoices WHERE entry_id IS NOT NULL
 UNION ALL SELECT entry_id,invoice_id FROM payments WHERE entry_id IS NOT NULL
 UNION ALL SELECT entry_id,invoice_id FROM reminders WHERE entry_id IS NOT NULL
 UNION ALL SELECT id,source_id FROM journal_entries WHERE source='writeoff' AND reverses_id IS NULL`,
		rows: `SELECT i.id,i.number,c.id,c.name,i.issue_date,i.due_date,CAST(julianday(?1)-julianday(i.due_date) AS INTEGER)
 FROM json_each(?2) x JOIN invoices i ON i.id=x.value JOIN customers c ON c.id=i.customer_id
 ORDER BY c.name COLLATE NOCASE,c.id,i.due_date,i.id`},
	"payables": {key: "ap", sign: -1, owners: `SELECT entry_id,id FROM bills WHERE entry_id IS NOT NULL
 UNION ALL SELECT entry_id,bill_id FROM bill_payments WHERE entry_id IS NOT NULL`,
		rows: `SELECT b.id,b.number,s.id,s.name,b.bill_date,b.due_date,CAST(julianday(?1)-julianday(b.due_date) AS INTEGER)
 FROM json_each(?2) x JOIN bills b ON b.id=x.value JOIN suppliers s ON s.id=b.supplier_id
 ORDER BY s.name COLLATE NOCASE,s.id,b.due_date,b.id`},
}

// eachPair calls f with the two numbers of every row. SQLite sends them as one text, because handing over
// 70 000 rows one by one through database/sql was most of the time of the report.
func eachPair(db DB, f func(a, b int64), query string, args ...any) error {
	var text string
	if err := db.QueryRow(`WITH pair(a,b) AS (`+query+`) SELECT COALESCE(group_concat(a||' '||b,' '),'') FROM pair`, args...).Scan(&text); err != nil {
		return err
	}
	var first int64
	second := false
	for field := range strings.FieldsSeq(text) {
		n, err := strconv.ParseInt(field, 10, 64)
		if err != nil {
			return err
		}
		if second {
			f(first, n)
		}
		first, second = n, !second
	}
	return nil
}

// openDocs is the balance of the control account at the end of the day, and what each document has left
// on it, without those that come to zero. The lines and the documents are put together here and not in SQL: SQLite built an
// index of 31 000 entries for the join at every call, which was half the time of the report (S34).
func openDocs(db DB, src agedSource, account int64, at string) (balance int64, open map[int64]int64, err error) {
	moved := map[int64]int64{} // by entry
	if err := eachPair(db, func(entry, amount int64) { moved[entry] += src.sign * amount; balance += src.sign * amount },
		`SELECT entry_id,base_debit-base_credit FROM journal_lines WHERE account_id=? AND entry_date<=?`, account, at); err != nil {
		return 0, nil, err
	}
	reversal := map[int64]int64{} // the entry that reverses an entry
	if err := eachPair(db, func(entry, original int64) { reversal[original] = entry },
		`SELECT id,reverses_id FROM journal_entries WHERE reverses_id IS NOT NULL`); err != nil {
		return 0, nil, err
	}
	open = map[int64]int64{}
	err = eachPair(db, func(entry, doc int64) {
		amount := moved[entry]
		if back, ok := reversal[entry]; ok {
			amount += moved[back]
		}
		if amount != 0 {
			open[doc] += amount
		}
	}, src.owners)
	maps.DeleteFunc(open, func(_, amount int64) bool { return amount == 0 })
	return balance, open, err
}

// agedDoc is an invoice or a bill with something open on the day. Bucket is 0 (not due), 1 (1-30
// days late), 2 (31-60), 3 (61-90) or 4.
type agedDoc struct {
	ID        int64  `json:"id"`
	Number    string `json:"number"`
	PartyID   int64  `json:"partyId"`
	PartyName string `json:"partyName"`
	Date      string `json:"date"`
	DueDate   string `json:"dueDate"`
	DaysLate  int    `json:"daysLate"`
	Bucket    int    `json:"bucket"`
	Amount    int64  `json:"amount"`
}

type agedReport struct {
	Side    string    `json:"side"`
	At      string    `json:"at"`
	Items   []agedDoc `json:"items"`
	Buckets [5]int64  `json:"buckets"`
	Total   int64     `json:"total"`
	Account string    `json:"accountCode"`
	Balance int64     `json:"balance"` // of the control account at the date
}

func agedAt(db DB, side, at string) (*agedReport, error) {
	src := agedSources[side]
	account, err := accountIDByKey(db, src.key)
	if err != nil {
		return nil, err
	}
	out := &agedReport{Side: side, At: at, Items: []agedDoc{}}
	if err := db.QueryRow(`SELECT code FROM accounts WHERE id=?`, account).Scan(&out.Account); err != nil {
		return nil, err
	}
	balance, open, err := openDocs(db, src, account, at)
	if err != nil {
		return nil, err
	}
	out.Balance = balance
	ids, _ := json.Marshal(slices.Collect(maps.Keys(open)))
	if len(open) == 0 {
		return out, nil
	}
	rows, err := db.Query(src.rows, at, string(ids))
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var d agedDoc
		if err := rows.Scan(&d.ID, &d.Number, &d.PartyID, &d.PartyName, &d.Date, &d.DueDate, &d.DaysLate); err != nil {
			return nil, err
		}
		d.Amount = open[d.ID]
		switch {
		case d.DaysLate > 90:
			d.Bucket = 4
		case d.DaysLate > 0:
			d.Bucket = (d.DaysLate-1)/30 + 1
		}
		out.Buckets[d.Bucket] += d.Amount
		out.Total += d.Amount
		out.Items = append(out.Items, d)
	}
	return out, rows.Err()
}

func (c *Ctx) aged() (*agedReport, error) {
	side, at := c.str("side"), c.str("at")
	c.oneOf("side", "receivables", "payables")
	if side == "" {
		side = "receivables"
	}
	if at == "" {
		at = c.today
	} else if !validDate(at) {
		c.badParam("at", "Enter a valid date.", "Skriv inn en gyldig dato.")
	}
	if err := c.refused(); err != nil {
		return nil, err
	}
	return agedAt(c.db, side, at)
}

func getAged(c *Ctx) (any, error) { return c.aged() }

func exportAged(c *Ctx) (any, error) {
	report, err := c.aged()
	if err != nil {
		return nil, err
	}
	party := c.say("Customer", "Kunde")
	if report.Side == "payables" {
		party = c.say("Supplier", "Leverandør")
	}
	header := []string{party, c.say("Number", "Nummer"), c.say("Date", "Dato"), c.say("Due date", "Forfallsdato"), c.say("Days late", "Dager forfalt"), c.say("Amount (NOK)", "Beløp (NOK)")}
	rows := make([][]string, 0, len(report.Items)+1)
	for _, d := range report.Items {
		rows = append(rows, []string{d.PartyName, d.Number, d.Date, d.DueDate, strconv.Itoa(max(d.DaysLate, 0)), decimal(d.Amount)})
	}
	rows = append(rows, []string{c.say("Total", "Sum"), "", "", "", "", decimal(report.Total)})
	return c.statementCSV("aged-"+report.Side, header, rows)
}
