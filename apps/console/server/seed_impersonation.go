package main

import (
	"database/sql"
	"fmt"
	"time"
)

var supportReasons = []string{
	"ticket %d: customer cannot create an API key",
	"ticket %d: webhook deliveries failing, checking the role",
	"ticket %d: member says the Billing page is empty",
	"ticket %d: reproduce the permission error",
	"ticket %d: verify the new custom role",
	"ticket %d: invitation link did not work",
}

type supportPerson struct {
	id, tenantID int64
	name         string
	since        time.Time
}

// seedImpersonations writes the past support sessions and their audit rows (section 3, S8).
// Anchor: impersonations. The first three belong to Nordlys: Ingrid as Ola (ticket 4812),
// Astrid as Kari with writes (expired), and Ingrid as Emma.
func seedImpersonations(store *Store, today time.Time, size seedSize) error {
	empty, err := isEmpty(store.db, "impersonations")
	if err != nil || !empty {
		return err
	}
	return inTx(store, func(tx *sql.Tx) error {
		var staff []supportPerson
		rows, err := tx.Query(`SELECT id,name FROM users WHERE kind='staff' AND staff_role IN ('admin','support') ORDER BY id`)
		if err != nil {
			return err
		}
		for rows.Next() {
			var p supportPerson
			if err := rows.Scan(&p.id, &p.name); err != nil {
				_ = rows.Close()
				return err
			}
			staff = append(staff, p)
		}
		_ = rows.Close()
		var members []supportPerson
		rows, err = tx.Query(`SELECT u.id,u.tenant_id,u.name,u.created_at FROM users u JOIN tenants t ON t.id=u.tenant_id
WHERE u.kind='member' AND u.active=1 AND t.status IN ('active','trial') ORDER BY u.id`)
		if err != nil {
			return err
		}
		for rows.Next() {
			var p supportPerson
			var since string
			if err := rows.Scan(&p.id, &p.tenantID, &p.name, &since); err != nil {
				_ = rows.Close()
				return err
			}
			p.since, _ = time.Parse(time.RFC3339, since)
			members = append(members, p)
		}
		_ = rows.Close()
		byEmail := func(email string) (supportPerson, error) {
			var p supportPerson
			err := tx.QueryRow(`SELECT id,COALESCE(tenant_id,0),name FROM users WHERE email=?`, email).Scan(&p.id, &p.tenantID, &p.name)
			return p, err
		}
		ingrid, err := byEmail("ingrid@fjordbase.example")
		if err != nil {
			return err
		}
		astrid, err := byEmail("astrid@fjordbase.example")
		if err != nil {
			return err
		}
		ola, err := byEmail("ola@nordlys.example")
		if err != nil {
			return err
		}
		kari, err := byEmail("kari@nordlys.example")
		if err != nil {
			return err
		}
		emma, err := byEmail("emma@nordlys.example")
		if err != nil {
			return err
		}
		type plan struct {
			staff, member supportPerson
			reason, mode  string
			back          time.Duration
			minutes       int
			endReason     string
			writes        int
		}
		list := []plan{
			{ingrid, ola, "ticket 4812: Ola cannot create API keys", "read", 50 * time.Hour, 30, "stopped", 0},
			{astrid, kari, "ticket 4790: fix the billing contact for Nordlys", "write", 5 * 24 * time.Hour, 15, "expired", 1},
			{ingrid, emma, "ticket 4755: verify read-only access", "read", 9 * 24 * time.Hour, 15, "stopped", 0},
		}
		rng := areaRand(8)
		for i := len(list); i < size.support; i++ {
			s := staff[rng.IntN(len(staff))]
			m := members[rng.IntN(len(members))]
			mode, writes := "read", 0
			if s.id == astrid.id && rng.IntN(3) == 0 {
				mode, writes = "write", 1+rng.IntN(2)
			}
			end := []string{"stopped", "stopped", "stopped", "expired", "signedOut"}[rng.IntN(5)]
			list = append(list, plan{s, m, fmt.Sprintf(supportReasons[rng.IntN(len(supportReasons))], 3000+rng.IntN(2500)), mode,
				within(time.Duration(12+rng.IntN(60*24*24))*time.Minute, today.Sub(m.since)), []int{15, 30, 60}[rng.IntN(3)], end, writes})
		}
		for _, p := range list {
			started := today.Add(-p.back)
			ends := started.Add(time.Duration(p.minutes) * time.Minute)
			ended := ends
			if p.endReason != "expired" {
				ended = started.Add(time.Duration(2+p.minutes/3) * time.Minute)
			}
			res, err := tx.Exec(`INSERT INTO impersonations(staff_id,member_id,tenant_id,reason,mode,started_at,ends_at,ended_at,end_reason,writes) VALUES(?,?,?,?,?,?,?,?,?,?)`,
				p.staff.id, p.member.id, p.member.tenantID, p.reason, p.mode, stamp(started), stamp(ends), stamp(ended), p.endReason, p.writes)
			if err != nil {
				return err
			}
			id, _ := res.LastInsertId()
			add := func(at time.Time, action, summary string, actor string) error {
				row := auditRow{UserID: p.staff.id, UserName: p.staff.name, Action: action, Entity: "impersonation", EntityID: id, Summary: summary,
					TenantID: p.member.tenantID, ActorKind: "staff", OnBehalfID: p.member.id, OnBehalfName: p.member.name}
				if actor == "system" {
					row.UserID, row.UserName, row.ActorKind = 0, "System", "system"
				}
				return insertAudit(tx, at, row, "198.51.100.7", userAgents[0], "")
			}
			if err := add(started, "impersonation.start", fmt.Sprintf("%s started viewing as %s: %s", p.staff.name, p.member.name, p.reason), ""); err != nil {
				return err
			}
			for w := 0; w < p.writes; w++ {
				if err := add(started.Add(time.Duration(w+1)*time.Minute), "member.update", p.staff.name+" changed a setting as "+p.member.name, ""); err != nil {
					return err
				}
			}
			switch p.endReason {
			case "expired":
				err = add(ended, "impersonation.expire", fmt.Sprintf("The session of %s as %s expired", p.staff.name, p.member.name), "system")
			case "signedOut":
				err = add(ended, "impersonation.end", fmt.Sprintf("%s signed out while viewing as %s", p.staff.name, p.member.name), "")
			default:
				err = add(ended, "impersonation.stop", fmt.Sprintf("%s stopped viewing as %s", p.staff.name, p.member.name), "")
			}
			if err != nil {
				return err
			}
		}
		return nil
	})
}
