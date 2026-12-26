package main

import (
	"net/http"
	"slices"
)

// Two people who change one project at the same time (tracker-g2-2). The settings form sends the fields
// that were changed and, in base, what they were when the form was opened. A field somebody else changed
// meanwhile is a conflict; a field that is not sent keeps what the other person wrote.

type projectBase struct {
	Name        Opt[string] `json:"name"`
	Description Opt[string] `json:"description"`
	LeadID      Opt[int64]  `json:"leadId"`
	Visibility  Opt[string] `json:"visibility"`
}

type projectInput struct {
	projectBase
	Archived Opt[bool]   `json:"archived"`
	Base     projectBase `json:"base"`
}

// moved says that the field is no longer what the person started from, and not what they want either.
func moved[T comparable](base, want Opt[T], now *T) bool {
	is := func(o Opt[T]) bool {
		if o.Null || now == nil {
			return o.Null && now == nil
		}
		return o.Value == *now
	}
	return base.Set && want.Set && !is(base) && !is(want)
}

func projectConflict(c *Ctx, in projectInput, cur *ProjectDetail) error {
	fields := []string{}
	for _, f := range []struct {
		name  string
		moved bool
	}{
		{"name", moved(in.Base.Name, in.Name, &cur.Name)},
		{"description", moved(in.Base.Description, in.Description, &cur.Description)},
		{"leadId", moved(in.Base.LeadID, in.LeadID, cur.LeadID)},
		{"visibility", moved(in.Base.Visibility, in.Visibility, &cur.Visibility)},
	} {
		if f.moved {
			fields = append(fields, f.name)
		}
	}
	if len(fields) == 0 {
		return nil
	}
	p := c.Fail(http.StatusConflict, "conflict", "Someone else changed this project. Review the current version and apply your change again.", "Noen andre har endret dette prosjektet. Se gjennom den nåværende versjonen og gjør endringen på nytt.")
	p.Current = cur
	p.Extra = map[string]any{"changedFields": fields}
	return p
}

// membersInput is the whole list (userIds), or the people to add and remove: the page sends the latter, so
// a member somebody else added meanwhile stays.
type membersInput struct {
	UserIDs  []int64 `json:"userIds"`
	Add      []int64 `json:"add"`
	Remove   []int64 `json:"remove"`
	Unassign bool    `json:"unassign"`
}

func (in membersInput) wanted(now []UserRow) []int64 {
	if in.Add == nil && in.Remove == nil {
		return in.UserIDs
	}
	ids := slices.Clone(in.Add)
	for _, m := range now {
		if !slices.Contains(in.Remove, m.ID) && !slices.Contains(ids, m.ID) {
			ids = append(ids, m.ID)
		}
	}
	return ids
}
