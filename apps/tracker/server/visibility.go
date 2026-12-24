package main

// Who may see what (plan section 2). Two helpers decide, and every read route uses them:
//
//	visibleProjects(c, alias) a condition on a projects row: workspace projects for everyone, private
//	                         ones only for their members and admins; a guest sees only the projects
//	                         they are a member of
//	issueScope(c, alias)      a condition on an issues row: not deleted (the literal `deleted_at = ''`
//	                         lets SQLite use the partial indexes), in a visible project, and for a
//	                         guest also reported or watched by them, so Gus never sees Hanne's request

// visibleProjects returns a condition on the projects table under the given alias, with its arguments.
func visibleProjects(c *Ctx, alias string) (string, []any) {
	switch c.User.Role {
	case roleAdmin:
		return "1=1", nil
	case roleGuest:
		return alias + ".id IN (SELECT project FROM project_members WHERE user=?)", []any{c.User.ID}
	}
	return "(" + alias + ".visibility='workspace' OR " + alias + ".id IN (SELECT project FROM project_members WHERE user=?))", []any{c.User.ID}
}

// issueScope returns the condition every issue query adds, for the issues table under alias.
func issueScope(c *Ctx, alias string) (string, []any) {
	vis, args := visibleProjects(c, "v")
	cond := alias + ".deleted_at = ''"
	if c.User.Role != roleAdmin {
		// The + keeps SQLite from starting with the projects: nearly every one is visible, and the
		// order or another condition has the better index.
		cond += " AND +" + alias + ".project IN (SELECT v.id FROM projects v WHERE " + vis + ")"
	}
	if c.User.Role == roleGuest {
		cond += " AND (" + alias + ".reporter=? OR " + alias + ".id IN (SELECT issue FROM watchers WHERE user=?))"
		args = append(args, c.User.ID, c.User.ID)
	}
	return cond, args
}

// scopeIssues adds the issue scope to a where under the given alias.
func (w *where) scopeIssues(c *Ctx, alias string) {
	cond, args := issueScope(c, alias)
	w.add(cond, args...)
}

// scopeProjects adds the project visibility to a where under the given alias.
func (w *where) scopeProjects(c *Ctx, alias string) {
	cond, args := visibleProjects(c, alias)
	w.add(cond, args...)
}

// requireIssueVisible answers 404 for an issue the caller may not know exists.
func requireIssueVisible(c *Ctx, id int64) error {
	w := &where{}
	w.add("i.id=?", id)
	w.scopeIssues(c, "i")
	var one int
	if err := c.DB.QueryRow(`SELECT 1 FROM issues i`+w.sql(), w.args...).Scan(&one); err != nil {
		return errMissing
	}
	return nil
}

// requireProjectVisible answers 404 for a project the caller may not know exists.
func requireProjectVisible(c *Ctx, id int64) error {
	w := &where{}
	w.add("p.id=?", id)
	w.scopeProjects(c, "p")
	var one int
	if err := c.DB.QueryRow(`SELECT 1 FROM projects p`+w.sql(), w.args...).Scan(&one); err != nil {
		return errMissing
	}
	return nil
}

// requireSprintVisible answers 404 for a sprint of a project the caller may not see.
func requireSprintVisible(c *Ctx, id int64) error {
	w := &where{}
	w.add("s.id=?", id)
	w.scopeProjects(c, "p")
	var one int
	if err := c.DB.QueryRow(`SELECT 1 FROM sprints s JOIN projects p ON p.id=s.project`+w.sql(), w.args...).Scan(&one); err != nil {
		return errMissing
	}
	return nil
}
