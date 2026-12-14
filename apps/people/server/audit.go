package main

// audit records a write in the same transaction as the write itself. A write
// that commits without calling it gets a generic row from runWrite.
func (q *req) audit(db DB, action, entity string, entityID int64, summary string) error {
	q.audited = true
	_, err := db.Exec(`INSERT INTO audit(at,actor_id,actor_name,action,entity,entity_id,summary) VALUES(?,?,?,?,?,?,?)`,
		q.s.stamp(), q.user.EmployeeID, q.user.Name, action, entity, entityID, summary)
	return err
}
