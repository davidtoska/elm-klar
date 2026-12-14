package main

import (
	"database/sql"
	"errors"
	"strings"
)

type View struct {
	ID      int64  `json:"id"`
	OwnerID int64  `json:"ownerId"`
	Name    string `json:"name"`
	Query   string `json:"query"`
	Shared  bool   `json:"shared"`
}

func listViews(c *Ctx) (any, error) {
	rows, err := c.db.Query(`SELECT id,owner_id,name,query,shared FROM saved_views WHERE owner_id=? OR shared=1 ORDER BY shared DESC, name COLLATE NOCASE`, c.user.ID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []View{}
	for rows.Next() {
		var v View
		var shared int
		if err = rows.Scan(&v.ID, &v.OwnerID, &v.Name, &v.Query, &shared); err != nil {
			return nil, err
		}
		v.Shared = shared == 1
		items = append(items, v)
	}
	return map[string]any{"items": items}, rows.Err()
}

func createView(c *Ctx) (any, error) {
	var in View
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	in.Name, in.Query = strings.TrimSpace(in.Name), strings.TrimSpace(in.Query)
	f := map[string]string{}
	if n := length(in.Name); n < 2 || n > 60 {
		f["name"] = c.say("The name must be 2 to 60 characters.", "Navnet må være 2 til 60 tegn.")
	}
	if len(in.Query) > 500 {
		f["query"] = c.say("The filter is too long.", "Filteret er for langt.")
	}
	if in.Shared && !c.user.can("view.share") {
		f["shared"] = c.say("Only a team lead can share a view.", "Bare en teamleder kan dele en visning.")
	}
	if len(f) > 0 {
		return nil, invalid(f)
	}
	res, err := c.db.Exec(`INSERT INTO saved_views(owner_id,name,query,shared,created_at) VALUES(?,?,?,?,?)`, c.user.ID, in.Name, in.Query, boolInt(in.Shared), stamp(c.now))
	if err != nil {
		return nil, err
	}
	in.ID, _ = res.LastInsertId()
	in.OwnerID = c.user.ID
	if err = c.audit("view.create", "view", in.ID, in.Name, ""); err != nil {
		return nil, err
	}
	return created{in}, nil
}

func deleteView(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	var owner int64
	var name string
	err = c.db.QueryRow(`SELECT owner_id,name FROM saved_views WHERE id=?`, id).Scan(&owner, &name)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, fail(404, "notFound", "That view does not exist.", "Visningen finnes ikke.")
	}
	if err != nil {
		return nil, err
	}
	if owner != c.user.ID && rank(c.user.Role) < rank("lead") {
		return nil, fail(403, "forbidden", "Only the owner or a team lead can delete this view.", "Bare eieren eller en teamleder kan slette denne visningen.")
	}
	if _, err = c.db.Exec(`DELETE FROM saved_views WHERE id=?`, id); err != nil {
		return nil, err
	}
	if err = c.audit("view.delete", "view", id, name, ""); err != nil {
		return nil, err
	}
	return empty{}, nil
}
