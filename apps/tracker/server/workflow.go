package main

import (
	"fmt"
	"regexp"
	"strings"
	"unicode/utf8"
)

func statusCategory(db DB, project int64, status string) (string, bool) {
	var cat string
	err := db.QueryRow(`SELECT category FROM workflow_statuses WHERE project=? AND key=?`, project, status).Scan(&cat)
	return cat, err == nil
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

var defaultWorkflow = []StatusInfo{
	{"backlog", "Backlog", "todo", 0}, {"todo", "To do", "todo", 1}, {"in_progress", "In progress", "doing", 2},
	{"review", "In review", "doing", 3}, {"done", "Done", "done", 4},
}

var statusKeyPattern = regexp.MustCompile(`^[a-z][a-z0-9_]{0,23}$`)

// putWorkflow replaces the statuses of a project. A status that issues use cannot be removed.
func (s *Server) putWorkflow(c *Ctx) (int, any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return 0, nil, err
	}
	if err = c.requireProject("workflow.manage", id); err != nil {
		return 0, nil, err
	}
	var in struct {
		Statuses []struct {
			Key      string `json:"key"`
			Name     string `json:"name"`
			Category string `json:"category"`
		} `json:"statuses"`
	}
	if err = c.decode(&in); err != nil {
		return 0, nil, err
	}
	cur, err := projectDetail(c.db, id)
	if err != nil {
		return 0, nil, err
	}
	bad := map[string]string{}
	keys := map[string]bool{}
	cats := map[string]bool{}
	for i, st := range in.Statuses {
		field := fmt.Sprintf("statuses.%d", i)
		switch {
		case !statusKeyPattern.MatchString(st.Key):
			bad[field+".key"] = c.say("Use lower-case letters, digits and underscores.", "Bruk små bokstaver, sifre og understrek.")
		case keys[st.Key]:
			bad[field+".key"] = c.say("Each key can appear once.", "Hver nøkkel kan bare brukes én gang.")
		}
		if strings.TrimSpace(st.Name) == "" || utf8.RuneCountInString(st.Name) > 40 {
			bad[field+".name"] = c.say("Enter a name of 1 to 40 characters.", "Skriv inn et navn på 1 til 40 tegn.")
		}
		if st.Category != "todo" && st.Category != "doing" && st.Category != "done" {
			bad[field+".category"] = c.say("Choose todo, doing or done.", "Velg todo, doing eller done.")
		}
		keys[st.Key] = true
		cats[st.Category] = true
	}
	if len(in.Statuses) < 2 || len(in.Statuses) > 12 {
		bad["statuses"] = c.say("A workflow has 2 to 12 statuses.", "En arbeidsflyt har 2 til 12 statuser.")
	} else if !cats["todo"] || !cats["done"] {
		bad["statuses"] = c.say("A workflow needs at least one todo and one done status.", "En arbeidsflyt trenger minst én todo- og én done-status.")
	}
	for _, old := range cur.Workflow {
		if keys[old.Key] {
			continue
		}
		var n int
		_ = c.db.QueryRow(`SELECT count(*) FROM issues WHERE project=? AND status=?`, id, old.Key).Scan(&n)
		if n > 0 {
			bad["statuses"] = fmt.Sprintf(c.say("\"%s\" cannot be removed: %d issue(s) use it.", "«%s» kan ikke fjernes: %d sak(er) bruker den."), old.Name, n)
		}
	}
	if len(bad) > 0 {
		return 0, nil, c.invalid(bad)
	}
	if _, err = c.db.Exec(`DELETE FROM workflow_statuses WHERE project=?`, id); err != nil {
		return 0, nil, err
	}
	for i, st := range in.Statuses {
		if _, err = c.db.Exec(`INSERT INTO workflow_statuses(project,key,name,category,position) VALUES(?,?,?,?,?)`, id, st.Key, strings.TrimSpace(st.Name), st.Category, i); err != nil {
			return 0, nil, err
		}
	}
	if err = finishProject(c.db); err != nil {
		return 0, nil, err
	}
	c.note("update", "workflow", id, fmt.Sprintf("Changed the workflow of %s to %d statuses", cur.Key, len(in.Statuses)))
	d, err := projectDetail(c.db, id)
	return 200, d, err
}
