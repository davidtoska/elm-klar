package main

import (
	"fmt"
	"strings"
)

// Leave rules (plan 3.2). checkLeave is the one function behind the preview and
// the create and edit routes; availableFor is the one balance behind the cards,
// the preview and the invariant test. Amounts are centidays.

type avail struct {
	Year      int  `json:"year"`
	Projected bool `json:"projected"`
	GrantedC  int  `json:"grantedC"`
	CarriedC  int  `json:"carriedC"`
	TakenC    int  `json:"takenC"`
	PlannedC  int  `json:"plannedC"`
	ExpiredC  int  `json:"expiredC"`
	AdjustedC int  `json:"adjustedC"`
	BalanceC  int  `json:"balanceC"`
	PendingC  int  `json:"pendingC"`
	// AvailableC is what a new request may use: the ledger balance, the accruals
	// still to come, minus pending requests (a later year: the projection).
	AvailableC int `json:"availableC"`
}

// ledgerParts sums a year's ledger rows by what they mean on a card.
func ledgerParts(db DB, empID int64, typ string, year int, today string) (a avail) {
	rows, err := db.Query(`SELECT kind,effective,amount_c FROM leave_ledger WHERE employee_id=? AND type_code=? AND leave_year=?`, empID, typ, year)
	if err != nil {
		return
	}
	defer rows.Close()
	for rows.Next() {
		var kind, eff string
		var c int
		if rows.Scan(&kind, &eff, &c) != nil {
			continue
		}
		a.BalanceC += c
		switch kind {
		case "grant", "accrual", "opening":
			a.GrantedC += c
		case "carry_over":
			a.CarriedC += c
		case "taken", "reversal":
			if eff <= today {
				a.TakenC -= c
			} else {
				a.PlannedC -= c
			}
		case "expired", "carry_expired":
			a.ExpiredC -= c
		case "adjustment":
			a.AdjustedC += c
		}
	}
	return
}

// pendingAmount is what pending requests of a type use in a leave year.
func pendingAmount(db DB, e *leaveEmployee, typ string, year int, exclude int64) int {
	rows, err := db.Query(`SELECT start_date,end_date,half_start,half_end,amount_c FROM leave_requests WHERE employee_id=? AND kind=? AND status='pending' AND id<>? AND substr(start_date,1,4)<=? AND substr(end_date,1,4)>=?`,
		e.ID, typ, exclude, fmt.Sprintf("%04d", year), fmt.Sprintf("%04d", year))
	if err != nil {
		return 0
	}
	type pr struct {
		from, to string
		hs, he   bool
		amount   int
	}
	var list []pr
	for rows.Next() {
		var p pr
		var hs, he int
		if rows.Scan(&p.from, &p.to, &hs, &he, &p.amount) == nil {
			p.hs, p.he = hs == 1, he == 1
			list = append(list, p)
		}
	}
	rows.Close()
	total := 0
	for _, p := range list {
		if p.from[:4] == p.to[:4] {
			total += p.amount
			continue
		}
		from, to := p.from, p.to
		if from[:4] != fmt.Sprint(year) {
			from, p.hs = fmt.Sprintf("%04d-01-01", year), false
		}
		if to[:4] != fmt.Sprint(year) {
			to, p.he = fmt.Sprintf("%04d-12-31", year), false
		}
		days, _, _ := workingDays(db, e, from, to, p.hs, p.he)
		total += sumParts(days)
	}
	return total
}

// availableFor is the balance of a type in a leave year. For the current or an
// earlier year it is the ledger's sum plus, for monthly policies, the accruals
// still to come up to the given day, minus pending requests. For a later year
// (whose grant is not posted yet) it is the projected entitlement plus the
// projected carry-over plus the rows already there minus pending requests.
// exclude leaves one request out (the one being edited).
func availableFor(db DB, e *leaveEmployee, typ string, year int, today, through string, exclude int64) (avail, error) {
	p, err := policyFor(db, typ, e.Country)
	if err != nil {
		return avail{}, err
	}
	todayYear := 0
	fmt.Sscanf(today[:4], "%d", &todayYear)
	a := ledgerParts(db, e.ID, typ, year, today)
	a.Year = year
	a.PendingC = pendingAmount(db, e, typ, year, exclude)
	// A year whose grant is not posted yet (a later year, or the new year before
	// roll-forward has reached it) is a projection.
	posted := count(db, `SELECT COUNT(*) FROM leave_ledger WHERE employee_id=? AND type_code=? AND leave_year=? AND kind IN ('grant','accrual','opening')`, e.ID, typ, year) > 0
	if posted || p.Method == "none" || year < todayYear {
		a.AvailableC = a.BalanceC - a.PendingC
		if p.Method == "monthly" {
			accrued := count(db, `SELECT COALESCE(SUM(amount_c),0) FROM leave_ledger WHERE employee_id=? AND type_code=? AND leave_year=? AND kind='accrual'`, e.ID, typ, year)
			m := 12
			if through != "" && through[:4] == fmt.Sprint(year) {
				fmt.Sscanf(through[5:7], "%d", &m)
			}
			if rest := accruedThrough(entitlementC(e, p, year), m) - accrued; rest > 0 && posted {
				a.AvailableC += rest
			}
		}
		return a, nil
	}
	a.Projected = true
	carry := 0
	if year-1 <= todayYear && p.CarryCapC > 0 {
		prev, err := availableFor(db, e, typ, year-1, today, fmt.Sprintf("%04d-12-31", year-1), 0)
		if err != nil {
			return a, err
		}
		carry = min(max(0, prev.AvailableC), p.CarryCapC)
	}
	a.GrantedC = entitlementC(e, p, year)
	a.CarriedC = carry
	a.AvailableC = a.GrantedC + carry + a.BalanceC - a.PendingC
	return a, nil
}

type leaveInput struct {
	EmployeeID int64  `json:"employeeId"`
	Type       string `json:"type"`
	StartDate  string `json:"startDate"`
	EndDate    string `json:"endDate"`
	HalfStart  bool   `json:"halfStart"`
	HalfEnd    bool   `json:"halfEnd"`
	Reason     string `json:"reason"`
	Version    int    `json:"version"`
	// GradePercent is how much of each day a sick leave covers; 0 reads as 100.
	GradePercent int `json:"gradePercent"`
}

type yearUse struct {
	Year       int  `json:"year"`
	AmountC    int  `json:"amountC"`
	AvailableC int  `json:"availableC"`
	AfterC     int  `json:"afterC"`
	Projected  bool `json:"projected"`
}

type awayRow struct {
	Name      string `json:"name"`
	Type      string `json:"type"`
	StartDate string `json:"startDate"`
	EndDate   string `json:"endDate"`
	Status    string `json:"status"`
	Open      bool   `json:"open"`
}

type leaveCheck struct {
	Fields           map[string]string `json:"fields"`
	AmountC          int               `json:"amountC"`
	Days             int               `json:"days"`
	WorkingDays      []workDay         `json:"workingDays"`
	Holidays         []holidayHit      `json:"holidays"`
	Years            []yearUse         `json:"years"`
	Projected        bool              `json:"projected"`
	Teammates        []awayRow         `json:"teammates"`
	CoverageDays     []string          `json:"coverageDays"`
	Approvers        []string          `json:"approvers"`
	NeedsCertificate bool              `json:"needsCertificate"`
	WorkDays         string            `json:"workDays"`
	Chain            string            `json:"chain"`
	Status           string            `json:"status"`
	SelfCert         *selfCertCount    `json:"selfCert,omitempty"`
	// Open is sick leave without a last day; the dates are the ones that are stored (an
	// open spell ends today until roll-forward moves it).
	Open         bool   `json:"open"`
	GradePercent int    `json:"gradePercent"`
	StartDate    string `json:"startDate"`
	EndDate      string `json:"endDate"`
	policy       *leavePolicy
}

// selfCertCount is the self-certification count of a sick request: the spells in the
// last twelve months (not counting this one) against what the policy allows without a
// certificate.
type selfCertCount struct {
	Spells    int `json:"spells"`
	MaxSpells int `json:"maxSpells"`
	MaxDays   int `json:"maxDays"`
}

// checkLeave applies every rule of plan 3.2 to an input. It is used by the
// preview and by create and edit; fields is empty when the request may be made.
func (q *req) checkLeave(db DB, e *leaveEmployee, in leaveInput, today string, exclude int64) (*leaveCheck, error) {
	c := &leaveCheck{Fields: map[string]string{}, WorkingDays: []workDay{}, Holidays: []holidayHit{}, Years: []yearUse{}, Teammates: []awayRow{}, CoverageDays: []string{}, Approvers: []string{}, WorkDays: e.WorkDays}
	f := c.Fields
	if !oneOf(in.Type, typeCodes(db)) {
		f["type"] = q.say("Choose a kind of leave.", "Velg type fravær.")
		return c, nil
	}
	p, err := policyFor(db, in.Type, e.Country)
	if err != nil {
		return nil, err
	}
	c.policy, c.Chain = p, p.Chain
	c.Status = "pending"
	if p.Chain == "none" {
		c.Status = "approved"
	}
	in.Reason = strings.TrimSpace(in.Reason)
	if len([]rune(in.Reason)) > 500 {
		f["reason"] = q.say("The reason can be at most 500 characters.", "Begrunnelsen kan være på høyst 500 tegn.")
	}
	if in.Type == "unpaid" && in.Reason == "" {
		f["reason"] = q.say("Give a reason for unpaid leave.", "Oppgi en begrunnelse for ulønnet permisjon.")
	}
	if in.GradePercent == 0 {
		in.GradePercent = 100
	}
	if exclude == 0 {
		c.Open = in.openInput(today)
	}
	c.GradePercent, c.StartDate, c.EndDate = in.GradePercent, in.StartDate, in.EndDate
	if in.GradePercent != 100 && in.Type != "sick" {
		f["gradePercent"] = q.say("Only sick leave can be graded.", "Bare sykefravær kan graderes.")
	} else if in.GradePercent < 20 || in.GradePercent > 100 {
		f["gradePercent"] = q.say("The grade must be between 20 and 100 percent.", "Graden må være mellom 20 og 100 prosent.")
	}
	start, ok1 := parseDate(in.StartDate)
	end, ok2 := parseDate(in.EndDate)
	if !ok1 {
		f["startDate"] = q.say("Enter the first day as YYYY-MM-DD.", "Skriv første dag som ÅÅÅÅ-MM-DD.")
	}
	if !ok2 {
		f["endDate"] = q.say("Enter the last day as YYYY-MM-DD.", "Skriv siste dag som ÅÅÅÅ-MM-DD.")
	}
	if !ok1 || !ok2 {
		return c, nil
	}
	todayT, _ := parseDate(today)
	switch {
	case end.Before(start):
		f["endDate"] = q.say("The last day cannot be before the first day.", "Siste dag kan ikke være før første dag.")
	case in.StartDate < e.HireDate:
		f["startDate"] = q.say(fmt.Sprintf("The employment starts on %s; leave cannot start before that.", e.HireDate), fmt.Sprintf("Ansettelsen starter %s; fravær kan ikke starte før det.", dayNB(e.HireDate)))
	case e.TerminationDate != "" && in.EndDate > e.TerminationDate:
		f["endDate"] = q.say(fmt.Sprintf("The last day of the employment is %s; leave cannot go past it.", e.TerminationDate), fmt.Sprintf("Siste arbeidsdag er %s; fravær kan ikke vare lenger enn det.", dayNB(e.TerminationDate)))
	case start.Before(todayT.AddDate(0, 0, -30)):
		f["startDate"] = q.say("Leave cannot start more than 30 days in the past.", "Fravær kan ikke starte mer enn 30 dager tilbake i tid.")
	case end.After(todayT.AddDate(0, 0, 400)):
		f["endDate"] = q.say("Leave cannot be requested more than 400 days ahead.", "Fravær kan ikke søkes mer enn 400 dager frem i tid.")
	case c.Open && start.After(todayT):
		f["startDate"] = q.say("An absence without a last day must have started.", "Et fravær uten siste dag må ha startet.")
	case in.Type == "sick" && start.After(todayT.AddDate(0, 0, 1)):
		f["startDate"] = q.say("Sick leave cannot start later than tomorrow.", "Sykefravær kan ikke starte senere enn i morgen.")
	}
	if !p.HalfDays && (in.HalfStart || in.HalfEnd) {
		if in.HalfStart {
			f["halfStart"] = q.say("This kind of leave cannot be taken in half days.", "Denne typen fravær kan ikke tas som halve dager.")
		} else {
			f["halfEnd"] = q.say("This kind of leave cannot be taken in half days.", "Denne typen fravær kan ikke tas som halve dager.")
		}
	}
	if len(f) > 0 {
		return c, nil
	}
	days, hols, err := workingDays(db, e, in.StartDate, in.EndDate, in.HalfStart, in.HalfEnd)
	if err != nil {
		return nil, err
	}
	days = graded(days, in.GradePercent)
	c.WorkingDays, c.Holidays = days, hols
	if days == nil {
		c.WorkingDays = []workDay{}
	}
	if hols == nil {
		c.Holidays = []holidayHit{}
	}
	c.AmountC = sumParts(days)
	c.Days = wholeDays(c.AmountC)
	if len(days) == 0 && !c.Open {
		f["endDate"] = q.say("The period has no working days.", "Perioden har ingen arbeidsdager.")
		return c, nil
	}
	if n := count(db, `SELECT COUNT(*) FROM leave_requests WHERE employee_id=? AND status IN ('pending','approved') AND start_date<=? AND end_date>=? AND id<>?`, e.ID, in.EndDate, in.StartDate, exclude); n > 0 {
		f["startDate"] = q.say("These dates overlap another leave request.", "Disse datoene overlapper en annen fraværssøknad.")
	}
	if p.MinNoticeDays > 0 && start.Before(todayT.AddDate(0, 0, p.MinNoticeDays)) {
		f["startDate"] = q.say(fmt.Sprintf("This kind of leave needs %d days notice.", p.MinNoticeDays), fmt.Sprintf("Denne typen fravær krever %d dagers varsel.", p.MinNoticeDays))
	}
	if p.MaxDays > 0 && c.AmountC > p.MaxDays*100 {
		f["endDate"] = q.say(fmt.Sprintf("A request can cover at most %d days.", p.MaxDays), fmt.Sprintf("En søknad kan dekke høyst %d dager.", p.MaxDays))
	}
	if typeHasBalance(db, in.Type) {
		years := byYear(days)
		for _, y := range sortedYears(years) {
			a, err := availableFor(db, e, in.Type, y, today, fmt.Sprintf("%04d-12-31", y), exclude)
			if err != nil {
				return nil, err
			}
			use := yearUse{Year: y, AmountC: years[y], AvailableC: a.AvailableC, AfterC: a.AvailableC - years[y], Projected: a.Projected}
			c.Years = append(c.Years, use)
			c.Projected = c.Projected || a.Projected
			if use.AfterC < -p.NegativeLimitC {
				f["endDate"] = q.say(fmt.Sprintf("This needs %s days but only %s remain in %d.", fmtDays(use.AmountC), fmtDays(max(0, use.AvailableC)), y),
					fmt.Sprintf("Dette trenger %s dager, men bare %s er igjen i %d.", fmtDaysNB(use.AmountC), fmtDaysNB(max(0, use.AvailableC)), y))
			}
		}
	}
	if in.Type == "sick" {
		calendar := int(end.Sub(start).Hours()/24) + 1
		spells := sickSpells(db, e.ID, today, exclude)
		c.NeedsCertificate = (p.SelfcertMaxDays > 0 && calendar > p.SelfcertMaxDays) || (p.SelfcertMaxSpells > 0 && spells+1 > p.SelfcertMaxSpells)
		c.SelfCert = &selfCertCount{Spells: spells, MaxSpells: p.SelfcertMaxSpells, MaxDays: p.SelfcertMaxDays}
	}
	if err := q.previewFacts(db, e, in, c); err != nil {
		return nil, err
	}
	return c, nil
}

func sortedYears(m map[int]int) []int {
	var ys []int
	for y := range m {
		ys = append(ys, y)
	}
	for i := range ys {
		for j := i + 1; j < len(ys); j++ {
			if ys[j] < ys[i] {
				ys[i], ys[j] = ys[j], ys[i]
			}
		}
	}
	return ys
}

// previewFacts adds what the preview shows without refusing: teammates away,
// departments under their coverage rule and who will approve.
func (q *req) previewFacts(db DB, e *leaveEmployee, in leaveInput, c *leaveCheck) error {
	if e.ManagerID != 0 {
		rows, err := db.Query(`SELECT e.first_name||' '||e.last_name,r.kind,r.start_date,r.end_date,r.status,COALESCE(t.private,0),r.is_open
			FROM leave_requests r JOIN employees e ON e.id=r.employee_id LEFT JOIN leave_types t ON t.code=r.kind
			WHERE e.manager_id=? AND e.id<>? AND r.status IN ('pending','approved') AND r.start_date<=? AND (r.end_date>=? OR r.is_open=1) ORDER BY r.start_date,r.id LIMIT 10`,
			e.ManagerID, e.ID, in.EndDate, in.StartDate)
		if err != nil {
			return err
		}
		for rows.Next() {
			var a awayRow
			var private int
			if err := rows.Scan(&a.Name, &a.Type, &a.StartDate, &a.EndDate, &a.Status, &private, &a.Open); err != nil {
				rows.Close()
				return err
			}
			if private == 1 {
				a.Type = ""
			}
			c.Teammates = append(c.Teammates, a)
		}
		rows.Close()
	}
	var coverage int
	_ = db.QueryRow(`SELECT min_coverage_percent FROM departments WHERE id=?`, e.DepartmentID).Scan(&coverage)
	heads := count(db, `SELECT COUNT(*) FROM employees WHERE department_id=? AND status<>'terminated'`, e.DepartmentID)
	if heads > 0 {
		away := map[string]int{}
		rows, err := db.Query(`SELECT day,COUNT(DISTINCT employee_id) FROM leave_days WHERE department_id=? AND day>=? AND day<=? AND employee_id<>? GROUP BY day`, e.DepartmentID, in.StartDate, in.EndDate, e.ID)
		if err != nil {
			return err
		}
		for rows.Next() {
			var d string
			var n int
			if err := rows.Scan(&d, &n); err != nil {
				rows.Close()
				return err
			}
			away[d] = n
		}
		rows.Close()
		for _, d := range c.WorkingDays {
			if present := heads - away[d.Day] - 1; present*100 < heads*coverage && len(c.CoverageDays) < 10 {
				c.CoverageDays = append(c.CoverageDays, d.Day)
			}
		}
	}
	name := func(id int64) string {
		return lookupName(db, `SELECT first_name||' '||last_name FROM employees WHERE id=?`, id)
	}
	// The same chain the request will get (buildChain), so the preview never lies.
	for _, st := range buildChain(db, e, c.policy, c.AmountC, in.StartDate, q.today()) {
		for _, a := range st.approvers {
			c.Approvers = append(c.Approvers, name(a.id))
		}
	}
	return nil
}

func metaSetting(db DB, key string) string {
	var v string
	_ = db.QueryRow(`SELECT value FROM settings WHERE key=?`, key).Scan(&v)
	return v
}
