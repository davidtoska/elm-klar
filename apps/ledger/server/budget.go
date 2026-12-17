package main

import (
	"database/sql"
	"fmt"
	"math/rand"
	"strconv"
)

// The budget per account (plan S24b): one budget per fiscal year (the calendar year), a line
// per postable income or cost account with four quarter amounts. Amounts are NOK minor units,
// positive in the account's natural direction (income credited, cost debited), so a budget
// reads like the profit and loss amount of the same account.

const budgetSQL = `
CREATE TABLE budgets(
  fiscal_year INTEGER PRIMARY KEY, version INTEGER NOT NULL DEFAULT 1,
  updated_by INTEGER REFERENCES users(id), updated_at TEXT NOT NULL);
CREATE TABLE budget_lines(
  fiscal_year INTEGER NOT NULL REFERENCES budgets(fiscal_year) ON DELETE CASCADE,
  account_id INTEGER NOT NULL REFERENCES accounts(id),
  q1 INTEGER NOT NULL DEFAULT 0, q2 INTEGER NOT NULL DEFAULT 0, q3 INTEGER NOT NULL DEFAULT 0, q4 INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY(fiscal_year, account_id));
`

// budgetRound is 1 000 NOK in minor units: the proposals and the seed round to it.
const budgetRound = 100000

// BudgetLine is one account of a budget.
type BudgetLine struct {
	AccountID int64    `json:"accountId"`
	Code      string   `json:"code"`
	Name      string   `json:"name"`
	NameNb    string   `json:"nameNb"`
	Kind      string   `json:"kind"`
	Q         [4]int64 `json:"-"`
	Q1        int64    `json:"q1"`
	Q2        int64    `json:"q2"`
	Q3        int64    `json:"q3"`
	Q4        int64    `json:"q4"`
}

func (l *BudgetLine) pack() {
	l.Q1, l.Q2, l.Q3, l.Q4 = l.Q[0], l.Q[1], l.Q[2], l.Q[3]
}

// monthBudget spreads a quarter amount over its three months by largest remainder: the
// months differ by at most one øre and always sum to the quarter. month is 0, 1 or 2.
func monthBudget(quarter int64, month int) int64 {
	if quarter < 0 {
		return -monthBudget(-quarter, month)
	}
	base, rest := quarter/3, quarter%3
	if int64(month) < rest {
		return base + 1
	}
	return base
}

// roundBudget rounds minor units to whole 1 000 NOK, halves away from zero.
func roundBudget(v int64) int64 {
	if v < 0 {
		return -roundBudget(-v)
	}
	return (v + budgetRound/2) / budgetRound * budgetRound
}

// budgetYearOK is the years a budget page exists for: two back to one ahead of today.
func budgetYearOK(year int, today string) bool {
	y := parseDay(today).Year()
	return year >= y-2 && year <= y+1
}

func budgetLines(db DB, year int) ([]BudgetLine, int64, error) {
	var version int64
	err := db.QueryRow(`SELECT version FROM budgets WHERE fiscal_year=?`, year).Scan(&version)
	if err == sql.ErrNoRows {
		return []BudgetLine{}, 0, nil
	}
	if err != nil {
		return nil, 0, err
	}
	rows, err := db.Query(`SELECT a.id,a.code,a.name,a.name_nb,a.kind,b.q1,b.q2,b.q3,b.q4
FROM budget_lines b JOIN accounts a ON a.id=b.account_id WHERE b.fiscal_year=? ORDER BY a.code`, year)
	if err != nil {
		return nil, 0, err
	}
	defer rows.Close()
	out := []BudgetLine{}
	for rows.Next() {
		var l BudgetLine
		if err := rows.Scan(&l.AccountID, &l.Code, &l.Name, &l.NameNb, &l.Kind, &l.Q[0], &l.Q[1], &l.Q[2], &l.Q[3]); err != nil {
			return nil, 0, err
		}
		l.pack()
		out = append(out, l)
	}
	return out, version, rows.Err()
}

// budgetAmounts is the budget of a range of whole months as one amount per account id,
// each quarter spread over its months (monthBudget).
func budgetAmounts(db DB, from, to string) (map[int64]int64, error) {
	out := map[int64]int64{}
	f, t := parseDay(from), parseDay(to)
	cache := map[int][]BudgetLine{}
	for m := f; !m.After(t); m = m.AddDate(0, 1, 0) {
		year := m.Year()
		lines, ok := cache[year]
		if !ok {
			var err error
			if lines, _, err = budgetLines(db, year); err != nil {
				return nil, err
			}
			cache[year] = lines
		}
		q, in := (int(m.Month())-1)/3, (int(m.Month())-1)%3
		for _, l := range lines {
			out[l.AccountID] += monthBudget(l.Q[q], in)
		}
	}
	return out, nil
}

// wholeMonths reports whether from is a first day and to a last day of a month.
func wholeMonths(from, to string) bool {
	f, t := parseDay(from), parseDay(to)
	return f.Day() == 1 && t.AddDate(0, 0, 1).Day() == 1
}

// quarterActuals is the movement of every income and cost account in each quarter of a year,
// in the account's natural direction.
func quarterActuals(db DB, year int) (map[int64][4]int64, error) {
	rows, err := db.Query(`SELECT l.account_id, a.kind, (CAST(substr(l.entry_date,6,2) AS INTEGER)-1)/3, SUM(l.base_credit-l.base_debit)
FROM journal_lines l JOIN accounts a ON a.id=l.account_id
WHERE a.kind IN ('revenue','expense') AND a.postable=1 AND l.entry_date>=? AND l.entry_date<=? GROUP BY 1,2,3`,
		strconv.Itoa(year)+"-01-01", strconv.Itoa(year)+"-12-31")
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := map[int64][4]int64{}
	for rows.Next() {
		var id int64
		var kind string
		var q int
		var sum int64
		if err := rows.Scan(&id, &kind, &q, &sum); err != nil {
			return nil, err
		}
		if kind == "expense" {
			sum = -sum
		}
		v := out[id]
		v[q] = sum
		out[id] = v
	}
	return out, rows.Err()
}

// budgetTotals sums income and cost lines per quarter and for the year.
func budgetTotals(lines []BudgetLine) map[string]any {
	var income, costs [5]int64
	for _, l := range lines {
		target := &costs
		if l.Kind == "revenue" {
			target = &income
		}
		for i, v := range l.Q {
			target[i] += v
			target[4] += v
		}
	}
	pack := func(a [5]int64) map[string]int64 {
		return map[string]int64{"q1": a[0], "q2": a[1], "q3": a[2], "q4": a[3], "year": a[4]}
	}
	return map[string]any{"income": pack(income), "costs": pack(costs)}
}

func (c *Ctx) budgetAnswer(year int, version int64, lines []BudgetLine) map[string]any {
	return map[string]any{"year": year, "thisYear": parseDay(c.today).Year(), "version": version, "exists": version > 0, "lines": lines, "totals": budgetTotals(lines)}
}

func budgetYear(c *Ctx) (int, error) {
	text := c.r.PathValue("year")
	if text == "current" {
		text = strconv.Itoa(parseDay(c.today).Year())
	}
	year, err := strconv.Atoi(text)
	if err != nil || !budgetYearOK(year, c.today) {
		return 0, fail(404, "notFound", "There is no budget page for that year.")
	}
	return year, nil
}

// GET /api/budgets/:year
func getBudget(c *Ctx) (any, error) {
	year, err := budgetYear(c)
	if err != nil {
		return nil, err
	}
	lines, version, err := budgetLines(c.db, year)
	if err != nil {
		return nil, err
	}
	return c.budgetAnswer(year, version, lines), nil
}

// GET /api/budgets/:year/proposal?basis=actuals|budget: lines made from the year before; nothing is written.
func budgetProposal(c *Ctx) (any, error) {
	year, err := budgetYear(c)
	if err != nil {
		return nil, err
	}
	basis := c.str("basis")
	if basis != "actuals" && basis != "budget" {
		c.badParam("basis", "Choose actuals or budget.", "Velg actuals eller budget.")
	}
	if err := c.refused(); err != nil {
		return nil, err
	}
	var version int64
	if err := c.db.QueryRow(`SELECT COALESCE((SELECT version FROM budgets WHERE fiscal_year=?),0)`, year).Scan(&version); err != nil {
		return nil, err
	}
	var lines []BudgetLine
	if basis == "budget" {
		if lines, _, err = budgetLines(c.db, year-1); err != nil {
			return nil, err
		}
	} else {
		actual, err := quarterActuals(c.db, year-1)
		if err != nil {
			return nil, err
		}
		chart, err := chartOf(c.db, "revenue", "expense")
		if err != nil {
			return nil, err
		}
		lines = []BudgetLine{}
		for _, a := range chart {
			q, ok := actual[a.ID]
			if !ok {
				continue
			}
			l := BudgetLine{AccountID: a.ID, Code: a.Code, Name: a.Name, NameNb: nameNb(a), Kind: a.Kind}
			for i := range q {
				l.Q[i] = roundBudget(q[i])
			}
			l.pack()
			lines = append(lines, l)
		}
	}
	if lines == nil {
		lines = []BudgetLine{}
	}
	return c.budgetAnswer(year, version, lines), nil
}

type budgetInput struct {
	Version int64 `json:"version"`
	Lines   []struct {
		Account string `json:"account"`
		Q1      int64  `json:"q1"`
		Q2      int64  `json:"q2"`
		Q3      int64  `json:"q3"`
		Q4      int64  `json:"q4"`
	} `json:"lines"`
}

// PUT /api/budgets/:year replaces the year's lines in one transaction.
func putBudget(c *Ctx) (any, error) {
	year, err := budgetYear(c)
	if err != nil {
		return nil, err
	}
	var in budgetInput
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	lines, version, err := budgetLines(c.db, year)
	if err != nil {
		return nil, err
	}
	if in.Version != version {
		p := fail(409, "conflict", "Someone else saved this budget. Review their version before saving.").(*Problem)
		p.Current = c.budgetAnswer(year, version, lines)
		return nil, p
	}
	v := fieldErrors{}
	type target struct {
		id int64
		q  [4]int64
	}
	var ok []target
	seen := map[string]bool{}
	for i, l := range in.Lines {
		field := fmt.Sprintf("lines.%d.account", i)
		var id int64
		var kind string
		var postable int
		err := c.db.QueryRow(`SELECT id,kind,postable FROM accounts WHERE code=?`, l.Account).Scan(&id, &kind, &postable)
		switch {
		case err == sql.ErrNoRows:
			v.add(field, c.say("There is no account with this code.", "Det finnes ingen konto med denne koden."))
		case err != nil:
			return nil, err
		case kind != "revenue" && kind != "expense":
			v.add(field, c.say("Only income and cost accounts have a budget.", "Bare inntekts- og kostnadskontoer har budsjett."))
		case postable != 1:
			v.add(field, c.say("This is a header account; budget its postable accounts.", "Dette er en overskriftskonto; budsjetter kontoene under."))
		case seen[l.Account]:
			v.add(field, c.say("This account is already in the budget.", "Denne kontoen er allerede i budsjettet."))
		default:
			ok = append(ok, target{id, [4]int64{l.Q1, l.Q2, l.Q3, l.Q4}})
		}
		seen[l.Account] = true
	}
	if e := v.err(); e != nil {
		return nil, e
	}
	if version == 0 {
		_, err = c.db.Exec(`INSERT INTO budgets(fiscal_year,version,updated_by,updated_at) VALUES(?,1,?,?)`, year, c.user.ID, c.stamp())
	} else {
		_, err = c.db.Exec(`UPDATE budgets SET version=version+1,updated_by=?,updated_at=? WHERE fiscal_year=?`, c.user.ID, c.stamp(), year)
	}
	if err != nil {
		return nil, err
	}
	if _, err := c.db.Exec(`DELETE FROM budget_lines WHERE fiscal_year=?`, year); err != nil {
		return nil, err
	}
	for _, t := range ok {
		if _, err := c.db.Exec(`INSERT INTO budget_lines(fiscal_year,account_id,q1,q2,q3,q4) VALUES(?,?,?,?,?,?)`, year, t.id, t.q[0], t.q[1], t.q[2], t.q[3]); err != nil {
			return nil, err
		}
	}
	if err := c.audit("budget.save", "budget", int64(year), fmt.Sprintf("%d: %d lines", year, len(ok))); err != nil {
		return nil, err
	}
	lines, version, err = budgetLines(c.db, year)
	if err != nil {
		return nil, err
	}
	return c.budgetAnswer(year, version, lines), nil
}

// seedBudget gives last year and this year a budget: last year's is that year's actuals per
// quarter times a factor per account between 0.92 and 1.08, this year's is last year's
// actuals times 1.06, both rounded to whole 1 000 NOK. Next year has none.
func (e *seedEnv) seedBudget() error {
	rng := rand.New(rand.NewSource(20260214))
	chart, err := chartOf(e.db, "revenue", "expense")
	if err != nil {
		return err
	}
	base, err := quarterActuals(e.db, e.today.Year()-1)
	if err != nil {
		return err
	}
	factor := map[int64]int64{}
	for _, a := range chart {
		factor[a.ID] = 920 + int64(rng.Intn(161))
	}
	for _, year := range []int{e.today.Year() - 1, e.today.Year()} {
		if _, err := e.db.Exec(`INSERT INTO budgets(fiscal_year,version,updated_by,updated_at) VALUES(?,1,?,?)`, year, e.ids["_kari"], e.at); err != nil {
			return err
		}
		for _, a := range chart {
			q := base[a.ID]
			f := factor[a.ID]
			if year == e.today.Year() {
				f = 1060
			}
			if _, err := e.db.Exec(`INSERT INTO budget_lines(fiscal_year,account_id,q1,q2,q3,q4) VALUES(?,?,?,?,?,?)`, year, a.ID,
				roundBudget(q[0]*f/1000), roundBudget(q[1]*f/1000), roundBudget(q[2]*f/1000), roundBudget(q[3]*f/1000)); err != nil {
				return err
			}
		}
	}
	return nil
}
