package main

import (
	"database/sql"
	"time"
)

// demoSecret is the second-factor secret of every seeded member who has one (synthetic).
const demoSecret = "JBSWY3DPEHPK3PXP"

// seedSecurity (E2) gives every tenant its default policy, a secret to the members the seed
// marks as having a second factor (the eight demo users have none: Emma enrols in the journey),
// and Nordlys two domains: one verified, one pending whose TXT record exists in the simulated DNS.
func seedSecurity(store *Store, today time.Time) error {
	empty, err := isEmpty(store.db, "security_policies")
	if err != nil || !empty {
		return err
	}
	return inTx(store, func(tx *sql.Tx) error {
		for _, q := range []string{
			`INSERT INTO security_policies(tenant_id) SELECT id FROM tenants`,
			`UPDATE users SET mfa='none' WHERE email IN ('kari@nordlys.example','ola@nordlys.example','emma@nordlys.example')`,
			`UPDATE users SET totp_secret='` + demoSecret + `' WHERE mfa='totp'`,
		} {
			if _, err := tx.Exec(q); err != nil {
				return err
			}
		}
		var nordlys int64
		if err := tx.QueryRow(`SELECT id FROM tenants WHERE slug='nordlys'`).Scan(&nordlys); err != nil {
			if err == sql.ErrNoRows {
				return nil
			}
			return err
		}
		at := stamp(today.Add(-72 * time.Hour))
		for _, d := range []struct{ name, token, status string }{
			{"nordlys.example", "console-verify=5d1c0a7e9b3f4a21", "verified"},
			{"mail.nordlys.example", "console-verify=a41e7c02d9b86f35", "pending"},
		} {
			var checked any
			if d.status == "verified" {
				checked = at
			}
			if _, err := tx.Exec(`INSERT INTO domains(tenant_id,name,token,status,checked_at) VALUES(?,?,?,?,?)`, nordlys, d.name, d.token, d.status, checked); err != nil {
				return err
			}
			if _, err := tx.Exec(`INSERT INTO simulated_dns(name,txt) VALUES(?,?)`, challengeHost(d.name), d.token); err != nil {
				return err
			}
		}
		return nil
	})
}
