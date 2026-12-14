package main

import (
	"fmt"
	"strings"
)

// permissions maps each of the 27 permissions to the roles that hold it (plan section 2).
// A driver holds the read permissions only for records of the driver's own routes: that
// per-record rule is checked in the handlers (driverScope), not here.
var permissions = map[string][]string{
	"order.read":        {"admin", "manager", "dispatcher", "driver", "viewer"},
	"customer.read":     {"admin", "manager", "dispatcher", "driver", "viewer"},
	"route.read":        {"admin", "manager", "dispatcher", "driver", "viewer"},
	"exception.read":    {"admin", "manager", "dispatcher", "driver", "viewer"},
	"pod.read":          {"admin", "manager", "dispatcher", "driver", "viewer"},
	"order.write":       {"admin", "manager", "dispatcher"},
	"order.cancel":      {"admin", "manager", "dispatcher"},
	"order.import":      {"admin", "manager", "dispatcher"},
	"customer.write":    {"admin", "manager", "dispatcher"},
	"route.plan":        {"admin", "manager", "dispatcher"},
	"route.dispatch":    {"admin", "manager", "dispatcher"},
	"route.execute":     {"admin", "manager", "dispatcher", "driver"},
	"stop.record":       {"admin", "manager", "driver"},
	"pod.upload":        {"admin", "manager", "driver"},
	"exception.resolve": {"admin", "manager", "dispatcher"},
	"shift.read":        {"admin", "manager", "dispatcher", "mechanic", "viewer"},
	"driver.read":       {"admin", "manager", "dispatcher", "mechanic", "viewer"},
	"shift.write":       {"admin", "manager", "dispatcher"},
	"driver.write":      {"admin", "manager"},
	"vehicle.read":      {"admin", "manager", "dispatcher", "mechanic", "viewer"},
	"maintenance.read":  {"admin", "manager", "dispatcher", "mechanic", "viewer"},
	"vehicle.write":     {"admin", "manager", "mechanic"},
	"maintenance.write": {"admin", "manager", "mechanic"},
	"report.read":       {"admin", "manager", "dispatcher", "viewer"},
	"export.csv":        {"admin", "manager", "dispatcher", "viewer"},
	"audit.read":        {"admin", "manager"},
	"user.admin":        {"admin"},
}

func knownPermission(permission string) bool {
	_, ok := permissions[permission]
	return ok
}

func (u *user) can(permission string) bool {
	return contains(permissions[permission], u.Role)
}

// require is the check a handler makes for a permission that is not the route's own.
func (c *Ctx) require(permission string) error {
	if !c.u.can(permission) {
		return apiError(403, "forbidden", "You need the permission "+permission+" to do this.", "Du trenger tillatelsen "+permission+" for å gjøre dette.")
	}
	return nil
}

// requireDepot refuses a change to a record of a depot the dispatcher does not dispatch
// for. A user without rows in user_depots, and every other role, passes.
func (c *Ctx) requireDepot(depotID int64) error {
	if c.u.Role != "dispatcher" || len(c.u.Depots) == 0 {
		return nil
	}
	for _, id := range c.u.Depots {
		if id == depotID {
			return nil
		}
	}
	var record string
	if err := c.db.QueryRow("SELECT city FROM depots WHERE id=?", depotID).Scan(&record); err != nil {
		return err
	}
	var own []string
	rows, err := c.db.Query("SELECT d.city FROM user_depots u JOIN depots d ON d.id=u.depot_id WHERE u.user_id=? ORDER BY d.id", c.u.ID)
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var city string
		if err := rows.Scan(&city); err != nil {
			return err
		}
		own = append(own, city)
	}
	if err := rows.Err(); err != nil {
		return err
	}
	return apiError(403, "forbidden", fmt.Sprintf("This record belongs to depot %s. You dispatch for %s.", record, strings.Join(own, ", ")),
		fmt.Sprintf("Denne oppføringen tilhører depot %s. Du planlegger for %s.", record, strings.Join(own, ", ")))
}
