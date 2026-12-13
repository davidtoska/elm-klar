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

var priorityNames = []string{"", "low", "medium", "high", "urgent"}
var issueTypes = []string{"epic", "story", "task", "bug"}

func priorityValue(name string) int {
	for i, n := range priorityNames {
		if i > 0 && n == name {
			return i
		}
	}
	return 0
}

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

func statusCategory(db DB, project int64, status string) (string, bool) {
	var cat string
	err := db.QueryRow(`SELECT category FROM workflow_statuses WHERE project=? AND key=?`, project, status).Scan(&cat)
	return cat, err == nil
}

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

// ---- reading -----------------------------------------------------------------------------

type IssueRow struct {
	ID             int64    `json:"id"`
	Key            string   `json:"key"`
	ProjectID      int64    `json:"projectId"`
	ProjectKey     string   `json:"projectKey"`
	Number         int      `json:"number"`
	Type           string   `json:"type"`
	Title          string   `json:"title"`
	Status         string   `json:"status"`
	StatusName     string   `json:"statusName"`
	StatusCategory string   `json:"statusCategory"`
	Priority       string   `json:"priority"`
	Estimate       int      `json:"estimate"`
	AssigneeID     *int64   `json:"assigneeId"`
	AssigneeName   string   `json:"assigneeName"`
	SprintID       *int64   `json:"sprintId"`
	SprintName     string   `json:"sprintName"`
	ParentID       *int64   `json:"parentId"`
	ParentKey      string   `json:"parentKey"`
	Labels         []string `json:"labels"`
	StartDate      string   `json:"startDate"`
	DueDate        string   `json:"dueDate"`
	Version        int      `json:"version"`
	CreatedAt      string   `json:"createdAt"`
	UpdatedAt      string   `json:"updatedAt"`
}

const issueSelect = `SELECT i.id,p.key||'-'||i.number,i.project,p.key,i.number,i.type,i.title,i.status,COALESCE(ws.name,i.status),COALESCE(ws.category,'todo'),i.priority,i.estimate,i.assignee,COALESCE(u.name,''),i.sprint,COALESCE(sp.name,''),i.parent,CASE WHEN pa.id IS NULL THEN '' ELSE p.key||'-'||pa.number END,COALESCE((SELECT group_concat(l.name,',') FROM issue_labels il JOIN labels l ON l.id=il.label WHERE il.issue=i.id),''),i.start_date,i.due_date,i.version,i.created_at,i.updated_at `

const issueFrom = `FROM issues i JOIN projects p ON p.id=i.project LEFT JOIN workflow_statuses ws ON ws.project=i.project AND ws.key=i.status LEFT JOIN users u ON u.id=i.assignee LEFT JOIN sprints sp ON sp.id=i.sprint LEFT JOIN issues pa ON pa.id=i.parent `

func scanIssues(rows *sql.Rows) ([]IssueRow, error) {
	defer rows.Close()
	out := []IssueRow{}
	for rows.Next() {
		var r IssueRow
		var assignee, sprint, parent sql.NullInt64
		var priority int
		var labels string
		if err := rows.Scan(&r.ID, &r.Key, &r.ProjectID, &r.ProjectKey, &r.Number, &r.Type, &r.Title, &r.Status, &r.StatusName, &r.StatusCategory, &priority, &r.Estimate, &assignee, &r.AssigneeName, &sprint, &r.SprintName, &parent, &r.ParentKey, &labels, &r.StartDate, &r.DueDate, &r.Version, &r.CreatedAt, &r.UpdatedAt); err != nil {
			return nil, err
		}
		r.Priority = priorityNames[priority]
		if assignee.Valid {
			r.AssigneeID = &assignee.Int64
		}
		if sprint.Valid {
			r.SprintID = &sprint.Int64
		}
		if parent.Valid {
			r.ParentID = &parent.Int64
		}
		r.Labels = []string{}
		if labels != "" {
			r.Labels = strings.Split(labels, ",")
			sort.Strings(r.Labels)
		}
		out = append(out, r)
	}
	return out, rows.Err()
}

func issueByID(db DB, id int64) (*IssueRow, error) {
	rows, err := db.Query(issueSelect+issueFrom+`WHERE i.id=?`, id)
	if err != nil {
		return nil, err
	}
	list, err := scanIssues(rows)
	if err != nil {
		return nil, err
	}
	if len(list) == 0 {
		return nil, errNotFound
	}
	return &list[0], nil
}

var issueSorts = map[string]string{
	"key":      "(p.key||printf('%08d',i.number))",
	"title":    "i.title COLLATE NOCASE",
	"type":     "i.type",
	"status":   "ws.position",
	"priority": "i.priority",
	"estimate": "i.estimate",
	"assignee": "u.name COLLATE NOCASE",
	"sprint":   "sp.name",
	"due":      "i.due_date",
	"created":  "i.created_at",
	"updated":  "i.updated_at",
}

// projectID accepts a numeric id or a project key such as WEB.
func projectID(db DB, v string) (int64, bool) {
	if v == "" {
		return 0, false
	}
	var id int64
	if n, err := strconv.ParseInt(v, 10, 64); err == nil {
		if db.QueryRow(`SELECT id FROM projects WHERE id=?`, n).Scan(&id) == nil {
			return id, true
		}
		return -1, true
	}
	if db.QueryRow(`SELECT id FROM projects WHERE key=?`, strings.ToUpper(v)).Scan(&id) == nil {
		return id, true
	}
	return -1, true
}

func (c *Ctx) issueFilters() *where {
	w := &where{}
	if v, ok := projectID(c.db, c.q("project")); ok {
		w.add("i.project=?", v)
	}
	w.in("i.status", c.csv("status"))
	w.in("i.type", c.csv("type"))
	if pr := c.csv("priority"); len(pr) > 0 {
		vals := []string{}
		for _, n := range pr {
			vals = append(vals, strconv.Itoa(priorityValue(n)))
		}
		w.in("i.priority", vals)
	}
	if as := c.csv("assignee"); len(as) > 0 {
		ids := []string{}
		none := false
		for _, a := range as {
			switch a {
			case "none":
				none = true
			case "me":
				ids = append(ids, strconv.FormatInt(c.actor.ID, 10))
			default:
				ids = append(ids, a)
			}
		}
		cond := ""
		var args []any
		if len(ids) > 0 {
			cond = "i.assignee IN (" + placeholders(len(ids)) + ")"
			for _, id := range ids {
				args = append(args, id)
			}
		}
		if none {
			if cond != "" {
				cond += " OR "
			}
			cond += "i.assignee IS NULL"
		}
		w.add("("+cond+")", args...)
	}
	if sp := c.csv("sprint"); len(sp) > 0 {
		ids := []string{}
		none := false
		for _, s := range sp {
			if s == "none" {
				none = true
			} else {
				ids = append(ids, s)
			}
		}
		cond := ""
		var args []any
		if len(ids) > 0 {
			cond = "i.sprint IN (" + placeholders(len(ids)) + ")"
			for _, id := range ids {
				args = append(args, id)
			}
		}
		if none {
			if cond != "" {
				cond += " OR "
			}
			cond += "i.sprint IS NULL"
		}
		w.add("("+cond+")", args...)
	}
	if labels := c.csv("label"); len(labels) > 0 {
		args := make([]any, len(labels))
		for i, l := range labels {
			args[i] = l
		}
		w.add("EXISTS(SELECT 1 FROM issue_labels il JOIN labels l ON l.id=il.label WHERE il.issue=i.id AND l.name IN ("+placeholders(len(labels))+"))", args...)
	}
	if v := c.q("parent"); v != "" {
		if v == "none" {
			w.add("i.parent IS NULL")
		} else {
			w.add("i.parent=?", v)
		}
	}
	switch c.q("open") {
	case "1", "true":
		w.add("COALESCE(ws.category,'todo')<>'done'")
	case "0", "false":
		w.add("ws.category='done'")
	}
	if c.q("overdue") == "1" {
		w.add("i.due_date<>'' AND i.due_date<? AND COALESCE(ws.category,'todo')<>'done'", c.asOf())
	}
	if q := c.q("q"); q != "" {
		w.add(`(i.title LIKE ? ESCAPE '\' OR (p.key||'-'||i.number) LIKE ? ESCAPE '\')`, likePattern(q), likePattern(q))
	}
	return w
}

// asOf is the data clock: the date of the newest issue change. Demo data is anchored in time,
// so charts and "overdue" are measured from there and not from the wall clock.
func (c *Ctx) asOf() string {
	var v sql.NullString
	_ = c.db.QueryRow(`SELECT MAX(substr(updated_at,1,10)) FROM issues`).Scan(&v)
	if v.Valid {
		return v.String
	}
	return "1970-01-01"
}

func (s *Server) listIssues(c *Ctx) (any, error) {
	w := c.issueFilters()
	pg := c.paging(50)
	var total int
	if err := c.db.QueryRow(`SELECT count(*) `+issueFrom+w.sql(), w.args...).Scan(&total); err != nil {
		return nil, err
	}
	order := c.sortClause(issueSorts, "i.updated_at DESC, i.id DESC")
	args := append(append([]any{}, w.args...), pg.Size, pg.Offset)
	rows, err := c.db.Query(issueSelect+issueFrom+w.sql()+" ORDER BY "+order+" LIMIT ? OFFSET ?", args...)
	if err != nil {
		return nil, err
	}
	items, err := scanIssues(rows)
	if err != nil {
		return nil, err
	}
	return Page{Items: items, Total: total, Page: pg.Page, PageSize: pg.Size}, nil
}

type StatusInfo struct {
	Key      string `json:"key"`
	Name     string `json:"name"`
	Category string `json:"category"`
	Position int    `json:"position"`
}

func workflowOf(db DB, project int64) ([]StatusInfo, error) {
	rows, err := db.Query(`SELECT key,name,category,position FROM workflow_statuses WHERE project=? ORDER BY position`, project)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []StatusInfo{}
	for rows.Next() {
		var s StatusInfo
		if err = rows.Scan(&s.Key, &s.Name, &s.Category, &s.Position); err != nil {
			return nil, err
		}
		out = append(out, s)
	}
	return out, rows.Err()
}

type IssueDetail struct {
	IssueRow
	Description  string       `json:"description"`
	ReporterID   int64        `json:"reporterId"`
	ReporterName string       `json:"reporterName"`
	Children     []IssueRow   `json:"children"`
	Comments     int          `json:"commentCount"`
	Workflow     []StatusInfo `json:"workflow"`
}

func issueDetail(db DB, id int64) (*IssueDetail, error) {
	row, err := issueByID(db, id)
	if err != nil {
		return nil, err
	}
	d := &IssueDetail{IssueRow: *row, Children: []IssueRow{}}
	if err = db.QueryRow(`SELECT i.description,i.reporter,u.name,(SELECT count(*) FROM comments WHERE issue=i.id) FROM issues i JOIN users u ON u.id=i.reporter WHERE i.id=?`, id).Scan(&d.Description, &d.ReporterID, &d.ReporterName, &d.Comments); err != nil {
		return nil, err
	}
	rows, err := db.Query(issueSelect+issueFrom+`WHERE i.parent=? ORDER BY i.number LIMIT 300`, id)
	if err != nil {
		return nil, err
	}
	if d.Children, err = scanIssues(rows); err != nil {
		return nil, err
	}
	if d.Workflow, err = workflowOf(db, row.ProjectID); err != nil {
		return nil, err
	}
	return d, nil
}

func (s *Server) getIssue(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	return issueDetail(c.db, id)
}

// getIssueByKey resolves WEB-12.
func (s *Server) getIssueByKey(c *Ctx) (any, error) {
	k := strings.ToUpper(c.r.PathValue("key"))
	dash := strings.LastIndex(k, "-")
	if dash < 1 {
		return nil, errNotFound
	}
	var id int64
	err := c.db.QueryRow(`SELECT i.id FROM issues i JOIN projects p ON p.id=i.project WHERE p.key=? AND i.number=?`, k[:dash], k[dash+1:]).Scan(&id)
	if err != nil {
		return nil, errNotFound
	}
	return issueDetail(c.db, id)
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
	return &Problem{Status: 409, Code: "version_conflict", Message: "Someone else changed this issue. Review the current version and apply your change again.", Fields: map[string]string{"version": "The issue changed after you opened it."}, Current: cur}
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
		return 0, nil, fieldError("ids", "Select at least one issue.")
	}
	if len(in.IDs) > 500 {
		return 0, nil, fieldError("ids", "Change at most 500 issues at a time.")
	}
	pt := in.Patch
	if !pt.Status.Set && !pt.Priority.Set && !pt.Assignee.Set && !pt.Sprint.Set && len(pt.AddLabels) == 0 && len(pt.RemoveLabels) == 0 {
		return 0, nil, fieldError("patch", "Choose what to change.")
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
			failures = append(failures, BulkFailure{ID: id, Fields: map[string]string{"id": "That issue does not exist."}})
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
		if bad := applyPatch(c.db, &rec, p, false); len(bad) > 0 {
			failures = append(failures, BulkFailure{ID: id, Key: before.key(), Fields: bad})
			continue
		}
		if len(changes(c.db, before, &rec)) == 0 {
			continue
		}
		if err = saveIssue(c.db, c, before, &rec); err != nil {
			return 0, nil, err
		}
		updated++
		c.note("update", "issue", id, "Bulk updated "+rec.key())
	}
	if len(failures) > 0 {
		return 0, nil, &Problem{Status: 422, Code: "validation", Message: fmt.Sprintf("%d of %d issues cannot take this change. Nothing was changed.", len(failures), len(seen)), Fields: map[string]string{}, Failures: failures}
	}
	return 200, map[string]any{"updated": updated, "requested": len(seen)}, nil
}

// ---- comments and history ---------------------------------------------------------------------

type CommentRow struct {
	ID         int64  `json:"id"`
	IssueID    int64  `json:"issueId"`
	AuthorID   int64  `json:"authorId"`
	AuthorName string `json:"authorName"`
	Body       string `json:"body"`
	CreatedAt  string `json:"createdAt"`
}

func (s *Server) listComments(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	pg := c.paging(50)
	var total int
	if err = c.db.QueryRow(`SELECT count(*) FROM comments WHERE issue=?`, id).Scan(&total); err != nil {
		return nil, err
	}
	rows, err := c.db.Query(`SELECT c.id,c.issue,c.author,u.name,c.body,c.created_at FROM comments c JOIN users u ON u.id=c.author WHERE c.issue=? ORDER BY c.id LIMIT ? OFFSET ?`, id, pg.Size, pg.Offset)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []CommentRow{}
	for rows.Next() {
		var r CommentRow
		if err = rows.Scan(&r.ID, &r.IssueID, &r.AuthorID, &r.AuthorName, &r.Body, &r.CreatedAt); err != nil {
			return nil, err
		}
		items = append(items, r)
	}
	return Page{Items: items, Total: total, Page: pg.Page, PageSize: pg.Size}, rows.Err()
}

func (s *Server) addComment(c *Ctx) (int, any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return 0, nil, err
	}
	var in struct {
		Body string `json:"body"`
	}
	if err = c.decode(&in); err != nil {
		return 0, nil, err
	}
	rec, err := loadIssue(c.db, id)
	if err != nil {
		return 0, nil, err
	}
	body := strings.TrimSpace(in.Body)
	switch {
	case body == "":
		return 0, nil, fieldError("body", "Write a comment.")
	case utf8.RuneCountInString(body) > 5000:
		return 0, nil, fieldError("body", "Use at most 5 000 characters.")
	}
	stamp := now()
	res, err := c.db.Exec(`INSERT INTO comments(issue,author,body,created_at) VALUES(?,?,?,?)`, id, c.actor.ID, body, stamp)
	if err != nil {
		return 0, nil, err
	}
	cid, _ := res.LastInsertId()
	if _, err = c.db.Exec(`INSERT INTO activity(issue,actor,kind,field,old_value,new_value,at) VALUES(?,?,'commented','','','',?)`, id, c.actor.ID, stamp); err != nil {
		return 0, nil, err
	}
	c.note("create", "comment", cid, "Commented on "+rec.key())
	return 201, CommentRow{ID: cid, IssueID: id, AuthorID: c.actor.ID, AuthorName: c.actor.Name, Body: body, CreatedAt: stamp}, nil
}

type ActivityRow struct {
	ID         int64  `json:"id"`
	IssueID    int64  `json:"issueId"`
	IssueKey   string `json:"issueKey"`
	IssueTitle string `json:"issueTitle"`
	ActorID    int64  `json:"actorId"`
	ActorName  string `json:"actorName"`
	Kind       string `json:"kind"`
	Field      string `json:"field"`
	OldValue   string `json:"oldValue"`
	NewValue   string `json:"newValue"`
	At         string `json:"at"`
}

const activitySelect = `SELECT a.id,a.issue,p.key||'-'||i.number,i.title,a.actor,u.name,a.kind,a.field,a.old_value,a.new_value,a.at FROM activity a JOIN issues i ON i.id=a.issue JOIN projects p ON p.id=i.project JOIN users u ON u.id=a.actor `

func scanActivity(rows *sql.Rows) ([]ActivityRow, error) {
	defer rows.Close()
	out := []ActivityRow{}
	for rows.Next() {
		var r ActivityRow
		if err := rows.Scan(&r.ID, &r.IssueID, &r.IssueKey, &r.IssueTitle, &r.ActorID, &r.ActorName, &r.Kind, &r.Field, &r.OldValue, &r.NewValue, &r.At); err != nil {
			return nil, err
		}
		out = append(out, r)
	}
	return out, rows.Err()
}

func (s *Server) issueActivity(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	pg := c.paging(50)
	var total int
	if err = c.db.QueryRow(`SELECT count(*) FROM activity WHERE issue=?`, id).Scan(&total); err != nil {
		return nil, err
	}
	rows, err := c.db.Query(activitySelect+`WHERE a.issue=? ORDER BY a.id DESC LIMIT ? OFFSET ?`, id, pg.Size, pg.Offset)
	if err != nil {
		return nil, err
	}
	items, err := scanActivity(rows)
	return Page{Items: items, Total: total, Page: pg.Page, PageSize: pg.Size}, err
}

// workspaceActivity is the feed of the whole workspace, newest first.
func (s *Server) workspaceActivity(c *Ctx) (any, error) {
	w := &where{}
	if v, ok := projectID(c.db, c.q("project")); ok {
		w.add("i.project=?", v)
	}
	if v := c.q("actor"); v != "" {
		if v == "me" {
			v = strconv.FormatInt(c.actor.ID, 10)
		}
		w.add("a.actor=?", v)
	}
	w.in("a.kind", c.csv("kind"))
	pg := c.paging(50)
	var total int
	if err := c.db.QueryRow(`SELECT count(*) FROM activity a JOIN issues i ON i.id=a.issue`+w.sql(), w.args...).Scan(&total); err != nil {
		return nil, err
	}
	args := append(append([]any{}, w.args...), pg.Size, pg.Offset)
	rows, err := c.db.Query(activitySelect+w.sql()+` ORDER BY a.id DESC LIMIT ? OFFSET ?`, args...)
	if err != nil {
		return nil, err
	}
	items, err := scanActivity(rows)
	return Page{Items: items, Total: total, Page: pg.Page, PageSize: pg.Size}, err
}
