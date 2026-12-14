package main

import "encoding/json"

type change struct {
	Field string `json:"field"`
	From  any    `json:"from"`
	To    any    `json:"to"`
}

// audit writes one audit row with the request's database (the transaction in a write).
func (c *Ctx) audit(action, entity string, id int64, summary string, changes []change) error {
	c.audited = true
	var uid any
	name := ""
	if c.user != nil {
		uid, name = c.user.ID, c.user.Name
	}
	return writeAudit(c.db, formatMoment(c.now()), uid, name, action, entity, id, summary, changes, c.key)
}

func writeAudit(db DB, at string, userID any, userName, action, entity string, id int64, summary string, changes []change, key string) error {
	detail := "{}"
	if len(changes) > 0 {
		b, _ := json.Marshal(map[string]any{"changes": changes})
		detail = string(b)
	}
	_, err := db.Exec(`INSERT INTO audit_log(at,user_id,user_name,action,entity,entity_id,summary,detail,idempotency_key) VALUES(?,?,?,?,?,?,?,?,?)`,
		at, userID, userName, action, entity, id, summary, detail, key)
	return err
}

// lastAuditID is the id the client's change poll compares with.
func lastAuditID(db DB) int64 {
	var id int64
	_ = db.QueryRow(`SELECT COALESCE(MAX(id),0) FROM audit_log`).Scan(&id)
	return id
}
