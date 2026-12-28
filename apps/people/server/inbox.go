package main

import (
	"database/sql"
	"fmt"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// The Inbox (S11a, S28): what waits for the signed-in person, oldest first. inboxFrom
// lists one row per thing and person; each kind loads its own part of an item. A later
// kind adds its SELECT there and its case in inboxItem.

// itsTurn is true for a seat (a) of a step (s) that is being decided now: nobody has
// approved the step yet and every step before it is approved.
const itsTurn = `a.decision='pending'
	AND NOT EXISTS (SELECT 1 FROM approval_approvers x WHERE x.step_id=s.id AND x.decision='approved')
	AND NOT EXISTS (SELECT 1 FROM approval_steps p WHERE p.subject=s.subject AND p.subject_id=s.subject_id AND p.position<s.position
		AND NOT EXISTS (SELECT 1 FROM approval_approvers y WHERE y.step_id=p.id AND y.decision='approved'))`

// waitingForMe is the condition of a leave request that waits for the approver ?.
const waitingForMe = `r.status='pending' AND EXISTS (SELECT 1 FROM approval_steps s JOIN approval_approvers a ON a.step_id=s.id WHERE s.subject='leave' AND s.subject_id=r.id AND a.employee_id=? AND ` + itsTurn + `)`

const inboxFrom = `(
	SELECT 'leave' AS kind,r.id AS id,r.created_at AS at,a.employee_id AS who
		FROM approval_approvers a JOIN approval_steps s ON s.id=a.step_id AND s.subject='leave' JOIN leave_requests r ON r.id=s.subject_id
		WHERE r.status='pending' AND r.employee_id<>a.employee_id AND ` + itsTurn + `
	UNION ALL
	SELECT 'followup',f.id,f.created_at,f.assignee_id FROM sick_followups f WHERE f.status='open'
	UNION ALL
	SELECT c.kind,c.id,c.created_at,a.employee_id
		FROM approval_approvers a JOIN approval_steps s ON s.id=a.step_id AND s.subject IN ('change','bank') JOIN change_requests c ON c.id=s.subject_id AND c.kind=s.subject
		WHERE c.status='pending' AND ` + itsTurn + `
	UNION ALL
	SELECT 'merit',m.id,m.created_at,a.employee_id
		FROM approval_approvers a JOIN approval_steps s ON s.id=a.step_id AND s.subject='merit' JOIN merit_rounds m ON m.id=s.subject_id
		WHERE m.status='submitted' AND ` + itsTurn + `
) i`

type inboxItem struct {
	Kind    string `json:"kind"`
	ID      int64  `json:"id"`
	Title   string `json:"title"`
	Summary string `json:"summary"`
	At      Moment `json:"at"`
	Event   int64  `json:"event"` // newestEvent of the record, sent back with the decision
	// Leave: the request, its approval flow (what the request page shows) and whether an
	// approver's question is still open.
	QuestionAsked bool           `json:"questionAsked"`
	Request       *leaveRequest  `json:"request,omitempty"`
	Steps         []approvalStep `json:"steps,omitempty"`
	Flow          string         `json:"flow,omitempty"`
	FollowUp      *followUp      `json:"followUp,omitempty"`
	Change        *changeRequest `json:"change,omitempty"`
	Merit         *meritRound    `json:"merit,omitempty"`
}

func (s *Server) inbox(q *req, db DB) (any, error) {
	l := listOfInbox()
	l.Where(`i.who=?`, q.user.EmployeeID)
	page, err := q.Page(&l, func(rows *sql.Rows) (any, error) {
		var it inboxItem
		return it, rows.Scan(&it.Kind, &it.ID, &it.At)
	})
	if err != nil {
		return nil, err
	}
	items := page.Items.([]any)
	for i := range items {
		// The rows are read and closed; a second query per item is safe here.
		if items[i], err = s.inboxDetail(q, db, items[i].(inboxItem)); err != nil {
			return nil, err
		}
	}
	return page, nil
}

func (s *Server) inboxDetail(q *req, db DB, item inboxItem) (inboxItem, error) {
	entity, record := "leave", item.ID
	switch item.Kind {
	case "followup":
		f, err := s.scanFollowUp(db.QueryRow(followUpSelect+` WHERE f.id=?`, item.ID), q.user)
		if err != nil {
			return item, err
		}
		item.FollowUp = &f
		record = f.RequestID
		item.Title = f.Name + ", " + f.Kind
		item.Summary = f.DueDay
	case "merit":
		r, err := s.meritRoundFor(q, db, item.ID)
		if err != nil {
			return item, err
		}
		entity = "payround"
		item.Merit, item.Title, item.Summary = r, r.Name, r.Effective
	case "change", "bank":
		c, err := s.changeRequestFor(q, db, item.ID)
		if err != nil {
			return item, err
		}
		entity, record = "change", c.EmployeeID
		item.Change = c
		item.Title = c.EmployeeName + ", " + c.Kind
		item.Summary = c.EffectiveFrom
	default:
		r, err := s.loadLeave(db, item.ID, q.user)
		if err != nil {
			return item, err
		}
		comments, err := loadComments(db, item.ID)
		if err != nil {
			return item, err
		}
		steps, err := loadSteps(db, item.ID)
		if err != nil {
			return item, err
		}
		item.Request = r
		item.QuestionAsked = len(comments) > 0 && comments[len(comments)-1].AuthorID != r.EmployeeID
		item.Flow, _ = flowStatus(steps)
		item.Steps = steps
		item.Title = fmt.Sprintf("%s, %s", r.EmployeeName, r.Type)
		item.Summary = fmt.Sprintf("%s to %s", r.StartDate, r.EndDate)
		if item.QuestionAsked {
			item.Summary = q.say("Question asked. ", "Spørsmål stilt. ") + item.Summary
		}
	}
	var err error
	item.Event, err = newestEvent(db, entity, record)
	return item, err
}

func listOfInbox() klar.List {
	return klar.List{
		Columns: `i.kind,i.id,i.at`,
		From:    inboxFrom,
		Sorts:   map[string]string{"created": "i.at", "id": "i.id"},
		Sort:    "created",
		Key:     "i.kind||i.id",
	}
}
