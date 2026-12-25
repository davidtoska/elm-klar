package main

import (
	"database/sql"
	"io"
	"net/netip"
	"strings"
	"time"
	"unicode/utf8"
)

// The API keys of an organisation (F4, S11). A secret is `ck_<env>_<8 base62>_<32 base62>`; it
// is in the answer of the create and the rotate and nowhere else: the table keeps its SHA-256,
// its 16-character prefix and its last four characters.

var keyScopes = []string{"documents.read", "documents.write", "events.read", "webhooks.manage", "usage.read"}

const (
	maxActiveKeys = 50
	maxKeyIPs     = 20
	base62        = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
)

var keyStatuses = []string{"active", "rotating", "revoked", "expired"}

// randomText is n base62 characters from the reader, without modulo bias.
func randomText(r io.Reader, n int) (string, error) {
	out := make([]byte, 0, n)
	buf := make([]byte, 64)
	for len(out) < n {
		if _, err := io.ReadFull(r, buf); err != nil {
			return "", err
		}
		for _, b := range buf {
			if b < 248 && len(out) < n {
				out = append(out, base62[int(b)%62])
			}
		}
	}
	return string(out), nil
}

// newSecret makes a secret and its prefix (the first 16 characters).
func (s *Server) newSecret(env string) (secret, prefix string, err error) {
	head, err := randomText(s.random, 8)
	if err != nil {
		return "", "", err
	}
	tail, err := randomText(s.random, 32)
	if err != nil {
		return "", "", err
	}
	prefix = "ck_" + env + "_" + head
	return prefix + "_" + tail, prefix, nil
}

type keyItem struct {
	ID          int64    `json:"id"`
	Name        string   `json:"name"`
	Env         string   `json:"env"`
	Prefix      string   `json:"prefix"`
	Last4       string   `json:"last4"`
	Scopes      []string `json:"scopes"`
	IPs         []string `json:"ipAllowlist"`
	Status      string   `json:"status"`
	CreatedBy   string   `json:"createdBy"`
	CreatedAt   *int64   `json:"createdAt"`
	ExpiresAt   *int64   `json:"expiresAt"`
	LastUsedAt  *int64   `json:"lastUsedAt"`
	LastUsedIP  string   `json:"lastUsedIp"`
	RotatedTo   *int64   `json:"rotatedTo"`
	GraceEndsAt *int64   `json:"graceEndsAt"`
	RevokedAt   *int64   `json:"revokedAt"`
	Version     int      `json:"version"`
}

// effKeyStatus is the status as the person sees it: the clock applies an expiry and the end of a
// grace period on read (the ticker stores them).
func (c *Ctx) effKeyStatus() string {
	now := stamp(c.Now())
	return `CASE WHEN k.status='active' AND k.expires_at IS NOT NULL AND k.expires_at<='` + now +
		`' THEN 'expired' WHEN k.status='rotating' AND k.grace_ends_at<='` + now + `' THEN 'revoked' ELSE k.status END`
}

func (c *Ctx) keyColumns() string {
	return `k.id,k.name,k.env,k.prefix,k.last4,k.scopes,k.ip_allowlist,` + c.effKeyStatus() +
		`,COALESCE(u.name,''),k.created_at,k.expires_at,k.last_used_at,k.last_used_ip,k.rotated_to,k.grace_ends_at,k.revoked_at,k.version`
}

const keyFrom = `api_keys k LEFT JOIN users u ON u.id=k.created_by`

func splitList(text string) []string {
	if text == "" {
		return []string{}
	}
	return strings.Split(text, ",")
}

func scanKey(rows interface{ Scan(...any) error }) (keyItem, error) {
	var it keyItem
	var scopes, ips, created string
	var expires, used, grace, revoked sql.NullString
	var rotated sql.NullInt64
	if err := rows.Scan(&it.ID, &it.Name, &it.Env, &it.Prefix, &it.Last4, &scopes, &ips, &it.Status, &it.CreatedBy, &created,
		&expires, &used, &it.LastUsedIP, &rotated, &grace, &revoked, &it.Version); err != nil {
		return it, err
	}
	it.Scopes, it.IPs = splitList(scopes), splitList(ips)
	it.CreatedAt, it.ExpiresAt, it.LastUsedAt = moment(created), nullMoment(expires), nullMoment(used)
	it.GraceEndsAt, it.RevokedAt = nullMoment(grace), nullMoment(revoked)
	if rotated.Valid {
		it.RotatedTo = &rotated.Int64
	}
	return it, nil
}

func (c *Ctx) loadKey(id int64) (*keyItem, error) {
	it, err := scanKey(c.DB.QueryRow(`SELECT `+c.keyColumns()+` FROM `+keyFrom+` WHERE k.id=? AND k.tenant_id=?`, id, c.Tenant()))
	if err == sql.ErrNoRows {
		return nil, c.NotFound()
	}
	return &it, err
}

// listKeys: GET T/api-keys (apikey.read). A client table: every key of the organisation, newest first.
func listKeys(c *Ctx) (any, error) {
	rows, err := c.DB.Query(`SELECT `+c.keyColumns()+` FROM `+keyFrom+` WHERE k.tenant_id=? ORDER BY k.created_at DESC, k.id DESC LIMIT 1000`, c.Tenant())
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []keyItem{}
	for rows.Next() {
		it, err := scanKey(rows)
		if err != nil {
			return nil, err
		}
		items = append(items, it)
	}
	active := 0
	for _, it := range items {
		if it.Status == "active" || it.Status == "rotating" {
			active++
		}
	}
	return map[string]any{"items": items, "active": active, "limit": maxActiveKeys, "scopes": keyScopes}, rows.Err()
}

type keyEvent struct {
	ID      int64  `json:"id"`
	At      *int64 `json:"at"`
	Actor   string `json:"actor"`
	Action  string `json:"action"`
	Summary string `json:"summary"`
}

// getKey: GET T/api-keys/{id} (apikey.read): the key and its trail. Never the hash.
func getKey(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	it, err := c.loadKey(id)
	if err != nil {
		return nil, err
	}
	rows, err := c.DB.Query(`SELECT id,at,user_name,action,summary FROM klar_audit WHERE entity='apiKey' AND entity_id=? AND tenant_id=? ORDER BY at DESC,id DESC LIMIT 30`, id, c.Tenant())
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	trail := []keyEvent{}
	for rows.Next() {
		var e keyEvent
		var at string
		if err := rows.Scan(&e.ID, &at, &e.Actor, &e.Action, &e.Summary); err != nil {
			return nil, err
		}
		e.At = moment(at)
		trail = append(trail, e)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	_ = rows.Close()
	perDay, err := c.requestsPerDay(id)
	if err != nil {
		return nil, err
	}
	return map[string]any{"key": it, "trail": trail, "requestsPerDay": perDay}, nil
}

type keyInput struct {
	Name         string   `json:"name"`
	Env          string   `json:"env"`
	Scopes       []string `json:"scopes"`
	ExpiresInDay int      `json:"expiresInDays"`
	ExpiresOn    string   `json:"expiresOn"`
	IPs          []string `json:"ipAllowlist"`
}

// normaliseIP accepts an address or a CIDR range and answers the range's text.
func normaliseIP(text string) (string, bool) {
	text = strings.TrimSpace(text)
	if strings.Contains(text, "/") {
		p, err := netip.ParsePrefix(text)
		if err != nil {
			return "", false
		}
		return p.Masked().String(), true
	}
	a, err := netip.ParseAddr(text)
	if err != nil {
		return "", false
	}
	return netip.PrefixFrom(a, a.BitLen()).String(), true
}

// keyNameFree is true when no active or rotating key of the organisation has the name.
func (c *Ctx) keyNameFree(name string, except int64) (bool, error) {
	var n int
	err := c.DB.QueryRow(`SELECT COUNT(*) FROM api_keys WHERE tenant_id=? AND name=? COLLATE NOCASE AND status IN ('active','rotating') AND id<>?
AND NOT (status='active' AND expires_at IS NOT NULL AND expires_at<=?) AND NOT (status='rotating' AND grace_ends_at<=?)`,
		c.Tenant(), name, except, stamp(c.Now()), stamp(c.Now())).Scan(&n)
	return n == 0, err
}

func (c *Ctx) checkKeyName(v interface{ Add(string, string, string) }, name string, except int64) (string, error) {
	name = strings.TrimSpace(name)
	if n := utf8.RuneCountInString(name); n < 1 || n > 80 {
		v.Add("name", "Enter a name of 1 to 80 characters.", "Skriv inn et navn på 1 til 80 tegn.")
	} else if free, err := c.keyNameFree(name, except); err != nil {
		return name, err
	} else if !free {
		v.Add("name", "An active key already has this name.", "En aktiv nøkkel har allerede dette navnet.")
	}
	return name, nil
}

// activeKeys counts the keys that count against the limit of 50.
func (c *Ctx) activeKeys() (int, error) {
	var n int
	err := c.DB.QueryRow(`SELECT COUNT(*) FROM api_keys WHERE tenant_id=? AND status IN ('active','rotating')
AND NOT (status='active' AND expires_at IS NOT NULL AND expires_at<=?) AND NOT (status='rotating' AND grace_ends_at<=?)`,
		c.Tenant(), stamp(c.Now()), stamp(c.Now())).Scan(&n)
	return n, err
}

// insertKey writes a key row and returns its id and secret.
func (c *Ctx) insertKey(name, env string, scopes, ips []string, expires *time.Time) (int64, string, error) {
	secret, prefix, err := c.s.newSecret(env)
	if err != nil {
		return 0, "", err
	}
	var exp any
	if expires != nil {
		exp = stamp(*expires)
	}
	res, err := c.DB.Exec(`INSERT INTO api_keys(tenant_id,name,env,prefix,last4,secret_hash,scopes,ip_allowlist,status,created_by,created_at,expires_at)
VALUES(?,?,?,?,?,?,?,?,'active',?,?,?)`, c.Tenant(), name, env, prefix, secret[len(secret)-4:], tokenHash(secret),
		strings.Join(scopes, ","), strings.Join(ips, ","), c.User.ID, stamp(c.Now()), exp)
	if err != nil {
		return 0, "", err
	}
	id, err := res.LastInsertId()
	return id, secret, err
}

// createKey: POST T/api-keys (apikey.create). The answer carries the secret, once.
func createKey(c *Ctx) (any, error) {
	var in keyInput
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	v := c.Fields()
	name, err := c.checkKeyName(v, in.Name, 0)
	if err != nil {
		return nil, err
	}
	if in.Env != "live" && in.Env != "test" {
		v.Add("env", "Choose live or test.", "Velg live eller test.")
	}
	scopes := []string{}
	for _, sc := range keyScopes {
		for _, got := range in.Scopes {
			if got == sc {
				scopes = append(scopes, sc)
				break
			}
		}
	}
	if len(in.Scopes) == 0 || len(scopes) != len(in.Scopes) {
		v.Add("scopes", "Choose at least one scope from the list.", "Velg minst ett omfang fra listen.")
	}
	var expires *time.Time
	now := c.Now()
	switch {
	case in.ExpiresOn != "":
		day, err := time.Parse("2006-01-02", in.ExpiresOn)
		if err != nil || !day.Add(24*time.Hour).After(now) {
			v.Add("expiresOn", "Choose a date in the future.", "Velg en dato frem i tid.")
		} else {
			end := day.Add(24*time.Hour - time.Second)
			expires = &end
		}
	case in.ExpiresInDay != 0:
		if in.ExpiresInDay != 30 && in.ExpiresInDay != 90 && in.ExpiresInDay != 365 {
			v.Add("expiresInDays", "Choose 30, 90 or 365 days, a date, or never.", "Velg 30, 90 eller 365 dager, en dato eller aldri.")
		} else {
			end := now.Add(time.Duration(in.ExpiresInDay) * 24 * time.Hour)
			expires = &end
		}
	}
	ips := []string{}
	if len(in.IPs) > maxKeyIPs {
		v.Add("ipAllowlist", "Allow at most 20 addresses.", "Tillat høyst 20 adresser.")
	} else {
		for i, text := range in.IPs {
			if ip, ok := normaliseIP(text); ok {
				ips = append(ips, ip)
			} else {
				v.Add("ipAllowlist."+itoa(int64(i)), "Enter an address or a range like 203.0.113.0/24.", "Skriv inn en adresse eller et område som 203.0.113.0/24.")
			}
		}
	}
	if err := v.Err(); err != nil {
		return nil, err
	}
	if n, err := c.activeKeys(); err != nil {
		return nil, err
	} else if n >= maxActiveKeys {
		return nil, c.Fail(409, "tooManyKeys", "An organisation can have 50 active keys. Revoke one first.", "En organisasjon kan ha 50 aktive nøkler. Trekk tilbake en først.")
	}
	id, secret, err := c.insertKey(name, in.Env, scopes, ips, expires)
	if err != nil {
		return nil, err
	}
	it, err := c.loadKey(id)
	if err != nil {
		return nil, err
	}
	if err := c.audit("apikey.create", "apiKey", id, c.User.Name+" created the key "+it.Prefix+" ("+name+")", nil); err != nil {
		return nil, err
	}
	c.Status = 201
	c.NoReplay() // the secret is shown once: a repeated request is a 409 alreadyDone
	return map[string]any{"key": it, "secret": secret}, nil
}

// putKey: PUT T/api-keys/{id} (apikey.create): rename only. The update carries the version read.
func putKey(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in struct {
		Name    string `json:"name"`
		Version int    `json:"version"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	old, err := c.loadKey(id)
	if err != nil {
		return nil, err
	}
	v := c.Fields()
	name, err := c.checkKeyName(v, in.Name, id)
	if err != nil {
		return nil, err
	}
	if err := v.Err(); err != nil {
		return nil, err
	}
	if old.Status != "active" && old.Status != "rotating" {
		return nil, c.Fail(409, "invalidTransition", "Only an active key can be renamed.", "Bare en aktiv nøkkel kan få nytt navn.")
	}
	res, err := c.DB.Exec(`UPDATE api_keys SET name=?,version=version+1 WHERE id=? AND tenant_id=? AND version=?`, name, id, c.Tenant(), in.Version)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		current, err := c.loadKey(id)
		if err != nil {
			return nil, err
		}
		return nil, &Problem{Status: 409, Code: "conflict", Fields: map[string]string{}, Current: current,
			Message: c.Say("Someone else changed this key. Look at it again before you go on.", "Noen andre har endret nøkkelen. Se på den igjen før du går videre.")}
	}
	if err := c.audit("apikey.rename", "apiKey", id, c.User.Name+" renamed the key "+old.Prefix+" to "+name, changes(change{Field: "name", From: old.Name, To: name})); err != nil {
		return nil, err
	}
	return c.loadKey(id)
}

// rotateKey: POST T/api-keys/{id}/rotate (apikey.rotate). A new key row with the same scopes,
// addresses and expiry; the old one keeps working for the grace period (0, 1, 24 or 72 hours).
func rotateKey(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in struct {
		GraceHours int `json:"graceHours"`
		Version    int `json:"version"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if in.GraceHours != 0 && in.GraceHours != 1 && in.GraceHours != 24 && in.GraceHours != 72 {
		return nil, c.Invalid("graceHours", "Choose 0, 1, 24 or 72 hours.", "Velg 0, 1, 24 eller 72 timer.")
	}
	old, err := c.loadKey(id)
	if err != nil {
		return nil, err
	}
	if old.Status != "active" {
		return nil, c.Fail(409, "invalidTransition", "Only an active key can be rotated.", "Bare en aktiv nøkkel kan roteres.")
	}
	if in.Version != old.Version {
		return nil, &Problem{Status: 409, Code: "conflict", Fields: map[string]string{}, Current: old,
			Message: c.Say("Someone else changed this key. Look at it again before you go on.", "Noen andre har endret nøkkelen. Se på den igjen før du går videre.")}
	}
	var expires *time.Time
	if old.ExpiresAt != nil {
		t := time.UnixMilli(*old.ExpiresAt).UTC()
		expires = &t
	}
	name := old.Name
	// the new key takes the name, so the old one is renamed out of the way for the grace period
	oldName := old.Name + " (rotating)"
	if utf8.RuneCountInString(oldName) > 80 {
		oldName = string([]rune(old.Name)[:68]) + " (rotating)"
	}
	if _, err := c.DB.Exec(`UPDATE api_keys SET name=? WHERE id=?`, oldName, id); err != nil {
		return nil, err
	}
	newID, secret, err := c.insertKey(name, old.Env, old.Scopes, old.IPs, expires)
	if err != nil {
		return nil, err
	}
	grace := c.Now().Add(time.Duration(in.GraceHours) * time.Hour)
	if in.GraceHours == 0 {
		_, err = c.DB.Exec(`UPDATE api_keys SET status='revoked',revoked_at=?,rotated_to=?,grace_ends_at=?,version=version+1 WHERE id=?`, stamp(c.Now()), newID, stamp(grace), id)
	} else {
		_, err = c.DB.Exec(`UPDATE api_keys SET status='rotating',rotated_to=?,grace_ends_at=?,version=version+1 WHERE id=?`, newID, stamp(grace), id)
	}
	if err != nil {
		return nil, err
	}
	fresh, err := c.loadKey(newID)
	if err != nil {
		return nil, err
	}
	stale, err := c.loadKey(id)
	if err != nil {
		return nil, err
	}
	detail := map[string]any{"graceHours": in.GraceHours, "newKey": fresh.Prefix}
	if err := c.audit("apikey.rotate", "apiKey", id, c.User.Name+" rotated the key "+old.Prefix+" ("+name+")", detail); err != nil {
		return nil, err
	}
	if err := c.audit("apikey.create", "apiKey", newID, c.User.Name+" created the key "+fresh.Prefix+" ("+name+") by rotating "+old.Prefix, nil); err != nil {
		return nil, err
	}
	c.Status = 201
	c.NoReplay()
	return map[string]any{"key": fresh, "previous": stale, "secret": secret}, nil
}

// revokeKey: POST T/api-keys/{id}/revoke (apikey.revoke): final. `confirm` must equal the name.
func revokeKey(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in struct {
		Confirm string `json:"confirm"`
		Version int    `json:"version"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	old, err := c.loadKey(id)
	if err != nil {
		return nil, err
	}
	if old.Status != "active" && old.Status != "rotating" {
		return nil, c.Fail(409, "invalidTransition", "Only an active key can be revoked.", "Bare en aktiv nøkkel kan trekkes tilbake.")
	}
	base := strings.TrimSuffix(old.Name, " (rotating)")
	if in.Confirm != old.Name && in.Confirm != base {
		return nil, c.Invalid("confirm", "Type the name of the key to confirm.", "Skriv navnet på nøkkelen for å bekrefte.")
	}
	if _, err := c.DB.Exec(`UPDATE api_keys SET status='revoked',revoked_at=?,version=version+1 WHERE id=?`, stamp(c.Now()), id); err != nil {
		return nil, err
	}
	if err := c.audit("apikey.revoke", "apiKey", id, c.User.Name+" revoked the key "+old.Prefix+" ("+old.Name+")", nil); err != nil {
		return nil, err
	}
	return c.loadKey(id)
}

// checkKey: POST T/api-keys/check (apikey.read): which key is this value? The body is read as
// it is, hashed, and forgotten: nothing of it is stored or logged. A value that is no key of this
// organisation answers `unknownKey` with the same shape and status as one that is.
func checkKey(c *Ctx) (any, error) {
	var in struct {
		Value string `json:"value"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	// KLAR-GO GAP: a JSON route has no body limit of its own (1 MiB for all of them, only App.Upload
	// takes one), so the 200 bytes are checked on the value.
	if len(in.Value) > 200 {
		return nil, c.Fail(413, "payloadTooLarge", "That is too long to be a key.", "Det er for langt til å være en nøkkel.")
	}
	var id int64
	err := c.DB.QueryRow(`SELECT id FROM api_keys WHERE tenant_id=? AND secret_hash=?`, c.Tenant(), tokenHash(strings.TrimSpace(in.Value))).Scan(&id)
	if err != nil && err != sql.ErrNoRows {
		return nil, err
	}
	out := map[string]any{"found": false, "result": "unknownKey", "key": nil}
	if err == nil {
		it, err := c.loadKey(id)
		if err != nil {
			return nil, err
		}
		out = map[string]any{"found": true, "result": "known", "key": map[string]any{"id": it.ID, "name": it.Name, "prefix": it.Prefix, "status": it.Status, "scopes": it.Scopes, "env": it.Env}}
	}
	return out, nil
}
