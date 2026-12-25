package main

import (
	"strconv"
	"strings"
)

// searchHit is one row of GET /search: what it is, how to name it and where it opens.
// Severity, status and level are the codes the client has words for; number is the incident's.
type searchHit struct {
	Kind     string `json:"kind"`
	Key      string `json:"key"`
	Title    string `json:"title"`
	Number   int64  `json:"number,omitempty"`
	Severity string `json:"severity,omitempty"`
	Status   string `json:"status,omitempty"`
	Level    string `json:"level,omitempty"`
}

// searchAnswer holds one list per entity the person may read; an entity the role may not read is absent.
type searchAnswer struct {
	Query       string       `json:"query"`
	Services    *[]searchHit `json:"services,omitempty"`
	Incidents   *[]searchHit `json:"incidents,omitempty"`
	Rules       *[]searchHit `json:"rules,omitempty"`
	Postmortems *[]searchHit `json:"postmortems,omitempty"`
}

const searchLimit = 10

// search is GET /search?q=: up to ten services, incidents and alert rules, only those the role may read.
func (s *Server) search(c *Ctx) (any, error) {
	q := strings.TrimSpace(c.R.URL.Query().Get("q"))
	if len(q) > 200 {
		q = q[:200]
	}
	out := searchAnswer{Query: q}
	if q == "" {
		return out, nil
	}
	like := likePattern(q)
	if c.User.Can("service.read") {
		hits, err := searchRows(c, `SELECT 'service', key, name, 0, '', '', '' FROM services WHERE archived_at IS NULL AND (name LIKE ? ESCAPE '\' OR key LIKE ? ESCAPE '\') ORDER BY name LIMIT ?`, like, like, searchLimit)
		if err != nil {
			return nil, err
		}
		out.Services = &hits
	}
	if c.User.Can("incident.read") {
		number := -1
		if n, err := strconv.Atoi(strings.TrimPrefix(strings.ToUpper(q), "INC-")); err == nil {
			number = n
		}
		hits, err := searchRows(c, `SELECT 'incident', CAST(number AS TEXT), title, number, severity, status, '' FROM incidents WHERE merged_into_id IS NULL AND (title LIKE ? ESCAPE '\' OR number=?) ORDER BY opened_at DESC LIMIT ?`, like, number, searchLimit)
		if err != nil {
			return nil, err
		}
		out.Incidents = &hits
		documents, err := searchRows(c, `SELECT 'postmortem', CAST(p.id AS TEXT), i.title, i.number, '', p.status, '' FROM postmortems p JOIN incidents i ON i.id=p.incident_id WHERE i.title LIKE ? ESCAPE '\' OR i.number=? ORDER BY i.opened_at DESC LIMIT ?`, like, number, searchLimit)
		if err != nil {
			return nil, err
		}
		out.Postmortems = &documents
	}
	if c.User.Can("alert.read") {
		hits, err := searchRows(c, `SELECT 'rule', CAST(id AS TEXT), name, 0, '', '', level FROM alert_rules WHERE name LIKE ? ESCAPE '\' ORDER BY name LIMIT ?`, like, searchLimit)
		if err != nil {
			return nil, err
		}
		out.Rules = &hits
	}
	return out, nil
}

func searchRows(c *Ctx, query string, args ...any) ([]searchHit, error) {
	rows, err := c.DB.Query(query, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	hits := []searchHit{}
	for rows.Next() {
		var h searchHit
		if err = rows.Scan(&h.Kind, &h.Key, &h.Title, &h.Number, &h.Severity, &h.Status, &h.Level); err != nil {
			return nil, err
		}
		hits = append(hits, h)
	}
	return hits, rows.Err()
}
