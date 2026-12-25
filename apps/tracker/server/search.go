package main

import (
	"regexp"
	"strconv"
	"strings"
)

var issueKeyPattern = regexp.MustCompile(`^([A-Za-z][A-Za-z0-9]{1,5})-(\d+)$`)

// searchPageSize is the page of the search screen; the palette takes the first few of each kind.
const searchPageSize = 20

// search feeds the command palette and the search screen: issues (an exact key first), projects
// and people, each only as far as the caller may see. `kind` (issues, projects, people, comments) and `page`
// page one kind for the screen; without them each kind answers a few rows for the palette. The
// counts say how many of each kind match.
func (s *Server) search(c *Ctx) (any, error) {
	q := strings.TrimSpace(c.Param("q"))
	kind := c.Param("kind")
	if kind != "" && kind != "issues" && kind != "projects" && kind != "people" && kind != "comments" {
		return nil, invalid(c, map[string]string{"kind": c.Say("Must be issues, projects, people or comments.", "Må være issues, projects, people eller comments.")})
	}
	out := map[string]any{"issues": []IssueRow{}, "projects": []ProjectRow{}, "people": []UserRow{}, "comments": []CommentHit{}, "snippets": map[int64]string{}, "counts": map[string]int{"issues": 0, "projects": 0, "people": 0, "comments": 0}}
	if len([]rune(q)) < 2 && !issueKeyPattern.MatchString(q) {
		return out, nil
	}
	limit, offset := 8, 0
	if kind != "" {
		limit = searchPageSize
		if n, _ := strconv.Atoi(c.Param("page")); n > 1 {
			offset = (n - 1) * searchPageSize
		}
	}
	counts := map[string]int{"issues": 0, "projects": 0, "people": 0, "comments": 0}
	var nissues, nprojects, npeople int
	out["counts"] = counts

	tw := &where{}
	tw.scopeIssues(c, "i")
	match, args := searchIssueMatch(q)
	tw.add("("+match+")", args...)
	if err := c.DB.QueryRow(`SELECT count(*) FROM issues i JOIN projects p ON p.id=i.project`+tw.sql(), tw.args...).Scan(&nissues); err != nil {
		return nil, err
	}
	counts["issues"] = nissues
	if kind == "" || kind == "issues" {
		issues := []IssueRow{}
		if m := issueKeyPattern.FindStringSubmatch(q); m != nil && offset == 0 {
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
		rows, err := c.DB.Query(issueSelect+issueFrom+` WHERE i.id IN (SELECT i.id FROM issues i JOIN projects p ON p.id=i.project`+tw.sql()+` ORDER BY (i.title LIKE ? ESCAPE '\') DESC, i.updated_at DESC, i.id LIMIT ? OFFSET ?) ORDER BY (i.title LIKE ? ESCAPE '\') DESC, i.updated_at DESC, i.id`, append(append([]any{}, tw.args...), likePattern(q), limit, offset, likePattern(q))...)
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
		if counts["issues"] == 0 && len(issues) > 0 {
			counts["issues"] = len(issues)
		}
		out["issues"] = issues
		if out["snippets"], err = issueSnippets(c, q, issues); err != nil {
			return nil, err
		}
	}
	comments, ncomments, err := searchComments(c, q, kind == "comments", limit, offset)
	if err != nil {
		return nil, err
	}
	out["comments"], counts["comments"] = comments, ncomments

	// A customer finds no projects and no people: the project pages and the directory are the team's.
	if c.User.Role == roleGuest {
		return out, nil
	}
	pw := &where{}
	pw.scopeProjects(c, "p")
	pw.add(`p.archived=0 AND (p.name LIKE ? ESCAPE '\' OR p.key LIKE ? ESCAPE '\')`, likePattern(q), likePattern(q))
	if err := c.DB.QueryRow(`SELECT count(*) FROM projects p`+pw.sql(), pw.args...).Scan(&nprojects); err != nil {
		return nil, err
	}
	counts["projects"] = nprojects
	if kind == "" || kind == "projects" {
		prows, err := c.DB.Query(projectSelect+pw.sql()+` ORDER BY p.name LIMIT ? OFFSET ?`, append(append([]any{}, pw.args...), limit, offset)...)
		if err != nil {
			return nil, err
		}
		defer prows.Close()
		projects := []ProjectRow{}
		for prows.Next() {
			p, err := scanProject(prows)
			if err != nil {
				return nil, err
			}
			projects = append(projects, p)
		}
		if err = prows.Err(); err != nil {
			return nil, err
		}
		out["projects"] = projects
	}

	uw := &where{}
	uw.add("active=1")
	uw.add(`(name LIKE ? ESCAPE '\' OR email LIKE ? ESCAPE '\')`, likePattern(q), likePattern(q))
	if err := c.DB.QueryRow(`SELECT count(*) FROM users`+uw.sql(), uw.args...).Scan(&npeople); err != nil {
		return nil, err
	}
	counts["people"] = npeople
	if kind == "" || kind == "people" {
		urows, err := c.DB.Query(`SELECT id,name,email,role FROM users`+uw.sql()+` ORDER BY name LIMIT ? OFFSET ?`, append(append([]any{}, uw.args...), limit, offset)...)
		if err != nil {
			return nil, err
		}
		defer urows.Close()
		people := []UserRow{}
		for urows.Next() {
			var u UserRow
			if err = urows.Scan(&u.ID, &u.Name, &u.Email, &u.Role); err != nil {
				return nil, err
			}
			people = append(people, u)
		}
		if err = urows.Err(); err != nil {
			return nil, err
		}
		out["people"] = people
	}
	return out, nil
}
