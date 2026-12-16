package main

import (
	"database/sql"
	"math/rand/v2"
	"time"
)

// Counting usage (S18): one function, addUsage, writes a day's and a month's quantity in the same
// transaction as its caller, and raises the 80 and 100 percent alerts once a month. /v1 counts
// each served call through it; the ticker's "usage sample" step counts the rest of the traffic.

var usageMetrics = []string{"api_calls", "events_delivered", "storage_gb"}

func metricLabel(metric string) string {
	switch metric {
	case "api_calls":
		return "API calls"
	case "events_delivered":
		return "Events delivered"
	}
	return "Storage"
}

// addUsage adds quantity to the day and the month of now. The stored volume keeps the larger value
// instead of adding, so a month's quantity is its peak day.
func addUsage(db DB, now time.Time, tenant int64, metric string, quantity int64) error {
	day, month := now.UTC().Format("2006-01-02"), now.UTC().Format("2006-01")
	set := `quantity + excluded.quantity`
	if metric == "storage_gb" {
		set = `MAX(quantity, excluded.quantity)`
	}
	if _, err := db.Exec(`INSERT INTO usage_daily(tenant_id,metric,day,quantity) VALUES(?,?,?,?)
ON CONFLICT(tenant_id,metric,day) DO UPDATE SET quantity=`+set, tenant, metric, day, quantity); err != nil {
		return err
	}
	if _, err := db.Exec(`INSERT INTO usage_monthly(tenant_id,metric,month,quantity) VALUES(?,?,?,?)
ON CONFLICT(tenant_id,metric,month) DO UPDATE SET quantity=`+set, tenant, metric, month, quantity); err != nil {
		return err
	}
	return usageAlerts(db, now, tenant, metric, month)
}

// planLimitOf is the included amount and hard-cap flag of a tenant's plan for a metric, and the
// month's quantity so far.
func planLimitOf(db DB, tenant int64, metric, month string) (included, used int64, hardCap bool, err error) {
	var cap int
	err = db.QueryRow(`SELECT l.included,l.hard_cap,COALESCE(m.quantity,0) FROM tenants t
JOIN plans p ON p.key=t.plan_key JOIN plan_limits l ON l.plan_id=p.id AND l.metric=?
LEFT JOIN usage_monthly m ON m.tenant_id=t.id AND m.metric=l.metric AND m.month=? WHERE t.id=?`, metric, month, tenant).Scan(&included, &cap, &used)
	if err == sql.ErrNoRows {
		return 0, 0, false, nil
	}
	return included, used, cap == 1, err
}

// overHardCap is true when the tenant's plan has a hard cap on api_calls and this month's calls
// have reached it.
func overHardCap(db DB, now time.Time, tenant int64) (bool, error) {
	included, used, hard, err := planLimitOf(db, tenant, "api_calls", now.UTC().Format("2006-01"))
	return err == nil && hard && included > 0 && used >= included, err
}

// usageAlerts writes the 80 and 100 percent alerts the month has not had yet; each new one tells
// the owners ("quota reached") and leaves a System row in the audit log.
func usageAlerts(db DB, now time.Time, tenant int64, metric, month string) error {
	included, used, _, err := planLimitOf(db, tenant, metric, month)
	if err != nil || included <= 0 {
		return err
	}
	for _, threshold := range []int64{80, 100} {
		if used*100 < included*threshold {
			continue
		}
		res, err := db.Exec(`INSERT OR IGNORE INTO usage_alerts(tenant_id,metric,month,threshold,at) VALUES(?,?,?,?,?)`, tenant, metric, month, threshold, stamp(now))
		if err != nil {
			return err
		}
		if n, _ := res.RowsAffected(); n == 0 {
			continue
		}
		if err := notifyOwnersIn(db, now, tenant, kindQuotaReached, map[string]any{"name": metricLabel(metric), "reason": itoa(threshold)}, "tenant", tenant); err != nil {
			return err
		}
		if err := insertAudit(db, now, systemRow(auditRow{Action: "usage.threshold", Entity: "tenant", EntityID: tenant, TenantID: tenant,
			Summary: metricLabel(metric) + " reached " + itoa(threshold) + " percent of the plan"}), "", "", ""); err != nil {
			return err
		}
	}
	return nil
}

const kindQuotaReached = "quotaReached"

// notifyOwnersIn tells every active Owner of a tenant, on any DB (the ticker has no request).
func notifyOwnersIn(db DB, now time.Time, tenant int64, kind string, params map[string]any, entity string, entityID int64) error {
	rows, err := db.Query(`SELECT id FROM users WHERE tenant_id=? AND kind='member' AND active=1 AND role_id=? ORDER BY id`, tenant, ownerRoleID)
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
		if err := notify(db, now, id, kind, params, entity, entityID, tenant); err != nil {
			return err
		}
	}
	return nil
}

// stepUsageSample is the ticker's usage: a live organisation uses a little of every metric.
// A hard-capped plan stops counting calls at its cap (/v1 answers 429 there).
func stepUsageSample(db DB, now time.Time, rng *rand.Rand) error {
	var id int64
	err := db.QueryRow(`SELECT t.id FROM tenants t WHERE t.status IN ('trial','active') AND t.id >= (ABS(?) % (SELECT MAX(id) FROM tenants) + 1) ORDER BY t.id LIMIT 1`, rng.Int64()).Scan(&id)
	if err == sql.ErrNoRows {
		return nil
	}
	if err != nil {
		return err
	}
	month := now.UTC().Format("2006-01")
	for _, metric := range usageMetrics {
		included, used, hard, err := planLimitOf(db, id, metric, month)
		if err != nil || included <= 0 {
			if err != nil {
				return err
			}
			continue
		}
		var q int64
		switch metric {
		case "api_calls":
			q = max(1, included/2000) * (1 + rng.Int64N(3))
		case "events_delivered":
			q = max(1, included/3000) * (1 + rng.Int64N(3))
		default:
			q = used + rng.Int64N(2) // the volume only creeps up
		}
		if hard && used >= included {
			continue
		}
		if err := addUsage(db, now, id, metric, q); err != nil {
			return err
		}
	}
	return nil
}
