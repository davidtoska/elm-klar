package main

// portalChildren is the guardian's home: their own children (a student_guardians row with
// portal access), with year and group. S20 widens the portal; this is the landing of S2.
func (s *Server) portalChildren(c *Ctx) (any, error) {
	rows, err := rowsToList(c.DB, `SELECT s.id,s.number,s.first_name,s.last_name,s.year_level,COALESCE(g.name,''),s.status
		FROM student_guardians sg JOIN students s ON s.id=sg.student_id LEFT JOIN groups g ON g.id=s.group_id
		WHERE sg.guardian_id=? AND sg.portal_access=1 ORDER BY s.date_of_birth, s.id`,
		[]string{"id", "number", "firstName", "lastName", "yearLevel", "group", "status"}, c.User.GuardianID)
	if err != nil {
		return nil, err
	}
	return map[string]any{"items": rows, "total": len(rows)}, nil
}
