package klar

import (
	"encoding/json"
	"time"
)

// Change is one field of an edit, for the detail of an audit row.
type Change struct {
	Field string `json:"field"`
	From  any    `json:"from"`
	To    any    `json:"to"`
}

// Audit records what the request did, in the same transaction as the change itself: the
// user, the moment, an action ("order.approve"), the record it was done to and a summary
// a person can read. detail is stored as JSON; a []Change is stored as
// {"changes":[...]}, and nil as {}.
//
// A change whose handler never calls Audit still gets one row, "request.write".
func (c *Ctx[U]) Audit(action, entity string, id int64, summary string, detail any) error {
	c.audited = true
	var userID any
	name := ""
	if c.signedIn {
		userID, name = c.userID, c.User.AuditName()
	}
	return writeAudit(c.DB, c.Now(), userID, name, action, entity, id, summary, detail, c.key)
}

func writeAudit(db DB, at time.Time, userID any, userName, action, entity string, id int64, summary string, detail any, key string) error {
	raw := "{}"
	if changes, ok := detail.([]Change); ok {
		if len(changes) > 0 {
			detail = map[string]any{"changes": changes}
		} else {
			detail = nil
		}
	}
	if detail != nil {
		b, err := json.Marshal(detail)
		if err != nil {
			return err
		}
		raw = string(b)
	}
	_, err := db.Exec(`INSERT INTO klar_audit(at,user_id,user_name,action,entity,entity_id,summary,detail,idempotency_key) VALUES(?,?,?,?,?,?,?,?,?)`,
		stamp(at), userID, userName, action, entity, id, summary, raw, key)
	return err
}
