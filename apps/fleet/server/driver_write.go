package main

import (
	"database/sql"
	"fmt"
	"strings"
)

type driverIn struct {
	Version          int    `json:"version"`
	EmployeeNo       string `json:"employeeNo"`
	Name             string `json:"name"`
	Phone            string `json:"phone"`
	DepotID          int64  `json:"depotId"`
	Licence          string `json:"licence"`
	LicenceExpiresOn string `json:"licenceExpiresOn"`
	ColdChain        bool   `json:"coldChain"`
	ContractMinWeek  int    `json:"contractMinWeek"`
	HourlyMinor      int    `json:"hourlyMinor"`
}

// validNorwegianPhone: eight digits, spaces and dashes allowed, +47 or 0047 in front.
func validNorwegianPhone(v string) bool {
	v = strings.NewReplacer(" ", "", "-", "").Replace(v)
	v = strings.TrimPrefix(strings.TrimPrefix(v, "+47"), "0047")
	if len(v) != 8 {
		return false
	}
	for _, r := range v {
		if r < '0' || r > '9' {
			return false
		}
	}
	return true
}

// checkDriver holds every rule of the driver form; it writes nothing.
func (c *Ctx) checkDriver(in driverIn, id int64) (driverIn, error) {
	var p problems
	in.Name, in.EmployeeNo, in.Phone = strings.TrimSpace(in.Name), strings.TrimSpace(in.EmployeeNo), strings.TrimSpace(in.Phone)
	if in.Name == "" {
		p.add("name", "Enter the driver's name.", "Skriv inn sjåførens navn.")
	}
	tooLong(&p, "name", in.Name, 80)
	if in.EmployeeNo == "" {
		p.add("employeeNo", "Enter the employee number.", "Skriv inn ansattnummeret.")
	}
	tooLong(&p, "employeeNo", in.EmployeeNo, 20)
	if in.EmployeeNo != "" {
		var n int
		if err := c.db.QueryRow("SELECT COUNT(*) FROM drivers WHERE employee_no=? AND id<>?", in.EmployeeNo, id).Scan(&n); err != nil {
			return in, err
		}
		if n > 0 {
			p.add("employeeNo", "Another driver has this employee number.", "En annen sjåfør har dette ansattnummeret.")
		}
	}
	if in.Phone != "" && !validNorwegianPhone(in.Phone) {
		p.add("phone", "This is not a Norwegian phone number.", "Dette er ikke et norsk telefonnummer.")
	}
	if !contains(driverLicences, in.Licence) {
		p.add("licence", "Choose a licence class.", "Velg førerkortklasse.")
	}
	if !isDate(in.LicenceExpiresOn) {
		p.add("licenceExpiresOn", "Enter the date the licence expires.", "Skriv inn datoen førerkortet utløper.")
	}
	var depot string
	switch err := c.db.QueryRow("SELECT name FROM depots WHERE id=?", in.DepotID).Scan(&depot); {
	case err == sql.ErrNoRows:
		p.add("depotId", "Choose a depot.", "Velg et depot.")
	case err != nil:
		return in, err
	default:
		if err := c.requireDepot(in.DepotID); err != nil {
			return in, err
		}
	}
	if in.ContractMinWeek < 0 || in.ContractMinWeek > 3000 {
		p.add("contractMinWeek", "Use 0 to 50 hours a week.", "Bruk 0 til 50 timer i uken.")
	}
	if in.HourlyMinor < 0 || in.HourlyMinor > 1000000 {
		p.add("hourlyMinor", "Enter the hourly rate in øre.", "Skriv inn timesatsen i øre.")
	}
	if len(p) > 0 {
		return in, validation(p...)
	}
	return in, nil
}

// driverCreate is POST /api/drivers.
func (s *Server) driverCreate(c *Ctx) (any, error) {
	var in driverIn
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	if in.ContractMinWeek == 0 {
		in.ContractMinWeek = 2250
	}
	in, err := c.checkDriver(in, 0)
	if err != nil {
		return nil, err
	}
	now := stamp(c.now())
	r, err := c.db.Exec(`INSERT INTO drivers(employee_no,name,phone,depot_id,licence,licence_expires_on,cold_chain,contract_min_week,hourly_minor,active,created_at,updated_at)
		VALUES(?,?,?,?,?,?,?,?,?,1,?,?)`, in.EmployeeNo, in.Name, in.Phone, in.DepotID, in.Licence, in.LicenceExpiresOn, in.ColdChain, in.ContractMinWeek, in.HourlyMinor, now, now)
	if err != nil {
		return nil, err
	}
	id, _ := r.LastInsertId()
	c.audit("driver.create", "driver", id, "Created driver "+in.EmployeeNo+" "+in.Name, nil)
	c.Status = 201
	return c.driverDetailOf(id)
}

// driverUpdate is PUT /api/drivers/{id}.
func (s *Server) driverUpdate(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	var in driverIn
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	cur, err := c.driverDetailOf(id)
	if err != nil {
		return nil, err
	}
	if in.Version < 1 {
		return nil, fieldProblem("version", "Send the version you loaded.", "Send med versjonen du lastet.")
	}
	if in.Version != cur.Version {
		return nil, conflictWith("Someone else changed driver "+cur.EmployeeNo+". Load the latest and try again.",
			"Noen andre har endret sjåfør "+cur.EmployeeNo+". Last inn siste versjon og prøv igjen.", cur)
	}
	if err := c.requireDepot(cur.DepotID); err != nil {
		return nil, err
	}
	in, err = c.checkDriver(in, id)
	if err != nil {
		return nil, err
	}
	if _, err := c.db.Exec(`UPDATE drivers SET employee_no=?,name=?,phone=?,depot_id=?,licence=?,licence_expires_on=?,cold_chain=?,contract_min_week=?,hourly_minor=?,
		version=version+1,updated_at=? WHERE id=?`, in.EmployeeNo, in.Name, in.Phone, in.DepotID, in.Licence, in.LicenceExpiresOn, in.ColdChain, in.ContractMinWeek, in.HourlyMinor,
		stamp(c.now()), id); err != nil {
		return nil, err
	}
	var changes []map[string]any
	for _, f := range [][3]string{{"employeeNo", cur.EmployeeNo, in.EmployeeNo}, {"name", cur.Name, in.Name}, {"phone", cur.Phone, in.Phone},
		{"licence", cur.Licence, in.Licence}, {"licenceExpiresOn", cur.LicenceExpiresOn, in.LicenceExpiresOn},
		{"depotId", fmt.Sprint(cur.DepotID), fmt.Sprint(in.DepotID)}, {"coldChain", yesNoEN(cur.ColdChain), yesNoEN(in.ColdChain)},
		{"contractMinWeek", fmt.Sprint(cur.ContractMinWeek), fmt.Sprint(in.ContractMinWeek)}, {"hourlyMinor", fmt.Sprint(cur.HourlyMinor), fmt.Sprint(in.HourlyMinor)}} {
		if f[1] != f[2] {
			changes = append(changes, map[string]any{"field": f[0], "from": f[1], "to": f[2]})
		}
	}
	c.audit("driver.update", "driver", id, "Edited driver "+cur.EmployeeNo, map[string]any{"changes": changes})
	return c.driverDetailOf(id)
}

// driverDeactivate is POST /api/drivers/{id}/deactivate: refused while the driver has a route
// that is not completed (or cancelled).
func (s *Server) driverDeactivate(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	var in struct {
		Version int `json:"version"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	cur, err := c.driverDetailOf(id)
	if err != nil {
		return nil, err
	}
	if !cur.Active {
		return c.asItIs(cur, nil)
	}
	if in.Version != cur.Version {
		return nil, conflictWith("Someone else changed driver "+cur.EmployeeNo+". Load the latest and try again.",
			"Noen andre har endret sjåfør "+cur.EmployeeNo+". Last inn siste versjon og prøv igjen.", cur)
	}
	var open int
	if err := c.db.QueryRow("SELECT COUNT(*) FROM routes WHERE driver_id=? AND status IN ('draft','published','loading','out')", id).Scan(&open); err != nil {
		return nil, err
	}
	if open > 0 {
		return nil, apiError(409, "hasOpenRoutes", fmt.Sprintf("%s has %s not completed. Move or finish first.", cur.Name, amount(open, "route that is", "routes that are")),
			fmt.Sprintf("%s har %s som ikke er fullført. Flytt eller fullfør først.", cur.Name, amount(open, "rute", "ruter")))
	}
	if _, err := c.db.Exec("UPDATE drivers SET active=0,version=version+1,updated_at=? WHERE id=?", stamp(c.now()), id); err != nil {
		return nil, err
	}
	c.audit("driver.deactivate", "driver", id, "Deactivated driver "+cur.EmployeeNo, nil)
	return c.driverDetailOf(id)
}
