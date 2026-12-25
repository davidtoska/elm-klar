package main

import (
	"database/sql"
	"regexp"
	"strings"
	"time"
)

var (
	tenantStatuses = []string{"trial", "active", "suspended", "cancelled", "pendingDeletion"}
	planKeys       = []string{"free", "starter", "growth", "scale", "enterprise"}
	countryCodes   = []string{"NO", "SE", "DK", "DE", "GB", "US", "NL", "FI"}
	tagPattern     = regexp.MustCompile(`^[a-z0-9-]{1,30}$`)
)

const planRankSQL = `CASE t.plan_key WHEN 'free' THEN 0 WHEN 'starter' THEN 1 WHEN 'growth' THEN 2 WHEN 'scale' THEN 3 WHEN 'enterprise' THEN 4 ELSE 5 END`

// tagList turns the stored ",beta,partner," into a list.
func tagList(stored string) []string {
	out := []string{}
	for _, t := range strings.Split(stored, ",") {
		if t != "" {
			out = append(out, t)
		}
	}
	return out
}

func nullMoment(v sql.NullString) *int64 {
	if !v.Valid {
		return nil
	}
	return moment(v.String)
}

// tenantItem is one row of the tenants list.
type tenantItem struct {
	ID             int64    `json:"id"`
	Slug           string   `json:"slug"`
	Name           string   `json:"name"`
	Country        string   `json:"country"`
	Region         string   `json:"region"`
	Industry       string   `json:"industry"`
	Status         string   `json:"status"`
	PlanKey        string   `json:"planKey"`
	Currency       string   `json:"currency"`
	Seats          int      `json:"seats"`
	MrrNokMinor    int64    `json:"mrrNokMinor"`
	Tags           []string `json:"tags"`
	CreatedAt      *int64   `json:"createdAt"`
	LastActivityAt *int64   `json:"lastActivityAt"`
	TrialEndsAt    *int64   `json:"trialEndsAt"`
}

// tenantList builds the tenants list from the request's query: the list, its CSV export and
// the bulk target (bulkTarget) share it, so the three always match the same rows.
func tenantList(c *Ctx) *listSpec {
	l := newList(c, `t.id,t.slug,t.name,t.country,t.region,t.industry,t.status,t.plan_key,t.currency,t.seats,t.mrr_nok_minor,t.tags,t.created_at,t.last_activity_at,t.trial_ends_at`,
		`tenants t`, `t.id`, map[string]string{
			"name": `t.name COLLATE NOCASE`, "status": `t.status`, "plan": planRankSQL, "seats": `t.seats`,
			"mrr": `t.mrr_nok_minor`, "created": `t.created_at`, "lastActivity": `t.last_activity_at`,
		}, "name", "asc")
	l.Search(c.Param("q"), "t.name", "t.slug", "t.org_number")
	l.enum("status", "t.status", tenantStatuses)
	l.enum("plan", "t.plan_key", planKeys)
	l.enum("country", "t.country", countryCodes)
	l.enum("region", "t.region", []string{"eu", "us"})
	l.in("t.industry", l.values("industry"))
	for _, tag := range l.values("tag") {
		if !tagPattern.MatchString(tag) {
			l.bad("tag")
			break
		}
		l.Where(`t.tags LIKE ?`, "%,"+tag+",%")
	}
	l.intFilter("mrrMin", "t.mrr_nok_minor", ">=")
	l.intFilter("mrrMax", "t.mrr_nok_minor", "<=")
	l.dateFilter("t.created_at")
	return l
}

// listTenants: GET /api/tenants (platform, tenant.read).
func listTenants(c *Ctx) (any, error) {
	page, err := c.page(tenantList(c), func(rows *sql.Rows) (any, error) {
		var t tenantItem
		var tags, created, active string
		var trial sql.NullString
		if err := rows.Scan(&t.ID, &t.Slug, &t.Name, &t.Country, &t.Region, &t.Industry, &t.Status, &t.PlanKey, &t.Currency,
			&t.Seats, &t.MrrNokMinor, &tags, &created, &active, &trial); err != nil {
			return nil, err
		}
		t.Tags, t.CreatedAt, t.LastActivityAt, t.TrialEndsAt = tagList(tags), moment(created), moment(active), nullMoment(trial)
		return t, nil
	})
	if err != nil {
		return nil, err
	}
	return page, nil
}

// getTenant: GET /api/tenants/{tenant}. A member of a closed tenant gets only the closure facts.
func getTenant(c *Ctx) (any, error) {
	var name, slug, org, vat, country, addr, postal, city, region, industry, status, plan, currency, tags, billing, zone string
	var theme, support, trial, suspendedAt, cause, closedAt, deleteAfter sql.NullString
	var reason, by, created, active string
	var seats, extensions, version int
	var mrr, credit int64
	err := c.DB.QueryRow(`SELECT name,slug,org_number,vat_id,country,address_line,postal_code,city,region,industry,status,plan_key,currency,seats,mrr_nok_minor,tags,billing_email,timezone,theme,support_access_until,credit_balance_minor,created_at,last_activity_at,trial_ends_at,trial_extensions,suspended_at,suspended_cause,suspended_reason,suspended_by_name,closed_at,delete_after,version FROM tenants WHERE id=?`, c.Tenant()).
		Scan(&name, &slug, &org, &vat, &country, &addr, &postal, &city, &region, &industry, &status, &plan, &currency, &seats, &mrr, &tags, &billing, &zone,
			&theme, &support, &credit, &created, &active, &trial, &extensions, &suspendedAt, &cause, &reason, &by, &closedAt, &deleteAfter, &version)
	if err != nil {
		return nil, err
	}
	if c.User.Kind == "member" && c.User.closedTenant() {
		return map[string]any{"id": c.Tenant(), "name": name, "status": status, "closedAt": nullMoment(closedAt), "deleteAfter": nullText(deleteAfter)}, nil
	}
	var members, activeMembers, pending int
	if err := c.DB.QueryRow(`SELECT COUNT(*), COALESCE(SUM(active),0) FROM users WHERE tenant_id=? AND kind='member'`, c.Tenant()).Scan(&members, &activeMembers); err != nil {
		return nil, err
	}
	if err := c.DB.QueryRow(`SELECT COUNT(*) FROM invitations WHERE tenant_id=? AND status='pending'`, c.Tenant()).Scan(&pending); err != nil {
		return nil, err
	}
	var openInvoices int
	if err := c.DB.QueryRow(`SELECT COUNT(*) FROM invoices WHERE tenant_id=? AND kind='invoice' AND status IN ('open','uncollectible')`, c.Tenant()).Scan(&openInvoices); err != nil {
		return nil, err
	}
	var requests7d int
	if c.User.Can("apikey.read") {
		var err error
		if requests7d, err = c.requestsLast7Days(c.Tenant()); err != nil {
			return nil, err
		}
	}
	trail, err := tenantTrail(c.DB, c.Tenant())
	if err != nil {
		return nil, err
	}
	perms := []string{}
	for _, p := range allTenantPermissions() {
		if c.User.Can(p) {
			perms = append(perms, p)
		}
	}
	// The first active Owner, for "View as the Owner" on the overview (S8); null without one.
	var owner any
	var ownerID int64
	var ownerName string
	switch err := c.DB.QueryRow(`SELECT id,name FROM users WHERE tenant_id=? AND kind='member' AND active=1 AND role_id=1 ORDER BY id LIMIT 1`, c.Tenant()).Scan(&ownerID, &ownerName); err {
	case nil:
		owner = map[string]any{"id": ownerID, "name": ownerName}
	case sql.ErrNoRows:
	default:
		return nil, err
	}
	return map[string]any{
		"owner": owner,
		"id":    c.Tenant(), "slug": slug, "name": name, "orgNumber": org, "vatId": vat, "country": country,
		"addressLine": addr, "postalCode": postal, "city": city, "region": region, "industry": industry,
		"status": status, "planKey": plan, "currency": currency, "seats": seats, "mrrNokMinor": mrr,
		"tags": tagList(tags), "billingEmail": billing, "timezone": zone, "theme": nullText(theme),
		"supportAccessUntilAt": nullMoment(support), "supportOpen": supportOpen(support, c.Now()), "creditBalanceMinor": credit,
		"createdAt": moment(created), "lastActivityAt": moment(active), "trialEndsAt": nullMoment(trial),
		"trialExtensions": extensions, "suspendedAt": nullMoment(suspendedAt), "suspendedCause": nullText(cause),
		"suspendedReason": reason, "suspendedByName": by, "closedAt": nullMoment(closedAt), "deleteAfter": nullText(deleteAfter),
		"version":     version,
		"counts":      map[string]int{"members": members, "activeMembers": activeMembers, "pendingInvitations": pending, "requests7d": requests7d, "openInvoices": openInvoices},
		"permissions": perms,
		"trail":       trail,
	}, nil
}

func nullText(v sql.NullString) any {
	if !v.Valid {
		return nil
	}
	return v.String
}

// mrrNokMinor is the monthly recurring revenue of one tenant in NOK minor units: the plan's
// monthly price plus seats times the seat price, converted with the month's rate (num/den),
// half away from zero. Only an active tenant counts.
func mrrNokMinor(status string, monthlyMinor, seatMinor int64, seats int, num, den int64) int64 {
	if status != "active" || den == 0 {
		return 0
	}
	minor := monthlyMinor + seatMinor*int64(seats)
	return (minor*num + den/2) / den
}

// applySubscription rewrites the list copies (plan_key, seats, mrr_nok_minor) of a tenant.
// Every write that changes a plan, seats, interval or price calls it. Until S19 it reads the
// tenant's own plan_key and seats and the plan's monthly price.
func applySubscription(db DB, tenantID int64, now time.Time) error {
	var status, plan, currency string
	var seats int
	if err := db.QueryRow(`SELECT status,plan_key,currency,seats FROM tenants WHERE id=?`, tenantID).Scan(&status, &plan, &currency, &seats); err != nil {
		return err
	}
	var subPlan, interval string
	var subSeats, version int
	var custom sql.NullInt64
	var planID int64
	err := db.QueryRow(`SELECT p.key,p.id,s.interval,s.seats,s.price_version,s.custom_price_minor FROM subscriptions s JOIN plans p ON p.id=s.plan_id WHERE s.tenant_id=?`, tenantID).
		Scan(&subPlan, &planID, &interval, &subSeats, &version, &custom)
	if err == nil {
		return applyFromSubscription(db, tenantID, status, subPlan, planID, interval, subSeats, version, custom, currency, now)
	}
	if err != sql.ErrNoRows {
		return err
	}
	var monthly, seat int64
	err = db.QueryRow(`SELECT pp.monthly_minor, pp.seat_minor FROM plan_prices pp JOIN plans p ON p.id=pp.plan_id
WHERE p.key=? AND pp.currency=? AND pp.effective_from<=? ORDER BY pp.version DESC LIMIT 1`, plan, currency, now.UTC().Format("2006-01-02")).Scan(&monthly, &seat)
	if err != nil {
		return err
	}
	num, den := int64(1), int64(1)
	if currency != "NOK" {
		err := db.QueryRow(`SELECT nok_num,nok_den FROM fx_rates WHERE currency=? AND month<=? ORDER BY month DESC LIMIT 1`, currency, now.UTC().Format("2006-01")).Scan(&num, &den)
		if err != nil {
			return err
		}
	}
	_, err = db.Exec(`UPDATE tenants SET mrr_nok_minor=? WHERE id=?`, mrrNokMinor(status, monthly, seat, seats, num, den), tenantID)
	return err
}
