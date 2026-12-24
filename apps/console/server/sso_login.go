package main

import (
	"database/sql"
	"errors"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// The simulated identity provider (E7). It exists only with --demo: anyone who opens
// /sso/{slug} can sign in as one of three members, as the demo switch lets anyone become a demo
// user. A real identity provider would answer with a signed assertion instead.

type ssoPerson struct {
	ID    int64  `json:"id"`
	Name  string `json:"name"`
	Email string `json:"email"`
}

type ssoOrg struct {
	ID         int64
	Name, Slug string
	Conn       ssoConnection
}

// ssoOrgOf is the organisation of a sign-in address: one that is open and whose connection is
// active, else sql.ErrNoRows (the page says only that there is no single sign-on here).
func ssoOrgOf(db DB, slug string) (ssoOrg, error) {
	var o ssoOrg
	err := db.QueryRow(`SELECT id,name,slug FROM tenants WHERE slug=? AND status NOT IN ('cancelled','pendingDeletion')`, slug).Scan(&o.ID, &o.Name, &o.Slug)
	if err != nil {
		return o, err
	}
	if o.Conn, err = loadSso(db, o.ID); err == nil && o.Conn.Status != "active" {
		err = sql.ErrNoRows
	}
	return o, err
}

// ssoPeople are the three members the simulated provider knows: the demo users first, then
// the members in the order they joined.
func ssoPeople(db DB, tenant int64) ([]ssoPerson, error) {
	rows, err := db.Query(`SELECT id,name,email FROM users WHERE tenant_id=? AND kind='member' AND active=1
ORDER BY email IN ('kari@nordlys.example','ola@nordlys.example','emma@nordlys.example') DESC, id LIMIT 3`, tenant)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []ssoPerson{}
	for rows.Next() {
		var p ssoPerson
		if err := rows.Scan(&p.ID, &p.Name, &p.Email); err != nil {
			return nil, err
		}
		out = append(out, p)
	}
	return out, rows.Err()
}

func (c *Ctx) ssoUsable(o ssoOrg) error {
	cert, err := parseCertificate(o.Conn.Certificate)
	if err != nil || certState(cert, c.Now()) == "expired" {
		return c.Fail(409, "ssoCertificateExpired", "The certificate of the identity provider has expired. An owner of the organisation can sign in with a password and replace it.",
			"Sertifikatet til identitetsleverandøren er utløpt. En eier av organisasjonen kan logge inn med passord og bytte det.")
	}
	return nil
}

// ssoPage: GET /api/sso/{slug} (open, --demo only).
func ssoPage(c *Ctx) (any, error) {
	o, err := ssoOrgOf(c.DB, c.R.PathValue("slug"))
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	if err := c.ssoUsable(o); err != nil {
		return nil, err
	}
	people, err := ssoPeople(c.DB, o.ID)
	if err != nil {
		return nil, err
	}
	return map[string]any{"slug": o.Slug, "tenantName": o.Name, "entityId": o.Conn.EntityID, "members": people}, nil
}

// ssoSignIn: POST /api/sso/{slug} {"memberId"} (open, --demo only): the provider has vouched for
// the member, who gets a session. The security policy still holds (address list, second factor).
func ssoSignIn(c *Ctx) (any, error) {
	var in struct {
		MemberID int64 `json:"memberId"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	o, err := ssoOrgOf(c.DB, c.R.PathValue("slug"))
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	if err := c.ssoUsable(o); err != nil {
		return nil, err
	}
	people, err := ssoPeople(c.DB, o.ID)
	if err != nil {
		return nil, err
	}
	for _, p := range people {
		if p.ID != in.MemberID {
			continue
		}
		if err := c.SignIn(p.ID); err != nil {
			return nil, err
		}
		if err := c.audit("auth.sso", "user", p.ID, p.Name+" signed in with single sign-on", nil); err != nil {
			return nil, err
		}
		return c.s.sessionBody(c)
	}
	return nil, c.Invalid("memberId", "Choose one of the listed members.", "Velg et av medlemmene i listen.")
}

// ssoRefusal is asked at a password sign-in, after the password was right: a member of an
// organisation that requires single sign-on is sent there. An Owner keeps the password, so
// a broken connection never locks the organisation out.
func ssoRefusal(c *klar.Ctx[*User]) error {
	if c.R.Pattern != "POST /api/session" || c.User.RoleID == ownerRoleID {
		return nil
	}
	var slug, name string
	err := c.DB.QueryRow(`SELECT t.slug,t.name FROM sso_connections s JOIN tenants t ON t.id=s.tenant_id WHERE s.tenant_id=? AND s.enforced=1 AND s.status='active'`, c.User.TenantID).Scan(&slug, &name)
	if errors.Is(err, sql.ErrNoRows) {
		return nil
	}
	if err != nil {
		return err
	}
	return &klar.Problem{Status: 409, Code: "ssoRequired", Fields: map[string]string{}, Current: map[string]any{"slug": slug, "tenantName": name},
		Message: c.Say(name+" requires single sign-on.", name+" krever enkel pålogging.")}
}
