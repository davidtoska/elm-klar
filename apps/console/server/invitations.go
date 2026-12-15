package main

import (
	"crypto/rand"
	"database/sql"
	"net/mail"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"
)

const (
	invitationLifeDays = 7
	maxResends         = 5
	restoreWindow      = 60 * time.Second
	maxInviteRows      = 50
)

var invitationStatuses = []string{"pending", "accepted", "expired", "revoked"}

// effStatus is the status of an invitation as the person sees it: a pending one past its expiry
// is expired (expiry is applied on read; the stored text is swept when a write meets it).
func (c *Ctx) effStatus() string {
	return `CASE WHEN i.status='pending' AND i.expires_at<='` + stamp(c.now()) + `' THEN 'expired' ELSE i.status END`
}

type invitationItem struct {
	ID            int64  `json:"id"`
	Email         string `json:"email"`
	RoleID        int64  `json:"roleId"`
	RoleName      string `json:"roleName"`
	Status        string `json:"status"`
	InvitedByName string `json:"invitedByName"`
	CreatedAt     *int64 `json:"createdAt"`
	ExpiresAt     *int64 `json:"expiresAt"`
	SentCount     int    `json:"sentCount"`
	AcceptedAt    *int64 `json:"acceptedAt"`
	RevokedAt     *int64 `json:"revokedAt"`
	AcceptLink    string `json:"acceptLink,omitempty"`
}

func (c *Ctx) invitationColumns() string {
	return `i.id,i.email,i.role_id,COALESCE(r.name,''),` + c.effStatus() + `,i.invited_by_name,i.created_at,i.expires_at,i.sent_count,i.accepted_at,i.revoked_at`
}

const invitationFrom = `invitations i LEFT JOIN roles r ON r.id=i.role_id`

func scanInvitation(rows interface{ Scan(...any) error }) (invitationItem, error) {
	var it invitationItem
	var created, expires string
	var accepted, revoked sql.NullString
	if err := rows.Scan(&it.ID, &it.Email, &it.RoleID, &it.RoleName, &it.Status, &it.InvitedByName, &created, &expires, &it.SentCount, &accepted, &revoked); err != nil {
		return it, err
	}
	it.CreatedAt, it.ExpiresAt, it.AcceptedAt, it.RevokedAt = moment(created), moment(expires), nullMoment(accepted), nullMoment(revoked)
	return it, nil
}

func (c *Ctx) loadInvitation(id int64) (*invitationItem, error) {
	it, err := scanInvitation(c.db.QueryRow(`SELECT `+c.invitationColumns()+` FROM `+invitationFrom+` WHERE i.id=? AND i.tenant_id=?`, id, c.tenantID))
	if err == sql.ErrNoRows {
		return nil, fail(404, "notFound", c.msgNotFound())
	}
	return &it, err
}

// listInvitations: GET T/invitations (member.read).
func listInvitations(c *Ctx) (any, error) {
	l := newList(c.invitationColumns(), invitationFrom, `i.id`, map[string]string{
		"email": `i.email COLLATE NOCASE`, "role": `r.name COLLATE NOCASE`, "invitedBy": `i.invited_by_name COLLATE NOCASE`,
		"sent": `i.created_at`, "expires": `i.expires_at`, "status": c.effStatus(),
	}, "sent", "desc")
	l.and(`i.tenant_id = ?`, c.tenantID)
	l.like(c.str("q"), "i.email", "i.invited_by_name")
	vals := c.values("status")
	for _, v := range vals {
		if !oneOf(v, invitationStatuses) {
			c.badValue(l, "status")
			break
		}
	}
	l.in(c.effStatus(), vals)
	return c.paged(l, func(rows *sql.Rows) (any, error) { return scanInvitation(rows) })
}

// seatInfo is what the invite page shows: seats not yet taken by a member or a live invitation
// (it may be negative) and the price of one extra seat.
func (c *Ctx) seatInfo() (left int, seatMinor int64, currency string, err error) {
	var seats, active, pending int
	var plan string
	if err = c.db.QueryRow(`SELECT seats,plan_key,currency,
(SELECT COUNT(*) FROM users WHERE tenant_id=? AND kind='member' AND active=1),
(SELECT COUNT(*) FROM invitations WHERE tenant_id=? AND status='pending' AND expires_at>?)
FROM tenants WHERE id=?`, c.tenantID, c.tenantID, stamp(c.now()), c.tenantID).Scan(&seats, &plan, &currency, &active, &pending); err != nil {
		return
	}
	err = c.db.QueryRow(`SELECT pp.seat_minor FROM plan_prices pp JOIN plans p ON p.id=pp.plan_id
WHERE p.key=? AND pp.currency=? AND pp.effective_from<=? ORDER BY pp.version DESC LIMIT 1`, plan, currency, c.now().UTC().Format("2006-01-02")).Scan(&seatMinor)
	if err == sql.ErrNoRows {
		err = nil
	}
	return seats - active - pending, seatMinor, currency, err
}

// invitationOptions: GET T/invitations/options (member.invite): roles to offer and the seats.
func invitationOptions(c *Ctx) (any, error) {
	left, price, currency, err := c.seatInfo()
	if err != nil {
		return nil, err
	}
	return map[string]any{"roles": c.tenantRoles(), "seatsLeft": left, "seatMinor": price, "currency": currency}, nil
}

// sweepExpired stores the expiry of this tenant's pending invitations that are past it, so the
// unique pending index no longer holds their address.
func (c *Ctx) sweepExpired() error {
	_, err := c.db.Exec(`UPDATE invitations SET status='expired' WHERE tenant_id=? AND status='pending' AND expires_at<=?`, c.tenantID, stamp(c.now()))
	return err
}

// newInvitation is the one place an invitation is written (the invite page and the tenant
// wizard's owner invitation). It returns the id and the plain token, which is never stored.
func (c *Ctx) newInvitation(tenantID int64, email string, roleID int64, days int) (int64, string, error) {
	now := c.now()
	token := newToken()
	res, err := c.db.Exec(`INSERT INTO invitations(tenant_id,email,role_id,status,token_hash,invited_by,invited_by_name,created_at,expires_at)
VALUES(?,?,?,'pending',?,?,?,?,?)`, tenantID, email, roleID, tokenHash(token), c.user.ID, c.user.Name, stamp(now), stamp(now.Add(time.Duration(days)*24*time.Hour)))
	if err != nil {
		return 0, "", err
	}
	id, err := res.LastInsertId()
	return id, token, err
}

// createInvitations: POST T/invitations (member.invite). All rows or none.
func createInvitations(c *Ctx) (any, error) {
	var in struct {
		Invitations []struct {
			Email  string `json:"email"`
			RoleID int64  `json:"roleId"`
		} `json:"invitations"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	v := fieldErrors{}
	if n := len(in.Invitations); n < 1 || n > maxInviteRows {
		v.add("invitations", c.say("Invite 1 to 50 people at a time.", "Inviter 1 til 50 personer om gangen."))
		return nil, v.err()
	}
	if err := c.sweepExpired(); err != nil {
		return nil, err
	}
	seen := map[string]bool{}
	roleNames := map[int64]string{}
	for i, row := range in.Invitations {
		key := "invitations." + strconv.Itoa(i) + "."
		email := strings.ToLower(strings.TrimSpace(row.Email))
		in.Invitations[i].Email = email
		if a, err := mail.ParseAddress(email); err != nil || a.Address != email || len(email) > 200 {
			v.add(key+"email", c.say("Enter a valid email address.", "Skriv inn en gyldig e-postadresse."))
		} else if seen[email] {
			v.add(key+"email", c.say("This address is listed twice.", "Denne adressen står to ganger."))
		} else {
			seen[email] = true
			var used int
			if err := c.db.QueryRow(`SELECT (SELECT COUNT(*) FROM users WHERE email=?) + (SELECT COUNT(*) FROM invitations WHERE email=? COLLATE NOCASE AND status='pending')`, email, email).Scan(&used); err != nil {
				return nil, err
			}
			if used > 0 {
				var account int
				if err := c.db.QueryRow(`SELECT COUNT(*) FROM users WHERE email=?`, email).Scan(&account); err != nil {
					return nil, err
				}
				if account > 0 {
					v.add(key+"email", c.say("This address already has an account.", "Denne adressen har allerede en konto."))
				} else {
					v.add(key+"email", c.say("This address is already invited.", "Denne adressen er allerede invitert."))
				}
			}
		}
		name, ok, err := c.roleName(row.RoleID)
		if err != nil {
			return nil, err
		}
		if !ok {
			v.add(key+"roleId", c.say("Choose a role of this organisation.", "Velg en rolle i denne organisasjonen."))
		}
		roleNames[row.RoleID] = name
	}
	if err := v.err(); err != nil {
		return nil, err
	}
	items := []invitationItem{}
	for _, row := range in.Invitations {
		id, token, err := c.newInvitation(c.tenantID, row.Email, row.RoleID, invitationLifeDays)
		if err != nil {
			return nil, err
		}
		if err := c.audit("invitation.create", "invitation", id, c.user.Name+" invited "+row.Email+" as "+roleNames[row.RoleID], nil); err != nil {
			return nil, err
		}
		it, err := c.loadInvitation(id)
		if err != nil {
			return nil, err
		}
		it.AcceptLink = "/invite/" + token
		items = append(items, *it)
	}
	left, _, _, err := c.seatInfo()
	if err != nil {
		return nil, err
	}
	c.status = 201
	return map[string]any{"items": items, "seatsLeft": left}, nil
}

// resendInvitation: POST T/invitations/{id}/resend (invitation.resend): pending or expired,
// at most five sends; a new token and expiry.
func resendInvitation(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	it, err := c.loadInvitation(id)
	if err != nil {
		return nil, err
	}
	if it.Status != "pending" && it.Status != "expired" {
		return nil, fail(409, "invalidTransition", c.say("Only a pending or expired invitation can be sent again.", "Bare en ventende eller utløpt invitasjon kan sendes på nytt."))
	}
	if it.SentCount >= maxResends {
		return nil, fail(409, "tooManySends", c.say("This invitation has been sent 5 times.", "Denne invitasjonen er sendt 5 ganger."))
	}
	var other int
	if err := c.db.QueryRow(`SELECT COUNT(*) FROM invitations WHERE tenant_id=? AND email=? COLLATE NOCASE AND status='pending' AND id<>? AND expires_at>?`, c.tenantID, it.Email, id, stamp(c.now())).Scan(&other); err != nil {
		return nil, err
	}
	if other > 0 {
		return nil, fail(409, "alreadyInvited", c.say("This address is already invited.", "Denne adressen er allerede invitert."))
	}
	if err := c.sweepExpired(); err != nil {
		return nil, err
	}
	token := newToken()
	now := c.now()
	if _, err := c.db.Exec(`UPDATE invitations SET status='pending',token_hash=?,created_at=?,expires_at=?,sent_count=sent_count+1 WHERE id=?`,
		tokenHash(token), stamp(now), stamp(now.Add(invitationLifeDays*24*time.Hour)), id); err != nil {
		return nil, err
	}
	if err := c.audit("invitation.resend", "invitation", id, c.user.Name+" sent the invitation to "+it.Email+" again", nil); err != nil {
		return nil, err
	}
	out, err := c.loadInvitation(id)
	if err != nil {
		return nil, err
	}
	out.AcceptLink = "/invite/" + token
	return out, nil
}

// revokeInvitation: DELETE T/invitations/{id} (invitation.revoke): only a live pending one.
func revokeInvitation(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	it, err := c.loadInvitation(id)
	if err != nil {
		return nil, err
	}
	if it.Status != "pending" {
		return nil, fail(409, "invalidTransition", c.say("Only a pending invitation can be revoked.", "Bare en ventende invitasjon kan trekkes tilbake."))
	}
	if _, err := c.db.Exec(`UPDATE invitations SET status='revoked',revoked_at=?,revoked_by=? WHERE id=?`, stamp(c.now()), c.user.ID, id); err != nil {
		return nil, err
	}
	if err := c.audit("invitation.revoke", "invitation", id, c.user.Name+" revoked the invitation to "+it.Email, nil); err != nil {
		return nil, err
	}
	return c.loadInvitation(id)
}

// restoreInvitation: POST T/invitations/{id}/restore (invitation.revoke): within 60 seconds of
// the revoke, by the same person, and while no newer pending invitation holds the address.
func restoreInvitation(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	it, err := c.loadInvitation(id)
	if err != nil {
		return nil, err
	}
	cannot := fail(409, "cannotRestore", c.say("This invitation can no longer be restored.", "Denne invitasjonen kan ikke lenger gjenopprettes."))
	var revokedAt sql.NullString
	var revokedBy sql.NullInt64
	if err := c.db.QueryRow(`SELECT revoked_at,revoked_by FROM invitations WHERE id=?`, id).Scan(&revokedAt, &revokedBy); err != nil {
		return nil, err
	}
	if it.Status != "revoked" || !revokedAt.Valid || !revokedBy.Valid || revokedBy.Int64 != c.user.ID {
		return nil, cannot
	}
	at, err := time.Parse(time.RFC3339, revokedAt.String)
	if err != nil || c.now().Sub(at) > restoreWindow {
		return nil, cannot
	}
	var newer int
	if err := c.db.QueryRow(`SELECT COUNT(*) FROM invitations WHERE tenant_id=? AND email=? COLLATE NOCASE AND status='pending' AND id<>?`, c.tenantID, it.Email, id).Scan(&newer); err != nil {
		return nil, err
	}
	if newer > 0 {
		return nil, cannot
	}
	if _, err := c.db.Exec(`UPDATE invitations SET status='pending',revoked_at=NULL,revoked_by=NULL WHERE id=?`, id); err != nil {
		return nil, err
	}
	if err := c.audit("invitation.restore", "invitation", id, c.user.Name+" restored the invitation to "+it.Email, nil); err != nil {
		return nil, err
	}
	return c.loadInvitation(id)
}

// invite is an invitation found by its token.
type invite struct {
	ID         int64
	TenantID   int64
	TenantName string
	Email      string
	RoleID     int64
	RoleName   string
	Inviter    string
	State      string // valid, expired, revoked, accepted
}

// findInvite looks the token up. nil means unknown. A closed organisation counts as revoked.
func (c *Ctx) findInvite(db DB, token string) (*invite, error) {
	var inv invite
	var status, expires, tenantStatus string
	err := db.QueryRow(`SELECT i.id,i.tenant_id,t.name,t.status,i.email,i.role_id,COALESCE(r.name,''),i.invited_by_name,i.status,i.expires_at
FROM invitations i JOIN tenants t ON t.id=i.tenant_id LEFT JOIN roles r ON r.id=i.role_id WHERE i.token_hash=?`, tokenHash(token)).
		Scan(&inv.ID, &inv.TenantID, &inv.TenantName, &tenantStatus, &inv.Email, &inv.RoleID, &inv.RoleName, &inv.Inviter, &status, &expires)
	if err == sql.ErrNoRows {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	switch {
	case status == "accepted":
		inv.State = "accepted"
	case status == "revoked" || tenantStatus == "cancelled" || tenantStatus == "pendingDeletion":
		inv.State = "revoked"
	case status == "expired" || expires <= stamp(c.now()):
		inv.State = "expired"
	default:
		inv.State = "valid"
	}
	return &inv, nil
}

// acceptInfo: GET /api/invitations/accept/{token} (open). An unknown token says nothing else.
func acceptInfo(c *Ctx) (any, error) {
	inv, err := c.findInvite(c.db, c.r.PathValue("token"))
	if err != nil {
		return nil, err
	}
	if inv == nil {
		return map[string]any{"state": "unknown"}, nil
	}
	if inv.State != "valid" {
		return map[string]any{"state": inv.State, "inviterName": inv.Inviter}, nil
	}
	return map[string]any{"state": "valid", "tenantName": inv.TenantName, "roleName": inv.RoleName, "inviterName": inv.Inviter, "email": inv.Email}, nil
}

// acceptInvitation: POST /api/invitations/accept/{token} (open, no Idempotency-Key). One
// transaction creates the member, marks the invitation accepted and opens the session.
func acceptInvitation(c *Ctx) (any, error) {
	var in struct {
		Name     string `json:"name"`
		Password string `json:"password"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	token := c.r.PathValue("token")
	inv, err := c.findInvite(c.db, token)
	if err != nil {
		return nil, err
	}
	switch {
	case inv == nil:
		return nil, fail(404, "notFound", c.msgNotFound())
	case inv.State == "accepted":
		return nil, fail(409, "invitationUsed", c.say("This invitation has already been used.", "Denne invitasjonen er allerede brukt."))
	case inv.State == "expired":
		return nil, fail(409, "invitationExpired", c.say("This invitation has expired.", "Denne invitasjonen har utløpt."))
	case inv.State == "revoked":
		return nil, fail(409, "invitationRevoked", c.say("This invitation was withdrawn.", "Denne invitasjonen er trukket tilbake."))
	}
	in.Name = strings.TrimSpace(in.Name)
	v := fieldErrors{}
	if n := utf8.RuneCountInString(in.Name); n < 1 || n > 120 {
		v.add("name", c.say("Enter a name of 1 to 120 characters.", "Skriv inn et navn på 1 til 120 tegn."))
	}
	if utf8.RuneCountInString(in.Password) < 10 {
		v.add("password", c.say("Use at least 10 characters.", "Bruk minst 10 tegn."))
	}
	if err := v.err(); err != nil {
		return nil, err
	}
	var taken int
	if err := c.db.QueryRow(`SELECT COUNT(*) FROM users WHERE email=?`, inv.Email).Scan(&taken); err != nil {
		return nil, err
	}
	if taken > 0 {
		return nil, fail(409, "accountExists", c.say("This address already has an account.", "Denne adressen har allerede en konto."))
	}
	salt := make([]byte, 16)
	_, _ = rand.Read(salt)
	hash := hashPassword(in.Password, salt)
	now := c.now()
	tx, err := c.s.store.db.Begin()
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback() }()
	res, err := tx.Exec(`UPDATE invitations SET status='accepted',accepted_at=? WHERE id=? AND status='pending'`, stamp(now), inv.ID)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n != 1 {
		return nil, fail(409, "invitationUsed", c.say("This invitation has already been used.", "Denne invitasjonen er allerede brukt."))
	}
	res, err = tx.Exec(`INSERT INTO users(kind,tenant_id,role_id,email,name,password_hash,active,mfa,last_seen_at,created_at) VALUES('member',?,?,?,?,?,1,'none',?,?)`,
		inv.TenantID, inv.RoleID, inv.Email, in.Name, hash, stamp(now), stamp(now))
	if err != nil {
		return nil, err
	}
	uid, err := res.LastInsertId()
	if err != nil {
		return nil, err
	}
	if err := c.writeRow(tx, auditRow{UserID: uid, UserName: in.Name, Action: "invitation.accept", Entity: "invitation", EntityID: inv.ID,
		Summary: in.Name + " accepted the invitation to " + inv.TenantName, TenantID: inv.TenantID, ActorKind: "user"}); err != nil {
		return nil, err
	}
	session, err := c.insertSession(tx, uid)
	if err != nil {
		return nil, err
	}
	if err := tx.Commit(); err != nil {
		return nil, err
	}
	c.setSessionCookie(session)
	u := User{ID: uid, Kind: "member", TenantID: inv.TenantID, RoleID: inv.RoleID, Email: inv.Email, Name: in.Name, MFA: "none"}
	if u.perms, err = memberPerms(c.db, u.RoleID); err != nil {
		return nil, err
	}
	c.status = 201
	return c.s.sessionAnswer(c.db, &u)
}
