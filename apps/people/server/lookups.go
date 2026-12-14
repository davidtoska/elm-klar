package main

// employeeOptions answers the pick lists of the forms (a manager, the person to
// review): at most 20 employees who are not terminated, matched by name or
// number. reports=1 limits it to the signed-in person's direct reports.
func (s *Server) employeeOptions(q *req, db DB) (any, error) {
	var f filter
	f.add(`e.status<>'terminated'`)
	if t := q.param("q"); t != "" {
		p := likePattern(t)
		f.add(`(lower(e.first_name||' '||e.last_name) LIKE ? ESCAPE '\' OR lower(e.number) LIKE ? ESCAPE '\')`, p, p)
	}
	if q.param("reports") == "1" {
		f.add(`e.manager_id=?`, q.user.EmployeeID)
	}
	rows, err := db.Query(`SELECT e.id,e.first_name||' '||e.last_name,e.number,e.title FROM employees e`+f.where()+
		` ORDER BY e.last_name COLLATE NOCASE,e.first_name COLLATE NOCASE LIMIT 20`, f.args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	type option struct {
		ID     int64  `json:"id"`
		Name   string `json:"name"`
		Number string `json:"number"`
		Title  string `json:"title"`
	}
	items := []option{}
	for rows.Next() {
		var o option
		if err := rows.Scan(&o.ID, &o.Name, &o.Number, &o.Title); err != nil {
			return nil, err
		}
		items = append(items, o)
	}
	return map[string]any{"items": items, "total": len(items)}, rows.Err()
}
