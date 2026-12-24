package main

import (
	"database/sql"
	"regexp"
	"slices"
	"strings"
)

// seedFacts is what the full seed remembers between its 70 000 numbered documents, so it does not ask
// SQLite the same question for each of them: rows of the tables factWrite names, the last number of each
// sequence and the balance of each account and period, which no step of the seed reads. Only the seed's own stmtTx has it; a request and the ticker always read.
type seedFacts struct {
	known   map[string]any
	numbers map[string]int
	sums    map[accountPeriod][2]int64 // debit and credit
	lines   []any                      // of journal_lines, not written yet
	bulk    bool                       // inside withoutIndexes, where no step reads journal_lines
	writes  map[string]bool            // by statement text: whether it is a write that factWrite finds
}

type accountPeriod struct{ account, period int64 }

func (f *seedFacts) changes(query string) bool {
	hit, ok := f.writes[query]
	if !ok {
		hit = factWrite.MatchString(query)
		f.writes[query] = hit
	}
	return hit
}

// factWrite finds a write to a table the posting rules read their settings from. Such a write through the
// transaction forgets every fact.
var factWrite = regexp.MustCompile(`(?i)^\s*(INSERT(\s+OR\s+\w+)?\s+INTO|UPDATE|DELETE\s+FROM)\s+(accounts|bank_accounts|periods|vat_codes|vat_returns|exchange_rates)\b`)

func newSeedTx(tx preparer) *stmtTx {
	s := newStmtTx(tx)
	s.facts = &seedFacts{known: map[string]any{}, numbers: map[string]int{}, sums: map[accountPeriod][2]int64{}, writes: map[string]bool{}}
	return s
}

func factsOf(db DB) *seedFacts {
	if s, ok := db.(*stmtTx); ok {
		return s.facts
	}
	return nil
}

// remember answers from the seed's facts, and from load when there are none or the key is new. The key
// names the question and its arguments; an error is not remembered.
func remember[T any](db DB, key string, load func() (T, error)) (T, error) {
	f := factsOf(db)
	if f == nil {
		return load()
	}
	if v, ok := f.known[key]; ok {
		return v.(T), nil
	}
	v, err := load()
	if err == nil {
		f.known[key] = v
	}
	return v, err
}

// lastNumber is the last number of a sequence, 0 before the first.
func lastNumber(db DB, name string) (int, error) {
	f := factsOf(db)
	if f != nil {
		if n, ok := f.numbers[name]; ok {
			return n, nil
		}
	}
	var n int
	err := db.QueryRow(`SELECT value FROM counters WHERE name=?`, name).Scan(&n)
	if err == sql.ErrNoRows {
		err = nil
	}
	if err == nil && f != nil {
		f.numbers[name] = n
	}
	return n, err
}

const (
	lineColumns = 14
	linesAtOnce = 100
)

// addLines is insertLines for the seed: the lines of many entries go into one statement, and the
// balances are summed here. The full seed writes 136 000 lines.
func (s *stmtTx) addLines(id int64, h entryHeader, lines []postLine) error {
	f := s.facts
	for i, l := range lines {
		var customer, supplier any
		if h.CustomerID != 0 || h.SupplierID != 0 {
			a, err := postingAccount(s, l.Account)
			if err != nil {
				return err
			}
			if h.CustomerID != 0 && (a.systemKey == "ar" || a.systemKey == "customer_advance") {
				customer = h.CustomerID
			}
			if h.SupplierID != 0 && a.systemKey == "ap" {
				supplier = h.SupplierID
			}
		}
		f.lines = append(f.lines, id, i+1, l.Account, l.Debit, l.Credit, l.BaseDebit, l.BaseCredit, l.Memo, h.Date, customer, supplier, l.VatCode, l.VatBase, boolInt(l.Generated))
		at := accountPeriod{l.Account, h.PeriodID}
		sum := f.sums[at]
		f.sums[at] = [2]int64{sum[0] + l.BaseDebit, sum[1] + l.BaseCredit}
	}
	return s.writeLines(!f.bulk)
}

// writeLines writes the lines that wait, full statements only unless all is set.
func (s *stmtTx) writeLines(all bool) error {
	f := s.facts
	for len(f.lines) >= linesAtOnce*lineColumns || (all && len(f.lines) > 0) {
		n := min(len(f.lines), linesAtOnce*lineColumns)
		row := ",(?" + strings.Repeat(",?", lineColumns-1) + ")"
		if _, err := s.Exec(`INSERT INTO journal_lines(entry_id,line_no,account_id,debit,credit,base_debit,base_credit,memo,entry_date,customer_id,supplier_id,vat_code,vat_base,generated)
VALUES`+strings.Repeat(row, n/lineColumns)[1:], f.lines[:n]...); err != nil {
			return err
		}
		f.lines = append(f.lines[:0], f.lines[n:]...)
	}
	return nil
}

// saveFacts writes the sequences and the balances the seed counted in memory.
func (s *stmtTx) saveFacts() error {
	for at, sum := range s.facts.sums {
		if _, err := s.Exec(`INSERT INTO period_balances(account_id,period_id,debit,credit) VALUES(?,?,?,?)`, at.account, at.period, sum[0], sum[1]); err != nil {
			return err
		}
	}
	for name, n := range s.facts.numbers {
		if _, err := s.Exec(`INSERT INTO counters(name,value) VALUES(?,?) ON CONFLICT(name) DO UPDATE SET value=excluded.value`, name, n); err != nil {
			return err
		}
	}
	return nil
}

// bulkTables are the tables whose plain indexes withoutIndexes takes away, and keptIndexes the ones
// its steps look rows up by.
var (
	bulkTables  = []string{"journal_lines", "journal_entries", "bank_transactions", "bank_matches", "invoices", "bills", "klar_audit"}
	keptIndexes = []string{"invoices_credit_of"}
)

// withoutIndexes runs the bulk steps of the seed without the plain indexes of the largest tables, and
// builds them again after it. Keeping them in order row by row cost a third of the full seed. UNIQUE
// indexes stay, because they are rules.
func withoutIndexes(db *stmtTx, step func() error) error {
	rows, err := db.Query(`SELECT name,sql,tbl_name FROM sqlite_master WHERE type='index' AND sql LIKE 'CREATE INDEX%' ORDER BY name`)
	if err != nil {
		return err
	}
	var names, texts []string
	for rows.Next() {
		var name, text, table string
		if err := rows.Scan(&name, &text, &table); err != nil {
			_ = rows.Close()
			return err
		}
		if slices.Contains(bulkTables, strings.ToLower(table)) && !slices.Contains(keptIndexes, name) {
			names, texts = append(names, name), append(texts, text)
		}
	}
	if err := rows.Close(); err != nil {
		return err
	}
	for _, name := range names {
		if _, err := db.Exec(`DROP INDEX ` + name); err != nil {
			return err
		}
	}
	db.facts.bulk = true
	err = step()
	db.facts.bulk = false
	if err == nil {
		err = db.writeLines(true)
	}
	if err != nil {
		return err
	}
	for _, text := range texts {
		if _, err := db.Exec(text); err != nil {
			return err
		}
	}
	return nil
}
