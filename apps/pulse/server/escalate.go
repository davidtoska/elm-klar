package main

import (
	"time"
)

// Steps 5 and 6 of a tick (plan 5.4): escalation when nobody answered, and the simulated responders.
// Both take a DB and a moment. Rule V: neither bumps a version.

const personQuiet = 10 * time.Minute

// escalateDue pages the next level of every triggered incident whose timer has run out. When the
// incident has used its last step escalateStep says so in the timeline and stops the timer.
func escalateDue(db DB, now time.Time) error {
	rows, err := db.Query(`SELECT id FROM incidents WHERE status='triggered' AND next_escalation_at IS NOT NULL AND next_escalation_at<=? ORDER BY next_escalation_at, id`, stamp(now))
	if err != nil {
		return err
	}
	var ids []int64
	for rows.Next() {
		var id int64
		if err = rows.Scan(&id); err != nil {
			rows.Close()
			return err
		}
		ids = append(ids, id)
	}
	rows.Close()
	for _, id := range ids {
		o, err := loadIncidentByID(db, id)
		if err != nil {
			return err
		}
		if _, err = escalateStep(db, &o, now, nil, false); err != nil {
			return err
		}
	}
	return nil
}

// roll is a stable number 0..99 for an id, so a simulated person answers the same way on every tick.
func roll(id int64, salt uint64) int {
	h := (uint64(id) + salt) * 2654435761
	return int((h >> 7) % 100)
}

// recentPersonAction is true when a demo user (a real person) did something on the incident lately.
func recentPersonAction(db DB, incidentID int64, now time.Time) (bool, error) {
	var n int
	err := db.QueryRow(`SELECT COUNT(*) FROM incident_events e JOIN users u ON u.id=e.actor_id WHERE e.incident_id=? AND u.password_hash<>'' AND e.at>? AND e.kind NOT IN('page','escalate')`,
		incidentID, stamp(now.Add(-personQuiet))).Scan(&n)
	return n > 0, err
}

// simulateResponders makes the seeded people who are not demo users answer: a page they got is
// acknowledged 1 to 6 minutes later with probability 0.85, and an incident they hold is resolved 5 to
// 20 minutes after its fault episode ends.
func simulateResponders(db DB, now time.Time) error {
	type pg struct {
		id, incident, user int64
		name               string
	}
	rows, err := db.Query(`SELECT p.id,p.incident_id,p.user_id,u.name FROM pages p JOIN incidents i ON i.id=p.incident_id JOIN users u ON u.id=p.user_id
WHERE i.status='triggered' AND p.acked_at IS NULL AND u.password_hash='' AND u.active=1 AND p.sent_at<=? ORDER BY p.id`, stamp(now.Add(-time.Minute)))
	if err != nil {
		return err
	}
	var pages []pg
	for rows.Next() {
		var p pg
		if err = rows.Scan(&p.id, &p.incident, &p.user, &p.name); err != nil {
			rows.Close()
			return err
		}
		pages = append(pages, p)
	}
	rows.Close()
	for _, p := range pages {
		var sent string
		var status string
		if err = db.QueryRow(`SELECT p.sent_at,i.status FROM pages p JOIN incidents i ON i.id=p.incident_id WHERE p.id=?`, p.id).Scan(&sent, &status); err != nil {
			return err
		}
		if status != "triggered" || roll(p.id, 1) >= 85 {
			continue
		}
		if now.Sub(parseStamp(sent)) < time.Duration(1+roll(p.id, 2)%6)*time.Minute {
			continue
		}
		if busy, err := recentPersonAction(db, p.incident, now); err != nil || busy {
			if err != nil {
				return err
			}
			continue
		}
		if _, err = db.Exec(`UPDATE incidents SET status='acknowledged',acked_at=?,acked_by=?,next_escalation_at=NULL WHERE id=?`, stamp(now), p.user, p.incident); err != nil {
			return err
		}
		if _, err = db.Exec(`UPDATE pages SET acked_at=? WHERE incident_id=? AND user_id=? AND acked_at IS NULL`, stamp(now), p.incident, p.user); err != nil {
			return err
		}
		if _, err = addIncidentEvent(db, p.incident, now, "ack", p.user, p.name+" acknowledged the incident", map[string]any{"userId": p.user, "simulated": true}); err != nil {
			return err
		}
		var number int64
		if err = db.QueryRow(`SELECT number FROM incidents WHERE id=?`, p.incident).Scan(&number); err != nil {
			return err
		}
		if err = systemAudit(db, now, p.user, "incident.ack", "incident", fmtID(number), p.name+" acknowledged "+incidentLabel(number)); err != nil {
			return err
		}
	}
	return resolveEnded(db, now)
}

// resolveEnded resolves incidents held by a simulated person once their episode has been over for 5 to 20 minutes.
func resolveEnded(db DB, now time.Time) error {
	rows, err := db.Query(`SELECT i.id,i.number,i.acked_by,u.name,x.ended_at FROM incidents i JOIN fault_episodes x ON x.id=i.episode_id JOIN users u ON u.id=i.acked_by
WHERE i.status IN('acknowledged','mitigated') AND x.ended_at IS NOT NULL AND x.ended_at<=? AND u.password_hash='' ORDER BY i.id`, stamp(now.Add(-5*time.Minute)))
	if err != nil {
		return err
	}
	type due struct {
		id, number, user int64
		name, ended      string
	}
	var list []due
	for rows.Next() {
		var d due
		if err = rows.Scan(&d.id, &d.number, &d.user, &d.name, &d.ended); err != nil {
			rows.Close()
			return err
		}
		list = append(list, d)
	}
	rows.Close()
	for _, d := range list {
		if now.Sub(parseStamp(d.ended)) < time.Duration(5+roll(d.id, 3)%16)*time.Minute {
			continue
		}
		if busy, err := recentPersonAction(db, d.id, now); err != nil || busy {
			if err != nil {
				return err
			}
			continue
		}
		if left, err := firingAlerts(db, d.id); err != nil || left > 0 {
			if err != nil {
				return err
			}
			continue
		}
		if _, err = db.Exec(`UPDATE incidents SET status='resolved',resolved_at=?,next_escalation_at=NULL WHERE id=?`, stamp(now), d.id); err != nil {
			return err
		}
		if _, err = addIncidentEvent(db, d.id, now, "status", d.user, "Resolved", map[string]any{"to": "resolved", "simulated": true}); err != nil {
			return err
		}
		if err = systemAudit(db, now, d.user, "incident.resolve", "incident", fmtID(d.number), d.name+" resolved "+incidentLabel(d.number)); err != nil {
			return err
		}
	}
	return nil
}
