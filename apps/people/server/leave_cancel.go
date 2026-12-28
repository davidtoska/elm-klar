package main

import (
	"fmt"
	"strings"
)

type cancelInput struct {
	Note  string `json:"note"`
	Event int64  `json:"event"` // newestEvent as the client saw it
}

// cancelLeave cancels a pending request or approved leave that has not started
// (all of its days come back). Leave that has started is shortened to yesterday,
// and only with leave.override, so the ledger invariant holds without exception.
func (s *Server) cancelLeave(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	var in cancelInput
	if q.r.ContentLength != 0 {
		if err := q.decode(&in); err != nil {
			return nil, err
		}
	}
	l, err := s.loadLeave(db, id, q.user)
	if err != nil {
		return nil, err
	}
	if l.EmployeeID != q.user.EmployeeID && !q.user.can("leave.override") {
		if !canSeeLeaveOf(db, q.user, l.EmployeeID) {
			return nil, notFound("The leave request")
		}
		return nil, forbidden()
	}
	today, now := s.today(), s.stamp()
	switch {
	case l.Status == "pending":
		if _, err := db.Exec(`UPDATE leave_requests SET status='cancelled',version=version+1,updated_at=? WHERE id=?`, now, id); err != nil {
			return nil, err
		}
		if err := q.audit(db, "cancel", "leave", id, fmt.Sprintf("Cancelled the pending %s leave of %s", l.Type, l.EmployeeName)); err != nil {
			return nil, err
		}
	case l.Status == "approved" && l.StartDate >= today:
		back, err := reverseDays(db, id, l.EmployeeID, l.Type, "", today, in.Note, q.user.EmployeeID, now)
		if err != nil {
			return nil, err
		}
		if _, err := db.Exec(`UPDATE leave_requests SET status='cancelled',is_open=0,version=version+1,updated_at=? WHERE id=?`, now, id); err != nil {
			return nil, err
		}
		if err := q.audit(db, "cancel", "leave", id, fmt.Sprintf("Cancelled the %s leave of %s; %s days came back", l.Type, l.EmployeeName, fmtDays(back))); err != nil {
			return nil, err
		}
	case l.Status == "approved" && l.EndDate >= today:
		if !q.user.can("leave.override") {
			return nil, httpErr(409, "alreadyStarted", q.say("Leave that has started cannot be cancelled; ask HR to shorten it.", "Fravær som har startet kan ikke avlyses; be HR om å korte det ned."))
		}
		if err := s.shortenLeave(q, db, l, dayBefore(today), "leave.shorten"); err != nil {
			return nil, err
		}
	default:
		return nil, httpErr(409, "notCancellable", q.say("Only pending requests and approved leave that has not ended can be cancelled.", "Bare ventende søknader og godkjent fravær som ikke er over kan avlyses."))
	}
	return s.loadLeave(db, id, q.user)
}

// shortenLeave ends approved leave on a given day: the later days leave
// leave_days, their amount is reversed in the ledger, and the request keeps its
// status. Used by shortening and by termination.
func (s *Server) shortenLeave(q *req, db DB, l *leaveRequest, lastDay, action string) error {
	now := s.stamp()
	back, err := reverseDays(db, l.ID, l.EmployeeID, l.Type, dayAfter(lastDay), s.today(), "Shortened", q.user.EmployeeID, now)
	if err != nil {
		return err
	}
	amount := l.AmountC - back
	if _, err := db.Exec(`UPDATE leave_requests SET end_date=?,amount_c=?,days=?,half_end=0,is_open=0,version=version+1,updated_at=? WHERE id=?`, lastDay, amount, wholeDays(amount), now, l.ID); err != nil {
		return err
	}
	if err := cancelFollowUps(db, l.ID, now); err != nil {
		return err
	}
	if err := endOnLeave(db, l.EmployeeID, s.today()); err != nil {
		return err
	}
	name := strings.TrimPrefix(action, "leave.")
	return q.audit(db, name, "leave", l.ID, fmt.Sprintf("Ended the %s leave of %s on %s; %s days came back", l.Type, l.EmployeeName, lastDay, fmtDays(back)))
}

// cancelLeaveAfter is the leave part of a termination (plan 3.2): leave that starts
// after the last day is cancelled with reversal rows, leave that spans it is cut.
func (s *Server) cancelLeaveAfter(q *req, db DB, emp int64, lastDay string) (int, error) {
	rows, err := db.Query(`SELECT id FROM leave_requests WHERE employee_id=? AND status IN ('pending','approved') AND end_date>?`, emp, lastDay)
	if err != nil {
		return 0, err
	}
	var ids []int64
	for rows.Next() {
		var id int64
		if err := rows.Scan(&id); err != nil {
			rows.Close()
			return 0, err
		}
		ids = append(ids, id)
	}
	rows.Close()
	now := s.stamp()
	for _, id := range ids {
		l, err := s.loadLeave(db, id, q.user)
		if err != nil {
			return 0, err
		}
		switch {
		case l.StartDate > lastDay && l.Status == "pending":
			_, err = db.Exec(`UPDATE leave_requests SET status='cancelled',version=version+1,updated_at=? WHERE id=?`, now, id)
		case l.StartDate > lastDay:
			if _, err = reverseDays(db, id, emp, l.Type, "", s.today(), "Employment ends", q.user.EmployeeID, now); err == nil {
				_, err = db.Exec(`UPDATE leave_requests SET status='cancelled',version=version+1,updated_at=? WHERE id=?`, now, id)
			}
		case l.Status == "approved":
			err = s.shortenLeave(q, db, l, lastDay, "leave.shorten")
		default: // pending and spanning the last day: the days after it fall away
			var e *leaveEmployee
			if e, err = loadLeaveEmployee(db, emp); err == nil {
				days, _, _ := workingDays(db, e, l.StartDate, lastDay, l.HalfStart, false)
				_, err = db.Exec(`UPDATE leave_requests SET end_date=?,amount_c=?,days=?,half_end=0,version=version+1,updated_at=? WHERE id=?`, lastDay, sumParts(days), wholeDays(sumParts(days)), now, id)
			}
		}
		if err != nil {
			return 0, err
		}
	}
	return len(ids), nil
}
