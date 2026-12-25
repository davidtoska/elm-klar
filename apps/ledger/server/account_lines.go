package main

import (
	"database/sql"
	"strconv"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// AccountLine is one posting on an account's ledger page. Balance is absent when a
// customer filter is set (a running balance over a subset means nothing).
type AccountLine struct {
	ID       int64  `json:"id"`
	EntryID  int64  `json:"entryId"`
	Number   string `json:"number"`
	Date     string `json:"date"`
	Memo     string `json:"memo"`
	MemoNb   string `json:"memoNb,omitempty"`
	Debit    int64  `json:"debit"`
	Credit   int64  `json:"credit"`
	Currency string `json:"currency"`
	Balance  *int64 `json:"balance,omitempty"`
}

// accountLinesAnswer is the list shape plus the figures of the whole filtered range.
type accountLinesAnswer struct {
	*klar.Page
	Opening int64 `json:"opening"`
	Closing int64 `json:"closing"`
	Debit   int64 `json:"debit"`
	Credit  int64 `json:"credit"`
}

// linesQuery holds the validated parameters of an account ledger request.
type linesQuery struct {
	id       int64
	from, to string
	customer int64
	desc     bool
	spec     *klar.List
}

// accountLinesSpec validates the parameters (only from, to, dir, customer, page, pageSize;
// sort and q are 422) and builds the list in the fixed order (entry_date, id); dir only flips the output.
func accountLinesSpec(c *Ctx) (*linesQuery, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	if _, err := loadAccount(c.db, id); err != nil {
		return nil, err
	}
	for _, p := range []string{"sort", "q"} {
		if c.str(p) != "" {
			c.badParam(p, "This list has a fixed order and no search.", "Denne listen har fast rekkefølge og ingen søk.")
		}
	}
	q := &linesQuery{id: id, desc: c.str("dir") == "desc"}
	// Every value here is a number or a date that
	// validDate parsed, so it is written into the SQL as a literal.
	cond := "l.account_id=" + strconv.FormatInt(id, 10)
	if from := c.str("from"); from != "" {
		if validDate(from) {
			q.from = from
			cond += " AND l.entry_date>='" + from + "'"
		} else {
			c.badParam("from", "Enter a date as YYYY-MM-DD.", "Skriv datoen som ÅÅÅÅ-MM-DD.")
		}
	}
	if to := c.str("to"); to != "" {
		if validDate(to) {
			q.to = to
			cond += " AND l.entry_date<='" + to + "'"
		} else {
			c.badParam("to", "Enter a date as YYYY-MM-DD.", "Skriv datoen som ÅÅÅÅ-MM-DD.")
		}
	}
	if v := c.str("customer"); v != "" {
		n, err := strconv.ParseInt(v, 10, 64)
		if err != nil || n < 1 {
			c.badParam("customer", "Use a customer id.", "Bruk en kunde-id.")
		} else {
			q.customer = n
			cond += " AND l.customer_id=" + strconv.FormatInt(n, 10)
		}
	}
	q.spec = &klar.List{
		Columns: `t.id,t.entry_id,(SELECT e.number FROM journal_entries e WHERE e.id=t.entry_id),t.entry_date,COALESCE(NULLIF(t.memo,''),(SELECT e.memo FROM journal_entries e WHERE e.id=t.entry_id)),t.base_debit,t.base_credit,
 (SELECT e.currency FROM journal_entries e WHERE e.id=t.entry_id)`,
		From:  `(SELECT * FROM journal_lines l WHERE ` + cond + `) t`,
		Sorts: map[string]string{"date": "t.entry_date"},
		Sort:  "date", Key: "t.id",
	}
	return q, nil
}

// totals returns opening (everything before from, under the same customer filter), and the
// debit and credit sums of the range.
func (q *linesQuery) totals(db DB) (opening, debit, credit int64, err error) {
	cust, custArgs := "", []any{}
	if q.customer != 0 {
		cust = " AND customer_id=?"
		custArgs = append(custArgs, q.customer)
	}
	if q.from != "" {
		args := append([]any{q.id, q.from}, custArgs...)
		if err = db.QueryRow(`SELECT COALESCE(SUM(base_debit-base_credit),0) FROM journal_lines WHERE account_id=? AND entry_date<?`+cust, args...).Scan(&opening); err != nil {
			return
		}
	}
	cond, args := ` AND 1=1`, []any{q.id}
	if q.from != "" {
		cond += " AND entry_date>=?"
		args = append(args, q.from)
	}
	if q.to != "" {
		cond += " AND entry_date<=?"
		args = append(args, q.to)
	}
	args = append(args, custArgs...)
	err = db.QueryRow(`SELECT COALESCE(SUM(base_debit),0),COALESCE(SUM(base_credit),0) FROM journal_lines WHERE account_id=?`+cond+cust, args...).Scan(&debit, &credit)
	return
}

func scanAccountLine(r *sql.Rows) (*AccountLine, error) {
	var x AccountLine
	err := r.Scan(&x.ID, &x.EntryID, &x.Number, &x.Date, &x.Memo, &x.Debit, &x.Credit, &x.Currency)
	x.MemoNb = memoNb(x.Memo)
	return &x, err
}

func accountLines(c *Ctx) (any, error) {
	q, err := accountLinesSpec(c)
	if err != nil {
		return nil, err
	}
	opening, debit, credit, err := q.totals(c.db)
	if err != nil {
		return nil, err
	}
	lines := []*AccountLine{}
	page, err := c.paged(q.spec, func(r *sql.Rows) (any, error) {
		x, err := scanAccountLine(r)
		lines = append(lines, x)
		return x, err
	})
	if err != nil {
		return nil, err
	}
	if q.customer == 0 && len(lines) > 0 {
		// The balance after the first line of the page, then line by line.
		var bal int64
		first := lines[0]
		if err := c.db.QueryRow(`SELECT COALESCE(SUM(base_debit-base_credit),0) FROM journal_lines WHERE account_id=? AND (entry_date,id)<=(?,?)`,
			q.id, first.Date, first.ID).Scan(&bal); err != nil {
			return nil, err
		}
		for i, x := range lines {
			if i > 0 && q.desc {
				bal -= lines[i-1].Debit - lines[i-1].Credit
			} else if i > 0 {
				bal += x.Debit - x.Credit
			}
			after := bal
			x.Balance = &after
		}
	}
	return &accountLinesAnswer{Page: page, Opening: opening, Closing: opening + debit - credit, Debit: debit, Credit: credit}, nil
}

func exportAccountLines(c *Ctx) (any, error) {
	q, err := accountLinesSpec(c)
	if err != nil {
		return nil, err
	}
	run, debit, credit, err := q.totals(c.db)
	if err != nil {
		return nil, err
	}
	if q.desc {
		run += debit - credit
	}
	header := []string{c.say("Entry", "Bilag"), c.say("Date", "Dato"), c.say("Memo", "Tekst"), c.say("Debit (NOK)", "Debet (NOK)"),
		c.say("Credit (NOK)", "Kredit (NOK)"), c.say("Currency", "Valuta"), c.say("Balance (NOK)", "Saldo (NOK)")}
	return c.writeCSV("account-"+strconv.FormatInt(q.id, 10), header, q.spec, func(r *sql.Rows) ([]string, error) {
		x, err := scanAccountLine(r)
		if err != nil {
			return nil, err
		}
		if !q.desc {
			run += x.Debit - x.Credit
		}
		bal := ""
		if q.customer == 0 {
			bal = decimal(run)
		}
		if q.desc {
			run -= x.Debit - x.Credit
		}
		return []string{x.Number, x.Date, c.memo(x.Memo), decimal(x.Debit), decimal(x.Credit), x.Currency, bal}, nil
	})
}

// accountTrend is the closing balance of the account at the end of each of the last twelve
// periods that have started (the sparkline of the chart of accounts). It reads period_balances,
// so it costs one small query however many lines the account has.
func accountTrend(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	if _, err := loadAccount(c.db, id); err != nil {
		return nil, err
	}
	rows, err := c.db.Query(`SELECT substr(p.start_date,1,7), COALESCE(b.debit-b.credit,0)
FROM periods p LEFT JOIN period_balances b ON b.period_id=p.id AND b.account_id=? WHERE p.start_date<=? ORDER BY p.start_date`, id, c.today)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	type point struct {
		Month   string `json:"month"`
		Balance int64  `json:"balance"`
	}
	all := []point{}
	var run int64
	for rows.Next() {
		var p point
		var move int64
		if err := rows.Scan(&p.Month, &move); err != nil {
			return nil, err
		}
		run += move
		p.Balance = run
		all = append(all, p)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	if len(all) > 12 {
		all = all[len(all)-12:]
	}
	return map[string]any{"items": all}, nil
}
