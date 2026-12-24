package main

import (
	"crypto/sha256"
	"database/sql"
	"fmt"
	klar "github.com/davidtoska/elm-klar/klar-go"
	"path/filepath"
	"testing"
	"time"
	"unicode/utf8"
)

func seedFresh(t *testing.T, today time.Time, size seedSize) *testServer {
	ts := serverOn(t, filepath.Join(t.TempDir(), "fresh.sqlite"), testConfig(true))
	if err := seedDemo(ts.store, today, size); err != nil {
		t.Fatal(err)
	}
	return ts
}

// checksum hashes every row of a table, ordered by its natural key, without the ids that
// differ between runs of the same seed.
func (ts *testServer) checksum(query string) string {
	rows, err := ts.store.db.Query(query)
	if err != nil {
		ts.t.Fatal(err)
	}
	defer rows.Close()
	cols, _ := rows.Columns()
	h := sha256.New()
	for rows.Next() {
		vals := make([]any, len(cols))
		ptrs := make([]any, len(cols))
		for i := range vals {
			ptrs[i] = &vals[i]
		}
		if err := rows.Scan(ptrs...); err != nil {
			ts.t.Fatal(err)
		}
		fmt.Fprintln(h, vals...)
	}
	return fmt.Sprintf("%x", h.Sum(nil))
}

const (
	tenantRows = `SELECT * FROM tenants ORDER BY slug`
	userRows   = `SELECT kind,tenant_id,staff_role,role_id,email,name,active,mfa,last_seen_at,created_at FROM users ORDER BY email`
)

func TestMigrateFreshAndAgain(t *testing.T) {
	path := filepath.Join(t.TempDir(), "m.sqlite")
	s1, err := newServer(path, testConfig(false))
	if err != nil {
		t.Fatal(err)
	}
	var last, rows int
	if err := s1.store.db.QueryRow(`SELECT MAX(version), COUNT(*) FROM schema_migrations`).Scan(&last, &rows); err != nil {
		t.Fatal(err)
	}
	want := migrations[len(migrations)-1].Version
	if last != want || rows != len(migrations) {
		t.Fatalf("fresh database at version %d with %d rows, want %d and %d", last, rows, want, len(migrations))
	}
	var applied string
	_ = s1.store.db.QueryRow(`SELECT applied_at FROM schema_migrations WHERE version=1`).Scan(&applied)
	_ = s1.app.Close()
	s2, err := newServer(path, testConfig(false))
	if err != nil {
		t.Fatal(err)
	}
	defer s2.app.Close()
	var again string
	if err := s2.store.db.QueryRow(`SELECT applied_at FROM schema_migrations WHERE version=1`).Scan(&again); err != nil || again != applied {
		t.Fatalf("opening again changed the migration row: %v %q %q", err, applied, again)
	}
	if n := (&testServer{t: t, store: s2.store}).count("schema_migrations"); n != rows {
		t.Fatalf("opening again added migrations: %d", n)
	}
}

// The migration that moves sessions, idempotency keys and the audit trail to klar-go loses no
// audit row and keeps what klar has no column for.
func TestKlarTablesMigrationKeepsRows(t *testing.T) {
	path := filepath.Join(t.TempDir(), "old.sqlite")
	old, err := klar.Open(klar.Config[*User]{Name: "console", Database: path, Migrations: migrations[:3], LoadUser: loadUser, Credentials: credentials,
		Session: func(*klar.Ctx[*User]) (any, error) { return nil, nil }})
	if err != nil {
		t.Fatal(err)
	}
	for _, q := range []string{
		`INSERT INTO users(id,kind,staff_role,email,name,created_at) VALUES(1,'staff','admin','a@x.example','A','2026-12-13T00:00:00Z')`,
		`INSERT INTO audit_log(id,at,user_id,user_name,action,entity,entity_id,summary,detail,tenant_id,actor_kind,ip,user_agent,on_behalf_of_id,on_behalf_of_name)
VALUES(7,'2026-12-13T09:00:00Z',1,'A','tenant.update','tenant',NULL,'s','',NULL,'staff','1.2.3.4','ua',NULL,'')`,
		`INSERT INTO sessions(token_hash,user_id,created_at,expires_at,last_seen_at,ip,user_agent) VALUES('h',1,'2026-12-13T09:00:00Z','2026-12-14T09:00:00Z','2026-12-13T09:30:00Z','5.6.7.8','ua2')`,
	} {
		if _, err := old.DB().Exec(q); err != nil {
			t.Fatal(err)
		}
	}
	_ = old.Close()
	ts := serverOn(t, path, testConfig(false))
	var ip, kind, detail string
	if err := ts.store.db.QueryRow(`SELECT ip,actor_kind,detail FROM audit_full WHERE id=7`).Scan(&ip, &kind, &detail); err != nil || ip != "1.2.3.4" || kind != "staff" || detail != "{}" {
		t.Errorf("audit row 7: %v %q %q %q", err, ip, kind, detail)
	}
	if n := ts.one(`SELECT COUNT(*) FROM klar_sessions s JOIN session_info i ON i.token_hash=s.token_hash WHERE s.token_hash='h' AND i.ip='5.6.7.8'`); n != 1 {
		t.Errorf("session kept: %d", n)
	}
	for _, gone := range []string{"audit_log", "sessions", "idempotency"} {
		if n := ts.one(`SELECT COUNT(*) FROM sqlite_master WHERE name=?`, gone); n != 0 {
			t.Errorf("%s still exists", gone)
		}
	}
}

func TestSeedDeterministic(t *testing.T) {
	a, b := seedFresh(t, testToday, smallSeed), seedFresh(t, testToday, smallSeed)
	sameSnapshot(t, a.snapshot(), b.snapshot(), "two seeds")
	for _, q := range []string{tenantRows, userRows} {
		if a.checksum(q) != b.checksum(q) {
			t.Errorf("two seeds differ: %s", q)
		}
	}
	other := seedFresh(t, testToday.AddDate(0, 0, 1), smallSeed)
	if other.checksum(tenantRows) == a.checksum(tenantRows) {
		t.Error("a different day gave the same tenants")
	}
}

func TestSeedAreasAreIndependent(t *testing.T) {
	whole := seedFresh(t, testToday, smallSeed)
	staged := serverOn(t, filepath.Join(t.TempDir(), "staged.sqlite"), testConfig(true))
	if err := seedReference(staged.store, testToday); err != nil {
		t.Fatal(err)
	}
	if err := seedCore(staged.store, testToday, smallSeed); err != nil {
		t.Fatal(err)
	}
	if err := seedDemo(staged.store, testToday, smallSeed); err != nil { // opened by the full binary
		t.Fatal(err)
	}
	for _, table := range whole.tables() {
		if whole.count(table) != staged.count(table) {
			t.Errorf("%s: %d rows in one go, %d staged", table, whole.count(table), staged.count(table))
		}
	}
	for _, q := range []string{tenantRows, userRows, `SELECT * FROM plan_prices ORDER BY plan_id,version,currency`,
		`SELECT * FROM role_permissions ORDER BY role_id,permission`, `SELECT tenant_id,email,status,created_at FROM invitations ORDER BY tenant_id,email`} {
		if whole.checksum(q) != staged.checksum(q) {
			t.Errorf("staged seed differs: %s", q)
		}
	}
}

func TestSeedAnchors(t *testing.T) {
	ts := newTestServer(t)
	type row struct {
		slug, name, plan, status, country, currency string
		members                                     int
	}
	want := []row{
		{"nordlys", "Nordlys Energi AS", "growth", "active", "NO", "NOK", 86},
		{"vestkyst", "Vestkyst Logistikk AS", "scale", "active", "NO", "NOK", 40},
		{"big-org", "Hafslund Kraftnett AS", "enterprise", "active", "NO", "NOK", 210},
		{"dunning-demo", "Dunning Demo AS", "growth", "suspended", "NO", "NOK", -1},
		{"trial-ending", "Fjell & Fjord Reiser AS", "starter", "trial", "NO", "NOK", -1},
		{"closed-org", "Gamle Sagbruk AS", "starter", "cancelled", "NO", "NOK", -1},
		{"over-cap", "Kvikk Kode AS", "free", "active", "NO", "NOK", -1},
	}
	for _, w := range want {
		var r row
		err := ts.store.db.QueryRow(`SELECT slug,name,plan_key,status,country,currency,(SELECT COUNT(*) FROM users WHERE tenant_id=t.id AND kind='member') FROM tenants t WHERE slug=?`, w.slug).
			Scan(&r.slug, &r.name, &r.plan, &r.status, &r.country, &r.currency, &r.members)
		if err != nil {
			t.Fatalf("%s: %v", w.slug, err)
		}
		if w.members == -1 {
			w.members = r.members
			if r.members < 1 {
				t.Errorf("%s has no members", w.slug)
			}
		}
		if r != w {
			t.Errorf("anchor %s: got %+v, want %+v", w.slug, r, w)
		}
	}
	nordlys := ts.tenantID("nordlys")
	if nordlys == 2 || ts.tenantID("vestkyst") != 2 {
		t.Errorf("Nordlys must not be tenant 2 and Vestkyst must be: %d", nordlys)
	}
	roleOf := func(email string) (int64, string, int64) {
		var id, base sql.NullInt64
		var name string
		if err := ts.store.db.QueryRow(`SELECT r.id,r.name,r.base_role_id FROM users u JOIN roles r ON r.id=u.role_id WHERE u.email=?`, email).Scan(&id, &name, &base); err != nil {
			t.Fatalf("%s: %v", email, err)
		}
		return id.Int64, name, base.Int64
	}
	if id, name, _ := roleOf("kari@nordlys.example"); id != 1 || name != "Owner" {
		t.Errorf("Kari is %d %s", id, name)
	}
	if _, name, base := roleOf("ola@nordlys.example"); name != "Integrations" || base != 3 {
		t.Errorf("Ola is %s on base %d", name, base)
	}
	if id, _, _ := roleOf("emma@nordlys.example"); id != 5 {
		t.Errorf("Emma has role %d", id)
	}
	if ts.one(`SELECT active FROM users WHERE email='deaktivert@nordlys.example'`) != 0 {
		t.Error("deaktivert@nordlys.example is active")
	}
	if n := ts.one(`SELECT COUNT(*) FROM roles WHERE tenant_id=?`, nordlys); n != 4 {
		t.Errorf("Nordlys has %d custom roles, want 4", n)
	}
	if n := ts.one(`SELECT COUNT(*) FROM role_permissions rp JOIN roles r ON r.id=rp.role_id WHERE r.tenant_id=? AND r.key='integrations' AND permission='webhook.secret' AND access='denied'`, nordlys); n != 1 {
		t.Error("Integrations does not deny webhook.secret")
	}
	if p, e := ts.one(`SELECT COUNT(*) FROM invitations WHERE tenant_id=? AND status='pending'`, nordlys), ts.one(`SELECT COUNT(*) FROM invitations WHERE tenant_id=? AND status='expired'`, nordlys); p != 9 || e != 2 {
		t.Errorf("Nordlys invitations: %d pending, %d expired", p, e)
	}
	var support, trialEnds, closed string
	_ = ts.store.db.QueryRow(`SELECT support_access_until FROM tenants WHERE slug='nordlys'`).Scan(&support)
	_ = ts.store.db.QueryRow(`SELECT trial_ends_at FROM tenants WHERE slug='trial-ending'`).Scan(&trialEnds)
	_ = ts.store.db.QueryRow(`SELECT closed_at FROM tenants WHERE slug='closed-org'`).Scan(&closed)
	if support != "9999-12-31T00:00:00Z" || trialEnds[:10] != "2026-12-15" || closed[:10] != "2026-12-03" {
		t.Errorf("anchor dates: %s %s %s", support, trialEnds, closed)
	}
	if c := ts.one(`SELECT COUNT(*) FROM tenants WHERE slug='dunning-demo' AND suspended_cause='dunning' AND suspended_by_name='System'`); c != 1 {
		t.Error("Dunning Demo AS is not suspended by dunning")
	}
	for table, n := range map[string]int{"tenants": 80, "plans": 5, "plan_prices": 36, "plan_limits": 15, "fx_rates": 125} {
		if got := ts.count(table); got != n {
			t.Errorf("%s: %d rows, want %d", table, got, n)
		}
	}
	if n := ts.one(`SELECT COUNT(*) FROM roles WHERE tenant_id IS NULL`); n != 5 {
		t.Errorf("%d system roles, want 5", n)
	}
	if n := ts.one(`SELECT COUNT(*) FROM users WHERE kind='staff'`); n != 12 {
		t.Errorf("%d staff users, want 12", n)
	}
	if n := ts.one(`SELECT COUNT(*) FROM users WHERE kind='member'`); n != 500 {
		t.Errorf("%d members, want 500", n)
	}
	for _, d := range demoAccounts {
		if n := ts.one(`SELECT COUNT(*) FROM klar_sessions s JOIN users u ON u.id=s.user_id WHERE u.email=?`, d.Email); n < 3 {
			t.Errorf("%s has %d seeded sessions", d.Email, n)
		}
		if ts.one(`SELECT LENGTH(password_hash) FROM users WHERE email=?`, d.Email) == 0 {
			t.Errorf("%s has no password", d.Email)
		}
	}
	if n := ts.one(`SELECT COUNT(*) FROM users WHERE password_hash<>''`); n != 8 {
		t.Errorf("%d users have a password, want only the 8 demo users", n)
	}
	for _, col := range []string{"status", "plan_key"} {
		rows, err := ts.store.db.Query(`SELECT ` + col + `, COUNT(*) FROM tenants GROUP BY 1`)
		if err != nil {
			t.Fatal(err)
		}
		seen := 0
		for rows.Next() {
			var k string
			var n int
			_ = rows.Scan(&k, &n)
			seen++
			if n < 2 {
				t.Errorf("%s %s has %d tenants, want at least 2", col, k, n)
			}
		}
		_ = rows.Close()
		if seen != 5 {
			t.Errorf("%s has %d values, want 5", col, seen)
		}
	}
	for _, st := range []string{"pending", "accepted", "expired", "revoked"} {
		if n := ts.one(`SELECT COUNT(*) FROM invitations WHERE status=?`, st); n < 2 {
			t.Errorf("%d %s invitations", n, st)
		}
	}
	if n := ts.one(`SELECT COUNT(DISTINCT role_id) FROM users WHERE kind='member'`); n < 5 {
		t.Errorf("members use only %d roles", n)
	}
}

func TestSeedEdgeCases(t *testing.T) {
	ts := newTestServer(t)
	name := func(slug string) string {
		var n string
		if err := ts.store.db.QueryRow(`SELECT name FROM tenants WHERE slug=?`, slug).Scan(&n); err != nil {
			t.Fatalf("%s: %v", slug, err)
		}
		return n
	}
	if n := name("long-name"); utf8.RuneCountInString(n) != 120 {
		t.Errorf("long-name has %d characters", utf8.RuneCountInString(n))
	}
	if name("blabaroy-sjomat") != "Blåbærøy Sjømat AS" || name("oneill-sonner") != "O'Neill & Sønner AS" || name("sum-consulting") != "=SUM Consulting" {
		t.Error("an edge-case name is wrong")
	}
	var vat, address, postal, city, industry, tags, billing, org string
	if err := ts.store.db.QueryRow(`SELECT org_number,vat_id,address_line,postal_code,city,industry,tags,billing_email FROM tenants WHERE slug='minimal-org'`).
		Scan(&org, &vat, &address, &postal, &city, &industry, &tags, &billing); err != nil {
		t.Fatal(err)
	}
	if vat+address+postal+city+industry+tags+billing != "" || !validOrgNumber(org) {
		t.Errorf("Minimal Org has optional data: %q", vat+address+postal+city+industry+tags+billing)
	}
	if n := ts.one(`SELECT COUNT(*) FROM users WHERE active=0 AND kind='member'`); n < 2 {
		t.Errorf("%d deactivated members", n)
	}
	if n := ts.one(`SELECT COUNT(*) FROM users WHERE tenant_id=?`, ts.tenantID("big-org")); n <= 200 {
		t.Errorf("big-org has %d members, want 200+", n)
	}
	if n := ts.one(`SELECT COUNT(*) FROM tenants WHERE country<>'NO' AND vat_id<>''`); n == 0 {
		t.Error("no foreign tenant has a VAT id")
	}
	if n := ts.one(`SELECT COUNT(*) FROM tenants WHERE country<>'NO' AND vat_id=''`); n == 0 {
		t.Error("every foreign tenant has a VAT id")
	}
	if n := ts.one(`SELECT COUNT(*) FROM tenants WHERE address_line=''`); n != 1 {
		t.Errorf("%d tenants without an address, want only Minimal Org", n)
	}
}

func TestSeedOrgNumbersValid(t *testing.T) {
	ts := newTestServer(t)
	rows, err := ts.store.db.Query(`SELECT slug, org_number FROM tenants WHERE country='NO'`)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	n := 0
	for rows.Next() {
		var slug, org string
		_ = rows.Scan(&slug, &org)
		n++
		if !validOrgNumber(org) {
			t.Errorf("%s: %q is not a valid organisation number", slug, org)
		}
	}
	if n < 40 {
		t.Errorf("only %d Norwegian tenants", n)
	}
	for _, bad := range []string{"", "12345678", "923456780", "92345678a", "1234567890"} {
		if validOrgNumber(bad) {
			t.Errorf("%q passed the check", bad)
		}
	}
	if !validOrgNumber("923456783") || !validOrgNumber("974760673") {
		t.Error("a known good number failed the check")
	}
}

func TestApplySubscriptionMatchesSeed(t *testing.T) {
	ts := newTestServer(t)
	rows, err := ts.store.db.Query(`SELECT id, mrr_nok_minor FROM tenants`)
	if err != nil {
		t.Fatal(err)
	}
	was := map[int64]int64{}
	for rows.Next() {
		var id, mrr int64
		_ = rows.Scan(&id, &mrr)
		was[id] = mrr
	}
	_ = rows.Close()
	paid := 0
	for id, mrr := range was {
		if err := applySubscription(ts.store.db, id, testNow); err != nil {
			t.Fatal(err)
		}
		if got := ts.one(`SELECT mrr_nok_minor FROM tenants WHERE id=?`, id); got != mrr {
			t.Errorf("tenant %d: seed %d, applySubscription %d", id, mrr, got)
		}
		if mrr > 0 {
			paid++
		}
	}
	if paid < 20 {
		t.Errorf("only %d tenants have MRR", paid)
	}
}

func TestSeedFullShape(t *testing.T) {
	if testing.Short() {
		t.Skip("the full seed runs only for the orchestrator")
	}
	ts := seedFresh(t, testToday, fullSeed)
	for table, n := range map[string]int{"tenants": 1200, "plan_prices": 36, "fx_rates": 125} {
		if got := ts.count(table); got != n {
			t.Errorf("%s: %d, want %d", table, got, n)
		}
	}
	if n := ts.one(`SELECT COUNT(*) FROM users WHERE kind='member'`); n != 36000 {
		t.Errorf("%d members", n)
	}
}

func TestSeedTime(t *testing.T) {
	smallSeedFile(t)
	t.Logf("small seed took %s", seedElapsed)
	if seedElapsed > 3*time.Second {
		t.Errorf("small seed took %s, the budget is 1 s on an idle machine", seedElapsed)
	}
}

// Every state of a tenant, with and without an overdue invoice, gives a state the table accepts.
func TestSubscriptionStatusOfSeededTenants(t *testing.T) {
	for _, c := range []struct{ tenant, paid, overdue string }{
		{"trial", "trialing", "trialing"}, {"active", "active", "pastDue"}, {"suspended", "suspended", "suspended"},
		{"cancelled", "cancelled", "cancelled"}, {"pendingDeletion", "cancelled", "cancelled"},
	} {
		if got := subscriptionStatus(c.tenant, false); got != c.paid {
			t.Errorf("%s: %q, want %q", c.tenant, got, c.paid)
		}
		if got := subscriptionStatus(c.tenant, true); got != c.overdue {
			t.Errorf("%s with an overdue invoice: %q, want %q", c.tenant, got, c.overdue)
		}
	}
}
