package main

import (
	"regexp"
	"strings"
)

var issueKeyPattern = regexp.MustCompile(`^([A-Za-z][A-Za-z0-9]{1,5})-(\d+)$`)

// search feeds the command palette: issues by key or title, and projects.
func (s *Server) search(c *Ctx) (any, error) {
	q := c.q("q")
	issues := []IssueRow{}
	projects := []ProjectRow{}
	if q == "" {
		return map[string]any{"issues": issues, "projects": projects}, nil
	}
	if m := issueKeyPattern.FindStringSubmatch(q); m != nil {
		rows, err := c.db.Query(issueSelect+issueFrom+`WHERE p.key=? AND i.number=?`, strings.ToUpper(m[1]), m[2])
		if err != nil {
			return nil, err
		}
		if issues, err = scanIssues(rows); err != nil {
			return nil, err
		}
	}
	rows, err := c.db.Query(issueSelect+issueFrom+`WHERE (i.title LIKE ? ESCAPE '\' OR (p.key||'-'||i.number) LIKE ? ESCAPE '\') ORDER BY i.updated_at DESC LIMIT 8`, likePattern(q), likePattern(q))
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
	prows, err := c.db.Query(projectSelect+`WHERE p.archived=0 AND (p.name LIKE ? ESCAPE '\' OR p.key LIKE ? ESCAPE '\') ORDER BY p.name LIMIT 5`, likePattern(q), likePattern(q))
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
