package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
)

// Proposals (S27, plan 3.2): a manager without employment.change proposes a job or pay
// change for somebody below them, and a new bank account of one's own waits for Payroll.
// Nothing is applied before the last approval; a change then runs scheduleChange in the
// same transaction, so a rule that refuses it undoes the decision as well.

// proposalPayload is what change_requests.payload holds: the input as it was sent and the
// difference as it was that day.
type proposalPayload struct {
	Change      *changeInput `json:"change,omitempty"`
	BankAccount string       `json:"bankAccount,omitempty"`
	Diff        []diffRow    `json:"diff"`
	Currency    string       `json:"currency,omitempty"`
	// Band says where the proposed salary is: inside, outside, or "" when there is no
	// salary in the proposal or no band for the job.
	Band string `json:"band,omitempty"`
}

type changeRequest struct {
	ID            int64          `json:"id"`
	Kind          string         `json:"kind"`
	EmployeeID    int64          `json:"employeeId"`
	EmployeeName  string         `json:"employeeName"`
	Status        string         `json:"status"`
	RequestedBy   int64          `json:"requestedBy"`
	RequestedName string         `json:"requestedByName"`
	CreatedAt     Moment         `json:"createdAt"`
	Version       int            `json:"version"`
	EffectiveFrom string         `json:"effectiveFrom"`
	Reason        string         `json:"reason"`
	Note          string         `json:"note"`
	Diff          []diffRow      `json:"diff"`
	Currency      string         `json:"currency"`
	Band          string         `json:"band"`
	Steps         []approvalStep `json:"steps"`
	Flow          string         `json:"flow"`
	CanDecide     bool           `json:"canDecide"`
	CanCancel     bool           `json:"canCancel"`
	// Problem is why the change cannot be applied as things are now, for the approvers.
	Problem string `json:"problem"`

	payload proposalPayload
}

const changeRequestSelect = `SELECT c.id,c.kind,c.employee_id,e.first_name||' '||e.last_name,c.status,c.requested_by,COALESCE(b.first_name||' '||b.last_name,''),c.created_at,c.version,c.payload
	FROM change_requests c JOIN employees e ON e.id=c.employee_id LEFT JOIN employees b ON b.id=c.requested_by`

func scanChangeRequest(row interface{ Scan(...any) error }) (*changeRequest, error) {
	c := &changeRequest{}
	var raw string
	if err := row.Scan(&c.ID, &c.Kind, &c.EmployeeID, &c.EmployeeName, &c.Status, &c.RequestedBy, &c.RequestedName, &c.CreatedAt, &c.Version, &raw); err != nil {
		return nil, err
	}
	if err := json.Unmarshal([]byte(raw), &c.payload); err != nil {
		return nil, err
	}
	p := c.payload
	c.Diff, c.Currency, c.Band = append([]diffRow{}, p.Diff...), p.Currency, p.Band
	if in := p.Change; in != nil {
		c.EffectiveFrom, c.Note, c.Reason = in.EffectiveFrom, in.Note, in.Reason
		if c.Reason == "" {
			c.Reason = in.PayReason
		}
	}
	return c, nil
}

// changeRequestFor is a request as the signed-in person may see it: the one who made it,
// the approvers, and who may make such a change directly. For everybody else it does not
// exist, also for the person a proposal is about.
func (s *Server) changeRequestFor(q *req, db DB, id int64) (*changeRequest, error) {
	c, err := scanChangeRequest(db.QueryRow(changeRequestSelect+` WHERE c.id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return nil, notFound("The proposal")
	}
	if err != nil {
		return nil, err
	}
	if c.Steps, err = flowSteps(db, c.Kind, id); err != nil {
		return nil, err
	}
	seated := false
	for _, st := range c.Steps {
		for _, a := range st.Approvers {
			seated = seated || a.EmployeeID == q.user.EmployeeID
		}
	}
	direct := q.user.can("employment.change")
	if c.Kind == "bank" {
		direct = q.user.can("personal.viewAll") || q.user.can("compensation.change")
	}
	mine := c.RequestedBy == q.user.EmployeeID
	if !mine && !seated && (!direct || (c.Kind == "change" && c.EmployeeID == q.user.EmployeeID)) {
		return nil, notFound("The proposal")
	}
	var current int
	c.Flow, current = flowStatus(c.Steps)
	pending := c.Status == "pending"
	c.CanDecide = pending && current >= 0 && myPendingSeat(&c.Steps[current], q.user.EmployeeID) != nil
	c.CanCancel = pending && mine
	e, err := loadEmployee(db, c.EmployeeID)
	if err != nil {
		return nil, err
	}
	if c.Kind == "change" {
		if s.groupsFor(db, q.user, e).Compensation == accNone {
			hidePay(c.Diff)
		}
		if pending && !mine {
			if _, err := s.scheduleChange(q, db, e, c.payload.Change, true); err != nil {
				var problem *apiErr
				if !errors.As(localized(norwegian(q), err), &problem) {
					return nil, err
				}
				c.Problem = problemText(problem)
			}
		}
	}
	return c, nil
}

// hidePay removes the pay in force from a difference; the proposed pay stays.
func hidePay(diff []diffRow) {
	for i := range diff {
		if diff[i].Kind == "pay" {
			diff[i].Old = ""
		}
	}
}

// problemText is the one sentence of a problem: the first field's when it has fields.
func problemText(e *apiErr) string {
	for _, k := range []string{"effectiveFrom", "reason", "payReason", "note", "salaryMinor", "managerId", "departmentId", "title", "level"} {
		if v := e.Fields[k]; v != "" {
			return v
		}
	}
	for _, v := range e.Fields {
		return v
	}
	return e.Message
}

// mayPropose: employment.propose, for somebody below the person in the organisation.
func mayPropose(db DB, u *User, e *employeeRecord) bool {
	return u.can("employment.propose") && isAbove(db, u.EmployeeID, e.ID)
}

// planProposal checks a change for somebody who may only propose it. Without sight of the
// pay it says no more than on which side of the band the salary is.
func (s *Server) planProposal(q *req, db DB, e *employeeRecord, in *changeInput) (*changeResult, error) {
	blind := s.groupsFor(db, q.user, e).Compensation == accNone
	confirmed, note := in.OutsideBand, in.Note
	if blind {
		// Answers that would tell the pay in force or the ends of the band.
		in.OutsideBand = true
		if strings.TrimSpace(in.Note) == "" {
			in.Note = "-"
		}
	}
	res, err := s.scheduleChange(q, db, e, in, true)
	in.OutsideBand, in.Note = confirmed, strings.TrimSpace(note)
	if err != nil {
		return nil, err
	}
	if res.Pay != nil && in.SalaryMinor != nil {
		if oneOf("outsideBand", res.Warnings) {
			res.Band = "outside"
		} else if res.Pay.BandID != 0 {
			res.Band = "inside"
		}
		res.Currency = res.Pay.Currency
	}
	if blind {
		res.Pay, res.Warnings = nil, []string{}
		hidePay(res.Diff)
	}
	return res, nil
}

func (s *Server) proposeChange(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	var in changeInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	e, err := loadEmployee(db, id)
	if err != nil {
		return nil, err
	}
	if !mayPropose(db, q.user, e) {
		return nil, forbidden()
	}
	if count(db, `SELECT COUNT(*) FROM change_requests WHERE employee_id=? AND kind='change' AND status='pending'`, id) > 0 {
		return nil, httpErr(409, "proposalPending", q.say("A proposal for this person is already waiting for approval.", "Et forslag for denne personen venter allerede på godkjenning."))
	}
	checked := in
	res, err := s.planProposal(q, db, e, &checked)
	if err != nil {
		return nil, err
	}
	in.Reason, in.Note = checked.Reason, checked.Note
	f := map[string]string{}
	if res.Band == "outside" && !in.OutsideBand {
		f["salaryMinor"] = q.say("The salary is outside the band. Confirm that it should be.", "Lønnen er utenfor lønnsbåndet. Bekreft at den skal være det.")
	}
	if in.hasPay() && in.Note == "" {
		f["note"] = q.say("Say why the pay should change; the approvers read it.", "Skriv hvorfor lønnen bør endres; de som godkjenner, leser det.")
	}
	if len([]rune(in.Note)) > 500 {
		f["note"] = q.say("The note can be at most 500 characters.", "Merknaden kan være på høyst 500 tegn.")
	}
	if len(f) > 0 {
		return nil, fieldErrors(f)
	}
	// The stored difference is the whole one; who reads it decides what is left out.
	full := in
	full.OutsideBand = true
	stored, err := s.scheduleChange(q, db, e, &full, true)
	if err != nil {
		return nil, err
	}
	le, err := loadLeaveEmployee(db, id)
	if err != nil {
		return nil, err
	}
	plan := chainFrom(db, le, managerOf(db, q.user.EmployeeID), "manager_hr", true, q.today())
	plan = withoutPerson(plan, q.user.EmployeeID)
	for i := range plan {
		if len(plan[i].approvers) == 0 {
			plan[i].approvers = holdersOf(db, "employment.change", id, q.user.EmployeeID)
		}
	}
	payload := proposalPayload{Change: &in, Diff: stored.Diff, Currency: e.Currency, Band: res.Band}
	if stored.Pay != nil {
		payload.Currency = stored.Pay.Currency
	}
	rid, err := s.openRequest(q, db, id, "change", payload, plan, "proposal.waiting", e.FirstName+" "+e.LastName)
	if err != nil {
		return nil, err
	}
	if err := q.audit(db, "propose", "change", id, fmt.Sprintf("Proposed a change for %s %s from %s", e.FirstName, e.LastName, in.EffectiveFrom)); err != nil {
		return nil, err
	}
	c, err := s.changeRequestFor(q, db, rid)
	if err != nil {
		return nil, err
	}
	return created{c}, nil
}

// withoutPerson takes a person out of every step: nobody approves what they asked for.
func withoutPerson(plan []planStep, id int64) []planStep {
	for i := range plan {
		kept := []planApprover{}
		for _, a := range plan[i].approvers {
			if a.id != id {
				kept = append(kept, a)
			}
		}
		plan[i].approvers = kept
	}
	return plan
}

// holdersOf are the people at work whose role has a permission, without the ones named.
func holdersOf(db DB, permission string, except ...int64) []planApprover {
	rows, err := db.Query(`SELECT DISTINCT u.employee_id FROM users u JOIN role_permissions p ON p.role=u.role WHERE p.permission=? AND u.active=1 ORDER BY u.employee_id`, permission)
	if err != nil {
		return nil
	}
	var ids []int64
	for rows.Next() {
		var id int64
		if rows.Scan(&id) == nil {
			ids = append(ids, id)
		}
	}
	rows.Close()
	out := []planApprover{}
	for _, id := range ids {
		skip := !canAct(db, id, 0)
		for _, x := range except {
			skip = skip || x == id
		}
		if !skip {
			out = append(out, planApprover{id: id})
		}
	}
	return out
}

// openRequest stores a request with its steps and tells the first approvers.
func (s *Server) openRequest(q *req, db DB, employee int64, kind string, p proposalPayload, plan []planStep, notice, name string) (int64, error) {
	raw, err := json.Marshal(p)
	if err != nil {
		return 0, err
	}
	now := s.stamp()
	res, err := db.Exec(`INSERT INTO change_requests(employee_id,kind,payload,requested_by,created_at) VALUES(?,?,?,?,?)`, employee, kind, string(raw), q.user.EmployeeID, now)
	if err != nil {
		return 0, err
	}
	id, _ := res.LastInsertId()
	first, err := insertChainOf(db, kind, id, plan, q.today())
	if err != nil {
		return 0, err
	}
	for _, a := range first {
		if err := notify(db, a, notice, map[string]any{"name": name, "by": q.user.Name}, "inbox", id, now); err != nil {
			return 0, err
		}
	}
	return id, nil
}

// holdBankAccount keeps a new account of one's own until Payroll has approved it. A newer
// account takes the place of one that waits.
func (s *Server) holdBankAccount(q *req, db DB, e *employeeRecord, account string) error {
	now := s.stamp()
	if _, err := db.Exec(`UPDATE change_requests SET status='cancelled',decided_at=?,version=version+1 WHERE employee_id=? AND kind='bank' AND status='pending'`, now, e.ID); err != nil {
		return err
	}
	seats := []planApprover{}
	contact := settingID(db, "payroll_contact_id")
	if canAct(db, contact, e.ID) {
		seats = append(seats, planApprover{id: contact})
	}
	rows, err := db.Query(`SELECT employee_id FROM users WHERE role=? AND active=1 ORDER BY employee_id`, rolePayroll)
	if err != nil {
		return err
	}
	var ids []int64
	for rows.Next() {
		var id int64
		if err := rows.Scan(&id); err != nil {
			rows.Close()
			return err
		}
		ids = append(ids, id)
	}
	rows.Close()
	for _, id := range ids {
		if id != contact && canAct(db, id, e.ID) {
			seats = append(seats, planApprover{id: id})
		}
	}
	if len(seats) == 0 {
		seats = holdersOf(db, "compensation.change", e.ID)
	}
	name := e.FirstName + " " + e.LastName
	p := proposalPayload{BankAccount: account, Diff: []diffRow{{"bank", "bankAccount", e.BankAccount, account}}}
	if _, err := s.openRequest(q, db, e.ID, "bank", p, []planStep{{label: "Payroll", approvers: seats}}, "bank.waiting", name); err != nil {
		return err
	}
	return q.audit(db, "propose", "change", e.ID, fmt.Sprintf("Sent a new bank account of %s to Payroll", name))
}

func settingID(db DB, key string) int64 {
	var id int64
	_, _ = fmt.Sscan(metaSetting(db, key), &id)
	return id
}

func (s *Server) getChangeRequest(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	return s.changeRequestFor(q, db, id)
}

// pendingRequests lists what waits for one employee, as far as the viewer may see it.
func (s *Server) pendingRequests(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	rows, err := db.Query(`SELECT id FROM change_requests WHERE employee_id=? AND status='pending' ORDER BY id`, id)
	if err != nil {
		return nil, err
	}
	var ids []int64
	for rows.Next() {
		var rid int64
		if err := rows.Scan(&rid); err != nil {
			rows.Close()
			return nil, err
		}
		ids = append(ids, rid)
	}
	rows.Close()
	items := []*changeRequest{}
	for _, rid := range ids {
		c, err := s.changeRequestFor(q, db, rid)
		var problem *apiErr
		if errors.As(err, &problem) && problem.Status == 404 {
			continue
		}
		if err != nil {
			return nil, err
		}
		items = append(items, c)
	}
	return map[string]any{"items": items}, nil
}

func (s *Server) decideChangeRequest(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	var in decisionInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	c, err := s.changeRequestFor(q, db, id)
	if err != nil {
		return nil, err
	}
	if c.Status != "pending" {
		return nil, httpErr(409, "notPending", q.say("This has already been decided.", "Dette er allerede avgjort."))
	}
	if !c.CanDecide {
		for _, st := range c.Steps {
			for _, a := range st.Approvers {
				if a.EmployeeID == q.user.EmployeeID {
					return nil, httpErr(409, "notYourTurn", q.say("This step is not waiting for you.", "Dette trinnet venter ikke på deg."))
				}
			}
		}
		return nil, forbidden()
	}
	comment := strings.TrimSpace(in.Comment)
	if len([]rune(comment)) > 2000 {
		return nil, fieldErrors(map[string]string{"comment": q.say("The comment can be at most 2 000 characters.", "Kommentaren kan være på høyst 2 000 tegn.")})
	}
	if !in.Approve && comment == "" {
		return nil, fieldErrors(map[string]string{"comment": q.say("Say why you are rejecting it.", "Skriv hvorfor du avslår.")})
	}
	decision, status := "rejected", ""
	if in.Approve {
		decision = "approved"
	}
	_, current := flowStatus(c.Steps)
	now := s.stamp()
	if _, err := db.Exec(`UPDATE approval_approvers SET decision=?,decided_at=?,comment=? WHERE step_id=? AND employee_id=?`, decision, now, comment, c.Steps[current].ID, q.user.EmployeeID); err != nil {
		return nil, err
	}
	steps, err := flowSteps(db, c.Kind, id)
	if err != nil {
		return nil, err
	}
	overall, next := flowStatus(steps)
	switch {
	case overall == "rejected":
		status = overall
	case overall == "approved":
		status = overall
		if err := s.applyRequest(q, db, c, now); err != nil {
			return nil, err
		}
	case next > current:
		for _, a := range steps[next].Approvers {
			if err := notify(db, a.EmployeeID, "proposal.waiting", map[string]any{"name": c.EmployeeName, "by": c.RequestedName}, "inbox", id, now); err != nil {
				return nil, err
			}
		}
	}
	if status != "" {
		if _, err := db.Exec(`UPDATE change_requests SET status=?,decided_at=?,version=version+1 WHERE id=?`, status, now, id); err != nil {
			return nil, err
		}
		kind := "proposal."
		if c.Kind == "bank" {
			kind = "bank."
		}
		if err := notify(db, c.RequestedBy, kind+status, map[string]any{"name": c.EmployeeName, "by": q.user.Name, "reason": comment}, "employee", c.EmployeeID, now); err != nil {
			return nil, err
		}
	}
	verb, what := "reject", "Rejected"
	if in.Approve {
		verb, what = "approve", "Approved"
	}
	subject := "the proposed change for "
	if c.Kind == "bank" {
		subject = "the new bank account of "
	}
	if err := q.audit(db, verb, "change", c.EmployeeID, what+" "+subject+c.EmployeeName); err != nil {
		return nil, err
	}
	return s.changeRequestFor(q, db, id)
}

// applyRequest carries out an approved request. A rule that refuses a change now is a 409
// with the rule's own code and sentence, and the transaction with the decision is undone.
func (s *Server) applyRequest(q *req, db DB, c *changeRequest, now string) error {
	e, err := loadEmployee(db, c.EmployeeID)
	if err != nil {
		return err
	}
	if c.Kind == "bank" {
		if _, err := db.Exec(`UPDATE employees SET bank_account=?,version=version+1,updated_at=? WHERE id=?`, c.payload.BankAccount, now, e.ID); err != nil {
			return err
		}
		if err := historyRow(db, q, e.ID, now, "bankAccount", maskID(e.BankAccount), maskID(c.payload.BankAccount)); err != nil {
			return err
		}
		return refreshDetails(db, e.ID, q.today(), now)
	}
	in := *c.payload.Change
	if _, err := s.scheduleChange(q, db, e, &in, false); err != nil {
		var problem *apiErr
		if errors.As(localized(norwegian(q), err), &problem) {
			return httpErr(409, problem.Code, problemText(problem))
		}
		return err
	}
	return q.audit(db, "change", "employee", e.ID, fmt.Sprintf("Approved change for %s %s from %s", e.FirstName, e.LastName, in.EffectiveFrom))
}

func (s *Server) cancelChangeRequest(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	c, err := s.changeRequestFor(q, db, id)
	if err != nil {
		return nil, err
	}
	if c.RequestedBy != q.user.EmployeeID {
		return nil, forbidden()
	}
	if c.Status != "pending" {
		return nil, httpErr(409, "notPending", q.say("This has already been decided.", "Dette er allerede avgjort."))
	}
	if _, err := db.Exec(`UPDATE change_requests SET status='cancelled',decided_at=?,version=version+1 WHERE id=?`, s.stamp(), id); err != nil {
		return nil, err
	}
	if err := q.audit(db, "cancel", "change", c.EmployeeID, "Withdrew a proposal for "+c.EmployeeName); err != nil {
		return nil, err
	}
	return s.changeRequestFor(q, db, id)
}
