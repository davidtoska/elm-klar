package main

import (
	"database/sql"
	"encoding/json"
	"net/http"
	"strings"
	"time"
	"unicode/utf8"
)

// impersonation is one running or finished "view as" session (section 3, S8).
type impersonation struct {
	ID, StaffID, MemberID, TenantID int64
	Reason, Mode                    string
	StartedAt, EndsAt               time.Time
	Writes                          int
}

const supportForever = "9999-12-31T00:00:00Z"

// loadImpersonation reads one row; ended says whether it was closed.
func loadImpersonation(db DB, id int64) (*impersonation, bool, error) {
	var im impersonation
	var started, ends string
	var ended sql.NullString
	err := db.QueryRow(`SELECT id,staff_id,member_id,tenant_id,reason,mode,started_at,ends_at,ended_at,writes FROM impersonations WHERE id=?`, id).
		Scan(&im.ID, &im.StaffID, &im.MemberID, &im.TenantID, &im.Reason, &im.Mode, &started, &ends, &ended, &im.Writes)
	if err != nil {
		return nil, false, err
	}
	im.StartedAt, _ = time.Parse(time.RFC3339, started)
	im.EndsAt, _ = time.Parse(time.RFC3339, ends)
	return &im, ended.Valid, nil
}

// supportOpen says whether the customer's consent is in force at now.
func supportOpen(until sql.NullString, now time.Time) bool {
	if !until.Valid {
		return false
	}
	t, err := time.Parse(time.RFC3339, until.String)
	return err == nil && t.After(now)
}

// loadMember reads an active member with the tenant permissions of the role, for viewing as.
func loadMember(db DB, id int64) (*User, error) {
	var u User
	err := db.QueryRow(`SELECT id,kind,COALESCE(tenant_id,0),COALESCE(role_id,0),email,name,mfa FROM users WHERE id=? AND kind='member' AND active=1`, id).
		Scan(&u.ID, &u.Kind, &u.TenantID, &u.RoleID, &u.Email, &u.Name, &u.MFA)
	if err == sql.ErrNoRows {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	if u.perms, err = memberPerms(db, u.RoleID); err != nil {
		return nil, err
	}
	return &u, nil
}

// viewAs is called by authenticate for a staff session that carries an impersonation. A session
// that ran out, whose member was deactivated or whose customer withdrew consent ends here, on the
// request that notices it, and the request goes on as the staff user (F3).
func (s *Server) viewAs(r *http.Request, staff *User, impID int64, now time.Time) (*User, error) {
	im, ended, err := loadImpersonation(s.store.db, impID)
	if err == sql.ErrNoRows || (err == nil && ended) {
		_, e := s.store.db.Exec(`UPDATE sessions SET impersonation_id=NULL WHERE token_hash=?`, staff.tokenHash)
		return staff, e
	}
	if err != nil {
		return nil, err
	}
	reason := ""
	var member *User
	if !im.EndsAt.After(now) {
		reason = "expired"
	} else {
		if member, err = loadMember(s.store.db, im.MemberID); err != nil {
			return nil, err
		}
		var support sql.NullString
		if err := s.store.db.QueryRow(`SELECT support_access_until FROM tenants WHERE id=?`, im.TenantID).Scan(&support); err != nil {
			return nil, err
		}
		if member == nil || !supportOpen(support, now) {
			reason = "accessRevoked"
		}
	}
	if reason != "" {
		tx, err := s.store.db.Begin()
		if err != nil {
			return nil, err
		}
		defer func() { _ = tx.Rollback() }()
		ua := r.UserAgent()
		if len(ua) > 200 {
			ua = ua[:200]
		}
		if err := endImpersonation(tx, im, reason, now, ipOf(r), ua, "", nil); err != nil {
			return nil, err
		}
		return staff, tx.Commit()
	}
	member.actor, member.imp, member.tokenHash = staff, im, staff.tokenHash
	return member, nil
}

// endImpersonation closes the session and writes its audit row: the staff user is the actor for
// a stop or a sign-out, System for an expiry or a withdrawn consent. Closing twice does nothing.
func endImpersonation(db DB, im *impersonation, reason string, at time.Time, ip, ua, key string, by *User) error {
	res, err := db.Exec(`UPDATE impersonations SET ended_at=?, end_reason=? WHERE id=? AND ended_at IS NULL`, stamp(at), reason, im.ID)
	if err != nil {
		return err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return nil
	}
	if _, err := db.Exec(`UPDATE sessions SET impersonation_id=NULL WHERE impersonation_id=?`, im.ID); err != nil {
		return err
	}
	var staff, member string
	if err := db.QueryRow(`SELECT (SELECT name FROM users WHERE id=?), (SELECT name FROM users WHERE id=?)`, im.StaffID, im.MemberID).Scan(&staff, &member); err != nil {
		return err
	}
	row := auditRow{UserID: im.StaffID, UserName: staff, Entity: "impersonation", EntityID: im.ID, TenantID: im.TenantID,
		ActorKind: "staff", OnBehalfID: im.MemberID, OnBehalfName: member}
	switch reason {
	case "expired":
		row.Action, row.Summary = "impersonation.expire", "The session of "+staff+" as "+member+" expired"
		row.UserID, row.UserName, row.ActorKind = 0, "System", "system"
	case "accessRevoked":
		row.Action, row.Summary = "impersonation.end", "The session of "+staff+" as "+member+" ended: support access is no longer granted"
		row.UserID, row.UserName, row.ActorKind = 0, "System", "system"
	case "signedOut":
		row.Action, row.Summary = "impersonation.end", staff+" signed out while viewing as "+member
	default:
		row.Action, row.Summary = "impersonation.stop", staff+" stopped viewing as "+member
		if by != nil && by.ID != im.StaffID {
			row.UserID, row.UserName, row.Summary = by.ID, by.Name, by.Name+" ended the session of "+staff+" as "+member
		}
	}
	return insertAudit(db, at, row, ip, ua, key)
}

func (c *Ctx) endImpersonation(im *impersonation, reason string) error {
	c.audited = true
	ua := c.r.UserAgent()
	if len(ua) > 200 {
		ua = ua[:200]
	}
	by := c.user
	if by.actor != nil {
		by = by.actor
	}
	return endImpersonation(c.db, im, reason, c.now(), c.ip(), ua, c.key, by)
}

// Routes and permissions that stay closed in every impersonation mode (section 2).
var blockedWhileImpersonating = map[string]bool{
	"apikey.create": true, "apikey.rotate": true, "webhook.secret": true, "security.manage": true,
	"sso.manage": true, "billing.changePlan": true, "billing.cancel": true, "role.manage": true,
}

var blockedImpersonationRoutes = map[string]bool{
	"PUT /api/preferences": true, "PUT /api/profile": true, "GET /api/profile/sessions": true,
	"DELETE /api/profile/sessions/{id}": true, "POST /api/notifications/read": true, "PUT /api/saved-views/{list}": true,
}

// impersonationGate applies the rules of a running session before the route's own scope: the
// blocked list in both modes, then read-only for a write in the read mode. A query always passes.
func (c *Ctx) impersonationGate() error {
	rt := c.rt
	if blockedWhileImpersonating[rt.permission] || blockedImpersonationRoutes[rt.method+" "+rt.pattern] {
		return fail(403, "blockedWhileImpersonating", c.say("This is not available while you view the product as a member.", "Dette er ikke tilgjengelig mens du ser produktet som et medlem."))
	}
	if rt.kind == "write" && c.user.imp.Mode != "write" {
		return fail(403, "readOnlyImpersonation", c.say("This session is read-only: nothing can be changed while you view as a member.", "Denne økten er skrivebeskyttet: ingenting kan endres mens du ser som et medlem."))
	}
	return nil
}

type startBody struct {
	TenantID int64  `json:"tenantId"`
	MemberID int64  `json:"memberId"`
	Reason   string `json:"reason"`
	Minutes  int    `json:"minutes"`
	Mode     string `json:"mode"`
}

// startImpersonation: POST /api/impersonations. The session switches the caller's own session to
// the member; the answer is the new session's id and end.
func startImpersonation(c *Ctx) (any, error) {
	var in startBody
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	if in.Mode == "" {
		in.Mode = "read"
	}
	if in.Minutes == 0 {
		in.Minutes = 30
	}
	in.Reason = strings.TrimSpace(in.Reason)
	v := fieldErrors{}
	if utf8.RuneCountInString(in.Reason) < 10 {
		v.add("reason", c.say("Give a reason of at least 10 characters, such as a ticket reference.", "Oppgi en grunn på minst 10 tegn, for eksempel en saksreferanse."))
	}
	if in.Minutes != 15 && in.Minutes != 30 && in.Minutes != 60 {
		v.add("minutes", c.say("Choose 15, 30 or 60 minutes.", "Velg 15, 30 eller 60 minutter."))
	}
	if in.Mode != "read" && in.Mode != "write" {
		v.add("mode", c.say("Choose read-only or with changes.", "Velg skrivebeskyttet eller med endringer."))
	}
	if in.TenantID <= 0 {
		v.add("tenantId", c.say("Choose an organisation.", "Velg en organisasjon."))
	}
	if in.MemberID <= 0 {
		v.add("memberId", c.say("Choose a member.", "Velg et medlem."))
	}
	if err := v.err(); err != nil {
		return nil, err
	}
	if in.Mode == "write" {
		if err := c.require("impersonate.write"); err != nil {
			return nil, err
		}
	}
	var member, tenantName, status string
	var active int
	var support sql.NullString
	err := c.db.QueryRow(`SELECT u.name,u.active,t.name,t.status,t.support_access_until FROM users u JOIN tenants t ON t.id=u.tenant_id
WHERE u.id=? AND u.tenant_id=? AND u.kind='member'`, in.MemberID, in.TenantID).Scan(&member, &active, &tenantName, &status, &support)
	if err == sql.ErrNoRows {
		return nil, fail(404, "notFound", c.msgNotFound())
	}
	if err != nil {
		return nil, err
	}
	if status == "cancelled" || status == "pendingDeletion" {
		return nil, fail(409, "tenantClosed", c.say("This organisation is closed.", "Organisasjonen er stengt."))
	}
	if !supportOpen(support, c.now()) {
		return nil, fail(409, "supportAccessDisabled", c.say("The customer has not granted support access.", "Kunden har ikke gitt støttetilgang."))
	}
	if active != 1 {
		return nil, fail(409, "memberInactive", c.say("This member is deactivated and cannot be viewed.", "Dette medlemmet er deaktivert og kan ikke vises."))
	}
	now := c.now()
	ends := now.Add(time.Duration(in.Minutes) * time.Minute)
	res, err := c.db.Exec(`INSERT INTO impersonations(staff_id,member_id,tenant_id,reason,mode,started_at,ends_at,writes) VALUES(?,?,?,?,?,?,?,0)`,
		c.user.ID, in.MemberID, in.TenantID, in.Reason, in.Mode, stamp(now), stamp(ends))
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if _, err := c.db.Exec(`UPDATE sessions SET impersonation_id=? WHERE token_hash=?`, id, c.user.tokenHash); err != nil {
		return nil, err
	}
	detail, _ := json.Marshal(map[string]any{"reason": in.Reason, "mode": in.Mode, "minutes": in.Minutes})
	c.audited = true
	if err := c.writeRow(c.db, auditRow{UserID: c.user.ID, UserName: c.user.Name, Action: "impersonation.start", Entity: "impersonation", EntityID: id,
		Summary: c.user.Name + " started viewing " + tenantName + " as " + member + ": " + in.Reason, Detail: string(detail),
		TenantID: in.TenantID, ActorKind: "staff", OnBehalfID: in.MemberID, OnBehalfName: member}); err != nil {
		return nil, err
	}
	if err := c.notifyOwners(in.TenantID, kindImpersonationStarted, map[string]any{"staff": c.user.Name, "reason": in.Reason, "mode": in.Mode, "minutes": in.Minutes}, "impersonation", id); err != nil {
		return nil, err
	}
	c.status = 201
	return map[string]any{"id": id, "endsAt": ends.UnixMilli(), "mode": in.Mode}, nil
}

// stopImpersonation: DELETE /api/impersonations/current ends the caller's own session; allowed in
// every mode.
func stopImpersonation(c *Ctx) (any, error) {
	if c.user.imp == nil {
		return nil, fail(409, "notImpersonating", c.say("You are not viewing as a member.", "Du ser ikke som et medlem."))
	}
	if err := c.endImpersonation(c.user.imp, "stopped"); err != nil {
		return nil, err
	}
	return map[string]any{"ok": true, "tenantId": c.user.imp.TenantID}, nil
}

// endImpersonationByStaff: POST /api/impersonations/{id}/end closes any running session.
func endImpersonationByStaff(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	im, ended, err := loadImpersonation(c.db, id)
	if err == sql.ErrNoRows {
		return nil, fail(404, "notFound", c.msgNotFound())
	}
	if err != nil {
		return nil, err
	}
	if ended || !im.EndsAt.After(c.now()) {
		return nil, fail(409, "notActive", c.say("This session has already ended.", "Denne økten er allerede avsluttet."))
	}
	if err := c.endImpersonation(im, "stopped"); err != nil {
		return nil, err
	}
	return c.impersonationItem(id)
}

type impersonationRow struct {
	ID         int64  `json:"id"`
	StaffID    int64  `json:"staffId"`
	StaffName  string `json:"staffName"`
	MemberID   int64  `json:"memberId"`
	MemberName string `json:"memberName"`
	TenantID   int64  `json:"tenantId"`
	TenantName string `json:"tenantName"`
	Reason     string `json:"reason"`
	Mode       string `json:"mode"`
	StartedAt  *int64 `json:"startedAt"`
	EndsAt     *int64 `json:"endsAt"`
	EndedAt    *int64 `json:"endedAt"`
	Status     string `json:"status"`
	EndReason  string `json:"endReason"`
	Writes     int    `json:"writes"`
}

const impersonationColumns = `i.id,i.staff_id,s.name,i.member_id,m.name,i.tenant_id,t.name,i.reason,i.mode,i.started_at,i.ends_at,i.ended_at,COALESCE(i.end_reason,''),i.writes`
const impersonationFrom = `impersonations i JOIN users s ON s.id=i.staff_id JOIN users m ON m.id=i.member_id JOIN tenants t ON t.id=i.tenant_id`

// scanImpersonation also decides the status: active while not ended and not past its end, else
// ended with the reason the sweep or the request recorded (expired when nobody noticed yet).
func (c *Ctx) scanImpersonation(rows interface{ Scan(...any) error }) (impersonationRow, error) {
	var r impersonationRow
	var started, ends string
	var ended sql.NullString
	if err := rows.Scan(&r.ID, &r.StaffID, &r.StaffName, &r.MemberID, &r.MemberName, &r.TenantID, &r.TenantName, &r.Reason, &r.Mode,
		&started, &ends, &ended, &r.EndReason, &r.Writes); err != nil {
		return r, err
	}
	r.StartedAt, r.EndsAt, r.EndedAt = moment(started), moment(ends), nullMoment(ended)
	endsAt, _ := time.Parse(time.RFC3339, ends)
	switch {
	case !ended.Valid && endsAt.After(c.now()):
		r.Status = "active"
	case !ended.Valid:
		r.Status, r.EndReason = "ended", "expired"
	default:
		r.Status = "ended"
	}
	return r, nil
}

func (c *Ctx) impersonationItem(id int64) (any, error) {
	r, err := c.scanImpersonation(c.db.QueryRow(`SELECT `+impersonationColumns+` FROM `+impersonationFrom+` WHERE i.id=?`, id))
	if err == sql.ErrNoRows {
		return nil, fail(404, "notFound", c.msgNotFound())
	}
	return r, err
}

// listImpersonations: GET /api/impersonations with the filters staff, tenant, active, mode, date and q.
func listImpersonations(c *Ctx) (any, error) {
	l := newList(impersonationColumns, impersonationFrom, `i.id`, map[string]string{
		"started": `i.started_at`, "staff": `s.name COLLATE NOCASE`, "member": `m.name COLLATE NOCASE`,
		"tenant": `t.name COLLATE NOCASE`, "mode": `i.mode`, "writes": `i.writes`,
	}, "started", "desc")
	l.like(c.str("q"), "i.reason", "s.name", "m.name", "t.name")
	c.intFilter(l, "staff", "i.staff_id", "=")
	c.intFilter(l, "tenant", "i.tenant_id", "=")
	c.enumFilter(l, "mode", "i.mode", []string{"read", "write"})
	switch c.str("active") {
	case "":
	case "true":
		l.and(`i.ended_at IS NULL AND i.ends_at > ?`, stamp(c.now()))
	case "false":
		l.and(`(i.ended_at IS NOT NULL OR i.ends_at <= ?)`, stamp(c.now()))
	default:
		c.badValue(l, "active")
	}
	c.dateFilter(l, "i.started_at")
	return c.paged(l, func(rows *sql.Rows) (any, error) { return c.scanImpersonation(rows) })
}

// getImpersonation: GET /api/impersonations/{id}: the row and the audit rows of the session.
func getImpersonation(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	item, err := c.impersonationItem(id)
	if err != nil {
		return nil, err
	}
	row := item.(impersonationRow)
	end := stamp(c.now())
	if row.EndedAt != nil {
		end = stamp(time.UnixMilli(*row.EndedAt))
	}
	rows, err := c.db.Query(`SELECT id,at,user_name,actor_kind,action,summary,on_behalf_of_name FROM audit_log
WHERE (entity='impersonation' AND entity_id=?) OR (user_id=? AND on_behalf_of_id=? AND at >= ? AND at <= ?)
ORDER BY at, id LIMIT 200`, id, row.StaffID, row.MemberID, stamp(time.UnixMilli(*row.StartedAt)), end)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	audit := []map[string]any{}
	for rows.Next() {
		var aid int64
		var at, name, kind, action, summary, behalf string
		if err := rows.Scan(&aid, &at, &name, &kind, &action, &summary, &behalf); err != nil {
			return nil, err
		}
		audit = append(audit, map[string]any{"id": aid, "at": moment(at), "userName": name, "actorKind": kind,
			"action": action, "summary": summary, "onBehalfOfName": behalf})
	}
	return map[string]any{"session": row, "audit": audit}, rows.Err()
}

// supportChoice names the customer's consent for the Radio: off, 24h, 7d or open.
func supportChoice(until sql.NullString, now time.Time) string {
	if !supportOpen(until, now) {
		return "off"
	}
	if until.String == supportForever {
		return "open"
	}
	t, _ := time.Parse(time.RFC3339, until.String)
	if t.Sub(now) <= 24*time.Hour {
		return "24h"
	}
	return "7d"
}

func (c *Ctx) supportAnswer() (any, error) {
	var until sql.NullString
	if err := c.db.QueryRow(`SELECT support_access_until FROM tenants WHERE id=?`, c.tenantID).Scan(&until); err != nil {
		return nil, err
	}
	choice := supportChoice(until, c.now())
	var untilAt *int64
	if choice == "24h" || choice == "7d" {
		untilAt = nullMoment(until)
	}
	rows, err := c.db.Query(`SELECT `+impersonationColumns+` FROM `+impersonationFrom+` WHERE i.tenant_id=? ORDER BY i.started_at DESC, i.id DESC LIMIT 50`, c.tenantID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	sessions := []impersonationRow{}
	for rows.Next() {
		r, err := c.scanImpersonation(rows)
		if err != nil {
			return nil, err
		}
		sessions = append(sessions, r)
	}
	return map[string]any{"choice": choice, "untilAt": untilAt, "sessions": sessions}, rows.Err()
}

// getSupportAccess: GET T/support-access.
func getSupportAccess(c *Ctx) (any, error) { return c.supportAnswer() }

// putSupportAccess: PUT T/support-access is the customer's own decision. Staff never switch it
// on (403 customerOnly); switching off ends every running session of the tenant.
func putSupportAccess(c *Ctx) (any, error) {
	if c.user.Kind == "staff" {
		return nil, fail(403, "customerOnly", c.say("Only the customer can change support access.", "Bare kunden kan endre støttetilgangen."))
	}
	var in struct {
		Until string `json:"until"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	now := c.now()
	var value any
	switch in.Until {
	case "off":
	case "24h":
		value = stamp(now.Add(24 * time.Hour))
	case "7d":
		value = stamp(now.Add(7 * 24 * time.Hour))
	case "open":
		value = supportForever
	default:
		return nil, fieldErrors{"until": c.say("Choose off, 24 hours, 7 days or until revoked.", "Velg av, 24 timer, 7 dager eller til den trekkes tilbake.")}.err()
	}
	var before sql.NullString
	if err := c.db.QueryRow(`SELECT support_access_until FROM tenants WHERE id=?`, c.tenantID).Scan(&before); err != nil {
		return nil, err
	}
	if _, err := c.db.Exec(`UPDATE tenants SET support_access_until=? WHERE id=?`, value, c.tenantID); err != nil {
		return nil, err
	}
	if value == nil {
		rows, err := c.db.Query(`SELECT id FROM impersonations WHERE tenant_id=? AND ended_at IS NULL`, c.tenantID)
		if err != nil {
			return nil, err
		}
		var ids []int64
		for rows.Next() {
			var id int64
			if err := rows.Scan(&id); err != nil {
				_ = rows.Close()
				return nil, err
			}
			ids = append(ids, id)
		}
		_ = rows.Close()
		for _, id := range ids {
			im, _, err := loadImpersonation(c.db, id)
			if err != nil {
				return nil, err
			}
			if err := c.endImpersonation(im, "accessRevoked"); err != nil {
				return nil, err
			}
		}
	}
	if err := c.audit("support-access.update", "tenant", c.tenantID, c.user.Name+" set support access to "+in.Until,
		changes(change{Field: "supportAccess", From: supportChoice(before, now), To: in.Until})); err != nil {
		return nil, err
	}
	return c.supportAnswer()
}
