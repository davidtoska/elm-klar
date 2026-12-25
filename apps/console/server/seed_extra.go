package main

import (
	"database/sql"
	"fmt"
	"sort"
	"time"
)

type inviteSeed struct {
	tenant            *tenantSeed
	email, status     string
	role              int64
	created, expires  time.Time
	accepted, revoked *time.Time
	by                person
}

func tenantByID(all []*tenantSeed) map[int64]*tenantSeed {
	m := map[int64]*tenantSeed{}
	for _, t := range all {
		m[t.id] = t
	}
	return m
}

// insertInvitations writes the invitations: 55 % accepted, 20 % pending, 18 % expired, 7 %
// revoked, with Nordlys's nine pending and two expired as fixed rows.
func insertInvitations(tx *sql.Tx, g *gen, size seedSize, all []*tenantSeed, ps *peopleSet) error {
	rng := g.rng
	byID := tenantByID(all)
	var list []inviteSeed
	n := 0
	roleFor := func(t *tenantSeed) int64 {
		if len(t.customRoles) > 0 && rng.IntN(100) < 25 {
			return t.customRoles[rng.IntN(len(t.customRoles))].id
		}
		return int64(2 + rng.IntN(4))
	}
	ownerOf := func(t *tenantSeed) person { return ps.all[ps.byTenant[t.id][0]] }
	make1 := func(t *tenantSeed, status string) {
		n++
		first, last := personName(rng)
		inv := inviteSeed{tenant: t, status: status, role: roleFor(t), by: ownerOf(t)}
		inv.email = fmt.Sprintf("%s.%s+%d@%s.example", asciiLower(first), asciiLower(last), n, t.slug)
		back := 8 + rng.IntN(300)
		switch status {
		case "pending":
			back = rng.IntN(6)
		case "accepted", "revoked":
			back = 1 + rng.IntN(300)
		}
		inv.created = g.at(g.day(back))
		if inv.created.Before(t.created.AddDate(0, 0, 1)) {
			inv.created = t.created.AddDate(0, 0, 1)
		}
		if inv.created.After(g.today) {
			inv.created = g.today.Add(-time.Hour)
		}
		inv.expires = inv.created.AddDate(0, 0, 7)
		if status == "accepted" {
			ids := ps.byTenant[t.id]
			m := ps.all[ids[rng.IntN(len(ids))]]
			inv.email = m.email
			at := notAfter(inv.created.Add(time.Duration(1+rng.IntN(60*60*24*5))*time.Second), g.today)
			inv.accepted = &at
		}
		if status == "revoked" {
			at := notAfter(inv.created.Add(time.Duration(1+rng.IntN(60*60*24*5))*time.Second), g.today)
			inv.revoked = &at
		}
		list = append(list, inv)
	}
	nordlys := byID[1]
	want := map[string]int{
		"accepted": size.invitations * 55 / 100, "pending": size.invitations * 20 / 100,
		"expired": size.invitations * 18 / 100, "revoked": size.invitations * 7 / 100,
	}
	fixed := map[string]int{"pending": 9, "expired": 2, "accepted": 3, "revoked": 1}
	for _, st := range []string{"pending", "expired", "accepted", "revoked"} {
		for i := 0; i < fixed[st]; i++ {
			make1(nordlys, st)
		}
		want[st] -= fixed[st]
		if want[st] < 2 {
			want[st] = 2
		}
	}
	members := ps.members()
	for _, st := range []string{"accepted", "pending", "expired", "revoked"} {
		for i := 0; i < want[st]; i++ {
			var t *tenantSeed
			for t == nil || t.slug == "nordlys" || t.status == "cancelled" || t.status == "pendingDeletion" {
				t = byID[members[rng.IntN(len(members))].tenantID]
			}
			make1(t, st)
		}
	}
	st, err := tx.Prepare(`INSERT INTO invitations(tenant_id,email,role_id,status,token_hash,invited_by,invited_by_name,created_at,expires_at,accepted_at,revoked_at,revoked_by,sent_count) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)`)
	if err != nil {
		return err
	}
	defer st.Close()
	for i, inv := range list {
		var revokedBy any
		if inv.revoked != nil {
			revokedBy = inv.by.id
		}
		if _, err := st.Exec(inv.tenant.id, inv.email, inv.role, inv.status, seedToken("invitation", i), inv.by.id, inv.by.name,
			stamp(inv.created), stamp(inv.expires), nullTime(inv.accepted), nullTime(inv.revoked), revokedBy, 1+rng.IntN(2)); err != nil {
			return fmt.Errorf("invitation %s: %w", inv.email, err)
		}
	}
	return nil
}

var userAgents = []string{
	"Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36",
	"Mozilla/5.0 (Macintosh; Intel Mac OS X 14_2) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.2 Safari/605.1.15",
	"Mozilla/5.0 (X11; Linux x86_64; rv:121.0) Gecko/20100101 Firefox/121.0",
	"Mozilla/5.0 (iPhone; CPU iPhone OS 17_2 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.2 Mobile/15E148 Safari/604.1",
}

// seedIP draws an address from the three documentation ranges (RFC 5737).
func seedIP(g *gen) string {
	switch g.rng.IntN(3) {
	case 0:
		return fmt.Sprintf("192.0.2.%d", 1+g.rng.IntN(254))
	case 1:
		return fmt.Sprintf("198.51.100.%d", 1+g.rng.IntN(254))
	}
	return fmt.Sprintf("203.0.113.%d", 1+g.rng.IntN(254))
}

// sessionLifetime is klar's: a seeded session ends with it.
const sessionLifetime = 12 * time.Hour

// insertSessions writes the sessions: each demo user has three; the rest belong to active users.
// Their tokens are not known, so none of them can be used to sign in.
func insertSessions(tx *sql.Tx, g *gen, size seedSize, ps *peopleSet) error {
	st, err := tx.Prepare(`INSERT INTO klar_sessions(token_hash,user_id,created_at,expires_at,last_seen_at,address) VALUES(?,?,?,?,?,?)`)
	if err != nil {
		return err
	}
	defer st.Close()
	info, err := tx.Prepare(`INSERT INTO session_info(token_hash,last_seen_at,ip,user_agent) VALUES(?,?,?,?)`)
	if err != nil {
		return err
	}
	defer info.Close()
	demo := map[string]bool{}
	for _, d := range demoAccounts {
		demo[d.Email] = true
	}
	var owners []person
	for _, p := range ps.all {
		if demo[p.email] {
			for i := 0; i < 3; i++ {
				owners = append(owners, p)
			}
		}
	}
	for len(owners) < size.sessions {
		p := ps.all[g.rng.IntN(len(ps.all))]
		if p.active {
			owners = append(owners, p)
		}
	}
	for i, p := range owners {
		back := time.Duration(g.rng.IntN(6*60)) * time.Minute
		if i%5 == 4 && i >= 24 {
			back = time.Duration(13*60+g.rng.IntN(48*60)) * time.Minute
		}
		created := g.today.Add(-back)
		seen := notAfter(created.Add(time.Duration(g.rng.IntN(120))*time.Minute), g.today)
		expires := created.Add(sessionLifetime)
		if (i%5 != 4 || i < 24) && expires.Before(g.today.Add(13*time.Hour)) {
			expires = g.today.Add(13 * time.Hour) // the recent sessions are still listed during the seed's day
		}
		ip := seedIP(g)
		if _, err := st.Exec(seedToken("session", i), p.id, stamp(created), stamp(expires), stamp(seen), ip); err != nil {
			return err
		}
		if _, err := info.Exec(seedToken("session", i), stamp(seen), ip, userAgents[g.rng.IntN(len(userAgents))]); err != nil {
			return err
		}
	}
	return nil
}

type auditSeed struct {
	at  time.Time
	row auditRow
	ip  string
	ua  string
}

// insertCoreAudit writes the core area's audit rows in time order: a tenant.create per tenant,
// a member.invite per invitation, and then everyday traffic up to the size's count.
func insertCoreAudit(tx *sql.Tx, g *gen, size seedSize, all []*tenantSeed, ps *peopleSet) error {
	rng := g.rng
	byID := tenantByID(all)
	var rows []auditSeed
	staff := ps.staff()[:5]
	push := func(at time.Time, r auditRow) {
		rows = append(rows, auditSeed{at: at, row: r, ip: seedIP(g), ua: userAgents[rng.IntN(len(userAgents))]})
	}
	for _, t := range all {
		s := staff[rng.IntN(len(staff))]
		push(t.created, auditRow{UserID: s.id, UserName: s.name, Action: "tenant.create", Entity: "tenant", EntityID: t.id,
			Summary: s.name + " created " + t.name, TenantID: t.id, ActorKind: "staff"})
	}
	inv, err := tx.Query(`SELECT i.id,i.tenant_id,i.created_at,COALESCE(i.invited_by,0),i.invited_by_name,i.email FROM invitations i ORDER BY i.id`)
	if err != nil {
		return err
	}
	for inv.Next() {
		var id, tid, by int64
		var created, name, email string
		if err := inv.Scan(&id, &tid, &created, &by, &name, &email); err != nil {
			_ = inv.Close()
			return err
		}
		at, _ := time.Parse(time.RFC3339, created)
		push(at, auditRow{UserID: by, UserName: name, Action: "invitation.create", Entity: "invitation", EntityID: id,
			Summary: name + " invited " + email, TenantID: tid, ActorKind: "user"})
	}
	if err := inv.Err(); err != nil {
		return err
	}
	_ = inv.Close()
	members := ps.members()
	actions := []struct {
		action, entity string
		weight         int
	}{{"auth.login", "user", 40}, {"member.update", "user", 12}, {"member.deactivate", "user", 4}, {"role.update", "role", 6},
		{"tenant.update", "tenant", 8}, {"preferences.update", "user", 8}, {"auth.failed", "user", 4}, {"session.revoke", "user", 3}}
	total := 0
	for _, a := range actions {
		total += a.weight
	}
	for len(rows) < size.audit {
		m := members[rng.IntN(len(members))]
		t := byID[m.tenantID]
		pick, a := rng.IntN(total), actions[0]
		for _, c := range actions {
			if pick < c.weight {
				a = c
				break
			}
			pick -= c.weight
		}
		end := g.today
		if t.closedAt != nil {
			end = *t.closedAt
		}
		at := m.created.Add(time.Duration(rng.Float64() * float64(end.Sub(m.created))))
		r := auditRow{UserID: m.id, UserName: m.name, Action: a.action, Entity: a.entity, EntityID: m.id, TenantID: t.id, ActorKind: "user"}
		switch a.action {
		case "auth.login":
			r.Summary = m.name + " signed in"
		case "auth.failed":
			r.Summary = "Failed sign-in for " + m.email
		case "role.update":
			r.Summary, r.EntityID = m.name+" changed a role", int64(6+rng.IntN(5))
		case "tenant.update":
			s := staff[rng.IntN(len(staff))]
			r.UserID, r.UserName, r.ActorKind, r.Entity, r.EntityID = s.id, s.name, "staff", "tenant", t.id
			r.Summary = s.name + " edited " + t.name
		case "preferences.update":
			r.Summary = m.name + " changed their settings"
		case "session.revoke":
			r.Summary = m.name + " ended a session"
		case "member.deactivate":
			r.Summary = m.name + " deactivated a member"
		default:
			r.Summary = m.name + " changed a member"
		}
		push(at, r)
	}
	sort.SliceStable(rows, func(i, j int) bool { return rows[i].at.Before(rows[j].at) })
	for _, a := range rows {
		if err := insertAudit(tx, a.at, a.row, a.ip, a.ua, ""); err != nil {
			return err
		}
	}
	return nil
}
