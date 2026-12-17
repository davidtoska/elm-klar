package main

import (
	"database/sql"
	"fmt"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Leave administration reads and writes of S9c: the balances of everyone, an
// adjustment with a note, and the year-end preview.

// ---- adjustments ----

type adjustmentInput struct {
	EmployeeID int64  `json:"employeeId"`
	Type       string `json:"type"`
	Year       int    `json:"year"`
	AmountC    int    `json:"amountC"`
	Note       string `json:"note"`
}

// postAdjustment validates and posts one adjustment; the fields of a 422 are keyed
// by the input's names.
func (q *req) postAdjustment(db DB, in adjustmentInput, now string) (int64, map[string]string) {
	bad := map[string]string{}
	note := strings.TrimSpace(in.Note)
	if n := len([]rune(note)); n < 1 || n > 500 {
		bad["note"] = q.say("Write a note of 1 to 500 characters.", "Skriv et notat på 1 til 500 tegn.")
	}
	if in.AmountC == 0 || in.AmountC%50 != 0 || in.AmountC < -100000 || in.AmountC > 100000 {
		bad["amountC"] = q.say("The amount must be a multiple of half a day, not zero.", "Antallet må være et multiplum av en halv dag, ikke null.")
	}
	ok := false
	if ts, err := loadTypes(db); err == nil {
		for _, t := range ts {
			ok = ok || (t.Code == in.Type && t.HasBalance)
		}
	}
	if !ok {
		bad["type"] = q.say("Choose a leave type with a balance.", "Velg en permisjonstype med saldo.")
	}
	if in.Year == 0 {
		fmt.Sscanf(q.today()[:4], "%d", &in.Year)
	}
	if in.Year < 2000 || in.Year > 2100 {
		bad["year"] = q.say("year must be between 2000 and 2100", "year må være mellom 2000 og 2100")
	}
	if len(bad) > 0 {
		return 0, bad
	}
	eff := q.today()
	if fmt.Sprint(in.Year) != eff[:4] {
		eff = fmt.Sprintf("%04d-01-01", in.Year)
	}
	if err := postLedger(db, in.EmployeeID, in.Type, in.Year, eff, "adjustment", in.AmountC, 0, note, q.user.ID, now); err != nil {
		bad["type"] = err.Error()
		return 0, bad
	}
	var id int64
	_ = db.QueryRow(`SELECT MAX(id) FROM leave_ledger`).Scan(&id)
	return id, nil
}

func (s *Server) leaveAdjustment(q *req, db DB) (any, error) {
	var in adjustmentInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	e, err := loadLeaveEmployee(db, in.EmployeeID)
	if err != nil {
		return nil, err
	}
	id, bad := q.postAdjustment(db, in, s.stamp())
	if bad != nil {
		return nil, fieldErrors(bad)
	}
	if in.Year == 0 {
		fmt.Sscanf(q.today()[:4], "%d", &in.Year)
	}
	if err := q.audit(db, "adjust", "leave", e.ID, fmt.Sprintf("Adjusted the %s balance of %s by %s days: %s", in.Type, e.Name, fmtDays(in.AmountC), strings.TrimSpace(in.Note))); err != nil {
		return nil, err
	}
	a, err := availableFor(db, e, in.Type, in.Year, s.today(), fmt.Sprintf("%04d-12-31", in.Year), 0)
	if err != nil {
		return nil, err
	}
	return created{map[string]any{"id": id, "employeeId": e.ID, "type": in.Type, "balance": a}}, nil
}

// ---- balances of everyone ----

type balanceRow struct {
	ID         int64         `json:"id"`
	Number     string        `json:"number"`
	Name       string        `json:"name"`
	Department string        `json:"department"`
	Balances   []balanceCard `json:"balances"`
}

// leaveBalances lists the people of a page with their balances of a year. It pages
// the people first (by name, number or department, never by an amount), then reads
// the ledger and the pending requests for the people of that page only.
func (s *Server) leaveBalances(q *req, db DB) (any, error) {
	year, err := q.yearParam()
	if err != nil {
		return nil, err
	}
	l := balanceList(q, year)
	return q.Page(&l, func(rows *sql.Rows) (any, error) {
		return s.scanBalanceRow(db, rows, year)
	})
}

// balanceList is the list of people behind /leave/balances and its CSV.
func balanceList(q *req, year int) klar.List {
	l := klar.List{
		Columns: `e.id,e.number,e.first_name||' '||e.last_name,d.name`,
		From:    `employees e JOIN departments d ON d.id=e.department_id`,
		Sorts:   map[string]string{"name": byPerson, "number": "e.number", "department": "d.name COLLATE NOCASE"},
		Sort:    "name", Key: "e.id",
	}
	l.Where(`e.status<>'terminated' AND e.hire_date<=?`, fmt.Sprintf("%04d-12-31", year))
	l.Search(q.param("q"), `e.first_name||' '||e.last_name`, "e.number")
	if v := q.intParam("department", 0); v != 0 {
		l.Where(`e.department_id IN (WITH RECURSIVE t(id) AS (SELECT ? UNION ALL SELECT d2.id FROM departments d2 JOIN t ON d2.parent_id=t.id) SELECT id FROM t)`, v)
	}
	return l
}

func (s *Server) scanBalanceRow(db DB, rows *sql.Rows, year int) (balanceRow, error) {
	var r balanceRow
	if err := rows.Scan(&r.ID, &r.Number, &r.Name, &r.Department); err != nil {
		return r, err
	}
	e, err := loadLeaveEmployee(db, r.ID)
	if err != nil {
		return r, err
	}
	cards, err := s.balancesOf(db, e, year)
	if err != nil {
		return r, err
	}
	for _, c := range cards {
		if c.HasBalance {
			r.Balances = append(r.Balances, c)
		}
	}
	return r, nil
}

// ---- year-end preview ----

type yearEndLine struct {
	Type       string `json:"type"`
	BalanceC   int    `json:"balanceC"`
	CarryC     int    `json:"carryC"`
	ExpiredC   int    `json:"expiredC"`
	ExpiryDay  string `json:"expiryDay"`
	CapC       int    `json:"capC"`
	NextCarry  string `json:"carryExpiry"`
	NextYear   int    `json:"nextYear"`
	HasBalance bool   `json:"hasBalance"`
}

// yearEndFor is what the year end would do for one person if no more leave is
// taken: the balance with the accruals still to come and the pending requests
// subtracted, what carries over and what is lost.
func (s *Server) yearEndFor(db DB, e *leaveEmployee, year int) ([]yearEndLine, error) {
	ts, err := loadTypes(db)
	if err != nil {
		return nil, err
	}
	out := []yearEndLine{}
	for _, t := range ts {
		if !t.HasBalance {
			continue
		}
		p, err := policyFor(db, t.Code, e.Country)
		if err != nil {
			return nil, err
		}
		if p.Method == "none" {
			continue
		}
		a, err := availableFor(db, e, t.Code, year, s.today(), fmt.Sprintf("%04d-12-31", year), 0)
		if err != nil {
			return nil, err
		}
		carry, lost := carryAndLost(a.AvailableC, p)
		line := yearEndLine{Type: t.Code, BalanceC: a.AvailableC, CarryC: carry, ExpiredC: lost, CapC: p.CarryCapC, NextYear: year + 1, HasBalance: true}
		if p.CarryExpiry != "" {
			line.ExpiryDay = fmt.Sprintf("%04d-%s", year+1, p.CarryExpiry)
			line.NextCarry = p.CarryExpiry
		}
		out = append(out, line)
	}
	return out, nil
}

// yearEndPreview answers for one person (employee=me, or an id for leave.manage) or,
// for leave.manage without employee, the totals of the company per type. The totals
// read the ledger of the year through the index on (leave_year, type_code, employee_id).
func (s *Server) yearEndPreview(q *req, db DB) (any, error) {
	year, err := q.yearParam()
	if err != nil {
		return nil, err
	}
	who := q.param("employee")
	if who != "" {
		id := q.user.EmployeeID
		if who != "me" {
			id = int64(q.intParam("employee", 0))
		}
		if id != q.user.EmployeeID && !q.user.can("leave.manage") {
			return nil, forbidden()
		}
		e, err := loadLeaveEmployee(db, id)
		if err != nil {
			return nil, err
		}
		lines, err := s.yearEndFor(db, e, year)
		// The year-end line of "My time off" shows from 1 November to 31 December of the current year.
		today := s.today()
		window := fmt.Sprint(year) == today[:4] && today[5:] >= "11-01"
		return map[string]any{"year": year, "employeeId": e.ID, "items": lines, "window": window, "today": today}, err
	}
	if !q.user.can("leave.manage") {
		return nil, forbidden()
	}
	pc, err := newPolicyCache(db)
	if err != nil {
		return nil, err
	}
	rows, err := db.Query(`SELECT l.type_code,e.country,SUM(l.amount_c) FROM leave_ledger l JOIN employees e ON e.id=l.employee_id
		WHERE l.leave_year=? AND e.status<>'terminated' GROUP BY l.employee_id,l.type_code HAVING SUM(l.amount_c)>0`, year)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	type total struct {
		Type     string `json:"type"`
		People   int    `json:"people"`
		CarryC   int    `json:"carryC"`
		ExpiredC int    `json:"expiredC"`
	}
	byType := map[string]*total{}
	for rows.Next() {
		var typ, country string
		var c int
		if err := rows.Scan(&typ, &country, &c); err != nil {
			return nil, err
		}
		p := pc.of(typ, country)
		if p == nil || p.Method == "none" {
			continue
		}
		t := byType[typ]
		if t == nil {
			t = &total{Type: typ}
			byType[typ] = t
		}
		carry, lost := carryAndLost(c, p)
		t.People++
		t.CarryC += carry
		t.ExpiredC += lost
	}
	items := []total{}
	for _, code := range pc.types {
		if t := byType[code]; t != nil {
			items = append(items, *t)
		}
	}
	return map[string]any{"year": year, "items": items}, rows.Err()
}
