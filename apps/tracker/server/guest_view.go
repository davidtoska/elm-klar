package main

import "database/sql"

// What a customer may learn beside their own requests (plan section 2): the team's numbers, sprints,
// board and reports need report.read, which no customer has, and what a customer's own pages read
// (the projects of the request form, the sprint names of a filter) is narrowed here.

// guestPeople are the people on the issues the guest may see, and the guest.
func guestPeople(c *Ctx) (map[int64]bool, map[string]bool, error) {
	cond, args := issueScope(c, "i")
	rows, err := c.DB.Query(`SELECT id,name FROM users WHERE id=? OR id IN (SELECT i.reporter FROM issues i WHERE `+cond+`) OR id IN (SELECT i.assignee FROM issues i WHERE `+cond+`)`,
		append(append([]any{c.User.ID}, args...), args...)...)
	if err != nil {
		return nil, nil, err
	}
	defer rows.Close()
	ids, names := map[int64]bool{}, map[string]bool{}
	for rows.Next() {
		var id int64
		var name string
		if err = rows.Scan(&id, &name); err != nil {
			return nil, nil, err
		}
		ids[id], names[name] = true, true
	}
	return ids, names, rows.Err()
}

// narrowProjects leaves a customer the numbers of their own requests and the people on them; the
// health says how the team is doing, so it is left out. Everyone else gets the rows as they are.
func narrowProjects(c *Ctx, rows ...*ProjectRow) error {
	if c.User.Role != roleGuest || len(rows) == 0 {
		return nil
	}
	_, names, err := guestPeople(c)
	if err != nil {
		return err
	}
	cond, args := issueScope(c, "i")
	for _, p := range rows {
		if err = c.DB.QueryRow(`SELECT count(*),COALESCE(SUM(COALESCE(w.category,'todo')<>'done'),0) FROM issues i LEFT JOIN workflow_statuses w ON w.project=i.project AND w.key=i.status WHERE i.project=? AND `+cond,
			append([]any{p.ID}, args...)...).Scan(&p.Issues, &p.OpenIssues); err != nil {
			return err
		}
		p.Health, p.HealthWhy = "", ""
		if !names[p.LeadName] {
			p.LeadID, p.LeadName = nil, ""
		}
		people := []string{}
		for _, n := range p.People {
			if names[n] {
				people = append(people, n)
			}
		}
		p.People = people
	}
	return nil
}

// narrowProject is narrowProjects for the detail, with its members and labels.
func narrowProject(c *Ctx, d *ProjectDetail) error {
	if c.User.Role != roleGuest {
		return nil
	}
	if err := narrowProjects(c, &d.ProjectRow); err != nil {
		return err
	}
	ids, _, err := guestPeople(c)
	if err != nil {
		return err
	}
	members := []UserRow{}
	for _, m := range d.Members {
		if ids[m.ID] {
			members = append(members, m)
		}
	}
	d.Members = members
	narrowLabels(c, d.Labels)
	return nil
}

// narrowLabels leaves out how many issues have a label: they are other customers' too.
func narrowLabels(c *Ctx, labels []LabelRow) {
	if c.User.Role != roleGuest {
		return
	}
	for i := range labels {
		labels[i].Issues = 0
	}
}

// narrowSprint leaves a customer the name and the dates of a sprint, not its goal and numbers.
func narrowSprint(c *Ctx, r *SprintRow) {
	if c.User.Role == roleGuest {
		*r = SprintRow{ID: r.ID, ProjectID: r.ProjectID, ProjectKey: r.ProjectKey, Name: r.Name, State: r.State, StartDate: r.StartDate, EndDate: r.EndDate, CreatedAt: r.CreatedAt, Spark: []int{}, Version: r.Version, Archived: r.Archived}
	}
}

// mayRead tells whether a person may see an issue: a notification about one they may not see would
// tell them its key and who works on it.
func mayRead(db DB, user, issue int64) bool {
	a := Actor{ID: user}
	if db.QueryRow(`SELECT role FROM users WHERE id=?`, user).Scan(&a.Role) != nil {
		return false
	}
	cond, args := issueScope(&Ctx{User: &a}, "i")
	var one int
	return db.QueryRow(`SELECT 1 FROM issues i WHERE i.id=? AND `+cond, append([]any{issue}, args...)...).Scan(&one) == nil
}

// shownNotifications is the condition on a person's notifications: a customer never sees one of an
// issue they may not see, nor of a sprint (rows written before notify asked mayRead).
func shownNotifications(db DB, user int64, alias string) (string, []any) {
	a := Actor{ID: user}
	if err := db.QueryRow(`SELECT role FROM users WHERE id=?`, user).Scan(&a.Role); err != nil && err != sql.ErrNoRows {
		return "1=0", nil
	}
	if a.Role != roleGuest {
		return "1=1", nil
	}
	cond, args := issueScope(&Ctx{User: &a}, "i")
	return alias + ".issue IN (SELECT i.id FROM issues i WHERE " + cond + ")", args
}
