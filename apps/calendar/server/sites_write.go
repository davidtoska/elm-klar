package main

// A new site, and a change of one (N19b, f3-3). Without demo data the first site is made here:
// rooms and people need one.

import (
	"database/sql"
	"strings"
	"unicode/utf8"
)

// siteInput holds the fields a caller sent; the others stay as they are.
type siteInput struct {
	Name    *string `json:"name"`
	City    *string `json:"city"`
	Address *string `json:"address"`
	Zone    *string `json:"zone"`
	Country *string `json:"country"`
	Version *int    `json:"version"`
}

// siteFrom puts the input on a site and tells what is wrong with it, by field.
func siteFrom(c *Ctx, s siteRow, in siteInput) (siteRow, map[string]string, error) {
	fields := map[string]string{}
	for _, text := range []struct {
		from *string
		to   *string
	}{{in.Name, &s.Name}, {in.City, &s.City}, {in.Address, &s.Address}, {in.Zone, &s.Zone}, {in.Country, &s.Country}} {
		if text.from != nil {
			*text.to = strings.TrimSpace(*text.from)
		}
	}
	if !validName(s.Name) {
		fields["name"] = c.say("nameLength", nameLimit)
	} else {
		var taken int
		if err := c.tx.QueryRow("SELECT COUNT(*) FROM sites WHERE fold(name)=fold(?) AND id<>?", s.Name, s.ID).Scan(&taken); err != nil {
			return s, nil, err
		}
		if taken > 0 {
			fields["name"] = c.say("siteExists")
		}
	}
	if utf8.RuneCountInString(s.City) > nameLimit {
		fields["city"] = c.say("fieldTooLong", nameLimit)
	}
	if utf8.RuneCountInString(s.Address) > nameLimit {
		fields["address"] = c.say("fieldTooLong", nameLimit)
	}
	if !knownZone(s.Zone) {
		fields["zone"] = c.say("unknownZone")
	}
	if !oneOf(s.Country, holidayCountries) {
		fields["country"] = c.say("fieldInvalid")
	}
	return s, fields, nil
}

func siteChanges(before, after siteRow) []object {
	changes := []object{}
	for _, field := range [][3]string{{"name", before.Name, after.Name}, {"city", before.City, after.City}, {"address", before.Address, after.Address},
		{"zone", before.Zone, after.Zone}, {"country", before.Country, after.Country}} {
		if field[1] != field[2] {
			changes = append(changes, object{"field": field[0], "from": field[1], "to": field[2]})
		}
	}
	return changes
}

func createSiteRoute(c *Ctx) (any, error) {
	var in siteInput
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	s, fields, err := siteFrom(c, siteRow{ID: newID(), Version: 1}, in)
	if err != nil {
		return nil, err
	}
	if len(fields) > 0 {
		return nil, fieldProblem(c, fields)
	}
	if _, err = c.tx.Exec("INSERT INTO sites(id,name,city,zone,country,address,version) VALUES(?,?,?,?,?,?,1)", s.ID, s.Name, s.City, s.Zone, s.Country, s.Address); err != nil {
		return nil, err
	}
	if err = c.audit("site.create", "site", s.ID, "Added the site "+s.Name, object{"changes": siteChanges(siteRow{}, s)}); err != nil {
		return nil, err
	}
	c.status = 201
	return object{"item": s.view()}, nil
}

// patchSiteRoute changes a site. People of the site whose clock was the site's follow it;
// somebody with a zone of their own keeps it.
func patchSiteRoute(c *Ctx) (any, error) {
	var in siteInput
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	var s siteRow
	err := c.tx.QueryRow("SELECT id,name,city,zone,country,address,version FROM sites WHERE id=?", c.params["id"]).
		Scan(&s.ID, &s.Name, &s.City, &s.Zone, &s.Country, &s.Address, &s.Version)
	if err == sql.ErrNoRows {
		return nil, newProblem(404, "notFound", c.say("notFound"))
	}
	if err != nil {
		return nil, err
	}
	next, fields, err := siteFrom(c, s, in)
	if err != nil {
		return nil, err
	}
	if in.Version == nil {
		fields["version"] = c.say("versionRequired")
	}
	if len(fields) > 0 {
		return nil, fieldProblem(c, fields)
	}
	if *in.Version != s.Version {
		conflict := newProblem(409, "conflict", c.say("conflict"))
		conflict.Current = s.view()
		return nil, conflict
	}
	if next.Zone != s.Zone {
		if _, err = c.tx.Exec("UPDATE work_employees SET zone=? WHERE site_id=? AND zone=?", next.Zone, s.ID, s.Zone); err != nil {
			return nil, err
		}
	}
	next.Version++
	if _, err = c.tx.Exec("UPDATE sites SET name=?,city=?,address=?,zone=?,country=?,version=? WHERE id=?", next.Name, next.City, next.Address, next.Zone, next.Country, next.Version, s.ID); err != nil {
		return nil, err
	}
	if err = c.audit("site.update", "site", s.ID, "Changed the site "+next.Name, object{"changes": siteChanges(s, next)}); err != nil {
		return nil, err
	}
	return object{"item": next.view()}, nil
}
