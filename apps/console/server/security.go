package main

import (
	"database/sql"
	"errors"
	"net/netip"
	"strings"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// policy is one organisation's security policy (E2). A tenant without a row has the defaults.
type policy struct {
	MinPasswordLength int      `json:"minPasswordLength"`
	RequireMfa        bool     `json:"requireMfa"`
	MfaGraceDays      int      `json:"mfaGraceDays"`
	MfaSince          *int64   `json:"mfaSince"`
	SessionHours      int      `json:"sessionHours"`
	IdleMinutes       int      `json:"idleMinutes"`
	AllowedIPs        []string `json:"allowedIps"`
	Version           int      `json:"version"`
	since             string
}

func defaultPolicy() policy {
	return policy{MinPasswordLength: 10, SessionHours: 12, IdleMinutes: 480, AllowedIPs: []string{}, Version: 1}
}

func loadPolicy(db DB, tenant int64) (policy, error) {
	p := defaultPolicy()
	var req int
	var since sql.NullString
	var ips string
	err := db.QueryRow(`SELECT min_password_length,require_mfa,mfa_grace_days,mfa_since,session_hours,idle_minutes,allowed_ips,version
FROM security_policies WHERE tenant_id=?`, tenant).Scan(&p.MinPasswordLength, &req, &p.MfaGraceDays, &since, &p.SessionHours, &p.IdleMinutes, &ips, &p.Version)
	if errors.Is(err, sql.ErrNoRows) {
		return defaultPolicy(), nil
	}
	if err != nil {
		return p, err
	}
	p.RequireMfa, p.AllowedIPs = req == 1, splitList(ips)
	if since.Valid {
		p.since, p.MfaSince = since.String, moment(since.String)
	}
	return p, nil
}

// policyIPAllowed says whether an address is in the list; an empty list allows every address.
func policyIPAllowed(list []string, ip string) bool {
	if len(list) == 0 {
		return true
	}
	addr, err := netip.ParseAddr(ip)
	if err != nil {
		return false
	}
	addr = addr.Unmap()
	for _, entry := range list {
		if pf, err := netip.ParsePrefix(entry); err == nil {
			if pf.Contains(addr) {
				return true
			}
		} else if a, err := netip.ParseAddr(entry); err == nil && a.Unmap() == addr {
			return true
		}
	}
	return false
}

// graceOver says whether the grace period of a requirement that began at since has passed.
func (p policy) graceOver(now time.Time) bool {
	t, err := time.Parse(time.RFC3339, p.since)
	if err != nil {
		return true
	}
	return !now.Before(t.AddDate(0, 0, p.MfaGraceDays))
}

// mfaOpen lists the routes that stay open while a second factor is still needed.
var mfaOpen = map[string]bool{
	"GET /api/session": true, "DELETE /api/session": true, "POST /api/session": true, "POST /api/session/switch": true,
	"GET /api/mfa/enrol": true, "POST /api/mfa/enrol": true, "POST /api/session/mfa": true,
	"POST /api/invitations/accept/{token}": true,
}

// signInRoutes make a session: the policy is looked at once the new session exists.
var signInRoutes = map[string]bool{
	"POST /api/session": true, "POST /api/session/switch": true, "POST /api/invitations/accept/{token}": true,
}

// policyGate enforces a member's tenant policy on the session of the request: lifetime, idle
// time, allowed addresses, then the second factor. Staff and a support view are not asked.
func (s *Server) policyGate(c *klar.Ctx[*User], u *User) error {
	if u.Kind != "member" || u.actor != nil || u.tokenHash == "" || signInRoutes[c.R.Pattern] {
		return nil
	}
	p, err := loadPolicy(c.DB, u.TenantID)
	if err != nil {
		return err
	}
	var created string
	var seen, mfa sql.NullString
	err = c.DB.QueryRow(`SELECT s.created_at,i.last_seen_at,i.mfa FROM klar_sessions s LEFT JOIN session_info i ON i.token_hash=s.token_hash
WHERE s.token_hash=? AND s.user_id=?`, u.tokenHash, u.ID).Scan(&created, &seen, &mfa)
	if errors.Is(err, sql.ErrNoRows) {
		return nil
	}
	if err != nil {
		return err
	}
	return s.judge(c, u, p, created, seen.String, mfa.String)
}

func (s *Server) judge(c *klar.Ctx[*User], u *User, p policy, created, seen, mfa string) error {
	now := c.Now()
	ended := c.Fail(401, "unauthenticated", "Your session has ended. Sign in again.", "Økten er avsluttet. Logg inn på nytt.")
	if t, err := time.Parse(time.RFC3339, created); err == nil && !now.Before(t.Add(time.Duration(p.SessionHours)*time.Hour)) {
		return ended
	}
	if t, err := time.Parse(time.RFC3339, seen); err == nil && !now.Before(t.Add(time.Duration(p.IdleMinutes)*time.Minute)) {
		return ended
	}
	if !policyIPAllowed(p.AllowedIPs, ipOf(c.R)) {
		return c.Fail(403, "ipNotAllowed", "Your organisation only allows sign-in from certain addresses.", "Organisasjonen din tillater bare innlogging fra bestemte adresser.")
	}
	if !p.RequireMfa || mfaOpen[c.R.Pattern] {
		return nil
	}
	if mfa == "pending" {
		return &klar.Problem{Status: 403, Code: "mfaRequired", Fields: map[string]string{}, Current: map[string]any{"state": "code"},
			Message: c.Say("Enter your two-step code to continue.", "Skriv inn tostegskoden for å fortsette.")}
	}
	if u.MFA != "totp" && p.graceOver(now) {
		return &klar.Problem{Status: 403, Code: "mfaRequired", Fields: map[string]string{}, Current: map[string]any{"state": "enrol"},
			Message: c.Say("Set up two-step sign-in to continue.", "Sett opp tostegsinnlogging for å fortsette.")}
	}
	return nil
}

// secondFactor is the state the session answer reports: none, code (asked after the password)
// or enrol (the policy requires it and the grace has passed), and when the grace ends.
func (s *Server) secondFactor(db DB, u *User) (map[string]any, error) {
	out := map[string]any{"state": "none", "dueAt": nil}
	if u.Kind != "member" || u.actor != nil {
		return out, nil
	}
	p, err := loadPolicy(db, u.TenantID)
	if err != nil || !p.RequireMfa {
		return out, err
	}
	var mfa sql.NullString
	if u.tokenHash != "" {
		if err := db.QueryRow(`SELECT mfa FROM session_info WHERE token_hash=?`, u.tokenHash).Scan(&mfa); err != nil && !errors.Is(err, sql.ErrNoRows) {
			return nil, err
		}
	}
	switch {
	case mfa.String == "pending":
		out["state"] = "code"
	case u.MFA != "totp" && p.graceOver(s.now()):
		out["state"] = "enrol"
	case u.MFA != "totp":
		if t, err := time.Parse(time.RFC3339, p.since); err == nil {
			out["dueAt"] = t.AddDate(0, 0, p.MfaGraceDays).UnixMilli()
		}
	}
	return out, nil
}

func getSecurity(c *Ctx) (any, error) {
	return loadPolicy(c.DB, c.Tenant())
}

type securityIn struct {
	Section           string   `json:"section"`
	Version           int      `json:"version"`
	MinPasswordLength int      `json:"minPasswordLength"`
	RequireMfa        bool     `json:"requireMfa"`
	MfaGraceDays      int      `json:"mfaGraceDays"`
	SessionHours      int      `json:"sessionHours"`
	IdleMinutes       int      `json:"idleMinutes"`
	AllowedIPs        []string `json:"allowedIps"`
}

// putSecurity: PUT T/security (security.manage). One section is saved at a time; the version
// is the policy's. An address list that excludes the member who saves it is 422 wouldLockYouOut.
func putSecurity(c *Ctx) (any, error) {
	var in securityIn
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	old, err := loadPolicy(c.DB, c.Tenant())
	if err != nil {
		return nil, err
	}
	next := old
	v := c.Fields()
	switch in.Section {
	case "password":
		if in.MinPasswordLength < 8 || in.MinPasswordLength > 32 {
			v.Add("minPasswordLength", "Choose a minimum length from 8 to 32.", "Velg en minstelengde fra 8 til 32.")
		}
		next.MinPasswordLength = in.MinPasswordLength
	case "mfa":
		if in.MfaGraceDays < 0 || in.MfaGraceDays > 90 {
			v.Add("mfaGraceDays", "Choose 0 to 90 days.", "Velg 0 til 90 dager.")
		}
		next.RequireMfa, next.MfaGraceDays = in.RequireMfa, in.MfaGraceDays
		if in.RequireMfa && !old.RequireMfa {
			next.since = stamp(c.Now())
		}
	case "sessions":
		if in.SessionHours < 1 || in.SessionHours > 12 {
			v.Add("sessionHours", "Choose 1 to 12 hours.", "Velg 1 til 12 timer.")
		}
		if in.IdleMinutes < 5 || in.IdleMinutes > 720 {
			v.Add("idleMinutes", "Choose 5 to 720 minutes.", "Velg 5 til 720 minutter.")
		}
		next.SessionHours, next.IdleMinutes = in.SessionHours, in.IdleMinutes
	case "ips":
		list := []string{}
		for _, e := range in.AllowedIPs {
			e = strings.TrimSpace(e)
			if e == "" {
				continue
			}
			if _, err := netip.ParsePrefix(e); err != nil {
				if _, err := netip.ParseAddr(e); err != nil {
					v.Add("allowedIps", "Use addresses such as 203.0.113.7 or ranges such as 203.0.113.0/24.", "Bruk adresser som 203.0.113.7 eller områder som 203.0.113.0/24.")
					continue
				}
			}
			list = append(list, e)
		}
		if len(list) > 50 {
			v.Add("allowedIps", "At most 50 entries.", "Høyst 50 oppføringer.")
		}
		next.AllowedIPs = list
	default:
		v.Add("section", "Choose password, mfa, sessions or ips.", "Velg password, mfa, sessions eller ips.")
	}
	if err := v.Err(); err != nil {
		return nil, err
	}
	if in.Section == "ips" && c.User.Kind == "member" && !policyIPAllowed(next.AllowedIPs, ipOf(c.R)) {
		return nil, &Problem{Status: 422, Code: "wouldLockYouOut", Fields: map[string]string{"allowedIps": c.Say("This list leaves out the address you are using now.", "Listen utelater adressen du bruker nå.")},
			Message: c.Say("This list would lock you out.", "Denne listen ville låst deg ute.")}
	}
	var since any
	if next.RequireMfa {
		since = nullStr(next.since)
	}
	res, err := c.DB.Exec(`INSERT INTO security_policies(tenant_id,min_password_length,require_mfa,mfa_grace_days,mfa_since,session_hours,idle_minutes,allowed_ips,version)
VALUES(?,?,?,?,?,?,?,?,1) ON CONFLICT(tenant_id) DO UPDATE SET min_password_length=excluded.min_password_length,require_mfa=excluded.require_mfa,
mfa_grace_days=excluded.mfa_grace_days,mfa_since=excluded.mfa_since,session_hours=excluded.session_hours,idle_minutes=excluded.idle_minutes,
allowed_ips=excluded.allowed_ips,version=security_policies.version+1 WHERE security_policies.version=?`,
		c.Tenant(), next.MinPasswordLength, b2i(next.RequireMfa), next.MfaGraceDays, since, next.SessionHours, next.IdleMinutes, strings.Join(next.AllowedIPs, ","), in.Version)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		cur, err := loadPolicy(c.DB, c.Tenant())
		if err != nil {
			return nil, err
		}
		return nil, &Problem{Status: 409, Code: "conflict", Fields: map[string]string{}, Current: cur,
			Message: c.Say("Someone else changed the security policy. Reload and try again.", "Noen andre har endret sikkerhetspolicyen. Last inn på nytt og prøv igjen.")}
	}
	if err := c.audit("security.update", "tenant", c.Tenant(), c.User.Name+" changed the "+in.Section+" security settings", changes(policyDiff(in.Section, old, next)...)); err != nil {
		return nil, err
	}
	return loadPolicy(c.DB, c.Tenant())
}

func b2i(b bool) int {
	if b {
		return 1
	}
	return 0
}

func policyDiff(section string, a, b policy) []change {
	var out []change
	add := func(field string, from, to any) {
		out = append(out, change{Field: field, From: from, To: to})
	}
	switch section {
	case "password":
		add("minPasswordLength", a.MinPasswordLength, b.MinPasswordLength)
	case "mfa":
		add("requireMfa", a.RequireMfa, b.RequireMfa)
		add("mfaGraceDays", a.MfaGraceDays, b.MfaGraceDays)
	case "sessions":
		add("sessionHours", a.SessionHours, b.SessionHours)
		add("idleMinutes", a.IdleMinutes, b.IdleMinutes)
	case "ips":
		add("allowedIps", strings.Join(a.AllowedIPs, ", "), strings.Join(b.AllowedIPs, ", "))
	}
	return out
}

// securityImpact: GET T/security/impact (security.read). The members a second-factor
// requirement would ask to set one up, and how many already have one.
func securityImpact(c *Ctx) (any, error) {
	var active, enrolled int
	if err := c.DB.QueryRow(`SELECT COUNT(*), COALESCE(SUM(mfa='totp'),0) FROM users WHERE tenant_id=? AND kind='member' AND active=1`, c.Tenant()).Scan(&active, &enrolled); err != nil {
		return nil, err
	}
	return map[string]any{"members": active, "enrolled": enrolled, "withoutMfa": active - enrolled}, nil
}
