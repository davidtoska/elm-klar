package main

import (
	"crypto/rand"
	"database/sql"
	"encoding/hex"
	"fmt"
	"net/mail"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// newToken is the secret of an invitation link; only its hash is stored.
func newToken() string {
	b := make([]byte, 32)
	_, _ = rand.Read(b)
	return hex.EncodeToString(b)
}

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
	return `CASE WHEN i.status='pending' AND i.expires_at<='` + stamp(c.Now()) + `' THEN 'expired' ELSE i.status END`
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
	it, err := scanInvitation(c.DB.QueryRow(`SELECT `+c.invitationColumns()+` FROM `+invitationFrom+` WHERE i.id=? AND i.tenant_id=?`, id, c.Tenant()))
	if err == sql.ErrNoRows {
		return nil, c.NotFound()
	}
	return &it, err
}

// listInvitations: GET T/invitations (member.read).
func listInvitations(c *Ctx) (any, error) {
	l := newList(c, c.invitationColumns(), invitationFrom, `i.id`, map[string]string{
		"email": `i.email COLLATE NOCASE`, "role": `r.name COLLATE NOCASE`, "invitedBy": `i.invited_by_name COLLATE NOCASE`,
		"sent": `i.created_at`, "expires": `i.expires_at`, "status": c.effStatus(),
	}, "sent", "desc")
	l.Tenant = "i.tenant_id"
	l.Search(c.Param("q"), "i.email", "i.invited_by_name")
	vals := l.values("status")
	for _, v := range vals {
		if !oneOf(v, invitationStatuses) {
			l.bad("status")
			break
		}
	}
	l.in(c.effStatus(), vals)
	return c.page(l, func(rows *sql.Rows) (any, error) { return scanInvitation(rows) })
}

// seatInfo is what the invite page shows: seats not yet taken by a member or a live invitation
// (it may be negative) and the price of one extra seat.
func (c *Ctx) seatInfo() (left int, seatMinor int64, currency string, err error) {
	var seats, active, pending int
	var plan string
	if err = c.DB.QueryRow(`SELECT seats,plan_key,currency,
(SELECT COUNT(*) FROM users WHERE tenant_id=? AND kind='member' AND active=1),
(SELECT COUNT(*) FROM invitations WHERE tenant_id=? AND status='pending' AND expires_at>?)
FROM tenants WHERE id=?`, c.Tenant(), c.Tenant(), stamp(c.Now()), c.Tenant()).Scan(&seats, &plan, &currency, &active, &pending); err != nil {
		return
	}
	err = c.DB.QueryRow(`SELECT pp.seat_minor FROM plan_prices pp JOIN plans p ON p.id=pp.plan_id
WHERE p.key=? AND pp.currency=? AND pp.effective_from<=? ORDER BY pp.version DESC LIMIT 1`, plan, currency, c.Now().UTC().Format("2006-01-02")).Scan(&seatMinor)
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
	_, err := c.DB.Exec(`UPDATE invitations SET status='expired' WHERE tenant_id=? AND status='pending' AND expires_at<=?`, c.Tenant(), stamp(c.Now()))
	return err
}

// newInvitation is the one place an invitation is written (the invite page and the tenant
// wizard's owner invitation). It returns the id and the plain token, which is never stored.
func (c *Ctx) newInvitation(tenantID int64, email string, roleID int64, days int) (int64, string, error) {
	now := c.Now()
	token := newToken()
	res, err := c.DB.Exec(`INSERT INTO invitations(tenant_id,email,role_id,status,token_hash,invited_by,invited_by_name,created_at,expires_at)
VALUES(?,?,?,'pending',?,?,?,?,?)`, tenantID, email, roleID, tokenHash(token), c.User.ID, c.User.Name, stamp(now), stamp(now.Add(time.Duration(days)*24*time.Hour)))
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
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	v := c.Fields()
	if n := len(in.Invitations); n < 1 || n > maxInviteRows {
		v.Add("invitations", "Invite 1 to 50 people at a time.", "Inviter 1 til 50 personer om gangen.")
		return nil, v.Err()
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
			v.Add(key+"email", "Enter a valid email address.", "Skriv inn en gyldig e-postadresse.")
		} else if seen[email] {
			v.Add(key+"email", "This address is listed twice.", "Denne adressen står to ganger.")
		} else {
			seen[email] = true
			var used int
			if err := c.DB.QueryRow(`SELECT (SELECT COUNT(*) FROM users WHERE email=?) + (SELECT COUNT(*) FROM invitations WHERE email=? COLLATE NOCASE AND status='pending')`, email, email).Scan(&used); err != nil {
				return nil, err
			}
			if used > 0 {
				var account int
				if err := c.DB.QueryRow(`SELECT COUNT(*) FROM users WHERE email=?`, email).Scan(&account); err != nil {
					return nil, err
				}
				if account > 0 {
					v.Add(key+"email", "This address already has an account.", "Denne adressen har allerede en konto.")
				} else {
					v.Add(key+"email", "This address is already invited.", "Denne adressen er allerede invitert.")
				}
			}
		}
		name, ok, err := c.roleName(row.RoleID)
		if err != nil {
			return nil, err
		}
		if !ok {
			v.Add(key+"roleId", "Choose a role of this organisation.", "Velg en rolle i denne organisasjonen.")
		}
		roleNames[row.RoleID] = name
	}
	if err := v.Err(); err != nil {
		return nil, err
	}
	items := []invitationItem{}
	for _, row := range in.Invitations {
		id, token, err := c.newInvitation(c.Tenant(), row.Email, row.RoleID, invitationLifeDays)
		if err != nil {
			return nil, err
		}
		if err := c.audit("invitation.create", "invitation", id, c.User.Name+" invited "+row.Email+" as "+roleNames[row.RoleID], nil); err != nil {
			return nil, err
		}
		it, err := c.loadInvitation(id)
		if err != nil {
			return nil, err
		}
		it.AcceptLink = "/invite/" + token
		if err := c.mail(c.Tenant(), row.Email, "invitation", map[string]string{"tenant": tenantNameOf(c.DB, c.Tenant()), "link": it.AcceptLink}, "invitation", id); err != nil {
			return nil, err
		}
		items = append(items, *it)
	}
	left, _, _, err := c.seatInfo()
	if err != nil {
		return nil, err
	}
	c.Status = 201
	c.NoReplay() // the links are secrets, of which only the hash is kept: a repeated request is a 409 alreadyDone
	return map[string]any{"items": items, "seatsLeft": left}, nil
}

// resendInvitation: POST T/invitations/{id}/resend (invitation.resend): pending or expired,
// at most five sends; a new token and expiry.
func resendInvitation(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	it, err := c.loadInvitation(id)
	if err != nil {
		return nil, err
	}
	// The body is not read: the client puts the number of mails sent in it, so that the next one is another write.
	if it.Status != "pending" && it.Status != "expired" {
		return nil, c.Fail(409, "invalidTransition", "Only a pending or expired invitation can be sent again.", "Bare en ventende eller utløpt invitasjon kan sendes på nytt.")
	}
	if it.SentCount >= maxResends {
		return nil, c.Fail(409, "tooManySends", "This invitation has been sent 5 times.", "Denne invitasjonen er sendt 5 ganger.")
	}
	var other int
	if err := c.DB.QueryRow(`SELECT COUNT(*) FROM invitations WHERE tenant_id=? AND email=? COLLATE NOCASE AND status='pending' AND id<>? AND expires_at>?`, c.Tenant(), it.Email, id, stamp(c.Now())).Scan(&other); err != nil {
		return nil, err
	}
	if other > 0 {
		return nil, c.Fail(409, "alreadyInvited", "This address is already invited.", "Denne adressen er allerede invitert.")
	}
	if err := c.sweepExpired(); err != nil {
		return nil, err
	}
	token := newToken()
	now := c.Now()
	if _, err := c.DB.Exec(`UPDATE invitations SET status='pending',token_hash=?,created_at=?,expires_at=?,sent_count=sent_count+1 WHERE id=?`,
		tokenHash(token), stamp(now), stamp(now.Add(invitationLifeDays*24*time.Hour)), id); err != nil {
		return nil, err
	}
	if err := c.audit("invitation.resend", "invitation", id, c.User.Name+" sent the invitation to "+it.Email+" again", nil); err != nil {
		return nil, err
	}
	out, err := c.loadInvitation(id)
	if err != nil {
		return nil, err
	}
	out.AcceptLink = "/invite/" + token
	if err := c.mail(c.Tenant(), out.Email, "invitation", map[string]string{"tenant": tenantNameOf(c.DB, c.Tenant()), "link": out.AcceptLink}, "invitation", id); err != nil {
		return nil, err
	}
	c.NoReplay() // the link is a secret: a repeated request is a 409 alreadyDone
	return out, nil
}

// revokeInvitation: DELETE T/invitations/{id} (invitation.revoke): only a live pending one.
func revokeInvitation(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	it, err := c.loadInvitation(id)
	if err != nil {
		return nil, err
	}
	if it.Status == "revoked" {
		return c.asItIs(it, nil)
	}
	if it.Status != "pending" {
		return nil, c.Fail(409, "invalidTransition", "Only a pending invitation can be revoked.", "Bare en ventende invitasjon kan trekkes tilbake.")
	}
	if _, err := c.DB.Exec(`UPDATE invitations SET status='revoked',revoked_at=?,revoked_by=? WHERE id=?`, stamp(c.Now()), c.User.ID, id); err != nil {
		return nil, err
	}
	if err := c.audit("invitation.revoke", "invitation", id, c.User.Name+" revoked the invitation to "+it.Email, nil); err != nil {
		return nil, err
	}
	return c.loadInvitation(id)
}

// restoreInvitation: POST T/invitations/{id}/restore (invitation.revoke): within 60 seconds of
// the revoke, by the same person, and while no newer pending invitation holds the address.
func restoreInvitation(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	it, err := c.loadInvitation(id)
	if err != nil {
		return nil, err
	}
	if it.Status == "pending" {
		return c.asItIs(it, nil)
	}
	cannot := c.Fail(409, "cannotRestore", "This invitation can no longer be restored.", "Denne invitasjonen kan ikke lenger gjenopprettes.")
	var revokedAt sql.NullString
	var revokedBy sql.NullInt64
	if err := c.DB.QueryRow(`SELECT revoked_at,revoked_by FROM invitations WHERE id=?`, id).Scan(&revokedAt, &revokedBy); err != nil {
		return nil, err
	}
	if it.Status != "revoked" || !revokedAt.Valid || !revokedBy.Valid || revokedBy.Int64 != c.User.ID {
		return nil, cannot
	}
	at, err := time.Parse(time.RFC3339, revokedAt.String)
	if err != nil || c.Now().Sub(at) > restoreWindow {
		return nil, cannot
	}
	var newer int
	if err := c.DB.QueryRow(`SELECT COUNT(*) FROM invitations WHERE tenant_id=? AND email=? COLLATE NOCASE AND status='pending' AND id<>?`, c.Tenant(), it.Email, id).Scan(&newer); err != nil {
		return nil, err
	}
	if newer > 0 {
		return nil, cannot
	}
	if _, err := c.DB.Exec(`UPDATE invitations SET status='pending',revoked_at=NULL,revoked_by=NULL WHERE id=?`, id); err != nil {
		return nil, err
	}
	if err := c.audit("invitation.restore", "invitation", id, c.User.Name+" restored the invitation to "+it.Email, nil); err != nil {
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
	case status == "expired" || expires <= stamp(c.Now()):
		inv.State = "expired"
	default:
		inv.State = "valid"
	}
	return &inv, nil
}

// acceptInfo: GET /api/invitations/accept/{token} (open). An unknown token says nothing else.
func acceptInfo(c *Ctx) (any, error) {
	inv, err := c.findInvite(c.DB, c.R.PathValue("token"))
	if err != nil {
		return nil, err
	}
	if inv == nil {
		return map[string]any{"state": "unknown"}, nil
	}
	if inv.State != "valid" {
		return map[string]any{"state": inv.State, "inviterName": inv.Inviter}, nil
	}
	pol, err := loadPolicy(c.DB, inv.TenantID)
	if err != nil {
		return nil, err
	}
	minLen := pol.MinPasswordLength
	return map[string]any{"state": "valid", "tenantName": inv.TenantName, "roleName": inv.RoleName, "inviterName": inv.Inviter, "email": inv.Email, "minPasswordLength": minLen}, nil
}

// acceptInvitation: POST /api/invitations/accept/{token} (open, no Idempotency-Key). One
// transaction creates the member, marks the invitation accepted and opens the session.
func acceptInvitation(c *Ctx) (any, error) {
	var in struct {
		Name     string `json:"name"`
		Password string `json:"password"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	token := c.R.PathValue("token")
	inv, err := c.findInvite(c.DB, token)
	if err != nil {
		return nil, err
	}
	switch {
	case inv == nil:
		return nil, c.NotFound()
	case inv.State == "accepted":
		return nil, c.Fail(409, "invitationUsed", "This invitation has already been used.", "Denne invitasjonen er allerede brukt.")
	case inv.State == "expired":
		return nil, c.Fail(409, "invitationExpired", "This invitation has expired.", "Denne invitasjonen har utløpt.")
	case inv.State == "revoked":
		return nil, c.Fail(409, "invitationRevoked", "This invitation was withdrawn.", "Denne invitasjonen er trukket tilbake.")
	}
	in.Name = strings.TrimSpace(in.Name)
	v := c.Fields()
	if n := utf8.RuneCountInString(in.Name); n < 1 || n > 120 {
		v.Add("name", "Enter a name of 1 to 120 characters.", "Skriv inn et navn på 1 til 120 tegn.")
	}
	pol, err := loadPolicy(c.DB, inv.TenantID)
	if err != nil {
		return nil, err
	}
	if utf8.RuneCountInString(in.Password) < pol.MinPasswordLength {
		v.Add("password", fmt.Sprintf("Use at least %d characters.", pol.MinPasswordLength), fmt.Sprintf("Bruk minst %d tegn.", pol.MinPasswordLength))
	}
	if err := v.Err(); err != nil {
		return nil, err
	}
	var taken int
	if err := c.DB.QueryRow(`SELECT COUNT(*) FROM users WHERE email=?`, inv.Email).Scan(&taken); err != nil {
		return nil, err
	}
	if taken > 0 {
		return nil, c.Fail(409, "accountExists", "This address already has an account.", "Denne adressen har allerede en konto.")
	}
	hash := klar.HashPassword(in.Password)
	now := c.Now()
	tx, err := c.s.store.db.Begin()
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback() }()
	c.DB = tx
	res, err := tx.Exec(`UPDATE invitations SET status='accepted',accepted_at=? WHERE id=? AND status='pending'`, stamp(now), inv.ID)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n != 1 {
		return nil, c.Fail(409, "invitationUsed", "This invitation has already been used.", "Denne invitasjonen er allerede brukt.")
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
	if err := c.SignIn(uid); err != nil {
		return nil, err
	}
	if err := c.audit("invitation.accept", "invitation", inv.ID, in.Name+" accepted the invitation to "+inv.TenantName, nil); err != nil {
		return nil, err
	}
	out, err := c.s.sessionBody(c)
	if err != nil {
		return nil, err
	}
	if err := tx.Commit(); err != nil {
		return nil, err
	}
	c.Status = 201
	return out, nil
}
