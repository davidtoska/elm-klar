package main

import (
	"fmt"
	"strings"
)

// Reads of leave: types, balances, the ledger and the holidays.

func (s *Server) leaveTypes(q *req, db DB) (any, error) {
	ts, err := loadTypes(db)
	if err != nil {
		return nil, err
	}
	e, err := loadLeaveEmployee(db, q.user.EmployeeID)
	if err != nil {
		return nil, err
	}
	type typeRow struct {
		leaveType
		Policy *leavePolicy `json:"policy"`
	}
	out := []typeRow{}
	for _, t := range ts {
		p, err := policyFor(db, t.Code, e.Country)
		if err != nil {
			return nil, err
		}
		out = append(out, typeRow{t, p})
	}
	return map[string]any{"items": out, "country": e.Country}, nil
}

// employeeParam resolves the employee a read is about: the caller, or another
// person the caller may see the leave of.
func (q *req) employeeParam(db DB, name string) (*leaveEmployee, error) {
	id := int64(q.intParam(name, 0))
	if id == 0 {
		id = q.user.EmployeeID
	}
	e, err := loadLeaveEmployee(db, id)
	if err != nil {
		return nil, err
	}
	if !canSeeLeaveOf(db, q.user, id) {
		return nil, forbidden()
	}
	return e, nil
}

type balanceCard struct {
	Type       string `json:"type"`
	HasBalance bool   `json:"hasBalance"`
	avail
	CarryExpiry string `json:"carryExpiry"`
	Spells      int    `json:"spells"`
	DaysC       int    `json:"daysC"`
}

func (s *Server) balancesOf(db DB, e *leaveEmployee, year int) ([]balanceCard, error) {
	ts, err := loadTypes(db)
	if err != nil {
		return nil, err
	}
	today := s.today()
	out := []balanceCard{}
	for _, t := range ts {
		p, err := policyFor(db, t.Code, e.Country)
		if err != nil {
			return nil, err
		}
		card := balanceCard{Type: t.Code, HasBalance: t.HasBalance, CarryExpiry: p.CarryExpiry}
		if t.HasBalance {
			if card.avail, err = availableFor(db, e, t.Code, year, today, fmt.Sprintf("%04d-12-31", year), 0); err != nil {
				return nil, err
			}
		} else {
			card.avail.Year = year
			since := fmt.Sprintf("%d%s", year-1, today[4:])
			card.Spells = count(db, `SELECT COUNT(*) FROM leave_requests WHERE employee_id=? AND kind=? AND status='approved' AND start_date>=?`, e.ID, t.Code, since)
			card.DaysC = count(db, `SELECT COALESCE(SUM(amount_c),0) FROM leave_requests WHERE employee_id=? AND kind=? AND status='approved' AND start_date>=?`, e.ID, t.Code, since)
		}
		out = append(out, card)
	}
	return out, nil
}

func (q *req) yearParam() (int, error) {
	year := q.intParam("year", 0)
	if year == 0 {
		fmt.Sscanf(q.s.today()[:4], "%d", &year)
	}
	if year < 2000 || year > 2100 {
		return 0, fieldErrors(map[string]string{"year": q.say("year must be between 2000 and 2100", "year må være mellom 2000 og 2100")})
	}
	return year, nil
}

func (s *Server) myBalances(q *req, db DB) (any, error) {
	year, err := q.yearParam()
	if err != nil {
		return nil, err
	}
	e, err := loadLeaveEmployee(db, q.user.EmployeeID)
	if err != nil {
		return nil, err
	}
	cards, err := s.balancesOf(db, e, year)
	return map[string]any{"year": year, "items": cards}, err
}

func (s *Server) employeeLeaveBalances(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	year, err := q.yearParam()
	if err != nil {
		return nil, err
	}
	e, err := loadLeaveEmployee(db, id)
	if err != nil {
		return nil, err
	}
	if !canSeeLeaveOf(db, q.user, id) {
		return nil, forbidden()
	}
	cards, err := s.balancesOf(db, e, year)
	return map[string]any{"year": year, "employeeId": id, "items": cards, "openSpell": openSpellOf(db, id),
		"canRegister": id != q.user.EmployeeID && e.Status != "terminated" && (q.user.can("leave.override") || mayRegisterFor(q, e, "sick"))}, err
}

// ledgerNote is the note of a posting in the language of the request. The app's own notes are
// stored in English; what a person wrote stays as written.
func (q *req) ledgerNote(note string) string {
	if nb, ok := ledgerNotesNB[note]; ok {
		return q.say(note, nb)
	}
	if day, ok := strings.CutPrefix(note, "Company day off: "); ok {
		return q.say(note, "Bedriftens fridag: "+day)
	}
	return note
}

var ledgerNotesNB = map[string]string{
	"Carried over from the previous year": "Overført fra året før",
	"Over the carry-over cap":             "Over grensen for overføring",
	"Carried days expired":                "Overførte dager er utløpt",
	"Shortened":                           "Kortet ned",
	"Employment ends":                     "Ansettelsen avsluttes",
	"Back at work":                        "Tilbake på jobb",
	"Decision taken back":                 "Avgjørelsen er trukket tilbake",
}

func (s *Server) leaveLedger(q *req, db DB) (any, error) {
	year, err := q.yearParam()
	if err != nil {
		return nil, err
	}
	e, err := q.employeeParam(db, "employee")
	if err != nil {
		return nil, err
	}
	type row struct {
		ID        int64  `json:"id"`
		Type      string `json:"type"`
		Kind      string `json:"kind"`
		Effective string `json:"effective"`
		AmountC   int    `json:"amountC"`
		RequestID int64  `json:"requestId"`
		Note      string `json:"note"`
		CreatedAt Moment `json:"createdAt"`
	}
	rows, err := db.Query(`SELECT id,type_code,kind,effective,amount_c,COALESCE(request_id,0),note,created_at FROM leave_ledger WHERE employee_id=? AND leave_year=? ORDER BY type_code,effective,id`, e.ID, year)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []row{}
	for rows.Next() {
		var r row
		if err := rows.Scan(&r.ID, &r.Type, &r.Kind, &r.Effective, &r.AmountC, &r.RequestID, &r.Note, &r.CreatedAt); err != nil {
			return nil, err
		}
		r.Note = q.ledgerNote(r.Note)
		items = append(items, r)
	}
	return map[string]any{"year": year, "employeeId": e.ID, "items": items}, rows.Err()
}

func (s *Server) holidayList(q *req, db DB) (any, error) {
	year, err := q.yearParam()
	if err != nil {
		return nil, err
	}
	country := strings.ToUpper(q.param("country"))
	if country == "" {
		e, err := loadLeaveEmployee(db, q.user.EmployeeID)
		if err != nil {
			return nil, err
		}
		country = e.Country
	}
	rows, err := db.Query(`SELECT country,day,name_en,name_nb FROM holidays WHERE country=? AND day>=? AND day<=? ORDER BY day`, country, fmt.Sprintf("%04d-01-01", year), fmt.Sprintf("%04d-12-31", year))
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	type row struct {
		Country string `json:"country"`
		Day     string `json:"day"`
		NameEn  string `json:"nameEn"`
		NameNb  string `json:"nameNb"`
	}
	items := []row{}
	for rows.Next() {
		var r row
		if err := rows.Scan(&r.Country, &r.Day, &r.NameEn, &r.NameNb); err != nil {
			return nil, err
		}
		items = append(items, r)
	}
	return map[string]any{"country": country, "year": year, "items": items}, rows.Err()
}
