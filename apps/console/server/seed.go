package main

import (
	"database/sql"
	"encoding/json"
	"fmt"
	"math/rand/v2"
	"time"
)

// seedSize holds the row counts of one seed (COMMON 1.4). The seed is per area (section 3):
// seedReference and seedCore each run only when their anchor table is empty.
type seedSize struct {
	name        string
	tenants     int
	members     int // all member users, including the anchors
	bigOrg      int // members of Hafslund Kraftnett AS
	invitations int
	sessions    int
	audit       int // core audit rows
	support     int // past support sessions (impersonations)
	keys        int // API keys, including the anchors
	requests    int // rows of the request log
	endpoints   int // webhook endpoints, including the anchors
	events      int // events (each fans out to the matching endpoints)
}

var (
	smallSeed = seedSize{name: "small", tenants: 80, members: 500, bigOrg: 210, invitations: 60, sessions: 40, audit: 250, support: 12, keys: 80, requests: 400, endpoints: 40, events: 300}
	fullSeed  = seedSize{name: "full", tenants: 1200, members: 36000, bigOrg: 2400, invitations: 4000, sessions: 1500, audit: 20000, support: 300, keys: 6000, requests: 20000, endpoints: 1800, events: 30100}
)

// areaRand is the random stream of one area: PCG(20260101, area).
func areaRand(area uint64) *rand.Rand { return rand.New(rand.NewPCG(20260101, area)) }

// seedDemo seeds the areas that exist, each only when its anchor table is empty. today is the
// local (Europe/Oslo) date at midnight UTC; nothing else supplies a time.
func seedDemo(store *Store, today time.Time, size seedSize) error {
	if err := seedReference(store, today); err != nil {
		return err
	}
	if err := seedCore(store, today, size); err != nil {
		return err
	}
	if err := seedImpersonations(store, today, size); err != nil {
		return err
	}
	if err := seedNotifications(store, today); err != nil {
		return err
	}
	if err := seedKeys(store, today, size); err != nil {
		return err
	}
	if err := seedRequests(store, today, size); err != nil {
		return err
	}
	if err := seedFlags(store, today, size); err != nil {
		return err
	}
	if err := seedRollouts(store, today, size); err != nil {
		return err
	}
	if err := seedWebhooks(store, today, size); err != nil {
		return err
	}
	if err := seedUsage(store, today, size); err != nil {
		return err
	}
	if err := seedBilling(store, today, size); err != nil {
		return err
	}
	if err := seedSecurity(store, today); err != nil {
		return err
	}
	if err := seedSso(store, today); err != nil {
		return err
	}
	if err := seedOutbox(store, today); err != nil {
		return err
	}
	return ensureIndexes(store.db)
}

// within keeps a drawn age inside a life, so that nothing is older than what it belongs to. An age
// that fits is left alone; a longer one lands somewhere inside, not on the first day with the others.
func within(age, life time.Duration) time.Duration {
	if age <= life {
		return age
	}
	if life <= 0 {
		return 0
	}
	if rest := age % life; rest > 0 {
		return rest
	}
	return life / 2
}

// oldest is the first active member of every organisation (the one who created it), with the
// date from which that person can have made something.
const oldest = `JOIN (SELECT tenant_id,id,name,MIN(created_at) AS since FROM users WHERE kind='member' AND active=1 GROUP BY tenant_id) u ON u.tenant_id=t.id`

// inTx runs f in one transaction.
func inTx(store *Store, f func(tx *sql.Tx) error) error {
	tx, err := store.db.Begin()
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()
	if err := f(tx); err != nil {
		return err
	}
	return tx.Commit()
}

func isEmpty(db DB, table string) (bool, error) {
	var n int
	if err := db.QueryRow("SELECT COUNT(*) FROM " + table).Scan(&n); err != nil {
		return false, err
	}
	return n == 0, nil
}

// ensureIndexes creates the indexes of the big tables. The seeder calls it after its bulk
// inserts; the server calls it at start, where it changes nothing on a seeded database.
func ensureIndexes(db DB) error {
	for _, q := range []string{
		`CREATE INDEX IF NOT EXISTS users_tenant_name ON users(tenant_id, active, name)`,
		`CREATE INDEX IF NOT EXISTS users_tenant_role ON users(tenant_id, role_id)`,
		`CREATE INDEX IF NOT EXISTS users_tenant_seen ON users(tenant_id, last_seen_at)`,
		`CREATE INDEX IF NOT EXISTS tenants_status_name ON tenants(status, name)`,
		`CREATE INDEX IF NOT EXISTS tenants_plan_name ON tenants(plan_key, name)`,
		`CREATE INDEX IF NOT EXISTS tenants_country ON tenants(country)`,
		`CREATE INDEX IF NOT EXISTS tenants_created ON tenants(created_at)`,
		`CREATE INDEX IF NOT EXISTS tenants_mrr ON tenants(mrr_nok_minor)`,
		`CREATE INDEX IF NOT EXISTS tenants_activity ON tenants(last_activity_at)`,
		`CREATE INDEX IF NOT EXISTS usage_monthly_month ON usage_monthly(metric, month, quantity)`,
		`CREATE INDEX IF NOT EXISTS mrr_monthly_month ON mrr_monthly(month)`,
		`CREATE INDEX IF NOT EXISTS audit_behalf ON audit_context(audit_id) WHERE on_behalf_of_id IS NOT NULL`,
		`CREATE INDEX IF NOT EXISTS invitations_tenant ON invitations(tenant_id, status, created_at)`,
		`CREATE INDEX IF NOT EXISTS impersonations_tenant ON impersonations(tenant_id, started_at)`,
		`CREATE INDEX IF NOT EXISTS api_keys_tenant ON api_keys(tenant_id, status, created_at)`,
		`CREATE INDEX IF NOT EXISTS api_requests_tenant ON api_requests(tenant_id, at, id)`,
		`CREATE INDEX IF NOT EXISTS api_requests_key ON api_requests(key_id, at)`,
		`CREATE INDEX IF NOT EXISTS api_requests_at ON api_requests(at)`,
		`CREATE INDEX IF NOT EXISTS impersonations_staff ON impersonations(staff_id, started_at)`,
		`CREATE INDEX IF NOT EXISTS events_created ON events(created_at, id)`,
		`CREATE INDEX IF NOT EXISTS events_type_created ON events(type, created_at, id)`,
		`CREATE INDEX IF NOT EXISTS events_tenant_created ON events(tenant_id, created_at, id)`,
		`CREATE INDEX IF NOT EXISTS deliveries_event ON deliveries(event_id)`,
		`CREATE INDEX IF NOT EXISTS endpoints_tenant ON webhook_endpoints(tenant_id, status)`,
		`CREATE INDEX IF NOT EXISTS deliveries_created ON deliveries(created_at, id)`,
		`CREATE INDEX IF NOT EXISTS deliveries_tenant ON deliveries(tenant_id, created_at)`,
		`CREATE INDEX IF NOT EXISTS deliveries_endpoint ON deliveries(endpoint_id, created_at)`,
		`CREATE INDEX IF NOT EXISTS deliveries_due ON deliveries(status, next_attempt_at)`,
		`CREATE INDEX IF NOT EXISTS deliveries_type ON deliveries(event_type, created_at)`,
	} {
		if _, err := db.Exec(q); err != nil {
			return err
		}
	}
	return nil
}

// planSeed is one plan with its NOK monthly price and seat price in minor units.
type planSeed struct {
	key, name, description string
	monthly, seat          int64
	calls, events, storage int64
	hardCap                bool
}

var planSeeds = []planSeed{
	{"free", "Free", "For trying the API.", 0, 0, 10_000, 1_000, 1, true},
	{"starter", "Starter", "For small teams.", 49_900, 4_900, 100_000, 10_000, 10, false},
	{"growth", "Growth", "For growing products.", 149_900, 9_900, 1_000_000, 100_000, 100, false},
	{"scale", "Scale", "For high volume.", 499_900, 14_900, 10_000_000, 1_000_000, 1_000, false},
	{"enterprise", "Enterprise", "Custom terms and support.", 1_990_000, 19_900, 100_000_000, 10_000_000, 10_000, false},
}

// currencyFactor converts a NOK price to the currency's own price list (whole units).
var currencyFactor = map[string]float64{"NOK": 1, "EUR": 0.088, "USD": 0.095, "SEK": 1.05, "DKK": 0.65, "GBP": 0.075}

var currencyOrder = []string{"DKK", "EUR", "GBP", "NOK", "SEK", "USD"}

func priceIn(currency string, nokMinor int64) int64 {
	if nokMinor == 0 {
		return 0
	}
	units := float64(nokMinor) / 100 * currencyFactor[currency]
	return int64(units+0.5) * 100
}

// addMonths moves a date by whole months and clamps to the month's last day.
func addMonths(t time.Time, n int) time.Time { return addMonthsClamped(t, n) }

// seedReference writes plans, prices, limits, exchange rates, platform settings and the five
// system roles with their permissions. Anchor: plans.
func seedReference(store *Store, today time.Time) error {
	empty, err := isEmpty(store.db, "plans")
	if err != nil || !empty {
		return err
	}
	rng := areaRand(0)
	return inTx(store, func(tx *sql.Tx) error {
		since := stamp(addMonths(today, -30))
		for i, p := range planSeeds {
			id := int64(i + 1)
			if _, err := tx.Exec(`INSERT INTO plans(id,key,name,rank,description,public,features,version) VALUES(?,?,?,?,?,1,'[]',1)`, id, p.key, p.name, i+1, p.description); err != nil {
				return err
			}
			for _, cur := range currencyOrder {
				monthly, seat := p.monthly, p.seat
				if p.key == "starter" {
					monthly = monthly * 9 / 10 // version 1 is ten percent cheaper than version 2
				}
				if _, err := tx.Exec(`INSERT INTO plan_prices(plan_id,version,currency,monthly_minor,annual_minor,seat_minor,effective_from) VALUES(?,?,?,?,?,?,?)`,
					id, 1, cur, priceIn(cur, monthly), priceIn(cur, monthly)*10, priceIn(cur, seat), since[:10]); err != nil {
					return err
				}
				if p.key == "starter" {
					if _, err := tx.Exec(`INSERT INTO plan_prices(plan_id,version,currency,monthly_minor,annual_minor,seat_minor,effective_from) VALUES(?,?,?,?,?,?,?)`,
						id, 2, cur, priceIn(cur, p.monthly), priceIn(cur, p.monthly)*10, priceIn(cur, p.seat), stamp(addMonths(today, -8))[:10]); err != nil {
						return err
					}
				}
			}
			for _, m := range []struct {
				metric   string
				included int64
			}{{"api_calls", p.calls}, {"events_delivered", p.events}, {"storage_gb", p.storage}} {
				cap := 0
				if p.hardCap && m.metric == "api_calls" {
					cap = 1
				}
				if _, err := tx.Exec(`INSERT INTO plan_limits(plan_id,metric,included,hard_cap) VALUES(?,?,?,?)`, id, m.metric, m.included, cap); err != nil {
					return err
				}
			}
		}
		// One rate per month for 25 months: how many NOK one unit of the currency buys, as num/den.
		base := map[string]float64{"EUR": 11.6, "USD": 10.6, "SEK": 1.0, "DKK": 1.55, "GBP": 13.7}
		for _, cur := range []string{"DKK", "EUR", "GBP", "SEK", "USD"} {
			rate := base[cur]
			for m := -24; m <= 0; m++ {
				rate *= 1 + (rng.Float64()-0.5)*0.03
				month := stamp(addMonths(today, m))[:7]
				if _, err := tx.Exec(`INSERT INTO fx_rates(month,currency,nok_num,nok_den) VALUES(?,?,?,?)`, month, cur, int64(rate*10000+0.5), 10000); err != nil {
					return err
				}
			}
		}
		settings, _ := json.Marshal(map[string]any{
			"sellerName": "Fjordbase AS", "sellerAddress": "Sjøgata 12, 0150 Oslo", "sellerOrgNumber": "923 456 783 MVA",
			"dunningDays": []int{3, 7, 14}, "paymentTermsDays": 14,
		})
		if _, err := tx.Exec(`INSERT INTO platform_settings(id,json,version) VALUES(1,?,1)`, string(settings)); err != nil {
			return err
		}
		for _, r := range systemRoles() {
			if _, err := tx.Exec(`INSERT INTO roles(id,tenant_id,key,name,description) VALUES(?,NULL,?,?,?)`, r.ID, r.Key, r.Name, r.Description); err != nil {
				return err
			}
			for _, p := range r.Permissions {
				if _, err := tx.Exec(`INSERT INTO role_permissions(role_id,permission,access) VALUES(?,?,'granted')`, r.ID, p); err != nil {
					return err
				}
			}
		}
		return nil
	})
}

func seedToken(label string, n int) string { return tokenHash(fmt.Sprintf("seed-%s-%d", label, n)) }
