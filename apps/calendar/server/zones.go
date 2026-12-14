package main

import (
	"strings"
	"time"
)

type zoneInfo struct{ name, city, country string }

// curatedZones is the list the editor offers: the six sites of the company first, then
// the zones people travel to or work from. Names are IANA names; Go resolves them through
// the embedded time/tzdata.
var curatedZones = []zoneInfo{
	{"Europe/Oslo", "Oslo", "NO"}, {"Europe/Stockholm", "Stockholm", "SE"}, {"Europe/London", "London", "GB"},
	{"America/New_York", "New York", "US"}, {"UTC", "UTC", ""},
	{"Atlantic/Reykjavik", "Reykjavik", "IS"}, {"Atlantic/Azores", "Azores", "PT"}, {"Europe/Lisbon", "Lisbon", "PT"},
	{"Europe/Dublin", "Dublin", "IE"}, {"Europe/Copenhagen", "Copenhagen", "DK"}, {"Europe/Helsinki", "Helsinki", "FI"},
	{"Europe/Berlin", "Berlin", "DE"}, {"Europe/Amsterdam", "Amsterdam", "NL"}, {"Europe/Brussels", "Brussels", "BE"},
	{"Europe/Paris", "Paris", "FR"}, {"Europe/Madrid", "Madrid", "ES"}, {"Europe/Rome", "Rome", "IT"},
	{"Europe/Zurich", "Zurich", "CH"}, {"Europe/Vienna", "Vienna", "AT"}, {"Europe/Prague", "Prague", "CZ"},
	{"Europe/Warsaw", "Warsaw", "PL"}, {"Europe/Budapest", "Budapest", "HU"}, {"Europe/Athens", "Athens", "GR"},
	{"Europe/Bucharest", "Bucharest", "RO"}, {"Europe/Kyiv", "Kyiv", "UA"}, {"Europe/Istanbul", "Istanbul", "TR"},
	{"Europe/Moscow", "Moscow", "RU"}, {"Africa/Casablanca", "Casablanca", "MA"}, {"Africa/Lagos", "Lagos", "NG"},
	{"Africa/Cairo", "Cairo", "EG"}, {"Africa/Nairobi", "Nairobi", "KE"}, {"Africa/Johannesburg", "Johannesburg", "ZA"},
	{"Asia/Jerusalem", "Jerusalem", "IL"}, {"Asia/Riyadh", "Riyadh", "SA"}, {"Asia/Dubai", "Dubai", "AE"},
	{"Asia/Tehran", "Tehran", "IR"}, {"Asia/Karachi", "Karachi", "PK"}, {"Asia/Kolkata", "Kolkata", "IN"},
	{"Asia/Kathmandu", "Kathmandu", "NP"}, {"Asia/Dhaka", "Dhaka", "BD"}, {"Asia/Bangkok", "Bangkok", "TH"},
	{"Asia/Jakarta", "Jakarta", "ID"}, {"Asia/Singapore", "Singapore", "SG"}, {"Asia/Hong_Kong", "Hong Kong", "HK"},
	{"Asia/Shanghai", "Shanghai", "CN"}, {"Asia/Seoul", "Seoul", "KR"}, {"Asia/Tokyo", "Tokyo", "JP"},
	{"Australia/Perth", "Perth", "AU"}, {"Australia/Sydney", "Sydney", "AU"}, {"Pacific/Auckland", "Auckland", "NZ"},
	{"Pacific/Honolulu", "Honolulu", "US"}, {"America/Anchorage", "Anchorage", "US"},
	{"America/Los_Angeles", "Los Angeles", "US"}, {"America/Denver", "Denver", "US"}, {"America/Phoenix", "Phoenix", "US"},
	{"America/Chicago", "Chicago", "US"}, {"America/Toronto", "Toronto", "CA"}, {"America/Halifax", "Halifax", "CA"},
	{"America/Mexico_City", "Mexico City", "MX"}, {"America/Bogota", "Bogota", "CO"}, {"America/Sao_Paulo", "Sao Paulo", "BR"},
	{"America/Argentina/Buenos_Aires", "Buenos Aires", "AR"},
}

func zoneList(now time.Time) []object {
	items := make([]object, 0, len(curatedZones))
	for _, z := range curatedZones {
		loc, err := time.LoadLocation(z.name)
		if err != nil {
			continue
		}
		_, offset := now.In(loc).Zone()
		items = append(items, object{"name": z.name, "city": z.city, "country": z.country, "offsetNowMinutes": offset / 60})
	}
	return items
}

// Eras cover 2015-01-01 to 2040-12-31 UTC. Elm's Time.customZone takes a default offset
// (the one before the first era) and eras with `start` in minutes since the Unix epoch.
var (
	erasFrom = time.Date(2015, 1, 1, 0, 0, 0, 0, time.UTC)
	erasTo   = time.Date(2041, 1, 1, 0, 0, 0, 0, time.UTC)
)

func offsetMinutes(loc *time.Location, at time.Time) int {
	_, offset := at.In(loc).Zone()
	return offset / 60
}

// zoneEras finds every change of offset in the window by stepping a day at a time and
// narrowing each change to the minute. Newest first, as Time.customZone expects.
func zoneEras(name string) (object, bool) {
	if name == "" || strings.Contains(name, "..") {
		return nil, false
	}
	loc, err := time.LoadLocation(name)
	if err != nil {
		return nil, false
	}
	defaultOffset := offsetMinutes(loc, erasFrom)
	eras := []object{}
	previous := defaultOffset
	for day := erasFrom; day.Before(erasTo); day = day.AddDate(0, 0, 1) {
		next := day.AddDate(0, 0, 1)
		if offsetMinutes(loc, next) == previous {
			continue
		}
		low, high := day.Unix()/60, next.Unix()/60 // offset(low) == previous, offset(high) != previous
		for high-low > 1 {
			mid := (low + high) / 2
			if offsetMinutes(loc, time.Unix(mid*60, 0)) == previous {
				low = mid
			} else {
				high = mid
			}
		}
		offset := offsetMinutes(loc, time.Unix(high*60, 0))
		eras = append([]object{{"start": high, "offset": offset}}, eras...)
		previous = offset
	}
	return object{"name": name, "default": defaultOffset, "eras": eras}, true
}
