package main

import (
	"database/sql"
	"fmt"
	"sort"
	"strings"
)

// Bulk reassign (S8b): "Change manager" and "Move to department" for the people a list
// shows. The body names the people as ids or as `matching` (the query string of the list and
// the ids taken out), the day the change starts, and the new value. Each person goes through
// scheduleChange, so every rule of a single change holds; one person refused refuses all of
// them and nothing is written (the request is one transaction).

// bulkEmployeeCap is the most people one request changes; "select all matching" over more is
// refused with a message and changes nothing.
const bulkEmployeeCap = 500

type bulkChangeInput struct {
	IDs           []int64       `json:"ids"`
	Matching      *bulkMatching `json:"matching"`
	EffectiveFrom string        `json:"effectiveFrom"`
	ManagerID     *int64        `json:"managerId"`
	DepartmentID  *int64        `json:"departmentId"`
	Note          string        `json:"note"`
}

// matchingEmployees lists the ids behind a query string of the directory, minus the ones
// taken out. More than bulkEmployeeCap matches is a 422: nothing is changed on part of a filter.
func (s *Server) matchingEmployees(q *req, m *bulkMatching) ([]int64, error) {
	saved := q.R
	clone := saved.Clone(saved.Context())
	u := *saved.URL
	u.RawQuery = m.Query
	clone.URL = &u
	q.R = clone
	defer func() { q.R = saved }()
	l, err := s.employeeFilter(q)
	if err != nil {
		return nil, err
	}
	l.Columns = "e.id"
	var ids []int64
	total, err := q.All(&l, bulkEmployeeCap, func(rows *sql.Rows) error {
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
	if total > bulkEmployeeCap {
		return nil, fieldErrors(map[string]string{"matching": q.say(
			fmt.Sprintf("%d people match; at most %d can be changed at once. Narrow the filter.", total, bulkEmployeeCap),
			fmt.Sprintf("%d personer passer; høyst %d kan endres samtidig. Snevre inn filteret.", total, bulkEmployeeCap))})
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

func (s *Server) bulkManager(q *req, db DB) (any, error) { return s.bulkChange(q, db, "manager") }

func (s *Server) bulkDepartment(q *req, db DB) (any, error) { return s.bulkChange(q, db, "department") }

func (s *Server) bulkChange(q *req, db DB, kind string) (any, error) {
	var in bulkChangeInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	if _, ok := parseDate(in.EffectiveFrom); !ok {
		return nil, fieldErrors(map[string]string{"effectiveFrom": q.say("Enter the day as YYYY-MM-DD.", "Skriv dagen som ÅÅÅÅ-MM-DD.")})
	}
	if kind == "manager" && in.ManagerID == nil {
		return nil, fieldErrors(map[string]string{"managerId": q.say("Choose the new manager.", "Velg ny leder.")})
	}
	if kind == "department" && (in.DepartmentID == nil || *in.DepartmentID == 0) {
		return nil, fieldErrors(map[string]string{"departmentId": q.say("Choose a department.", "Velg en avdeling.")})
	}
	if in.Matching != nil {
		if len(in.IDs) > 0 {
			return nil, fieldErrors(map[string]string{"matching": q.say("Send ids or matching, not both.", "Send ids eller matching, ikke begge.")})
		}
		ids, err := s.matchingEmployees(q, in.Matching)
		if err != nil {
			return nil, err
		}
		in.IDs = ids
	}
	seen := map[int64]bool{}
	ids := []int64{}
	for _, id := range in.IDs {
		if !seen[id] {
			seen[id] = true
			ids = append(ids, id)
		}
	}
	sort.Slice(ids, func(i, j int) bool { return ids[i] < ids[j] })
	if len(ids) == 0 || len(ids) > bulkEmployeeCap {
		return nil, fieldErrors(map[string]string{"ids": q.say(
			fmt.Sprintf("Choose between 1 and %d people.", bulkEmployeeCap),
			fmt.Sprintf("Velg mellom 1 og %d personer.", bulkEmployeeCap))})
	}
	changed, unchanged := 0, 0
	for _, id := range ids {
		e, err := loadEmployee(db, id)
		if err != nil {
			return nil, err
		}
		c := changeInput{EffectiveFrom: in.EffectiveFrom, Reason: "reorganisation", Note: in.Note}
		if kind == "manager" {
			c.ManagerID = in.ManagerID
		} else {
			c.DepartmentID = in.DepartmentID
		}
		if _, err := s.scheduleChange(q, db, e, &c, false); err != nil {
			problem, ok := err.(*apiErr)
			if !ok {
				return nil, err
			}
			if problem.Code == "noChange" {
				unchanged++
				continue
			}
			// One refusal refuses all: name the person and the reason.
			why := problem.Message
			for _, m := range problem.Fields {
				why = m
				break
			}
			return nil, fieldErrors(map[string]string{"ids": e.FirstName + " " + e.LastName + " (" + e.Number + "): " + why})
		}
		changed++
	}
	if err := q.audit(db, "bulk."+kind, "employee", 0, fmt.Sprintf("Changed the %s of %d people from %s%s", kind, changed, in.EffectiveFrom, strings.TrimSpace(" "+in.Note))); err != nil {
		return nil, err
	}
	return map[string]any{"count": changed, "unchanged": unchanged}, nil
}
