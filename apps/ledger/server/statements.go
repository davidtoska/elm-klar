package main

import (
	"bytes"
	"encoding/csv"
	"strconv"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// The three statements (plan 5.5). All are sums of journal lines in base currency over an
// entry-date range; the account ledger of the same range (`/api/accounts/:id/lines?from=&to=`)
// shows the same sum, which is what makes every figure a drill-down.

const dayFormat = "2006-01-02"

// statementRange reads from and to (fiscal-year start and today when absent) and refuses
// a malformed date or from after to with a 422 naming the parameter.
func (c *Ctx) statementRange() (from, to string) {
	today := parseDay(c.today)
	from, to = time.Date(today.Year(), 1, 1, 0, 0, 0, 0, time.UTC).Format(dayFormat), c.today
	for name, target := range map[string]*string{"from": &from, "to": &to} {
		if v := c.str(name); v != "" {
			if validDate(v) {
				*target = v
			} else {
				c.badParam(name, "Enter a date as YYYY-MM-DD.", "Skriv datoen som ÅÅÅÅ-MM-DD.")
			}
		}
	}
	if validDate(from) && validDate(to) && from > to {
		c.badParam("to", "The end date is before the start date.", "Sluttdatoen er før startdatoen.")
	}
	return from, to
}

// movement is the debit and credit of every account over a range, by account id.
type movement struct{ debit, credit int64 }

// throughSQL sums every account up to and including a day (?1): the stored balances of the periods that are
// over by then, and the lines dated after the last of them. Two years of lines are 136 000 rows, and
// the balances about 2 000.
const throughSQL = `WITH whole AS MATERIALIZED (SELECT id,end_date FROM periods WHERE end_date<=?1),
 edge(day) AS MATERIALIZED (SELECT COALESCE(MAX(end_date),'') FROM whole)
SELECT account_id,SUM(debit),SUM(credit) FROM (
 SELECT account_id,debit,credit FROM period_balances WHERE period_id IN (SELECT id FROM whole)
 UNION ALL
 SELECT l.account_id,l.base_debit,l.base_credit FROM edge CROSS JOIN accounts a CROSS JOIN journal_lines l
  WHERE l.account_id=a.id AND l.entry_date>edge.day AND l.entry_date<=?1
) GROUP BY account_id`

// movementsThrough is the debit and credit of every account with a line on the day or before it.
func movementsThrough(db DB, day string) (map[int64]movement, error) {
	rows, err := db.Query(throughSQL, day)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := map[int64]movement{}
	for rows.Next() {
		var id int64
		var m movement
		if err := rows.Scan(&id, &m.debit, &m.credit); err != nil {
			return nil, err
		}
		out[id] = m
	}
	return out, rows.Err()
}

func movements(db DB, from, to string) (map[int64]movement, error) {
	_, within, err := movementsFrom(db, from, to)
	return within, err
}

// movementsFrom is the movements before a day and those from it to the end of another.
func movementsFrom(db DB, from, to string) (before, within map[int64]movement, err error) {
	if before, err = movementsThrough(db, daysBefore(from, 1)); err != nil {
		return nil, nil, err
	}
	if within, err = movementsThrough(db, to); err != nil {
		return nil, nil, err
	}
	for id, b := range before {
		all := within[id]
		within[id] = movement{all.debit - b.debit, all.credit - b.credit}
	}
	return before, within, nil
}

type stmtAccount struct {
	ID                 int64
	Code, Name, NameNb string
	Kind               string
}

func chartOf(db DB, kinds ...string) ([]stmtAccount, error) {
	rows, err := db.Query(`SELECT id,code,name,name_nb,kind FROM accounts WHERE postable=1 ORDER BY code`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []stmtAccount
	for rows.Next() {
		var a stmtAccount
		if err := rows.Scan(&a.ID, &a.Code, &a.Name, &a.NameNb, &a.Kind); err != nil {
			return nil, err
		}
		for _, k := range kinds {
			if a.Kind == k {
				out = append(out, a)
				break
			}
		}
	}
	return out, rows.Err()
}

func nameNb(a stmtAccount) string {
	if a.NameNb == "" {
		return a.Name
	}
	return a.NameNb
}

// ---- trial balance ----

// TrialRow is one account's opening balance, movement and closing balance (debit positive).
type TrialRow struct {
	AccountID int64  `json:"accountId"`
	Code      string `json:"code"`
	Name      string `json:"name"`
	NameNb    string `json:"nameNb"`
	Kind      string `json:"kind"`
	Opening   int64  `json:"opening"`
	Debit     int64  `json:"debit"`
	Credit    int64  `json:"credit"`
	Closing   int64  `json:"closing"`
}

func trialBalance(c *Ctx) (any, error) {
	from, to := c.statementRange()
	if err := c.refused(); err != nil {
		return nil, err
	}
	chart, err := chartOf(c.db, "asset", "liability", "equity", "revenue", "expense")
	if err != nil {
		return nil, err
	}
	rows, err := trialRows(c.db, chart, from, to)
	if err != nil {
		return nil, err
	}
	var opening, debit, credit, closing int64
	for _, r := range rows {
		opening += r.Opening
		debit += r.Debit
		credit += r.Credit
		closing += r.Closing
	}
	return map[string]any{"from": from, "to": to, "rows": rows, "opening": opening, "debit": debit, "credit": credit,
		"closing": closing, "balanced": debit == credit && opening == 0 && closing == 0, "difference": debit - credit}, nil
}

func trialRows(db DB, chart []stmtAccount, from, to string) ([]TrialRow, error) {
	before, within, err := movementsFrom(db, from, to)
	if err != nil {
		return nil, err
	}
	rows := []TrialRow{}
	for _, a := range chart {
		b, m := before[a.ID], within[a.ID]
		if b == (movement{}) && m == (movement{}) {
			continue
		}
		open := b.debit - b.credit
		rows = append(rows, TrialRow{a.ID, a.Code, a.Name, nameNb(a), a.Kind, open, m.debit, m.credit, open + m.debit - m.credit})
	}
	return rows, nil
}

// ---- profit and loss ----

// PLRow is one revenue or expense account in a section: the amount is positive for revenue
// credited and for cost debited, so each line reads as the account ledger's total would.
type PLRow struct {
	AccountID int64  `json:"accountId"`
	Code      string `json:"code"`
	Name      string `json:"name"`
	NameNb    string `json:"nameNb"`
	Section   string `json:"section"`
	Amount    int64  `json:"amount"`
	Compare   int64  `json:"compare"`
}

// plSection names the section of an account by the first digit of its code.
func plSection(a stmtAccount) string {
	switch {
	case a.Kind == "revenue":
		return "revenue"
	case a.Code[0] == '4':
		return "goods"
	case a.Code[0] == '5':
		return "payroll"
	case a.Code[0] == '8':
		return "financial"
	}
	return "other"
}

// compareRange is the range a comparison reads: "previous" is the range of the same length
// just before (whole months shift by whole months), "lastYear" the same dates a year earlier.
func compareRange(mode, from, to string) (string, string, bool) {
	f, t := parseDay(from), parseDay(to)
	switch mode {
	case "lastYear":
		return f.AddDate(-1, 0, 0).Format(dayFormat), t.AddDate(-1, 0, 0).Format(dayFormat), true
	case "previous":
		if f.Day() == 1 && t.AddDate(0, 0, 1).Day() == 1 {
			months := (t.Year()-f.Year())*12 + int(t.Month()) - int(f.Month()) + 1
			return f.AddDate(0, -months, 0).Format(dayFormat), f.AddDate(0, 0, -1).Format(dayFormat), true
		}
		days := int(t.Sub(f).Hours()/24) + 1
		return f.AddDate(0, 0, -days).Format(dayFormat), f.AddDate(0, 0, -1).Format(dayFormat), true
	}
	return "", "", false
}

func profitLoss(c *Ctx) (any, error) {
	from, to := c.statementRange()
	mode := c.str("compare")
	if mode != "" && mode != "none" && mode != "previous" && mode != "lastYear" && mode != "budget" {
		c.badParam("compare", "Choose none, previous, lastYear or budget.", "Velg none, previous, lastYear eller budget.")
	}
	if mode == "budget" && validDate(from) && validDate(to) && !wholeMonths(from, to) {
		c.badParam("compare", "The budget is compared for whole months only.", "Budsjettet sammenlignes bare for hele måneder.")
	}
	if err := c.refused(); err != nil {
		return nil, err
	}
	chart, err := chartOf(c.db, "revenue", "expense")
	if err != nil {
		return nil, err
	}
	current, err := movements(c.db, from, to)
	if err != nil {
		return nil, err
	}
	cf, ct, compared := compareRange(mode, from, to)
	other := map[int64]movement{}
	if mode == "budget" {
		cf, ct, compared = from, to, true
		amounts, err := budgetAmounts(c.db, from, to)
		if err != nil {
			return nil, err
		}
		for _, a := range chart {
			if a.Kind == "revenue" {
				other[a.ID] = movement{credit: amounts[a.ID]}
			} else {
				other[a.ID] = movement{debit: amounts[a.ID]}
			}
		}
	} else if compared {
		if other, err = movements(c.db, cf, ct); err != nil {
			return nil, err
		}
	}
	amount := func(a stmtAccount, m movement) int64 {
		if a.Kind == "revenue" {
			return m.credit - m.debit
		}
		return m.debit - m.credit
	}
	rows := []PLRow{}
	sums := map[string][2]int64{}
	for _, a := range chart {
		m, o := current[a.ID], other[a.ID]
		if m == (movement{}) && o == (movement{}) {
			continue
		}
		r := PLRow{a.ID, a.Code, a.Name, nameNb(a), plSection(a), amount(a, m), amount(a, o)}
		rows = append(rows, r)
		s := sums[r.Section]
		sums[r.Section] = [2]int64{s[0] + r.Amount, s[1] + r.Compare}
	}
	out := map[string]any{"from": from, "to": to, "rows": rows, "compare": mode, "compared": compared,
		"totals": plTotals(sums, 0), "compareTotals": plTotals(sums, 1)}
	if compared {
		out["compareFrom"], out["compareTo"] = cf, ct
	}
	return out, nil
}

// plTotals are the subtotals of one column: gross profit, operating result, result.
func plTotals(sums map[string][2]int64, i int) map[string]int64 {
	revenue, goods, payroll, other, financial := sums["revenue"][i], sums["goods"][i], sums["payroll"][i], sums["other"][i], sums["financial"][i]
	gross := revenue - goods
	operating := gross - payroll - other
	return map[string]int64{"revenue": revenue, "goods": goods, "grossProfit": gross, "payroll": payroll, "other": other,
		"operatingResult": operating, "financial": financial, "result": operating - financial}
}

// ---- balance sheet ----

// BSRow is one balance sheet account: assets positive when debited, liabilities and equity
// positive when credited.
type BSRow struct {
	AccountID int64  `json:"accountId"`
	Code      string `json:"code"`
	Name      string `json:"name"`
	NameNb    string `json:"nameNb"`
	Section   string `json:"section"`
	Amount    int64  `json:"amount"`
	Compare   int64  `json:"compare"`
}

// balanceAt is every account's balance (debit minus credit) up to and including a date, and
// the result of the revenue and expense accounts before the fiscal year of the date and from
// its start to the date (credit minus debit).
type balanceAt struct {
	balance         map[int64]int64
	prior, thisYear int64
}

func balancesAt(db DB, chart []stmtAccount, at string) (*balanceAt, error) {
	before, within, err := movementsFrom(db, strconv.Itoa(parseDay(at).Year())+"-01-01", at)
	if err != nil {
		return nil, err
	}
	b := &balanceAt{balance: map[int64]int64{}}
	for id, m := range within {
		b.balance[id] = before[id].debit - before[id].credit + m.debit - m.credit
	}
	for _, a := range chart {
		if a.Kind != "revenue" && a.Kind != "expense" {
			continue
		}
		v := before[a.ID].debit - before[a.ID].credit
		b.prior -= v
		b.thisYear -= b.balance[a.ID] - v
	}
	return b, nil
}

func balanceSheet(c *Ctx) (any, error) {
	at := c.today
	if v := c.str("at"); v != "" {
		if validDate(v) {
			at = v
		} else {
			c.badParam("at", "Enter a date as YYYY-MM-DD.", "Skriv datoen som ÅÅÅÅ-MM-DD.")
		}
	}
	mode := c.str("compare")
	if mode != "" && mode != "none" && mode != "lastYear" && mode != "lastMonth" {
		c.badParam("compare", "Choose none, lastYear or lastMonth.", "Velg none, lastYear eller lastMonth.")
	}
	if err := c.refused(); err != nil {
		return nil, err
	}
	chart, err := chartOf(c.db, "asset", "liability", "equity", "revenue", "expense")
	if err != nil {
		return nil, err
	}
	now, err := balancesAt(c.db, chart, at)
	if err != nil {
		return nil, err
	}
	cmpAt, then := "", &balanceAt{balance: map[int64]int64{}}
	switch mode {
	case "lastYear":
		cmpAt = parseDay(at).AddDate(-1, 0, 0).Format(dayFormat)
	case "lastMonth":
		cmpAt = monthStart(parseDay(at)).AddDate(0, 0, -1).Format(dayFormat)
	}
	if cmpAt != "" {
		if then, err = balancesAt(c.db, chart, cmpAt); err != nil {
			return nil, err
		}
	}
	rows := []BSRow{}
	var assets, liabilities, equity [2]int64
	for _, a := range chart {
		section := a.Kind
		if section == "revenue" || section == "expense" {
			continue
		}
		v, w := now.balance[a.ID], then.balance[a.ID]
		if v == 0 && w == 0 {
			continue
		}
		if section != "asset" {
			v, w = -v, -w
		}
		rows = append(rows, BSRow{a.ID, a.Code, a.Name, nameNb(a), section, v, w})
		target := &assets
		if section == "liability" {
			target = &liabilities
		} else if section == "equity" {
			target = &equity
		}
		target[0] += v
		target[1] += w
	}
	equity[0] += now.prior + now.thisYear
	equity[1] += then.prior + then.thisYear
	out := map[string]any{"at": at, "rows": rows, "compare": mode, "compared": cmpAt != "",
		"retainedPrior": now.prior, "resultYear": now.thisYear, "compareRetainedPrior": then.prior, "compareResultYear": then.thisYear,
		"assets": assets[0], "liabilities": liabilities[0], "equity": equity[0],
		"compareAssets": assets[1], "compareLiabilities": liabilities[1], "compareEquity": equity[1],
		"balanced": assets[0] == liabilities[0]+equity[0], "difference": assets[0] - liabilities[0] - equity[0]}
	if cmpAt != "" {
		out["compareAt"] = cmpAt
	}
	return out, nil
}

// ---- exports ----

// statementCSV writes a statement as an attachment: a byte order mark, a header row in the
// request's language and the given rows, and records the export in the audit trail.
func (c *Ctx) statementCSV(name string, header []string, rows [][]string) (any, error) {
	var body bytes.Buffer
	body.WriteString("\xef\xbb\xbf")
	w := csv.NewWriter(&body)
	_ = w.Write(header)
	for _, r := range rows {
		for i := range r {
			r[i] = csvGuard(r[i])
		}
		_ = w.Write(r)
	}
	w.Flush()
	if err := c.audit("export.csv", name, 0, strconv.Itoa(len(rows))+" rows"); err != nil {
		return nil, err
	}
	return klar.File{Name: "ledger-" + name + "-" + c.today + ".csv", Type: "text/csv; charset=utf-8", Body: body.Bytes()}, nil
}

func exportTrialBalance(c *Ctx) (any, error) {
	from, to := c.statementRange()
	if err := c.refused(); err != nil {
		return nil, err
	}
	chart, err := chartOf(c.db, "asset", "liability", "equity", "revenue", "expense")
	if err != nil {
		return nil, err
	}
	rows, err := trialRows(c.db, chart, from, to)
	if err != nil {
		return nil, err
	}
	out := [][]string{}
	for _, r := range rows {
		out = append(out, []string{r.Code, c.say(r.Name, r.NameNb), decimal(r.Opening), decimal(r.Debit), decimal(r.Credit), decimal(r.Closing)})
	}
	return c.statementCSV("trial-balance", []string{c.say("Account", "Konto"), c.say("Name", "Navn"), c.say("Opening (NOK)", "Inngående (NOK)"),
		c.say("Debit (NOK)", "Debet (NOK)"), c.say("Credit (NOK)", "Kredit (NOK)"), c.say("Closing (NOK)", "Utgående (NOK)")}, out)
}

func exportProfitLoss(c *Ctx) (any, error) {
	res, err := profitLoss(c)
	if err != nil {
		return nil, err
	}
	rows := res.(map[string]any)["rows"].([]PLRow)
	out := [][]string{}
	for _, r := range rows {
		out = append(out, []string{r.Code, c.say(r.Name, r.NameNb), r.Section, decimal(r.Amount), decimal(r.Compare)})
	}
	return c.statementCSV("profit-loss", []string{c.say("Account", "Konto"), c.say("Name", "Navn"), c.say("Section", "Gruppe"),
		c.say("Amount (NOK)", "Beløp (NOK)"), c.say("Comparison (NOK)", "Sammenligning (NOK)")}, out)
}

func exportBalanceSheet(c *Ctx) (any, error) {
	res, err := balanceSheet(c)
	if err != nil {
		return nil, err
	}
	m := res.(map[string]any)
	out := [][]string{}
	for _, r := range m["rows"].([]BSRow) {
		out = append(out, []string{r.Code, c.say(r.Name, r.NameNb), r.Section, decimal(r.Amount), decimal(r.Compare)})
	}
	out = append(out,
		[]string{"", c.say("Retained earnings, prior years", "Opptjent egenkapital, tidligere år"), "equity", decimal(m["retainedPrior"].(int64)), decimal(m["compareRetainedPrior"].(int64))},
		[]string{"", c.say("Result this year", "Årsresultat hittil"), "equity", decimal(m["resultYear"].(int64)), decimal(m["compareResultYear"].(int64))})
	return c.statementCSV("balance-sheet", []string{c.say("Account", "Konto"), c.say("Name", "Navn"), c.say("Section", "Gruppe"),
		c.say("Amount (NOK)", "Beløp (NOK)"), c.say("Comparison (NOK)", "Sammenligning (NOK)")}, out)
}
