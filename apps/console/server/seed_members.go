package main

import (
	"database/sql"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// roleSeed is a custom role of one tenant: its base role and its own grants and denials.
type roleSeed struct {
	id, tenantID, base int64
	key, name, desc    string
	granted, denied    []string
}

var allCustomRoles = []roleSeed{
	{key: "integrations", name: "Integrations", desc: "Builds against the API; cannot see webhook secrets.", base: 3, denied: []string{"webhook.secret"}},
	{key: "finance-read-only", name: "Finance read-only", desc: "Reads billing; cannot change the plan or cancel.", base: 4, denied: []string{"billing.changePlan", "billing.cancel"}},
	{key: "support-lead", name: "Support lead", desc: "Reads everything and handles invitations.", base: 5, granted: []string{"member.invite", "invitation.resend"}},
	{key: "auditor", name: "Auditor", desc: "Reads everything and the organisation's audit log.", base: 5, granted: []string{"org.audit"}},
}

// person is a staff or member user before it is written.
type person struct {
	id        int64
	kind      string
	staffRole string
	tenantID  int64
	roleID    int64
	email     string
	name      string
	hash      string
	active    bool
	mfa       string
	seen      *time.Time
	created   time.Time
}

type peopleSet struct {
	all      []person
	active   map[int64]int
	byTenant map[int64][]int
	roles    map[string]int64 // "<tenant id>/<role key>" -> role id
}

func (p *peopleSet) staff() []person   { return p.all[:12] }
func (p *peopleSet) members() []person { return p.all[12:] }

// buildPeople makes the 12 staff users (ids 1 to 12), the custom role ids and every member.
func buildPeople(g *gen, all []*tenantSeed) *peopleSet {
	rng := g.rng
	ps := &peopleSet{active: map[int64]int{}, byTenant: map[int64][]int{}, roles: map[string]int64{}}
	add := func(p person) int {
		p.id = int64(len(ps.all) + 1)
		ps.all = append(ps.all, p)
		if p.kind == "member" {
			ps.byTenant[p.tenantID] = append(ps.byTenant[p.tenantID], len(ps.all)-1)
			if p.active {
				ps.active[p.tenantID]++
			}
		}
		return len(ps.all) - 1
	}
	demo := map[string]demoAccount{}
	for _, d := range demoAccounts {
		demo[d.Email] = d
	}
	for _, d := range demoAccounts {
		if d.Kind == "staff" {
			seen := g.at(g.day(rng.IntN(3)))
			add(person{kind: "staff", staffRole: d.Role, email: d.Email, name: d.Name, hash: klar.HashPassword(d.Password),
				active: true, mfa: "totp", seen: &seen, created: g.at(g.day(900 + rng.IntN(200)))})
		}
	}
	for _, s := range staffExtra {
		seen := g.at(g.day(rng.IntN(30)))
		add(person{kind: "staff", staffRole: s.Role, email: s.Email, name: s.Name, active: s.Name != "Nora Vik", mfa: "none",
			seen: &seen, created: g.at(g.day(900 + rng.IntN(400)))})
	}
	nextRole := int64(6)
	for _, t := range all {
		for i := range t.customRoles {
			t.customRoles[i].id, t.customRoles[i].tenantID = nextRole, t.id
			ps.roles[roleKey(t.id, t.customRoles[i].key)] = nextRole
			nextRole++
		}
	}
	for _, t := range all {
		buildMembers(g, ps, t, add, demo)
	}
	return ps
}

func roleKey(tenantID int64, key string) string { return itoa(tenantID) + "/" + key }

func itoa(n int64) string {
	if n == 0 {
		return "0"
	}
	var b [20]byte
	i := len(b)
	for n > 0 {
		i--
		b[i] = byte('0' + n%10)
		n /= 10
	}
	return string(b[i:])
}

func buildMembers(g *gen, ps *peopleSet, t *tenantSeed, add func(person) int, demo map[string]demoAccount) {
	rng := g.rng
	end := g.today
	if t.closedAt != nil {
		end = *t.closedAt
	}
	span := end.Sub(t.created)
	if span < 48*time.Hour {
		span = 48 * time.Hour
	}
	used := map[string]int{}
	domain := t.slug + ".example"
	made := 0
	member := func(name, email string, role int64, active bool, hash string) {
		created := t.created.Add(time.Duration(rng.Float64() * float64(span) * 0.95))
		if made == 0 {
			created = t.created // whoever came first made the organisation
		} else if t.slug == "nordlys" && made <= len(demo) {
			created = t.created.AddDate(0, 0, made) // the demo users were there from the first weeks
		}
		var seen *time.Time
		if active && rng.IntN(100) < 92 {
			s := end.Add(-time.Duration(rng.IntN(60*24*60)) * time.Minute)
			if s.Before(created) {
				s = created
			}
			seen = &s
		}
		mfa := "none"
		if rng.IntN(100) < 41 {
			mfa = "totp"
		}
		add(person{kind: "member", tenantID: t.id, roleID: role, email: email, name: name, hash: hash, active: active, mfa: mfa, seen: seen, created: created})
		made++
	}
	if t.slug == "nordlys" {
		role := func(d demoAccount) int64 {
			if id, ok := ps.roles[roleKey(t.id, d.Role)]; ok {
				return id
			}
			for _, r := range systemRoles() {
				if r.Key == d.Role {
					return r.ID
				}
			}
			return 5
		}
		for _, d := range demoAccounts {
			if d.Tenant == "nordlys" {
				member(d.Name, d.Email, role(d), true, klar.HashPassword(d.Password))
				used[asciiLower(d.Name)]++
			}
		}
		member("Dag Deaktivert", "deaktivert@nordlys.example", 5, false, "")
	}
	for made < t.members {
		first, last := personName(rng)
		local := asciiLower(first) + "." + asciiLower(last)
		used[local]++
		if used[local] > 1 {
			local += itoa(int64(used[local]))
		}
		role := int64(5)
		active := rng.IntN(100) < 94
		switch r := rng.IntN(100); {
		case made == 0:
			role, active = 1, true
		case r < 2:
			role = 1
		case r < 6:
			role = 2
		case r < 22:
			role = 3
		case r < 28:
			role = 4
		}
		if made > 0 && len(t.customRoles) > 0 && rng.IntN(100) < 12 {
			role = t.customRoles[rng.IntN(len(t.customRoles))].id
		}
		member(first+" "+last, local+"@"+domain, role, active, "")
	}
}

func insertRoles(tx *sql.Tx, all []*tenantSeed) error {
	role, err := tx.Prepare(`INSERT INTO roles(id,tenant_id,key,name,description,base_role_id) VALUES(?,?,?,?,?,?)`)
	if err != nil {
		return err
	}
	defer role.Close()
	perm, err := tx.Prepare(`INSERT INTO role_permissions(role_id,permission,access) VALUES(?,?,?)`)
	if err != nil {
		return err
	}
	defer perm.Close()
	for _, t := range all {
		for _, r := range t.customRoles {
			if _, err := role.Exec(r.id, r.tenantID, r.key, r.name, r.desc, r.base); err != nil {
				return err
			}
			for _, p := range r.granted {
				if _, err := perm.Exec(r.id, p, "granted"); err != nil {
					return err
				}
			}
			for _, p := range r.denied {
				if _, err := perm.Exec(r.id, p, "denied"); err != nil {
					return err
				}
			}
		}
	}
	return nil
}

func insertPeople(tx *sql.Tx, ps *peopleSet) error {
	st, err := tx.Prepare(`INSERT INTO users(id,kind,tenant_id,staff_role,role_id,email,name,password_hash,active,mfa,last_seen_at,created_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)`)
	if err != nil {
		return err
	}
	defer st.Close()
	for _, p := range ps.all {
		active := 0
		if p.active {
			active = 1
		}
		var tid, role, staff any
		if p.kind == "member" {
			tid, role = p.tenantID, p.roleID
		} else {
			staff = p.staffRole
		}
		if _, err := st.Exec(p.id, p.kind, tid, staff, role, p.email, p.name, p.hash, active, p.mfa, nullTime(p.seen), stamp(p.created)); err != nil {
			return err
		}
	}
	return nil
}
