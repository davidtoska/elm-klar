package main

import (
	"database/sql"
	"errors"
	"fmt"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// The pay round (S22, plan 3.2): draft -> submitted -> approved -> applied, or submitted ->
// rejected, which the next edit or submit brings back. Every active employee has a line;
// a manager fills the lines of the people below, the holders of reports.compensation see
// and fill every sheet, and nobody fills their own line.

type meritTotal struct {
	Currency string `json:"currency"`
	Current  int    `json:"current"`
	Used     int    `json:"used"`
	Budget   int    `json:"budget"`
	Left     int    `json:"left"`
}

type meritRound struct {
	ID        int64          `json:"id"`
	Name      string         `json:"name"`
	Effective string         `json:"effectiveDate"`
	BudgetBp  int            `json:"budgetBp"`
	Status    string         `json:"status"`
	Version   int            `json:"version"`
	CreatedBy string         `json:"createdByName"`
	People    int            `json:"people"`
	Changed   int            `json:"changed"`
	Totals    []meritTotal   `json:"totals"`
	Steps     []approvalStep `json:"steps"`
	Flow      string         `json:"flow"`
	CanEdit   bool           `json:"canEdit"`
	CanSubmit bool           `json:"canSubmit"`
	CanDecide bool           `json:"canDecide"`
	CanApply  bool           `json:"canApply"`

	all bool // the viewer sees every sheet
}

type meritSheet struct {
	ID      int64  `json:"id"`
	Name    string `json:"name"`
	People  int    `json:"people"`
	Changed int    `json:"changed"`
}

type meritLine struct {
	EmployeeID int64  `json:"employeeId"`
	Name       string `json:"name"`
	Title      string `json:"title"`
	Currency   string `json:"currency"`
	Current    int    `json:"currentMinor"`
	Proposed   int    `json:"proposedMinor"`
	Rating     int    `json:"rating"`
	Suggested  *int   `json:"suggestedBp"`
	MidMinor   int    `json:"midMinor"`
	Note       string `json:"note"`
	Version    int    `json:"version"`
	CanEdit    bool   `json:"canEdit"`
}

// belowOf is a condition on merit_lines l: everyone, or the people below the viewer.
func belowOf(all bool, viewer int64) string {
	if all {
		return "1=1"
	}
	return fmt.Sprintf(`l.employee_id IN (WITH RECURSIVE down(id) AS (SELECT id FROM employees WHERE manager_id=%d UNION SELECT e.id FROM employees e JOIN down ON e.manager_id=down.id) SELECT id FROM down WHERE id<>%d)`, viewer, viewer)
}

const meritCanRun = "compensation.change"

func (u *User) runsRounds() bool { return u.can("reports.compensation") && u.can(meritCanRun) }

// meritRoundFor is a round with the totals of the lines the viewer may see. With no such
// line, and no seat among the approvers, the round does not exist for them.
func (s *Server) meritRoundFor(q *req, db DB, id int64) (*meritRound, error) {
	r := &meritRound{}
	err := db.QueryRow(`SELECT r.id,r.name,r.effective_date,r.budget_bp,r.status,r.version,COALESCE(e.first_name||' '||e.last_name,'') FROM merit_rounds r LEFT JOIN employees e ON e.id=r.created_by WHERE r.id=?`, id).
		Scan(&r.ID, &r.Name, &r.Effective, &r.BudgetBp, &r.Status, &r.Version, &r.CreatedBy)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, notFound("The pay round")
	}
	if err != nil {
		return nil, err
	}
	if r.Steps, err = flowSteps(db, "merit", id); err != nil {
		return nil, err
	}
	r.all = q.user.can("reports.compensation")
	for _, st := range r.Steps {
		for _, a := range st.Approvers {
			r.all = r.all || a.EmployeeID == q.user.EmployeeID
		}
	}
	rows, err := db.Query(`SELECT l.currency,COUNT(*),SUM(l.proposed_minor<>l.current_minor),SUM(l.current_minor),SUM(l.proposed_minor-l.current_minor) FROM merit_lines l WHERE l.round_id=? AND `+belowOf(r.all, q.user.EmployeeID)+` GROUP BY l.currency ORDER BY COUNT(*) DESC,l.currency`, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	r.Totals = []meritTotal{}
	for rows.Next() {
		var t meritTotal
		var people, changed int
		if err := rows.Scan(&t.Currency, &people, &changed, &t.Current, &t.Used); err != nil {
			return nil, err
		}
		t.Budget = t.Current * r.BudgetBp / 10000
		t.Left = t.Budget - t.Used
		r.People, r.Changed = r.People+people, r.Changed+changed
		r.Totals = append(r.Totals, t)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	rows.Close()
	if r.People == 0 {
		return nil, notFound("The pay round")
	}
	var current int
	r.Flow, current = flowStatus(r.Steps)
	open := r.Status == "draft" || r.Status == "rejected"
	r.CanEdit = open
	r.CanSubmit = open && q.user.runsRounds()
	r.CanDecide = r.Status == "submitted" && current >= 0 && myPendingSeat(&r.Steps[current], q.user.EmployeeID) != nil
	r.CanApply = r.Status == "approved" && q.user.runsRounds()
	return r, nil
}

func (s *Server) listRounds(q *req, db DB) (any, error) {
	if !q.user.can("reports.compensation") && !q.user.can("employment.propose") {
		return nil, forbidden()
	}
	rows, err := db.Query(`SELECT id FROM merit_rounds ORDER BY effective_date DESC,id DESC LIMIT 50`)
	if err != nil {
		return nil, err
	}
	var ids []int64
	for rows.Next() {
		var id int64
		if err := rows.Scan(&id); err != nil {
			rows.Close()
			return nil, err
		}
		ids = append(ids, id)
	}
	rows.Close()
	items := []*meritRound{}
	for _, id := range ids {
		r, err := s.meritRoundFor(q, db, id)
		var problem *apiErr
		if errors.As(err, &problem) && problem.Status == 404 {
			continue
		}
		if err != nil {
			return nil, err
		}
		items = append(items, r)
	}
	return map[string]any{"items": items, "canCreate": q.user.runsRounds()}, nil
}

type roundInput struct {
	Name          string  `json:"name"`
	EffectiveDate string  `json:"effectiveDate"`
	BudgetPercent float64 `json:"budgetPercent"`
}

func (s *Server) createRound(q *req, db DB) (any, error) {
	if !q.user.runsRounds() {
		return nil, forbidden()
	}
	var in roundInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	in.Name = strings.TrimSpace(in.Name)
	f := map[string]string{}
	if n := len([]rune(in.Name)); n < 1 || n > 80 {
		f["name"] = q.say("The name is 1 to 80 characters.", "Navnet er 1 til 80 tegn.")
	}
	if _, ok := parseDate(in.EffectiveDate); !ok || in.EffectiveDate <= q.today() {
		f["effectiveDate"] = q.say("Choose a day after today.", "Velg en dag etter i dag.")
	}
	if in.BudgetPercent < 0 || in.BudgetPercent > 20 {
		f["budgetPercent"] = q.say("The budget is 0 to 20 percent.", "Rammen er 0 til 20 prosent.")
	}
	if len(f) > 0 {
		return nil, fieldErrors(f)
	}
	if count(db, `SELECT COUNT(*) FROM merit_rounds WHERE status<>'applied'`) > 0 {
		return nil, httpErr(409, "roundOpen", q.say("Another pay round is open. Apply it first.", "Et annet lønnsoppgjør er åpent. Gjennomfør det først."))
	}
	id, err := makeRound(db, in.Name, in.EffectiveDate, int(in.BudgetPercent*100+0.5), q.user.EmployeeID, s.stamp())
	if err != nil {
		return nil, err
	}
	if err := q.audit(db, "create", "payround", id, "Opened the pay round "+in.Name); err != nil {
		return nil, err
	}
	r, err := s.meritRoundFor(q, db, id)
	if err != nil {
		return nil, err
	}
	return created{r}, nil
}

// makeRound stores a round with a line for every active employee. The rating is the final
// one of the last closed review cycle; the suggestion is the guide's for that rating and
// the place in the band (under 90 %, 90 to 110 %, over 110 % of the midpoint).
func makeRound(db DB, name, day string, budgetBp int, by int64, now string) (int64, error) {
	res, err := db.Exec(`INSERT INTO merit_rounds(name,effective_date,budget_bp,created_by,created_at) VALUES(?,?,?,?,?)`, name, day, budgetBp, by, now)
	if err != nil {
		return 0, err
	}
	id, _ := res.LastInsertId()
	_, err = db.Exec(`INSERT INTO merit_lines(round_id,employee_id,department_id,manager_id,current_minor,currency,proposed_minor,rating,suggested_bp)
		SELECT ?1,x.id,x.department_id,x.manager_id,x.salary_minor,x.currency,x.salary_minor,x.rating,g.suggested_bp FROM (
			SELECT e.id,e.department_id,e.manager_id,e.salary_minor,e.currency,COALESCE(rr.final,0) AS rating,
				CASE WHEN COALESCE(b.mid_minor,0)=0 THEN 'mid' WHEN e.salary_minor*100<b.mid_minor*90 THEN 'low' WHEN e.salary_minor*100>b.mid_minor*110 THEN 'high' ELSE 'mid' END AS place
			FROM employees e
			LEFT JOIN `+allBands+` b ON b.job_family=e.job_family AND b.level=e.level AND b.currency=e.currency
			LEFT JOIN review_results rr ON rr.employee_id=e.id AND rr.cycle_id=(SELECT id FROM review_cycles WHERE status='closed' ORDER BY period_to DESC,id DESC LIMIT 1)
			WHERE e.status<>'terminated' AND e.salary_minor>0 AND e.hire_date<=?2) x
		LEFT JOIN merit_guide g ON g.rating=x.rating AND g.ratio_band=x.place`, id, day)
	return id, err
}

const meritLineSelect = `SELECT l.employee_id,e.first_name||' '||e.last_name,e.title,l.currency,l.current_minor,l.proposed_minor,l.rating,l.suggested_bp,COALESCE(b.mid_minor,0),l.note,l.version
	FROM merit_lines l JOIN employees e ON e.id=l.employee_id LEFT JOIN ` + allBands + ` b ON b.job_family=e.job_family AND b.level=e.level AND b.currency=e.currency`

func (s *Server) meritLines(q *req, db DB, r *meritRound, where string, args ...any) ([]meritLine, error) {
	rows, err := db.Query(meritLineSelect+` WHERE l.round_id=? AND `+belowOf(r.all, q.user.EmployeeID)+` AND `+where+` ORDER BY `+byPerson+`,e.id`, append([]any{r.ID}, args...)...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []meritLine{}
	for rows.Next() {
		var l meritLine
		var suggested sql.NullInt64
		if err := rows.Scan(&l.EmployeeID, &l.Name, &l.Title, &l.Currency, &l.Current, &l.Proposed, &l.Rating, &suggested, &l.MidMinor, &l.Note, &l.Version); err != nil {
			return nil, err
		}
		if suggested.Valid {
			n := int(suggested.Int64)
			l.Suggested = &n
		}
		l.CanEdit = r.CanEdit && l.EmployeeID != q.user.EmployeeID
		out = append(out, l)
	}
	return out, rows.Err()
}

// getRound is one round with one sheet: the department asked for, else the first the
// viewer has people in. A sheet without a line for the viewer is 404.
func (s *Server) getRound(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	r, err := s.meritRoundFor(q, db, id)
	if err != nil {
		return nil, err
	}
	rows, err := db.Query(`SELECT d.id,d.name,COUNT(*),SUM(l.proposed_minor<>l.current_minor) FROM merit_lines l JOIN departments d ON d.id=l.department_id WHERE l.round_id=? AND `+belowOf(r.all, q.user.EmployeeID)+` GROUP BY d.id ORDER BY d.name COLLATE NOCASE,d.id`, id)
	if err != nil {
		return nil, err
	}
	sheets := []meritSheet{}
	for rows.Next() {
		var sh meritSheet
		if err := rows.Scan(&sh.ID, &sh.Name, &sh.People, &sh.Changed); err != nil {
			rows.Close()
			return nil, err
		}
		sheets = append(sheets, sh)
	}
	rows.Close()
	department := sheets[0].ID
	if q.param("department") != "" {
		department = int64(q.intParam("department", 0))
		found := false
		for _, sh := range sheets {
			found = found || sh.ID == department
		}
		if !found {
			return nil, notFound("The sheet")
		}
	}
	lines, err := s.meritLines(q, db, r, `l.department_id=?`, department)
	if err != nil {
		return nil, err
	}
	for _, l := range lines {
		writeAccessLog(db, q.user.EmployeeID, l.EmployeeID, "compensation", q.today())
	}
	return map[string]any{"round": r, "sheets": sheets, "department": department, "lines": lines}, nil
}

type meritLinesInput struct {
	Rows []struct {
		EmployeeID int64  `json:"employeeId"`
		Proposed   int    `json:"proposedMinor"`
		Note       string `json:"note"`
		Version    int    `json:"version"`
	} `json:"rows"`
}

// putLines saves the changed lines of a sheet, all or none.
func (s *Server) putLines(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	var in meritLinesInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	r, err := s.meritRoundFor(q, db, id)
	if err != nil {
		return nil, err
	}
	if !r.CanEdit {
		return nil, httpErr(409, "roundClosed", q.say("The pay round is sent for approval and can no longer be changed.", "Lønnsoppgjøret er sendt til godkjenning og kan ikke endres."))
	}
	if len(in.Rows) == 0 || len(in.Rows) > 500 {
		return nil, fieldErrors(map[string]string{"rows": q.say("Send 1 to 500 lines.", "Send 1 til 500 linjer.")})
	}
	f, stale := map[string]string{}, map[string]string{}
	names, current := []string{}, []meritLine{}
	for i, row := range in.Rows {
		found, err := s.meritLines(q, db, r, `l.employee_id=?`, row.EmployeeID)
		if err != nil {
			return nil, err
		}
		if len(found) == 0 {
			return nil, notFound("The line")
		}
		l := found[0]
		names = append(names, l.Name)
		at := func(field string) string { return fmt.Sprintf("rows.%d.%s", i, field) }
		switch {
		case !l.CanEdit:
			return nil, httpErr(403, "ownLine", q.say("You cannot set your own pay.", "Du kan ikke fastsette din egen lønn."))
		case row.Proposed < l.Current:
			f[at("proposedMinor")] = q.say("The new pay cannot be below the current one.", "Den nye lønnen kan ikke være lavere enn dagens.")
		case row.Proposed > l.Current*2:
			f[at("proposedMinor")] = q.say("The new pay is more than twice the current one.", "Den nye lønnen er mer enn det dobbelte av dagens.")
		}
		if len([]rune(row.Note)) > 300 {
			f[at("note")] = q.say("The note can be at most 300 characters.", "Merknaden kan være på høyst 300 tegn.")
		}
		if row.Version != l.Version {
			stale[at("proposedMinor")] = q.say("Changed by someone else: now ", "Endret av andre: nå ") + q.amount(l.Proposed, l.Currency)
			stale[at("version")] = fmt.Sprint(l.Version)
			current = append(current, l)
		}
	}
	if len(f) > 0 {
		return nil, fieldErrors(f)
	}
	if len(stale) > 0 {
		e := httpErr(409, "conflict", q.say("Some lines were changed by someone else.", "Noen linjer er endret av andre."))
		e.Fields = stale
		e.Current = map[string]any{"rows": current}
		return nil, e
	}
	// The audit log is read by people who may not see pay: it names the lines, not the amounts.
	changes := []klar.Change{}
	for i, row := range in.Rows {
		changes = append(changes, klar.Change{Field: "line", To: names[i]})
		if _, err := db.Exec(`UPDATE merit_lines SET proposed_minor=?,note=?,version=version+1 WHERE round_id=? AND employee_id=?`, row.Proposed, strings.TrimSpace(row.Note), id, row.EmployeeID); err != nil {
			return nil, err
		}
	}
	if _, err := db.Exec(`UPDATE merit_rounds SET status='draft',version=version+1 WHERE id=?`, id); err != nil {
		return nil, err
	}
	if err := q.auditChanges(db, "update", "payround", id, fmt.Sprintf("Changed %d lines of the pay round %s", len(in.Rows), r.Name), changes...); err != nil {
		return nil, err
	}
	return s.meritRoundFor(q, db, id)
}

// submitRound sends a round for approval when it is inside the budget of every currency
// and every raise that ends outside its band has a note. It reads no body, as applyRound: the client
// sends the version it saw in it, which every step of the round raises (events.go says why).
func (s *Server) submitRound(q *req, db DB) (any, error) {
	r, err := s.roundToRun(q, db)
	if err != nil {
		return nil, err
	}
	if !r.CanSubmit {
		return nil, httpErr(409, "notDraft", q.say("The pay round has already been submitted.", "Lønnsoppgjøret er allerede sendt inn."))
	}
	if r.Changed == 0 {
		return nil, httpErr(422, "nothingToSubmit", q.say("No line has a new salary yet.", "Ingen linjer har ny lønn ennå."))
	}
	over := []string{}
	for _, t := range r.Totals {
		if t.Left < 0 {
			over = append(over, fmt.Sprintf("%s %s %s", q.amount(t.Used, t.Currency), q.say("of", "av"), q.amount(t.Budget, t.Currency)))
		}
	}
	if len(over) > 0 {
		return nil, httpErr(422, "overBudget", q.say("The raises are over the budget: ", "Økningene er over rammen: ")+strings.Join(over, "; ")+".")
	}
	var names sql.NullString
	if err := db.QueryRow(`SELECT GROUP_CONCAT(name,', ') FROM (SELECT e.first_name||' '||e.last_name AS name FROM merit_lines l JOIN employees e ON e.id=l.employee_id
		JOIN `+allBands+` b ON b.job_family=e.job_family AND b.level=e.level AND b.currency=e.currency
		WHERE l.round_id=? AND l.proposed_minor<>l.current_minor AND l.note='' AND (l.proposed_minor<b.min_minor OR l.proposed_minor>b.max_minor) ORDER BY e.last_name,e.id LIMIT 5)`, r.ID).Scan(&names); err != nil {
		return nil, err
	}
	if names.Valid && names.String != "" {
		return nil, httpErr(422, "noteNeeded", q.say("A new salary outside the band needs a note: ", "En ny lønn utenfor lønnsbåndet trenger en merknad: ")+names.String+".")
	}
	if err := clearRequestChain(db, "merit", r.ID); err != nil {
		return nil, err
	}
	plan := []planStep{{label: "People", approvers: []planApprover{{id: settingID(db, "merit_people_approver_id")}}}, {label: "Finance", approvers: []planApprover{{id: settingID(db, "merit_finance_approver_id")}}}}
	for i := range plan {
		if a := plan[i].approvers[0].id; !canAct(db, a, q.user.EmployeeID) {
			plan[i].approvers = holdersOf(db, "reports.compensation", q.user.EmployeeID)
		}
		if len(plan[i].approvers) == 0 {
			return nil, httpErr(409, "noApprover", q.say("There is nobody who can approve the round.", "Det finnes ingen som kan godkjenne runden."))
		}
	}
	first, err := insertChainOf(db, "merit", r.ID, plan, q.today())
	if err != nil {
		return nil, err
	}
	if err := s.moveRound(q, db, r, "submitted", "submit", "Submitted"); err != nil {
		return nil, err
	}
	for _, a := range first {
		if err := notify(db, a, "merit.waiting", map[string]any{"name": r.Name, "by": q.user.Name}, "payround", r.ID, s.stamp()); err != nil {
			return nil, err
		}
	}
	return s.meritRoundFor(q, db, r.ID)
}

func clearRequestChain(db DB, subject string, id int64) error {
	if _, err := db.Exec(`DELETE FROM approval_approvers WHERE step_id IN (SELECT id FROM approval_steps WHERE subject=? AND subject_id=?)`, subject, id); err != nil {
		return err
	}
	_, err := db.Exec(`DELETE FROM approval_steps WHERE subject=? AND subject_id=?`, subject, id)
	return err
}

func (s *Server) moveRound(q *req, db DB, r *meritRound, status, action, verb string) error {
	if _, err := db.Exec(`UPDATE merit_rounds SET status=?,version=version+1 WHERE id=?`, status, r.ID); err != nil {
		return err
	}
	return q.audit(db, action, "payround", r.ID, verb+" the pay round "+r.Name)
}

// roundToRun is the round of the path for somebody who may submit and apply rounds.
func (s *Server) roundToRun(q *req, db DB) (*meritRound, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	r, err := s.meritRoundFor(q, db, id)
	if err != nil {
		return nil, err
	}
	if !q.user.runsRounds() {
		return nil, forbidden()
	}
	return r, nil
}

func (s *Server) decideRound(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	var in decisionInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	r, err := s.meritRoundFor(q, db, id)
	if err != nil {
		return nil, err
	}
	if r.Status != "submitted" {
		return nil, httpErr(409, "notPending", q.say("The pay round is not waiting for approval.", "Lønnsoppgjøret venter ikke på godkjenning."))
	}
	if !r.CanDecide {
		return nil, forbidden()
	}
	comment := strings.TrimSpace(in.Comment)
	if !in.Approve && comment == "" {
		return nil, fieldErrors(map[string]string{"comment": q.say("Say why you are rejecting it.", "Skriv hvorfor du avslår.")})
	}
	if len([]rune(comment)) > 2000 {
		return nil, fieldErrors(map[string]string{"comment": q.say("The comment can be at most 2 000 characters.", "Kommentaren kan være på høyst 2 000 tegn.")})
	}
	decision := "rejected"
	if in.Approve {
		decision = "approved"
	}
	_, current := flowStatus(r.Steps)
	if _, err := db.Exec(`UPDATE approval_approvers SET decision=?,decided_at=?,comment=? WHERE step_id=? AND employee_id=?`, decision, s.stamp(), comment, r.Steps[current].ID, q.user.EmployeeID); err != nil {
		return nil, err
	}
	steps, err := flowSteps(db, "merit", id)
	if err != nil {
		return nil, err
	}
	overall, next := flowStatus(steps)
	params := map[string]any{"name": r.Name, "by": q.user.Name, "reason": comment}
	if overall == "pending" {
		if next > current {
			for _, a := range steps[next].Approvers {
				if err := notify(db, a.EmployeeID, "merit.waiting", params, "payround", id, s.stamp()); err != nil {
					return nil, err
				}
			}
		}
		if err := q.audit(db, "decide", "payround", id, "Decided a step of the pay round "+r.Name); err != nil {
			return nil, err
		}
		return s.meritRoundFor(q, db, id)
	}
	var owner int64
	if err := db.QueryRow(`SELECT created_by FROM merit_rounds WHERE id=?`, id).Scan(&owner); err != nil {
		return nil, err
	}
	if err := notify(db, owner, "merit."+overall, params, "payround", id, s.stamp()); err != nil {
		return nil, err
	}
	if err := s.moveRound(q, db, r, overall, overall, strings.ToUpper(overall[:1])+overall[1:]); err != nil {
		return nil, err
	}
	return s.meritRoundFor(q, db, id)
}

type meritSkip struct {
	Name   string `json:"name"`
	Reason string `json:"reason"`
}

// applyRound makes one pay record per changed line at the round's day, through the same
// function as a change by hand. A person whose record refuses it now (somebody who left, or
// another change on the way) is skipped and named; the others get their raise.
func (s *Server) applyRound(q *req, db DB) (any, error) {
	r, err := s.roundToRun(q, db)
	if err != nil {
		return nil, err
	}
	if !r.CanApply {
		return nil, httpErr(409, "notApproved", q.say("Only an approved pay round can be applied.", "Bare et godkjent lønnsoppgjør kan gjennomføres."))
	}
	lines, err := s.meritLines(q, db, r, `l.proposed_minor<>l.current_minor`)
	if err != nil {
		return nil, err
	}
	applied, skipped := 0, []meritSkip{}
	for _, l := range lines {
		e, err := loadEmployee(db, l.EmployeeID)
		if err != nil {
			return nil, err
		}
		proposed := l.Proposed
		note := l.Note
		if note == "" {
			note = r.Name
		}
		_, err = s.scheduleChange(q, db, e, &changeInput{EffectiveFrom: r.Effective, PayReason: "merit", SalaryMinor: &proposed, OutsideBand: true, Note: note}, false)
		var problem *apiErr
		if errors.As(localized(norwegian(q), err), &problem) {
			skipped = append(skipped, meritSkip{l.Name, problemText(problem)})
			continue
		}
		if err != nil {
			return nil, err
		}
		applied++
	}
	if err := s.moveRound(q, db, r, "applied", "apply", fmt.Sprintf("Applied %d raises of", applied)); err != nil {
		return nil, err
	}
	round, err := s.meritRoundFor(q, db, r.ID)
	if err != nil {
		return nil, err
	}
	return map[string]any{"round": round, "applied": applied, "skipped": skipped}, nil
}
