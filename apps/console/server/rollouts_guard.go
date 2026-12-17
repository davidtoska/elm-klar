package main

import (
	"math/rand/v2"
	"time"
)

// The guard of a rollout (E4): over the last 24 hours it compares the API error share and the webhook
// failure share of the tenants the rollout exposes with those it does not, and pauses a rollout whose
// exposed share is more than twice the other.

const (
	guardWindow        = 24 * time.Hour
	guardEvery         = 10 * time.Minute
	guardMinRequests   = 20
	guardMinDeliveries = 10
	guardMinBad        = 3
)

type healthSide struct {
	Tenants      int     `json:"tenants"`
	Requests     int     `json:"requests"`
	Errors       int     `json:"errors"`
	ErrorShare   float64 `json:"errorShare"`
	Deliveries   int     `json:"deliveries"`
	Failures     int     `json:"failures"`
	FailureShare float64 `json:"failureShare"`
}

func (h *healthSide) finish() {
	if h.Requests > 0 {
		h.ErrorShare = float64(h.Errors) / float64(h.Requests)
	}
	if h.Deliveries > 0 {
		h.FailureShare = float64(h.Failures) / float64(h.Deliveries)
	}
}

// rolloutHealth splits the tenants into exposed (bucket under the percentage, the sticky rule of F2)
// and not, and sums the last 24 hours of each.
func rolloutHealth(db DB, r *rolloutRow, now time.Time) (exposed, other healthSide, err error) {
	pct := float64(r.percent())
	side := map[int64]*healthSide{}
	rows, err := db.Query(`SELECT id,slug FROM tenants`)
	if err != nil {
		return
	}
	for rows.Next() {
		var id int64
		var slug string
		if err = rows.Scan(&id, &slug); err != nil {
			_ = rows.Close()
			return
		}
		if bucketOf(r.Salt, slug) < pct {
			side[id] = &exposed
		} else {
			side[id] = &other
		}
		side[id].Tenants++
	}
	if err = rows.Err(); err != nil {
		return
	}
	_ = rows.Close()
	since := stamp(now.Add(-guardWindow))
	sum := func(query string, add func(h *healthSide, n, bad int)) error {
		rs, err := db.Query(query, since)
		if err != nil {
			return err
		}
		defer func() { _ = rs.Close() }()
		for rs.Next() {
			var id int64
			var n, bad int
			if err := rs.Scan(&id, &n, &bad); err != nil {
				return err
			}
			if h := side[id]; h != nil {
				add(h, n, bad)
			}
		}
		return rs.Err()
	}
	if err = sum(`SELECT tenant_id,COUNT(*),COALESCE(SUM(status>=500),0) FROM api_requests WHERE at>=? GROUP BY tenant_id`,
		func(h *healthSide, n, bad int) { h.Requests += n; h.Errors += bad }); err != nil {
		return
	}
	if err = sum(`SELECT tenant_id,COUNT(*),COALESCE(SUM(status='failed'),0) FROM deliveries WHERE created_at>=? GROUP BY tenant_id`,
		func(h *healthSide, n, bad int) { h.Deliveries += n; h.Failures += bad }); err != nil {
		return
	}
	exposed.finish()
	other.finish()
	return
}

// guardReason says what makes the guard pause: "api", "webhooks", or "" when the rollout is healthy.
func guardReason(exposed, other healthSide) string {
	switch {
	case exposed.Requests >= guardMinRequests && exposed.Errors >= guardMinBad && exposed.ErrorShare > 2*other.ErrorShare:
		return "api"
	case exposed.Deliveries >= guardMinDeliveries && exposed.Failures >= guardMinBad && exposed.FailureShare > 2*other.FailureShare:
		return "webhooks"
	}
	return ""
}

const kindRolloutPaused = "rolloutPausedByGuard" // params name (the flag key) and reason (api or webhooks)

// stepRolloutGuard is the housekeeping step: each running rollout is looked at every ten minutes.
func stepRolloutGuard(db DB, now time.Time, _ *rand.Rand) error {
	rows, err := db.Query(`SELECT `+rolloutColumns+` FROM `+rolloutFrom+` WHERE r.status='running' AND (r.guard_checked_at IS NULL OR r.guard_checked_at<=?) ORDER BY r.id`, stamp(now.Add(-guardEvery)))
	if err != nil {
		return err
	}
	var due []*rolloutRow
	for rows.Next() {
		r, err := scanRollout(rows)
		if err != nil {
			_ = rows.Close()
			return err
		}
		due = append(due, r)
	}
	if err := rows.Err(); err != nil {
		_ = rows.Close()
		return err
	}
	_ = rows.Close()
	for _, r := range due {
		exposed, other, err := rolloutHealth(db, r, now)
		if err != nil {
			return err
		}
		reason := guardReason(exposed, other)
		if reason == "" {
			if _, err := db.Exec(`UPDATE rollouts SET guard_checked_at=? WHERE id=?`, stamp(now), r.ID); err != nil {
				return err
			}
			continue
		}
		if _, err := db.Exec(`UPDATE rollouts SET status='paused',paused_by_guard=1,guard_checked_at=?,version=version+1 WHERE id=?`, stamp(now), r.ID); err != nil {
			return err
		}
		if err := insertAudit(db, now, systemRow(auditRow{Action: "rollout.guardPause", Entity: "rollout", EntityID: r.ID,
			Summary: "The guard paused the rollout of " + r.FlagKey + " in " + r.Env + ": " + reason + " errors"}), "", "", ""); err != nil {
			return err
		}
		if r.OwnerID != 0 {
			if err := notify(db, now, r.OwnerID, kindRolloutPaused, map[string]any{"name": r.FlagKey, "reason": reason}, "rollout", r.ID, 0); err != nil {
				return err
			}
		}
	}
	return nil
}
