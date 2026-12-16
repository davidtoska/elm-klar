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
func (s *Server) bulkUpdate(c *Ctx) (any, error) {
	var in bulkRequest
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if len(in.IDs) == 0 {
		return nil, c.Invalid("ids", "Select at least one issue.", "Velg minst én sak.")
	}
	if len(in.IDs) > 500 {
		return nil, c.Invalid("ids", "Change at most 500 issues at a time.", "Endre høyst 500 saker om gangen.")
	}
	pt := in.Patch
	if !pt.Status.Set && !pt.Priority.Set && !pt.Assignee.Set && !pt.Sprint.Set && len(pt.AddLabels) == 0 && len(pt.RemoveLabels) == 0 {
		return nil, c.Invalid("patch", "Choose what to change.", "Velg hva som skal endres.")
	}
	var failures []BulkFailure
	updated := 0
	seen := map[int64]bool{}
	for _, id := range in.IDs {
		if seen[id] {
			continue
		}
		seen[id] = true
		before, err := loadIssue(c.DB, id)
		if err != nil {
			failures = append(failures, BulkFailure{ID: id, Fields: map[string]string{"id": c.Say("That issue does not exist.", "Den saken finnes ikke.")}})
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
			return nil, terr
		}
		if len(changes(c.DB, before, &rec)) == 0 {
			continue
		}
		if err = writeIssueFields(c.DB, c, before, &rec, "changed"); err != nil {
			return nil, err
		}
		updated++
		if err := c.Audit("update", "issue", id, "Bulk updated "+rec.key(), request(c)); err != nil {
			return nil, err
		}
	}
	if len(failures) > 0 {
		return nil, withFailures(c, c.Fail(422, "validation", fmt.Sprintf("%d of %d issues cannot take this change. Nothing was changed.", len(failures), len(seen)), fmt.Sprintf("%d av %d saker kan ikke ta imot denne endringen. Ingenting ble endret.", len(failures), len(seen))), failures)
	}
	return map[string]any{"updated": updated, "requested": len(seen)}, nil
}
