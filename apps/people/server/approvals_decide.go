package main

import (
	"database/sql"
	"fmt"
	"strings"
)

// Decisions on leave requests (plan 3.2): decide, revoke one's own decision, decide
// many at once, and comment. Every check comes before the first write, so a refused
// decision (also one row of a bulk decision) leaves nothing behind.

type decisionInput struct {
	Approve bool   `json:"approve"`
	Comment string `json:"comment"`
	Event   int64  `json:"event"` // newestEvent as the client saw it
}

func isApprover(db DB, request, employee int64) bool {
	return count(db, `SELECT COUNT(*) FROM approval_approvers a JOIN approval_steps s ON s.id=a.step_id WHERE s.subject='leave' AND s.subject_id=? AND a.employee_id=?`, request, employee) > 0
}

// loadForDecision finds a request the user may know exists: their own, their
// reports', anyone's with leave.viewAll, one they are an approver of, or any with
// leave.override. Others are 404.
func (s *Server) loadForDecision(q *req, db DB, id int64) (*leaveRequest, error) {
	l, err := s.loadLeave(db, id, q.user)
	if err != nil {
		return nil, err
	}
	if !canSeeLeaveOf(db, q.user, l.EmployeeID) && !isApprover(db, id, q.user.EmployeeID) && !q.user.can("leave.override") {
		return nil, notFound("The leave request")
	}
	return l, nil
}

// myPendingSeat is the row of the current step the user may decide, or nil.
func myPendingSeat(st *approvalStep, employee int64) *approverRow {
	for i := range st.Approvers {
		a := &st.Approvers[i]
		if a.EmployeeID == employee && !a.Override && a.Decision == "pending" {
			return a
		}
	}
	return nil
}

func (s *Server) decideLeave(q *req, db DB, id int64, in decisionInput) error {
	l, err := s.loadForDecision(q, db, id)
	if err != nil {
		return err
	}
	if l.EmployeeID == q.user.EmployeeID {
		return httpErr(403, "ownRequest", q.say("You cannot decide on your own request.", "Du kan ikke avgjøre din egen søknad."))
	}
	if l.Status != "pending" {
		return httpErr(409, "notPending", q.say("This request has already been decided.", "Denne søknaden er allerede avgjort."))
	}
	comment := strings.TrimSpace(in.Comment)
	if len([]rune(comment)) > 2000 {
		return fieldErrors(map[string]string{"comment": q.say("The comment can be at most 2 000 characters.", "Kommentaren kan være på høyst 2 000 tegn.")})
	}
	steps, err := loadSteps(db, id)
	if err != nil {
		return err
	}
	_, cur := flowStatus(steps)
	if cur < 0 {
		return httpErr(409, "notPending", q.say("This request has already been decided.", "Denne søknaden er allerede avgjort."))
	}
	step := &steps[cur]
	seat := myPendingSeat(step, q.user.EmployeeID)
	override := seat == nil && q.user.can("leave.override")
	if seat == nil && !override {
		for _, st := range steps {
			for _, a := range st.Approvers {
				if a.EmployeeID == q.user.EmployeeID && !a.Override {
					if a.Decision != "pending" && st.ID == step.ID {
						return httpErr(409, "alreadyDecided", q.say("You have already decided on this request.", "Du har allerede avgjort denne søknaden."))
					}
					return httpErr(409, "notYourTurn", q.say("This step is not waiting for you yet.", "Dette trinnet venter ikke på deg ennå."))
				}
			}
		}
		return forbidden()
	}
	if !in.Approve && comment == "" {
		return fieldErrors(map[string]string{"comment": q.say("Say why you are rejecting the request.", "Skriv hvorfor du avslår søknaden.")})
	}
	decision := "rejected"
	if in.Approve {
		decision = "approved"
	}
	now := s.stamp()
	if seat != nil {
		_, err = db.Exec(`UPDATE approval_approvers SET decision=?,decided_at=?,comment=? WHERE step_id=? AND employee_id=?`, decision, now, comment, step.ID, q.user.EmployeeID)
	} else {
		var actingFor int64
		for _, a := range step.Approvers {
			if a.Decision == "pending" {
				actingFor = a.EmployeeID
				break
			}
		}
		_, err = db.Exec(`INSERT INTO approval_approvers(step_id,employee_id,decision,decided_at,comment,acting_for,override) VALUES(?,?,?,?,?,?,1)
			ON CONFLICT(step_id,employee_id) DO UPDATE SET decision=excluded.decision,decided_at=excluded.decided_at,comment=excluded.comment,override=1`,
			step.ID, q.user.EmployeeID, decision, now, comment, nullable(actingFor))
	}
	if err != nil {
		return err
	}
	if steps, err = loadSteps(db, id); err != nil {
		return err
	}
	overall, next := flowStatus(steps)
	params := map[string]any{"type": l.Type, "startDate": l.StartDate, "endDate": l.EndDate, "by": q.user.Name}
	switch overall {
	case "rejected":
		if _, err := db.Exec(`UPDATE leave_requests SET status='rejected',decided_by=?,decided_at=?,decision_comment=?,version=version+1,updated_at=? WHERE id=?`, q.user.EmployeeID, now, comment, now, id); err != nil {
			return err
		}
		if err := notify(db, l.EmployeeID, "leave.rejected", params, "leave", id, now); err != nil {
			return err
		}
		return q.audit(db, "reject", "leave", id, fmt.Sprintf("Rejected the %s leave of %s: %s", l.Type, l.EmployeeName, comment))
	case "approved":
		if _, err := db.Exec(`UPDATE leave_requests SET status='approved',decided_by=?,decided_at=?,decision_comment=?,version=version+1,updated_at=? WHERE id=?`, q.user.EmployeeID, now, comment, now, id); err != nil {
			return err
		}
		if err := approveNow(db, id, l, q.user.EmployeeID, now); err != nil {
			return err
		}
		if err := notify(db, l.EmployeeID, "leave.approved", params, "leave", id, now); err != nil {
			return err
		}
		return q.audit(db, "approve", "leave", id, fmt.Sprintf("Approved the %s leave of %s from %s", l.Type, l.EmployeeName, l.StartDate))
	}
	if next != cur {
		for _, a := range steps[next].Approvers {
			if err := notify(db, a.EmployeeID, "leave.waiting", params, "leave", id, now); err != nil {
				return err
			}
		}
	}
	return q.audit(db, "approve", "leave", id, fmt.Sprintf("Approved step %d (%s) of the %s leave of %s", step.Position, step.Label, l.Type, l.EmployeeName))
}

func (s *Server) decisionRoute(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	var in decisionInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	if err := s.decideLeave(q, db, id, in); err != nil {
		return nil, err
	}
	return s.leaveDetail(q, db, id)
}

type bulkInput struct {
	IDs []int64 `json:"ids"`
	// Matching is "every request the list shows for this query, except these": the server
	// applies the filter itself, so the client never gathers ids.
	Matching *bulkMatching `json:"matching"`
	Approve  bool          `json:"approve"`
	Comment  string        `json:"comment"`
	Event    int64         `json:"event"` // the list's, as the client saw it
}

type bulkMatching struct {
	Query  string  `json:"query"`
	Except []int64 `json:"except"`
}

const bulkCap = 1000

// matchingIDs lists the ids behind a query string of the leave list, minus the exceptions.
// More than bulkCap matches is a 422: nothing is decided on a part of the filter.
func (s *Server) matchingIDs(q *req, db DB, m *bulkMatching) ([]int64, error) {
	saved := q.R
	clone := saved.Clone(saved.Context())
	u := *saved.URL
	u.RawQuery = m.Query
	clone.URL = &u
	q.R = clone
	defer func() { q.R = saved }()
	l, err := s.leaveFilter(q, db)
	if err != nil {
		return nil, err
	}
	l.Columns = "r.id"
	var ids []int64
	total, err := q.All(&l, bulkCap, func(rows *sql.Rows) error {
		var id int64
		if err := rows.Scan(&id); err != nil {
			return err
		}
		ids = append(ids, id)
		return nil
	})
	if err != nil {
		return nil, err
	}
	if total > bulkCap {
		return nil, fieldErrors(map[string]string{"matching": q.say(
			fmt.Sprintf("%d requests match; at most %d can be decided at once. Narrow the filter.", total, bulkCap),
			fmt.Sprintf("%d søknader passer; høyst %d kan avgjøres samtidig. Snevre inn filteret.", total, bulkCap))})
	}
	skip := map[int64]bool{}
	for _, id := range m.Except {
		skip[id] = true
	}
	out := ids[:0]
	for _, id := range ids {
		if !skip[id] {
			out = append(out, id)
		}
	}
	return out, nil
}

type bulkResult struct {
	ID   int64  `json:"id"`
	OK   bool   `json:"ok"`
	Code string `json:"code"`
}

// bulkDecision decides many requests; each row answers on its own.
func (s *Server) bulkDecision(q *req, db DB) (any, error) {
	var in bulkInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	if in.Matching != nil {
		if len(in.IDs) > 0 {
			return nil, fieldErrors(map[string]string{"matching": q.say("Send ids or matching, not both.", "Send ids eller matching, ikke begge.")})
		}
		ids, err := s.matchingIDs(q, db, in.Matching)
		if err != nil {
			return nil, err
		}
		in.IDs = ids
	}
	if len(in.IDs) == 0 || len(in.IDs) > bulkCap {
		return nil, fieldErrors(map[string]string{"ids": q.say("Choose between 1 and 1000 requests.", "Velg mellom 1 og 1000 søknader.")})
	}
	results := make([]bulkResult, 0, len(in.IDs))
	done := 0
	for _, id := range in.IDs {
		err := s.decideLeave(q, db, id, decisionInput{Approve: in.Approve, Comment: in.Comment})
		if err == nil {
			results = append(results, bulkResult{id, true, ""})
			done++
			continue
		}
		problem, ok := err.(*apiErr)
		if !ok {
			return nil, err
		}
		results = append(results, bulkResult{id, false, problem.Code})
	}
	return map[string]any{"results": results, "decided": done, "failed": len(results) - done}, nil
}

// revokeSeat finds the user's own decision and the step it sits in.
func revokeSeat(steps []approvalStep, employee int64) (step, row int) {
	for i, st := range steps {
		for j, a := range st.Approvers {
			if a.EmployeeID == employee && a.Decision != "pending" {
				return i, j
			}
		}
	}
	return -1, -1
}

// canRevoke tells whether the user's decision may be taken back: no later step has a
// decision and the first day has not passed.
func canRevoke(steps []approvalStep, employee int64, l *leaveRequest, today string) bool {
	i, _ := revokeSeat(steps, employee)
	if i < 0 || l.Status == "cancelled" || l.StartDate < today {
		return false
	}
	for _, st := range steps[i+1:] {
		for _, a := range st.Approvers {
			if a.Decision != "pending" {
				return false
			}
		}
	}
	return true
}

// revokeDecision reads no body; the client sends the event it saw in it (events.go).
func (s *Server) revokeDecision(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	l, err := s.loadForDecision(q, db, id)
	if err != nil {
		return nil, err
	}
	steps, err := loadSteps(db, id)
	if err != nil {
		return nil, err
	}
	si, ri := revokeSeat(steps, q.user.EmployeeID)
	if si < 0 || l.Status == "cancelled" {
		return nil, httpErr(409, "nothingToRevoke", q.say("You have no decision on this request to take back.", "Du har ingen avgjørelse på denne søknaden å trekke tilbake."))
	}
	if !canRevoke(steps, q.user.EmployeeID, l, s.today()) {
		return nil, httpErr(409, "tooLateToRevoke", q.say("Your decision can no longer be taken back.", "Avgjørelsen din kan ikke lenger trekkes tilbake."))
	}
	now := s.stamp()
	if steps[si].Approvers[ri].Override {
		_, err = db.Exec(`DELETE FROM approval_approvers WHERE step_id=? AND employee_id=?`, steps[si].ID, q.user.EmployeeID)
	} else {
		_, err = db.Exec(`UPDATE approval_approvers SET decision='pending',decided_at=NULL,comment='' WHERE step_id=? AND employee_id=?`, steps[si].ID, q.user.EmployeeID)
	}
	if err != nil {
		return nil, err
	}
	if l.Status == "approved" {
		if _, err := reverseDays(db, id, l.EmployeeID, l.Type, "", s.today(), "Decision taken back", q.user.EmployeeID, now); err != nil {
			return nil, err
		}
	}
	if _, err := db.Exec(`UPDATE leave_requests SET status='pending',decided_by=NULL,decided_at='',decision_comment='',version=version+1,updated_at=? WHERE id=?`, now, id); err != nil {
		return nil, err
	}
	if err := q.audit(db, "revoke", "leave", id, fmt.Sprintf("Took back the decision on the %s leave of %s", l.Type, l.EmployeeName)); err != nil {
		return nil, err
	}
	return s.leaveDetail(q, db, id)
}

// ---- comments ----

type commentRow struct {
	ID         int64  `json:"id"`
	AuthorID   int64  `json:"authorId"`
	AuthorName string `json:"authorName"`
	Body       string `json:"body"`
	CreatedAt  Moment `json:"createdAt"`
}

func loadComments(db DB, request int64) ([]commentRow, error) {
	rows, err := db.Query(`SELECT c.id,c.author_id,e.first_name||' '||e.last_name,c.body,c.created_at FROM leave_comments c JOIN employees e ON e.id=c.author_id WHERE c.request_id=? ORDER BY c.id`, request)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []commentRow{}
	for rows.Next() {
		var c commentRow
		if err := rows.Scan(&c.ID, &c.AuthorID, &c.AuthorName, &c.Body, &c.CreatedAt); err != nil {
			return nil, err
		}
		out = append(out, c)
	}
	return out, rows.Err()
}

type commentInput struct {
	Body string `json:"body"`
}

// mayComment: the requester, an approver and a holder of leave.override write on a request.
func mayComment(db DB, u *User, l *leaveRequest) bool {
	return l.EmployeeID == u.EmployeeID || isApprover(db, l.ID, u.EmployeeID) || u.can("leave.override")
}

// addComment writes a comment on a request (mayComment). The request stays pending; the other side gets a notification.
func (s *Server) addComment(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	var in commentInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	l, err := s.loadLeave(db, id, q.user)
	if err != nil {
		return nil, err
	}
	me := q.user.EmployeeID
	if !mayComment(db, q.user, l) {
		if !canSeeLeaveOf(db, q.user, l.EmployeeID) {
			return nil, notFound("The leave request")
		}
		return nil, forbidden()
	}
	body := strings.TrimSpace(in.Body)
	if n := len([]rune(body)); n < 1 || n > 2000 {
		return nil, fieldErrors(map[string]string{"body": q.say("Write between 1 and 2 000 characters.", "Skriv mellom 1 og 2 000 tegn.")})
	}
	now := s.stamp()
	res, err := db.Exec(`INSERT INTO leave_comments(request_id,author_id,body,created_at) VALUES(?,?,?,?)`, id, me, body, now)
	if err != nil {
		return nil, err
	}
	cid, _ := res.LastInsertId()
	params := map[string]any{"type": l.Type, "startDate": l.StartDate, "by": q.user.Name}
	if l.EmployeeID != me {
		err = notify(db, l.EmployeeID, "leave.comment", params, "leave", id, now)
	} else if steps, e := loadSteps(db, id); e == nil {
		if _, cur := flowStatus(steps); cur >= 0 && l.Status == "pending" {
			for _, a := range steps[cur].Approvers {
				if a.Decision == "pending" && err == nil {
					err = notify(db, a.EmployeeID, "leave.comment", params, "leave", id, now)
				}
			}
		}
	}
	if err != nil {
		return nil, err
	}
	if err := q.audit(db, "comment", "leave", id, fmt.Sprintf("Commented on the %s leave of %s", l.Type, l.EmployeeName)); err != nil {
		return nil, err
	}
	return created{commentRow{ID: cid, AuthorID: me, AuthorName: q.user.Name, Body: body, CreatedAt: Moment(now)}}, nil
}
