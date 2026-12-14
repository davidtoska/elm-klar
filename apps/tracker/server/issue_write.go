package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"sort"
	"strconv"
	"strings"
	"unicode/utf8"
)

// Opt tells a missing JSON field from an explicit null.
type Opt[T any] struct {
	Set, Null bool
	Value     T
}

func (o *Opt[T]) UnmarshalJSON(b []byte) error {
	o.Set = true
	if string(b) == "null" {
		o.Null = true
		return nil
	}
	return json.Unmarshal(b, &o.Value)
}

// issuePatch carries the fields of a create or an update. Only the fields present change.
type issuePatch struct {
	Project     Opt[int64]    `json:"projectId"`
	Type        Opt[string]   `json:"type"`
	Title       Opt[string]   `json:"title"`
	Description Opt[string]   `json:"description"`
	Status      Opt[string]   `json:"status"`
	Priority    Opt[string]   `json:"priority"`
	Estimate    Opt[int]      `json:"estimate"`
	Assignee    Opt[int64]    `json:"assigneeId"`
	Sprint      Opt[int64]    `json:"sprintId"`
	Parent      Opt[int64]    `json:"parentId"`
	Labels      Opt[[]string] `json:"labels"`
	StartDate   Opt[string]   `json:"startDate"`
	DueDate     Opt[string]   `json:"dueDate"`
	Version     Opt[int]      `json:"version"`
}

// touchesMoreThanText reports whether the patch sets anything besides title, description and version.
func (p issuePatch) touchesMoreThanText() bool {
	return p.Project.Set || p.Type.Set || p.Status.Set || p.Priority.Set || p.Estimate.Set || p.Assignee.Set ||
		p.Sprint.Set || p.Parent.Set || p.Labels.Set || p.StartDate.Set || p.DueDate.Set
}

type issueRec struct {
	ID, Project             int64
	Number                  int
	Type, Title, Desc       string
	Status                  string
	Priority, Estimate      int
	Assignee, Sprint, Par   sql.NullInt64
	Reporter                int64
	Start, Due              string
	Version                 int
	Created, Updated        string
	Labels                  []string
	statusCategory, project string
}

func loadIssue(db DB, id int64) (*issueRec, error) {
	var r issueRec
	err := db.QueryRow(`SELECT i.id,i.project,p.key,i.number,i.type,i.title,i.description,i.status,i.priority,i.estimate,i.assignee,i.sprint,i.parent,i.reporter,i.start_date,i.due_date,i.version,i.created_at,i.updated_at FROM issues i JOIN projects p ON p.id=i.project WHERE i.id=?`, id).
		Scan(&r.ID, &r.Project, &r.project, &r.Number, &r.Type, &r.Title, &r.Desc, &r.Status, &r.Priority, &r.Estimate, &r.Assignee, &r.Sprint, &r.Par, &r.Reporter, &r.Start, &r.Due, &r.Version, &r.Created, &r.Updated)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, errNotFound
	}
	if err != nil {
		return nil, err
	}
	rows, err := db.Query(`SELECT l.name FROM issue_labels il JOIN labels l ON l.id=il.label WHERE il.issue=? ORDER BY l.name`, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var n string
		if err = rows.Scan(&n); err != nil {
			return nil, err
		}
		r.Labels = append(r.Labels, n)
	}
	return &r, rows.Err()
}

func (r *issueRec) key() string { return fmt.Sprintf("%s-%d", r.project, r.Number) }

func oneOf(v string, allowed []string) bool {
	for _, a := range allowed {
		if a == v {
			return true
		}
	}
	return false
}

// applyPatch validates a patch against the domain rules and applies it to rec.
// It returns a message per field name; nothing is written.
func applyPatch(db DB, rec *issueRec, p issuePatch, creating bool) map[string]string {
	bad := map[string]string{}
	if p.Project.Set && !creating && p.Project.Value != rec.Project {
		bad["projectId"] = "An issue cannot move to another project."
	}
	if p.Type.Set {
		if !oneOf(p.Type.Value, issueTypes) {
			bad["type"] = "Choose epic, story, task or bug."
		} else {
			rec.Type = p.Type.Value
		}
	}
	if p.Title.Set {
		t := strings.TrimSpace(p.Title.Value)
		switch {
		case t == "":
			bad["title"] = "Enter a title."
		case utf8.RuneCountInString(t) > 200:
			bad["title"] = "Use at most 200 characters."
		default:
			rec.Title = t
		}
	} else if creating {
		bad["title"] = "Enter a title."
	}
	if p.Description.Set {
		if utf8.RuneCountInString(p.Description.Value) > 20000 {
			bad["description"] = "Use at most 20 000 characters."
		} else {
			rec.Desc = p.Description.Value
		}
	}
	if p.Status.Set {
		if _, ok := statusCategory(db, rec.Project, p.Status.Value); !ok {
			bad["status"] = "That status is not in the project's workflow."
		} else {
			rec.Status = p.Status.Value
		}
	}
	if p.Priority.Set {
		if v := priorityValue(p.Priority.Value); v == 0 {
			bad["priority"] = "Choose low, medium, high or urgent."
		} else {
			rec.Priority = v
		}
	}
	if p.Estimate.Set {
		if p.Estimate.Null || p.Estimate.Value < 0 || p.Estimate.Value > 100 {
			bad["estimate"] = "Enter whole points from 0 to 100."
		} else {
			rec.Estimate = p.Estimate.Value
		}
	}
	if p.Assignee.Set {
		if p.Assignee.Null {
			rec.Assignee = sql.NullInt64{}
		} else {
			var n int
			_ = db.QueryRow(`SELECT count(*) FROM users WHERE id=? AND active=1`, p.Assignee.Value).Scan(&n)
			if n == 0 {
				bad["assigneeId"] = "That person does not exist."
			} else {
				rec.Assignee = sql.NullInt64{Int64: p.Assignee.Value, Valid: true}
			}
		}
	}
	if p.Sprint.Set {
		if p.Sprint.Null {
			rec.Sprint = sql.NullInt64{}
		} else {
			var project int64
			var state string
			err := db.QueryRow(`SELECT project,state FROM sprints WHERE id=?`, p.Sprint.Value).Scan(&project, &state)
			switch {
			case err != nil:
				bad["sprintId"] = "That sprint does not exist."
			case project != rec.Project:
				bad["sprintId"] = "That sprint belongs to another project."
			case state == "closed" && !(rec.Sprint.Valid && rec.Sprint.Int64 == p.Sprint.Value):
				bad["sprintId"] = "A closed sprint cannot take issues."
			default:
				rec.Sprint = sql.NullInt64{Int64: p.Sprint.Value, Valid: true}
			}
		}
	}
	if p.Parent.Set {
		if p.Parent.Null {
			rec.Par = sql.NullInt64{}
		} else {
			var project int64
			var typ string
			err := db.QueryRow(`SELECT project,type FROM issues WHERE id=?`, p.Parent.Value).Scan(&project, &typ)
			switch {
			case err != nil:
				bad["parentId"] = "That epic does not exist."
			case p.Parent.Value == rec.ID:
				bad["parentId"] = "An issue cannot be its own parent."
			case project != rec.Project:
				bad["parentId"] = "The epic belongs to another project."
			case typ != "epic":
				bad["parentId"] = "The parent must be an epic."
			default:
				rec.Par = sql.NullInt64{Int64: p.Parent.Value, Valid: true}
			}
		}
	}
	if rec.Type == "epic" && rec.Par.Valid {
		bad["parentId"] = "An epic cannot have a parent."
	}
	if p.StartDate.Set {
		if p.StartDate.Value != "" {
			if _, ok := parseDate(p.StartDate.Value); !ok {
				bad["startDate"] = "Use the form 2026-03-31."
			}
		}
		rec.Start = p.StartDate.Value
	}
	if p.DueDate.Set {
		if p.DueDate.Value != "" {
			if _, ok := parseDate(p.DueDate.Value); !ok {
				bad["dueDate"] = "Use the form 2026-03-31."
			}
		}
		rec.Due = p.DueDate.Value
	}
	if _, bs := bad["startDate"]; !bs {
		if _, bd := bad["dueDate"]; !bd && rec.Start != "" && rec.Due != "" && rec.Due < rec.Start {
			bad["dueDate"] = "The due date is before the start date."
		}
	}
	if p.Labels.Set {
		names := []string{}
		seen := map[string]bool{}
		if !p.Labels.Null {
			for _, n := range p.Labels.Value {
				n = strings.TrimSpace(n)
				if n == "" || seen[n] {
					continue
				}
				var c int
				_ = db.QueryRow(`SELECT count(*) FROM labels WHERE project=? AND name=?`, rec.Project, n).Scan(&c)
				if c == 0 {
					bad["labels"] = "The label \"" + n + "\" does not exist in this project."
					break
				}
				seen[n] = true
				names = append(names, n)
			}
		}
		sort.Strings(names)
		rec.Labels = names
	}
	if creating && rec.Status == "" {
		_ = db.QueryRow(`SELECT key FROM workflow_statuses WHERE project=? ORDER BY position LIMIT 1`, rec.Project).Scan(&rec.Status)
	}
	if _, has := bad["status"]; !has && rec.Type == "epic" {
		if cat, _ := statusCategory(db, rec.Project, rec.Status); cat == "done" && !creating {
			var open int
			_ = db.QueryRow(`SELECT count(*) FROM issues c JOIN workflow_statuses w ON w.project=c.project AND w.key=c.status WHERE c.parent=? AND w.category<>'done'`, rec.ID).Scan(&open)
			if open > 0 {
				bad["status"] = fmt.Sprintf("%d issue(s) in this epic are still open.", open)
			}
		}
	}
	if p.Type.Set && !creating && p.Type.Value != "epic" {
		var children int
		_ = db.QueryRow(`SELECT count(*) FROM issues WHERE parent=?`, rec.ID).Scan(&children)
		if children > 0 {
			bad["type"] = "An epic with children cannot change type."
		}
	}
	return bad
}

// ---- writing -----------------------------------------------------------------------------

func writeLabels(db DB, rec *issueRec) error {
	if _, err := db.Exec(`DELETE FROM issue_labels WHERE issue=?`, rec.ID); err != nil {
		return err
	}
	for _, n := range rec.Labels {
		if _, err := db.Exec(`INSERT INTO issue_labels(issue,label) SELECT ?,id FROM labels WHERE project=? AND name=?`, rec.ID, rec.Project, n); err != nil {
			return err
		}
	}
	return nil
}

func label(db DB, query string, id sql.NullInt64) string {
	if !id.Valid {
		return ""
	}
	var s string
	_ = db.QueryRow(query, id.Int64).Scan(&s)
	return s
}

// changes lists the field-level differences that go into the activity history.
func changes(db DB, before, after *issueRec) [][3]string {
	var out [][3]string
	add := func(field, a, b string) {
		if a != b {
			out = append(out, [3]string{field, a, b})
		}
	}
	add("type", before.Type, after.Type)
	add("title", before.Title, after.Title)
	if before.Desc != after.Desc {
		out = append(out, [3]string{"description", "", ""})
	}
	add("status", before.Status, after.Status)
	add("priority", priorityNames[before.Priority], priorityNames[after.Priority])
	add("estimate", strconv.Itoa(before.Estimate), strconv.Itoa(after.Estimate))
	add("assignee", label(db, `SELECT name FROM users WHERE id=?`, before.Assignee), label(db, `SELECT name FROM users WHERE id=?`, after.Assignee))
	add("sprint", label(db, `SELECT name FROM sprints WHERE id=?`, before.Sprint), label(db, `SELECT name FROM sprints WHERE id=?`, after.Sprint))
	add("parent", label(db, `SELECT p.key||'-'||i.number FROM issues i JOIN projects p ON p.id=i.project WHERE i.id=?`, before.Par), label(db, `SELECT p.key||'-'||i.number FROM issues i JOIN projects p ON p.id=i.project WHERE i.id=?`, after.Par))
	add("startDate", before.Start, after.Start)
	add("dueDate", before.Due, after.Due)
	add("labels", strings.Join(before.Labels, ", "), strings.Join(after.Labels, ", "))
	return out
}

func saveIssue(db DB, c *Ctx, before, rec *issueRec) error {
	stamp := now()
	rec.Version = before.Version + 1
	rec.Updated = stamp
	_, err := db.Exec(`UPDATE issues SET type=?,title=?,description=?,status=?,priority=?,estimate=?,assignee=?,sprint=?,parent=?,start_date=?,due_date=?,version=?,updated_at=? WHERE id=?`,
		rec.Type, rec.Title, rec.Desc, rec.Status, rec.Priority, rec.Estimate, nullInt(rec.Assignee), nullInt(rec.Sprint), nullInt(rec.Par), rec.Start, rec.Due, rec.Version, stamp, rec.ID)
	if err != nil {
		return err
	}
	if err = writeLabels(db, rec); err != nil {
		return err
	}
	for _, ch := range changes(db, before, rec) {
		if _, err = db.Exec(`INSERT INTO activity(issue,actor,kind,field,old_value,new_value,at) VALUES(?,?,'changed',?,?,?,?)`, rec.ID, c.actor.ID, ch[0], ch[1], ch[2], stamp); err != nil {
			return err
		}
	}
	return nil
}

func (s *Server) createIssue(c *Ctx) (int, any, error) {
	var p issuePatch
	if err := c.decode(&p); err != nil {
		return 0, nil, err
	}
	if p.Version.Set {
		return 0, nil, fieldError("version", "A new issue has no version.")
	}
	if !p.Project.Set || p.Project.Null {
		return 0, nil, fieldError("projectId", "Choose a project.")
	}
	var n int
	var key string
	err := c.db.QueryRow(`SELECT next_number,key FROM projects WHERE id=? AND archived=0`, p.Project.Value).Scan(&n, &key)
	if err != nil {
		return 0, nil, fieldError("projectId", "That project does not exist or is archived.")
	}
	rec := &issueRec{Project: p.Project.Value, Number: n, Type: "task", Priority: 2, Reporter: c.actor.ID, project: key}
	if bad := applyPatch(c.db, rec, p, true); len(bad) > 0 {
		return 0, nil, invalid(bad)
	}
	stamp := now()
	res, err := c.db.Exec(`INSERT INTO issues(project,number,type,title,description,status,priority,estimate,assignee,reporter,sprint,parent,start_date,due_date,version,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,1,?,?)`,
		rec.Project, n, rec.Type, rec.Title, rec.Desc, rec.Status, rec.Priority, rec.Estimate, nullInt(rec.Assignee), rec.Reporter, nullInt(rec.Sprint), nullInt(rec.Par), rec.Start, rec.Due, stamp, stamp)
	if err != nil {
		return 0, nil, err
	}
	rec.ID, _ = res.LastInsertId()
	if _, err = c.db.Exec(`UPDATE projects SET next_number=next_number+1 WHERE id=?`, rec.Project); err != nil {
		return 0, nil, err
	}
	if err = writeLabels(c.db, rec); err != nil {
		return 0, nil, err
	}
	if _, err = c.db.Exec(`INSERT INTO activity(issue,actor,kind,field,old_value,new_value,at) VALUES(?,?,'created','','',?,?)`, rec.ID, c.actor.ID, rec.Title, stamp); err != nil {
		return 0, nil, err
	}
	c.note("create", "issue", rec.ID, fmt.Sprintf("Created %s-%d %s", key, n, rec.Title))
	d, err := issueDetail(c.db, rec.ID)
	return 201, d, err
}

func conflict(db DB, id int64) error {
	cur, _ := issueDetail(db, id)
	return &Problem{Status: 409, Code: "conflict", Message: "Someone else changed this issue. Review the current version and apply your change again.", Fields: map[string]string{"version": "The issue changed after you opened it."}, Current: cur}
}

func (s *Server) updateIssue(c *Ctx) (int, any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return 0, nil, err
	}
	var p issuePatch
	if err = c.decode(&p); err != nil {
		return 0, nil, err
	}
	before, err := loadIssue(c.db, id)
	if err != nil {
		return 0, nil, err
	}
	if !c.actor.can("issue.edit") {
		// issue.editOwn: the reporter may change the title and the description, nothing else.
		if before.Reporter != c.actor.ID || p.touchesMoreThanText() {
			return 0, nil, forbiddenFor(c.actor, []string{"issue.edit"})
		}
	}
	if !p.Version.Set || p.Version.Null {
		return 0, nil, fieldError("version", "Send the version you edited.")
	}
	if p.Version.Value != before.Version {
		return 0, nil, conflict(c.db, id)
	}
	rec := *before
	rec.Labels = append([]string{}, before.Labels...)
	if bad := applyPatch(c.db, &rec, p, false); len(bad) > 0 {
		return 0, nil, invalid(bad)
	}
	if err = saveIssue(c.db, c, before, &rec); err != nil {
		return 0, nil, err
	}
	c.note("update", "issue", id, "Updated "+rec.key())
	d, err := issueDetail(c.db, id)
	return 200, d, err
}

func (s *Server) deleteIssue(c *Ctx) (int, any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return 0, nil, err
	}
	rec, err := loadIssue(c.db, id)
	if err != nil {
		return 0, nil, err
	}
	var children int
	_ = c.db.QueryRow(`SELECT count(*) FROM issues WHERE parent=?`, id).Scan(&children)
	if children > 0 {
		return 0, nil, fieldError("id", fmt.Sprintf("%s still has %d child issue(s). Move or delete them first.", rec.key(), children))
	}
	if _, err = c.db.Exec(`DELETE FROM issues WHERE id=?`, id); err != nil {
		return 0, nil, err
	}
	c.note("delete", "issue", id, "Deleted "+rec.key()+" "+rec.Title)
	return 204, nil, nil
}
