package main

import (
	"encoding/json"
	"time"
)

// auditRow is one row of audit_log (COMMON 1.9 plus Console's actor kind, IP, device and the
// impersonated member). Zero values mean "none".
type auditRow struct {
	UserID       int64
	UserName     string
	Action       string
	Entity       string
	EntityID     int64
	Summary      string
	Detail       string
	TenantID     int64
	ActorKind    string
	OnBehalfID   int64
	OnBehalfName string
}

// writeRow inserts the row inside the caller's DB (the request's transaction for a write),
// filling the time, IP, device and idempotency key from the request.
func (c *Ctx) writeRow(db DB, r auditRow) error {
	if r.ActorKind == "" {
		r.ActorKind = "user"
	}
	// While a staff user views as a member, the row names the staff user as the actor and the
	// member in on_behalf_of (section 2).
	if u := c.user; u != nil && u.actor != nil && r.OnBehalfID == 0 && r.UserID == u.ID {
		r.UserID, r.UserName, r.ActorKind = u.actor.ID, u.actor.Name, "staff"
		r.OnBehalfID, r.OnBehalfName = u.ID, u.Name
	}
	ua := c.r.UserAgent()
	if len(ua) > 200 {
		ua = ua[:200]
	}
	return insertAudit(db, c.now(), r, c.ip(), ua, c.key)
}

func insertAudit(db DB, at time.Time, r auditRow, ip, ua, key string) error {
	var uid, eid, tid, bid any
	if r.UserID != 0 {
		uid = r.UserID
	}
	if r.EntityID != 0 {
		eid = r.EntityID
	}
	if r.TenantID != 0 {
		tid = r.TenantID
	}
	if r.OnBehalfID != 0 {
		bid = r.OnBehalfID
	}
	_, err := db.Exec(`INSERT INTO audit_log(at,user_id,user_name,action,entity,entity_id,summary,detail,idempotency_key,tenant_id,actor_kind,ip,user_agent,on_behalf_of_id,on_behalf_of_name)
VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`,
		stamp(at), uid, r.UserName, r.Action, r.Entity, eid, r.Summary, r.Detail, key, tid, r.ActorKind, ip, ua, bid, r.OnBehalfName)
	return err
}

// audit writes the row of the current user for a change, in the request's transaction.
// detail is JSON-encoded; for an edit it is {"changes":[{"field","from","to"}]}.
func (c *Ctx) audit(action, entity string, id int64, summary string, detail any) error {
	c.audited = true
	text := ""
	if detail != nil {
		raw, err := json.Marshal(detail)
		if err != nil {
			return err
		}
		text = string(raw)
	}
	r := auditRow{UserID: c.user.ID, UserName: c.user.Name, Action: action, Entity: entity, EntityID: id,
		Summary: summary, Detail: text, TenantID: c.tenantID, ActorKind: actorKindOf(c.user)}
	if r.TenantID == 0 && c.user.Kind == "member" {
		r.TenantID = c.user.TenantID
	}
	return c.writeRow(c.db, r)
}

// changeDetail is the detail of an edit.
type change struct {
	Field string `json:"field"`
	From  any    `json:"from"`
	To    any    `json:"to"`
}

func changes(list ...change) map[string]any { return map[string]any{"changes": list} }
