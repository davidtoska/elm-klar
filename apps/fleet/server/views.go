package main

import (
	"database/sql"
	"encoding/json"
)

// Saved views (plan 6.1, F22): per user and list, one JSON array of the views the client's
// SavedViews.encode writes. The server keeps the text and checks only its shape: an array of
// at most 100 objects, each with a name, at most 64 KiB in all.

const viewsCap = 64 << 10

var viewLists = []string{"orders", "routes", "exceptions"}

func (c *Ctx) viewList() (string, error) {
	list := c.r.PathValue("list")
	if !contains(viewLists, list) {
		return "", notFound()
	}
	return list, nil
}

// viewsGet is GET /api/views/{list}: the caller's views, `[]` when none are stored.
func (s *Server) viewsGet(c *Ctx) (any, error) {
	list, err := c.viewList()
	if err != nil {
		return nil, err
	}
	var text string
	err = c.db.QueryRow("SELECT json FROM saved_views WHERE user_id=? AND list=?", c.u.ID, list).Scan(&text)
	if err == sql.ErrNoRows || text == "" {
		return json.RawMessage("[]"), nil
	}
	if err != nil {
		return nil, err
	}
	return json.RawMessage(text), nil
}

// viewsPut is PUT /api/views/{list}: the whole list of the caller's views, replaced.
func (s *Server) viewsPut(c *Ctx) (any, error) {
	list, err := c.viewList()
	if err != nil {
		return nil, err
	}
	var in []json.RawMessage
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	text, _ := json.Marshal(in)
	if in == nil {
		text = []byte("[]")
	}
	if len(text) > viewsCap || len(in) > 100 {
		return nil, apiError(413, "payloadTooLarge", "Too many saved views.", "For mange lagrede visninger.")
	}
	seen := map[string]bool{}
	for i, raw := range in {
		var v struct {
			Name string `json:"name"`
		}
		if json.Unmarshal(raw, &v) != nil || v.Name == "" {
			return nil, fieldProblem("views", "Every view needs a name.", "Hver visning trenger et navn.")
		}
		if seen[v.Name] {
			return nil, fieldProblem("views", "Two views have the same name.", "To visninger har samme navn.")
		}
		seen[v.Name] = true
		_ = i
	}
	if _, err := c.db.Exec(`INSERT INTO saved_views(user_id,list,json,updated_at) VALUES(?,?,?,?)
		ON CONFLICT(user_id,list) DO UPDATE SET json=excluded.json, updated_at=excluded.updated_at`,
		c.u.ID, list, string(text), stamp(c.now())); err != nil {
		return nil, err
	}
	c.audit("views.update", "user", c.u.ID, "Saved views of "+list, nil)
	return json.RawMessage(text), nil
}
