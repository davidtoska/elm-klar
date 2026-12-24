package klar

import (
	"encoding/json"
	"fmt"
	"math"
	"reflect"
	"regexp"
	"strconv"
	"strings"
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
// The row carries the request's tenant (Ctx.Tenant) in tenant_id, NULL when it is 0; a route
// outside every tenant that acts on one of them uses AuditIn. In a Run the row names
// Job.Actor, with user_id NULL.
//
// A change whose handler never calls Audit still gets one row, "request.write" (in a Run,
// "system.write", and only when it changed rows); Ctx.NoAudit leaves that one out.
// Ctx.SignIn writes the row "auth.login" itself. An Audit in the same request with an
// action that starts with "auth." about the same user ("auth.login", "auth.switch" of a
// demo menu, "auth.sso") tells of that sign-in too and takes its place, so there is one row.
func (c *Ctx[U]) Audit(action, entity string, id any, summary string, detail any) error {
	return c.audit(c.tenant, action, entity, id, summary, detail)
}

// AuditIn is Audit with the row in the log of the tenant given, instead of the request's own
// (Ctx.Tenant): for a route outside every tenant that acts on one it learns of on the way,
// because it creates the tenant or changes its state. The row is otherwise that of Audit: the
// same user, transaction and rules, and it counts as the handler's audit row. The request
// itself stays in its own tenant. A tenant of 0 or less is an error; the package does not
// check that the tenant exists, or that the user may act in it.
//
//	app.Route("POST /api/tenants", "tenant.create", func(c *klar.Ctx[*User]) (any, error) {
//		id, name, err := createTenant(c)
//		if err != nil {
//			return nil, err
//		}
//		c.Status = http.StatusCreated
//		return map[string]int64{"id": id}, c.AuditIn(id, "tenant.create", "tenant", id, name+" created", nil)
//	})
func (c *Ctx[U]) AuditIn(tenant int64, action, entity string, id any, summary string, detail any) error {
	if tenant <= 0 {
		return fmt.Errorf("klar: AuditIn takes a positive tenant, got %d; Audit writes a row in the request's own", tenant)
	}
	return c.audit(tenant, action, entity, id, summary, detail)
}

// audit is Audit with the row in the tenant given, 0 for none.
func (c *Ctx[U]) audit(tenant int64, action, entity string, id any, summary string, detail any) error {
	c.audited = true
	if strings.HasPrefix(action, "auth.") {
		// A wrong id is addAudit's error below.
		if user, err := auditID(id); err == nil {
			c.authUser, _ = user.(int64)
		}
		if c.loginRow != 0 && c.authUser == c.userID {
			if _, err := c.DB.Exec(`DELETE FROM klar_audit WHERE id=?`, c.loginRow); err != nil {
				return err
			}
			c.loginRow = 0
		}
	}
	_, err := c.addAudit(tenant, action, entity, id, summary, detail)
	return err
}

// auditLogin is the row of a sign-in (SignIn), unless the handler has written its own about
// this user.
func (c *Ctx[U]) auditLogin() (err error) {
	if c.authUser != c.userID {
		c.loginRow, err = c.addAudit(c.tenant, "auth.login", "user", c.userID, c.User.AuditName()+" signed in", nil)
	}
	return err
}

// addAudit writes a row for the request's user in a tenant (0 for none) and answers its id.
func (c *Ctx[U]) addAudit(tenant int64, action, entity string, id any, summary string, detail any) (int64, error) {
	var userID any
	name := c.system // a Run: user_id NULL
	if c.signedIn {
		userID, name = c.userID, c.User.AuditName()
	}
	var tenantID any
	if tenant != 0 {
		tenantID = tenant
	}
	return insertAudit(c.DB, c.Now(), userID, name, tenantID, action, entity, id, summary, detail, c.key)
}

func writeAudit(db DB, at time.Time, userID any, userName string, tenant any, action, entity string, id any, summary string, detail any, key string) error {
	_, err := insertAudit(db, at, userID, userName, tenant, action, entity, id, summary, detail, key)
	return err
}

func insertAudit(db DB, at time.Time, userID any, userName string, tenant any, action, entity string, id any, summary string, detail any, key string) (int64, error) {
	id, err := auditID(id)
	if err != nil {
		return 0, err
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
			return 0, err
		}
		raw = string(b)
	}
	res, err := db.Exec(`INSERT INTO klar_audit(at,user_id,user_name,tenant_id,action,entity,entity_id,summary,detail,idempotency_key) VALUES(?,?,?,?,?,?,?,?,?,?)`,
		stamp(at), userID, userName, tenant, action, entity, id, summary, raw, key)
	if err != nil {
		return 0, err
	}
	return res.LastInsertId()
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
