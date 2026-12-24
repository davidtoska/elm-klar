package main

import "strconv"

// Aged receivables and payables at a date (plan S29), read from the journal: every line on the
// control account belongs to a document, so the total is the balance of the account on that day,
// to the ore, also for a day long past.

// arDocs and apDocs name the invoice or bill behind each entry on the control account, reversals
// included.
const arDocs = `WITH own(entry_id,doc) AS MATERIALIZED (
 SELECT entry_id,id FROM invoices WHERE kind='invoice' AND entry_id IS NOT NULL
 UNION ALL SELECT entry_id,credit_of FROM invoices WHERE kind='credit_note' AND entry_id IS NOT NULL
 UNION ALL SELECT entry_id,invoice_id FROM payments WHERE entry_id IS NOT NULL
 UNION ALL SELECT entry_id,invoice_id FROM reminders WHERE entry_id IS NOT NULL
 UNION ALL SELECT id,source_id FROM journal_entries WHERE source='writeoff' AND reverses_id IS NULL),
 docs(entry_id,doc) AS (SELECT entry_id,doc FROM own UNION ALL SELECT e.id,o.doc FROM own o JOIN journal_entries e ON e.reverses_id=o.entry_id)
 SELECT i.id,i.number,c.id,c.name,i.issue_date,i.due_date,CAST(julianday(?1)-julianday(i.due_date) AS INTEGER),x.amount
 FROM (SELECT d.doc AS doc,SUM(l.base_debit-l.base_credit) AS amount FROM docs d JOIN journal_lines l ON l.entry_id=d.entry_id AND l.account_id=?2 AND l.entry_date<=?1
  GROUP BY d.doc HAVING SUM(l.base_debit-l.base_credit)<>0) x
 JOIN invoices i ON i.id=x.doc JOIN customers c ON c.id=i.customer_id
 ORDER BY c.name COLLATE NOCASE,c.id,i.due_date,i.id`

const apDocs = `WITH own(entry_id,doc) AS MATERIALIZED (
 SELECT entry_id,id FROM bills WHERE entry_id IS NOT NULL
 UNION ALL SELECT entry_id,bill_id FROM bill_payments WHERE entry_id IS NOT NULL),
 docs(entry_id,doc) AS (SELECT entry_id,doc FROM own UNION ALL SELECT e.id,o.doc FROM own o JOIN journal_entries e ON e.reverses_id=o.entry_id)
 SELECT b.id,b.number,s.id,s.name,b.bill_date,b.due_date,CAST(julianday(?1)-julianday(b.due_date) AS INTEGER),x.amount
 FROM (SELECT d.doc AS doc,SUM(l.base_credit-l.base_debit) AS amount FROM docs d JOIN journal_lines l ON l.entry_id=d.entry_id AND l.account_id=?2 AND l.entry_date<=?1
  GROUP BY d.doc HAVING SUM(l.base_credit-l.base_debit)<>0) x
 JOIN bills b ON b.id=x.doc JOIN suppliers s ON s.id=b.supplier_id
 ORDER BY s.name COLLATE NOCASE,s.id,b.due_date,b.id`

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
	key, query, sign := "ar", arDocs, int64(1)
	if side == "payables" {
		key, query, sign = "ap", apDocs, -1
	}
	account, err := accountIDByKey(db, key)
	if err != nil {
		return nil, err
	}
	out := &agedReport{Side: side, At: at, Items: []agedDoc{}}
	if err := db.QueryRow(`SELECT a.code,(SELECT COALESCE(SUM(base_debit-base_credit),0) FROM journal_lines WHERE account_id=a.id AND entry_date<=?) FROM accounts a WHERE a.id=?`,
		at, account).Scan(&out.Account, &out.Balance); err != nil {
		return nil, err
	}
	out.Balance *= sign
	rows, err := db.Query(query, at, account)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var d agedDoc
		if err := rows.Scan(&d.ID, &d.Number, &d.PartyID, &d.PartyName, &d.Date, &d.DueDate, &d.DaysLate, &d.Amount); err != nil {
			return nil, err
		}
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
