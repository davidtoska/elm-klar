package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"strings"
)

// draft answers GET P/drafts (one draft) and POST P/drafts (save it).
func (c *Ctx) draft() {
	s, w, r, a := c.s, c.w, c.r, c.a
	if r.Method == "GET" {
		record, action := r.URL.Query().Get("record"), r.URL.Query().Get("action")
		if strings.HasPrefix(record, "new:") {
			definition, ok := createAction(strings.TrimPrefix(record, "new:"))
			if !ok || !contains(definition.Roles, a.Role) {
				respondError(w, fail(403, "forbidden", "This draft is not available under your current role."))
				return
			}
		} else {
			if _, e := authorized(s.store.db, a, record); e != nil {
				respondError(w, e)
				return
			}
		}
		var fields string
		var revision int
		e := s.store.db.QueryRow(`SELECT fields,revision FROM drafts WHERE org=? AND actor=? AND record=? AND action=?`, a.Org, a.ID, record, action).Scan(&fields, &revision)
		if errors.Is(e, sql.ErrNoRows) {
			respond(w, 200, Object{"fields": map[string]string{}, "revision": 0})
			return
		}
		if e != nil {
			respondError(w, e)
			return
		}
		var data map[string]string
		_ = json.Unmarshal([]byte(fields), &data)
		respond(w, 200, Object{"fields": data, "revision": revision})
		return
	}
	if r.Method != "POST" {
		respondError(w, fail(405, "methodNotAllowed", "Unsupported draft method."))
		return
	}
	var input struct {
		Record   string            `json:"record"`
		Action   string            `json:"action"`
		Revision int               `json:"revision"`
		Fields   map[string]string `json:"fields"`
	}
	if e := c.decode(&input); e != nil {
		respondError(w, e)
		return
	}
	if strings.HasPrefix(input.Record, "new:") {
		definition, ok := createAction(strings.TrimPrefix(input.Record, "new:"))
		if !ok || !contains(definition.Roles, a.Role) {
			respondError(w, fail(403, "forbidden", "This draft is not available under your current role."))
			return
		}
	} else {
		if _, e := authorized(s.store.db, a, input.Record); e != nil {
			respondError(w, e)
			return
		}
	}
	_, e := c.db.Exec(`INSERT INTO drafts VALUES(?,?,?,?,?,?,?) ON CONFLICT(org,actor,record,action) DO UPDATE SET revision=excluded.revision,fields=excluded.fields,updated=excluded.updated`, a.Org, a.ID, input.Record, input.Action, input.Revision, encoded(input.Fields), now())
	if e != nil {
		respondError(w, e)
		return
	}
	respond(w, 200, Object{"saved": true, "message": "Draft saved. No business action has been submitted."})
}
