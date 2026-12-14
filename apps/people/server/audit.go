package main

// audit records a write in the same transaction as the write itself. A write
// that commits without calling it gets a generic row from runWrite.
func (q *req) audit(db DB, action, entity string, entityID int64, summary string) error {
	q.audited = true
	_, err := db.Exec(`INSERT INTO audit_log(at,user_id,user_name,action,entity,entity_id,summary,idempotency_key) VALUES(?,?,?,?,?,?,?,?)`,
		q.s.stamp(), q.user.EmployeeID, q.user.Name, action, entity, entityID, summary, q.r.Header.Get(idempotencyHeader))
	return err
}
