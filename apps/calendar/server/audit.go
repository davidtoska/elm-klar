package main

import "encoding/json"

// audit writes one audit_log row in the request's transaction (COMMON 1.9). detail is
// any JSON-encodable value, normally {"changes":[{"field","from","to"}]}.
func (c *Ctx) audit(action, entity, id, summary string, detail any) error {
	raw := []byte("{}")
	if detail != nil {
		var err error
		if raw, err = json.Marshal(detail); err != nil {
			return err
		}
	}
	email, name := "", ""
	if c.user != nil {
		email, name = c.user.Email, c.user.Name
	}
	if c.actor != nil {
		email, name = c.actor.Email, c.actor.Name
	}
	_, err := c.tx.Exec(`INSERT INTO audit_log(at,user_id,user_name,action,entity,entity_id,summary,detail,idempotency_key)
VALUES(?,?,?,?,?,?,?,?,?)`, c.now().UnixMilli(), email, name, action, entity, id, summary, string(raw), c.key)
	if err == nil {
		c.audited = true
	}
	return err
}
