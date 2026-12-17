package main

import "regexp"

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

var statusKeyPattern = regexp.MustCompile(`^[a-z][a-z0-9_]{0,23}$`)
