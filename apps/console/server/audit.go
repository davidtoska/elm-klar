package main

import (
	"encoding/json"
	"strings"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// change is one field of an edit, the detail of an audit row.
type change = klar.Change

func changes(list ...change) []change { return list }

// auditRow is a row of klar_audit with Console's actor kind, address, device and the
// impersonated member (audit_context). Zero values mean "none".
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

// audit writes the row of the current user for a change, in the request's transaction. While
// a staff user views as a member, klar names the staff user as the actor (User.AuditName);
// the member goes to on_behalf_of.
func (c *Ctx) audit(action, entity string, id int64, summary string, detail any) error {
	if err := c.Audit(action, entity, id, c.inOwnName(summary), detail); err != nil {
		return err
	}
	return c.ownContext()
}

// inOwnName is the sentence of a row with the person who did it as its subject. The handlers begin
// it with the name of the request's user; while a staff user views as a member that is the member,
// and the sentence says "Astrid Lund as Kari Nordmann edited ...".
func (c *Ctx) inOwnName(summary string) string {
	u := c.User
	if u == nil || u.actor == nil || !strings.HasPrefix(summary, u.Name) {
		return summary
	}
	return u.actor.Name + " as " + summary
}

// ownContext is context for a row the request's own user is the actor of.
func (c *Ctx) ownContext() error {
	r := auditRow{ActorKind: actorKindOf(c.User)}
	if u := c.User; u.actor != nil {
		r.ActorKind, r.OnBehalfID, r.OnBehalfName = "staff", u.ID, u.Name
	}
	return c.context(r)
}

// auditAs is audit for a row of a support view: it belongs to the view's tenant, and System is the
// actor when a rule ended the view (UserID 0), whoever sent the request.
// KLAR-GO GAP: inside a user's change klar-go writes every row in the name of that user; a row of
// the system is corrected after it is written.
func (c *Ctx) auditAs(r auditRow) error {
	var detail any
	if r.Detail != "" {
		detail = json.RawMessage(r.Detail)
	}
	if err := c.AuditIn(r.TenantID, r.Action, r.Entity, r.EntityID, r.Summary, detail); err != nil {
		return err
	}
	if r.UserID == 0 {
		if _, err := c.DB.Exec(`UPDATE klar_audit SET user_id=NULL, user_name=? WHERE id=(SELECT MAX(id) FROM klar_audit)`, r.UserName); err != nil {
			return err
		}
	}
	if r.ActorKind == "" {
		r.ActorKind = "user"
	}
	return c.context(r)
}

// context stores the address, device and actor kind of the audit row just written in the
// request's transaction.
func (c *Ctx) context(r auditRow) error {
	var bid any
	if r.OnBehalfID != 0 {
		bid = r.OnBehalfID
	}
	_, err := c.DB.Exec(`INSERT INTO audit_context(audit_id,actor_kind,ip,user_agent,on_behalf_of_id,on_behalf_of_name)
SELECT MAX(id),?,?,?,?,? FROM klar_audit`, r.ActorKind, ipOf(c.R), deviceOf(c.R), bid, r.OnBehalfName)
	return err
}

// insertAudit writes a row outside a request's own change: a seed, the ticker, the end of a
// support view noticed by a read.
// KLAR-GO GAP: klar-go writes an audit row only in a change or an App.Run, with the user of the
// session or the job's actor. These rows name simulated members, or System inside a user's
// change, or are written by a GET.
func insertAudit(db DB, at time.Time, r auditRow, ip, ua, key string) error {
	var uid, tid, bid any
	if r.UserID != 0 {
		uid = r.UserID
	}
	if r.TenantID != 0 {
		tid = r.TenantID
	}
	if r.OnBehalfID != 0 {
		bid = r.OnBehalfID
	}
	if r.Detail == "" {
		r.Detail = "{}"
	}
	res, err := db.Exec(`INSERT INTO klar_audit(at,user_id,user_name,tenant_id,action,entity,entity_id,summary,detail,idempotency_key) VALUES(?,?,?,?,?,?,?,?,?,?)`,
		stamp(at), uid, r.UserName, tid, r.Action, r.Entity, r.EntityID, r.Summary, r.Detail, key)
	if err != nil {
		return err
	}
	id, err := res.LastInsertId()
	if err != nil {
		return err
	}
	if r.ActorKind == "" {
		r.ActorKind = "user"
	}
	_, err = db.Exec(`INSERT INTO audit_context(audit_id,actor_kind,ip,user_agent,on_behalf_of_id,on_behalf_of_name) VALUES(?,?,?,?,?,?)`,
		id, r.ActorKind, ip, ua, bid, r.OnBehalfName)
	return err
}

// auditIn is audit for a platform route that acts on one tenant it names after the fact (a
// created tenant, a transition): the row belongs to that tenant.
func (c *Ctx) auditIn(tenant int64, action, entity string, id int64, summary string, detail any) error {
	if err := c.AuditIn(tenant, action, entity, id, c.inOwnName(summary), detail); err != nil {
		return err
	}
	return c.ownContext()
}
