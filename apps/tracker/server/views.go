package main

import (
	"database/sql"
	"encoding/json"
	"strings"
	"unicode/utf8"
)

// ---- saved views -----------------------------------------------------------------------------

type SavedView struct {
	ID        int64           `json:"id"`
	UserID    int64           `json:"userId"`
	OwnerName string          `json:"ownerName"`
	ProjectID *int64          `json:"projectId"`
	Name      string          `json:"name"`
	Filters   json.RawMessage `json:"filters"`
	Shared    bool            `json:"shared"`
	CreatedAt string          `json:"createdAt"`
}

func (s *Server) listViews(c *Ctx) (any, error) {
	w := &where{}
	w.add("(v.user=? OR v.shared=1)", c.actor.ID)
	if v, ok := projectID(c.db, c.q("project")); ok {
		w.add("(v.project=? OR v.project IS NULL)", v)
	}
	rows, err := c.db.Query(`SELECT v.id,v.user,u.name,v.project,v.name,v.filters,v.shared,v.created_at FROM saved_views v JOIN users u ON u.id=v.user`+w.sql()+` ORDER BY v.name`, w.args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []SavedView{}
	for rows.Next() {
		var v SavedView
		var project sql.NullInt64
		var filters string
		var shared int
		if err = rows.Scan(&v.ID, &v.UserID, &v.OwnerName, &project, &v.Name, &filters, &shared, &v.CreatedAt); err != nil {
			return nil, err
		}
		v.Filters = json.RawMessage(filters)
		v.Shared = shared == 1
		if project.Valid {
			v.ProjectID = &project.Int64
		}
		items = append(items, v)
	}
	return map[string]any{"items": items, "total": len(items)}, rows.Err()
}

func (s *Server) createView(c *Ctx) (int, any, error) {
	var in struct {
		Name      string         `json:"name"`
		ProjectID *int64         `json:"projectId"`
		Filters   map[string]any `json:"filters"`
		Shared    bool           `json:"shared"`
	}
	if err := c.decode(&in); err != nil {
		return 0, nil, err
	}
	bad := map[string]string{}
	name := strings.TrimSpace(in.Name)
	if name == "" || utf8.RuneCountInString(name) > 60 {
		bad["name"] = "Enter a name of 1 to 60 characters."
	}
	if in.Filters == nil {
		bad["filters"] = "Send the filters to store."
	}
	if in.Shared && roleRank[c.actor.Role] < roleRank[roleMember] {
		bad["shared"] = "Only members can share a view."
	}
	var dup int
	_ = c.db.QueryRow(`SELECT count(*) FROM saved_views WHERE user=? AND name=?`, c.actor.ID, name).Scan(&dup)
	if dup > 0 {
		bad["name"] = "You already have a view with that name."
	}
	if len(bad) > 0 {
		return 0, nil, invalid(bad)
	}
	raw, _ := json.Marshal(in.Filters)
	shared := 0
	if in.Shared {
		shared = 1
	}
	stamp := now()
	res, err := c.db.Exec(`INSERT INTO saved_views(user,project,name,filters,shared,created_at) VALUES(?,?,?,?,?,?)`, c.actor.ID, in.ProjectID, name, string(raw), shared, stamp)
	if err != nil {
		return 0, nil, err
	}
	id, _ := res.LastInsertId()
	c.note("create", "saved_view", id, "Saved view "+name)
	return 201, SavedView{ID: id, UserID: c.actor.ID, OwnerName: c.actor.Name, ProjectID: in.ProjectID, Name: name, Filters: raw, Shared: in.Shared, CreatedAt: stamp}, nil
}

func (s *Server) deleteView(c *Ctx) (int, any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return 0, nil, err
	}
	var owner int64
	var name string
	if err = c.db.QueryRow(`SELECT user,name FROM saved_views WHERE id=?`, id).Scan(&owner, &name); err != nil {
		return 0, nil, errNotFound
	}
	if owner != c.actor.ID && c.actor.Role != roleAdmin {
		return 0, nil, fail(403, "forbidden", "Only the owner or an admin can delete this view.")
	}
	if _, err = c.db.Exec(`DELETE FROM saved_views WHERE id=?`, id); err != nil {
		return 0, nil, err
	}
	c.note("delete", "saved_view", id, "Deleted view "+name)
	return 204, nil, nil
}
