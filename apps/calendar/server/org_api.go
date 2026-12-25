package main

// N19b: the organisation. Its defaults (the working week of a person who never set their own hours,
// and "speedy meetings") are read by everybody and changed by an administrator, as are the sites
// (sites_write.go).

import (
	"database/sql"
	"encoding/json"
	"strings"
)

func init() {
	routes := []route{
		{kindRead, "GET", "/api/org", permSignedIn, orgRoute},
		{kindWrite, "PUT", "/api/org", "org.manage", putOrgRoute},
		{kindWrite, "POST", "/api/sites", "org.manage", createSiteRoute},
		{kindWrite, "PATCH", "/api/sites/{id}", "org.manage", patchSiteRoute},
	}
	for _, r := range routes {
		if err := validateRoute(r); err != nil {
			panic(err)
		}
	}
	baseRoutes = append(baseRoutes, routes...)
}

type organisation struct {
	Week    map[string][][2]int
	Speedy  bool
	Version int
}

// readOrganisation: no row yet means the defaults, version 1.
func readOrganisation(tx *sql.Tx) (organisation, error) {
	org := organisation{Week: defaultWeek, Version: 1}
	var hours string
	err := tx.QueryRow("SELECT working_hours,speedy,version FROM organisation WHERE id=1").Scan(&hours, &org.Speedy, &org.Version)
	if err == sql.ErrNoRows {
		return org, nil
	}
	if err != nil {
		return org, err
	}
	week := map[string][][2]int{}
	if err = json.Unmarshal([]byte(hours), &week); err != nil {
		return org, err
	}
	if len(week) > 0 {
		org.Week = week
	}
	return org, nil
}

// companyWeek is the working week of people without hours of their own, read once a request.
func (c *Ctx) companyWeek() (map[string][][2]int, error) {
	if c.week == nil {
		org, err := readOrganisation(c.tx)
		if err != nil {
			return nil, err
		}
		c.week = org.Week
	}
	return c.week, nil
}

func hourRows(week map[string][][2]int) []hourRow {
	rows := []hourRow{}
	for i, key := range weekdayKeys {
		for _, h := range week[key] {
			rows = append(rows, hourRow{i + 1, minuteText(h[0]), minuteText(h[1])})
		}
	}
	return rows
}

func (o organisation) view() object {
	return object{"workingHours": hourRows(o.Week), "speedyMeetings": o.Speedy, "version": o.Version}
}

func orgRoute(c *Ctx) (any, error) {
	org, err := readOrganisation(c.tx)
	if err != nil {
		return nil, err
	}
	return object{"item": org.view()}, nil
}

func putOrgRoute(c *Ctx) (any, error) {
	var in struct {
		Hours   []hourRow `json:"workingHours"`
		Speedy  *bool     `json:"speedyMeetings"`
		Version *int      `json:"version"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	org, err := readOrganisation(c.tx)
	if err != nil {
		return nil, err
	}
	week, problems := readHours(c, in.Hours)
	fields := map[string]string{}
	for field, text := range problems {
		fields["workingHours"+strings.TrimPrefix(field, "hours")] = text
	}
	if len(in.Hours) == 0 {
		fields["workingHours"] = c.say("fieldRequired")
	}
	if in.Speedy == nil {
		fields["speedyMeetings"] = c.say("fieldRequired")
	}
	if in.Version == nil {
		fields["version"] = c.say("versionRequired")
	}
	if len(fields) > 0 {
		return nil, fieldProblem(c, fields)
	}
	if *in.Version != org.Version {
		conflict := newProblem(409, "conflict", c.say("conflict"))
		conflict.Current = org.view()
		return nil, conflict
	}
	raw, err := json.Marshal(week)
	if err != nil {
		return nil, err
	}
	next := organisation{Week: week, Speedy: *in.Speedy, Version: org.Version + 1}
	if _, err = c.tx.Exec(`INSERT INTO organisation(id,working_hours,speedy,version) VALUES(1,?,?,?)
ON CONFLICT(id) DO UPDATE SET working_hours=excluded.working_hours,speedy=excluded.speedy,version=excluded.version`, string(raw), next.Speedy, next.Version); err != nil {
		return nil, err
	}
	changes := []object{}
	if next.Speedy != org.Speedy {
		changes = append(changes, object{"field": "speedyMeetings", "from": org.Speedy, "to": next.Speedy})
	}
	if before, _ := json.Marshal(org.Week); string(before) != string(raw) {
		changes = append(changes, object{"field": "workingHours", "from": org.Week, "to": week})
	}
	if err = c.audit("organisation.update", "organisation", "1", "Changed the organisation's defaults", object{"changes": changes}); err != nil {
		return nil, err
	}
	return object{"item": next.view()}, nil
}
