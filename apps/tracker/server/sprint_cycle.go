package main

import (
	"database/sql"
	"time"
)

// The sprint cycle's data rules (plan 5.3): membership rows written by every change of an issue's
// sprint, the daily counters, the freezing of the commitment at start and of the outcome at close.

// sprintState reads the state of a sprint ("" when it does not exist).
func sprintState(db DB, id int64) string {
	var st string
	_ = db.QueryRow(`SELECT state FROM sprints WHERE id=?`, id).Scan(&st)
	return st
}

// syncSprintMembership is called by writeIssueFields when an issue's sprint changed. A closed
// sprint's rows are never written again.
func syncSprintMembership(db DB, c *Ctx, issue int64, from, to sql.NullInt64) error {
	if from.Valid && to.Valid && from.Int64 == to.Int64 {
		return nil
	}
	at := stamp(c.Now())
	if from.Valid {
		switch sprintState(db, from.Int64) {
		case "planned":
			// Planning leaves no trace: only what is taken out after the start is removed scope.
			if _, err := db.Exec(`DELETE FROM sprint_issues WHERE sprint=? AND issue=?`, from.Int64, issue); err != nil {
				return err
			}
		case "active":
			if _, err := db.Exec(`UPDATE sprint_issues SET removed_at=?, outcome='removed' WHERE sprint=? AND issue=? AND removed_at=''`, at, from.Int64, issue); err != nil {
				return err
			}
		}
	}
	if to.Valid {
		if st := sprintState(db, to.Int64); st == "planned" || st == "active" {
			if _, err := db.Exec(`INSERT INTO sprint_issues(sprint,issue,added_at) VALUES(?,?,?)
 ON CONFLICT(sprint,issue) DO UPDATE SET removed_at='', outcome='', added_at=excluded.added_at`, to.Int64, issue, at); err != nil {
				return err
			}
		}
	}
	return nil
}

// ensureSprintRows gives every live issue of a planned or active sprint a membership row (seeded
// or older data may lack one).
func ensureSprintRows(db DB, c *Ctx, sprint int64) error {
	_, err := db.Exec(`INSERT OR IGNORE INTO sprint_issues(sprint,issue,added_at) SELECT ?,id,? FROM issues WHERE sprint=? AND deleted_at=''`, sprint, stamp(c.Now()), sprint)
	return err
}

// sprintCounters sums a sprint at this moment from its open membership rows and the live issues.
func sprintCounters(db DB, sprint int64) (sprintDay, error) {
	rows, err := db.Query(`SELECT i.estimate, COALESCE(ws.category,'todo')='done'
 FROM sprint_issues r JOIN issues i ON i.id=r.issue LEFT JOIN workflow_statuses ws ON ws.project=i.project AND ws.key=i.status
 WHERE r.sprint=? AND r.removed_at='' AND i.deleted_at=''`, sprint)
	if err != nil {
		return sprintDay{}, err
	}
	defer rows.Close()
	var members []sprintMember
	for rows.Next() {
		var m sprintMember
		if err = rows.Scan(&m.points, &m.done); err != nil {
			return sprintDay{}, err
		}
		members = append(members, m)
	}
	return sprintDayOf(members), rows.Err()
}

func writeSprintDay(db DB, sprint int64, day string) error {
	d, err := sprintCounters(db, sprint)
	if err != nil {
		return err
	}
	_, err = db.Exec(`INSERT OR REPLACE INTO sprint_days(sprint,day,remaining,completed,scope,open_issues) VALUES(?,?,?,?,?,?)`, sprint, day, d.remaining, d.completed, d.scope, d.open)
	return err
}

// snapshotDay writes sprint_days for a day for every active sprint whose dates include it. Running
// it twice for one day writes the same rows (the key is sprint and day).
func snapshotDay(db DB, day string) error {
	rows, err := db.Query(`SELECT id FROM sprints WHERE state='active' AND start_date<=? AND end_date>=?`, day, day)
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
		if err = writeSprintDay(db, id, day); err != nil {
			return err
		}
	}
	return nil
}

// catchUpSnapshots writes the days missing between the newest stored day and yesterday (Oslo), for
// every active sprint, and for every project's flow. Startup and the ticker call it.
func catchUpSnapshots(db DB, now time.Time) error {
	yesterday := osloDate(now.AddDate(0, 0, -1))
	if err := catchUpProjectDays(db, yesterday); err != nil {
		return err
	}
	rows, err := db.Query(`SELECT s.id, s.start_date, COALESCE((SELECT max(day) FROM sprint_days d WHERE d.sprint=s.id),'') FROM sprints s WHERE s.state='active'`)
	if err != nil {
		return err
	}
	type gap struct {
		id          int64
		start, last string
	}
	var gaps []gap
	for rows.Next() {
		var g gap
		if err = rows.Scan(&g.id, &g.start, &g.last); err != nil {
			rows.Close()
			return err
		}
		gaps = append(gaps, g)
	}
	rows.Close()
	for _, g := range gaps {
		from, ok := parseDate(g.start)
		if !ok {
			continue
		}
		if last, ok2 := parseDate(g.last); ok2 {
			from = last.AddDate(0, 0, 1)
		}
		for d := from; d.Format("2006-01-02") <= yesterday && d.Before(from.AddDate(0, 0, 60)); d = d.AddDate(0, 0, 1) {
			if err = snapshotDay(db, d.Format("2006-01-02")); err != nil {
				return err
			}
		}
	}
	return nil
}

// freezeCommitment stamps the rows present at start and stores the commitment on the sprint.
func freezeCommitment(db DB, c *Ctx, sprint int64) (points, issues int, err error) {
	if err = ensureSprintRows(db, c, sprint); err != nil {
		return
	}
	// Rows of issues taken out while the sprint was planned, written before planning left no trace.
	if _, err = db.Exec(`DELETE FROM sprint_issues WHERE sprint=? AND removed_at<>''`, sprint); err != nil {
		return
	}
	if _, err = db.Exec(`UPDATE sprint_issues SET committed=1, points_at_start=COALESCE((SELECT estimate FROM issues WHERE id=issue),0) WHERE sprint=? AND removed_at=''`, sprint); err != nil {
		return
	}
	err = db.QueryRow(`SELECT COALESCE(sum(points_at_start),0), count(*) FROM sprint_issues WHERE sprint=? AND committed=1`, sprint).Scan(&points, &issues)
	return
}

// freezeOutcome sets the outcome and the end points of every open row at close.
func freezeOutcome(db DB, sprint int64) (completedPoints int, err error) {
	_, err = db.Exec(`UPDATE sprint_issues SET
 points_at_end=COALESCE((SELECT estimate FROM issues WHERE id=issue),0),
 outcome=CASE WHEN EXISTS(SELECT 1 FROM issues i JOIN workflow_statuses ws ON ws.project=i.project AND ws.key=i.status WHERE i.id=issue AND ws.category='done') THEN 'completed' ELSE 'carried' END
 WHERE sprint=? AND removed_at=''`, sprint)
	if err != nil {
		return
	}
	err = db.QueryRow(`SELECT COALESCE(sum(points_at_end),0) FROM sprint_issues WHERE sprint=? AND outcome='completed'`, sprint).Scan(&completedPoints)
	return
}

// notifySprint tells the people who work in a sprint (assignees and reporters of its issues); not a
// customer, who has no sprint pages.
func notifySprint(db DB, c *Ctx, kind string, sp *SprintRow) error {
	rows, err := db.Query(`SELECT i.assignee FROM sprint_issues r JOIN issues i ON i.id=r.issue WHERE r.sprint=? AND i.assignee IS NOT NULL UNION SELECT i.reporter FROM sprint_issues r JOIN issues i ON i.id=r.issue JOIN users u ON u.id=i.reporter WHERE r.sprint=? AND u.role<>'guest'`, sp.ID, sp.ID)
	if err != nil {
		return err
	}
	var who []int64
	for rows.Next() {
		var u int64
		if err = rows.Scan(&u); err != nil {
			rows.Close()
			return err
		}
		who = append(who, u)
	}
	rows.Close()
	seen := map[int64]bool{c.User.ID: true}
	for _, u := range who {
		if seen[u] {
			continue
		}
		seen[u] = true
		var off int
		_ = db.QueryRow(`SELECT count(*) FROM notification_settings WHERE user=? AND kind=? AND enabled=0`, u, kind).Scan(&off)
		if off > 0 {
			continue
		}
		if _, err = db.Exec(`INSERT INTO notifications(user,kind,issue,actor,title,body,at) VALUES(?,?,NULL,?,?,?,?)`, u, kind, c.User.ID, sp.Name, sp.ProjectKey, stamp(c.Now())); err != nil {
			return err
		}
	}
	return nil
}
