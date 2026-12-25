package main

import (
	"bytes"
	"database/sql"
	"encoding/csv"
	"fmt"
	"regexp"
	"sort"
	"strings"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Leave administration of S12: policies, company days off, bulk adjustments and the
// CSV of the balances.

// ---- policies ----

func (s *Server) listPolicies(q *req, db DB) (any, error) {
	rows, err := db.Query(policySelect + ` ORDER BY type_code,country`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []*leavePolicy{}
	for rows.Next() {
		p, err := scanPolicy(rows)
		if err != nil {
			return nil, err
		}
		items = append(items, p)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	types, err := loadTypes(db)
	if err != nil {
		return nil, err
	}
	return map[string]any{"items": items, "types": types, "countries": leaveCountries}, nil
}

func (s *Server) getPolicy(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	p, err := scanPolicy(db.QueryRow(policySelect+` WHERE id=?`, id))
	if err == sql.ErrNoRows {
		return nil, notFound("The policy")
	}
	return p, err
}

type policyInput struct {
	AnnualC        int    `json:"annualC"`
	ExtraFromAge   int    `json:"extraFromAge"`
	ExtraC         int    `json:"extraC"`
	CarryCapC      int    `json:"carryCapC"`
	CarryExpiry    string `json:"carryExpiry"`
	HalfDays       bool   `json:"halfDays"`
	MinNoticeDays  int    `json:"minNoticeDays"`
	MaxDays        int    `json:"maxDays"`
	NegativeLimitC int    `json:"negativeLimitC"`
	Version        int    `json:"version"`
}

var monthDay = regexp.MustCompile(`^(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$`)

// validMonthDay accepts the MM-DD of a day that exists in a leap year.
func validMonthDay(s string) bool {
	if !monthDay.MatchString(s) {
		return false
	}
	_, err := time.Parse("2006-01-02", "2024-"+s)
	return err == nil
}

// updatePolicy saves the numbers of a policy. A refusal is a field problem; an amount below
// the statutory minimum is saved and answered with a warning.
func (s *Server) updatePolicy(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	var in policyInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	old, err := scanPolicy(db.QueryRow(policySelect+` WHERE id=?`, id))
	if err == sql.ErrNoRows {
		return nil, notFound("The policy")
	}
	if err != nil {
		return nil, err
	}
	bad := map[string]string{}
	neg := q.say("Enter zero or more.", "Skriv null eller mer.")
	for name, v := range map[string]int{"annualC": in.AnnualC, "extraFromAge": in.ExtraFromAge, "extraC": in.ExtraC, "carryCapC": in.CarryCapC,
		"minNoticeDays": in.MinNoticeDays, "maxDays": in.MaxDays, "negativeLimitC": in.NegativeLimitC} {
		if v < 0 {
			bad[name] = neg
		}
	}
	if in.CarryExpiry != "" && !validMonthDay(in.CarryExpiry) {
		bad["carryExpiry"] = q.say("Enter the day as MM-DD, or leave it empty.", "Skriv dagen som MM-DD, eller la feltet stå tomt.")
	}
	if len(bad) > 0 {
		return nil, fieldErrors(bad)
	}
	if in.Version != old.Version {
		e := httpErr(409, "conflict", q.say("This policy was changed by someone else.", "Denne regelen er endret av noen andre."))
		e.Current = old
		return nil, e
	}
	half := 0
	if in.HalfDays {
		half = 1
	}
	var expiry any
	if in.CarryExpiry != "" {
		expiry = in.CarryExpiry
	}
	if _, err := db.Exec(`UPDATE leave_policies SET annual_c=?,extra_from_age=?,extra_c=?,carry_cap_c=?,carry_expiry=?,half_days=?,min_notice_days=?,max_days=?,negative_limit_c=?,version=version+1 WHERE id=?`,
		in.AnnualC, in.ExtraFromAge, in.ExtraC, in.CarryCapC, expiry, half, in.MinNoticeDays, in.MaxDays, in.NegativeLimitC, id); err != nil {
		return nil, err
	}
	err = q.auditChanges(db, "update", "leave_policy", id, fmt.Sprintf("Changed the %s policy of %s", old.TypeCode, old.Country),
		klar.Change{Field: "annualC", From: old.AnnualC, To: in.AnnualC}, klar.Change{Field: "extraFromAge", From: old.ExtraFromAge, To: in.ExtraFromAge},
		klar.Change{Field: "extraC", From: old.ExtraC, To: in.ExtraC}, klar.Change{Field: "carryCapC", From: old.CarryCapC, To: in.CarryCapC},
		klar.Change{Field: "carryExpiry", From: old.CarryExpiry, To: in.CarryExpiry}, klar.Change{Field: "halfDays", From: old.HalfDays, To: in.HalfDays},
		klar.Change{Field: "minNoticeDays", From: old.MinNoticeDays, To: in.MinNoticeDays}, klar.Change{Field: "maxDays", From: old.MaxDays, To: in.MaxDays},
		klar.Change{Field: "negativeLimitC", From: old.NegativeLimitC, To: in.NegativeLimitC})
	if err != nil {
		return nil, err
	}
	p, err := scanPolicy(db.QueryRow(policySelect+` WHERE id=?`, id))
	if err != nil {
		return nil, err
	}
	warnings := []map[string]string{}
	if p.StatutoryMinC > 0 && p.AnnualC < p.StatutoryMinC {
		warnings = append(warnings, map[string]string{"field": "annualC", "message": q.say(
			fmt.Sprintf("%s days a year is below the statutory minimum of %s days in %s.", fmtDays(p.AnnualC), fmtDays(p.StatutoryMinC), p.Country),
			fmt.Sprintf("%s dager i året er under lovens minimum på %s dager i %s.", fmtDaysNB(p.AnnualC), fmtDaysNB(p.StatutoryMinC), p.Country))})
	}
	return map[string]any{"policy": p, "warnings": warnings}, nil
}

// ---- company days off ----

type holidayInput struct {
	Country string `json:"country"`
	Day     string `json:"day"`
	NameEn  string `json:"nameEn"`
	NameNb  string `json:"nameNb"`
}

// addHoliday adds a day off for a country. Approved leave that already covers the day gets
// the day back: the day row goes and one reversal row per person is posted.
func (s *Server) addHoliday(q *req, db DB) (any, error) {
	var in holidayInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	in.Country = strings.ToUpper(strings.TrimSpace(in.Country))
	in.NameEn, in.NameNb = strings.TrimSpace(in.NameEn), strings.TrimSpace(in.NameNb)
	if in.NameNb == "" {
		in.NameNb = in.NameEn
	}
	if in.NameEn == "" {
		in.NameEn = in.NameNb
	}
	bad := map[string]string{}
	known := false
	for _, c := range leaveCountries {
		known = known || c == in.Country
	}
	if !known {
		bad["country"] = q.say("Choose a country.", "Velg et land.")
	}
	if _, ok := parseDate(in.Day); !ok {
		bad["day"] = q.say("Enter the day as YYYY-MM-DD.", "Skriv dagen som ÅÅÅÅ-MM-DD.")
	}
	if n := len([]rune(in.NameEn)); n < 1 || n > 80 {
		bad["nameEn"] = q.say("Write a name of 1 to 80 characters.", "Skriv et navn på 1 til 80 tegn.")
	}
	if len(bad) == 0 && count(db, `SELECT COUNT(*) FROM holidays WHERE country=? AND day=?`, in.Country, in.Day) > 0 {
		bad["day"] = q.say("That day is already a day off in "+in.Country+".", "Den dagen er allerede fridag i "+in.Country+".")
	}
	if len(bad) > 0 {
		return nil, fieldErrors(bad)
	}
	if _, err := db.Exec(`INSERT INTO holidays(country,day,name_en,name_nb) VALUES(?,?,?,?)`, in.Country, in.Day, in.NameEn, in.NameNb); err != nil {
		return nil, err
	}
	rows, err := db.Query(`SELECT d.request_id,d.employee_id,d.type_code,d.part_c FROM leave_days d JOIN employees e ON e.id=d.employee_id WHERE e.country=? AND d.day=? ORDER BY d.request_id`, in.Country, in.Day)
	if err != nil {
		return nil, err
	}
	type hit struct {
		req, emp int64
		typ      string
		part     int
	}
	hits := []hit{}
	for rows.Next() {
		var h hit
		if err := rows.Scan(&h.req, &h.emp, &h.typ, &h.part); err != nil {
			rows.Close()
			return nil, err
		}
		hits = append(hits, h)
	}
	rows.Close()
	year := 0
	fmt.Sscanf(in.Day[:4], "%d", &year)
	now, total := s.stamp(), 0
	requests := map[int64]bool{}
	for _, h := range hits {
		note := "Company day off: " + in.NameEn
		if typeHasBalance(db, h.typ) {
			if err := postLedger(db, h.emp, h.typ, year, in.Day, "reversal", h.part, h.req, note, q.user.ID, now); err != nil {
				return nil, err
			}
		}
		if _, err := db.Exec(`DELETE FROM leave_days WHERE request_id=? AND day=?`, h.req, in.Day); err != nil {
			return nil, err
		}
		var amount int
		if err := db.QueryRow(`SELECT amount_c FROM leave_requests WHERE id=?`, h.req).Scan(&amount); err != nil {
			return nil, err
		}
		amount -= h.part
		if amount < 0 {
			amount = 0
		}
		if _, err := db.Exec(`UPDATE leave_requests SET amount_c=?,days=?,version=version+1,updated_at=? WHERE id=?`, amount, wholeDays(amount), now, h.req); err != nil {
			return nil, err
		}
		requests[h.req] = true
		total += h.part
	}
	if err := q.audit(db, "create", "holiday", 0, fmt.Sprintf("Added %s (%s) as a day off in %s; %d requests got %s days back", in.NameEn, in.Day, in.Country, len(requests), fmtDays(total))); err != nil {
		return nil, err
	}
	return created{map[string]any{"country": in.Country, "day": in.Day, "nameEn": in.NameEn, "nameNb": in.NameNb, "requests": len(requests), "returnedC": total}}, nil
}

func (s *Server) deleteHoliday(q *req, db DB) (any, error) {
	country, day := strings.ToUpper(q.r.PathValue("country")), q.r.PathValue("day")
	res, err := db.Exec(`DELETE FROM holidays WHERE country=? AND day=?`, country, day)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return nil, notFound("The day off")
	}
	if err := q.audit(db, "delete", "holiday", 0, fmt.Sprintf("Removed the day off %s in %s", day, country)); err != nil {
		return nil, err
	}
	return nil, nil
}

// ---- bulk adjustment ----

type bulkAdjustInput struct {
	IDs     []int64 `json:"ids"`
	Target  string  `json:"target"` // "all" takes everyone the balance list shows for q and department
	Q       string  `json:"q"`
	Dept    int     `json:"department"`
	Type    string  `json:"type"`
	Year    int     `json:"year"`
	AmountC int     `json:"amountC"`
	Note    string  `json:"note"`
}

// bulkAdjust posts the same adjustment to up to 500 people: one transaction, so one refusal
// refuses all.
func (s *Server) bulkAdjust(q *req, db DB) (any, error) {
	var in bulkAdjustInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	ids := []int64{}
	if in.Target != "" {
		if in.Target != "all" || len(in.IDs) > 0 {
			return nil, fieldErrors(map[string]string{"target": q.say(`Send ids, or target "all".`, `Send ids, eller target "all".`)})
		}
		year := in.Year
		if year == 0 {
			fmt.Sscanf(q.today()[:4], "%d", &year)
		}
		l := klar.List{Columns: `e.id`, From: `employees e`, Sort: "id", Sorts: map[string]string{"id": "e.id"}, Key: "e.id"}
		l.Where(`e.status<>'terminated' AND e.hire_date<=?`, fmt.Sprintf("%04d-12-31", year))
		l.Search(in.Q, `e.first_name||' '||e.last_name`, "e.number")
		if in.Dept != 0 {
			l.Where(`e.department_id IN (WITH RECURSIVE t(id) AS (SELECT ? UNION ALL SELECT d2.id FROM departments d2 JOIN t ON d2.parent_id=t.id) SELECT id FROM t)`, in.Dept)
		}
		total, err := q.All(&l, bulkEmployeeCap, func(r *sql.Rows) error {
			var id int64
			if err := r.Scan(&id); err != nil {
				return err
			}
			ids = append(ids, id)
			return nil
		})
		if err != nil {
			return nil, err
		}
		if total > bulkEmployeeCap {
			return nil, fieldErrors(map[string]string{"ids": q.say(fmt.Sprintf("%d people match; at most %d can be changed at once.", total, bulkEmployeeCap),
				fmt.Sprintf("%d personer passer; høyst %d kan endres samtidig.", total, bulkEmployeeCap))})
		}
	} else {
		seen := map[int64]bool{}
		for _, id := range in.IDs {
			if !seen[id] {
				seen[id] = true
				ids = append(ids, id)
			}
		}
	}
	sort.Slice(ids, func(i, j int) bool { return ids[i] < ids[j] })
	if len(ids) == 0 || len(ids) > bulkEmployeeCap {
		return nil, fieldErrors(map[string]string{"ids": q.say(fmt.Sprintf("Choose between 1 and %d people.", bulkEmployeeCap), fmt.Sprintf("Velg mellom 1 og %d personer.", bulkEmployeeCap))})
	}
	now := s.stamp()
	for _, id := range ids {
		e, err := loadLeaveEmployee(db, id)
		if err != nil {
			return nil, err
		}
		if e.Status == "terminated" {
			return nil, fieldErrors(map[string]string{"ids": e.Name + ": " + q.say("has left the company.", "har sluttet.")})
		}
		_, bad := q.postAdjustment(db, adjustmentInput{EmployeeID: id, Type: in.Type, Year: in.Year, AmountC: in.AmountC, Note: in.Note}, now)
		if bad != nil {
			return nil, fieldErrors(bad)
		}
	}
	if err := q.audit(db, "adjust.bulk", "leave", 0, fmt.Sprintf("Adjusted the %s balance of %d people by %s days: %s", in.Type, len(ids), fmtDays(in.AmountC), strings.TrimSpace(in.Note))); err != nil {
		return nil, err
	}
	return map[string]any{"count": len(ids)}, nil
}

// ---- CSV of the balances ----

func (s *Server) exportBalances(q *req, db DB) (any, error) {
	year, err := q.yearParam()
	if err != nil {
		return nil, err
	}
	ts, err := loadTypes(db)
	if err != nil {
		return nil, err
	}
	codes := []string{}
	header := []string{q.say("Number", "Nummer"), q.say("Name", "Navn"), q.say("Department", "Avdeling")}
	for _, t := range ts {
		if t.HasBalance {
			codes = append(codes, t.Code)
			header = append(header, q.say(t.NameEn, t.NameNb))
		}
	}
	l := balanceList(q, year)
	out := [][]string{header}
	total, err := q.All(&l, maxExportRows, func(r *sql.Rows) error {
		x, err := s.scanBalanceRow(db, r, year)
		if err != nil {
			return err
		}
		line := []string{formulaGuard(x.Number), formulaGuard(x.Name), formulaGuard(x.Department)}
		for _, code := range codes {
			cell := ""
			for _, b := range x.Balances {
				if b.Type == code {
					cell = fmt.Sprintf("%.2f", float64(b.AvailableC)/100)
				}
			}
			line = append(line, cell)
		}
		out = append(out, line)
		return nil
	})
	if err != nil {
		return nil, err
	}
	if err := q.audit(db, "export.csv", "leave", 0, fmt.Sprintf("Exported the leave balances of %d people as CSV", total)); err != nil {
		return nil, err
	}
	var buf bytes.Buffer
	buf.WriteString("\xEF\xBB\xBF")
	w := csv.NewWriter(&buf)
	_ = w.WriteAll(out)
	return klar.File{Name: fmt.Sprintf("people-leave-balances-%d.csv", year), Type: "text/csv; charset=utf-8", Body: buf.Bytes()}, nil
}
