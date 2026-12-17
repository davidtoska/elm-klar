package klar

import (
	"encoding/json"
	"fmt"
	"math"
	"reflect"
	"regexp"
	"strconv"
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
// id is the record's id: any integer type, or any string type for an application whose
// records have text ids; 0 or "" when there is no one record (both are stored as 0). A
// string that is the plain decimal form of a whole number ("12", "-3") is stored as that
// number, so "12" and 12 are the same record. Any other string that reads as a number
// ("007", "+5", " 12", "1e3", "1.5", or past the int64 range) is an error, because the
// database would change it on the way in; so is any other type, and an unsigned value
// above the int64 range.
//
// The row carries the request's tenant (Ctx.Tenant) in tenant_id, NULL when it is 0. In a
// Run the row names Job.Actor, with user_id NULL.
//
// A change whose handler never calls Audit still gets one row, "request.write" (in a Run,
// "system.write", and only when it changed rows).
func (c *Ctx[U]) Audit(action, entity string, id any, summary string, detail any) error {
	c.audited = true
	var userID any
	name := c.system // a Run: user_id NULL
	if c.signedIn {
		userID, name = c.userID, c.User.AuditName()
	}
	var tenant any
	if c.tenant != 0 {
		tenant = c.tenant
	}
	return writeAudit(c.DB, c.Now(), userID, name, tenant, action, entity, id, summary, detail, c.key)
}

func writeAudit(db DB, at time.Time, userID any, userName string, tenant any, action, entity string, id any, summary string, detail any, key string) error {
	id, err := auditID(id)
	if err != nil {
		return err
	}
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
	_, err = db.Exec(`INSERT INTO klar_audit(at,user_id,user_name,tenant_id,action,entity,entity_id,summary,detail,idempotency_key) VALUES(?,?,?,?,?,?,?,?,?,?)`,
		stamp(at), userID, userName, tenant, action, entity, id, summary, raw, key)
	return err
}

// numeric is what SQLite reads as a number when it stores text in an INTEGER column.
var numeric = regexp.MustCompile(`^[ \t\n\r\f\v]*[+-]?([0-9]+\.?[0-9]*|\.[0-9]+)([eE][+-]?[0-9]+)?[ \t\n\r\f\v]*$`)

// auditID is the value stored in entity_id: an int64 or a text the database keeps as it is.
func auditID(id any) (any, error) {
	v := reflect.ValueOf(id)
	switch v.Kind() {
	case reflect.Int, reflect.Int8, reflect.Int16, reflect.Int32, reflect.Int64:
		return v.Int(), nil
	case reflect.Uint, reflect.Uint8, reflect.Uint16, reflect.Uint32, reflect.Uint64, reflect.Uintptr:
		if v.Uint() > math.MaxInt64 {
			return nil, fmt.Errorf("klar: Audit record id %d is above the int64 range", v.Uint())
		}
		return int64(v.Uint()), nil
	case reflect.String:
		s := v.String()
		if s == "" {
			return int64(0), nil
		}
		if n, err := strconv.ParseInt(s, 10, 64); err == nil && strconv.FormatInt(n, 10) == s {
			return n, nil
		}
		if numeric.MatchString(s) {
			return nil, fmt.Errorf("klar: Audit record id %q reads as a number that is not the plain decimal form of an int64; the database would store it changed", s)
		}
		return s, nil
	}
	return nil, fmt.Errorf("klar: Audit takes an integer or a string as the record id, got %T", id)
}
