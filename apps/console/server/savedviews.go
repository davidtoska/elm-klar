package main

import (
	"database/sql"
	"encoding/json"
	"io"
	"net/http"
)

// sharedView is a view every staff person sees, locked: the client marks it
// SavedViews.asShared |> SavedViews.asLocked. query is the list's address query.
type sharedView struct {
	Key   string `json:"key"`
	Name  string `json:"name"`
	Query string `json:"query"`
}

// sharedViews per list name; the keys of this map are the lists that may keep views.
var sharedViews = map[string][]sharedView{
	"tenants": {
		{"trials", "Trials", "status=trial&sort=created&dir=desc"},
		{"suspended", "Suspended", "status=suspended"},
		{"top-mrr", "Top MRR", "status=active&sort=mrr&dir=desc"},
	},
}

const savedViewsMax = 64 << 10

func savedList(c *Ctx) (string, error) {
	list := c.r.PathValue("list")
	if _, ok := sharedViews[list]; !ok {
		return "", fail(404, "notFound", c.msgNotFound())
	}
	return list, nil
}

// getSavedViews: GET /api/saved-views/{list}. The person's own views (as the client stored
// them) and the shared views of the list.
func getSavedViews(c *Ctx) (any, error) {
	list, err := savedList(c)
	if err != nil {
		return nil, err
	}
	own := json.RawMessage("[]")
	var text string
	err = c.db.QueryRow(`SELECT json FROM saved_views WHERE user_id=? AND list=?`, c.user.ID, list).Scan(&text)
	if err != nil && err != sql.ErrNoRows {
		return nil, err
	}
	if err == nil {
		own = json.RawMessage(text)
	}
	return map[string]any{"own": own, "shared": sharedViews[list]}, nil
}

// putSavedViews: PUT /api/saved-views/{list}. Stores only the person's own views: a JSON
// array under 64 KiB. The shared ones are never stored.
func putSavedViews(c *Ctx) (any, error) {
	list, err := savedList(c)
	if err != nil {
		return nil, err
	}
	body, err := io.ReadAll(http.MaxBytesReader(c.w, c.r.Body, maxBody))
	if err != nil {
		return nil, bodyError(err)
	}
	var in struct {
		Own []json.RawMessage `json:"own"`
	}
	if err := json.Unmarshal(body, &in); err != nil || in.Own == nil {
		return nil, fail(400, "badRequest", c.say("Send {\"own\": [...]}.", "Send {\"own\": [...]}."))
	}
	raw, _ := json.Marshal(in.Own)
	if len(raw) > savedViewsMax {
		return nil, fail(422, "validation", c.say("Too many saved views.", "For mange lagrede visninger.")).(*Problem).withField("own", c.say("At most 64 KiB.", "Høyst 64 KiB."))
	}
	if _, err := c.db.Exec(`INSERT INTO saved_views(user_id,list,json) VALUES(?,?,?) ON CONFLICT(user_id,list) DO UPDATE SET json=excluded.json`,
		c.user.ID, list, string(raw)); err != nil {
		return nil, err
	}
	if err := c.audit("savedViews.update", "savedViews", 0, c.user.Name+" saved views of "+list, map[string]any{"count": len(in.Own)}); err != nil {
		return nil, err
	}
	return map[string]any{"own": json.RawMessage(raw), "shared": sharedViews[list]}, nil
}
