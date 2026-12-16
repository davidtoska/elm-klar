package main

// GET api/sites (N7a): the company's sites, and the helpers the session and the
// occurrence routes use to read the company.

import "database/sql"

type siteRow struct {
	ID, Name, City, Zone, Country, Address string
	Version                                int
}

func readSites(tx *sql.Tx) ([]siteRow, error) {
	rows, err := tx.Query("SELECT id,name,city,zone,country,address,version FROM sites ORDER BY name")
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	sites := []siteRow{}
	for rows.Next() {
		var s siteRow
		if err = rows.Scan(&s.ID, &s.Name, &s.City, &s.Zone, &s.Country, &s.Address, &s.Version); err != nil {
			return nil, err
		}
		sites = append(sites, s)
	}
	return sites, rows.Err()
}

func (s siteRow) view() object {
	return object{"id": s.ID, "name": s.Name, "city": s.City, "zone": s.Zone, "country": s.Country, "address": s.Address, "version": s.Version}
}

func sitesRoute(c *Ctx) (any, error) {
	sites, err := readSites(c.tx)
	if err != nil {
		return nil, err
	}
	items := []object{}
	for _, s := range sites {
		items = append(items, s.view())
	}
	return object{"items": items, "total": len(items)}, nil
}

// companyNameOf is the name stored in metadata, "" before the company seed ran.
func companyNameOf(tx *sql.Tx) string {
	var name string
	if err := tx.QueryRow("SELECT value FROM metadata WHERE key='company-name'").Scan(&name); err != nil {
		return ""
	}
	return name
}

// siteCountryOf is the country of the site a person works at ("" when unknown).
func siteCountryOf(tx *sql.Tx, email string) string {
	var country string
	err := tx.QueryRow("SELECT s.country FROM work_employees e JOIN sites s ON s.id=e.site_id WHERE e.email=?", email).Scan(&country)
	if err != nil {
		return ""
	}
	return country
}

// countryOfZone is the holiday country of a zone for a person without a site.
func countryOfZone(zone string) string {
	switch zone {
	case "Europe/Stockholm":
		return "SE"
	case "Europe/London":
		return "GB"
	case "America/New_York":
		return "US"
	}
	return "NO"
}
