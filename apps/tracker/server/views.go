package main

import (
	"database/sql"
	"encoding/json"
	"net/http"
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
	CreatedAt Moment          `json:"createdAt"`
}

func (s *Server) listViews(c *Ctx) (any, error) {
	w := &where{}
	w.add("(v.user=? OR v.shared=1)", c.User.ID)
	vis, vargs := visibleProjects(c, "vp")
	w.add("(v.project IS NULL OR v.project IN (SELECT vp.id FROM projects vp WHERE "+vis+"))", vargs...)
	if v, ok := projectID(c.DB, c.Param("project")); ok {
		w.add("(v.project=? OR v.project IS NULL)", v)
	}
	rows, err := c.DB.Query(`SELECT v.id,v.user,u.name,v.project,v.name,v.json,v.shared,v.created_at FROM saved_views v JOIN users u ON u.id=v.user`+w.sql()+` ORDER BY v.name`, w.args...)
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

func (s *Server) createView(c *Ctx) (any, error) {
	var in struct {
		Name      string         `json:"name"`
		ProjectID *int64         `json:"projectId"`
		Filters   map[string]any `json:"filters"`
		Shared    bool           `json:"shared"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	bad := map[string]string{}
	name := strings.TrimSpace(in.Name)
	if name == "" || utf8.RuneCountInString(name) > 60 {
		bad["name"] = c.Say("Enter a name of 1 to 60 characters.", "Skriv inn et navn på 1 til 60 tegn.")
	}
	if in.Filters == nil {
		bad["filters"] = c.Say("Send the filters to store.", "Send filtrene som skal lagres.")
	}
	if in.Shared && !c.User.Can("view.share") {
		bad["shared"] = c.Say("Sharing a view needs the permission view.share.", "Å dele en visning krever tillatelsen view.share.")
	}
	var dup int
	_ = c.DB.QueryRow(`SELECT count(*) FROM saved_views WHERE user=? AND name=?`, c.User.ID, name).Scan(&dup)
	if dup > 0 {
		bad["name"] = c.Say("You already have a view with that name.", "Du har allerede en visning med det navnet.")
	}
	if len(bad) > 0 {
		return nil, invalid(c, bad)
	}
	raw, _ := json.Marshal(in.Filters)
	shared := 0
	if in.Shared {
		shared = 1
	}
	stamp := stamp(c.Now())
	res, err := c.DB.Exec(`INSERT INTO saved_views(user,project,name,json,shared,created_at) VALUES(?,?,?,?,?,?)`, c.User.ID, in.ProjectID, name, string(raw), shared, stamp)
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err := c.Audit("create", "saved_view", id, "Saved view "+name, request(c)); err != nil {
		return nil, err
	}
	c.Status = http.StatusCreated
	return SavedView{ID: id, UserID: c.User.ID, OwnerName: c.User.Name, ProjectID: in.ProjectID, Name: name, Filters: raw, Shared: in.Shared, CreatedAt: Moment(stamp)}, nil
}

func (s *Server) deleteView(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var owner int64
	var name string
	if err = c.DB.QueryRow(`SELECT user,name FROM saved_views WHERE id=?`, id).Scan(&owner, &name); err != nil {
		return nil, errMissing
	}
	if owner != c.User.ID && !c.User.Can("user.manage") {
		return nil, c.Fail(403, "forbidden", "Only the owner or an admin can delete this view.", "Bare eieren eller en administrator kan slette denne visningen.")
	}
	if _, err = c.DB.Exec(`DELETE FROM saved_views WHERE id=?`, id); err != nil {
		return nil, err
	}
	if err := c.Audit("delete", "saved_view", id, "Deleted view "+name, request(c)); err != nil {
		return nil, err
	}
	c.Status = http.StatusNoContent
	return nil, nil
}
