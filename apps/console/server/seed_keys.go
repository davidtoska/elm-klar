package main

import (
	"database/sql"
	"fmt"
	"strings"
	"time"
)

// keySeed is one key of the anchors, relative to today.
type keySeed struct {
	name, env, scopes, status string
	age                       time.Duration // since it was made
	usedAgo                   time.Duration // 0: never used
	expiresIn                 time.Duration // 0: never expires
	grace                     time.Duration // a rotating key: what is left of the overlap
	ips                       string
}

const keyDay = 24 * time.Hour

// The active "Billing export" replaced the rotating one four hours ago: 20 of the 24 hours of overlap are left.
var nordlysKeys = []keySeed{
	{"Production API", "live", "documents.read,documents.write,events.read", "active", 180 * keyDay, 3 * time.Minute, 0, 0, ""},
	{"Reporting dashboard", "live", "usage.read,documents.read", "active", 150 * keyDay, 2 * time.Hour, 0, 0, "203.0.113.0/24"},
	{"Webhook relay", "live", "webhooks.manage,events.read", "active", 130 * keyDay, 26 * time.Hour, 0, 0, ""},
	{"CI pipeline", "test", "documents.write", "active", 120 * keyDay, 5 * time.Hour, 0, 0, ""},
	{"Staging sync", "test", "documents.read,documents.write,events.read", "active", 100 * keyDay, 49 * time.Hour, 0, 0, ""},
	{"Partner integration", "live", "documents.read", "active", 84 * keyDay, 20 * time.Hour, 6 * 24 * time.Hour, 0, "198.51.100.17/32,198.51.100.18/32"},
	{"Backfill job", "live", "documents.write", "active", 77 * keyDay, 0, 0, 0, ""},
	{"Billing export", "live", "usage.read", "active", 4 * time.Hour, 90 * time.Minute, 0, 0, ""},
	{"Billing export", "live", "usage.read", "rotating", 72 * keyDay, 4 * time.Hour, 0, 20 * time.Hour, ""},
	{"Old mobile app", "live", "documents.read", "revoked", 68 * keyDay, 40 * keyDay, 0, 0, ""},
	{"Leaked test key", "test", "documents.read,events.read", "revoked", 60 * keyDay, 12 * keyDay, 0, 0, ""},
	{"Summer campaign", "live", "documents.read", "expired", 50 * keyDay, 30 * keyDay, -5 * keyDay, 0, ""},
}

var keyWords = []string{"Production API", "Reporting", "Webhook relay", "CI pipeline", "Staging sync", "Partner", "Backfill job", "Mobile app",
	"Data export", "Analytics", "Search indexer", "Billing export", "Support tool", "Importer", "Nightly sync", "Monitoring"}

// seedKeys writes the API keys (section 3, S11). Anchor: api_keys. Nordlys has twelve of them in
// all four statuses; Hafslund Kraftnett has forty; the rest are spread over the other tenants
// (15 % revoked, 4 % of the active ones expiring within 14 days, 2 % rotating). Seeded secrets
// are not known to anyone: only their hash is stored.
func seedKeys(store *Store, today time.Time, size seedSize) error {
	empty, err := isEmpty(store.db, "api_keys")
	if err != nil || !empty {
		return err
	}
	return inTx(store, func(tx *sql.Tx) error {
		type tenant struct {
			id      int64
			slug    string
			creator int64
			name    string
			since   time.Time
		}
		var tenants []tenant
		rows, err := tx.Query(`SELECT t.id,t.slug,u.id,u.name,u.since FROM tenants t ` + oldest + `
WHERE t.status IN ('active','trial') ORDER BY t.id`)
		if err != nil {
			return err
		}
		for rows.Next() {
			var t tenant
			var since string
			if err := rows.Scan(&t.id, &t.slug, &t.creator, &t.name, &since); err != nil {
				_ = rows.Close()
				return err
			}
			t.since, _ = time.Parse(time.RFC3339, since)
			tenants = append(tenants, t)
		}
		_ = rows.Close()
		rng := areaRand(11)
		prefixes := map[string]bool{}
		n := 0
		insert := func(t tenant, k keySeed, audited bool) error {
			n++
			// made after its maker came, expired after that, and used in between
			age, ended := within(k.age, today.Sub(t.since)), time.Duration(0)
			if k.expiresIn < 0 {
				ended = within(-k.expiresIn, age)
				k.expiresIn = -ended
			}
			if k.usedAgo > 0 {
				k.usedAgo = ended + within(k.usedAgo-min(ended, k.usedAgo), age-ended)
			}
			var prefix string
			for {
				head := make([]byte, 8)
				for i := range head {
					head[i] = base62[rng.IntN(62)]
				}
				prefix = "ck_" + k.env + "_" + string(head)
				if !prefixes[prefix] {
					prefixes[prefix] = true
					break
				}
			}
			var used, exp, grace, revoked any
			ip := ""
			if k.usedAgo > 0 {
				used, ip = stamp(today.Add(-k.usedAgo)), fmt.Sprintf("203.0.113.%d", 1+rng.IntN(250))
			}
			if k.expiresIn != 0 {
				exp = stamp(today.Add(k.expiresIn))
			}
			if k.grace != 0 {
				grace = stamp(today.Add(k.grace))
			}
			if k.status == "revoked" {
				revoked = stamp(today.Add(-k.usedAgo / 2))
			}
			secret := seedToken("key", n)
			res, err := tx.Exec(`INSERT INTO api_keys(tenant_id,name,env,prefix,last4,secret_hash,scopes,ip_allowlist,status,created_by,created_at,expires_at,last_used_at,last_used_ip,grace_ends_at,revoked_at)
VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`, t.id, k.name, k.env, prefix, secret[len(secret)-4:], secret, k.scopes, k.ips, k.status, t.creator,
				stamp(today.Add(-age)), exp, used, ip, grace, revoked)
			if err != nil {
				return err
			}
			id, _ := res.LastInsertId()
			if audited {
				return insertAudit(tx, today.Add(-age), auditRow{UserID: t.creator, UserName: t.name, TenantID: t.id, Action: "apikey.create", Entity: "apiKey", EntityID: id,
					Summary: t.name + " created the key " + prefix + " (" + k.name + ")"}, "203.0.113.9", "seed", "")
			}
			return nil
		}
		var nordlys, big tenant
		for _, t := range tenants {
			switch t.slug {
			case "nordlys":
				nordlys = t
			case "big-org":
				big = t
			}
		}
		if err := tx.QueryRow(`SELECT id,name FROM users WHERE email='ola@nordlys.example'`).Scan(&nordlys.creator, &nordlys.name); err != nil {
			return err
		}
		for _, k := range nordlysKeys {
			if err := insert(nordlys, k, true); err != nil {
				return err
			}
		}
		// the rotating key points at its replacement, the active one of the same name
		if _, err := tx.Exec(`UPDATE api_keys SET name='Billing export (rotating)',rotated_to=(SELECT id FROM api_keys WHERE tenant_id=? AND name='Billing export' AND status='active') WHERE tenant_id=? AND status='rotating'`, nordlys.id, nordlys.id); err != nil {
			return err
		}
		generic := func(t tenant, i int) keySeed {
			k := keySeed{name: fmt.Sprintf("%s %d", keyWords[rng.IntN(len(keyWords))], i+1), env: []string{"live", "live", "test"}[rng.IntN(3)], status: "active"}
			k.scopes = strings.Join(keyScopes[:1+rng.IntN(len(keyScopes))], ",")
			if rng.IntN(5) > 0 {
				k.usedAgo = time.Duration(1+rng.IntN(60*24*10)) * time.Minute
			}
			switch p := rng.IntN(100); {
			case p < 15:
				k.status, k.usedAgo = "revoked", time.Duration(1+rng.IntN(120))*24*time.Hour
			case p < 17:
				k.status, k.grace = "rotating", time.Duration(1+rng.IntN(70))*time.Hour
			case p < 21:
				k.expiresIn = time.Duration(1+rng.IntN(13))*24*time.Hour + time.Hour
			case p < 24:
				k.status, k.expiresIn = "expired", -time.Duration(1+rng.IntN(60))*24*time.Hour
			}
			return k
		}
		for i := 0; i < 40; i++ {
			k := generic(big, i)
			k.age = time.Duration(20+rng.IntN(300)) * keyDay
			if err := insert(big, k, i < 6); err != nil {
				return err
			}
		}
		others := make([]tenant, 0, len(tenants))
		for _, t := range tenants {
			if t.slug != "nordlys" && t.slug != "big-org" {
				others = append(others, t)
			}
		}
		for i := n; i < size.keys && len(others) > 0; i++ {
			t := others[rng.IntN(len(others))]
			k := generic(t, i)
			k.age = time.Duration(5+rng.IntN(400)) * keyDay
			if err := insert(t, k, false); err != nil {
				return err
			}
		}
		return nil
	})
}
