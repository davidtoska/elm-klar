package main

import (
	"context"
	"database/sql"
	"log"
	"math/rand/v2"
	"strings"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// step is one kind of simulated event (COMMON 1.17). A slice adds steps with
// `steps = append(steps, step{...})` and never edits the loop. An always step is housekeeping
// that runs on every tick (the expiry sweeps); the others are drawn by weight.
type step struct {
	name   string
	weight int
	always bool
	fn     func(db DB, now time.Time, rng *rand.Rand) error
}

var steps = []step{
	{name: "invitations.expire", always: true, fn: stepExpireInvitations},
	{name: "impersonations.expire", always: true, fn: stepExpireImpersonations},
	{name: "apikeys.expire", always: true, fn: stepExpireKeys},
	{name: "apirequests.sweep", always: true, fn: stepSweepRequests},
	{name: "apikeys.expiring", always: true, fn: stepKeyExpiring},
	{name: "webhook.deliver", always: true, fn: stepDeliverDue},
	{name: "webhook.oldSecrets", always: true, fn: stepOldSecrets},
	{name: "rollouts.guard", always: true, fn: stepRolloutGuard},
	{name: "billing.trials", always: true, fn: stepTrials},
	{name: "billing.periodEnd", always: true, fn: stepPeriodEnd},
	{name: "billing.dunning", always: true, fn: stepDunning},
	{name: "apirequest", weight: 8, fn: stepAPIRequest},
	{name: "usage.sample", weight: 6, fn: stepUsageSample},
	{name: "webhook.event", weight: 2, fn: stepNewEvent},
	{name: "member.signIn", weight: 6, fn: stepMemberSignIn},
	{name: "invitation.accept", weight: 2, fn: stepAcceptInvitation},
}

// simulateStep runs the housekeeping and then one drawn event, on the given transaction, with
// the clock and random source the caller passes (a test passes a fixed seed).
func simulateStep(db DB, now time.Time, rng *rand.Rand) error {
	total := 0
	for _, s := range steps {
		if s.always {
			if err := s.fn(db, now, rng); err != nil {
				return err
			}
		} else {
			total += s.weight
		}
	}
	if total == 0 {
		return nil
	}
	pick := rng.IntN(total)
	for _, s := range steps {
		if s.always {
			continue
		}
		if pick < s.weight {
			return s.fn(db, now, rng)
		}
		pick -= s.weight
	}
	return nil
}

// runTicker makes the company move until the context ends. One transaction per tick.
func runTicker(ctx context.Context, s *Server, interval time.Duration) {
	rng := rand.New(rand.NewPCG(uint64(time.Now().UnixNano()), 7))
	t := time.NewTicker(interval)
	defer t.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-t.C:
			if err := s.tick(rng); err != nil {
				log.Printf("ticker: %v", err)
			}
		}
	}
}

func systemRow(r auditRow) auditRow {
	r.UserID, r.UserName, r.ActorKind = 0, "System", "system"
	return r
}

// stepExpireInvitations marks pending invitations past their end as expired and writes one
// System row for the sweep.
func stepExpireInvitations(db DB, now time.Time, _ *rand.Rand) error {
	res, err := db.Exec(`UPDATE invitations SET status='expired' WHERE status='pending' AND expires_at <= ?`, stamp(now))
	if err != nil {
		return err
	}
	n, _ := res.RowsAffected()
	if n == 0 {
		return nil
	}
	return insertAudit(db, now, systemRow(auditRow{Action: "invitation.expire", Entity: "invitation",
		Summary: plural(int(n), "invitation expired", "invitations expired")}), "", "", "")
}

func plural(n int, one, many string) string {
	if n == 1 {
		return "1 " + one
	}
	return itoa(int64(n)) + " " + many
}

// stepExpireImpersonations ends every running session past its end, with the same function
// the request path uses.
func stepExpireImpersonations(db DB, now time.Time, _ *rand.Rand) error {
	rows, err := db.Query(`SELECT id FROM impersonations WHERE ended_at IS NULL AND ends_at <= ?`, stamp(now))
	if err != nil {
		return err
	}
	var ids []int64
	for rows.Next() {
		var id int64
		if err := rows.Scan(&id); err != nil {
			_ = rows.Close()
			return err
		}
		ids = append(ids, id)
	}
	_ = rows.Close()
	for _, id := range ids {
		im, _, err := loadImpersonation(db, id)
		if err != nil {
			return err
		}
		row, closed, err := closeImpersonation(db, im, "expired", now, nil)
		if err != nil {
			return err
		}
		if closed {
			if err := insertAudit(db, now, row, "", "", ""); err != nil {
				return err
			}
		}
	}
	return nil
}

// stepMemberSignIn: an active member of a live organisation signs in somewhere in Norway.
func stepMemberSignIn(db DB, now time.Time, rng *rand.Rand) error {
	var id, tenant int64
	var name string
	err := db.QueryRow(`SELECT u.id,u.tenant_id,u.name FROM users u JOIN tenants t ON t.id=u.tenant_id
WHERE u.kind='member' AND u.active=1 AND t.status IN ('trial','active') AND u.id >= (ABS(?) % (SELECT MAX(id) FROM users) + 1)
ORDER BY u.id LIMIT 1`, rng.Int64()).Scan(&id, &tenant, &name)
	if err == sql.ErrNoRows {
		return nil
	}
	if err != nil {
		return err
	}
	if _, err := db.Exec(`UPDATE users SET last_seen_at=? WHERE id=?`, stamp(now), id); err != nil {
		return err
	}
	ip := "84.202." + itoa(int64(rng.IntN(250)+1)) + "." + itoa(int64(rng.IntN(250)+1))
	return insertAudit(db, now, auditRow{UserID: id, UserName: name, Action: "auth.login", Entity: "user", EntityID: id,
		Summary: name + " signed in", TenantID: tenant, ActorKind: "user"}, ip, "Mozilla/5.0 (simulated)", "")
}

// stepAcceptInvitation: one pending invitation of a live organisation is accepted. The new
// member has no password (the hash is empty, so nobody can sign in as them).
func stepAcceptInvitation(db DB, now time.Time, rng *rand.Rand) error {
	var id, tenant, role int64
	var email, tenantName string
	err := db.QueryRow(`SELECT i.id,i.tenant_id,i.role_id,i.email,t.name FROM invitations i JOIN tenants t ON t.id=i.tenant_id
WHERE i.status='pending' AND i.expires_at > ? AND t.status IN ('trial','active')
AND NOT EXISTS (SELECT 1 FROM users u WHERE u.email=i.email)
AND i.id >= (ABS(?) % (SELECT MAX(id) FROM invitations) + 1) ORDER BY i.id LIMIT 1`, stamp(now), rng.Int64()).
		Scan(&id, &tenant, &role, &email, &tenantName)
	if err == sql.ErrNoRows {
		return nil
	}
	if err != nil {
		return err
	}
	name := nameFromEmail(email)
	res, err := db.Exec(`UPDATE invitations SET status='accepted',accepted_at=? WHERE id=? AND status='pending'`, stamp(now), id)
	if err != nil {
		return err
	}
	if n, _ := res.RowsAffected(); n != 1 {
		return nil
	}
	res, err = db.Exec(`INSERT INTO users(kind,tenant_id,role_id,email,name,password_hash,active,mfa,last_seen_at,created_at) VALUES('member',?,?,?,?,'',1,'none',?,?)`,
		tenant, role, email, name, stamp(now), stamp(now))
	if err != nil {
		return err
	}
	uid, err := res.LastInsertId()
	if err != nil {
		return err
	}
	return insertAudit(db, now, auditRow{UserID: uid, UserName: name, Action: "invitation.accept", Entity: "invitation", EntityID: id,
		Summary: name + " accepted the invitation to " + tenantName, TenantID: tenant, ActorKind: "user"}, "84.202.10.20", "Mozilla/5.0 (simulated)", "")
}

// nameFromEmail makes "kari.nordmann@x" into "Kari Nordmann".
func nameFromEmail(email string) string {
	local, _, _ := strings.Cut(email, "@")
	parts := strings.FieldsFunc(local, func(r rune) bool { return r == '.' || r == '-' || r == '_' })
	for i, p := range parts {
		if p != "" {
			parts[i] = strings.ToUpper(p[:1]) + p[1:]
		}
	}
	if len(parts) == 0 {
		return "New member"
	}
	return strings.Join(parts, " ")
}

// stepExpireKeys stores what the clock decided: a key past its expiry is expired, a rotating key
// past its grace period is revoked. One System row for each kind.
func stepExpireKeys(db DB, now time.Time, _ *rand.Rand) error {
	res, err := db.Exec(`UPDATE api_keys SET status='expired',version=version+1 WHERE status='active' AND expires_at IS NOT NULL AND expires_at <= ?`, stamp(now))
	if err != nil {
		return err
	}
	if n, _ := res.RowsAffected(); n > 0 {
		if err := insertAudit(db, now, systemRow(auditRow{Action: "apikey.expire", Entity: "apiKey", Summary: plural(int(n), "API key expired", "API keys expired")}), "", "", ""); err != nil {
			return err
		}
	}
	res, err = db.Exec(`UPDATE api_keys SET status='revoked',revoked_at=grace_ends_at,version=version+1 WHERE status='rotating' AND grace_ends_at <= ?`, stamp(now))
	if err != nil {
		return err
	}
	if n, _ := res.RowsAffected(); n > 0 {
		return insertAudit(db, now, systemRow(auditRow{Action: "apikey.graceEnd", Entity: "apiKey", Summary: plural(int(n), "rotated API key ended its overlap", "rotated API keys ended their overlap")}), "", "", "")
	}
	return nil
}

// tick is one round of the ticker, as one change of the system.
func (s *Server) tick(rng *rand.Rand) error {
	return s.app.Run(klar.Job{Actor: "System"}, func(c *klar.Ctx[*User]) (any, error) {
		c.NoAudit() // the steps write their own rows, in the names of those who act
		return nil, simulateStep(c.DB, c.Now(), rng)
	})
}
