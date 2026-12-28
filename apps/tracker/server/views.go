package main

import (
	"bytes"
	"database/sql"
	"encoding/json"
	"net/http"
	"strings"
	"unicode/utf8"
)

// ---- saved views -----------------------------------------------------------------------------
//
// A view is stored as the JSON object the client makes with SavedViews.encode (or, for the seeded
// ones, the flat list parameters of section 6); the server keeps it as it is, at most 16 KiB.

const maxViewJSON = 16 * 1024

var viewScopes = map[string]bool{"issues": true, "my": true}

type SavedView struct {
	ID        int64           `json:"id"`
	UserID    int64           `json:"userId"`
	OwnerName string          `json:"ownerName"`
	ProjectID *int64          `json:"projectId"`
	Scope     string          `json:"scope"`
	Name      string          `json:"name"`
	Data      json.RawMessage `json:"json"`
	Shared    bool            `json:"shared"`
	Position  int             `json:"position"`
	Version   int             `json:"version"`
	CreatedAt Moment          `json:"createdAt"`
}

const viewColumns = `v.id,v.user,u.name,v.project,v.scope,v.name,v.json,v.shared,v.position,v.version,v.created_at`

func scanView(row interface{ Scan(...any) error }) (SavedView, error) {
	var v SavedView
	var project sql.NullInt64
	var data string
	var shared int
	if err := row.Scan(&v.ID, &v.UserID, &v.OwnerName, &project, &v.Scope, &v.Name, &data, &shared, &v.Position, &v.Version, &v.CreatedAt); err != nil {
		return v, err
	}
	v.Data = json.RawMessage(data)
	v.Shared = shared == 1
	if project.Valid {
		v.ProjectID = &project.Int64
	}
	return v, nil
}

// viewVisible is the condition of the views this user may know: their own and the shared ones of
// projects they can see (or of none).
func viewVisible(c *Ctx, w *where) {
	w.add("(v.user=? OR v.shared=1)", c.User.ID)
	vis, vargs := visibleProjects(c, "vp")
	w.add("(v.project IS NULL OR v.project IN (SELECT vp.id FROM projects vp WHERE "+vis+"))", vargs...)
}

func (s *Server) listViews(c *Ctx) (any, error) {
	w := &where{}
	viewVisible(c, w)
	if v, ok := projectID(c.DB, c.Param("project")); ok {
		w.add("(v.project=? OR v.project IS NULL)", v)
	}
	if scope := c.Param("scope"); scope != "" {
		if !viewScopes[scope] {
			return nil, c.Invalid("scope", "Use issues or my.", "Bruk issues eller my.")
		}
		w.add("v.scope=?", scope)
	}
	rows, err := c.DB.Query(`SELECT `+viewColumns+` FROM saved_views v JOIN users u ON u.id=v.user`+w.sql()+` ORDER BY (v.user<>?), v.position, v.name, v.id`, append(w.args, c.User.ID)...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []SavedView{}
	for rows.Next() {
		v, err := scanView(rows)
		if err != nil {
			return nil, err
		}
		items = append(items, v)
	}
	return map[string]any{"items": items, "total": len(items)}, rows.Err()
}

// checkViewJSON validates the stored object: a JSON object of at most 16 KiB.
func checkViewJSON(c *Ctx, raw json.RawMessage, bad map[string]string) {
	trimmed := bytes.TrimSpace(raw)
	var probe map[string]json.RawMessage
	switch {
	case len(trimmed) == 0 || string(trimmed) == "null":
		bad["json"] = c.Say("Send the view to store.", "Send visningen som skal lagres.")
	case len(trimmed) > maxViewJSON:
		bad["json"] = c.Say("A view can hold at most 16 KiB.", "En visning kan være på høyst 16 KiB.")
	case json.Unmarshal(trimmed, &probe) != nil:
		bad["json"] = c.Say("The view must be a JSON object.", "Visningen må være et JSON-objekt.")
	}
}

func checkViewName(c *Ctx, name string, self int64, bad map[string]string) {
	if name == "" || utf8.RuneCountInString(name) > 60 {
		bad["name"] = c.Say("Enter a name of 1 to 60 characters.", "Skriv inn et navn på 1 til 60 tegn.")
		return
	}
	var dup int
	_ = c.DB.QueryRow(`SELECT count(*) FROM saved_views WHERE user=? AND lower(name)=lower(?) AND id<>?`, c.User.ID, name, self).Scan(&dup)
	if dup > 0 {
		bad["name"] = c.Say("You already have a view with that name.", "Du har allerede en visning med det navnet.")
	}
}

func (s *Server) createView(c *Ctx) (any, error) {
	var in struct {
		Name      string          `json:"name"`
		ProjectID *int64          `json:"projectId"`
		Scope     string          `json:"scope"`
		Data      json.RawMessage `json:"json"`
		Shared    bool            `json:"shared"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	bad := map[string]string{}
	name := strings.TrimSpace(in.Name)
	checkViewName(c, name, 0, bad)
	checkViewJSON(c, in.Data, bad)
	if in.Scope == "" {
		in.Scope = "issues"
	}
	if !viewScopes[in.Scope] {
		bad["scope"] = c.Say("Use issues or my.", "Bruk issues eller my.")
	}
	if in.Shared && !c.User.Can("view.share") {
		bad["shared"] = c.Say("Sharing a view needs the permission view.share.", "Å dele en visning krever tillatelsen view.share.")
	}
	if len(bad) > 0 {
		return nil, invalid(c, bad)
	}
	var position int
	_ = c.DB.QueryRow(`SELECT COALESCE(max(position)+1,0) FROM saved_views WHERE user=?`, c.User.ID).Scan(&position)
	shared := 0
	if in.Shared {
		shared = 1
	}
	res, err := c.DB.Exec(`INSERT INTO saved_views(user,project,scope,name,json,shared,position,created_at) VALUES(?,?,?,?,?,?,?,?)`, c.User.ID, in.ProjectID, in.Scope, name, string(bytes.TrimSpace(in.Data)), shared, position, stamp(c.Now()))
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err := c.Audit("create", "saved_view", id, "Saved view "+name, request(c)); err != nil {
		return nil, err
	}
	c.Status = http.StatusCreated
	return viewByID(c, id)
}

func viewByID(c *Ctx, id int64) (SavedView, error) {
	v, err := scanView(c.DB.QueryRow(`SELECT `+viewColumns+` FROM saved_views v JOIN users u ON u.id=v.user WHERE v.id=?`, id))
	if err != nil {
		return v, errMissing
	}
	return v, nil
}

// ownedView finds a view the caller may change: one they can see, and then 404 when it is not
// visible, 403 when it is someone else's (an admin may change any).
func ownedView(c *Ctx, id int64) (SavedView, error) {
	v, err := viewByID(c, id)
	if err != nil {
		return v, err
	}
	if v.UserID != c.User.ID && !v.Shared {
		return v, errMissing
	}
	if v.UserID != c.User.ID && !c.User.Can("user.manage") {
		return v, c.Fail(403, "forbidden", "Only the owner or an admin can change this view.", "Bare eieren eller en administrator kan endre denne visningen.")
	}
	return v, nil
}

func (s *Server) updateView(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in struct {
		Version  int             `json:"version"`
		Name     *string         `json:"name"`
		Data     json.RawMessage `json:"json"`
		Shared   *bool           `json:"shared"`
		Position *int            `json:"position"`
	}
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	cur, err := ownedView(c, id)
	if err != nil {
		return nil, err
	}
	bad := map[string]string{}
	name := cur.Name
	if in.Name != nil {
		name = strings.TrimSpace(*in.Name)
		checkViewName(c, name, id, bad)
	}
	data := string(cur.Data)
	if len(in.Data) > 0 {
		checkViewJSON(c, in.Data, bad)
		data = string(bytes.TrimSpace(in.Data))
	}
	shared := cur.Shared
	if in.Shared != nil && *in.Shared != cur.Shared {
		shared = *in.Shared
		if shared && !c.User.Can("view.share") {
			bad["shared"] = c.Say("Sharing a view needs the permission view.share.", "Å dele en visning krever tillatelsen view.share.")
		}
	}
	position := cur.Position
	if in.Position != nil {
		if *in.Position < 0 || *in.Position > 10000 {
			bad["position"] = c.Say("The position is out of range.", "Plasseringen er utenfor området.")
		}
		position = *in.Position
	}
	if len(bad) > 0 {
		return nil, invalid(c, bad)
	}
	flag := 0
	if shared {
		flag = 1
	}
	res, err := c.DB.Exec(`UPDATE saved_views SET name=?,json=?,shared=?,position=?,version=version+1 WHERE id=? AND version=?`, name, data, flag, position, id, in.Version)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return nil, c.Fail(409, "conflict", "Someone changed this view first. Reload it.", "Noen endret denne visningen først. Last den på nytt.")
	}
	if err := c.Audit("update", "saved_view", id, "Updated view "+name, request(c)); err != nil {
		return nil, err
	}
	return viewByID(c, id)
}

// reorderViews sets the positions of the caller's own views to the order of the ids sent; the
// first five are the ones in the navigation.
func (s *Server) reorderViews(c *Ctx) (any, error) {
	var in struct {
		IDs []int64 `json:"ids"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	seen, same := map[int64]bool{}, true
	for i, id := range in.IDs {
		var owner int64
		var position int
		if err := c.DB.QueryRow(`SELECT user,position FROM saved_views WHERE id=?`, id).Scan(&owner, &position); err != nil || owner != c.User.ID {
			return nil, c.Invalid("ids", "Only your own views can be ordered.", "Bare dine egne visninger kan sorteres.")
		}
		if seen[id] {
			return nil, c.Invalid("ids", "A view is listed twice.", "En visning er oppgitt to ganger.")
		}
		seen[id] = true
		same = same && position == i
	}
	if same {
		list, err := s.listViews(c)
		return asItIs(c, list, err)
	}
	for i, id := range in.IDs {
		if _, err := c.DB.Exec(`UPDATE saved_views SET position=? WHERE id=?`, i, id); err != nil {
			return nil, err
		}
	}
	if err := c.Audit("reorder", "saved_view", 0, "Ordered saved views", request(c)); err != nil {
		return nil, err
	}
	return s.listViews(c)
}

func (s *Server) deleteView(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	v, err := ownedView(c, id)
	if err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`DELETE FROM saved_views WHERE id=?`, id); err != nil {
		return nil, err
	}
	if err := c.Audit("delete", "saved_view", id, "Deleted view "+v.Name, request(c)); err != nil {
		return nil, err
	}
	// An answer with a body, not 204: the client decodes every answer as JSON.
	return map[string]int64{"deleted": id}, nil
}
