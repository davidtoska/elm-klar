package main

import (
	"crypto/sha256"
	"crypto/x509"
	"database/sql"
	"encoding/hex"
	"encoding/pem"
	"errors"
	"net/url"
	"strings"
	"time"
	"unicode/utf8"
)

// Single sign-on (E7): one SAML connection per organisation. It goes draft -> tested -> active;
// only an active connection may be required (enforced). A new configuration is a draft again.
// The identity provider itself is simulated (sso_login.go); nothing leaves the machine.

// ssoExpiringDays is how long before its last day a certificate gets a warning.
const ssoExpiringDays = 30

type ssoConnection struct {
	Status      string
	EntityID    string
	SSOURL      string
	Certificate string
	Enforced    bool
	LastTestAt  sql.NullString
	LastResult  string
	Version     int
}

func loadSso(db DB, tenant int64) (ssoConnection, error) {
	s := ssoConnection{Status: "none"}
	err := db.QueryRow(`SELECT status,entity_id,sso_url,certificate_pem,enforced,last_test_at,last_test_result,version FROM sso_connections WHERE tenant_id=?`, tenant).
		Scan(&s.Status, &s.EntityID, &s.SSOURL, &s.Certificate, &s.Enforced, &s.LastTestAt, &s.LastResult, &s.Version)
	if errors.Is(err, sql.ErrNoRows) {
		return s, nil
	}
	return s, err
}

// parseCertificate reads the first certificate of a PEM text.
func parseCertificate(text string) (*x509.Certificate, error) {
	block, _ := pem.Decode([]byte(strings.TrimSpace(text)))
	if block == nil || block.Type != "CERTIFICATE" {
		return nil, errors.New("no certificate in the text")
	}
	return x509.ParseCertificate(block.Bytes)
}

func certFingerprint(cert *x509.Certificate) string {
	sum := sha256.Sum256(cert.Raw)
	hexed := strings.ToUpper(hex.EncodeToString(sum[:]))
	var b strings.Builder
	for i := 0; i < len(hexed); i += 2 {
		if i > 0 {
			b.WriteByte(':')
		}
		b.WriteString(hexed[i : i+2])
	}
	return b.String()
}

// certState is valid, expiring (under 30 days left), expired or notYetValid.
func certState(cert *x509.Certificate, now time.Time) string {
	switch {
	case now.After(cert.NotAfter):
		return "expired"
	case now.Before(cert.NotBefore):
		return "notYetValid"
	case cert.NotAfter.Sub(now) < ssoExpiringDays*24*time.Hour:
		return "expiring"
	}
	return "valid"
}

func emailDomain(email string) string {
	return strings.ToLower(email[strings.LastIndexByte(email, '@')+1:])
}

// verifiedDomains lists the organisation's verified domain names.
func verifiedDomains(db DB, tenant int64) ([]string, error) {
	rows, err := db.Query(`SELECT name FROM domains WHERE tenant_id=? AND status='verified' ORDER BY name`, tenant)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []string{}
	for rows.Next() {
		var n string
		if err := rows.Scan(&n); err != nil {
			return nil, err
		}
		out = append(out, n)
	}
	return out, rows.Err()
}

// outsideMembers are the active members whose address is in none of the verified domains: the
// count and the first twenty by name.
func outsideMembers(db DB, tenant int64, domains []string) (map[string]any, error) {
	verified := map[string]bool{}
	for _, d := range domains {
		verified[d] = true
	}
	rows, err := db.Query(`SELECT id,name,email FROM users WHERE tenant_id=? AND kind='member' AND active=1 ORDER BY name,id`, tenant)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	count, first := 0, []map[string]any{}
	for rows.Next() {
		var id int64
		var name, email string
		if err := rows.Scan(&id, &name, &email); err != nil {
			return nil, err
		}
		if verified[emailDomain(email)] {
			continue
		}
		if count++; len(first) < 20 {
			first = append(first, map[string]any{"id": id, "name": name, "email": email})
		}
	}
	return map[string]any{"count": count, "members": first}, rows.Err()
}

// ssoAnswer is the body of every route of the connection.
func (c *Ctx) ssoAnswer() (any, error) {
	s, err := loadSso(c.DB, c.Tenant())
	if err != nil {
		return nil, err
	}
	var slug string
	if err := c.DB.QueryRow(`SELECT slug FROM tenants WHERE id=?`, c.Tenant()).Scan(&slug); err != nil {
		return nil, err
	}
	domains, err := verifiedDomains(c.DB, c.Tenant())
	if err != nil {
		return nil, err
	}
	outside, err := outsideMembers(c.DB, c.Tenant(), domains)
	if err != nil {
		return nil, err
	}
	included, err := c.ssoIncluded(s, slug)
	if err != nil {
		return nil, err
	}
	out := map[string]any{"status": s.Status, "included": included, "protocol": "saml", "entityId": s.EntityID, "ssoUrl": s.SSOURL, "certificatePem": s.Certificate,
		"certificate": nil, "enforced": s.Enforced, "lastTestAt": nil, "lastTestResult": s.LastResult, "version": s.Version,
		"slug": slug, "verifiedDomains": domains, "outside": outside}
	if s.LastTestAt.Valid {
		out["lastTestAt"] = moment(s.LastTestAt.String)
	}
	if cert, err := parseCertificate(s.Certificate); err == nil {
		out["certificate"] = map[string]any{"subject": cert.Subject.String(), "fingerprint": certFingerprint(cert),
			"notBeforeAt": cert.NotBefore.UnixMilli(), "notAfterAt": cert.NotAfter.UnixMilli(), "state": certState(cert, c.Now())}
	}
	return out, nil
}

// ssoFeature is the customer flag of single sign-on, which Features shows.
const ssoFeature = "sso-saml"

// ssoIncluded says whether the organisation may set up single sign-on: the plan includes it (or an
// override gives it), or a connection is there already. Without the flag nothing is withheld.
func (c *Ctx) ssoIncluded(s ssoConnection, slug string) (bool, error) {
	if s.Status != "none" {
		return true, nil
	}
	f, err := scanFlag(c.DB.QueryRow(`SELECT `+flagColumns+` FROM `+flagFrom+` WHERE f.archived_at IS NULL AND f.key=?`, ssoFeature))
	if errors.Is(err, sql.ErrNoRows) {
		return true, nil
	}
	if err != nil {
		return false, err
	}
	return c.featureOn(f, slug)
}

// getSso: GET T/sso (security.read).
func getSso(c *Ctx) (any, error) { return c.ssoAnswer() }

// putSso: PUT T/sso (sso.manage). version is 0 for the first save. The saved connection is a
// draft: it must be tested and activated again. While sign-in requires it, it cannot change.
func putSso(c *Ctx) (any, error) {
	var in struct {
		EntityID    string `json:"entityId"`
		SSOURL      string `json:"ssoUrl"`
		Certificate string `json:"certificatePem"`
		Version     int    `json:"version"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	in.EntityID, in.SSOURL, in.Certificate = strings.TrimSpace(in.EntityID), strings.TrimSpace(in.SSOURL), strings.TrimSpace(in.Certificate)
	v := c.Fields()
	if n := utf8.RuneCountInString(in.EntityID); n < 1 || n > 300 {
		v.Add("entityId", "Enter the entity id of the identity provider, at most 300 characters.", "Skriv inn entitets-ID-en til identitetsleverandøren, høyst 300 tegn.")
	}
	if u, err := url.Parse(in.SSOURL); err != nil || u.Scheme != "https" || u.Host == "" || len(in.SSOURL) > 500 {
		v.Add("ssoUrl", "The address must start with https://.", "Adressen må starte med https://.")
	}
	cert, err := parseCertificate(in.Certificate)
	if err != nil || len(in.Certificate) > 16<<10 {
		v.Add("certificatePem", "Paste one certificate in PEM form, from BEGIN CERTIFICATE to END CERTIFICATE.", "Lim inn ett sertifikat i PEM-form, fra BEGIN CERTIFICATE til END CERTIFICATE.")
	}
	if err := v.Err(); err != nil {
		return nil, err
	}
	old, err := loadSso(c.DB, c.Tenant())
	if err != nil {
		return nil, err
	}
	var slug string
	if err := c.DB.QueryRow(`SELECT slug FROM tenants WHERE id=?`, c.Tenant()).Scan(&slug); err != nil {
		return nil, err
	}
	if included, err := c.ssoIncluded(old, slug); err != nil {
		return nil, err
	} else if !included {
		return nil, c.Fail(409, "notInPlan", "The plan does not include single sign-on.", "Planen inkluderer ikke enkel pålogging.")
	}
	if old.Version != in.Version {
		cur, err := c.ssoAnswer()
		if err != nil {
			return nil, err
		}
		return nil, &Problem{Status: 409, Code: "conflict", Fields: map[string]string{}, Current: cur,
			Message: c.Say("Someone else changed the connection. Compare and choose.", "Noen andre har endret tilkoblingen. Sammenlign og velg.")}
	}
	if old.Enforced {
		return nil, c.Fail(409, "ssoEnforced", "Stop requiring single sign-on before you change the connection.", "Slutt å kreve enkel pålogging før du endrer tilkoblingen.")
	}
	if _, err := c.DB.Exec(`INSERT INTO sso_connections(tenant_id,protocol,entity_id,sso_url,certificate_pem,cert_fingerprint,cert_not_after,status,enforced,last_test_at,last_test_result,version)
VALUES(?,'saml',?,?,?,?,?,'draft',0,NULL,'',1) ON CONFLICT(tenant_id) DO UPDATE SET entity_id=excluded.entity_id,sso_url=excluded.sso_url,
certificate_pem=excluded.certificate_pem,cert_fingerprint=excluded.cert_fingerprint,cert_not_after=excluded.cert_not_after,status='draft',enforced=0,
last_test_at=NULL,last_test_result='',version=sso_connections.version+1`,
		c.Tenant(), in.EntityID, in.SSOURL, in.Certificate, certFingerprint(cert), stamp(cert.NotAfter)); err != nil {
		return nil, err
	}
	var diff []change
	for _, f := range []struct{ name, from, to string }{{"entityId", old.EntityID, in.EntityID}, {"ssoUrl", old.SSOURL, in.SSOURL}, {"certificate", oldFingerprint(old), certFingerprint(cert)}} {
		if f.from != f.to {
			diff = append(diff, change{Field: f.name, From: f.from, To: f.to})
		}
	}
	if err := c.audit("sso.configure", "sso", c.Tenant(), c.User.Name+" saved the single sign-on connection", changes(diff...)); err != nil {
		return nil, err
	}
	return c.ssoAnswer()
}

func oldFingerprint(s ssoConnection) string {
	cert, err := parseCertificate(s.Certificate)
	if err != nil {
		return ""
	}
	return certFingerprint(cert)
}

func (c *Ctx) ssoMissing() *Problem {
	return c.Fail(409, "ssoNotConfigured", "Save the connection first.", "Lagre tilkoblingen først.")
}

// testSso: POST T/sso/test (sso.manage). A certificate outside its dates is an answer (the
// result is stored and shown), not an error. A passed test makes a draft "tested"; an active
// connection stays active whatever the test says, so a test cannot lock anyone out or let
// passwords back in.
func testSso(c *Ctx) (any, error) {
	s, err := loadSso(c.DB, c.Tenant())
	if err != nil {
		return nil, err
	}
	if s.Status == "none" {
		return nil, c.ssoMissing()
	}
	result, status := "unreadable", s.Status
	if cert, err := parseCertificate(s.Certificate); err == nil {
		result = map[string]string{"valid": "passed", "expiring": "expiring", "expired": "expired", "notYetValid": "notYetValid"}[certState(cert, c.Now())]
	}
	if status != "active" {
		status = "draft"
		if result == "passed" || result == "expiring" {
			status = "tested"
		}
	}
	if status == s.Status && result == s.LastResult {
		// another test that found the same: only its time is new
		if _, err := c.DB.Exec(`UPDATE sso_connections SET last_test_at=? WHERE tenant_id=?`, stamp(c.Now()), c.Tenant()); err != nil {
			return nil, err
		}
		return c.asItIs(c.ssoAnswer())
	}
	if _, err := c.DB.Exec(`UPDATE sso_connections SET status=?,last_test_at=?,last_test_result=?,version=version+1 WHERE tenant_id=?`, status, stamp(c.Now()), result, c.Tenant()); err != nil {
		return nil, err
	}
	if err := c.audit("sso.test", "sso", c.Tenant(), c.User.Name+" tested the single sign-on connection: "+result, map[string]any{"result": result}); err != nil {
		return nil, err
	}
	return c.ssoAnswer()
}

// activateSso: POST T/sso/activate (sso.manage) {"active": true|false}. On needs a passed test.
// Off also ends the requirement.
func activateSso(c *Ctx) (any, error) {
	var in struct {
		Active bool `json:"active"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	s, err := loadSso(c.DB, c.Tenant())
	if err != nil {
		return nil, err
	}
	status, action, text := "active", "sso.activate", " activated single sign-on"
	switch {
	case s.Status == "none":
		return nil, c.ssoMissing()
	case in.Active && s.Status == "draft":
		return nil, c.Fail(409, "ssoNotTested", "Test the connection first. The test must pass.", "Test tilkoblingen først. Testen må bestå.")
	case in.Active == (s.Status == "active"):
		return c.asItIs(c.ssoAnswer())
	case !in.Active:
		status, action, text = "tested", "sso.deactivate", " deactivated single sign-on"
	}
	if _, err := c.DB.Exec(`UPDATE sso_connections SET status=?,enforced=CASE WHEN ?='active' THEN enforced ELSE 0 END,version=version+1 WHERE tenant_id=?`, status, status, c.Tenant()); err != nil {
		return nil, err
	}
	if err := c.audit(action, "sso", c.Tenant(), c.User.Name+text, nil); err != nil {
		return nil, err
	}
	return c.ssoAnswer()
}

// enforceSso: POST T/sso/enforce (sso.manage) {"enforced": true|false}. On needs an active
// connection (so a passed test), a certificate that works today and a verified domain; then a
// member's password is refused at sign-in, an Owner's is not. Sessions already open go on.
func enforceSso(c *Ctx) (any, error) {
	var in struct {
		Enforced bool `json:"enforced"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	s, err := loadSso(c.DB, c.Tenant())
	if err != nil {
		return nil, err
	}
	if s.Status == "none" {
		return nil, c.ssoMissing()
	}
	if in.Enforced == s.Enforced {
		return c.asItIs(c.ssoAnswer())
	}
	action, text := "sso.relax", " stopped requiring single sign-on"
	if in.Enforced {
		action, text = "sso.enforce", " made single sign-on required"
		if s.Status != "active" {
			return nil, c.Fail(409, "ssoNotActive", "Test and activate the connection before you require it.", "Test og aktiver tilkoblingen før du krever den.")
		}
		if cert, err := parseCertificate(s.Certificate); err != nil || certState(cert, c.Now()) == "expired" {
			return nil, c.Fail(409, "ssoCertificateExpired", "The certificate of the identity provider has expired.", "Sertifikatet til identitetsleverandøren er utløpt.")
		}
		domains, err := verifiedDomains(c.DB, c.Tenant())
		if err != nil {
			return nil, err
		}
		if len(domains) == 0 {
			return nil, c.Fail(409, "ssoNeedsDomain", "Verify at least one domain before you require single sign-on.", "Bekreft minst ett domene før du krever enkel pålogging.")
		}
	}
	if _, err := c.DB.Exec(`UPDATE sso_connections SET enforced=?,version=version+1 WHERE tenant_id=?`, b2i(in.Enforced), c.Tenant()); err != nil {
		return nil, err
	}
	if err := c.audit(action, "sso", c.Tenant(), c.User.Name+text, nil); err != nil {
		return nil, err
	}
	return c.ssoAnswer()
}
