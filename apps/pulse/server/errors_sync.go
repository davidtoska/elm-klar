package main

import (
	"database/sql"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Error groups (plan 3.1 `errors`, X14). A group is every log line of one fingerprint: one kind of failure in one
// service. The lines are the truth and leave after seven days, so the counters are read from them anew after each
// step: events is the number of lines that are kept now, never a sum that drifts.

type errorCounter struct {
	n, first, last int64
}

func errorCounters(db DB) (map[int64]errorCounter, error) {
	rows, err := db.Query(`SELECT fingerprint,COUNT(*),MIN(ts),MAX(ts) FROM logs WHERE fingerprint IS NOT NULL GROUP BY fingerprint`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := map[int64]errorCounter{}
	for rows.Next() {
		var f int64
		var c errorCounter
		if err = rows.Scan(&f, &c.n, &c.first, &c.last); err != nil {
			return nil, err
		}
		out[f] = c
	}
	return out, rows.Err()
}

// deployAt is the deploy in force of a service at a moment in Unix ms, or nil.
func deployAt(db DB, service, ts int64) (any, error) {
	var id int64
	err := db.QueryRow(`SELECT id FROM deploys WHERE service_id=? AND at<=? ORDER BY at DESC,id DESC LIMIT 1`, service, stamp(time.UnixMilli(ts))).Scan(&id)
	if err == sql.ErrNoRows {
		return nil, nil
	}
	return id, err
}

type storedGroup struct {
	id, service, finger int64
	status              string
	resolvedAt          sql.NullString
	next                bool
	assignee            sql.NullInt64
	title               string
	counted             errorCounter
}

func storedGroups(db DB) (map[int64]storedGroup, error) {
	rows, err := db.Query(`SELECT g.id,g.service_id,g.fingerprint,g.status,g.resolved_at,g.resolved_next,g.assignee_id,g.title,COALESCE(k.events,-1),COALESCE(k.last_seen,0)
		FROM error_groups g LEFT JOIN error_group_counters k ON k.group_id=g.id`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := map[int64]storedGroup{}
	for rows.Next() {
		var g storedGroup
		if err = rows.Scan(&g.id, &g.service, &g.finger, &g.status, &g.resolvedAt, &g.next, &g.assignee, &g.title, &g.counted.n, &g.counted.last); err != nil {
			return nil, err
		}
		out[g.finger] = g
	}
	return out, rows.Err()
}

// syncErrors brings the groups in step with the lines: a group for a fingerprint that is new, the counters of those
// that changed, and a resolved group back to unresolved when a line came after it was resolved. It never touches
// version (rule V): only a person's write does.
func syncErrors(db DB, now time.Time) error {
	var templates int
	if err := db.QueryRow(`SELECT COUNT(*) FROM error_templates`).Scan(&templates); err != nil || templates == 0 {
		return err
	}
	counts, err := errorCounters(db)
	if err != nil {
		return err
	}
	groups, err := storedGroups(db)
	if err != nil {
		return err
	}
	for finger, c := range counts {
		g, known := groups[finger]
		if !known {
			if g, err = insertGroup(db, finger, c); err != nil {
				return err
			}
		}
		if known && g.counted.n == c.n && g.counted.last == c.last {
			continue
		}
		if _, err = db.Exec(`INSERT INTO error_group_counters(group_id,events,last_seen) VALUES(?,?,?) ON CONFLICT(group_id) DO UPDATE SET events=excluded.events,last_seen=excluded.last_seen`, g.id, c.n, c.last); err != nil {
			return err
		}
		if g.status == "resolved" && c.last > g.counted.last {
			if err = regress(db, g, now); err != nil {
				return err
			}
		}
	}
	for finger, g := range groups {
		if _, seen := counts[finger]; !seen && g.counted.n != 0 {
			if _, err = db.Exec(`UPDATE error_group_counters SET events=0 WHERE group_id=?`, g.id); err != nil {
				return err
			}
		}
	}
	return nil
}

func insertGroup(db DB, finger int64, c errorCounter) (storedGroup, error) {
	g := storedGroup{service: finger / 100, finger: finger, status: "unresolved"}
	line := finger%100 - 1
	var template int64
	var culprit string
	err := db.QueryRow(`SELECT e.id,e.title,e.culprit FROM error_templates e JOIN services s ON s.id=? WHERE e.line_template=? ORDER BY e.language=s.language DESC,e.language LIMIT 1`, g.service, line).Scan(&template, &g.title, &culprit)
	if err != nil {
		return g, err
	}
	deploy, err := deployAt(db, g.service, c.first)
	if err != nil {
		return g, err
	}
	res, err := db.Exec(`INSERT INTO error_groups(fingerprint,service_id,template_id,title,culprit,level,first_seen,first_seen_deploy_id,status) VALUES(?,?,?,?,?,?,?,?,'unresolved')`,
		finger, g.service, template, g.title, culprit, logLevelNames[logTemplates[line].level], c.first, deploy)
	if err != nil {
		return g, err
	}
	g.id, err = res.LastInsertId()
	return g, err
}

// regress reopens a resolved group when a line came after the moment it counts from: when it was resolved, or the
// next deploy of the service after that ("resolve in next deploy"). It names the deploy in force and tells the assignee.
func regress(db DB, g storedGroup, now time.Time) error {
	from := g.resolvedAt.String
	if g.next {
		err := db.QueryRow(`SELECT at FROM deploys WHERE service_id=? AND at>? ORDER BY at,id LIMIT 1`, g.service, from).Scan(&from)
		if err == sql.ErrNoRows {
			return nil
		}
		if err != nil {
			return err
		}
	}
	var ts sql.NullInt64
	if err := db.QueryRow(`SELECT MIN(ts) FROM logs WHERE fingerprint=? AND ts>?`, g.finger, stampMillis(from)).Scan(&ts); err != nil || !ts.Valid {
		return err
	}
	deploy, err := deployAt(db, g.service, ts.Int64)
	if err != nil {
		return err
	}
	if _, err = db.Exec(`UPDATE error_groups SET status='unresolved',resolved_at=NULL,resolved_next=0,resolved_deploy_id=NULL WHERE id=?`, g.id); err != nil {
		return err
	}
	if _, err = db.Exec(`UPDATE error_group_counters SET regressed=1,regressed_at=?,regressed_deploy_id=? WHERE group_id=?`, ts.Int64, deploy, g.id); err != nil {
		return err
	}
	if !g.assignee.Valid {
		return nil
	}
	var service, tag string
	if err = db.QueryRow(`SELECT s.name,COALESCE((SELECT version_tag FROM deploys WHERE id=?),'') FROM services s WHERE s.id=?`, deploy, g.service).Scan(&service, &tag); err != nil {
		return err
	}
	params := map[string]any{"error": g.title, "service": service}
	if tag != "" {
		params["version"] = tag
	}
	return klar.Notify(db, now, klar.Notification{Kind: "error.regressed", Params: params, Entity: "error", EntityID: g.id}, g.assignee.Int64)
}
