package main

import (
	"database/sql"
	"sort"
	"strconv"
	"strings"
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
	w.scopeIssues(c, "i")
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
	rows, err := db.Query(issueSelect+issueFrom+`WHERE i.parent=? AND i.deleted_at = '' ORDER BY i.number LIMIT 300`, id)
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
	return c.visibleDetail(id)
}

// visibleDetail answers the issue detail of an issue the caller may see; a guest sees only the
// children that are in their own scope.
func (c *Ctx) visibleDetail(id int64) (any, error) {
	if err := c.requireIssueVisible(id); err != nil {
		return nil, err
	}
	d, err := issueDetail(c.db, id)
	if err != nil || c.actor.Role != roleGuest {
		return d, err
	}
	kept := []IssueRow{}
	for _, ch := range d.Children {
		if c.requireIssueVisible(ch.ID) == nil {
			kept = append(kept, ch)
		}
	}
	d.Children = kept
	return d, nil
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
	return c.visibleDetail(id)
}
