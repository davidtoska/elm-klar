package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"slices"
	"strconv"
	"strings"
)

// Saved views are kept as one JSON list per person and list: the list SavedViews.encode writes.
// Rows with a NULL user are the shared views of the seed; GET puts them first, and PUT never
// changes them (the server strips locked views from the body).
var savedViewLists = []string{"incidents", "logs", "deploys"}

const maxSavedViewsBody = 64 << 10

func (c *Ctx) viewList() (string, error) {
	list := c.R.PathValue("list")
	if !slices.Contains(savedViewLists, list) {
		return "", c.NotFound()
	}
	return list, nil
}

func readViews(db DB, userID any, list string) ([]map[string]any, error) {
	var raw string
	var err error
	if userID == nil {
		err = db.QueryRow(`SELECT json FROM saved_views WHERE user_id IS NULL AND list=?`, list).Scan(&raw)
	} else {
		err = db.QueryRow(`SELECT json FROM saved_views WHERE user_id=? AND list=?`, userID, list).Scan(&raw)
	}
	if errors.Is(err, sql.ErrNoRows) {
		return []map[string]any{}, nil
	}
	if err != nil {
		return nil, err
	}
	var out []map[string]any
	if err = json.Unmarshal([]byte(raw), &out); err != nil {
		return nil, err
	}
	return out, nil
}

func (c *Ctx) allViews(list string) ([]map[string]any, error) {
	shared, err := readViews(c.DB, nil, list)
	if err != nil {
		return nil, err
	}
	for _, v := range shared {
		v["isLocked"] = true
	}
	own, err := readViews(c.DB, c.User.ID, list)
	if err != nil {
		return nil, err
	}
	for _, v := range own {
		delete(v, "isLocked")
	}
	return append(shared, own...), nil
}

func (s *Server) getSavedViews(c *Ctx) (any, error) {
	list, err := c.viewList()
	if err != nil {
		return nil, err
	}
	return c.allViews(list)
}

func (s *Server) putSavedViews(c *Ctx) (any, error) {
	list, err := c.viewList()
	if err != nil {
		return nil, err
	}
	var in []map[string]any
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	// A shared view that comes back without its lock (SavedViews.encode does not write isLocked) is still the shared one.
	shared, err := readViews(c.DB, nil, list)
	if err != nil {
		return nil, err
	}
	sharedKeys := map[string]bool{}
	for _, v := range shared {
		if k, _ := v["key"].(string); k != "" {
			sharedKeys[k] = true
		}
	}
	fields := map[string]string{}
	own := []map[string]any{}
	for i, v := range in {
		if locked, _ := v["isLocked"].(bool); locked {
			continue
		}
		if k, _ := v["key"].(string); sharedKeys[k] {
			continue
		}
		if name, _ := v["name"].(string); strings.TrimSpace(name) == "" {
			fields["views."+strconv.Itoa(i)+".name"] = c.Say("Enter a name.", "Skriv inn et navn.")
		}
		own = append(own, v)
	}
	if len(fields) > 0 {
		return nil, c.invalid(fields)
	}
	raw, err := json.Marshal(own)
	if err != nil {
		return nil, err
	}
	if len(raw) > maxSavedViewsBody {
		return nil, c.Fail(413, "payloadTooLarge", "Saved views may take 64 KiB at most.", "Lagrede visninger kan være høyst 64 KiB.")
	}
	if _, err = c.DB.Exec(`INSERT INTO saved_views(user_id,list,json,updated_at) VALUES(?,?,?,?) ON CONFLICT(user_id,list) DO UPDATE SET json=excluded.json,updated_at=excluded.updated_at`,
		c.User.ID, list, string(raw), stamp(c.Now())); err != nil {
		return nil, err
	}
	if err = c.Audit("savedView.update", "savedView", list, "Saved the views of "+list, nil); err != nil {
		return nil, err
	}
	return c.allViews(list)
}
