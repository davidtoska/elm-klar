package main

import (
	"bytes"
	"database/sql"
	"encoding/json"
	"fmt"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// The statement import (plan 5.2): upload stages the rows, the mapping is corrected until the
// rows read right, commit writes the new ones as bank lines. A staged import keeps the file
// itself (content), so a corrected mapping reads it again; commit and discard drop it.

const (
	importMaxBytes  = 5 << 20
	importPreview   = 50
	problemListSize = 20
)

type importRowOut struct {
	RowNo        int    `json:"rowNo"`
	Date         string `json:"date"`
	Text         string `json:"text"`
	Amount       int64  `json:"amount"`
	Reference    string `json:"reference"`
	KID          string `json:"kid"`
	Counterparty string `json:"counterparty"`
	Problem      string `json:"problem"`
	ProblemCode  string `json:"problemCode"`
	Duplicate    bool   `json:"duplicate"`
}

type importOut struct {
	ID              int64          `json:"id"`
	BankAccountID   int64          `json:"bankAccountId"`
	BankAccountName string         `json:"bankAccountName"`
	BankAccountNb   string         `json:"bankAccountNameNb"`
	Filename        string         `json:"filename"`
	Status          string         `json:"status"`
	UploadedBy      string         `json:"uploadedBy"`
	UploadedAt      string         `json:"uploadedAt"`
	Mapping         csvMapping     `json:"mapping"`
	RowCount        int            `json:"rowCount"`
	NewCount        int            `json:"newCount"`
	DuplicateCount  int            `json:"duplicateCount"`
	ErrorCount      int            `json:"errorCount"`
	FromDate        string         `json:"fromDate"`
	ToDate          string         `json:"toDate"`
	Rows            []importRowOut `json:"rows"`
	Problems        []importRowOut `json:"problems"`
	ExactCount      int            `json:"exactCount"`
	Accepted        *acceptedOut   `json:"accepted"`
	Rules           *ruleRun       `json:"rules"` // what the automatic bank rules posted
}

// acceptedOut is what accepting the exact matches of an import did (S15).
type acceptedOut struct {
	BatchID int64 `json:"batchId"`
	Count   int64 `json:"count"`
	Sum     int64 `json:"sum"`
}

// problemText is the sentence of a stored problem code, in the language of the request.
func (c *Ctx) problemText(stored string) (code, text string) {
	code, value, _ := strings.Cut(stored, "|")
	switch code {
	case "badDate":
		return code, c.say("The date \""+value+"\" is not a date in this format.", "Datoen «"+value+"» er ikke en dato i dette formatet.")
	case "badAmount":
		return code, c.say("The amount \""+value+"\" cannot be read.", "Beløpet «"+value+"» kan ikke leses.")
	case "noDateColumn":
		return code, c.say("Choose the column that holds the date.", "Velg kolonnen med datoen.")
	case "noAmountColumn":
		return code, c.say("Choose the column that holds the amount.", "Velg kolonnen med beløpet.")
	}
	return code, code
}

func (c *Ctx) importAccount(id int64) (name string, accountID int64, err error) {
	var nb string
	err = c.db.QueryRow(`SELECT name,name_nb,account_id FROM bank_accounts WHERE id=? AND active=1`, id).Scan(&name, &nb, &accountID)
	if err == sql.ErrNoRows {
		return "", 0, sql.ErrNoRows
	}
	if c.say("en", "nb") == "nb" && nb != "" {
		name = nb
	}
	return name, accountID, err
}

// uploadImport is POST /api/bank/imports (multipart: bankAccountId and file).
func uploadImport(c *Ctx) (any, error) {
	var file klar.Part
	var accountText string
	for _, p := range c.Parts() {
		switch {
		case p.Name == "file" && p.Filename != "":
			file = p
		case p.Name == "bankAccountId":
			accountText = strings.TrimSpace(string(p.Body))
		}
	}
	v := fieldErrors{}
	accountID, ok := parseID(accountText)
	if !ok {
		v.add("bankAccountId", c.say("Choose a bank account.", "Velg en bankkonto."))
	} else if _, _, err := c.importAccount(accountID); err == sql.ErrNoRows {
		v.add("bankAccountId", c.say("That bank account does not exist.", "Bankkontoen finnes ikke."))
	} else if err != nil {
		return nil, err
	}
	var m csvMapping
	var guessErr error
	switch {
	case file.Filename == "":
		v.add("file", c.say("Choose a statement file.", "Velg en kontoutskrift."))
	case len(file.Body) == 0:
		v.add("file", c.say("The file is empty.", "Filen er tom."))
	case len(file.Body) > importMaxBytes:
		v.add("file", c.say("The file is over 5 MB.", "Filen er over 5 MB."))
	case bytes.IndexByte(file.Body[:min(len(file.Body), 4096)], 0) >= 0:
		v.add("file", c.say("This is not a text file. Export the statement as CSV.", "Dette er ikke en tekstfil. Eksporter kontoutskriften som CSV."))
	default:
		if m, guessErr = guessMapping(file.Body); guessErr != nil {
			v.add("file", c.say("No columns found. A statement has a header row and at least three columns.", "Fant ingen kolonner. En kontoutskrift har en overskriftsrad og minst tre kolonner."))
		}
	}
	if e := v.err(); e != nil {
		return nil, e
	}
	res, err := c.db.Exec(`INSERT INTO bank_imports(bank_account_id,filename,encoding,uploaded_by,uploaded_at,status,content) VALUES(?,?,?,?,?,'staged',?)`,
		accountID, file.Filename, m.Encoding, c.user.ID, c.stamp(), file.Body)
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err := c.stageImport(id, accountID, file.Body, m); err != nil {
		return nil, err
	}
	if err := c.audit("bank.upload", "bank_import", id, file.Filename); err != nil {
		return nil, err
	}
	c.status = 201
	return c.importBody(id)
}

// stageImport reads the file with the mapping, replaces the staged rows and counts them.
func (c *Ctx) stageImport(id, accountID int64, content []byte, m csvMapping) error {
	recs, err := readRecords(decodeText(content, m.Encoding), m.Separator)
	if err != nil || m.HeaderRow < 0 || m.HeaderRow >= len(recs) {
		return c.Invalid("file", "The file cannot be read with these settings.", "Filen kan ikke leses med disse innstillingene.")
	}
	rows := parseStatement(recs, m, accountID)
	if len(rows) > maxImportRows {
		return c.Invalid("file", "The file has more than 20 000 rows.", "Filen har mer enn 20 000 rader.")
	}
	if _, err := c.db.Exec(`DELETE FROM bank_import_rows WHERE import_id=?`, id); err != nil {
		return err
	}
	var news, dups, errs int
	from, to := "", ""
	for _, r := range rows {
		dup := 0
		if r.Problem != "" {
			errs++
		} else {
			var one int
			err := c.db.QueryRow(`SELECT 1 FROM bank_transactions WHERE bank_account_id=? AND fingerprint=?`, accountID, r.Fingerprint).Scan(&one)
			if err == nil {
				dup = 1
				dups++
			} else if err == sql.ErrNoRows {
				news++
			} else {
				return err
			}
			if from == "" || r.Date < from {
				from = r.Date
			}
			if r.Date > to {
				to = r.Date
			}
		}
		raw, _ := json.Marshal(r.Raw)
		if _, err := c.db.Exec(`INSERT INTO bank_import_rows(import_id,row_no,raw,txn_date,amount,text,reference,kid,counterparty,problem,duplicate,fingerprint)
 VALUES(?,?,?,?,?,?,?,?,?,?,?,?)`, id, r.RowNo, string(raw), r.Date, r.Amount, r.Text, r.Reference, r.KID, r.Counterparty, r.Problem, dup, r.Fingerprint); err != nil {
			return err
		}
	}
	mapping, _ := json.Marshal(m)
	_, err = c.db.Exec(`UPDATE bank_imports SET encoding=?,mapping_json=?,row_count=?,new_count=?,duplicate_count=?,error_count=?,from_date=?,to_date=? WHERE id=?`,
		m.Encoding, string(mapping), len(rows), news, dups, errs, from, to, id)
	return err
}

func (c *Ctx) importBody(id int64) (*importOut, error) {
	var o importOut
	var mapping string
	err := c.db.QueryRow(`SELECT i.id,i.bank_account_id,b.name,b.name_nb,i.filename,i.status,u.name,i.uploaded_at,i.mapping_json,i.row_count,i.new_count,i.duplicate_count,i.error_count,i.from_date,i.to_date
 FROM bank_imports i JOIN bank_accounts b ON b.id=i.bank_account_id JOIN users u ON u.id=i.uploaded_by WHERE i.id=?`, id).
		Scan(&o.ID, &o.BankAccountID, &o.BankAccountName, &o.BankAccountNb, &o.Filename, &o.Status, &o.UploadedBy, &o.UploadedAt, &mapping, &o.RowCount, &o.NewCount, &o.DuplicateCount, &o.ErrorCount, &o.FromDate, &o.ToDate)
	if err == sql.ErrNoRows {
		return nil, fail(404, "notFound", "That import does not exist.")
	}
	if err != nil {
		return nil, err
	}
	_ = json.Unmarshal([]byte(mapping), &o.Mapping)
	if o.Mapping.Headers == nil {
		o.Mapping.Headers = []string{}
	}
	load := func(where string, limit int) ([]importRowOut, error) {
		rows, err := c.db.Query(`SELECT row_no,txn_date,text,amount,reference,kid,counterparty,problem,duplicate FROM bank_import_rows
 WHERE import_id=? `+where+` ORDER BY row_no LIMIT ?`, id, limit)
		if err != nil {
			return nil, err
		}
		defer rows.Close()
		out := []importRowOut{}
		for rows.Next() {
			var r importRowOut
			var problem string
			var dup int
			if err := rows.Scan(&r.RowNo, &r.Date, &r.Text, &r.Amount, &r.Reference, &r.KID, &r.Counterparty, &problem, &dup); err != nil {
				return nil, err
			}
			r.Duplicate = dup == 1
			if problem != "" {
				r.ProblemCode, r.Problem = c.problemText(problem)
			}
			out = append(out, r)
		}
		return out, rows.Err()
	}
	if o.Rows, err = load("", importPreview); err != nil {
		return nil, err
	}
	if o.Problems, err = load("AND problem<>''", problemListSize); err != nil {
		return nil, err
	}
	if o.Status == "staged" {
		// Rows whose KID is an open invoice's and whose amount is exactly what it still owes.
		if err = c.db.QueryRow(`SELECT COUNT(DISTINCT i.id) FROM bank_import_rows r JOIN invoices i ON i.kid=r.kid
 WHERE r.import_id=? AND r.problem='' AND r.duplicate=0 AND r.kid<>'' AND r.amount>0 AND i.kind='invoice' AND i.status='issued'
   AND i.currency='NOK' AND i.outstanding=r.amount`, id).Scan(&o.ExactCount); err != nil {
			return nil, err
		}
	}
	return &o, nil
}

func getImport(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	return c.importBody(id)
}

func listImports(c *Ctx) (any, error) {
	l := &klar.List{
		Columns: `i.id,i.bank_account_id,b.name,b.name_nb,i.filename,i.status,u.name,i.uploaded_at,i.row_count,i.new_count,i.duplicate_count,i.error_count,i.from_date,i.to_date`,
		From:    `bank_imports i JOIN bank_accounts b ON b.id=i.bank_account_id JOIN users u ON u.id=i.uploaded_by`,
		Sorts:   map[string]string{"uploadedAt": "i.uploaded_at", "filename": "i.filename COLLATE NOCASE", "rowCount": "i.row_count"},
		Sort:    "uploadedAt", Desc: true, Key: "i.id",
	}
	l.Search(c.str("q"), "i.filename", "u.name")
	if c.oneOf("status", "staged", "committed", "discarded") {
		l.Where("i.status = ?", c.str("status"))
	} else {
		l.Where("i.status <> 'discarded'")
	}
	if v := c.str("account"); v != "" {
		if id, ok := parseID(v); ok {
			l.Where("i.bank_account_id = ?", id)
		} else {
			c.badParam("account", "Enter a number.", "Skriv et tall.")
		}
	}
	return c.paged(l, func(r *sql.Rows) (any, error) {
		var o importOut
		err := r.Scan(&o.ID, &o.BankAccountID, &o.BankAccountName, &o.BankAccountNb, &o.Filename, &o.Status, &o.UploadedBy, &o.UploadedAt,
			&o.RowCount, &o.NewCount, &o.DuplicateCount, &o.ErrorCount, &o.FromDate, &o.ToDate)
		o.Rows, o.Problems = []importRowOut{}, []importRowOut{}
		o.Mapping.Headers = []string{}
		return o, err
	})
}

// stagedImport loads a staged import for a change, or the 404 / 409 that says why not.
func (c *Ctx) stagedImport(id int64) (accountID int64, content []byte, err error) {
	var status string
	err = c.db.QueryRow(`SELECT bank_account_id,status,content FROM bank_imports WHERE id=?`, id).Scan(&accountID, &status, &content)
	if err == sql.ErrNoRows {
		return 0, nil, fail(404, "notFound", "That import does not exist.")
	}
	if err != nil {
		return 0, nil, err
	}
	if status != "staged" {
		return 0, nil, fail(409, "notStaged", "This import is not waiting to be imported.")
	}
	return accountID, content, nil
}

func putImportMapping(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	var in csvMapping
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	accountID, content, err := c.stagedImport(id)
	if err != nil {
		return nil, err
	}
	v := fieldErrors{}
	oneOfValues := func(field, value string, allowed ...string) {
		for _, a := range allowed {
			if a == value {
				return
			}
		}
		v.add(field, c.say("Unknown value.", "Ukjent verdi."))
	}
	oneOfValues("encoding", in.Encoding, "utf8", "cp1252")
	oneOfValues("separator", in.Separator, ";", ",", "\t")
	oneOfValues("dateFormat", in.DateFormat, "dmy", "iso")
	oneOfValues("decimal", in.Decimal, "comma", "dot")
	if e := v.err(); e != nil {
		return nil, e
	}
	recs, err := readRecords(decodeText(content, in.Encoding), in.Separator)
	if err != nil || in.HeaderRow < 0 || in.HeaderRow >= len(recs) {
		return nil, c.Invalid("headerRow", "There is no header row at that position.", "Det er ingen overskriftsrad på den plassen.")
	}
	if in.Guess {
		fillGuess(&in, recs)
	} else {
		in.Headers = append([]string{}, recs[in.HeaderRow]...)
		known := map[string]bool{"": true}
		for _, h := range in.Headers {
			known[h] = true
		}
		for field, name := range map[string]string{"date": in.Date, "text": in.Text, "amount": in.Amount, "in": in.In, "out": in.Out,
			"reference": in.Reference, "kid": in.KID, "counterparty": in.Counterparty} {
			if !known[name] {
				v.add(field, c.say("The file has no column with this name.", "Filen har ingen kolonne med dette navnet."))
			}
		}
		if in.Date == "" {
			v.add("date", c.say("Choose the column that holds the date.", "Velg kolonnen med datoen."))
		}
		if in.Amount == "" && in.In == "" && in.Out == "" {
			v.add("amount", c.say("Choose the amount column, or the in and out columns.", "Velg beløpskolonnen, eller inn- og ut-kolonnene."))
		}
		if e := v.err(); e != nil {
			return nil, e
		}
	}
	in.Guess = false
	var before string
	if err := c.db.QueryRow(`SELECT mapping_json FROM bank_imports WHERE id=?`, id).Scan(&before); err != nil {
		return nil, err
	}
	if err := c.stageImport(id, accountID, content, in); err != nil {
		return nil, err
	}
	if after, _ := json.Marshal(in); string(after) == before {
		return c.asItIs(c.importBody(id)) // the rows are read again, since lines may have come in from another file
	}
	if err := c.audit("bank.mapping", "bank_import", id, fmt.Sprintf("header row %d", in.HeaderRow+1)); err != nil {
		return nil, err
	}
	return c.importBody(id)
}

// commitImport writes the staged rows that are new and have no problem as open bank lines.
// The unique fingerprint is the last word on duplicates: a line another import committed in
// the meantime is skipped, not written twice.
func commitImport(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	var in struct {
		AcceptExact bool `json:"acceptExact"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	if in.AcceptExact && !c.user.Can("bank.reconcile") {
		return nil, fail(403, "forbidden", "You may not reconcile bank lines.")
	}
	accountID, _, err := c.stagedImport(id)
	if err != nil {
		return nil, err
	}
	type line struct {
		date, text, reference, kid, counterparty, fingerprint string
		amount                                                int64
	}
	var lines []line
	rows, err := c.db.Query(`SELECT txn_date,amount,text,reference,kid,counterparty,fingerprint FROM bank_import_rows WHERE import_id=? AND problem='' AND duplicate=0 ORDER BY row_no`, id)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var l line
		if err := rows.Scan(&l.date, &l.amount, &l.text, &l.reference, &l.kid, &l.counterparty, &l.fingerprint); err != nil {
			_ = rows.Close()
			return nil, err
		}
		lines = append(lines, l)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	_ = rows.Close()
	written := 0
	for _, l := range lines {
		desc := l.text
		if desc == "" {
			desc = l.counterparty
		}
		res, err := c.db.Exec(`INSERT OR IGNORE INTO bank_transactions(txn_date,description,reference,amount,currency,bank_account_id,import_id,kid,counterparty,fingerprint,status)
 VALUES(?,?,?,?,'NOK',?,?,?,?,?,'open')`, l.date, desc, l.reference, l.amount, accountID, id, l.kid, l.counterparty, l.fingerprint)
		if err != nil {
			return nil, err
		}
		if n, _ := res.RowsAffected(); n == 1 {
			written++
		}
	}
	if _, err := c.db.Exec(`UPDATE bank_imports SET status='committed',committed_at=?,content=x'',new_count=?,duplicate_count=row_count-error_count-? WHERE id=?`,
		c.stamp(), written, written, id); err != nil {
		return nil, err
	}
	if err := c.recountWaiting(accountID, id); err != nil {
		return nil, err
	}
	if err := c.audit("bank.import", "bank_import", id, fmt.Sprintf("%d new lines", written)); err != nil {
		return nil, err
	}
	if written > 0 {
		if err := notifyWith(c.db, c.stamp(), "bank.reconcile", c.user.ID, "bank.imported", map[string]any{"count": written, "by": c.user.Name}, "bank_import", id); err != nil {
			return nil, err
		}
	}
	out, err := c.importBody(id)
	if err != nil {
		return nil, err
	}
	if in.AcceptExact {
		if out.Accepted, err = c.acceptImported(accountID, id); err != nil {
			return nil, err
		}
	}
	if c.user.Can("bank.reconcile") {
		if out.Rules, err = applyRules(c.db, c.user.ID, c.stamp(), id, true); err != nil {
			return nil, err
		}
		if out.Rules.Count > 0 {
			if err := c.audit("bankrule.apply", "bank_batch", out.Rules.BatchID, fmt.Sprintf("%d lines, %s", out.Rules.Count, minor(out.Rules.Sum))); err != nil {
				return nil, err
			}
		}
	}
	return out, nil
}

// recountWaiting marks the lines this import wrote as duplicates in the imports of the same account that
// still wait, so one that is taken up again later says how many lines are left to import.
func (c *Ctx) recountWaiting(accountID, id int64) error {
	if _, err := c.db.Exec(`UPDATE bank_import_rows SET duplicate=1 WHERE duplicate=0 AND problem=''
   AND import_id IN (SELECT id FROM bank_imports WHERE bank_account_id=? AND status='staged')
   AND fingerprint IN (SELECT fingerprint FROM bank_transactions WHERE bank_account_id=? AND import_id=?)`, accountID, accountID, id); err != nil {
		return err
	}
	_, err := c.db.Exec(`UPDATE bank_imports SET
   new_count=(SELECT COUNT(*) FROM bank_import_rows r WHERE r.import_id=bank_imports.id AND r.problem='' AND r.duplicate=0),
   duplicate_count=(SELECT COUNT(*) FROM bank_import_rows r WHERE r.import_id=bank_imports.id AND r.problem='' AND r.duplicate=1)
 WHERE bank_account_id=? AND status='staged'`, accountID)
	return err
}

// acceptImported matches the lines of an import that have an exact match, as one batch.
func (c *Ctx) acceptImported(accountID, id int64) (*acceptedOut, error) {
	batch, count, sum, err := acceptExact(c.db, c.user.ID, c.stamp(), accountID, id)
	if err != nil {
		return nil, err
	}
	if count > 0 {
		if err := c.audit("bank.acceptExact", "bank_batch", batch, fmt.Sprintf("%d lines, %s", count, minor(sum))); err != nil {
			return nil, err
		}
	}
	return &acceptedOut{BatchID: batch, Count: count, Sum: sum}, nil
}

func discardImport(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	if _, _, err := c.stagedImport(id); err != nil {
		return nil, err
	}
	if _, err := c.db.Exec(`UPDATE bank_imports SET status='discarded',content=x'' WHERE id=?`, id); err != nil {
		return nil, err
	}
	if _, err := c.db.Exec(`DELETE FROM bank_import_rows WHERE import_id=?`, id); err != nil {
		return nil, err
	}
	if err := c.audit("bank.discard", "bank_import", id, ""); err != nil {
		return nil, err
	}
	return map[string]any{"id": id, "status": "discarded"}, nil
}
