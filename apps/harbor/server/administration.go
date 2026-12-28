package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"strings"
	"time"
)

// defaultPreferences are the three tokens of COMMON 1.14 before a person has chosen.
// The language is then the browser's.
const defaultPreferences = `{"locale":"en","mode":"system","density":"normal"}`

var preferenceTokens = map[string][]string{
	"locale":  {"en", "nb"},
	"mode":    {"light", "dark", "system"},
	"density": {"compact", "normal", "comfortable"},
}

func (st *Store) preferencesOf(r *http.Request, a Actor) (json.RawMessage, error) {
	var text string
	e := st.db.QueryRow(`SELECT json FROM preferences WHERE org=? AND actor=?`, a.Org, a.ID).Scan(&text)
	if errors.Is(e, sql.ErrNoRows) {
		return json.RawMessage(strings.Replace(defaultPreferences, `"en"`, `"`+language(r)+`"`, 1)), nil
	}
	return json.RawMessage(text), e
}

// languageOf is the language a person reads: the one they chose in the app ("nb" or "en"), else
// the browser's.
func (s *Server) languageOf(r *http.Request, a Actor) string {
	var stored struct{ Locale string }
	if prefs, e := s.store.preferencesOf(r, a); e == nil && json.Unmarshal(prefs, &stored) == nil && stored.Locale != "" {
		return stored.Locale
	}
	return language(r)
}

func (c *Ctx) getPreferences() (any, error) {
	prefs, e := c.s.store.preferencesOf(c.r, c.a)
	if e != nil {
		return nil, e
	}
	return prefs, nil
}

// quietWhenKept leaves the log alone when the count says that what is saved is already kept: the page
// sends the same choice, views or draft again with a new key after an answer that was lost.
func (c *Ctx) quietWhenKept(count string, args ...any) error {
	n := 0
	e := c.db.QueryRow(count, args...).Scan(&n)
	if n > 0 {
		c.kc.NoAudit()
	}
	return e
}

// putPreferences takes any of locale, mode and density; each must be one of its tokens, and a
// key that is left out keeps its stored value.
func (c *Ctx) putPreferences() (any, error) {
	var input map[string]string
	if e := c.decode(&input); e != nil {
		return nil, e
	}
	stored, e := c.s.store.preferencesOf(c.r, c.a)
	if e != nil {
		return nil, e
	}
	var current map[string]string
	_ = json.Unmarshal(stored, &current)
	for key, value := range input {
		if !contains(preferenceTokens[key], value) {
			return nil, invalid(key, say("Unsupported value for ", "Verdien støttes ikke for ")+key+".")
		}
		current[key] = value
	}
	text := encoded(current)
	if e = c.quietWhenKept(`SELECT count(*) FROM preferences WHERE org=? AND actor=? AND json=?`, c.a.Org, c.a.ID, text); e != nil {
		return nil, e
	}
	if _, e = c.db.Exec(`INSERT INTO preferences VALUES(?,?,?) ON CONFLICT(org,actor) DO UPDATE SET json=excluded.json`, c.a.Org, c.a.ID, text); e != nil {
		return nil, e
	}
	return json.RawMessage(text), nil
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
		return Record{}, invalid("search", say("No eligible tasks match this search.", "Ingen oppgaver som kan tildeles, passer til søket."))
	}
	if len(targets) > 10000 {
		return Record{}, invalid("search", say("Narrow the query to at most 10,000 tasks.", "Snevre inn søket til høyst 10 000 oppgaver."))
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
		return r, fail(409, "planExpired", say("This captured plan expired. Prepare a new plan for remaining tasks.", "Denne planen er utløpt. Lag en ny plan for oppgavene som gjenstår."))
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
			item["reason"] = say("Record unavailable to this actor.", "Du har ikke tilgang til oppgaven.")
			failed++
			continue
		}
		if int64(target.Revision) != num(item, "revision") || !contains([]string{"ready", "backlog", "in progress", "blocked", "awaiting review"}, target.Status) {
			item["status"] = "failed"
			item["reason"] = say("The task changed after capture. Prepare a new plan to review it.", "Oppgaven er endret etter at planen ble laget. Lag en ny plan for å se på den.")
			failed++
			continue
		}
		target.Data["owner"] = str(r.Data, "owner")
		if e = o.save(&target); e != nil {
			return r, e
		}
		item["status"] = "succeeded"
		item["reason"] = say("Assignment saved; existing bookings retained.", "Tildelingen er lagret; avtalte tider beholdes.")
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
