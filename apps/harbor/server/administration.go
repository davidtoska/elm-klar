package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"time"
)

// defaultPreferences are the three tokens of COMMON 1.14 before a person has chosen.
const defaultPreferences = `{"locale":"en","mode":"system","density":"normal"}`

var preferenceTokens = map[string][]string{
	"locale":  {"en", "nb"},
	"mode":    {"light", "dark", "system"},
	"density": {"compact", "normal", "comfortable"},
}

func (st *Store) preferencesOf(a Actor) (json.RawMessage, error) {
	var text string
	e := st.db.QueryRow(`SELECT json FROM preferences WHERE org=? AND actor=?`, a.Org, a.ID).Scan(&text)
	if errors.Is(e, sql.ErrNoRows) {
		return json.RawMessage(defaultPreferences), nil
	}
	return json.RawMessage(text), e
}

func (c *Ctx) getPreferences() {
	prefs, e := c.s.store.preferencesOf(c.a)
	if e != nil {
		respondError(c.w, e)
		return
	}
	respond(c.w, 200, prefs)
}

// putPreferences takes any of locale, mode and density; each must be one of its tokens, and a
// key that is left out keeps its stored value.
func (c *Ctx) putPreferences() {
	var input map[string]string
	if e := readJSON(c.w, c.r, &input); e != nil {
		respondError(c.w, e)
		return
	}
	stored, e := c.s.store.preferencesOf(c.a)
	if e != nil {
		respondError(c.w, e)
		return
	}
	var current map[string]string
	_ = json.Unmarshal(stored, &current)
	for key, value := range input {
		if !contains(preferenceTokens[key], value) {
			respondError(c.w, invalid(key, "Unsupported value for "+key+"."))
			return
		}
		current[key] = value
	}
	text := encoded(current)
	if _, e = c.s.store.db.Exec(`INSERT INTO preferences VALUES(?,?,?) ON CONFLICT(org,actor) DO UPDATE SET json=excluded.json`, c.a.Org, c.a.ID, text); e != nil {
		respondError(c.w, e)
		return
	}
	respond(c.w, 200, json.RawMessage(text))
}

func (o Operation) membership(r Record) (Record, error) {
	id := str(r.Data, "actor")
	f := o.command.Fields
	if id == o.actor.ID {
		return r, invalid("actor", "Use a second administrator to change your own authority.")
	}
	switch o.command.Action {
	case "change-role":
		if !contains([]string{"sales", "commercial", "procurement", "warehouse", "planner", "quality", "finance", "manager", "customer", "supplier", "auditor", "admin"}, f["role"]) {
			return r, invalid("role", "Choose a supported role.")
		}
		if f["role"] == "customer" || f["role"] == "supplier" {
			kind := "customers"
			if f["role"] == "supplier" {
				kind = "suppliers"
			}
			if _, e := o.sameKind(f["scope"], kind); e != nil {
				return r, e
			}
		}
		if _, e := o.db.Exec(`UPDATE memberships SET role=?,scope=? WHERE org=? AND actor=?`, f["role"], f["scope"], r.Org, id); e != nil {
			return r, e
		}
		r.Data["role"] = f["role"]
		r.Data["scope"] = f["scope"]
	case "revoke":
		if _, e := o.db.Exec(`UPDATE memberships SET active=0 WHERE org=? AND actor=?`, r.Org, id); e != nil {
			return r, e
		}
		if _, e := o.db.Exec(`DELETE FROM klar_sessions WHERE user_id IN (SELECT rowid FROM memberships WHERE org=? AND actor=?)`, r.Org, id); e != nil {
			return r, e
		}
		r.Status = "revoked"
	case "restore":
		if _, e := o.db.Exec(`UPDATE memberships SET active=1 WHERE org=? AND actor=?`, r.Org, id); e != nil {
			return r, e
		}
		r.Status = "active"
	}
	return r, o.save(&r)
}

func (o Operation) prepareBulk() (Record, error) {
	f := o.command.Fields
	if e := o.owner(f["owner"]); e != nil {
		return Record{}, e
	}
	targets, e := recordsWhere(o.db, `org=? AND kind='work-items' AND status IN ('ready','backlog','in progress','blocked','awaiting review') AND instr(lower(title),lower(?))>0 ORDER BY id`, o.actor.Org, f["search"])
	if e != nil {
		return Record{}, e
	}
	if len(targets) == 0 {
		return Record{}, invalid("search", "No eligible tasks match this search.")
	}
	if len(targets) > 10000 {
		return Record{}, invalid("search", "Narrow the query to at most 10,000 tasks.")
	}
	items := []Object{}
	for _, r := range targets {
		items = append(items, Object{"target": r.ID, "title": r.Title, "revision": r.Revision, "before": str(r.Data, "owner"), "after": f["owner"], "status": "pending", "reason": ""})
	}
	return o.add("bulk-jobs", fmt.Sprintf("Reassign %d tasks to %s", len(items), f["owner"]), "prepared", "", "", "", Object{"query": f["search"], "owner": f["owner"], "rows": items, "count": len(items), "expires": clock().Add(30 * time.Minute).UTC().Format(time.RFC3339), "succeeded": 0, "failed": 0})
}
func (o Operation) bulk(r Record) (Record, error) {
	if o.command.Action == "cancel" {
		r.Status = "cancelled"
		return r, o.save(&r)
	}
	expires, e := time.Parse(time.RFC3339, str(r.Data, "expires"))
	if e != nil || clock().After(expires) {
		return r, fail(409, "planExpired", "This captured plan expired. Prepare a new plan for remaining tasks.")
	}
	if e = o.owner(str(r.Data, "owner")); e != nil {
		return r, e
	}
	items := objects(r.Data, "rows")
	succeeded, failed := 0, 0
	for _, item := range items {
		if str(item, "status") == "succeeded" {
			succeeded++
			continue
		}
		target, e := o.get(str(item, "target"))
		if e != nil {
			item["status"] = "failed"
			item["reason"] = "Record unavailable to this actor."
			failed++
			continue
		}
		if int64(target.Revision) != num(item, "revision") || !contains([]string{"ready", "backlog", "in progress", "blocked", "awaiting review"}, target.Status) {
			item["status"] = "failed"
			item["reason"] = "The task changed after capture. Prepare a new plan to review it."
			failed++
			continue
		}
		target.Data["owner"] = str(r.Data, "owner")
		if e = o.save(&target); e != nil {
			return r, e
		}
		item["status"] = "succeeded"
		item["reason"] = "Assignment saved; existing bookings retained."
		succeeded++
	}
	r.Data["rows"] = items
	r.Data["succeeded"] = succeeded
	r.Data["failed"] = failed
	r.Status = "completed"
	if failed > 0 {
		r.Status = "partial"
	}
	return r, o.save(&r)
}
