package main

import (
	"database/sql"
	"fmt"
	"math"
	"math/rand/v2"
	"strings"
	"time"
)

// tenantSeed is a tenant before it is written; the members, the seats and the MRR are
// filled in by seedCore once the members are known.
type tenantSeed struct {
	id                                         int64
	slug, name, org, vat, country, address     string
	postal, city, region, industry, status     string
	plan, currency, tags, billing, zone, theme string
	support                                    string
	seats, members                             int
	created, activity                          time.Time
	trialEnds, suspendedAt, closedAt           *time.Time
	cause, reason, by, deleteAfter             string
	mrr                                        int64
	minimal                                    bool
	customRoles                                []roleSeed
}

type gen struct {
	rng   *rand.Rand
	today time.Time
	names map[string]bool
	slugs map[string]bool
	orgs  map[string]bool
}

func (g *gen) day(back int) time.Time { return g.today.AddDate(0, 0, -back) }

// at puts a time of day on a date, deterministic from the stream. The seed's day has only begun, so
// nothing has happened later than its start: a time on that day falls on the day before.
func (g *gen) at(d time.Time) time.Time {
	at := d.Add(time.Duration(7*60+g.rng.IntN(11*60)) * time.Minute)
	if at.After(g.today) {
		at = at.AddDate(0, 0, -1)
	}
	return notAfter(at, g.today)
}

// notAfter is the moment itself, or the limit when it lies later.
func notAfter(at, limit time.Time) time.Time {
	if at.After(limit) {
		return limit
	}
	return at
}

func digits(rng *rand.Rand, n int) string {
	var b strings.Builder
	for i := 0; i < n; i++ {
		b.WriteByte(byte('0' + rng.IntN(10)))
	}
	return b.String()
}

// validOrgNumber is the mod 11 check of a Norwegian organisation number (weights 3 2 7 6 5 4 3 2).
func validOrgNumber(s string) bool {
	if len(s) != 9 {
		return false
	}
	w := []int{3, 2, 7, 6, 5, 4, 3, 2}
	sum := 0
	for i := 0; i < 8; i++ {
		if s[i] < '0' || s[i] > '9' {
			return false
		}
		sum += int(s[i]-'0') * w[i]
	}
	check := 11 - sum%11
	if check == 11 {
		check = 0
	}
	return check != 10 && s[8] >= '0' && s[8] <= '9' && int(s[8]-'0') == check
}

func (g *gen) orgNumber() string {
	for {
		head := fmt.Sprintf("%d%s", 8+g.rng.IntN(2), digits(g.rng, 7))
		w := []int{3, 2, 7, 6, 5, 4, 3, 2}
		sum := 0
		for i := 0; i < 8; i++ {
			sum += int(head[i]-'0') * w[i]
		}
		check := 11 - sum%11
		if check == 11 {
			check = 0
		}
		if check == 10 {
			continue
		}
		n := head + fmt.Sprint(check)
		if !g.orgs[n] {
			g.orgs[n] = true
			return n
		}
	}
}

func (g *gen) vatID(country string) string {
	switch country {
	case "SE":
		return "SE" + digits(g.rng, 12)
	case "DK":
		return "DK" + digits(g.rng, 8)
	case "FI":
		return "FI" + digits(g.rng, 8)
	case "DE":
		return "DE" + digits(g.rng, 9)
	case "NL":
		return "NL" + digits(g.rng, 9) + "B" + digits(g.rng, 2)
	case "GB":
		return "GB" + digits(g.rng, 9)
	}
	return ""
}

func (g *gen) companyName(country string) string {
	for i := 0; ; i++ {
		name := companyPrefixes[g.rng.IntN(len(companyPrefixes))] + " " + companyCores[g.rng.IntN(len(companyCores))] +
			companyEndings[g.rng.IntN(len(companyEndings))] + " " + legalForm[country]
		if i > 50 {
			name = fmt.Sprintf("%s %d", name, i)
		}
		if !g.names[name] && !g.slugs[slugOf(name)] {
			return name
		}
	}
}

func weighted(rng *rand.Rand, keys []string, weights []int) string {
	total := 0
	for _, w := range weights {
		total += w
	}
	n := rng.IntN(total)
	for i, w := range weights {
		if n < w {
			return keys[i]
		}
		n -= w
	}
	return keys[len(keys)-1]
}

// complete fills what every tenant has: country facts, address, ids, billing address.
func (g *gen) complete(t *tenantSeed) {
	if t.country == "" {
		t.country = weighted(g.rng, countryCodes, []int{62, 11, 8, 7, 5, 3, 2, 2})
	}
	if t.name == "" {
		t.name = g.companyName(t.country)
	}
	if t.slug == "" {
		t.slug = slugOf(t.name)
		if len(t.slug) > 40 {
			t.slug = strings.TrimRight(t.slug[:40], "-")
		}
	}
	g.names[t.name], g.slugs[t.slug] = true, true
	t.region = "eu"
	if t.country == "US" {
		t.region = "us"
	}
	t.currency, t.zone = currencyByCountry[t.country], zoneByCountry[t.country]
	if t.country == "NO" && t.org == "" {
		t.org = g.orgNumber()
	} else if t.org != "" {
		g.orgs[t.org] = true
	}
	if t.minimal {
		return
	}
	if t.vat == "" && t.country != "NO" && g.rng.IntN(100) < 80 {
		t.vat = g.vatID(t.country)
	}
	cities := citiesByCountry[t.country]
	t.city = cities[g.rng.IntN(len(cities))]
	t.address = fmt.Sprintf("%s %d", streets[g.rng.IntN(len(streets))], 1+g.rng.IntN(120))
	t.postal = digits(g.rng, 4)
	if t.industry == "" {
		t.industry = industries[g.rng.IntN(len(industries))]
	}
	t.billing = "billing@" + t.slug + ".example"
}

// anchorTenants are the twelve named records of section 3, ids 1 to 12.
func (g *gen) anchorTenants(size seedSize) []*tenantSeed {
	long := strings.Repeat("Skandinavisk Selskap for Integrert Dokumentflyt og Hendelsesstyring ", 3)[:117]
	long = strings.TrimRight(long, " ")
	for len(long) < 117 {
		long += "x"
	}
	closed := g.at(g.day(10))
	trialEnd := g.day(-2)
	suspended := g.at(g.day(9))
	list := []*tenantSeed{
		{slug: "nordlys", name: "Nordlys Energi AS", country: "NO", plan: "growth", status: "active", members: 86, industry: "Energy", support: "9999-12-31T00:00:00Z", tags: ",partner,"},
		{slug: "vestkyst", name: "Vestkyst Logistikk AS", country: "NO", plan: "scale", status: "active", members: 40, industry: "Logistics"},
		{slug: "big-org", name: "Hafslund Kraftnett AS", country: "NO", plan: "enterprise", status: "active", members: size.bigOrg, industry: "Energy", tags: ",partner,public-sector,"},
		{slug: "dunning-demo", name: "Dunning Demo AS", country: "NO", plan: "growth", status: "suspended", cause: "dunning", by: "System",
			reason: "Unpaid invoice (see Billing)", suspendedAt: &suspended},
		{slug: "trial-ending", name: "Fjell & Fjord Reiser AS", country: "NO", plan: "starter", status: "trial", trialEnds: &trialEnd, industry: "Travel"},
		{slug: "closed-org", name: "Gamle Sagbruk AS", country: "NO", plan: "starter", status: "cancelled", closedAt: &closed, industry: "Manufacturing"},
		{slug: "over-cap", name: "Kvikk Kode AS", country: "NO", plan: "free", status: "active", industry: "Software"},
		{slug: "long-name", name: long + " AS", country: "NO", plan: "starter", status: "active"},
		{slug: "blabaroy-sjomat", name: "Blåbærøy Sjømat AS", country: "NO", plan: "starter", status: "active", industry: "Seafood"},
		{slug: "oneill-sonner", name: "O'Neill & Sønner AS", country: "NO", plan: "growth", status: "active", industry: "Retail"},
		{slug: "minimal-org", name: "Minimal Org", country: "NO", plan: "free", status: "active", minimal: true},
		{slug: "sum-consulting", name: "=SUM Consulting", country: "NO", plan: "starter", status: "active", industry: "Finance"},
	}
	for i, t := range list {
		t.id = int64(i + 1)
		g.complete(t)
	}
	return list
}

// quotas deals plans and statuses to the other tenants so the shares hold in both sizes.
func quota(n int, shares []int, taken map[string]int, keys []string) []string {
	total := 0
	for _, s := range shares {
		total += s
	}
	out := []string{}
	for i, k := range keys {
		want := n*shares[i]/total - taken[k]
		if floor := 2 - taken[k]; want < floor {
			want = floor // at least two rows of every status and plan (COMMON 1.4)
		}
		if want < 0 {
			want = 0
		}
		for j := 0; j < want; j++ {
			out = append(out, k)
		}
	}
	return out
}

// otherTenants builds the tenants after the anchors.
func (g *gen) otherTenants(size seedSize, anchors []*tenantSeed) []*tenantSeed {
	n := size.tenants - len(anchors)
	planTaken, statusTaken := map[string]int{}, map[string]int{}
	for _, a := range anchors {
		planTaken[a.plan]++
		statusTaken[a.status]++
	}
	plans := quota(size.tenants, []int{38, 30, 20, 9, 3}, planTaken, planKeys)
	statuses := quota(size.tenants, []int{78, 9, 3, 8, 2}, statusTaken, []string{"active", "trial", "suspended", "cancelled", "pendingDeletion"})
	for len(plans) < n {
		plans = append(plans, "free")
	}
	for len(statuses) < n {
		statuses = append(statuses, "active")
	}
	g.rng.Shuffle(len(plans), func(i, j int) { plans[i], plans[j] = plans[j], plans[i] })
	g.rng.Shuffle(len(statuses), func(i, j int) { statuses[i], statuses[j] = statuses[j], statuses[i] })
	out := make([]*tenantSeed, 0, n)
	for i := 0; i < n; i++ {
		t := &tenantSeed{id: int64(len(anchors) + i + 1), plan: plans[i], status: statuses[i]}
		if t.status == "trial" && t.plan == "free" {
			t.plan = "starter"
		}
		g.complete(t)
		g.shape(t)
		out = append(out, t)
	}
	return out
}

// shape gives a tenant its dates and the facts that follow from its status.
func (g *gen) shape(t *tenantSeed) {
	rng := g.rng
	switch t.status {
	case "trial":
		ends := g.day(-(1 + rng.IntN(27)))
		t.trialEnds = &ends
	case "suspended":
		at := g.at(g.day(1 + rng.IntN(29)))
		t.suspendedAt, t.cause, t.by = &at, "manual", "Ingrid Solberg"
		t.reason = []string{"Payment terms breached, see the support ticket", "Abuse report under review", "Requested by the customer"}[rng.IntN(3)]
	case "cancelled":
		at := g.at(g.day(1 + rng.IntN(28)))
		t.closedAt = &at
	case "pendingDeletion":
		at := g.at(g.day(31 + rng.IntN(260)))
		t.closedAt = &at
		t.deleteAfter = at.AddDate(0, 0, 60).Format("2006-01-02")
	}
	if rng.IntN(100) < 25 {
		first := tagPool[rng.IntN(len(tagPool))]
		t.tags = "," + first + ","
		if rng.IntN(100) < 30 {
			if second := tagPool[rng.IntN(len(tagPool))]; second != first {
				t.tags = "," + first + "," + second + ","
			}
		}
	}
	if rng.IntN(100) < 10 {
		t.theme = themeKeys[rng.IntN(len(themeKeys))]
	}
	if rng.IntN(100) < 15 {
		t.support = stamp(g.today.Add(time.Duration(24+rng.IntN(144)) * time.Hour))
	}
}

// createdAt spreads the signups over 24 months with more in January to March and September
// and October, then keeps a tenant's own dates consistent.
func (g *gen) createdAt(t *tenantSeed) {
	for {
		back := 31 + g.rng.IntN(700)
		d := g.day(back)
		w := 10
		switch d.Month() {
		case time.January, time.February, time.March:
			w = 16
		case time.September, time.October:
			w = 15
		}
		if g.rng.IntN(16) < w {
			t.created = g.at(d)
			break
		}
	}
	if f, ok := forcedBilling[t.slug]; ok {
		// a customer since the first of its invoices
		t.created = notAfter(t.created, addMonths(g.today.AddDate(0, 0, -f.ago), -f.months).Add(8*time.Hour))
	}
	switch {
	case t.status == "trial":
		t.created = g.at(t.trialEnds.AddDate(0, 0, -30))
	case t.closedAt != nil && t.created.After(t.closedAt.AddDate(0, 0, -20)):
		t.created = g.at(t.closedAt.AddDate(0, 0, -20-g.rng.IntN(300)))
	}
	if t.status == "active" {
		t.activity = g.at(g.day(g.rng.IntN(15)))
	} else if t.closedAt != nil {
		t.activity = *t.closedAt
	} else if t.suspendedAt != nil {
		t.activity = *t.suspendedAt
	} else {
		t.activity = g.at(g.day(g.rng.IntN(6)))
	}
	if t.activity.Before(t.created) {
		t.activity = t.created
	}
}

// memberCounts sizes the tenants: a few big ones, a median of nine, every tenant at least one.
func (g *gen) memberCounts(size seedSize, anchors, others []*tenantSeed) {
	pool := []*tenantSeed{}
	fixed := 0
	for _, t := range append(append([]*tenantSeed{}, anchors...), others...) {
		switch t.slug {
		case "nordlys", "vestkyst", "big-org":
			fixed += t.members
		default:
			pool = append(pool, t)
		}
	}
	target := size.members - fixed
	boosted := 0
	if size.name == "full" {
		for i := 0; i < 9; i++ {
			t := others[20+g.rng.IntN(len(others)-20)]
			if t.members == 0 {
				t.members = 500 + g.rng.IntN(900)
				boosted += t.members
			}
		}
	}
	raw := map[*tenantSeed]float64{}
	sum := 0.0
	for _, t := range pool {
		if t.members == 0 {
			raw[t] = math.Max(1, 9*math.Exp(1.3*g.rng.NormFloat64()))
			sum += raw[t]
		}
	}
	scale := float64(target-boosted) / sum
	total := 0
	for _, t := range pool {
		if t.members == 0 {
			t.members = int(math.Max(1, math.Round(raw[t]*scale)))
		}
		total += t.members
	}
	for diff := target - total; diff != 0; {
		t := pool[g.rng.IntN(len(pool))]
		if diff > 0 {
			t.members++
			diff--
		} else if t.members > 1 {
			t.members--
			diff++
		}
	}
}

func (g *gen) assignRoles(size seedSize, tenants []*tenantSeed) {
	paid := 0
	for _, t := range tenants {
		t.customRoles = nil
		if t.slug == "nordlys" {
			t.customRoles = append(t.customRoles, allCustomRoles...)
			continue
		}
		if t.plan == "free" || t.status == "cancelled" || t.status == "pendingDeletion" {
			continue
		}
		paid++
		if paid%3 != 0 {
			continue
		}
		t.customRoles = append(t.customRoles, allCustomRoles[0])
		for _, r := range allCustomRoles[1:] {
			if g.rng.IntN(100) < 40 {
				t.customRoles = append(t.customRoles, r)
			}
		}
	}
}

// seedCore writes tenants, staff, members, roles, invitations, sessions and their audit rows.
// Anchor: tenants.
func seedCore(store *Store, today time.Time, size seedSize) error {
	empty, err := isEmpty(store.db, "tenants")
	if err != nil || !empty {
		return err
	}
	return inTx(store, func(tx *sql.Tx) error {
		g := &gen{rng: areaRand(1), today: today, names: map[string]bool{}, slugs: map[string]bool{}, orgs: map[string]bool{}}
		anchors := g.anchorTenants(size)
		others := g.otherTenants(size, anchors)
		all := append(append([]*tenantSeed{}, anchors...), others...)
		for _, t := range all {
			if t.created.IsZero() {
				g.createdAt(t)
			}
		}
		g.memberCounts(size, anchors, others)
		g.assignRoles(size, all)
		prices, rates, err := loadPriceBook(tx, today)
		if err != nil {
			return err
		}
		people := buildPeople(g, all)
		for _, t := range all {
			active := people.active[t.id]
			t.seats = active + g.rng.IntN(1+active/5)
			p := prices[t.plan+"/"+t.currency]
			t.mrr = mrrNokMinor(t.status, p[0], p[1], t.seats, rates[t.currency][0], rates[t.currency][1])
		}
		if err := insertTenants(tx, all); err != nil {
			return err
		}
		if err := insertRoles(tx, all); err != nil {
			return err
		}
		if err := insertPeople(tx, people); err != nil {
			return err
		}
		if err := insertInvitations(tx, g, size, all, people); err != nil {
			return err
		}
		if err := insertSessions(tx, g, size, people); err != nil {
			return err
		}
		return insertCoreAudit(tx, g, size, all, people)
	})
}

// loadPriceBook reads the prices in effect today and the latest exchange rate per currency.
func loadPriceBook(db DB, today time.Time) (map[string][2]int64, map[string][2]int64, error) {
	prices, rates := map[string][2]int64{}, map[string][2]int64{"NOK": {1, 1}}
	rows, err := db.Query(`SELECT p.key||'/'||pp.currency, pp.monthly_minor, pp.seat_minor FROM plan_prices pp JOIN plans p ON p.id=pp.plan_id
WHERE pp.version=(SELECT MAX(version) FROM plan_prices WHERE plan_id=pp.plan_id AND currency=pp.currency AND effective_from<=?)`, today.Format("2006-01-02"))
	if err != nil {
		return nil, nil, err
	}
	for rows.Next() {
		var k string
		var m, s int64
		if err := rows.Scan(&k, &m, &s); err != nil {
			_ = rows.Close()
			return nil, nil, err
		}
		prices[k] = [2]int64{m, s}
	}
	_ = rows.Close()
	fx, err := db.Query(`SELECT currency,nok_num,nok_den FROM fx_rates f WHERE month=(SELECT MAX(month) FROM fx_rates WHERE currency=f.currency AND month<=?)`, today.Format("2006-01"))
	if err != nil {
		return nil, nil, err
	}
	defer fx.Close()
	for fx.Next() {
		var c string
		var n, d int64
		if err := fx.Scan(&c, &n, &d); err != nil {
			return nil, nil, err
		}
		rates[c] = [2]int64{n, d}
	}
	return prices, rates, fx.Err()
}

func insertTenants(tx *sql.Tx, all []*tenantSeed) error {
	st, err := tx.Prepare(`INSERT INTO tenants(id,slug,name,org_number,vat_id,country,address_line,postal_code,city,region,industry,status,plan_key,currency,seats,mrr_nok_minor,tags,billing_email,timezone,theme,support_access_until,credit_balance_minor,created_at,last_activity_at,trial_ends_at,trial_extensions,suspended_at,suspended_cause,suspended_reason,suspended_by_name,closed_at,delete_after)
VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,0,?,?,?,0,?,?,?,?,?,?)`)
	if err != nil {
		return err
	}
	defer st.Close()
	for _, t := range all {
		if _, err := st.Exec(t.id, t.slug, t.name, t.org, t.vat, t.country, t.address, t.postal, t.city, t.region, t.industry, t.status, t.plan, t.currency,
			t.seats, t.mrr, t.tags, t.billing, t.zone, nullStr(t.theme), nullStr(t.support), stamp(t.created), stamp(t.activity), nullTime(t.trialEnds),
			nullTime(t.suspendedAt), nullStr(t.cause), t.reason, t.by, nullTime(t.closedAt), nullStr(t.deleteAfter)); err != nil {
			return fmt.Errorf("tenant %s: %w", t.slug, err)
		}
	}
	return nil
}

func nullStr(s string) any {
	if s == "" {
		return nil
	}
	return s
}

func nullTime(t *time.Time) any {
	if t == nil {
		return nil
	}
	return stamp(*t)
}
