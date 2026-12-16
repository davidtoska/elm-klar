package main

import (
	"errors"
	"fmt"
)

type bulkRequest struct {
	IDs   []int64 `json:"ids"`
	Patch struct {
		Status       Opt[string] `json:"status"`
		Priority     Opt[string] `json:"priority"`
		Assignee     Opt[int64]  `json:"assigneeId"`
		Sprint       Opt[int64]  `json:"sprintId"`
		AddLabels    []string    `json:"addLabels"`
		RemoveLabels []string    `json:"removeLabels"`
	} `json:"patch"`
}

// bulkUpdate applies one change to many issues, all or nothing: if any issue breaks a rule,
// nothing changes and the failures name each issue and field.
func (s *Server) bulkUpdate(c *Ctx) (int, any, error) {
	var in bulkRequest
	if err := c.decode(&in); err != nil {
		return 0, nil, err
	}
	if len(in.IDs) == 0 {
		return 0, nil, c.fieldError("ids", c.say("Select at least one issue.", "Velg minst én sak."))
	}
	if len(in.IDs) > 500 {
		return 0, nil, c.fieldError("ids", c.say("Change at most 500 issues at a time.", "Endre høyst 500 saker om gangen."))
	}
	pt := in.Patch
	if !pt.Status.Set && !pt.Priority.Set && !pt.Assignee.Set && !pt.Sprint.Set && len(pt.AddLabels) == 0 && len(pt.RemoveLabels) == 0 {
		return 0, nil, c.fieldError("patch", c.say("Choose what to change.", "Velg hva som skal endres."))
	}
	var failures []BulkFailure
	updated := 0
	seen := map[int64]bool{}
	for _, id := range in.IDs {
		if seen[id] {
			continue
		}
		seen[id] = true
		before, err := loadIssue(c.db, id)
		if err != nil {
			failures = append(failures, BulkFailure{ID: id, Fields: map[string]string{"id": c.say("That issue does not exist.", "Den saken finnes ikke.")}})
			continue
		}
		rec := *before
		rec.Labels = append([]string{}, before.Labels...)
		p := issuePatch{Status: pt.Status, Priority: pt.Priority, Assignee: pt.Assignee, Sprint: pt.Sprint}
		if len(pt.AddLabels) > 0 || len(pt.RemoveLabels) > 0 {
			set := map[string]bool{}
			for _, l := range before.Labels {
				set[l] = true
			}
			for _, l := range pt.AddLabels {
				set[l] = true
			}
			for _, l := range pt.RemoveLabels {
				delete(set, l)
			}
			names := []string{}
			for l := range set {
				names = append(names, l)
			}
			p.Labels = Opt[[]string]{Set: true, Value: names}
		}
		if bad := applyPatch(c, &rec, p, false); len(bad) > 0 {
			failures = append(failures, BulkFailure{ID: id, Key: before.key(), Fields: bad})
			continue
		}
		if terr := checkTransition(c, before.Project, before.Status, rec.Status); terr != nil {
			var pr *Problem
			if errors.As(terr, &pr) {
				failures = append(failures, BulkFailure{ID: id, Key: before.key(), Fields: pr.Fields})
				continue
			}
			return 0, nil, terr
		}
		if len(changes(c.db, before, &rec)) == 0 {
			continue
		}
		if err = writeIssueFields(c.db, c, before, &rec, "changed"); err != nil {
			return 0, nil, err
		}
		updated++
		c.note("update", "issue", id, "Bulk updated "+rec.key())
	}
	if len(failures) > 0 {
		return 0, nil, &Problem{Status: 422, Code: "validation", Message: fmt.Sprintf(c.say("%d of %d issues cannot take this change. Nothing was changed.", "%d av %d saker kan ikke ta imot denne endringen. Ingenting ble endret."), len(failures), len(seen)), Fields: map[string]string{}, Failures: failures}
	}
	return 200, map[string]any{"updated": updated, "requested": len(seen)}, nil
}
