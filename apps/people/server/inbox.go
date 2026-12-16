package main

import (
	"database/sql"
	"fmt"
)

// The Inbox (S11a): what waits for the signed-in person. Today one kind, "leave": pending
// requests where the person is a named approver whose turn it is. Each later slice adds
// its own kind to the same list.

// waitingForMe is the condition of a request that waits for the approver ?.
const waitingForMe = `r.status='pending' AND EXISTS (SELECT 1 FROM approval_steps s JOIN approval_approvers a ON a.step_id=s.id WHERE s.subject='leave' AND s.subject_id=r.id AND a.employee_id=? AND a.decision='pending')`

type inboxItem struct {
	Kind          string       `json:"kind"`
	ID            int64        `json:"id"`
	Title         string       `json:"title"`
	Summary       string       `json:"summary"`
	At            Moment       `json:"at"`
	QuestionAsked bool         `json:"questionAsked"`
	Request       leaveRequest `json:"request"`
	// Steps and Flow are what the request page shows as its approval flow, so the Inbox
	// draws the same one beside the decision.
	Steps []approvalStep `json:"steps"`
	Flow  string         `json:"flow"`
}

func (s *Server) inbox(q *req, db DB) (any, error) {
	l := leaveList()
	l.Sort, l.Desc = "created", false
	l.Where(waitingForMe, q.user.EmployeeID)
	l.Where(`r.employee_id<>?`, q.user.EmployeeID)
	page, err := q.Page(&l, func(rows *sql.Rows) (any, error) {
		r, err := s.scanLeave(rows, q.user)
		if err != nil {
			return nil, err
		}
		return inboxItem{Kind: "leave", ID: r.ID, At: r.CreatedAt, Request: r}, nil
	})
	if err != nil {
		return nil, err
	}
	items := page.Items.([]any)
	for i, it := range items {
		item := it.(inboxItem)
		comments, err := loadComments(db, item.ID)
		if err != nil {
			return nil, err
		}
		item.QuestionAsked = len(comments) > 0 && comments[len(comments)-1].AuthorID != item.Request.EmployeeID
		steps, err := loadSteps(db, item.ID)
		if err != nil {
			return nil, err
		}
		item.Flow, _ = flowStatus(steps)
		item.Steps = steps
		r := item.Request
		item.Title = fmt.Sprintf("%s, %s", r.EmployeeName, r.Type)
		item.Summary = fmt.Sprintf("%s to %s", r.StartDate, r.EndDate)
		if item.QuestionAsked {
			item.Summary = q.say("Question asked. ", "Spørsmål stilt. ") + item.Summary
		}
		items[i] = item
	}
	return page, nil
}
