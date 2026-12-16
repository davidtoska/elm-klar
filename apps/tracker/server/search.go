package main

import (
	"regexp"
	"strings"
)

var issueKeyPattern = regexp.MustCompile(`^([A-Za-z][A-Za-z0-9]{1,5})-(\d+)$`)

// search feeds the command palette: issues by key or title, and projects.
func (s *Server) search(c *Ctx) (any, error) {
	q := c.Param("q")
	issues := []IssueRow{}
	projects := []ProjectRow{}
	if q == "" {
		return map[string]any{"issues": issues, "projects": projects}, nil
	}
	if m := issueKeyPattern.FindStringSubmatch(q); m != nil {
		kw := &where{}
		kw.scopeIssues(c, "i")
		kw.add("p.key=? AND i.number=?", strings.ToUpper(m[1]), m[2])
		rows, err := c.DB.Query(issueSelect+issueFrom+kw.sql(), kw.args...)
		if err != nil {
			return nil, err
		}
		if issues, err = scanIssues(rows); err != nil {
			return nil, err
		}
	}
	tw := &where{}
	tw.scopeIssues(c, "i")
	tw.add(`(i.title LIKE ? ESCAPE '\' OR (p.key||'-'||i.number) LIKE ? ESCAPE '\')`, likePattern(q), likePattern(q))
	rows, err := c.DB.Query(issueSelect+issueFrom+tw.sql()+` ORDER BY i.updated_at DESC LIMIT 8`, tw.args...)
	if err != nil {
		return nil, err
	}
	more, err := scanIssues(rows)
	if err != nil {
		return nil, err
	}
	for _, m := range more {
		dup := false
		for _, i := range issues {
			dup = dup || i.ID == m.ID
		}
		if !dup {
			issues = append(issues, m)
		}
	}
	pw := &where{}
	pw.scopeProjects(c, "p")
	pw.add(`p.archived=0 AND (p.name LIKE ? ESCAPE '\' OR p.key LIKE ? ESCAPE '\')`, likePattern(q), likePattern(q))
	prows, err := c.DB.Query(projectSelect+pw.sql()+` ORDER BY p.name LIMIT 5`, pw.args...)
	if err != nil {
		return nil, err
	}
	defer prows.Close()
	for prows.Next() {
		p, err := scanProject(prows)
		if err != nil {
			return nil, err
		}
		projects = append(projects, p)
	}
	return map[string]any{"issues": issues, "projects": projects}, prows.Err()
}
