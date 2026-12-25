package main

import (
	"bytes"
	"database/sql"
	"encoding/csv"
	"fmt"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Pay and bands (plan screen 24, S21): everyone's salary with the band and the compa-ratio,
// totals per currency, and the salary bands per currency. Both are for `compensation.viewAll`;
// saving bands needs `bands.manage`.

// bandCurrencies are the currencies that have bands of their own.
var bandCurrencies = []string{"NOK", "SEK", "GBP"}

// allBands is the bands a salary may be measured against, in the currency of the salary: the
// bands of bandCurrencies as they stand, and the NOK bands converted, to whole units, for a
// currency that has none but has a rate (DKK). A currency with neither has no band: a salary
// is never compared with an amount in another currency.
const allBands = `(SELECT id,job_family,level,currency,min_minor,mid_minor,max_minor,'' AS converted FROM salary_bands
	UNION ALL SELECT b.id,b.job_family,b.level,f.currency,
		b.min_minor*f.nok_denominator/f.nok_numerator/100*100,b.mid_minor*f.nok_denominator/f.nok_numerator/100*100,b.max_minor*f.nok_denominator/f.nok_numerator/100*100,b.currency
		FROM fx_rates f JOIN salary_bands b ON b.currency='NOK' WHERE f.currency NOT IN (SELECT o.currency FROM salary_bands o))`

// payList is the list of people with pay. today is the server's own date, not input.
func payList(today string) klar.List {
	return klar.List{
		Columns: `e.id,e.number,e.first_name||' '||e.last_name,e.title,d.name,e.job_family,e.level,e.salary_minor,e.currency,
			COALESCE(b.min_minor,0),COALESCE(b.mid_minor,0),COALESCE(b.max_minor,0),COALESCE(lc.last_from,'')`,
		From: `employees e JOIN departments d ON d.id=e.department_id
			LEFT JOIN ` + allBands + ` b ON b.job_family=e.job_family AND b.level=e.level AND b.currency=e.currency
			LEFT JOIN (SELECT employee_id,MAX(effective_from) AS last_from FROM compensation_records
				WHERE cancelled_at IS NULL AND effective_from<='` + today + `' GROUP BY employee_id) lc ON lc.employee_id=e.id`,
		Sorts: map[string]string{
			"name":       byPerson,
			"level":      "e.level",
			"department": "d.name COLLATE NOCASE",
			"salary":     "e.salary_minor",
			"compa":      "(CASE WHEN b.mid_minor>0 THEN e.salary_minor*1000/b.mid_minor ELSE 0 END)",
			"lastChange": "COALESCE(lc.last_from,'')",
			"number":     "e.number",
		},
		Sort: "name", Key: "e.id",
	}
}

type payRow struct {
	ID            int64  `json:"id"`
	Number        string `json:"number"`
	Name          string `json:"name"`
	Title         string `json:"title"`
	Department    string `json:"departmentName"`
	JobFamily     string `json:"jobFamily"`
	Level         int    `json:"level"`
	SalaryMinor   int    `json:"salaryMinor"`
	Currency      string `json:"currency"`
	BandMin       int    `json:"bandMinMinor"`
	BandMid       int    `json:"bandMidMinor"`
	BandMax       int    `json:"bandMaxMinor"`
	CompaPermille int    `json:"compaPermille"`
	Outside       bool   `json:"outsideBand"`
	LastChange    string `json:"lastChange"`
}

func scanPayRow(rows *sql.Rows) (payRow, error) {
	var r payRow
	err := rows.Scan(&r.ID, &r.Number, &r.Name, &r.Title, &r.Department, &r.JobFamily, &r.Level, &r.SalaryMinor, &r.Currency,
		&r.BandMin, &r.BandMid, &r.BandMax, &r.LastChange)
	if r.BandMid > 0 {
		r.CompaPermille = r.SalaryMinor * 1000 / r.BandMid
	}
	r.Outside = r.BandMid > 0 && r.SalaryMinor > 0 && (r.SalaryMinor < r.BandMin || r.SalaryMinor > r.BandMax)
	return r, err
}

// payFilter applies the filters of the query: search, outside the band, level, department.
func (s *Server) payFilter(q *req) (klar.List, error) {
	l := payList(q.today())
	l.Where(`e.status != 'terminated'`)
	l.Search(q.param("q"), `e.first_name||' '||e.last_name`, "e.number", "e.title")
	f := filterSource{param: q.param, say: q.say}
	switch v := q.param("outside"); v {
	case "", "0":
	case "1":
		l.Where(`b.id IS NOT NULL AND e.salary_minor>0 AND (e.salary_minor<b.min_minor OR e.salary_minor>b.max_minor)`)
	default:
		return l, fieldErrors(map[string]string{"outside": q.say("outside must be 1", "outside må være 1")})
	}
	if values := f.listParam("level"); len(values) > 0 {
		for _, v := range values {
			var n int
			if _, err := fmt.Sscan(v, &n); err != nil || n < 1 || n > 20 || fmt.Sprint(n) != v {
				return l, fieldErrors(map[string]string{"level": q.say("level must be a number from 1 to 20", "level må være et tall fra 1 til 20")})
			}
		}
		klar.In(&l, `e.level`, values)
	}
	ids, err := f.idList("department")
	if err != nil {
		return l, err
	}
	if len(ids) > 0 {
		marks := strings.TrimSuffix(strings.Repeat("?,", len(ids)), ",")
		args := make([]any, len(ids))
		for i, id := range ids {
			args[i] = id
		}
		l.Where(`e.department_id IN (WITH RECURSIVE t(id) AS (SELECT id FROM departments WHERE id IN (`+marks+`) UNION ALL SELECT d2.id FROM departments d2 JOIN t ON d2.parent_id=t.id) SELECT id FROM t)`, args...)
	}
	return l, nil
}

type payTotal struct {
	Currency    string `json:"currency"`
	Count       int    `json:"count"`
	SalaryMinor int64  `json:"salaryMinor"`
}

func (s *Server) payPeople(q *req, db DB) (any, error) {
	l, err := s.payFilter(q)
	if err != nil {
		return nil, err
	}
	page, err := q.Page(&l, func(rows *sql.Rows) (any, error) { return scanPayRow(rows) })
	if err != nil {
		return nil, err
	}
	cond, args, err := q.Filter(&l)
	if err != nil {
		return nil, err
	}
	rows, err := db.Query(`SELECT e.currency,COUNT(*),COALESCE(SUM(e.salary_minor),0) FROM `+l.From+cond+` GROUP BY e.currency ORDER BY e.currency`, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	totals := []payTotal{}
	for rows.Next() {
		var t payTotal
		if err := rows.Scan(&t.Currency, &t.Count, &t.SalaryMinor); err != nil {
			return nil, err
		}
		totals = append(totals, t)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return map[string]any{"items": page.Items, "total": page.Total, "page": page.Page, "pageSize": page.PageSize, "totals": totals}, nil
}

// exportPay answers the same people as a CSV and writes an audit row: pay is read in bulk.
func (s *Server) exportPay(q *req, db DB) (any, error) {
	l, err := s.payFilter(q)
	if err != nil {
		return nil, err
	}
	rows := [][]string{}
	total, err := q.All(&l, maxExportRows, func(r *sql.Rows) error {
		p, err := scanPayRow(r)
		if err != nil {
			return err
		}
		compa := ""
		if p.BandMid > 0 {
			compa = fmt.Sprintf("%d.%d", p.CompaPermille/10, p.CompaPermille%10)
		}
		rows = append(rows, []string{p.Number, p.Name, p.Title, p.Department, fmt.Sprint(p.Level), fmt.Sprintf("%d.%02d", p.SalaryMinor/100, p.SalaryMinor%100),
			p.Currency, compa, fmt.Sprint(p.Outside), p.LastChange})
		return nil
	})
	if err != nil {
		return nil, err
	}
	if err := q.audit(db, "export.csv", "pay", 0, fmt.Sprintf("Exported pay of %d people as CSV", len(rows))); err != nil {
		return nil, err
	}
	var buf bytes.Buffer
	buf.WriteString("\xEF\xBB\xBF")
	w := csv.NewWriter(&buf)
	_ = w.Write([]string{q.say("Number", "Nummer"), q.say("Name", "Navn"), q.say("Title", "Stilling"), q.say("Department", "Avdeling"),
		q.say("Level", "Nivå"), q.say("Salary", "Lønn"), q.say("Currency", "Valuta"), q.say("Compa-ratio %", "Compa-ratio %"),
		q.say("Outside band", "Utenfor bånd"), q.say("Last change", "Siste endring")})
	for _, r := range rows {
		for i := range r {
			r[i] = formulaGuard(oneLine(r[i]))
		}
		_ = w.Write(r)
	}
	if total > maxExportRows {
		_ = w.Write([]string{q.say("The export stops at 100 000 rows.", "Eksporten stopper ved 100 000 rader.")})
	}
	w.Flush()
	return klar.File{Name: "pay-" + q.today() + ".csv", Type: "text/csv; charset=utf-8", Body: buf.Bytes()}, nil
}

type bandRow struct {
	ID        int64  `json:"id"`
	JobFamily string `json:"jobFamily"`
	Level     int    `json:"level"`
	Min       int    `json:"minMinor"`
	Mid       int    `json:"midMinor"`
	Max       int    `json:"maxMinor"`
	Version   int    `json:"version"`
}

func bandsOf(db DB, currency string, only []int64) ([]bandRow, error) {
	query := `SELECT id,job_family,level,min_minor,mid_minor,max_minor,version FROM salary_bands WHERE currency=?`
	args := []any{currency}
	if len(only) > 0 {
		query += ` AND id IN (` + strings.TrimSuffix(strings.Repeat("?,", len(only)), ",") + `)`
		for _, id := range only {
			args = append(args, id)
		}
	}
	rows, err := db.Query(query+` ORDER BY job_family,level`, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []bandRow{}
	for rows.Next() {
		var b bandRow
		if err := rows.Scan(&b.ID, &b.JobFamily, &b.Level, &b.Min, &b.Mid, &b.Max, &b.Version); err != nil {
			return nil, err
		}
		out = append(out, b)
	}
	return out, rows.Err()
}

func (s *Server) payBands(q *req, db DB) (any, error) {
	currency := q.param("currency")
	if currency == "" {
		currency = "NOK"
	}
	if !oneOf(currency, bandCurrencies) {
		return nil, fieldErrors(map[string]string{"currency": q.say("There are no bands in "+currency+".", "Det finnes ingen bånd i "+currency+".")})
	}
	rows, err := bandsOf(db, currency, nil)
	if err != nil {
		return nil, err
	}
	return map[string]any{"currency": currency, "currencies": bandCurrencies, "rows": rows, "editable": q.user.can("bands.manage")}, nil
}

type bandsInput struct {
	Currency string `json:"currency"`
	Rows     []struct {
		ID      int64 `json:"id"`
		Min     int   `json:"minMinor"`
		Mid     int   `json:"midMinor"`
		Max     int   `json:"maxMinor"`
		Version int   `json:"version"`
	} `json:"rows"`
}

// putBands saves the changed band rows of one currency, all or nothing. Every row must be
// in order (min <= mid <= max) and current (its version) before any is written.
func (s *Server) putBands(q *req, db DB) (any, error) {
	var in bandsInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	if !oneOf(in.Currency, bandCurrencies) {
		return nil, fieldErrors(map[string]string{"currency": q.say("Choose NOK, SEK or GBP.", "Velg NOK, SEK eller GBP.")})
	}
	if len(in.Rows) == 0 {
		return nil, fieldErrors(map[string]string{"rows": q.say("Nothing to save.", "Ingenting å lagre.")})
	}
	problems := map[string]string{}
	seen := map[int64]bool{}
	for i, r := range in.Rows {
		key := func(f string) string { return fmt.Sprintf("rows.%d.%s", i, f) }
		switch {
		case r.Min <= 0:
			problems[key("min")] = q.say("The minimum must be above zero.", "Minimum må være over null.")
		case r.Min > r.Mid:
			problems[key("min")] = q.say("The minimum cannot be above the midpoint.", "Minimum kan ikke være over midtpunktet.")
		}
		if r.Mid > r.Max {
			problems[key("mid")] = q.say("The midpoint cannot be above the maximum.", "Midtpunktet kan ikke være over maksimum.")
		}
		if seen[r.ID] {
			problems[key("id")] = q.say("This band is in the list twice.", "Båndet står to ganger i listen.")
		}
		seen[r.ID] = true
	}
	if len(problems) > 0 {
		return nil, fieldErrors(problems)
	}
	stale := map[string]string{}
	var staleIDs []int64
	var changes []klar.Change
	for i, r := range in.Rows {
		var version, level int
		var cur, family string
		var lo, mid, hi int
		err := db.QueryRow(`SELECT version,currency,min_minor,mid_minor,max_minor,job_family,level FROM salary_bands WHERE id=?`, r.ID).Scan(&version, &cur, &lo, &mid, &hi, &family, &level)
		if err == sql.ErrNoRows || (err == nil && cur != in.Currency) {
			return nil, fieldErrors(map[string]string{fmt.Sprintf("rows.%d.id", i): q.say("This band does not exist.", "Båndet finnes ikke.")})
		}
		if err != nil {
			return nil, err
		}
		if version != r.Version {
			stale[fmt.Sprintf("rows.%d.min", i)] = fmt.Sprintf(q.say("Someone else changed this band. It is now %s to %s.", "Noen andre har endret båndet. Det er nå %s til %s."), q.amount(lo, cur), q.amount(hi, cur))
			stale[fmt.Sprintf("rows.%d.version", i)] = fmt.Sprint(version)
			staleIDs = append(staleIDs, r.ID)
		}
		name := fmt.Sprintf("%s level %d %s ", family, level, in.Currency)
		changes = append(changes,
			klar.Change{Field: name + "min", From: lo, To: r.Min},
			klar.Change{Field: name + "mid", From: mid, To: r.Mid},
			klar.Change{Field: name + "max", From: hi, To: r.Max})
	}
	if len(stale) > 0 {
		current, err := bandsOf(db, in.Currency, staleIDs)
		if err != nil {
			return nil, err
		}
		e := httpErr(409, "conflict", q.say("Some bands were changed by someone else. Nothing was saved.", "Noen bånd er endret av andre. Ingenting ble lagret."))
		e.Fields = stale
		e.Current = map[string]any{"rows": current}
		return nil, e
	}
	ids := []int64{}
	for _, r := range in.Rows {
		if _, err := db.Exec(`UPDATE salary_bands SET min_minor=?,mid_minor=?,max_minor=?,version=version+1 WHERE id=?`, r.Min, r.Mid, r.Max, r.ID); err != nil {
			return nil, err
		}
		ids = append(ids, r.ID)
	}
	if err := q.auditChanges(db, "update", "salary_bands", 0, fmt.Sprintf("Changed %d salary bands in %s", len(ids), in.Currency), changes...); err != nil {
		return nil, err
	}
	saved, err := bandsOf(db, in.Currency, ids)
	if err != nil {
		return nil, err
	}
	return map[string]any{"rows": saved}, nil
}

// bandOfEmployee is the band of a person's family, level and currency for the record's
// chart, or nil. convertedFrom names the currency the band was made in, when it is not the
// one of the salary.
func bandOfEmployee(db DB, e *employeeRecord) any {
	var lo, mid, hi int
	var from string
	if err := db.QueryRow(`SELECT min_minor,mid_minor,max_minor,converted FROM `+allBands+` WHERE job_family=? AND level=? AND currency=?`, e.JobFamily, e.Level, e.Currency).Scan(&lo, &mid, &hi, &from); err != nil {
		return nil
	}
	return map[string]any{"minMinor": lo, "midMinor": mid, "maxMinor": hi, "currency": e.Currency, "convertedFrom": from}
}
