package main

import (
	"database/sql"
	"fmt"

	klar "github.com/davidtoska/elm-klar/klar-go"
	"github.com/davidtoska/elm-klar/klar-go/platform"
)

type demoStaffAccount struct {
	Email    string `json:"email"`
	Name     string `json:"name"`
	Password string `json:"password"`
	Role     string `json:"role"`
	Secret   string `json:"-"`
}

type demoUserAccount struct {
	Email       string `json:"email"`
	Name        string `json:"name"`
	Password    string `json:"password"`
	Tenant      string `json:"tenant"`
	Description string `json:"description"`
}

type demoInfo struct {
	Enabled bool               `json:"enabled"`
	Users   []demoUserAccount  `json:"users"`
	Staff   []demoStaffAccount `json:"staff"`
}

const (
	ownerTOTPSecret = "JBSWY3DPEHPK3PXP"
	opsTOTPSecret   = "KRSXG5CTMVRXEZLU"
)

func seedDemo(p *platform.Platform) (demoInfo, error) {
	info := demoInfo{
		Enabled: true,
		Users: []demoUserAccount{
			{
				Email:       "alice@aurora.test",
				Name:        "Alice Lind",
				Password:    "aurora-pass-123",
				Tenant:      "aurora",
				Description: "Aurora Admin & Manager (multi-tenant, ScopeAll)",
			},
			{
				Email:       "bob@aurora.test",
				Name:        "Bob Solberg",
				Password:    "aurora-pass-123",
				Tenant:      "aurora",
				Description: "Aurora Sales Rep (ScopeOwn)",
			},
			{
				Email:       "claire@bergen.test",
				Name:        "Claire Vik",
				Password:    "bergen-pass-123",
				Tenant:      "bergen",
				Description: "Bergen Admin & Manager (ScopeAll)",
			},
		},
		Staff: []demoStaffAccount{
			{
				Email:    "owner@klar.platform",
				Name:     "Ingrid Holm",
				Password: "platform-owner-1234",
				Role:     "owner",
				Secret:   ownerTOTPSecret,
			},
			{
				Email:    "ops@klar.platform",
				Name:     "Henrik Dal",
				Password: "platform-owner-1234",
				Role:     "owner",
				Secret:   opsTOTPSecret,
			},
		},
	}

	var tenantCount int
	if err := p.DB().QueryRow(`SELECT COUNT(*) FROM platform_tenants`).Scan(&tenantCount); err != nil {
		return info, err
	}
	if tenantCount > 0 {
		return info, nil
	}

	if err := p.UpsertPlan(platform.Plan{
		Key:        "starter",
		Name:       "Starter",
		Apps:       []string{"invoices"},
		Limits:     map[string]int64{"maxUsers": 5},
		PriceMinor: 99000,
		Currency:   "NOK",
	}); err != nil {
		return info, err
	}
	if err := p.UpsertPlan(platform.Plan{
		Key:        "pro",
		Name:       "Pro",
		Apps:       []string{"invoices"},
		Limits:     map[string]int64{"maxUsers": 50},
		PriceMinor: 299000,
		Currency:   "NOK",
	}); err != nil {
		return info, err
	}
	if err := p.UpsertFlag(platform.FeatureFlag{
		AppName:     "invoices",
		Key:         "auto_reminders",
		Description: "Automatic payment reminders",
		RolloutPct:  50,
		DefaultOn:   false,
	}); err != nil {
		return info, err
	}

	auroraID, err := p.CreateTenant("aurora", "Aurora Logistics AS", platform.TenantActive, "pro")
	if err != nil {
		return info, err
	}
	bergenID, err := p.CreateTenant("bergen", "Bergen Marine AS", platform.TenantActive, "pro")
	if err != nil {
		return info, err
	}
	if err := p.EnableTenantApp(auroraID, "invoices", true); err != nil {
		return info, err
	}
	if err := p.EnableTenantApp(bergenID, "invoices", true); err != nil {
		return info, err
	}

	aliceID, err := p.CreateUser("alice@aurora.test", "Alice Lind", "aurora-pass-123")
	if err != nil {
		return info, err
	}
	bobID, err := p.CreateUser("bob@aurora.test", "Bob Solberg", "aurora-pass-123")
	if err != nil {
		return info, err
	}
	claireID, err := p.CreateUser("claire@bergen.test", "Claire Vik", "bergen-pass-123")
	if err != nil {
		return info, err
	}

	for _, m := range []struct {
		tid, uid   int64
		dept, team string
	}{
		{auroraID, aliceID, "Finance", "Nordic"},
		{bergenID, aliceID, "Finance", "West"},
		{auroraID, bobID, "Sales", "East"},
		{bergenID, claireID, "Finance", "West"},
	} {
		if err := p.AddMembership(m.tid, m.uid, m.dept, m.team); err != nil {
			return info, err
		}
	}

	auroraAdminRole, err := p.CreateRole(auroraID, "*", "Tenant Admin", nil, nil, true)
	if err != nil {
		return info, err
	}
	auroraMgrRole, err := p.CreateRole(auroraID, "invoices", "Invoice Manager",
		invoicePermissions,
		map[string]platform.AccessScope{
			"invoice.read":  platform.ScopeAll,
			"invoice.write": platform.ScopeAll,
			"invoice.send":  platform.ScopeAll,
			"invoice.pay":   platform.ScopeAll,
			"invoice.void":  platform.ScopeAll,
		}, false)
	if err != nil {
		return info, err
	}
	auroraRepRole, err := p.CreateRole(auroraID, "invoices", "Sales Rep",
		[]string{"invoice.read", "invoice.write"},
		map[string]platform.AccessScope{
			"invoice.read":  platform.ScopeOwn,
			"invoice.write": platform.ScopeOwn,
		}, false)
	if err != nil {
		return info, err
	}

	bergenAdminRole, err := p.CreateRole(bergenID, "*", "Tenant Admin", nil, nil, true)
	if err != nil {
		return info, err
	}
	bergenMgrRole, err := p.CreateRole(bergenID, "invoices", "Invoice Manager",
		invoicePermissions,
		map[string]platform.AccessScope{
			"invoice.read":  platform.ScopeAll,
			"invoice.write": platform.ScopeAll,
			"invoice.send":  platform.ScopeAll,
			"invoice.pay":   platform.ScopeAll,
			"invoice.void":  platform.ScopeAll,
		}, false)
	if err != nil {
		return info, err
	}

	for _, assign := range []struct{ tid, uid, rid int64 }{
		{auroraID, aliceID, auroraAdminRole},
		{auroraID, aliceID, auroraMgrRole},
		{bergenID, aliceID, bergenMgrRole},
		{auroraID, bobID, auroraRepRole},
		{bergenID, claireID, bergenAdminRole},
		{bergenID, claireID, bergenMgrRole},
	} {
		if err := p.AssignRole(assign.tid, assign.uid, assign.rid); err != nil {
			return info, err
		}
	}

	// Two platform owners so dual-approval flows work out of the box with real TOTP 2FA.
	ownerID, err := p.CreateStaff("owner@klar.platform", "Ingrid Holm", "platform-owner-1234", "owner")
	if err != nil {
		return info, err
	}
	opsID, err := p.CreateStaff("ops@klar.platform", "Henrik Dal", "platform-owner-1234", "owner")
	if err != nil {
		return info, err
	}
	nowStr := p.Now().UTC().Format("2006-01-02T15:04:05Z")
	if _, err := p.DB().Exec(
		`UPDATE platform_staff SET totp_secret=?, totp_enabled=1, totp_last_step=-1, updated_at=? WHERE id=?`,
		ownerTOTPSecret, nowStr, ownerID,
	); err != nil {
		return info, err
	}
	if _, err := p.DB().Exec(
		`UPDATE platform_staff SET totp_secret=?, totp_enabled=1, totp_last_step=-1, updated_at=? WHERE id=?`,
		opsTOTPSecret, nowStr, opsID,
	); err != nil {
		return info, err
	}

	// Pending support consent request for Aurora so Tenant Admin -> Support shows an item right away.
	if _, err := p.DB().Exec(
		`INSERT INTO platform_support_requests(staff_id, tenant_id, reason, duration_minutes, status, created_at)
		 VALUES(?, ?, 'Verify invoice outbox delivery', 60, 'pending', ?)`,
		ownerID, auroraID, nowStr,
	); err != nil {
		return info, err
	}

	// Seed per-tenant SQLite databases.
	if err := seedInvoicesForTenant(p, auroraID, []seedInvoiceRow{
		{ownerID: aliceID, ownerName: "Alice Lind", number: "INV-2026-0001", customer: "Nordic Freight AS", notes: "Q4 pallet transport across Oslo–Trondheim.", amount: 4850000, currency: "NOK", status: "sent", dueDate: "2026-12-28"},
		{ownerID: aliceID, ownerName: "Alice Lind", number: "INV-2026-0002", customer: "Fjord Cold Storage", notes: "Refrigerated warehouse lease, December.", amount: 1920000, currency: "NOK", status: "draft", dueDate: "2026-12-30"},
		{ownerID: bobID, ownerName: "Bob Solberg", number: "INV-2026-0003", customer: "Vesterålen Timber", notes: "Coastal timber charter leg 3.", amount: 840000, currency: "NOK", status: "draft", dueDate: "2027-01-05"},
	}, 3); err != nil {
		return info, err
	}

	if err := seedInvoicesForTenant(p, bergenID, []seedInvoiceRow{
		{ownerID: claireID, ownerName: "Claire Vik", number: "INV-2026-0001", customer: "Vestland Shipping AS", notes: "Annual hull inspection & port dues.", amount: 6400000, currency: "NOK", status: "paid", dueDate: "2026-12-20"},
		{ownerID: claireID, ownerName: "Claire Vik", number: "INV-2026-0002", customer: "Sognefjord Charter", notes: "Bunkering settlement for vessel FV Nord.", amount: 1250000, currency: "NOK", status: "draft", dueDate: "2027-01-08"},
	}, 2); err != nil {
		return info, err
	}

	return info, nil
}

type seedInvoiceRow struct {
	ownerID   int64
	ownerName string
	number    string
	customer  string
	notes     string
	amount    int64
	currency  string
	status    string
	dueDate   string
}

func seedInvoicesForTenant(p *platform.Platform, tenantID int64, rows []seedInvoiceRow, counterVal int64) error {
	db, release, err := p.Pool().Acquire("invoices", tenantID)
	if err != nil {
		return err
	}
	defer release()

	if err := klar.EnsureCounters(db); err != nil {
		return err
	}
	now := p.Now().UTC().Format("2006-01-02T15:04:05Z")
	if _, err := db.Exec(
		`INSERT OR REPLACE INTO klar_counters(tenant_id, series, last_value) VALUES(0, 'INV-2026', ?)`,
		counterVal,
	); err != nil {
		return err
	}
	var existing int
	if err := db.QueryRow(`SELECT COUNT(*) FROM invoices`).Scan(&existing); err != nil {
		return err
	}
	if existing > 0 {
		return nil
	}
	for _, r := range rows {
		if _, err := db.Exec(`
			INSERT INTO invoices(version, owner_id, status, created_at, created_by, updated_at, updated_by, number, customer, notes, total_amount, total_currency, due_date)
			VALUES(1, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
			r.ownerID, r.status, now, r.ownerName, now, r.ownerName,
			r.number, r.customer, r.notes, r.amount, r.currency, r.dueDate,
		); err != nil {
			return fmt.Errorf("seed invoice %s: %w", r.number, err)
		}
	}
	return nil
}

func staffSecretForEmail(db *sql.DB, email string) string {
	var sec string
	_ = db.QueryRow(`SELECT totp_secret FROM platform_staff WHERE email=?`, email).Scan(&sec)
	return sec
}
