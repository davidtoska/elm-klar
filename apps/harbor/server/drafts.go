package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"strings"
)

// draft answers GET P/drafts (one draft) and POST P/drafts (save it).
func (c *Ctx) draft() (any, error) {
	s, r, a := c.s, c.r, c.a
	if r.Method == "GET" {
		record, action := r.URL.Query().Get("record"), r.URL.Query().Get("action")
		if strings.HasPrefix(record, "new:") {
			definition, ok := createAction(strings.TrimPrefix(record, "new:"))
			if !ok || !contains(definition.Roles, a.Role) {
				return nil, fail(403, "forbidden", say("This draft is not available under your current role.", "Utkastet er ikke tilgjengelig med rollen du har nå."))
			}
		} else {
			if _, e := authorized(s.store.db, a, record); e != nil {
				return nil, e
			}
		}
		var fields string
		var revision int
		e := s.store.db.QueryRow(`SELECT fields,revision FROM drafts WHERE org=? AND actor=? AND record=? AND action=?`, a.Org, a.ID, record, action).Scan(&fields, &revision)
		if errors.Is(e, sql.ErrNoRows) {
			return Object{"fields": map[string]string{}, "revision": 0}, nil
		}
		if e != nil {
			return nil, e
		}
		var data map[string]string
		_ = json.Unmarshal([]byte(fields), &data)
		return Object{"fields": data, "revision": revision}, nil
	}
	if r.Method != "POST" {
		return nil, fail(405, "methodNotAllowed", say("Unsupported draft method.", "Metoden støttes ikke for utkast."))
	}
	var input struct {
		Record   string            `json:"record"`
		Action   string            `json:"action"`
		Revision int               `json:"revision"`
		Fields   map[string]string `json:"fields"`
	}
	if e := c.decode(&input); e != nil {
		return nil, e
	}
	if strings.HasPrefix(input.Record, "new:") {
		definition, ok := createAction(strings.TrimPrefix(input.Record, "new:"))
		if !ok || !contains(definition.Roles, a.Role) {
			return nil, fail(403, "forbidden", say("This draft is not available under your current role.", "Utkastet er ikke tilgjengelig med rollen du har nå."))
		}
	} else {
		if _, e := authorized(s.store.db, a, input.Record); e != nil {
			return nil, e
		}
	}
	e := c.quietWhenKept(`SELECT count(*) FROM drafts WHERE org=? AND actor=? AND record=? AND action=? AND revision=? AND fields=?`, a.Org, a.ID, input.Record, input.Action, input.Revision, encoded(input.Fields))
	if e != nil {
		return nil, e
	}
	_, e = c.db.Exec(`INSERT INTO drafts VALUES(?,?,?,?,?,?,?) ON CONFLICT(org,actor,record,action) DO UPDATE SET revision=excluded.revision,fields=excluded.fields,updated=excluded.updated`, a.Org, a.ID, input.Record, input.Action, input.Revision, encoded(input.Fields), now())
	if e != nil {
		return nil, e
	}
	return Object{"saved": true, "message": say("Draft saved. No business action has been submitted.", "Utkastet er lagret. Ingen handling er sendt inn.")}, nil
}
