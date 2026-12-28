package main

// The client sends a step it takes (approve, take back, mark as done, submit) with the newest
// event of the record as it saw it: the id of the last audit row, which every such step raises.
// The body tells a step from the same one taken before the record was changed, so the
// Idempotency-Key of a press whose answer was lost cannot answer a later press. Nothing is refused
// because of it: an old number only means that somebody else did something meanwhile.

// newestEvent is that id for a record, 0 before the first row.
func newestEvent(db DB, entity string, id int64) (event int64, err error) {
	err = db.QueryRow(`SELECT COALESCE(MAX(id),0) FROM klar_audit WHERE entity=? AND entity_id=?`, entity, id).Scan(&event)
	return event, err
}
