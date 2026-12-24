package main

import (
	"database/sql"
	"sort"
	"strconv"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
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
	CreatedAt      Moment   `json:"createdAt"`
	UpdatedAt      Moment   `json:"updatedAt"`
}

const issueColumns = `i.id,p.key||'-'||i.number,i.project,p.key,i.number,i.type,i.title,i.status,COALESCE(ws.name,i.status),COALESCE(ws.category,'todo'),i.priority,i.estimate,i.assignee,COALESCE(u.name,''),i.sprint,COALESCE(sp.name,''),i.parent,CASE WHEN pa.id IS NULL THEN '' ELSE p.key||'-'||pa.number END,COALESCE((SELECT group_concat(l.name,',') FROM issue_labels il JOIN labels l ON l.id=il.label WHERE il.issue=i.id),''),i.start_date,i.due_date,i.version,i.created_at,i.updated_at`

const issueTables = `issues i JOIN projects p ON p.id=i.project LEFT JOIN workflow_statuses ws ON ws.project=i.project AND ws.key=i.status LEFT JOIN users u ON u.id=i.assignee LEFT JOIN sprints sp ON sp.id=i.sprint LEFT JOIN issues pa ON pa.id=i.parent`

const issueSelect = `SELECT ` + issueColumns + ` `
const issueFrom = `FROM ` + issueTables + ` `

func scanIssue(rows *sql.Rows) (IssueRow, error) { return scanIssueWith(rows) }

// scanIssueWith scans the issue columns and then any extra columns the query selected after them.
func scanIssueWith(rows *sql.Rows, extra ...any) (IssueRow, error) {
	var r IssueRow
	var assignee, sprint, parent sql.NullInt64
	var priority int
	var labels string
	if err := rows.Scan(append([]any{&r.ID, &r.Key, &r.ProjectID, &r.ProjectKey, &r.Number, &r.Type, &r.Title, &r.Status, &r.StatusName, &r.StatusCategory, &priority, &r.Estimate, &assignee, &r.AssigneeName, &sprint, &r.SprintName, &parent, &r.ParentKey, &labels, &r.StartDate, &r.DueDate, &r.Version, &r.CreatedAt, &r.UpdatedAt}, extra...)...); err != nil {
		return r, err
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
	return r, nil
}

func scanIssues(rows *sql.Rows) ([]IssueRow, error) {
	defer rows.Close()
	out := []IssueRow{}
	for rows.Next() {
		r, err := scanIssue(rows)
		if err != nil {
			return nil, err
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
		return nil, errMissing
	}
	return &list[0], nil
}

var issueSorts = map[string]string{
	"key":      "(p.key||printf('%08d',i.number))",
	"title":    "i.title COLLATE NOCASE",
	"status":   "ws.position",
	"priority": "i.priority",
	"estimate": "i.estimate",
	"assignee": "u.name COLLATE NOCASE",
	"sprint":   "sp.name",
	"due":      "i.due_date",
	"created":  "i.created_at",
	"updated":  "i.updated_at",
	"rank":     "i.rank",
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

func (s *Server) listIssues(c *Ctx) (any, error) {
	w, err := issueFilters(c)
	if err != nil {
		return nil, err
	}
	l := klar.List{Columns: issueColumns, From: issueTables, Sorts: issueSorts, Sort: "updated", Desc: true, Key: "i.id"}
	w.into(&l)
	return paged(c, &l, func(rows *sql.Rows) (any, error) { return scanIssue(rows) })
}

type IssueDetail struct {
	IssueRow
	Description  string       `json:"description"`
	ReleaseID    *int64       `json:"releaseId"`
	ReleaseName  string       `json:"releaseName"`
	ReporterID   int64        `json:"reporterId"`
	ReporterName string       `json:"reporterName"`
	Children     []IssueRow   `json:"children"`
	Comments     int          `json:"commentCount"`
	Workflow     []StatusInfo `json:"workflow"`

	DescriptionLinked string           `json:"descriptionLinked"`
	WorkflowMode      string           `json:"workflowMode"`
	Archived          bool             `json:"archived"`
	Transitions       []TransitionInfo `json:"transitions"`
	Watchers          []PersonRef      `json:"watchers"`
	Blocked           bool             `json:"blocked"`
	Resolution        string           `json:"resolution"`
	StartedAt         Moment           `json:"startedAt"`
	ClosedAt          Moment           `json:"closedAt"`
	Links             []LinkInfo       `json:"links"`
	Untriaged         bool             `json:"untriaged"`
	Deleted           bool             `json:"deleted"`
}

func issueDetail(db DB, id int64) (*IssueDetail, error) {
	row, err := issueByID(db, id)
	if err != nil {
		return nil, err
	}
	d := &IssueDetail{IssueRow: *row, Children: []IssueRow{}, Links: []LinkInfo{}}
	if err = db.QueryRow(`SELECT i.description,i.reporter,u.name,(SELECT count(*) FROM comments WHERE issue=i.id AND deleted_at=''),i.release,COALESCE(r.name,'') FROM issues i JOIN users u ON u.id=i.reporter LEFT JOIN releases r ON r.id=i.release WHERE i.id=?`, id).Scan(&d.Description, &d.ReporterID, &d.ReporterName, &d.Comments, &d.ReleaseID, &d.ReleaseName); err != nil {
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
	if err = fillDetail(db, d); err != nil {
		return nil, err
	}
	return d, nil
}

func (s *Server) getIssue(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	if requireIssueVisible(c, id) != nil {
		return trashedDetail(c, id)
	}
	return visibleDetail(c, id)
}

// visibleDetail answers the issue detail of an issue the caller may see; a guest sees only the
// children that are in their own scope.
func visibleDetail(c *Ctx, id int64) (any, error) {
	if err := requireIssueVisible(c, id); err != nil {
		return nil, err
	}
	d, err := issueDetail(c.DB, id)
	if err != nil {
		return d, err
	}
	d.DescriptionLinked = linkKeys(c, d.Description)
	if err = fillLinks(c, d); err != nil {
		return nil, err
	}
	if c.User.Role != roleGuest {
		return d, nil
	}
	kept := []IssueRow{}
	for _, ch := range d.Children {
		if requireIssueVisible(c, ch.ID) == nil {
			kept = append(kept, ch)
		}
	}
	d.Children = kept
	return d, nil
}

// getIssueByKey resolves WEB-12.
func (s *Server) getIssueByKey(c *Ctx) (any, error) {
	k := strings.ToUpper(c.R.PathValue("key"))
	dash := strings.LastIndex(k, "-")
	if dash < 1 {
		return nil, errMissing
	}
	var id int64
	err := c.DB.QueryRow(`SELECT i.id FROM issues i JOIN projects p ON p.id=i.project WHERE p.key=? AND i.number=?`, k[:dash], k[dash+1:]).Scan(&id)
	if err != nil {
		return nil, errMissing
	}
	if requireIssueVisible(c, id) != nil {
		return trashedDetail(c, id)
	}
	return visibleDetail(c, id)
}
