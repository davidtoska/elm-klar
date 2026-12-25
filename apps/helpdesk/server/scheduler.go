package main

import (
	"context"
	"encoding/json"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// The scheduler (plan section 3): one goroutine that always runs, with or without
// --simulate. Every minute it calls runScheduled in its own write transaction. No read
// route writes; the ticker (slice S19) only makes customer and colleague activity.
//
// For now it holds the SLA sweep: a running clock that passes its due time is stamped once,
// and a clock that becomes at risk is announced once per due time. The announcements are
// audit rows by "System" until ticket_events exists (slice S10).

// scheduleEvery is the pause between two passes.
const scheduleEvery = time.Minute

func (s *Server) runScheduler(ctx context.Context) {
	tick := time.NewTicker(scheduleEvery)
	defer tick.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-tick.C:
			s.sweepOnce()
		}
	}
}

// sweepOnce runs one pass in a transaction; a failed pass is rolled back and tried again
// at the next tick.
func (s *Server) sweepOnce() {
	tx, err := s.store.db.Begin()
	if err != nil {
		return
	}
	if err = runScheduled(tx, s.now()); err != nil {
		tx.Rollback()
		return
	}
	_ = tx.Commit()
}

// systemAudit is an audit row that no request wrote, with what it changed.
func systemAudit(db DB, now time.Time, action string, ticket int64, summary string, changes ...klar.Change) error {
	detail := "{}"
	if len(changes) > 0 {
		raw, err := json.Marshal(map[string]any{"changes": changes})
		if err != nil {
			return err
		}
		detail = string(raw)
	}
	_, err := db.Exec(`INSERT INTO klar_audit(at,user_id,user_name,action,entity,entity_id,summary,detail) VALUES(?,NULL,'System',?,?,?,?,?)`,
		stamp(now), action, "ticket", ticket, summary, detail)
	return err
}

// runScheduled is one pass. Tests call it directly with a fixed clock.
func runScheduled(db DB, now time.Time) error {
	if err := sweepSLA(db, now); err != nil {
		return err
	}
	if err := wakeSnoozed(db, now); err != nil {
		return err
	}
	if err := dropOldUploads(db, now); err != nil {
		return err
	}
	if err := dropOldImports(db, now); err != nil {
		return err
	}
	due, err := timeRulesDue(db, now)
	if err != nil || !due {
		return err
	}
	return runTimeRules(db, now)
}

func sweepSLA(db DB, now time.Time) error {
	n := stamp(now)
	type cand struct {
		id                                                      int64
		status, waitingOn, firstResp                            string
		frDue, resDue, nextDue, riskAt, seen, frStamp, resStamp string
	}
	var found []cand
	rows, err := db.Query(`SELECT id,status,waiting_on,COALESCE(first_responded_at,''),first_response_due,resolution_due,next_due_at,at_risk_at,at_risk_seen_due,
	  first_response_breached_at,resolution_breached_at FROM tickets t WHERE `+activeSQL+` AND next_due_at<=?
	  UNION SELECT id,status,waiting_on,COALESCE(first_responded_at,''),first_response_due,resolution_due,next_due_at,at_risk_at,at_risk_seen_due,
	  first_response_breached_at,resolution_breached_at FROM tickets t WHERE `+activeSQL+` AND at_risk_at<=? ORDER BY id`, n, n)
	if err != nil {
		return err
	}
	for rows.Next() {
		var c cand
		if err = rows.Scan(&c.id, &c.status, &c.waitingOn, &c.firstResp, &c.frDue, &c.resDue, &c.nextDue, &c.riskAt, &c.seen, &c.frStamp, &c.resStamp); err != nil {
			rows.Close()
			return err
		}
		found = append(found, c)
	}
	if err = rows.Err(); err != nil {
		rows.Close()
		return err
	}
	rows.Close()
	for _, c := range found {
		if c.firstResp == "" && c.frStamp == "" && c.frDue <= n {
			if _, err = db.Exec(`UPDATE tickets SET first_response_breached_at=? WHERE id=?`, c.frDue, c.id); err != nil {
				return err
			}
			if err = systemAudit(db, now, "ticket.slaBreached", c.id, "First response is overdue"); err != nil {
				return err
			}
			if err = notifyTicket(db, now, c.id, 0, "slaBreached", "firstResponse"); err != nil {
				return err
			}
			if err = addEvent(db, c.id, now, actor{}, "sla.breached", "", "firstResponse", ""); err != nil {
				return err
			}
			if err = runTriggers(db, now, "sla.breached", c.id, lastEventID(db, c.id)); err != nil {
				return err
			}
		}
		if !isPaused(c.status, c.waitingOn) && c.resStamp == "" && c.resDue <= n {
			if _, err = db.Exec(`UPDATE tickets SET resolution_breached_at=? WHERE id=?`, c.resDue, c.id); err != nil {
				return err
			}
			if err = systemAudit(db, now, "ticket.slaBreached", c.id, "Resolution is overdue"); err != nil {
				return err
			}
			if err = notifyTicket(db, now, c.id, 0, "slaBreached", "resolution"); err != nil {
				return err
			}
			if err = addEvent(db, c.id, now, actor{}, "sla.breached", "", "resolution", ""); err != nil {
				return err
			}
			if err = runTriggers(db, now, "sla.breached", c.id, lastEventID(db, c.id)); err != nil {
				return err
			}
		}
		if c.riskAt <= n && c.nextDue > n && c.seen != c.nextDue {
			if _, err = db.Exec(`UPDATE tickets SET at_risk_seen_due=? WHERE id=?`, c.nextDue, c.id); err != nil {
				return err
			}
			if err = systemAudit(db, now, "ticket.slaAtRisk", c.id, "A clock is about to run out"); err != nil {
				return err
			}
			if err = addEvent(db, c.id, now, actor{}, "sla.atRisk", "", "", ""); err != nil {
				return err
			}
			if err = runTriggers(db, now, "sla.atRisk", c.id, lastEventID(db, c.id)); err != nil {
				return err
			}
		}
	}
	return nil
}
