package main

import (
	"database/sql"
	"errors"
	"strings"
)

// currentProjectKey is the project a person works in (S15): the stored one while it is still
// visible and not archived; else the project with an active sprint where they have most open
// assigned issues; else the first project they are a member of; else none (nil).
func currentProjectKey(db DB, a *Actor) (*string, error) {
	c := &Ctx{User: a}
	vis, vargs := visibleProjects(c, "p")
	var key string
	one := func(query string, args ...any) (*string, error) {
		err := db.QueryRow(query, args...).Scan(&key)
		if errors.Is(err, sql.ErrNoRows) {
			return nil, nil
		}
		if err != nil {
			return nil, err
		}
		return &key, nil
	}
	if got, err := one(`SELECT p.key FROM projects p JOIN users u ON u.current_project=p.id WHERE u.id=? AND p.archived=0 AND `+vis, append([]any{a.ID}, vargs...)...); err != nil || got != nil {
		return got, err
	}
	open := `(SELECT count(*) FROM issues i JOIN workflow_statuses w ON w.project=i.project AND w.key=i.status WHERE i.project=p.id AND i.assignee=? AND i.deleted_at='' AND w.category<>'done')`
	if got, err := one(`SELECT p.key FROM projects p WHERE p.archived=0 AND `+vis+` AND EXISTS (SELECT 1 FROM sprints s WHERE s.project=p.id AND s.state='active') AND `+open+` > 0 ORDER BY `+open+` DESC, p.id LIMIT 1`, append(append(append([]any{}, vargs...), a.ID), a.ID)...); err != nil || got != nil {
		return got, err
	}
	return one(`SELECT p.key FROM projects p JOIN project_members m ON m.project=p.id WHERE m.user=? AND p.archived=0 ORDER BY p.id LIMIT 1`, a.ID)
}

// putSessionProject stores the project the person works in: it must be visible and not archived. The
// client sends it by itself when a page of another project opens, so it writes no audit row: nobody
// looks for it in the log.
func (s *Server) putSessionProject(c *Ctx) (any, error) {
	var in struct {
		Project string `json:"project"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	c.NoAudit()
	vis, args := visibleProjects(c, "p")
	var id int64
	err := c.DB.QueryRow(`SELECT p.id FROM projects p WHERE p.key=? AND p.archived=0 AND `+vis, append([]any{strings.ToUpper(strings.TrimSpace(in.Project))}, args...)...).Scan(&id)
	if err != nil {
		return nil, invalid(c, map[string]string{"project": c.Say("Pick a project you can see.", "Velg et prosjekt du kan se.")})
	}
	if _, err = c.DB.Exec(`UPDATE users SET current_project=? WHERE id=?`, id, c.User.ID); err != nil {
		return nil, err
	}
	return s.sessionBody(c.DB, c.User)
}
