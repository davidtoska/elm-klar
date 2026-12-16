package main

import (
	"database/sql"
	"math"
	"time"
)

// seedUsage writes the usage tiers of the plans and 62 days of usage with the months before them
// (section 3, S18). Anchors: plan_tiers and usage_daily. Weekday pattern, two percent growth a
// month; some organisations are over a quota this month. The small seed covers six organisations.

// tierMicro is the NOK price in millionths for each paid plan: the first tier of API calls (the
// second is 60 percent of it), events delivered and one gigabyte of storage above the plan.
var tierMicro = map[string][3]int64{
	"starter":    {800, 3_000, 30_000_000},
	"growth":     {400, 2_000, 20_000_000},
	"scale":      {250, 1_200, 12_000_000},
	"enterprise": {120, 600, 8_000_000},
}

func seedTiers(store *Store) error {
	empty, err := isEmpty(store.db, "plan_tiers")
	if err != nil || !empty {
		return err
	}
	return inTx(store, func(tx *sql.Tx) error {
		rows, err := tx.Query(`SELECT p.id,p.key,pp.version,pp.currency,l.included FROM plans p JOIN plan_prices pp ON pp.plan_id=p.id
JOIN plan_limits l ON l.plan_id=p.id AND l.metric='api_calls' ORDER BY p.id,pp.version,pp.currency`)
		if err != nil {
			return err
		}
		type row struct {
			id       int64
			key, cur string
			version  int
			included int64
		}
		var all []row
		for rows.Next() {
			var r row
			if err := rows.Scan(&r.id, &r.key, &r.version, &r.cur, &r.included); err != nil {
				_ = rows.Close()
				return err
			}
			all = append(all, r)
		}
		_ = rows.Close()
		ins, err := tx.Prepare(`INSERT INTO plan_tiers(plan_id,version,metric,currency,up_to,unit_price_micro) VALUES(?,?,?,?,?,?)`)
		if err != nil {
			return err
		}
		defer ins.Close()
		for _, r := range all {
			base, ok := tierMicro[r.key]
			if !ok {
				continue // Free has a hard cap and no overage
			}
			scale := currencyFactor[r.cur]
			if r.key == "starter" && r.version == 1 {
				scale *= 0.9
			}
			p := func(n int64) int64 { return int64(math.Round(float64(n) * scale)) }
			if _, err := ins.Exec(r.id, r.version, "api_calls", r.cur, r.included*10, p(base[0])); err != nil {
				return err
			}
			if _, err := ins.Exec(r.id, r.version, "api_calls", r.cur, nil, p(base[0]*6/10)); err != nil {
				return err
			}
			if _, err := ins.Exec(r.id, r.version, "events_delivered", r.cur, nil, p(base[1])); err != nil {
				return err
			}
			if _, err := ins.Exec(r.id, r.version, "storage_gb", r.cur, nil, p(base[2])); err != nil {
				return err
			}
		}
		return nil
	})
}

var weekdayWeight = [7]float64{0.4, 1.2, 1.2, 1.2, 1.2, 1.2, 0.5} // Sunday first, as time.Weekday

var smallUsageSlugs = map[string]bool{"nordlys": true, "vestkyst": true, "big-org": true, "over-cap": true, "trial-ending": true, "oneill-sonner": true}

func seedUsage(store *Store, today time.Time, size seedSize) error {
	if err := seedTiers(store); err != nil {
		return err
	}
	empty, err := isEmpty(store.db, "usage_daily")
	if err != nil || !empty {
		return err
	}
	return inTx(store, func(tx *sql.Tx) error {
		type tenant struct {
			id      int64
			slug    string
			plan    string
			created string
		}
		rows, err := tx.Query(`SELECT id,slug,plan_key,created_at FROM tenants WHERE status IN ('active','trial') ORDER BY id`)
		if err != nil {
			return err
		}
		var tenants []tenant
		for rows.Next() {
			var t tenant
			if err := rows.Scan(&t.id, &t.slug, &t.plan, &t.created); err != nil {
				_ = rows.Close()
				return err
			}
			if size.name == "full" || smallUsageSlugs[t.slug] {
				tenants = append(tenants, t)
			}
		}
		_ = rows.Close()
		included := map[string]map[string]int64{}
		lr, err := tx.Query(`SELECT p.key,l.metric,l.included FROM plan_limits l JOIN plans p ON p.id=l.plan_id`)
		if err != nil {
			return err
		}
		for lr.Next() {
			var k, m string
			var n int64
			if err := lr.Scan(&k, &m, &n); err != nil {
				_ = lr.Close()
				return err
			}
			if included[k] == nil {
				included[k] = map[string]int64{}
			}
			included[k][m] = n
		}
		_ = lr.Close()

		daily, err := tx.Prepare(`INSERT INTO usage_daily(tenant_id,metric,day,quantity) VALUES(?,?,?,?)`)
		if err != nil {
			return err
		}
		defer daily.Close()
		monthly, err := tx.Prepare(`INSERT INTO usage_monthly(tenant_id,metric,month,quantity) VALUES(?,?,?,?)`)
		if err != nil {
			return err
		}
		defer monthly.Close()
		rng := areaRand(18)
		thisMonth, lastMonth := today.Format("2006-01"), addMonths(monthStart(today), -1).Format("2006-01")
		overEvery := 27
		for n, t := range tenants {
			created, _ := time.Parse(time.RFC3339, t.created)
			for mi, metric := range usageMetrics {
				inc := included[t.plan][metric]
				if inc == 0 {
					continue
				}
				frac := 0.05 + rng.Float64()*0.65 // a full month's share of the plan
				// month-to-date target for this month: nil keeps the pattern
				var target *float64
				switch {
				case t.slug == "nordlys" && metric == "api_calls":
					v := 0.83
					target = &v
				case t.slug == "over-cap" && metric == "api_calls":
					v := 1.04
					target = &v
				case t.slug == "vestkyst" && metric == "storage_gb":
					v := 0.92
					target = &v
				case size.name == "full" && n%overEvery == 5 && t.plan != "free" && t.plan != "enterprise":
					v := 1.05 + rng.Float64()*0.35
					target = &v
				}
				// daily rows, oldest first, 62 days ending today
				days := make([]int64, 62)
				var mtd, mtdTarget int64
				for i := 0; i < 62; i++ {
					d := today.AddDate(0, 0, -(61 - i))
					monthsBack := float64(int(today.Month()) - int(d.Month()) + 12*(today.Year()-d.Year()))
					level := frac * float64(inc) * math.Pow(1.02, -monthsBack)
					noise := 0.9 + rng.Float64()*0.2
					var q float64
					if metric == "storage_gb" {
						q = level * (0.97 + 0.03*float64(d.Day())/31) * noise / 1.0
						q = math.Min(q, level*1.0)
					} else {
						q = level / 30 * weekdayWeight[d.Weekday()] / 0.9857 * noise
					}
					days[i] = int64(math.Round(q))
					if d.Format("2006-01") == thisMonth {
						mtd += days[i]
					}
				}
				if target != nil {
					mtdTarget = int64(math.Round(*target * float64(inc)))
					if metric == "storage_gb" {
						// the peak day of the month is the target
						var firstThis int
						for i := 0; i < 62; i++ {
							if today.AddDate(0, 0, -(61-i)).Format("2006-01") == thisMonth {
								firstThis = i
								break
							}
						}
						for i := firstThis; i < 62; i++ {
							days[i] = mtdTarget
						}
					} else if mtd > 0 {
						left := mtdTarget
						first := -1
						for i := 0; i < 62; i++ {
							if today.AddDate(0, 0, -(61-i)).Format("2006-01") != thisMonth {
								continue
							}
							if first < 0 {
								first = i
							}
							days[i] = int64(math.Floor(float64(days[i]) * float64(mtdTarget) / float64(mtd)))
							left -= days[i]
						}
						days[61] += left
					}
				}
				sums := map[string]int64{}
				for i, q := range days {
					d := today.AddDate(0, 0, -(61 - i))
					if _, err := daily.Exec(t.id, metric, d.Format("2006-01-02"), q); err != nil {
						return err
					}
					key := d.Format("2006-01")
					if metric == "storage_gb" {
						sums[key] = max(sums[key], q)
					} else {
						sums[key] += q
					}
				}
				// months before the daily window come from the same model, from the month the
				// organisation was created (at most 24 back)
				first := monthStart(created)
				if limit := addMonths(monthStart(today), -24); first.Before(limit) {
					first = limit
				}
				for m := first; m.Format("2006-01") < lastMonth; m = addMonths(m, 1) {
					back := float64(int(today.Month()) - int(m.Month()) + 12*(today.Year()-m.Year()))
					v := int64(math.Round(frac * float64(inc) * math.Pow(1.02, -back) * (0.92 + rng.Float64()*0.16)))
					if _, err := monthly.Exec(t.id, metric, m.Format("2006-01"), v); err != nil {
						return err
					}
				}
				for _, key := range []string{lastMonth, thisMonth} {
					if q, ok := sums[key]; ok {
						if _, err := monthly.Exec(t.id, metric, key, q); err != nil {
							return err
						}
					}
				}
				_ = mi
			}
		}
		// the alerts of this month that the data has already crossed, so the ticker raises none twice
		for _, th := range []int{80, 100} {
			if _, err := tx.Exec(`INSERT OR IGNORE INTO usage_alerts(tenant_id,metric,month,threshold,at)
SELECT m.tenant_id,m.metric,m.month,?,? FROM usage_monthly m JOIN tenants t ON t.id=m.tenant_id JOIN plans p ON p.key=t.plan_key
JOIN plan_limits l ON l.plan_id=p.id AND l.metric=m.metric WHERE m.month=? AND l.included>0 AND m.quantity*100 >= l.included*?`,
				th, stamp(today), thisMonth, th); err != nil {
				return err
			}
		}
		// Kvikk Kode AS has a key to be refused with: one live key if the key seed gave it none
		var tid int64
		if err := tx.QueryRow(`SELECT id FROM tenants WHERE slug='over-cap'`).Scan(&tid); err == nil {
			var n int
			_ = tx.QueryRow(`SELECT COUNT(*) FROM api_keys WHERE tenant_id=? AND status='active'`, tid).Scan(&n)
			if n == 0 {
				secret := seedToken("over-cap-key", 1)
				if _, err := tx.Exec(`INSERT INTO api_keys(tenant_id,name,env,prefix,last4,secret_hash,scopes,ip_allowlist,status,created_by,created_at)
SELECT ?,?,?,?,?,?,?,'','active',(SELECT MIN(id) FROM users WHERE tenant_id=? AND kind='member'),?`,
					tid, "Production", "live", "ck_live_overcap1", secret[len(secret)-4:], secret, "documents.read,usage.read", tid, stamp(today.AddDate(0, 0, -40))); err != nil {
					return err
				}
			}
		}
		return nil
	})
}
