package main

// notify writes one notification for each receiver, in the caller's transaction. Never to the
// actor, never for a kind the receiver switched off in notification_settings, and never to someone
// who may not see the issue (a customer mentioned on another customer's request).
func notify(db DB, c *Ctx, kind string, issue int64, key, title string, receivers []int64) error {
	seen := map[int64]bool{c.User.ID: true}
	for _, u := range receivers {
		if seen[u] {
			continue
		}
		seen[u] = true
		var off int
		_ = db.QueryRow(`SELECT count(*) FROM notification_settings WHERE user=? AND kind=? AND enabled=0`, u, kind).Scan(&off)
		if off > 0 || !mayRead(db, u, issue) {
			continue
		}
		if _, err := db.Exec(`INSERT INTO notifications(user,kind,issue,actor,title,body,at) VALUES(?,?,?,?,?,?,?)`,
			u, kind, issue, c.User.ID, title, key, stamp(c.Now())); err != nil {
			return err
		}
	}
	return nil
}

// movedTo stands between the key and the new place in the title of a "change".
const movedTo = " moved to "

// statusName is the project's name for a status key; a key it does not have is answered as it is.
func statusName(db DB, project int64, key string) string {
	name := key
	_ = db.QueryRow(`SELECT name FROM workflow_statuses WHERE project=? AND key=?`, project, key).Scan(&name)
	return name
}

// watchersAndOwners are the watchers plus the reporter and the assignee (they watch automatically).
func watchersAndOwners(db DB, issue int64) ([]int64, error) {
	rows, err := db.Query(`SELECT user FROM watchers WHERE issue=? UNION SELECT reporter FROM issues WHERE id=? UNION SELECT assignee FROM issues WHERE id=? AND assignee IS NOT NULL`, issue, issue, issue)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []int64
	for rows.Next() {
		var u int64
		if err = rows.Scan(&u); err != nil {
			return nil, err
		}
		out = append(out, u)
	}
	return out, rows.Err()
}

func watchersOnly(db DB, issue int64) ([]int64, error) {
	rows, err := db.Query(`SELECT user FROM watchers WHERE issue=?`, issue)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []int64
	for rows.Next() {
		var u int64
		if err = rows.Scan(&u); err != nil {
			return nil, err
		}
		out = append(out, u)
	}
	return out, rows.Err()
}

// notifyAfterWrite is called by writeIssueFields: assignment, a status change of a watched
// issue, and a blocker closed (the last open blocker of an issue).
func notifyAfterWrite(db DB, c *Ctx, before, rec *issueRec) error {
	if rec.Assignee.Valid && rec.Assignee != before.Assignee {
		if err := notify(db, c, "assigned", rec.ID, rec.key(), rec.key()+" was assigned to you", []int64{rec.Assignee.Int64}); err != nil {
			return err
		}
	}
	if before.Status == rec.Status {
		return nil
	}
	ws, err := watchersOnly(db, rec.ID)
	if err != nil {
		return err
	}
	if err = notify(db, c, "change", rec.ID, rec.key(), rec.key()+movedTo+statusName(db, rec.Project, rec.Status), ws); err != nil {
		return err
	}
	catBefore, _ := statusCategory(db, rec.Project, before.Status)
	catAfter, _ := statusCategory(db, rec.Project, rec.Status)
	if catAfter != "done" || catBefore == "done" {
		return nil
	}
	rows, err := db.Query(`SELECT l.target FROM issue_links l WHERE l.source=? AND l.kind='blocks'`, rec.ID)
	if err != nil {
		return err
	}
	var targets []int64
	for rows.Next() {
		var t int64
		if err = rows.Scan(&t); err != nil {
			rows.Close()
			return err
		}
		targets = append(targets, t)
	}
	rows.Close()
	for _, t := range targets {
		var n int
		if err = db.QueryRow(`SELECT count(*) FROM issue_links l JOIN issues b ON b.id=l.source JOIN workflow_statuses w ON w.project=b.project AND w.key=b.status WHERE l.target=? AND l.kind='blocks' AND w.category<>'done' AND b.deleted_at=''`, t).Scan(&n); err != nil {
			return err
		}
		if n > 0 {
			continue
		}
		all, err := watchersOnly(db, t)
		if err != nil {
			return err
		}
		var tw []int64
		for _, u := range all {
			if mayRead(db, u, rec.ID) { // the sentence names the blocker
				tw = append(tw, u)
			}
		}
		if err = notify(db, c, "blocker", t, rec.key(), "A blocker of this issue is closed: "+rec.key(), tw); err != nil {
			return err
		}
	}
	return nil
}
