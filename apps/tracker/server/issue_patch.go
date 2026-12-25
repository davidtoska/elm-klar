package main

import (
	"fmt"
	"sort"
	"strconv"
	"strings"
	"time"
)

// PATCH /api/issues/{id}: field edits that merge (plan 5.4). The body is { version, set } or
// { version, undo: activityId }. A change on an older version is applied on top when the fields
// others changed since are not among the fields it sets; otherwise it is a 409 conflict.

type patchBody struct {
	Version Opt[int]    `json:"version"`
	Set     *issuePatch `json:"set"`
	Undo    *int64      `json:"undo"`

	Override bool   `json:"override"`
	Reason   string `json:"reason"`
}

// patchFieldOf maps a JSON key of `set` to the field name the activity rows use.
var patchFieldOf = map[string]string{
	"type": "type", "title": "title", "description": "description", "status": "status", "priority": "priority",
	"estimate": "estimate", "assigneeId": "assignee", "sprintId": "sprint", "parentId": "parent", "releaseId": "release",
	"labels": "labels", "startDate": "startDate", "dueDate": "dueDate",
}

func (p issuePatch) keys() []string {
	var out []string
	add := func(on bool, key string) {
		if on {
			out = append(out, patchFieldOf[key])
		}
	}
	add(p.Type.Set, "type")
	add(p.Title.Set, "title")
	add(p.Description.Set, "description")
	add(p.Status.Set, "status")
	add(p.Priority.Set, "priority")
	add(p.Estimate.Set, "estimate")
	add(p.Assignee.Set, "assigneeId")
	add(p.Sprint.Set, "sprintId")
	add(p.Parent.Set, "parentId")
	add(p.Release.Set, "releaseId")
	add(p.Labels.Set, "labels")
	add(p.StartDate.Set, "startDate")
	add(p.DueDate.Set, "dueDate")
	return out
}

// patchAnswer is the whole current issue plus the fields that were merged around.
type patchAnswer struct {
	*IssueDetail
	Merged []string `json:"merged"`
}

// checkTransition refuses a status change the project's workflow does not allow. A free project
// allows any; a strict one needs a row in workflow_transitions.
func checkTransition(c *Ctx, project int64, from, to string) error {
	if from == to {
		return nil
	}
	var mode string
	if err := c.DB.QueryRow(`SELECT workflow_mode FROM projects WHERE id=?`, project).Scan(&mode); err != nil {
		return err
	}
	if mode != "strict" {
		return nil
	}
	var n int
	_ = c.DB.QueryRow(`SELECT count(*) FROM workflow_transitions WHERE project=? AND from_status=? AND to_status=?`, project, from, to).Scan(&n)
	if n > 0 {
		return nil
	}
	p := c.Fail(409, "transitionNotAllowed", "The workflow of this project does not allow that move.", "Arbeidsflyten i dette prosjektet tillater ikke den flyttingen.")
	p.Fields["status"] = c.Say("There is no transition from this status to that one.", "Det finnes ingen overgang fra denne statusen til den andre.")
	return p
}

// changedSince lists the fields changed by versions after v, and whether those versions are all
// accounted for by activity rows (a row with version_after 0 is from before the one writer).
func changedSince(db DB, id int64, v, current int) ([]string, bool, error) {
	rows, err := db.Query(`SELECT version_after,field FROM activity WHERE issue=? AND version_after>? AND kind IN ('changed','undone')`, id, v)
	if err != nil {
		return nil, false, err
	}
	defer rows.Close()
	versions := map[int]bool{}
	seen := map[string]bool{}
	for rows.Next() {
		var ver int
		var f string
		if err = rows.Scan(&ver, &f); err != nil {
			return nil, false, err
		}
		versions[ver] = true
		seen[f] = true
	}
	fields := []string{}
	for f := range seen {
		fields = append(fields, f)
	}
	sort.Strings(fields)
	return fields, len(versions) == current-v, rows.Err()
}

func (s *Server) patchIssue(c *Ctx) (any, error) {
	if err := requireAny(c, "issue.edit", "issue.editOwn"); err != nil {
		return nil, err
	}
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in patchBody
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	if err = requireIssueVisible(c, id); err != nil {
		return nil, err
	}
	before, err := loadIssue(c.DB, id)
	if err != nil {
		return nil, err
	}
	if (in.Set == nil) == (in.Undo == nil) {
		return nil, c.Invalid("set", "Send either set or undo.", "Send enten set eller undo.")
	}
	if in.Set != nil && in.Set.Version.Set {
		return nil, c.Invalid("set.version", "The version belongs outside set.", "Versjonen hører utenfor set.")
	}
	// issue.editOwn: the reporter may change the title and the description, nothing else.
	if !c.User.Can("issue.edit") {
		if before.Reporter != c.User.ID || in.Set == nil || in.Set.touchesMoreThanText() {
			return nil, c.Require("issue.edit")
		}
	}
	var archived int
	_ = c.DB.QueryRow(`SELECT archived FROM projects WHERE id=?`, before.Project).Scan(&archived)
	if archived == 1 {
		return nil, c.Fail(409, "projectArchived", "The project is archived. Nothing in it can change.", "Prosjektet er arkivert. Ingenting i det kan endres.")
	}
	if in.Undo != nil {
		return s.undoChange(c, before, *in.Undo)
	}
	if !in.Version.Set || in.Version.Null {
		return nil, c.Invalid("version", "Send the version you edited.", "Send versjonen du redigerte.")
	}
	var merged []string
	if v := in.Version.Value; v != before.Version {
		since, complete, e := changedSince(c.DB, id, v, before.Version)
		if e != nil {
			return nil, e
		}
		if v > before.Version || !complete {
			return nil, conflict(c, id, since)
		}
		mine := map[string]bool{}
		for _, k := range in.Set.keys() {
			mine[k] = true
		}
		var clash []string
		for _, f := range since {
			if mine[f] {
				clash = append(clash, f)
			}
		}
		if len(clash) > 0 {
			return nil, conflict(c, id, clash)
		}
		merged = since
	}
	rec := *before
	rec.Labels = append([]string{}, before.Labels...)
	if bad := applyPatch(c, &rec, *in.Set, false); len(bad) > 0 {
		if merged != nil {
			return nil, conflict(c, id, merged) // the merged record no longer validates
		}
		return nil, invalid(c, bad)
	}
	if err = checkTransition(c, before.Project, before.Status, rec.Status); err != nil {
		return nil, err
	}
	overridden, err := checkWip(c, &rec, before.Status, rec.Status, in.Override, in.Reason)
	if err != nil {
		return nil, err
	}
	diff := changes(c.DB, before, &rec)
	if err = writeIssueFields(c.DB, c, before, &rec, "changed"); err != nil {
		return nil, err
	}
	if overridden {
		if err = auditOverride(c, &rec, rec.Status, in.Reason); err != nil {
			return nil, err
		}
	}
	if err := c.Audit("update", "issue", id, "Updated "+rec.key(), issueChange(c, rec.Project, diff)); err != nil {
		return nil, err
	}
	return answer(c, id, merged)
}

func answer(c *Ctx, id int64, merged []string) (any, error) {
	v, err := visibleDetail(c, id)
	if err != nil {
		return nil, err
	}
	if merged == nil {
		merged = []string{}
	}
	return patchAnswer{v.(*IssueDetail), merged}, nil
}

// undoChange restores the old value of one activity row: the caller's own, under 60 seconds old,
// and still the newest change of the issue. It skips the transition check, because the reverse of
// a strict transition is usually not allowed.
func (s *Server) undoChange(c *Ctx, before *issueRec, activityID int64) (any, error) {
	expired := c.Fail(409, "undoExpired", "This change can no longer be undone.", "Denne endringen kan ikke lenger angres.")
	var actor int64
	var kind, field, old, newv, at string
	var versionAfter int
	err := c.DB.QueryRow(`SELECT actor,kind,field,old_value,new_value,at,version_after FROM activity WHERE id=? AND issue=?`, activityID, before.ID).
		Scan(&actor, &kind, &field, &old, &newv, &at, &versionAfter)
	if err != nil || actor != c.User.ID || kind != "changed" || versionAfter != before.Version {
		return nil, expired
	}
	t, perr := time.Parse(time.RFC3339, at)
	if perr != nil || c.Now().Sub(t) > 60*time.Second {
		return nil, expired
	}
	var p issuePatch
	switch field {
	case "status":
		p.Status = Opt[string]{Set: true, Value: old}
	case "priority":
		p.Priority = Opt[string]{Set: true, Value: old}
	case "title":
		p.Title = Opt[string]{Set: true, Value: old}
	case "description":
		p.Description = Opt[string]{Set: true, Value: old}
	case "type":
		p.Type = Opt[string]{Set: true, Value: old}
	case "startDate":
		p.StartDate = Opt[string]{Set: true, Value: old}
	case "dueDate":
		p.DueDate = Opt[string]{Set: true, Value: old}
	case "estimate":
		p.Estimate = Opt[int]{Set: true, Null: old == ""}
		if n, e := strconv.Atoi(old); e == nil {
			p.Estimate.Value = n
		} else if old != "" {
			return nil, expired
		}
	case "labels":
		names := []string{}
		if old != "" {
			names = strings.Split(old, ", ")
		}
		p.Labels = Opt[[]string]{Set: true, Value: names}
	case "assignee":
		p.Assignee = Opt[int64]{Set: true, Null: old == ""}
		if old != "" && c.DB.QueryRow(`SELECT id FROM users WHERE name=? AND active=1`, old).Scan(&p.Assignee.Value) != nil {
			return nil, expired
		}
	case "sprint":
		p.Sprint = Opt[int64]{Set: true, Null: old == ""}
		if old != "" && c.DB.QueryRow(`SELECT id FROM sprints WHERE name=? AND project=?`, old, before.Project).Scan(&p.Sprint.Value) != nil {
			return nil, expired
		}
	case "release":
		p.Release = Opt[int64]{Set: true, Null: old == ""}
		if old != "" && c.DB.QueryRow(`SELECT id FROM releases WHERE name=? AND project=? AND state='planned'`, old, before.Project).Scan(&p.Release.Value) != nil {
			return nil, expired
		}
	default:
		return nil, expired
	}
	rec := *before
	rec.Labels = append([]string{}, before.Labels...)
	if bad := applyPatch(c, &rec, p, false); len(bad) > 0 {
		return nil, invalid(c, bad)
	}
	if err = writeIssueFields(c.DB, c, before, &rec, "undone"); err != nil {
		return nil, err
	}
	if err := c.Audit("undo", "issue", before.ID, fmt.Sprintf("Undid the change of %s on %s", field, rec.key()), request(c)); err != nil {
		return nil, err
	}
	return answer(c, before.ID, nil)
}

// ---- watching ---------------------------------------------------------------------------------

func (s *Server) watchIssue(c *Ctx) (any, error) {
	return s.setWatch(c, true)
}

func (s *Server) unwatchIssue(c *Ctx) (any, error) {
	return s.setWatch(c, false)
}

// setWatch changes the caller's own watching, never anyone else's.
func (s *Server) setWatch(c *Ctx, on bool) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	if err = requireIssueVisible(c, id); err != nil {
		return nil, err
	}
	if on {
		_, err = c.DB.Exec(`INSERT OR IGNORE INTO watchers(issue,user) VALUES(?,?)`, id, c.User.ID)
	} else {
		_, err = c.DB.Exec(`DELETE FROM watchers WHERE issue=? AND user=?`, id, c.User.ID)
	}
	if err != nil {
		return nil, err
	}
	verb, said := "watch", "Watches "
	if !on {
		verb, said = "unwatch", "Stopped watching "
	}
	if err := c.Audit(verb, "issue", id, said+keyOf(c.DB, id), request(c)); err != nil {
		return nil, err
	}
	return answer(c, id, nil)
}

// ---- what the detail answer adds ------------------------------------------------------------------

type TransitionInfo struct {
	From string `json:"from"`
	To   string `json:"to"`
	Name string `json:"name"`
}

type PersonRef struct {
	ID   int64  `json:"id"`
	Name string `json:"name"`
}

func transitionsOf(db DB, project int64) ([]TransitionInfo, error) {
	rows, err := db.Query(`SELECT from_status,to_status,name FROM workflow_transitions WHERE project=? ORDER BY position,from_status,to_status`, project)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []TransitionInfo{}
	for rows.Next() {
		var t TransitionInfo
		if err = rows.Scan(&t.From, &t.To, &t.Name); err != nil {
			return nil, err
		}
		out = append(out, t)
	}
	return out, rows.Err()
}

func watchersOf(db DB, id int64) ([]PersonRef, error) {
	rows, err := db.Query(`SELECT u.id,u.name FROM watchers w JOIN users u ON u.id=w.user WHERE w.issue=? ORDER BY u.name LIMIT 50`, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []PersonRef{}
	for rows.Next() {
		var p PersonRef
		if err = rows.Scan(&p.ID, &p.Name); err != nil {
			return nil, err
		}
		out = append(out, p)
	}
	return out, rows.Err()
}

// fillDetail adds the parts of screen 7 that need more than the issue's own row.
func fillDetail(db DB, d *IssueDetail) error {
	var err error
	d.DescriptionLinked = d.Description // visibleDetail links the issue keys the caller may see
	var triaged string
	if err = db.QueryRow(`SELECT triaged_at FROM issues WHERE id=?`, d.ID).Scan(&triaged); err != nil {
		return err
	}
	d.Untriaged = triaged == ""
	if err = db.QueryRow(`SELECT workflow_mode,archived FROM projects WHERE id=?`, d.ProjectID).Scan(&d.WorkflowMode, &d.Archived); err != nil {
		return err
	}
	if d.Transitions, err = transitionsOf(db, d.ProjectID); err != nil {
		return err
	}
	if d.Watchers, err = watchersOf(db, d.ID); err != nil {
		return err
	}
	var n int
	if err = db.QueryRow(`SELECT count(*) FROM issue_links l JOIN issues b ON b.id=l.source JOIN workflow_statuses w ON w.project=b.project AND w.key=b.status WHERE l.target=? AND l.kind='blocks' AND w.category<>'done' AND b.deleted_at = ''`, d.ID).Scan(&n); err != nil {
		return err
	}
	d.Blocked = n > 0
	var res, closed, started string
	if err = db.QueryRow(`SELECT resolution,closed_at,started_at FROM issues WHERE id=?`, d.ID).Scan(&res, &closed, &started); err != nil {
		return err
	}
	d.Resolution, d.ClosedAt, d.StartedAt = res, Moment(closed), Moment(started)
	return nil
}
