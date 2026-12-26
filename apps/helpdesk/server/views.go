package main

import (
	"database/sql"
	"errors"
	klar "github.com/davidtoska/elm-klar/klar-go"
	"net/http"
	"strconv"
	"strings"
)

// View is one saved view of the ticket list (plan section 6). json is what the client's
// SavedViews.encode wrote and is kept as it is; params is the list's own query string
// (the filters it asks the server for), which the inbox and the bulk routes read.
// A system view has no owner and is locked for everyone.
type View struct {
	ID      int64  `json:"id"`
	Key     string `json:"key"`
	OwnerID *int64 `json:"ownerId"`
	Mine    bool   `json:"mine"`
	Name    string `json:"name"`
	JSON    string `json:"json"`
	Params  string `json:"params"`
	Shared  bool   `json:"shared"`
	Pinned  bool   `json:"pinned"`
	System  bool   `json:"system"`
	Version int    `json:"version"`
}

type viewInput struct {
	Name    string `json:"name"`
	JSON    string `json:"json"`
	Params  string `json:"params"`
	Shared  bool   `json:"shared"`
	Pinned  bool   `json:"pinned"`
	Version int    `json:"version"`
}

const viewColumns = `SELECT id,key,owner_id,name,json,params,shared,pinned,system,version FROM saved_views `

func scanView(row scanner, me int64) (View, error) {
	var v View
	var owner sql.NullInt64
	var shared, pinned, system int
	err := row.Scan(&v.ID, &v.Key, &owner, &v.Name, &v.JSON, &v.Params, &shared, &pinned, &system, &v.Version)
	if owner.Valid {
		v.OwnerID = &owner.Int64
		v.Mine = owner.Int64 == me
	}
	v.Shared, v.Pinned, v.System = shared == 1, pinned == 1, system == 1
	return v, err
}

// listViews answers the system views, the caller's own and the ones others share. The
// pin is the owner's; a view someone else shares shows as not pinned.
func listViews(c *Ctx) (any, error) {
	rows, err := c.DB.Query(viewColumns+`WHERE system=1 OR owner_id=? OR shared=1 ORDER BY system DESC, position, name COLLATE NOCASE, id`, c.User.ID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []View{}
	for rows.Next() {
		v, err := scanView(rows, c.User.ID)
		if err != nil {
			return nil, err
		}
		if !v.Mine {
			v.Pinned = false
		}
		items = append(items, v)
	}
	return map[string]any{"items": items}, rows.Err()
}

func (c *Ctx) validateView(in *viewInput, key string) error {
	f := c.Fields()
	in.Name = strings.TrimSpace(in.Name)
	in.Params = strings.TrimSpace(in.Params)
	if n := length(in.Name); n < 1 || n > 60 {
		f.Add("name", "The name must be 1 to 60 characters.", "Navnet må være 1 til 60 tegn.")
	} else if exists(c.DB, `SELECT COUNT(*) FROM saved_views WHERE owner_id=? AND key<>? AND name=? COLLATE NOCASE`, c.User.ID, key, in.Name) {
		f.Add("name", "You already have a view with this name.", "Du har allerede en visning med dette navnet.")
	}
	if len(in.JSON) > 20000 || len(in.Params) > 1000 {
		f.Add("json", "The view is too large.", "Visningen er for stor.")
	}
	if in.Shared && !c.User.Can("view.share") {
		f.Add("shared", "Only a team lead can share a view.", "Bare en teamleder kan dele en visning.")
	}
	if in.Pinned && countOf(c.DB, `SELECT COUNT(*) FROM saved_views WHERE owner_id=? AND pinned=1 AND key<>?`, c.User.ID, key) >= 5 {
		f.Add("pinned", "At most 5 views can be pinned.", "Du kan feste høyst 5 visninger.")
	}
	// A view the ticket list would refuse is no use to anyone: say which part is wrong.
	var wrong *klar.Problem
	if err := c.filterBy(in.Params, &klar.List{}); errors.As(err, &wrong) {
		for _, name := range sortedKeys(wrong.Fields) {
			f.Add("params", name+": "+wrong.Fields[name], name+": "+wrong.Fields[name])
		}
	} else if err != nil {
		return err
	}
	if err := f.Err(); err != nil {
		return err
	}
	return nil
}

func countOf(db DB, query string, args ...any) int {
	var n int
	_ = db.QueryRow(query, args...).Scan(&n)
	return n
}

func createView(c *Ctx) (any, error) {
	var in viewInput
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if err := c.validateView(&in, ""); err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`INSERT INTO saved_views(owner_id,name,shared,created_at,json,params,pinned) VALUES(?,?,?,?,?,?,?)`,
		c.User.ID, in.Name, boolInt(in.Shared), stamp(c.Now()), in.JSON, in.Params, boolInt(in.Pinned))
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	key := "v" + strconv.FormatInt(id, 10)
	if _, err = c.DB.Exec(`UPDATE saved_views SET key=? WHERE id=?`, key, id); err != nil {
		return nil, err
	}
	if err = c.Audit("view.create", "view", id, in.Name, nil); err != nil {
		return nil, err
	}
	v, err := scanView(c.DB.QueryRow(viewColumns+`WHERE id=?`, id), c.User.ID)
	c.Status = http.StatusCreated
	return v, err
}

// ownView reads the view a write is about: 404 when there is none, 403 when it is a
// system view or another person's.
func (c *Ctx) ownView() (View, error) {
	v, err := scanView(c.DB.QueryRow(viewColumns+`WHERE key=?`, c.R.PathValue("key")), c.User.ID)
	if errors.Is(err, sql.ErrNoRows) {
		return v, c.Fail(404, "notFound", "That view does not exist.", "Visningen finnes ikke.")
	}
	if err != nil {
		return v, err
	}
	if v.System || !v.Mine {
		return v, c.Fail(403, "forbidden", "This view is locked: only its owner can change it.", "Denne visningen er låst: bare eieren kan endre den.")
	}
	return v, nil
}

func updateView(c *Ctx) (any, error) {
	cur, err := c.ownView()
	if err != nil {
		return nil, err
	}
	var in viewInput
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	if in.Version != cur.Version {
		return nil, &klar.Problem{Status: 409, Code: "conflict", Message: c.Say("The view was changed elsewhere.", "Visningen er endret et annet sted."), Fields: map[string]string{}, Current: cur}
	}
	if err = c.validateView(&in, cur.Key); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`UPDATE saved_views SET name=?,json=?,params=?,shared=?,pinned=?,version=version+1 WHERE id=?`,
		in.Name, in.JSON, in.Params, boolInt(in.Shared), boolInt(in.Pinned), cur.ID); err != nil {
		return nil, err
	}
	if err = c.Audit("view.update", "view", cur.ID, in.Name, changesOf([][3]string{{"name", cur.Name, in.Name}, {"shared", boolText(cur.Shared), boolText(in.Shared)}})); err != nil {
		return nil, err
	}
	return scanView(c.DB.QueryRow(viewColumns+`WHERE id=?`, cur.ID), c.User.ID)
}

func deleteView(c *Ctx) (any, error) {
	cur, err := c.ownView()
	if err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`DELETE FROM saved_views WHERE id=?`, cur.ID); err != nil {
		return nil, err
	}
	if err = c.Audit("view.delete", "view", cur.ID, cur.Name, nil); err != nil {
		return nil, err
	}
	c.Status = http.StatusNoContent
	return nil, nil
}
