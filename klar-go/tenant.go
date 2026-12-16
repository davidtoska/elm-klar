package klar

import (
	"database/sql"
	"errors"
	"fmt"
	"reflect"
	"strconv"
)

// Tenant is the tenant the request acts in, as Config.Tenant answered it: the {tenant} of
// the route or the one the session belongs to. It is 0 when the application has no
// tenants, on a Public route, on an Anyone route without a session, and when Config.Tenant
// answered 0 (a route outside every tenant, such as a staff page over all of them).
// A handler looks up every record it reads or writes by id inside a tenant with
// "AND tenant_id = ?" and c.Tenant(), and answers c.NotFound() for a record of another
// tenant; the package cannot do that for it.
func (c *Ctx[U]) Tenant() int64 { return c.tenant }

// resolveTenant runs Config.Tenant for a signed-in request: the {tenant} of the path (0
// when the pattern has none) becomes the request's tenant, and the user becomes the user as
// they are inside it, so the route's permission and Require ask the tenant's permissions.
// A {tenant} that is not the plain decimal form of a positive whole number is
// sql.ErrNoRows, as is the user's not knowing of the tenant; the caller decides what that
// is (a 404 for a route, a refused sign-in for SignIn).
func (c *Ctx[U]) resolveTenant() error {
	if c.app.cfg.Tenant == nil {
		return nil
	}
	var asked int64
	if v := c.R.PathValue("tenant"); v != "" {
		id, err := strconv.ParseInt(v, 10, 64)
		if err != nil || id <= 0 || strconv.FormatInt(id, 10) != v {
			return sql.ErrNoRows
		}
		asked = id
	}
	id, u, err := c.app.cfg.Tenant(c, asked)
	if err != nil {
		return err
	}
	if asked != 0 && id != asked {
		return fmt.Errorf("klar: Config.Tenant answered tenant %d for the route's {tenant} %d", id, asked)
	}
	if id < 0 {
		return fmt.Errorf("klar: Config.Tenant answered tenant %d; a tenant is positive, or 0 for none", id)
	}
	if v := reflect.ValueOf(any(u)); !v.IsValid() || (canBeNil(v.Kind()) && v.IsNil()) {
		return errors.New("klar: Config.Tenant answered no user and no error; return the user as they are inside the tenant")
	}
	c.tenant, c.User, c.tenanted = id, u, true
	return nil
}

func canBeNil(k reflect.Kind) bool {
	switch k {
	case reflect.Pointer, reflect.Interface, reflect.Map, reflect.Slice, reflect.Func, reflect.Chan:
		return true
	}
	return false
}

// tenantRows is the condition a List with a Tenant column adds for the request, or "" for
// every row. Every row is only for a signed-in request that Config.Tenant answered with 0;
// a List with a Tenant column anywhere else (a Public route, an application without
// Config.Tenant) is a mistake of the program.
func (c *Ctx[U]) tenantRows(l *List) (string, error) {
	switch {
	case l.Tenant == "":
		return "", nil
	case c.app.cfg.Tenant == nil:
		return "", fmt.Errorf("klar: List.Tenant is %q but Config.Tenant is nil", l.Tenant)
	case !c.tenanted:
		return "", fmt.Errorf("klar: List.Tenant is %q on a request Config.Tenant did not answer (a Public route?)", l.Tenant)
	case c.tenant == 0:
		return "", nil
	}
	return l.Tenant + " = ?", nil
}
