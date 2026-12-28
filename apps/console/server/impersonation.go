package main

import (
	"database/sql"
	"encoding/json"
	"strings"
	"time"
	"unicode/utf8"

	klar "github.com/davidtoska/elm-klar/klar-go"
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

// viewAs is called by Config.Tenant for a staff session that carries an impersonation. A session
// that ran out, whose member was deactivated or whose customer withdrew consent ends here, on the
// request that notices it, and the request goes on as the staff user (F3).
func (s *Server) viewAs(c *klar.Ctx[*User], staff *User, impID int64) (*User, error) {
	now := c.Now()
	im, ended, err := loadImpersonation(c.DB, impID)
	if err == sql.ErrNoRows || (err == nil && ended) {
		_, e := c.DB.Exec(`UPDATE session_info SET impersonation_id=NULL WHERE token_hash=?`, staff.tokenHash)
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
		if member, err = loadMember(c.DB, im.MemberID); err != nil {
			return nil, err
		}
		var support sql.NullString
		if err := c.DB.QueryRow(`SELECT support_access_until FROM tenants WHERE id=?`, im.TenantID).Scan(&support); err != nil {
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
		row, closed, err := closeImpersonation(tx, im, reason, now, nil)
		if err != nil {
			return nil, err
		}
		if closed {
			if err := insertAudit(tx, now, row, ipOf(c.R), deviceOf(c.R), ""); err != nil {
				return nil, err
			}
		}
		return staff, tx.Commit()
	}
	member.actor, member.imp, member.tokenHash = staff, im, staff.tokenHash
	return member, nil
}

// closeImpersonation closes the session and answers its audit row: the staff user is the actor for
// a stop or a sign-out, System for an expiry or a withdrawn consent. Closing twice does nothing.
func closeImpersonation(db DB, im *impersonation, reason string, at time.Time, by *User) (auditRow, bool, error) {
	var row auditRow
	res, err := db.Exec(`UPDATE impersonations SET ended_at=?, end_reason=? WHERE id=? AND ended_at IS NULL`, stamp(at), reason, im.ID)
	if err != nil {
		return row, false, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return row, false, nil
	}
	if _, err := db.Exec(`UPDATE session_info SET impersonation_id=NULL WHERE impersonation_id=?`, im.ID); err != nil {
		return row, false, err
	}
	var staff, member string
	if err := db.QueryRow(`SELECT (SELECT name FROM users WHERE id=?), (SELECT name FROM users WHERE id=?)`, im.StaffID, im.MemberID).Scan(&staff, &member); err != nil {
		return row, false, err
	}
	row = auditRow{UserID: im.StaffID, UserName: staff, Entity: "impersonation", EntityID: im.ID, TenantID: im.TenantID,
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
	return row, true, nil
}

func (c *Ctx) endImpersonation(im *impersonation, reason string) error {
	by := c.User
	if by.actor != nil {
		by = by.actor
	}
	row, closed, err := closeImpersonation(c.DB, im, reason, c.Now(), by)
	if err != nil || !closed {
		return err
	}
	return c.auditAs(row)
}

// Routes and permissions that stay closed in every impersonation mode (section 2).
var blockedWhileImpersonating = map[string]bool{
	"apikey.create": true, "apikey.rotate": true, "webhook.secret": true, "security.manage": true,
	"sso.manage": true, "billing.changePlan": true, "billing.cancel": true, "role.manage": true,
}

var blockedImpersonationRoutes = map[string]bool{
	"PUT /api/preferences": true, "PUT /api/profile": true, "GET /api/profile/sessions": true,
	"DELETE /api/profile/sessions/{id}": true, "POST /api/profile/password": true, "POST /api/mfa/enrol": true, "PUT /api/saved-views/{list}": true,
	"GET /api/notifications": true, "POST /api/notifications/read": true, "POST /api/notifications/dismiss": true,
}

// impersonationGate applies the rules of a running session before the route's own scope: the
// blocked list in both modes, then read-only for a write in the read mode. A query always passes.
func impersonationGate(c *klar.Ctx[*User], rt route, im *impersonation) error {
	if blockedWhileImpersonating[rt.permission] || blockedImpersonationRoutes[rt.method+" "+rt.pattern] {
		return c.Fail(403, "blockedWhileImpersonating", "This is not available while you view the product as a member.", "Dette er ikke tilgjengelig mens du ser produktet som et medlem.")
	}
	if rt.kind == "write" && im.Mode != "write" {
		return c.Fail(403, "readOnlyImpersonation", "This session is read-only: nothing can be changed while you view as a member.", "Denne økten er skrivebeskyttet: ingenting kan endres mens du ser som et medlem.")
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
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if in.Mode == "" {
		in.Mode = "read"
	}
	if in.Minutes == 0 {
		in.Minutes = 30
	}
	in.Reason = strings.TrimSpace(in.Reason)
	v := c.Fields()
	if utf8.RuneCountInString(in.Reason) < 10 {
		v.Add("reason", "Give a reason of at least 10 characters, such as a ticket reference.", "Oppgi en grunn på minst 10 tegn, for eksempel en saksreferanse.")
	}
	if in.Minutes != 15 && in.Minutes != 30 && in.Minutes != 60 {
		v.Add("minutes", "Choose 15, 30 or 60 minutes.", "Velg 15, 30 eller 60 minutter.")
	}
	if in.Mode != "read" && in.Mode != "write" {
		v.Add("mode", "Choose read-only or with changes.", "Velg skrivebeskyttet eller med endringer.")
	}
	if in.TenantID <= 0 {
		v.Add("tenantId", "Choose an organisation.", "Velg en organisasjon.")
	}
	if in.MemberID <= 0 {
		v.Add("memberId", "Choose a member.", "Velg et medlem.")
	}
	if err := v.Err(); err != nil {
		return nil, err
	}
	if in.Mode == "write" {
		if err := c.Require("impersonate.write"); err != nil {
			return nil, err
		}
	}
	var member, tenantName, status string
	var active int
	var support sql.NullString
	err := c.DB.QueryRow(`SELECT u.name,u.active,t.name,t.status,t.support_access_until FROM users u JOIN tenants t ON t.id=u.tenant_id
WHERE u.id=? AND u.tenant_id=? AND u.kind='member'`, in.MemberID, in.TenantID).Scan(&member, &active, &tenantName, &status, &support)
	if err == sql.ErrNoRows {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	if status == "cancelled" || status == "pendingDeletion" {
		return nil, c.Fail(409, "tenantClosed", "This organisation is closed.", "Organisasjonen er stengt.")
	}
	if !supportOpen(support, c.Now()) {
		return nil, c.Fail(409, "supportAccessDisabled", "The customer has not granted support access.", "Kunden har ikke gitt støttetilgang.")
	}
	if active != 1 {
		return nil, c.Fail(409, "memberInactive", "This member is deactivated and cannot be viewed.", "Dette medlemmet er deaktivert og kan ikke vises.")
	}
	now := c.Now()
	ends := now.Add(time.Duration(in.Minutes) * time.Minute)
	res, err := c.DB.Exec(`INSERT INTO impersonations(staff_id,member_id,tenant_id,reason,mode,started_at,ends_at,writes) VALUES(?,?,?,?,?,?,?,0)`,
		c.User.ID, in.MemberID, in.TenantID, in.Reason, in.Mode, stamp(now), stamp(ends))
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if _, err := c.DB.Exec(`UPDATE session_info SET impersonation_id=? WHERE token_hash=?`, id, c.User.tokenHash); err != nil {
		return nil, err
	}
	detail, _ := json.Marshal(map[string]any{"reason": in.Reason, "mode": in.Mode, "minutes": in.Minutes})
	if err := c.auditAs(auditRow{UserID: c.User.ID, UserName: c.User.Name, Action: "impersonation.start", Entity: "impersonation", EntityID: id,
		Summary: c.User.Name + " started viewing " + tenantName + " as " + member + ": " + in.Reason, Detail: string(detail),
		TenantID: in.TenantID, ActorKind: "staff", OnBehalfID: in.MemberID, OnBehalfName: member}); err != nil {
		return nil, err
	}
	if err := c.notifyOwners(in.TenantID, kindImpersonationStarted, map[string]any{"staff": c.User.Name, "reason": in.Reason, "mode": in.Mode, "minutes": in.Minutes}, "impersonation", id); err != nil {
		return nil, err
	}
	c.Status = 201
	return map[string]any{"id": id, "endsAt": ends.UnixMilli(), "mode": in.Mode}, nil
}

// stopImpersonation: DELETE /api/impersonations/current ends the caller's own session; allowed in
// every mode.
func stopImpersonation(c *Ctx) (any, error) {
	if c.User.imp == nil {
		return nil, c.Fail(409, "notImpersonating", "You are not viewing as a member.", "Du ser ikke som et medlem.")
	}
	if err := c.endImpersonation(c.User.imp, "stopped"); err != nil {
		return nil, err
	}
	return map[string]any{"ok": true, "tenantId": c.User.imp.TenantID}, nil
}

// endImpersonationByStaff: POST /api/impersonations/{id}/end closes any running session.
func endImpersonationByStaff(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	im, ended, err := loadImpersonation(c.DB, id)
	if err == sql.ErrNoRows {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	if ended || !im.EndsAt.After(c.Now()) {
		return nil, c.Fail(409, "notActive", "This session has already ended.", "Denne økten er allerede avsluttet.")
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
	case !ended.Valid && endsAt.After(c.Now()):
		r.Status = "active"
	case !ended.Valid:
		r.Status, r.EndReason = "ended", "expired"
	default:
		r.Status = "ended"
	}
	return r, nil
}

func (c *Ctx) impersonationItem(id int64) (any, error) {
	r, err := c.scanImpersonation(c.DB.QueryRow(`SELECT `+impersonationColumns+` FROM `+impersonationFrom+` WHERE i.id=?`, id))
	if err == sql.ErrNoRows {
		return nil, c.NotFound()
	}
	return r, err
}

// listImpersonations: GET /api/impersonations with the filters staff, tenant, active, mode, date and q.
func listImpersonations(c *Ctx) (any, error) {
	l := newList(c, impersonationColumns, impersonationFrom, `i.id`, map[string]string{
		"started": `i.started_at`, "staff": `s.name COLLATE NOCASE`, "member": `m.name COLLATE NOCASE`,
		"tenant": `t.name COLLATE NOCASE`, "mode": `i.mode`, "writes": `i.writes`,
	}, "started", "desc")
	l.Search(c.Param("q"), "i.reason", "s.name", "m.name", "t.name")
	l.intFilter("staff", "i.staff_id", "=")
	l.intFilter("tenant", "i.tenant_id", "=")
	l.enum("mode", "i.mode", []string{"read", "write"})
	switch c.Param("active") {
	case "":
	case "true":
		l.Where(`i.ended_at IS NULL AND i.ends_at > ?`, stamp(c.Now()))
	case "false":
		l.Where(`(i.ended_at IS NOT NULL OR i.ends_at <= ?)`, stamp(c.Now()))
	default:
		l.bad("active")
	}
	l.dateFilter("i.started_at")
	return c.page(l, func(rows *sql.Rows) (any, error) { return c.scanImpersonation(rows) })
}

// getImpersonation: GET /api/impersonations/{id}: the row and the audit rows of the session.
func getImpersonation(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	item, err := c.impersonationItem(id)
	if err != nil {
		return nil, err
	}
	row := item.(impersonationRow)
	end := stamp(c.Now())
	if row.EndedAt != nil {
		end = stamp(time.UnixMilli(*row.EndedAt))
	}
	rows, err := c.DB.Query(`SELECT id,at,user_name,actor_kind,action,summary,on_behalf_of_name FROM audit_full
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
	if err := c.DB.QueryRow(`SELECT support_access_until FROM tenants WHERE id=?`, c.Tenant()).Scan(&until); err != nil {
		return nil, err
	}
	choice := supportChoice(until, c.Now())
	var untilAt *int64
	if choice == "24h" || choice == "7d" {
		untilAt = nullMoment(until)
	}
	rows, err := c.DB.Query(`SELECT `+impersonationColumns+` FROM `+impersonationFrom+` WHERE i.tenant_id=? ORDER BY i.started_at DESC, i.id DESC LIMIT 50`, c.Tenant())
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
	if c.User.Kind == "staff" {
		return nil, c.Fail(403, "customerOnly", "Only the customer can change support access.", "Bare kunden kan endre støttetilgangen.")
	}
	var in struct {
		Until string `json:"until"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	now := c.Now()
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
		return nil, c.Invalid("until", "Choose off, 24 hours, 7 days or until revoked.", "Velg av, 24 timer, 7 dager eller til den trekkes tilbake.")
	}
	var before sql.NullString
	if err := c.DB.QueryRow(`SELECT support_access_until FROM tenants WHERE id=?`, c.Tenant()).Scan(&before); err != nil {
		return nil, err
	}
	if supportSame(before, value) {
		return c.asItIs(c.supportAnswer())
	}
	if _, err := c.DB.Exec(`UPDATE tenants SET support_access_until=? WHERE id=?`, value, c.Tenant()); err != nil {
		return nil, err
	}
	if value == nil {
		rows, err := c.DB.Query(`SELECT id FROM impersonations WHERE tenant_id=? AND ended_at IS NULL`, c.Tenant())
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
			im, _, err := loadImpersonation(c.DB, id)
			if err != nil {
				return nil, err
			}
			if err := c.endImpersonation(im, "accessRevoked"); err != nil {
				return nil, err
			}
		}
	}
	if err := c.audit("support-access.update", "tenant", c.Tenant(), c.User.Name+" set support access to "+in.Until,
		changes(change{Field: "supportAccess", From: supportChoice(before, now), To: in.Until})); err != nil {
		return nil, err
	}
	return c.supportAnswer()
}

// supportSame tells whether the access stands so already. 24 hours and 7 days count from the press, so the
// same choice within a minute is the press repeated; later it is a choice to have it for longer. A period
// that has run out is not "off": the choice to end it is told in the log.
func supportSame(before sql.NullString, value any) bool {
	if !before.Valid || value == nil {
		return !before.Valid && value == nil
	}
	if before.String == value {
		return true
	}
	was, err := time.Parse(time.RFC3339, before.String)
	if err != nil {
		return false
	}
	is, err := time.Parse(time.RFC3339, value.(string))
	return err == nil && is.Sub(was).Abs() < time.Minute
}

// endViewOnSignOut ends the support view of a session that signs out (the request then goes on
// as the staff user).
// KLAR-GO GAP: no hook in klar's DELETE /api/session. klar-go's answer is a sign-out route of the
// application's own with Ctx.SignOut, but Config.SessionPolicy and Config.Tenant can refuse that
// one (an address outside the list, a closed organisation), and the package's route would still
// leave the view open. So the view ends here, in Config.Tenant, which every sign-out passes.
func (s *Server) endViewOnSignOut(c *klar.Ctx[*User], staff *User, impID int64) error {
	im, ended, err := loadImpersonation(c.DB, impID)
	if err == sql.ErrNoRows || ended {
		return nil
	}
	if err != nil {
		return err
	}
	tx, err := s.store.db.Begin()
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()
	row, closed, err := closeImpersonation(tx, im, "signedOut", c.Now(), staff)
	if err != nil {
		return err
	}
	if closed {
		if err := insertAudit(tx, c.Now(), row, ipOf(c.R), deviceOf(c.R), c.R.Header.Get("Idempotency-Key")); err != nil {
			return err
		}
	}
	return tx.Commit()
}
