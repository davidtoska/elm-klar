package klar

import (
	"database/sql"
	"encoding/json"
	"errors"
	"net/http"
	"strings"
)

const savedViewsSchema = `
CREATE TABLE IF NOT EXISTS klar_saved_views(
  id INTEGER PRIMARY KEY,
  tenant_id INTEGER NOT NULL DEFAULT 0,
  list_key TEXT NOT NULL,
  user_id INTEGER NOT NULL,
  name TEXT NOT NULL,
  shared INTEGER NOT NULL DEFAULT 0,
  is_default INTEGER NOT NULL DEFAULT 0,
  state TEXT NOT NULL,
  version INTEGER NOT NULL DEFAULT 1,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS klar_saved_views_lookup ON klar_saved_views(tenant_id, list_key, user_id);
CREATE UNIQUE INDEX IF NOT EXISTS klar_saved_views_unique_own ON klar_saved_views(tenant_id, list_key, user_id, name) WHERE shared = 0;
CREATE UNIQUE INDEX IF NOT EXISTS klar_saved_views_unique_shared ON klar_saved_views(tenant_id, list_key, name) WHERE shared = 1;
`

const maxSavedViewState = 64 << 10 // 64 KiB

// SavedView is a named filter, sort and column configuration for a list.
type SavedView struct {
	ID        int64           `json:"id"`
	ListKey   string          `json:"listKey"`
	UserID    int64           `json:"userId"`
	Name      string          `json:"name"`
	Shared    bool            `json:"shared"`
	IsDefault bool            `json:"isDefault"`
	State     json.RawMessage `json:"state"`
	Version   int64           `json:"version"`
	CreatedAt string          `json:"createdAt"`
	UpdatedAt string          `json:"updatedAt"`
	Own       bool            `json:"own"`
}

// EnableSavedViews creates the klar_saved_views table and registers GET/POST/PUT/DELETE
// routes under /api/saved-views for signed-in users, scoped by tenant. When sharePermission
// is non-empty, creating, editing, or deleting a shared view requires that permission.
func (a *App[U]) EnableSavedViews(sharePermission string) error {
	if _, err := a.db.Exec(savedViewsSchema); err != nil {
		return err
	}
	a.Route("GET /api/saved-views", SignedIn, a.listSavedViews)
	a.Route("POST /api/saved-views", SignedIn, func(c *Ctx[U]) (any, error) {
		return a.createSavedView(c, sharePermission)
	})
	a.Route("PUT /api/saved-views/{id}", SignedIn, func(c *Ctx[U]) (any, error) {
		return a.updateSavedView(c, sharePermission)
	})
	a.Route("DELETE /api/saved-views/{id}", SignedIn, func(c *Ctx[U]) (any, error) {
		return a.deleteSavedView(c, sharePermission)
	})
	return nil
}

func (a *App[U]) listSavedViews(c *Ctx[U]) (any, error) {
	listKey := c.Param("list")
	if len(listKey) < 1 || len(listKey) > 80 {
		return nil, c.Invalid("list", "Enter a list key of 1 to 80 characters.", "Oppgi en listenøkkel på 1 til 80 tegn.")
	}
	rows, err := c.DB.Query(`
		SELECT id, list_key, user_id, name, shared, is_default, state, version, created_at, updated_at
		FROM klar_saved_views
		WHERE tenant_id = ? AND list_key = ? AND (user_id = ? OR shared = 1)
		ORDER BY shared ASC, is_default DESC, name ASC, id ASC`,
		c.Tenant(), listKey, c.userID,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []SavedView{}
	for rows.Next() {
		v, err := scanSavedView(rows, c.userID)
		if err != nil {
			return nil, err
		}
		items = append(items, v)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return map[string]any{"items": items}, nil
}

func (a *App[U]) createSavedView(c *Ctx[U], sharePermission string) (any, error) {
	var in struct {
		ListKey   string          `json:"listKey"`
		Name      string          `json:"name"`
		Shared    bool            `json:"shared"`
		IsDefault bool            `json:"isDefault"`
		State     json.RawMessage `json:"state"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if in.Shared && sharePermission != "" {
		if err := c.Require(sharePermission); err != nil {
			return nil, err
		}
	}
	listKey := strings.TrimSpace(in.ListKey)
	name := strings.TrimSpace(in.Name)
	f := c.Fields()
	if len(listKey) < 1 || len(listKey) > 80 {
		f.Add("listKey", "Enter a list key of 1 to 80 characters.", "Oppgi en listenøkkel på 1 til 80 tegn.")
	}
	if len(name) < 1 || len(name) > 80 {
		f.Add("name", "Enter a name of 1 to 80 characters.", "Skriv inn et navn på 1 til 80 tegn.")
	}
	state, ok := normalizeJSONObject(in.State, maxSavedViewState)
	if !ok {
		f.Add("state", "Must be a JSON object of at most 64 KiB.", "Må være et JSON-objekt på høyst 64 KiB.")
	}
	if err := f.Err(); err != nil {
		return nil, err
	}
	dup, err := savedViewNameTaken(c.DB, c.Tenant(), listKey, c.userID, name, in.Shared, 0)
	if err != nil {
		return nil, err
	}
	if dup {
		return nil, c.Invalid("name", "A view with this name already exists.", "En visning med dette navnet finnes allerede.")
	}
	if in.IsDefault {
		if err := clearDefaultSavedViews(c.DB, c.Tenant(), listKey, c.userID, in.Shared, 0); err != nil {
			return nil, err
		}
	}
	now := stamp(c.Now())
	res, err := c.DB.Exec(`
		INSERT INTO klar_saved_views(tenant_id, list_key, user_id, name, shared, is_default, state, version, created_at, updated_at)
		VALUES(?, ?, ?, ?, ?, ?, ?, 1, ?, ?)`,
		c.Tenant(), listKey, c.userID, name, boolToInt(in.Shared), boolToInt(in.IsDefault), state, now, now,
	)
	if err != nil {
		return nil, err
	}
	id, err := res.LastInsertId()
	if err != nil {
		return nil, err
	}
	if err := c.Audit("savedView.create", "savedView", id, "Saved view "+name+" created", map[string]any{
		"listKey": listKey,
		"shared":  in.Shared,
	}); err != nil {
		return nil, err
	}
	c.Status = http.StatusCreated
	return SavedView{
		ID:        id,
		ListKey:   listKey,
		UserID:    c.userID,
		Name:      name,
		Shared:    in.Shared,
		IsDefault: in.IsDefault,
		State:     json.RawMessage(state),
		Version:   1,
		CreatedAt: now,
		UpdatedAt: now,
		Own:       true,
	}, nil
}

func (a *App[U]) updateSavedView(c *Ctx[U], sharePermission string) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in struct {
		Name      string          `json:"name"`
		Shared    *bool           `json:"shared"`
		IsDefault *bool           `json:"isDefault"`
		State     json.RawMessage `json:"state"`
		Version   int64           `json:"version"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	cur, err := loadSavedView(c.DB, id, c.Tenant(), c.userID)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	if err := checkSavedViewAccess(c, cur, sharePermission); err != nil {
		return nil, err
	}
	newShared := cur.Shared
	if in.Shared != nil {
		newShared = *in.Shared
	}
	if newShared && !cur.Shared && sharePermission != "" {
		if err := c.Require(sharePermission); err != nil {
			return nil, err
		}
	}
	newIsDefault := cur.IsDefault
	if in.IsDefault != nil {
		newIsDefault = *in.IsDefault
	}
	name := strings.TrimSpace(in.Name)
	f := c.Fields()
	if len(name) < 1 || len(name) > 80 {
		f.Add("name", "Enter a name of 1 to 80 characters.", "Skriv inn et navn på 1 til 80 tegn.")
	}
	stateRaw := in.State
	if len(stateRaw) == 0 {
		stateRaw = cur.State
	}
	state, ok := normalizeJSONObject(stateRaw, maxSavedViewState)
	if !ok {
		f.Add("state", "Must be a JSON object of at most 64 KiB.", "Må være et JSON-objekt på høyst 64 KiB.")
	}
	if in.Version < 1 {
		f.Add("version", "Version must be 1 or more.", "Versjon må være 1 eller mer.")
	}
	if err := f.Err(); err != nil {
		return nil, err
	}
	if err := c.CheckVersion(in.Version, cur.Version, cur); err != nil {
		return nil, err
	}
	ownerID := cur.UserID
	dup, err := savedViewNameTaken(c.DB, c.Tenant(), cur.ListKey, ownerID, name, newShared, cur.ID)
	if err != nil {
		return nil, err
	}
	if dup {
		return nil, c.Invalid("name", "A view with this name already exists.", "En visning med dette navnet finnes allerede.")
	}
	if newIsDefault {
		if err := clearDefaultSavedViews(c.DB, c.Tenant(), cur.ListKey, ownerID, newShared, cur.ID); err != nil {
			return nil, err
		}
	}
	now := stamp(c.Now())
	updated, err := UpdateVersioned(
		c.DB, "klar_saved_views", "id", id, in.Version, "tenant_id", c.Tenant(),
		"name = ?, shared = ?, is_default = ?, state = ?, updated_at = ?",
		name, boolToInt(newShared), boolToInt(newIsDefault), state, now,
	)
	if err != nil {
		return nil, err
	}
	if !updated {
		latest, lerr := loadSavedView(c.DB, id, c.Tenant(), c.userID)
		if errors.Is(lerr, sql.ErrNoRows) {
			return nil, c.NotFound()
		}
		if lerr != nil {
			return nil, lerr
		}
		return nil, c.Conflict(latest)
	}
	if err := c.Audit("savedView.update", "savedView", id, "Saved view "+name+" updated", map[string]any{
		"listKey": cur.ListKey,
		"shared":  newShared,
	}); err != nil {
		return nil, err
	}
	return SavedView{
		ID:        cur.ID,
		ListKey:   cur.ListKey,
		UserID:    cur.UserID,
		Name:      name,
		Shared:    newShared,
		IsDefault: newIsDefault,
		State:     json.RawMessage(state),
		Version:   cur.Version + 1,
		CreatedAt: cur.CreatedAt,
		UpdatedAt: now,
		Own:       cur.UserID == c.userID,
	}, nil
}

func (a *App[U]) deleteSavedView(c *Ctx[U], sharePermission string) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	cur, err := loadSavedView(c.DB, id, c.Tenant(), c.userID)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	if err := checkSavedViewAccess(c, cur, sharePermission); err != nil {
		return nil, err
	}
	if _, err := c.DB.Exec(`DELETE FROM klar_saved_views WHERE id = ? AND tenant_id = ?`, id, c.Tenant()); err != nil {
		return nil, err
	}
	if err := c.Audit("savedView.delete", "savedView", id, "Saved view "+cur.Name+" deleted", map[string]any{
		"listKey": cur.ListKey,
		"shared":  cur.Shared,
	}); err != nil {
		return nil, err
	}
	c.Status = http.StatusNoContent
	return nil, nil
}

func checkSavedViewAccess[U Account](c *Ctx[U], cur SavedView, sharePermission string) error {
	if !cur.Shared {
		if cur.UserID != c.userID {
			return c.NotFound()
		}
		return nil
	}
	if sharePermission != "" {
		return c.Require(sharePermission)
	}
	if cur.UserID == c.userID {
		return nil
	}
	return c.Fail(403, "forbidden", "Only the owner may change this view.", "Bare eieren kan endre denne visningen.")
}

func loadSavedView(db DB, id, tenantID, viewerID int64) (SavedView, error) {
	var v SavedView
	var shared, isDefault int
	var state string
	err := db.QueryRow(`
		SELECT id, list_key, user_id, name, shared, is_default, state, version, created_at, updated_at
		FROM klar_saved_views
		WHERE id = ? AND tenant_id = ?`, id, tenantID,
	).Scan(&v.ID, &v.ListKey, &v.UserID, &v.Name, &shared, &isDefault, &state, &v.Version, &v.CreatedAt, &v.UpdatedAt)
	if err != nil {
		return SavedView{}, err
	}
	v.Shared = shared != 0
	v.IsDefault = isDefault != 0
	v.State = json.RawMessage(state)
	v.Own = v.UserID == viewerID
	return v, nil
}

func scanSavedView(rows *sql.Rows, viewerID int64) (SavedView, error) {
	var v SavedView
	var shared, isDefault int
	var state string
	if err := rows.Scan(&v.ID, &v.ListKey, &v.UserID, &v.Name, &shared, &isDefault, &state, &v.Version, &v.CreatedAt, &v.UpdatedAt); err != nil {
		return SavedView{}, err
	}
	v.Shared = shared != 0
	v.IsDefault = isDefault != 0
	v.State = json.RawMessage(state)
	v.Own = v.UserID == viewerID
	return v, nil
}

func savedViewNameTaken(db DB, tenantID int64, listKey string, userID int64, name string, shared bool, excludeID int64) (bool, error) {
	var n int
	var err error
	if shared {
		err = db.QueryRow(
			`SELECT count(*) FROM klar_saved_views WHERE tenant_id = ? AND list_key = ? AND shared = 1 AND name = ? AND id != ?`,
			tenantID, listKey, name, excludeID,
		).Scan(&n)
	} else {
		err = db.QueryRow(
			`SELECT count(*) FROM klar_saved_views WHERE tenant_id = ? AND list_key = ? AND user_id = ? AND shared = 0 AND name = ? AND id != ?`,
			tenantID, listKey, userID, name, excludeID,
		).Scan(&n)
	}
	return n > 0, err
}

func clearDefaultSavedViews(db DB, tenantID int64, listKey string, userID int64, shared bool, excludeID int64) error {
	var err error
	if shared {
		_, err = db.Exec(
			`UPDATE klar_saved_views SET is_default = 0 WHERE tenant_id = ? AND list_key = ? AND shared = 1 AND is_default = 1 AND id != ?`,
			tenantID, listKey, excludeID,
		)
	} else {
		_, err = db.Exec(
			`UPDATE klar_saved_views SET is_default = 0 WHERE tenant_id = ? AND list_key = ? AND user_id = ? AND shared = 0 AND is_default = 1 AND id != ?`,
			tenantID, listKey, userID, excludeID,
		)
	}
	return err
}

func boolToInt(b bool) int {
	if b {
		return 1
	}
	return 0
}
