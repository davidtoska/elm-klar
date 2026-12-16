package main

import (
	"database/sql"
	"encoding/json"
	"fmt"
	"time"
)

// Paging (plan 3.2, escalation): the steps of an incident's policy and the rows they write. These
// functions take a DB and a moment, not a request, so the ticker of S17 uses them as they are.
//
// escalation_level counts the steps taken. Step k pages level ((k-1) mod n)+1 of the policy's n levels;
// a policy with repeat r allows n*(r+1) steps. A level whose schedule has nobody on call is skipped
// (and says so in the timeline); the skip counts as a step.

type levelRec struct {
	Position  int
	Delay     int
	Kind      string
	Schedule  sql.NullInt64
	User      sql.NullInt64
	SchedName string
}

// policyLevels reads a policy's levels in order, and its repeat count.
func policyLevels(db DB, policyID int64) (levels []levelRec, repeat int, err error) {
	if err = db.QueryRow(`SELECT "repeat" FROM escalation_policies WHERE id=?`, policyID).Scan(&repeat); err != nil {
		return nil, 0, err
	}
	rows, err := db.Query(`SELECT l.position,l.delay_minutes,l.target_kind,l.schedule_id,l.user_id,COALESCE(s.name,'') FROM escalation_levels l LEFT JOIN schedules s ON s.id=l.schedule_id WHERE l.policy_id=? ORDER BY l.position`, policyID)
	if err != nil {
		return nil, 0, err
	}
	defer rows.Close()
	for rows.Next() {
		var l levelRec
		if err = rows.Scan(&l.Position, &l.Delay, &l.Kind, &l.Schedule, &l.User, &l.SchedName); err != nil {
			return nil, 0, err
		}
		levels = append(levels, l)
	}
	return levels, repeat, rows.Err()
}

// levelPerson is who a level pages at t: the person, or 0 for a gap (or an inactive person).
func levelPerson(db DB, l levelRec, t time.Time) (int64, error) {
	var uid int64
	switch {
	case l.Kind == "user" && l.User.Valid:
		uid = l.User.Int64
	case l.Schedule.Valid:
		sc, err := loadSchedule(db, l.Schedule.Int64, t)
		if err != nil {
			return 0, err
		}
		uid = sc.onCall(t).UserID
	}
	if uid == 0 {
		return 0, nil
	}
	var active int
	if err := db.QueryRow(`SELECT active FROM users WHERE id=?`, uid).Scan(&active); err != nil || active == 0 {
		return 0, nil
	}
	return uid, nil
}

func channelOf(step int) string {
	switch {
	case step <= 1:
		return "push"
	case step == 2:
		return "sms"
	}
	return "phone"
}

// addIncidentEvent appends one row to the timeline. actor is a user id or nil.
func addIncidentEvent(db DB, incidentID int64, at time.Time, kind string, actor any, body string, data any) (int64, error) {
	raw := "{}"
	if data != nil {
		b, err := json.Marshal(data)
		if err != nil {
			return 0, err
		}
		raw = string(b)
	}
	res, err := db.Exec(`INSERT INTO incident_events(incident_id,at,kind,actor_id,body_md,data_json) VALUES(?,?,?,?,?,?)`, incidentID, stamp(at), kind, actor, body, raw)
	if err != nil {
		return 0, err
	}
	return res.LastInsertId()
}

// pagePerson writes the page row, the timeline event and the person's notification.
func pagePerson(db DB, o *incidentOut, now time.Time, userID int64, level int, channel string, actor any, note string) (string, error) {
	var name string
	if err := db.QueryRow(`SELECT name FROM users WHERE id=?`, userID).Scan(&name); err != nil {
		return "", err
	}
	if _, err := db.Exec(`INSERT INTO pages(incident_id,user_id,level,channel,sent_at,result) VALUES(?,?,?,?,?,'sent')`, o.id, userID, level, channel, stamp(now)); err != nil {
		return "", err
	}
	body := fmt.Sprintf("Paged %s by %s", name, channel)
	if note != "" {
		body += ": " + note
	}
	if _, err := addIncidentEvent(db, o.id, now, "page", actor, body, map[string]any{"userId": userID, "level": level, "channel": channel}); err != nil {
		return "", err
	}
	_, err := db.Exec(`INSERT INTO notifications(user_id,kind,title,body,entity,entity_id,at) VALUES(?,'page',?,?,'incident',?,?)`,
		userID, "You are being paged: "+incidentLabel(o.Number), o.Title, fmt.Sprint(o.Number), stamp(now))
	return name, err
}

// escalateStep takes the next step of the incident's policy: it skips levels nobody covers, pages the
// first level somebody does, and sets next_escalation_at to now plus that level's delay. It returns
// the people paged (empty when the policy is used up or the incident has none). o is updated.
func escalateStep(db DB, o *incidentOut, now time.Time, actor any, keepTimer bool) ([]string, error) {
	if o.policyID == nil {
		return nil, nil
	}
	levels, repeat, err := policyLevels(db, *o.policyID)
	if err != nil || len(levels) == 0 {
		return nil, err
	}
	maxStep := len(levels) * (repeat + 1)
	first := o.EscalationLevel == 0
	for o.EscalationLevel < maxStep {
		o.EscalationLevel++
		step := o.EscalationLevel
		lv := levels[(step-1)%len(levels)]
		uid, err := levelPerson(db, lv, now)
		if err != nil {
			return nil, err
		}
		if uid == 0 {
			where := "nobody is on call"
			if lv.SchedName != "" {
				where = "nobody is on call on " + lv.SchedName
			}
			if _, err = addIncidentEvent(db, o.id, now, "escalate", actor, fmt.Sprintf("Level %d skipped: %s", lv.Position, where),
				map[string]any{"level": lv.Position, "step": step, "skipped": true, "schedule": lv.SchedName}); err != nil {
				return nil, err
			}
			continue
		}
		if !first {
			if _, err = addIncidentEvent(db, o.id, now, "escalate", actor, fmt.Sprintf("Escalated to level %d", lv.Position), map[string]any{"level": lv.Position, "step": step}); err != nil {
				return nil, err
			}
		}
		name, err := pagePerson(db, o, now, uid, lv.Position, channelOf(step), actor, "")
		if err != nil {
			return nil, err
		}
		next := any(stamp(now.Add(time.Duration(lv.Delay) * time.Minute)))
		if keepTimer {
			next = nil
		}
		if _, err = db.Exec(`UPDATE incidents SET escalation_level=?,next_escalation_at=? WHERE id=?`, step, next, o.id); err != nil {
			return nil, err
		}
		return []string{name}, nil
	}
	// Every step is used: stop the timer and say so.
	if _, err = db.Exec(`UPDATE incidents SET escalation_level=?,next_escalation_at=NULL WHERE id=?`, o.EscalationLevel, o.id); err != nil {
		return nil, err
	}
	_, err = addIncidentEvent(db, o.id, now, "escalate", actor, "No level has anyone left to page", map[string]any{"exhausted": true})
	return nil, err
}
