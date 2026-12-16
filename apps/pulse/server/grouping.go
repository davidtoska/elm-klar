package main

import (
	"database/sql"
	"errors"
	"fmt"
	"time"
)

// Rule G (plan 3.2, 5.4): a firing alert whose rule has action "page" joins an open incident, reopens a
// recently resolved one, or opens a new one. The functions take a DB and a moment so the evaluator calls
// them inside the tick's transaction. Rule V: nothing here bumps a version.

const reopenByAlertWindow = 30 * time.Minute

// loadIncidentByID reads one incident row by its id.
func loadIncidentByID(db DB, id int64) (incidentOut, error) {
	return scanIncident(db.QueryRow(`SELECT `+incidentColumns+` FROM `+incidentFrom+` WHERE i.id=?`, id))
}

// linkAlert ties a firing event to an incident and says so in the timeline.
func linkAlert(db DB, incidentID, eventID int64, now time.Time, text string, extra map[string]any) error {
	if _, err := db.Exec(`INSERT OR IGNORE INTO incident_alerts(incident_id,alert_event_id) VALUES(?,?)`, incidentID, eventID); err != nil {
		return err
	}
	if _, err := db.Exec(`UPDATE alert_events SET incident_id=? WHERE id=?`, incidentID, eventID); err != nil {
		return err
	}
	data := map[string]any{"alertEventId": eventID}
	for k, v := range extra {
		data[k] = v
	}
	_, err := addIncidentEvent(db, incidentID, now, "alert", nil, text, data)
	return err
}

// groupAlert applies rule G to the firing event eventID of (ruleID, serviceID).
func groupAlert(db DB, now time.Time, eventID, ruleID, serviceID int64) error {
	var action, ruleName string
	var sev sql.NullString
	if err := db.QueryRow(`SELECT action,name,incident_severity FROM alert_rules WHERE id=?`, ruleID).Scan(&action, &ruleName, &sev); err != nil {
		return err
	}
	if action != "page" {
		return nil
	}
	var svcName string
	var svcPolicy sql.NullInt64
	var teamID int64
	if err := db.QueryRow(`SELECT name,policy_id,team_id FROM services WHERE id=?`, serviceID).Scan(&svcName, &svcPolicy, &teamID); err != nil {
		return err
	}
	text := ruleName + " is firing on " + svcName
	sys, _ := systemUser(db)

	// (1) join an open incident that has the service, or a critical dependency of it (one hop)
	var id int64
	err := db.QueryRow(`SELECT i.id FROM incidents i WHERE i.status<>'resolved' AND i.merged_into_id IS NULL AND EXISTS(
SELECT 1 FROM incident_services x WHERE x.incident_id=i.id AND (x.service_id=? OR x.service_id IN (SELECT depends_on_id FROM service_dependencies WHERE service_id=? AND critical=1)))
ORDER BY i.opened_at, i.id LIMIT 1`, serviceID, serviceID).Scan(&id)
	if err == nil {
		if _, err = db.Exec(`INSERT OR IGNORE INTO incident_services(incident_id,service_id) VALUES(?,?)`, id, serviceID); err != nil {
			return err
		}
		return linkAlert(db, id, eventID, now, text, map[string]any{"rule": ruleName, "service": svcName, "joined": true})
	}
	if !errors.Is(err, sql.ErrNoRows) {
		return err
	}

	// (2) reopen an incident of the same rule and service resolved less than 30 minutes ago
	err = db.QueryRow(`SELECT i.id FROM incidents i WHERE i.status='resolved' AND i.merged_into_id IS NULL AND i.resolved_at>? AND EXISTS(
SELECT 1 FROM incident_alerts ia JOIN alert_events e ON e.id=ia.alert_event_id WHERE ia.incident_id=i.id AND e.rule_id=? AND e.service_id=?)
ORDER BY i.resolved_at DESC, i.id DESC LIMIT 1`, stamp(now.Add(-reopenByAlertWindow)), ruleID, serviceID).Scan(&id)
	if err == nil {
		if _, err = db.Exec(`UPDATE incidents SET status='triggered',resolved_at=NULL,mitigated_at=NULL,acked_at=NULL,acked_by=NULL,escalation_level=0,next_escalation_at=NULL WHERE id=?`, id); err != nil {
			return err
		}
		if _, err = addIncidentEvent(db, id, now, "reopen", nil, "Reopened: "+text, map[string]any{"by": "alert"}); err != nil {
			return err
		}
		if err = linkAlert(db, id, eventID, now, text, map[string]any{"rule": ruleName, "service": svcName}); err != nil {
			return err
		}
		o, err := loadIncidentByID(db, id)
		if err != nil {
			return err
		}
		if _, err = escalateStep(db, &o, now, nil, false); err != nil {
			return err
		}
		return systemAudit(db, now, sys, "incident.reopen", "incident", fmtID(o.Number), incidentLabel(o.Number)+" was reopened by "+ruleName)
	}
	if !errors.Is(err, sql.ErrNoRows) {
		return err
	}

	// (3) open a new incident
	policy := svcPolicy
	if !policy.Valid {
		_ = db.QueryRow(`SELECT id FROM escalation_policies WHERE team_id=? ORDER BY id LIMIT 1`, teamID).Scan(&policy)
	}
	var pol any
	if policy.Valid {
		pol = policy.Int64
	}
	var episode any
	var eid int64
	if db.QueryRow(`SELECT id FROM fault_episodes WHERE service_id=? AND ended_at IS NULL AND started_at<=? ORDER BY started_at DESC, id DESC LIMIT 1`, serviceID, stamp(now)).Scan(&eid) == nil {
		episode = eid
	}
	severity := "sev3"
	if sev.Valid {
		severity = sev.String
	}
	number, err := nextNumber(db, "incident", 1000)
	if err != nil {
		return err
	}
	res, err := db.Exec(`INSERT INTO incidents(number,title,severity,status,service_id,policy_id,summary_md,source,customer_impact,opened_at,episode_id) VALUES(?,?,?,'triggered',?,?,?,'alert',?,?,?)`,
		number, ruleName+" on "+svcName, severity, serviceID, pol, "", severity == "sev1" || severity == "sev2", stamp(now), episode)
	if err != nil {
		return err
	}
	id, _ = res.LastInsertId()
	if _, err = db.Exec(`INSERT INTO incident_services(incident_id,service_id) VALUES(?,?)`, id, serviceID); err != nil {
		return err
	}
	if _, err = addIncidentEvent(db, id, now, "opened", nil, "Opened by alert: "+text, map[string]any{"source": "alert", "severity": severity}); err != nil {
		return err
	}
	if err = linkAlert(db, id, eventID, now, text, map[string]any{"rule": ruleName, "service": svcName}); err != nil {
		return err
	}
	o, err := loadIncidentByID(db, id)
	if err != nil {
		return err
	}
	if _, err = escalateStep(db, &o, now, nil, false); err != nil {
		return err
	}
	return systemAudit(db, now, sys, "incident.open", "incident", fmtID(number), fmt.Sprintf("%s was opened by %s", incidentLabel(number), ruleName))
}

// alertRecovered writes the recovery into the timeline of every unresolved incident that has the pair's
// alert, and says "All n alerts have recovered" when the last of them has.
func alertRecovered(db DB, now time.Time, ruleID, serviceID int64) error {
	rows, err := db.Query(`SELECT DISTINCT i.id FROM incidents i JOIN incident_alerts ia ON ia.incident_id=i.id JOIN alert_events e ON e.id=ia.alert_event_id
WHERE i.status<>'resolved' AND e.rule_id=? AND e.service_id=?`, ruleID, serviceID)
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
	var name, svc string
	_ = db.QueryRow(`SELECT name FROM alert_rules WHERE id=?`, ruleID).Scan(&name)
	_ = db.QueryRow(`SELECT name FROM services WHERE id=?`, serviceID).Scan(&svc)
	for _, id := range ids {
		if _, err = addIncidentEvent(db, id, now, "recovered", nil, name+" has recovered on "+svc, map[string]any{"ruleId": ruleID, "serviceId": serviceID}); err != nil {
			return err
		}
		left, err := firingAlerts(db, id)
		if err != nil {
			return err
		}
		if left > 0 {
			continue
		}
		var total int
		if err = db.QueryRow(`SELECT COUNT(DISTINCT e.rule_id||'/'||e.service_id) FROM incident_alerts ia JOIN alert_events e ON e.id=ia.alert_event_id WHERE ia.incident_id=?`, id).Scan(&total); err != nil {
			return err
		}
		body := fmt.Sprintf("All %d alerts have recovered", total)
		if total == 1 {
			body = "The alert has recovered"
		}
		if _, err = addIncidentEvent(db, id, now, "recovered", nil, body, map[string]any{"all": true, "count": total}); err != nil {
			return err
		}
	}
	return nil
}
