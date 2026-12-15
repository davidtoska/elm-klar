package main

import (
	"fmt"
	"net/http"
	"time"
)

func (s *Server) preferences(w http.ResponseWriter, r *http.Request, a Actor) {
	if r.Method == "GET" {
		locale, density := "en", "comfortable"
		_ = s.store.db.QueryRow(`SELECT locale,density FROM preferences WHERE org=? AND actor=?`, a.Org, a.ID).Scan(&locale, &density)
		respond(w, 200, Object{"locale": locale, "density": density})
		return
	}
	if r.Method != "POST" {
		respondError(w, fail(405, "methodNotAllowed", "Unsupported preference method."))
		return
	}
	var input struct {
		Locale  string `json:"locale"`
		Density string `json:"density"`
	}
	if e := readJSON(w, r, &input); e != nil {
		respondError(w, e)
		return
	}
	if !contains([]string{"en", "nb"}, input.Locale) || !contains([]string{"compact", "comfortable"}, input.Density) {
		respondError(w, invalid("preferences", "Unsupported language or density."))
		return
	}
	if _, e := s.store.db.Exec(`INSERT INTO preferences VALUES(?,?,?,?) ON CONFLICT(org,actor) DO UPDATE SET locale=excluded.locale,density=excluded.density`, a.Org, a.ID, input.Locale, input.Density); e != nil {
		respondError(w, e)
		return
	}
	respond(w, 200, Object{"saved": true})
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
		if _, e := o.db.Exec(`DELETE FROM sessions WHERE org=? AND actor=?`, r.Org, id); e != nil {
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
