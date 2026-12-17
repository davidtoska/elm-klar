package main

import (
	"strconv"
	"strings"
	"time"
)

// getDashboardTile: GET /api/dashboard/{tile}. S3 answers four tiles from core tables;
// later slices add the others. An unknown tile is 404.
func getDashboardTile(c *Ctx) (any, error) {
	// The answer is cached under the tile, the newest audit id and the minute: every change of
	// data writes an audit row, and the minute covers what moves with the clock.
	latest, err := latestAudit(c.DB)
	if err != nil {
		return nil, err
	}
	key := c.R.PathValue("tile") + "|" + strconv.FormatInt(latest, 10) + "|" + c.Now().UTC().Format("2006-01-02T15:04")
	if v, ok := c.s.tiles.Load(key); ok {
		return v, nil
	}
	out, err := computeTile(c)
	if err == nil {
		c.s.tiles.Range(func(k, _ any) bool {
			if !strings.HasPrefix(k.(string), c.R.PathValue("tile")+"|") {
				return true
			}
			c.s.tiles.Delete(k)
			return true
		})
		c.s.tiles.Store(key, out)
	}
	return out, err
}

func computeTile(c *Ctx) (any, error) {
	now := c.Now()
	switch c.R.PathValue("tile") {
	case "tenants":
		var active, total int
		var mrr int64
		if err := c.DB.QueryRow(`SELECT COALESCE(SUM(status='active'),0), COUNT(*), COALESCE(SUM(mrr_nok_minor),0) FROM tenants`).Scan(&active, &total, &mrr); err != nil {
			return nil, err
		}
		return map[string]any{"active": active, "total": total, "mrrNokMinor": mrr}, nil
	case "trials":
		until := now.Add(7 * 24 * time.Hour)
		var ending, trials int
		if err := c.DB.QueryRow(`SELECT COALESCE(SUM(trial_ends_at<=?),0), COUNT(*) FROM tenants WHERE status='trial' AND trial_ends_at IS NOT NULL`, stamp(until)).Scan(&ending, &trials); err != nil {
			return nil, err
		}
		return map[string]any{"endingWithin7Days": ending, "trials": trials}, nil
	case "members":
		var active, total int
		if err := c.DB.QueryRow(`SELECT COALESCE(SUM(active),0), COUNT(*) FROM users WHERE kind='member'`).Scan(&active, &total); err != nil {
			return nil, err
		}
		return map[string]any{"active": active, "total": total}, nil
	case "invitations":
		var pending, old int
		if err := c.DB.QueryRow(`SELECT COUNT(*), COALESCE(SUM(created_at<=?),0) FROM invitations WHERE status='pending' AND expires_at > ?`, stamp(now.Add(-3*24*time.Hour)), stamp(now)).Scan(&pending, &old); err != nil {
			return nil, err
		}
		return map[string]any{"pending": pending, "pendingOverThreeDays": old}, nil
	case "requests":
		var day, errs, week int
		if err := c.DB.QueryRow(`SELECT COALESCE(SUM(at>=?),0), COALESCE(SUM(at>=? AND status>=400),0), COUNT(*) FROM api_requests WHERE at>=?`,
			stamp(now.Add(-24*time.Hour)), stamp(now.Add(-24*time.Hour)), stamp(now.Add(-requestRetention))).Scan(&day, &errs, &week); err != nil {
			return nil, err
		}
		return map[string]any{"last24h": day, "errors24h": errs, "last7Days": week}, nil
	case "mrr":
		var mrr, paying int64
		if err := c.DB.QueryRow(`SELECT COALESCE(SUM(mrr_nok_minor),0), COUNT(*) FROM tenants WHERE status='active' AND mrr_nok_minor>0`).Scan(&mrr, &paying); err != nil {
			return nil, err
		}
		return map[string]any{"mrrNokMinor": mrr, "payingTenants": paying}, nil
	case "overdue":
		return overdueTile(c)
	case "mrrByPlan":
		return mrrByPlan(c)
	case "signups":
		return signupsSeries(c)
	case "deliveries14":
		return deliveriesSeries(c)
	case "webhooks":
		var total, failed, waiting, off int
		if err := c.DB.QueryRow(`SELECT COUNT(*), COALESCE(SUM(status='failed'),0), COALESCE(SUM(status IN ('pending','retrying')),0) FROM deliveries WHERE created_at>=?`,
			stamp(now.Add(-24*time.Hour))).Scan(&total, &failed, &waiting); err != nil {
			return nil, err
		}
		if err := c.DB.QueryRow(`SELECT COUNT(*) FROM webhook_endpoints WHERE status='disabled'`).Scan(&off); err != nil {
			return nil, err
		}
		return map[string]any{"deliveries24h": total, "failed24h": failed, "waiting": waiting, "disabledEndpoints": off}, nil
	}
	return nil, c.NotFound()
}
