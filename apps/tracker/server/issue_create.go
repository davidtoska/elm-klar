package main

import (
	"database/sql"
	"fmt"
	"net/http"
)

// createIssue answers POST /api/issues. A row of an import (import.go) goes through the same
// insertIssue, so both obey the same rules and leave the same traces.
func (s *Server) createIssue(c *Ctx) (any, error) {
	var p issuePatch
	if err := c.Decode(&p); err != nil {
		return nil, err
	}
	if p.Version.Set {
		return nil, c.Invalid("version", "A new issue has no version.", "En ny sak har ingen versjon.")
	}
	if c.User.Role == roleGuest && (p.Status.Set || p.Priority.Set || p.Estimate.Set || p.Assignee.Set || p.Sprint.Set || p.Parent.Set || p.Release.Set || p.Labels.Set || p.StartDate.Set || p.DueDate.Set) {
		// A customer writes a request: project, type, title and description. Planning is the team's.
		return nil, c.Require("issue.edit")
	}
	if !p.Project.Set || p.Project.Null {
		return nil, c.Invalid("projectId", "Choose a project.", "Velg et prosjekt.")
	}
	if err := requireWritable(c, p.Project.Value); err != nil {
		return nil, err
	}
	var key string
	// A project the caller cannot see (a private one, or any but a guest's own) answers like a missing one.
	vis, visArgs := visibleProjects(c, "p")
	err := c.DB.QueryRow(`SELECT key FROM projects p WHERE p.id=? AND p.archived=0 AND `+vis, append([]any{p.Project.Value}, visArgs...)...).Scan(&key)
	if err != nil {
		return nil, c.Invalid("projectId", "That project does not exist or is archived.", "Prosjektet finnes ikke eller er arkivert.")
	}
	rec := newIssue(c, p.Project.Value, key)
	if bad := applyPatch(c, rec, p, true); len(bad) > 0 {
		return nil, invalid(c, bad)
	}
	if err = insertIssue(c, rec, c.User.Role == roleGuest); err != nil {
		return nil, err
	}
	if rec.Assignee.Valid {
		if err = notify(c.DB, c, "assigned", rec.ID, rec.key(), rec.key()+" was assigned to you", []int64{rec.Assignee.Int64}); err != nil {
			return nil, err
		}
	}
	if err := c.Audit("create", "issue", rec.ID, fmt.Sprintf("Created %s %s", rec.key(), rec.Title), request(c)); err != nil {
		return nil, err
	}
	d, err := issueDetail(c.DB, rec.ID)
	c.Status = http.StatusCreated
	return d, err
}

// newIssue is an issue nobody has filled in yet: a task of medium priority, reported by the caller.
func newIssue(c *Ctx, project int64, key string) *issueRec {
	return &issueRec{Project: project, Type: "task", Priority: 2, Reporter: c.User.ID, project: key}
}

// insertIssue writes a new issue whose fields applyPatch has checked: it takes the project's next
// number, and writes the labels, the sprint membership and the history's first line.
func insertIssue(c *Ctx, rec *issueRec, untriaged bool) error {
	if err := c.DB.QueryRow(`SELECT next_number FROM projects WHERE id=?`, rec.Project).Scan(&rec.Number); err != nil {
		return err
	}
	stamp := stamp(c.Now())
	res, err := c.DB.Exec(`INSERT INTO issues(project,number,type,title,description,status,priority,estimate,has_estimate,assignee,reporter,sprint,parent,release,start_date,due_date,version,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,1,?,?)`,
		rec.Project, rec.Number, rec.Type, rec.Title, rec.Desc, rec.Status, rec.Priority, rec.Estimate, rec.Estimated, nullInt(rec.Assignee), rec.Reporter, nullInt(rec.Sprint), nullInt(rec.Par), nullInt(rec.Release), rec.Start, rec.Due, stamp, stamp)
	if err != nil {
		return err
	}
	rec.ID, _ = res.LastInsertId()
	if err = finishIssue(c.DB, rec.ID, untriaged); err != nil {
		return err
	}
	if _, err = c.DB.Exec(`UPDATE projects SET next_number=next_number+1 WHERE id=?`, rec.Project); err != nil {
		return err
	}
	if err = writeLabels(c.DB, rec); err != nil {
		return err
	}
	if err = syncSprintMembership(c.DB, c, rec.ID, sql.NullInt64{}, rec.Sprint); err != nil {
		return err
	}
	_, err = c.DB.Exec(`INSERT INTO activity(issue,actor,kind,field,old_value,new_value,at) VALUES(?,?,'created','','',?,?)`, rec.ID, c.User.ID, rec.Title, stamp)
	return err
}
