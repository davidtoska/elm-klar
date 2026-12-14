package main

import "time"

// getDashboardTile: GET /api/dashboard/{tile}. S3 answers four tiles from core tables;
// later slices add the others. An unknown tile is 404.
func getDashboardTile(c *Ctx) (any, error) {
	now := c.now()
	switch c.r.PathValue("tile") {
	case "tenants":
		var active, total int
		var mrr int64
		if err := c.db.QueryRow(`SELECT COALESCE(SUM(status='active'),0), COUNT(*), COALESCE(SUM(mrr_nok_minor),0) FROM tenants`).Scan(&active, &total, &mrr); err != nil {
			return nil, err
		}
		return map[string]any{"active": active, "total": total, "mrrNokMinor": mrr}, nil
	case "trials":
		until := now.Add(7 * 24 * time.Hour)
		var ending, trials int
		if err := c.db.QueryRow(`SELECT COALESCE(SUM(trial_ends_at<=?),0), COUNT(*) FROM tenants WHERE status='trial' AND trial_ends_at IS NOT NULL`, stamp(until)).Scan(&ending, &trials); err != nil {
			return nil, err
		}
		return map[string]any{"endingWithin7Days": ending, "trials": trials}, nil
	case "members":
		var active, total int
		if err := c.db.QueryRow(`SELECT COALESCE(SUM(active),0), COUNT(*) FROM users WHERE kind='member'`).Scan(&active, &total); err != nil {
			return nil, err
		}
		return map[string]any{"active": active, "total": total}, nil
	case "invitations":
		var pending, old int
		if err := c.db.QueryRow(`SELECT COUNT(*), COALESCE(SUM(created_at<=?),0) FROM invitations WHERE status='pending'`, stamp(now.Add(-3*24*time.Hour))).Scan(&pending, &old); err != nil {
			return nil, err
		}
		return map[string]any{"pending": pending, "pendingOverThreeDays": old}, nil
	}
	return nil, fail(404, "notFound", c.msgNotFound())
}
