package main

import (
	"crypto/hmac"
	"crypto/sha1"
	"database/sql"
	"encoding/base32"
	"encoding/binary"
	"fmt"
	"io"
	"strings"
	"time"
	"unicode/utf8"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// totpCode is RFC 6238 with HMAC-SHA1 and a 30 second step: the code of the step that holds t.
func totpCode(secret []byte, t time.Time, digits int) string {
	var msg [8]byte
	binary.BigEndian.PutUint64(msg[:], uint64(t.Unix()/30))
	mac := hmac.New(sha1.New, secret)
	mac.Write(msg[:])
	sum := mac.Sum(nil)
	off := sum[len(sum)-1] & 0x0f
	bin := (uint32(sum[off])&0x7f)<<24 | uint32(sum[off+1])<<16 | uint32(sum[off+2])<<8 | uint32(sum[off+3])
	mod := uint32(1)
	for i := 0; i < digits; i++ {
		mod *= 10
	}
	return fmt.Sprintf("%0*d", digits, bin%mod)
}

var b32 = base32.StdEncoding.WithPadding(base32.NoPadding)

// totpValid accepts the code of the step of t and the step before and after it.
func totpValid(secret string, code string, t time.Time) bool {
	key, err := b32.DecodeString(strings.ToUpper(secret))
	if err != nil || len(code) != 6 {
		return false
	}
	for _, d := range []time.Duration{0, -30 * time.Second, 30 * time.Second} {
		if hmac.Equal([]byte(totpCode(key, t.Add(d), 6)), []byte(code)) {
			return true
		}
	}
	return false
}

func newSecret(r io.Reader) (string, error) {
	raw := make([]byte, 20)
	if _, err := io.ReadFull(r, raw); err != nil {
		return "", err
	}
	return b32.EncodeToString(raw), nil
}

func (c *Ctx) secretOf() (string, error) {
	var s sql.NullString
	err := c.DB.QueryRow(`SELECT totp_secret FROM users WHERE id=?`, c.User.ID).Scan(&s)
	return s.String, err
}

// markSession notes on the session of the request that the second factor is done.
func (c *Ctx) markSession(state string) error {
	_, err := c.DB.Exec(`UPDATE session_info SET mfa=? WHERE token_hash=?`, state, c.User.tokenHash)
	return err
}

// getEnrol: GET /api/mfa/enrol. Whether the member has a second factor and whether the policy asks.
func getEnrol(c *Ctx) (any, error) {
	req := false
	if c.User.Kind == "member" {
		p, err := loadPolicy(c.DB, c.User.TenantID)
		if err != nil {
			return nil, err
		}
		req = p.RequireMfa
	}
	return map[string]any{"enrolled": c.User.MFA == "totp", "required": req}, nil
}

// postEnrol: POST /api/mfa/enrol. Without a code it starts: a new secret is kept as pending and
// shown this once (with --demo also the current code). With a code it finishes: the six digits
// must match the pending secret.
func postEnrol(c *Ctx) (any, error) {
	if c.User.Kind != "member" || c.User.actor != nil {
		return nil, c.Fail(409, "notForStaff", "Staff accounts do not use this page.", "Ansattkontoer bruker ikke denne siden.")
	}
	var in struct {
		Code string `json:"code"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if c.User.MFA == "totp" {
		return nil, c.Fail(409, "alreadyEnrolled", "Two-step sign-in is already set up.", "Tostegsinnlogging er allerede satt opp.")
	}
	if in.Code == "" {
		secret, err := newSecret(c.s.random)
		if err != nil {
			return nil, err
		}
		if _, err := c.DB.Exec(`UPDATE users SET totp_secret=? WHERE id=?`, secret, c.User.ID); err != nil {
			return nil, err
		}
		out := map[string]any{"secret": secret, "uri": "otpauth://totp/Console:" + c.User.Email + "?secret=" + secret + "&issuer=Console", "demoCode": nil}
		if c.s.demo {
			key, _ := b32.DecodeString(secret)
			out["demoCode"] = totpCode(key, c.Now(), 6)
		}
		return out, nil
	}
	secret, err := c.secretOf()
	if err != nil {
		return nil, err
	}
	if secret == "" || !totpValid(secret, in.Code, c.Now()) {
		return nil, &Problem{Status: 422, Code: "wrongCode", Fields: map[string]string{"code": c.Say("That code is not right. Try the next one.", "Koden stemmer ikke. Prøv den neste.")},
			Message: c.Say("That code is not right.", "Koden stemmer ikke.")}
	}
	if _, err := c.DB.Exec(`UPDATE users SET mfa='totp',version=version+1 WHERE id=?`, c.User.ID); err != nil {
		return nil, err
	}
	if err := c.markSession("ok"); err != nil {
		return nil, err
	}
	if err := c.audit("mfa.enrol", "user", c.User.ID, c.User.Name+" set up two-step sign-in", nil); err != nil {
		return nil, err
	}
	u := *c.User
	u.MFA = "totp"
	return c.s.sessionAnswer(c.DB, &u)
}

// postSessionMfa: POST /api/session/mfa. The code asked after the password.
func postSessionMfa(c *Ctx) (any, error) {
	var in struct {
		Code string `json:"code"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	secret, err := c.secretOf()
	if err != nil {
		return nil, err
	}
	if c.User.MFA != "totp" || secret == "" || !totpValid(secret, in.Code, c.Now()) {
		return nil, &Problem{Status: 422, Code: "wrongCode", Fields: map[string]string{"code": c.Say("That code is not right.", "Koden stemmer ikke.")},
			Message: c.Say("That code is not right.", "Koden stemmer ikke.")}
	}
	if err := c.markSession("ok"); err != nil {
		return nil, err
	}
	if err := c.audit("mfa.verify", "user", c.User.ID, c.User.Name+" passed two-step sign-in", nil); err != nil {
		return nil, err
	}
	return c.s.sessionAnswer(c.DB, c.User)
}

// postPassword: POST /api/profile/password. The own password changes; a member's organisation
// sets the minimum length. The person's other sessions end.
func postPassword(c *Ctx) (any, error) {
	var in struct {
		Current string `json:"current"`
		New     string `json:"new"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	min := 10
	if c.User.Kind == "member" {
		p, err := loadPolicy(c.DB, c.User.TenantID)
		if err != nil {
			return nil, err
		}
		min = p.MinPasswordLength
	}
	var hash string
	if err := c.DB.QueryRow(`SELECT password_hash FROM users WHERE id=?`, c.User.ID).Scan(&hash); err != nil {
		return nil, err
	}
	v := c.Fields()
	if !klar.CheckPassword(in.Current, hash) {
		v.Add("current", "The current password is wrong.", "Det nåværende passordet er feil.")
	}
	if utf8.RuneCountInString(in.New) < min {
		v.Add("new", fmt.Sprintf("Use at least %d characters.", min), fmt.Sprintf("Bruk minst %d tegn.", min))
	} else if in.New == in.Current {
		v.Add("new", "Choose a password you have not used just now.", "Velg et annet passord enn det nåværende.")
	}
	if err := v.Err(); err != nil {
		return nil, err
	}
	if _, err := c.DB.Exec(`UPDATE users SET password_hash=?,version=version+1 WHERE id=?`, klar.HashPassword(in.New), c.User.ID); err != nil {
		return nil, err
	}
	if _, err := c.DB.Exec(`DELETE FROM klar_sessions WHERE user_id=? AND token_hash<>?`, c.User.ID, c.User.tokenHash); err != nil {
		return nil, err
	}
	if err := c.audit("profile.password", "user", c.User.ID, c.User.Name+" changed their password", nil); err != nil {
		return nil, err
	}
	return map[string]any{"changed": true, "minPasswordLength": min}, nil
}
