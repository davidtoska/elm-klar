package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"net/url"
	"sort"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Bulk edit (plan 5.5): one request changes up to maxBulk issues, each checked against its own
// project. An issue that cannot take the change is skipped and reported; the rest change in one
// transaction through writeIssueFields. A dry run (or POST /api/issues/bulk/preview, which is a
// query and writes nothing) answers what an apply would do.

const maxBulk = 5000

type bulkSet struct {
	Status       Opt[string] `json:"status"`
	Category     Opt[string] `json:"category"` // start | done, resolved per project
	Priority     Opt[string] `json:"priority"`
	Assignee     Opt[int64]  `json:"assigneeId"`
	Sprint       Opt[string] `json:"sprint"` // active | next | none, resolved per project
	SprintID     Opt[int64]  `json:"sprintId"`
	AddLabels    []string    `json:"addLabels"`
	RemoveLabels []string    `json:"removeLabels"`
	Delete       bool        `json:"delete"`
}

type bulkTarget struct {
	IDs      []int64           `json:"ids"`
	Matching map[string]string `json:"matching"`
	Except   []int64           `json:"except"`
}

type bulkRequest struct {
	Target bulkTarget `json:"target"`
	Set    bulkSet    `json:"set"`
	DryRun bool       `json:"dryRun"`
	// The old body. The fields are read only to refuse them with a message, not to be obeyed.
	OldIDs   json.RawMessage `json:"ids"`
	OldPatch json.RawMessage `json:"patch"`
}

type bulkSkip struct {
	Reason     string   `json:"reason"`
	Count      int      `json:"count"`
	SampleKeys []string `json:"sampleKeys"`
}

type bulkResult struct {
	WillChange    int        `json:"willChange"`
	Unchanged     int        `json:"unchanged"`
	Skipped       []bulkSkip `json:"skipped"`
	SingleProject bool       `json:"singleProject"`
	Total         int        `json:"total"`
	Applied       bool       `json:"applied"`
	OperationID   int64      `json:"operationId"`
}

// bulkChange is what a bulk operation remembers of one issue, for its undo.
type bulkChange struct {
	ID           int64          `json:"id"`
	Key          string         `json:"key"`
	VersionAfter int            `json:"versionAfter"`
	Before       map[string]any `json:"before,omitempty"`
	Deleted      string         `json:"deleted,omitempty"`
}

type skipper struct {
	order []string
	by    map[string]*bulkSkip
}

func (s *skipper) add(reason, key string) {
	if s.by == nil {
		s.by = map[string]*bulkSkip{}
	}
	x := s.by[reason]
	if x == nil {
		x = &bulkSkip{Reason: reason, SampleKeys: []string{}}
		s.by[reason] = x
		s.order = append(s.order, reason)
	}
	x.Count++
	if len(x.SampleKeys) < 5 {
		x.SampleKeys = append(x.SampleKeys, key)
	}
}

func (s *skipper) list() []bulkSkip {
	out := []bulkSkip{}
	for _, r := range s.order {
		out = append(out, *s.by[r])
	}
	return out
}

func tooMany(c *Ctx, n int) error {
	p := c.Fail(422, "tooMany", fmt.Sprintf("%d issues match; change at most %d at a time.", n, maxBulk), fmt.Sprintf("%d saker passer; endre høyst %d om gangen.", n, maxBulk))
	p.Extra = map[string]any{"matches": n} // not in Fields: those texts are what a 422 tells the reader
	return p
}

// bulkIDs resolves the target to the ids of issues the caller may see.
func bulkIDs(c *Ctx, t bulkTarget) ([]int64, error) {
	if (t.IDs == nil) == (t.Matching == nil) {
		return nil, c.Invalid("target", "Name the issues with ids, or the filters with matching.", "Oppgi sakene med ids, eller filtrene med matching.")
	}
	if len(t.IDs) > 0 || t.Matching == nil {
		if len(t.IDs) > maxBulk {
			return nil, tooMany(c, len(t.IDs))
		}
		w := &where{}
		args := make([]any, len(t.IDs))
		for i, id := range t.IDs {
			args[i] = id
		}
		if len(args) == 0 {
			return []int64{}, nil
		}
		w.add("i.id IN ("+placeholders(len(args))+")", args...)
		w.scopeIssues(c, "i")
		return collectIDs(c.DB, `SELECT i.id FROM issues i`+w.sql()+` ORDER BY i.id`, w.args)
	}
	vals := url.Values{}
	for k, v := range t.Matching {
		switch k {
		case "page", "pageSize", "sort", "dir":
			continue
		}
		vals.Set(k, v)
	}
	c.R.URL.RawQuery = vals.Encode()
	if err := validateList(c, issueRule); err != nil {
		return nil, err
	}
	w, err := issueFilters(c)
	if err != nil {
		return nil, err
	}
	if len(t.Except) > maxBulk {
		return nil, tooMany(c, len(t.Except))
	}
	if len(t.Except) > 0 {
		args := make([]any, len(t.Except))
		for i, id := range t.Except {
			args[i] = id
		}
		w.add("i.id NOT IN ("+placeholders(len(args))+")", args...)
	}
	l := klar.List{Columns: "i.id", From: issueTables, Sorts: issueSorts, Sort: "key", Key: "i.id"}
	w.into(&l)
	total, err := c.All(&l, 0, nil)
	if err != nil {
		return nil, err
	}
	if total > maxBulk {
		return nil, tooMany(c, total)
	}
	ids := []int64{}
	if total == 0 {
		return ids, nil
	}
	_, err = c.All(&l, total, func(rows *sql.Rows) error {
		var id int64
		if err := rows.Scan(&id); err != nil {
			return err
		}
		ids = append(ids, id)
		return nil
	})
	return ids, err
}

func collectIDs(db DB, query string, args []any) ([]int64, error) {
	rows, err := db.Query(query, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []int64{}
	for rows.Next() {
		var id int64
		if err = rows.Scan(&id); err != nil {
			return nil, err
		}
		out = append(out, id)
	}
	return out, rows.Err()
}

type bulkProject struct {
	archived    bool
	start, done string
	active, nxt sql.NullInt64
}

func loadBulkProject(db DB, id int64) *bulkProject {
	p := &bulkProject{}
	var arch int
	_ = db.QueryRow(`SELECT archived FROM projects WHERE id=?`, id).Scan(&arch)
	p.archived = arch == 1
	_ = db.QueryRow(`SELECT key FROM workflow_statuses WHERE project=? AND category='doing' ORDER BY position LIMIT 1`, id).Scan(&p.start)
	_ = db.QueryRow(`SELECT key FROM workflow_statuses WHERE project=? AND category='done' ORDER BY position LIMIT 1`, id).Scan(&p.done)
	_ = db.QueryRow(`SELECT id FROM sprints WHERE project=? AND state='active'`, id).Scan(&p.active)
	_ = db.QueryRow(`SELECT id FROM sprints WHERE project=? AND state='planned' ORDER BY start_date,id LIMIT 1`, id).Scan(&p.nxt)
	return p
}

func (b bulkSet) empty() bool {
	return !b.Status.Set && !b.Category.Set && !b.Priority.Set && !b.Assignee.Set && !b.Sprint.Set && !b.SprintID.Set &&
		len(b.AddLabels) == 0 && len(b.RemoveLabels) == 0 && !b.Delete
}

func checkBulkSet(c *Ctx, in *bulkRequest, single bool) error {
	f := c.Fields()
	b := in.Set
	if len(in.OldIDs) > 0 {
		f.Add("ids", "Send target.ids instead of ids.", "Send target.ids i stedet for ids.")
	}
	if len(in.OldPatch) > 0 {
		f.Add("patch", "Send set instead of patch.", "Send set i stedet for patch.")
	}
	if b.empty() {
		f.Add("set", "Choose what to change.", "Velg hva som skal endres.")
	}
	if b.Delete && (b.Status.Set || b.Category.Set || b.Priority.Set || b.Assignee.Set || b.Sprint.Set || b.SprintID.Set || len(b.AddLabels)+len(b.RemoveLabels) > 0) {
		f.Add("set.delete", "Delete cannot be combined with other changes.", "Sletting kan ikke kombineres med andre endringer.")
	}
	if b.Status.Set && b.Category.Set {
		f.Add("set.category", "Choose a status or a category, not both.", "Velg en status eller en kategori, ikke begge.")
	}
	if b.Category.Set && (b.Category.Null || (b.Category.Value != "start" && b.Category.Value != "done")) {
		f.Add("set.category", "Use start or done.", "Bruk start eller done.")
	}
	if b.Sprint.Set && b.SprintID.Set {
		f.Add("set.sprintId", "Choose a sprint or a kind of sprint, not both.", "Velg en sprint eller en type sprint, ikke begge.")
	}
	if b.Sprint.Set && (b.Sprint.Null || !oneOf(b.Sprint.Value, []string{"active", "next", "none"})) {
		f.Add("set.sprint", "Use active, next or none.", "Bruk active, next eller none.")
	}
	if b.Status.Set && b.Status.Null {
		f.Add("set.status", "Choose a status.", "Velg en status.")
	}
	if b.Priority.Set && (b.Priority.Null || priorityValue(b.Priority.Value) == 0) {
		f.Add("set.priority", "Choose low, medium, high or urgent.", "Velg low, medium, high eller urgent.")
	}
	if !single && b.Status.Set {
		f.Add("set.status", "A status belongs to one project; use a category for issues from several.", "En status hører til ett prosjekt; bruk en kategori når sakene kommer fra flere.")
	}
	if !single && b.SprintID.Set && !b.SprintID.Null {
		f.Add("set.sprintId", "A sprint belongs to one project; use active, next or none for issues from several.", "En sprint hører til ett prosjekt; bruk active, next eller none når sakene kommer fra flere.")
	}
	return f.Err()
}

// bulkReason names why an issue cannot take the change, from the field applyPatch refused.
func bulkReason(db DB, rec *issueRec, bad map[string]string) string {
	names := make([]string, 0, len(bad))
	for k := range bad {
		names = append(names, k)
	}
	sort.Strings(names)
	switch names[0] {
	case "status":
		if _, ok := statusCategory(db, rec.Project, rec.Status); ok {
			return "epicOpen"
		}
		return "noStatus"
	case "sprintId":
		return "sprintClosed"
	case "labels":
		return "noLabel"
	case "assigneeId":
		return "invalidAssignee"
	}
	return "invalid"
}

// beforeOf remembers the old value of each field a change touched, in the names of the patch.
func beforeOf(before *issueRec, list [][3]string) map[string]any {
	out := map[string]any{}
	for _, ch := range list {
		switch ch[0] {
		case "status":
			out["status"] = before.Status
		case "priority":
			out["priority"] = priorityNames[before.Priority]
		case "assignee":
			out["assigneeId"] = nullInt(before.Assignee)
		case "sprint":
			out["sprintId"] = nullInt(before.Sprint)
		case "labels":
			labels := before.Labels
			if labels == nil {
				labels = []string{}
			}
			out["labels"] = labels
		}
	}
	return out
}

func (s *Server) bulkPreview(c *Ctx) (any, error) { return s.bulkRun(c, false) }

func (s *Server) bulkUpdate(c *Ctx) (any, error) { return s.bulkRun(c, true) }

func (s *Server) bulkRun(c *Ctx, write bool) (any, error) {
	var in bulkRequest
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	apply := write && !in.DryRun
	if write && in.DryRun {
		c.NoAudit()
	}
	if in.Set.Delete {
		if err := c.Require("issue.delete"); err != nil {
			return nil, err
		}
	}
	if len(in.OldIDs) > 0 || len(in.OldPatch) > 0 {
		return nil, checkBulkSet(c, &in, true)
	}
	ids, err := bulkIDs(c, in.Target)
	if err != nil {
		return nil, err
	}
	single := false
	if len(ids) > 0 {
		args := make([]any, len(ids))
		for i, id := range ids {
			args[i] = id
		}
		var n int
		if err = c.DB.QueryRow(`SELECT count(DISTINCT project) FROM issues WHERE id IN (`+placeholders(len(args))+`)`, args...).Scan(&n); err != nil {
			return nil, err
		}
		single = n == 1
	}
	if err = checkBulkSet(c, &in, single || len(ids) == 0); err != nil {
		return nil, err
	}
	if apply && len(ids) == 0 {
		c.NoAudit() // none were left
	}
	res := &bulkResult{SingleProject: single, Total: len(ids), Skipped: []bulkSkip{}, Applied: apply}
	var op int64
	if apply && len(ids) > 0 {
		action := "update"
		if in.Set.Delete {
			action = "delete"
		}
		r, err := c.DB.Exec(`INSERT INTO bulk_ops(user,at,action) VALUES(?,?,?)`, c.User.ID, stamp(c.Now()), action)
		if err != nil {
			return nil, err
		}
		op, _ = r.LastInsertId()
	}
	projects := map[int64]*bulkProject{}
	var skips skipper
	var done []bulkChange
	records, err := loadIssues(c.DB, ids)
	if err != nil {
		return nil, err
	}
	for _, id := range ids {
		before := records[id]
		pr := projects[before.Project]
		if pr == nil {
			pr = loadBulkProject(c.DB, before.Project)
			projects[before.Project] = pr
		}
		if pr.archived {
			skips.add("projectArchived", before.key())
			continue
		}
		if in.Set.Delete {
			var children int
			_ = c.DB.QueryRow(`SELECT count(*) FROM issues WHERE parent=? AND deleted_at=''`, id).Scan(&children)
			if children > 0 {
				skips.add("hasChildren", before.key())
				continue
			}
			res.WillChange++
			if apply {
				at := stamp(c.Now())
				if _, err = c.DB.Exec(`UPDATE issues SET deleted_at=?,deleted_by=? WHERE id=?`, at, c.User.ID, id); err != nil {
					return nil, err
				}
				done = append(done, bulkChange{ID: id, Key: before.key(), VersionAfter: before.Version, Deleted: at})
			}
			continue
		}
		change, reason, err := bulkOne(c, in.Set, before, pr, apply, op)
		if err != nil {
			return nil, err
		}
		switch {
		case reason != "":
			skips.add(reason, before.key())
		case change == nil:
			res.Unchanged++
		default:
			res.WillChange++
			if change.ID != 0 {
				done = append(done, *change)
			}
		}
	}
	res.Skipped = skips.list()
	if apply && op != 0 {
		if len(done) == 0 {
			// Nothing changed: there is nothing to undo, and nothing to look for in the log.
			c.NoAudit()
			_, err = c.DB.Exec(`DELETE FROM bulk_ops WHERE id=?`, op)
			op = 0
		} else {
			changes, _ := json.Marshal(done)
			skipped, _ := json.Marshal(res.Skipped)
			_, err = c.DB.Exec(`UPDATE bulk_ops SET count=?,changes=?,skipped=? WHERE id=?`, len(done), string(changes), string(skipped), op)
			if err == nil {
				action := "bulk"
				if in.Set.Delete {
					action = "bulk.delete"
				}
				err = c.Audit(action, "issue", 0, fmt.Sprintf("Bulk changed %d issues", len(done)), map[string]any{"operation": op, "changed": len(done), "skipped": res.Skipped})
			}
		}
		if err != nil {
			return nil, err
		}
		res.OperationID = op
	}
	return res, nil
}

// bulkOne works out (and, when apply, writes) the change of one issue. It answers the change to
// remember (nil when nothing changes), or the reason the issue cannot take it. A preview answers
// a change with ID 0.
func bulkOne(c *Ctx, set bulkSet, before *issueRec, pr *bulkProject, apply bool, op int64) (*bulkChange, string, error) {
	p := issuePatch{Priority: set.Priority, Assignee: set.Assignee}
	switch {
	case set.Status.Set:
		p.Status = set.Status
	case set.Category.Set:
		target := pr.done
		if set.Category.Value == "start" {
			target = pr.start
		}
		if target == "" {
			return nil, "noStatus", nil
		}
		cat, _ := statusCategory(c.DB, before.Project, before.Status)
		wanted := map[string]string{"start": "doing", "done": "done"}[set.Category.Value]
		if cat != wanted {
			p.Status = Opt[string]{Set: true, Value: target}
		}
	}
	switch {
	case set.Sprint.Set && set.Sprint.Value == "none":
		p.Sprint = Opt[int64]{Set: true, Null: true}
	case set.Sprint.Set:
		pick := pr.active
		if set.Sprint.Value == "next" {
			pick = pr.nxt
		}
		if !pick.Valid {
			return nil, "noSprint", nil
		}
		p.Sprint = Opt[int64]{Set: true, Value: pick.Int64}
	case set.SprintID.Set:
		p.Sprint = set.SprintID
	}
	if len(set.AddLabels) > 0 || len(set.RemoveLabels) > 0 {
		names := map[string]bool{}
		for _, l := range before.Labels {
			names[l] = true
		}
		for _, l := range set.AddLabels {
			names[l] = true
		}
		for _, l := range set.RemoveLabels {
			delete(names, l)
		}
		list := []string{}
		for l := range names {
			list = append(list, l)
		}
		p.Labels = Opt[[]string]{Set: true, Value: list}
	}
	rec := *before
	rec.Labels = append([]string{}, before.Labels...)
	if bad := applyPatch(c, &rec, p, false); len(bad) > 0 {
		return nil, bulkReason(c.DB, &rec, bad), nil
	}
	if terr := checkTransition(c, before.Project, before.Status, rec.Status); terr != nil {
		var pb *Problem
		if errors.As(terr, &pb) {
			return nil, "noTransition", nil
		}
		return nil, "", terr
	}
	list := changes(c.DB, before, &rec)
	if len(list) == 0 {
		return nil, "", nil
	}
	if !apply {
		return &bulkChange{}, "", nil
	}
	if err := writeIssueFields(c.DB, c, before, &rec, "changed"); err != nil {
		return nil, "", err
	}
	if _, err := c.DB.Exec(`UPDATE activity SET bulk_op=? WHERE issue=? AND version_after=?`, op, before.ID, rec.Version); err != nil {
		return nil, "", err
	}
	return &bulkChange{ID: before.ID, Key: before.key(), VersionAfter: rec.Version, Before: beforeOf(before, list)}, "", nil
}
