package main

import (
	"database/sql"
	"fmt"
	"strconv"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// EntryRow is one row of the journal list.
type EntryRow struct {
	ID        int64  `json:"id"`
	Number    string `json:"number"`
	Date      string `json:"date"`
	Memo      string `json:"memo"`
	MemoNb    string `json:"memoNb,omitempty"`
	Currency  string `json:"currency"`
	Total     int64  `json:"total"`
	BaseTotal int64  `json:"baseTotal"`
	Lines     int    `json:"lines"`
	Status    string `json:"status"`
	Source    string `json:"source"`
	CreatedBy string `json:"createdBy"`
}

var journalSources = []string{"manual", "opening", "invoice", "credit_note", "payment", "bank", "vat", "bill", "bill_payment", "reminder", "writeoff"}

// parseAmount reads "1234", "1234.50" or "1 234,5" as minor units; ok is false for anything else.
func parseAmount(s string) (int64, bool) {
	s = strings.ReplaceAll(strings.ReplaceAll(strings.TrimSpace(s), " ", ""), ",", ".")
	if s == "" || strings.Count(s, ".") > 1 || strings.Trim(s, "0123456789.") != "" || s == "." {
		return 0, false
	}
	whole, frac, _ := strings.Cut(s, ".")
	if len(frac) > 2 || len(whole) > 12 {
		return 0, false
	}
	frac += strings.Repeat("0", 2-len(frac))
	w, _ := strconv.ParseInt("0"+whole, 10, 64)
	f, _ := strconv.ParseInt(frac, 10, 64)
	return w*100 + f, true
}

// journalNumber reads "123" or "JE-000123" as the stored number.
func journalNumber(s string) (string, bool) {
	s = strings.ToUpper(strings.TrimSpace(s))
	s = strings.TrimPrefix(s, "JE-")
	n, err := strconv.Atoi(s)
	if err != nil || n < 1 {
		return "", false
	}
	return fmt.Sprintf("JE-%06d", n), true
}

// journalSpec is the list of journal entries with the filters of the list and the export.
func journalSpec(c *Ctx) *klar.List {
	l := &klar.List{
		Columns: `e.id,e.number,e.entry_date,e.memo,e.currency,e.total,e.base_total,e.line_count,e.status,e.source,u.name`,
		From:    `journal_entries e JOIN users u ON u.id=e.created_by`,
		Sorts: map[string]string{"date": "e.entry_date", "number": "e.number", "total": "e.base_total",
			"memo": "e.memo COLLATE NOCASE", "lines": "e.line_count", "source": "e.source", "currency": "e.currency",
			"status": "e.status", "author": "u.name COLLATE NOCASE"},
		Sort: "date", Desc: true, Key: "e.id",
	}
	if q := c.str("q"); q != "" {
		likes := memoLikes(c, q)
		cond := `(e.number LIKE ? ESCAPE '\' OR ` + memoCondition("e.memo", len(likes))
		args := append([]any{"%" + likeEscape(q) + "%"}, likes...)
		if amount, ok := parseAmount(q); ok {
			cond += ` OR e.total=? OR e.base_total=?`
			args = append(args, amount, amount)
		}
		l.Where(cond+")", args...)
	}
	c.dateFilter(l, "e.entry_date")
	if c.oneOf("status", "posted", "reversed") {
		l.Where("e.status = ?", c.str("status"))
	}
	if c.oneOf("currency", currencies...) {
		l.Where("e.currency = ?", c.str("currency"))
	}
	if c.oneOf("source", journalSources...) {
		l.Where("e.source = ?", c.str("source"))
	}
	if v := c.str("accountId"); v != "" {
		if a, err := strconv.ParseInt(v, 10, 64); err == nil {
			l.Where("EXISTS (SELECT 1 FROM journal_lines x WHERE x.entry_id=e.id AND x.account_id=?)", a)
		} else {
			c.badParam("accountId", "Use a whole number.", "Bruk et helt tall.")
		}
	}
	if v := c.str("author"); v != "" {
		if a, err := strconv.ParseInt(v, 10, 64); err == nil {
			l.Where("e.created_by = ?", a)
		} else {
			c.badParam("author", "Use a whole number.", "Bruk et helt tall.")
		}
	}
	for _, p := range [][2]string{{"numberFrom", "e.number >= ?"}, {"numberTo", "e.number <= ?"}} {
		if v := c.str(p[0]); v != "" {
			if n, ok := journalNumber(v); ok {
				l.Where(p[1], n)
			} else {
				c.badParam(p[0], "Enter an entry number such as 123 or JE-000123.", "Skriv et bilagsnummer som 123 eller JE-000123.")
			}
		}
	}
	return l
}

func scanEntryRow(r *sql.Rows) (EntryRow, error) {
	var e EntryRow
	err := r.Scan(&e.ID, &e.Number, &e.Date, &e.Memo, &e.Currency, &e.Total, &e.BaseTotal, &e.Lines, &e.Status, &e.Source, &e.CreatedBy)
	e.MemoNb = memoNb(e.Memo)
	return e, err
}

// exportJournal is the list as a CSV file, with the same filters and no paging.
func exportJournal(c *Ctx) (any, error) {
	l := journalSpec(c)
	header := []string{c.say("Number", "Nummer"), c.say("Date", "Dato"), c.say("Memo", "Tekst"), c.say("Currency", "Valuta"),
		c.say("Total", "Sum"), c.say("Total (NOK)", "Sum (NOK)"), c.say("Source", "Kilde"), c.say("Status", "Status"), c.say("Author", "Opprettet av")}
	return c.writeCSV("journal", header, l, func(r *sql.Rows) ([]string, error) {
		e, err := scanEntryRow(r)
		return []string{e.Number, e.Date, c.memo(e.Memo), e.Currency, decimal(e.Total), decimal(e.BaseTotal), e.Source, e.Status, e.CreatedBy}, err
	})
}

func listJournal(c *Ctx) (any, error) {
	l := journalSpec(c)
	return c.paged(l, func(r *sql.Rows) (any, error) {
		return scanEntryRow(r)
	})
}

// journalAuthors answers GET /api/journal/authors: the people who created entries, for the author
// filter of the list (any reader may see them, as the list shows the names already).
func journalAuthors(c *Ctx) (any, error) {
	rows, err := c.db.Query(`SELECT DISTINCT u.id, u.name FROM journal_entries e JOIN users u ON u.id=e.created_by ORDER BY u.name COLLATE NOCASE`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []map[string]any{}
	for rows.Next() {
		var id int64
		var name string
		if err := rows.Scan(&id, &name); err != nil {
			return nil, err
		}
		items = append(items, map[string]any{"id": id, "name": name})
	}
	return map[string]any{"items": items}, rows.Err()
}
