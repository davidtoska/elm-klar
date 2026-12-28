package main

import (
	"database/sql"
	"encoding/json"
	"regexp"
	"strings"
	"sync"
	"time"
)

// The routes of N4b: what the client needs to start (session), the user's own choices
// (preferences, settings, saved views) and the permission table.

func init() {
	for _, r := range sessionRoutes {
		if err := validateRoute(r); err != nil {
			panic(err)
		}
	}
	baseRoutes = append(baseRoutes, sessionRoutes...)
}

var sessionRoutes = []route{
	{kindRead, "GET", "/api/session", permSignedIn, sessionRoute},
	{kindRead, "GET", "/api/permissions", permSignedIn, permissionsRoute},
	{kindWrite, "PUT", "/api/preferences", permSignedIn, putPreferences},
	{kindWrite, "PUT", "/api/settings", permSignedIn, putSettings},
	{kindRead, "GET", "/api/saved-views/{list}", permSignedIn, getSavedViews},
	{kindWrite, "PUT", "/api/saved-views/{list}", permSignedIn, putSavedViews},
}

// siteZones are the zones of the four sites of the company; the session carries their
// eras so the client can show a colleague's time without another request.
var siteZones = []string{"Europe/Oslo", "Europe/Stockholm", "Europe/London", "America/New_York"}

var (
	erasMu    sync.Mutex
	erasCache = map[string]object{}
)

func cachedEras(name string) (object, bool) {
	erasMu.Lock()
	defer erasMu.Unlock()
	if eras, ok := erasCache[name]; ok {
		return eras, true
	}
	eras, ok := zoneEras(name)
	if ok {
		erasCache[name] = eras
	}
	return eras, ok
}

// preference tokens: the language, the mode and the density of COMMON 1.14.
var (
	preferenceLocales   = []string{"en", "nb"}
	preferenceModes     = []string{"light", "dark", "system"}
	preferenceDensities = []string{"compact", "normal", "comfortable"}
	settingsViews       = []string{"day", "workWeek", "week", "month", "agenda"}
	savedViewListName   = regexp.MustCompile(`^[a-z][a-z0-9-]{0,39}$`)
)

const savedViewsLimit = 64 * 1024

func oneOf(value string, allowed []string) bool {
	for _, a := range allowed {
		if a == value {
			return true
		}
	}
	return false
}

// userSettings is user_settings.json plus its version.
type userSettings struct {
	Zone             string   `json:"zone"`
	ZoneChosen       bool     `json:"zoneChosen"` // false: the page follows the clock of the device
	WeekStart        int      `json:"weekStart"`  // 0 Sunday .. 6 Saturday
	DefaultMinutes   int      `json:"defaultMinutes"`
	DefaultView      string   `json:"defaultView"`
	SecondZone       string   `json:"secondZone"`
	ReminderMinutes  int      `json:"reminderMinutes"`
	SlotMinutes      int      `json:"slotMinutes"`
	ShowWeekends     bool     `json:"showWeekends"`
	ShowDeclined     bool     `json:"showDeclined"`
	WorkingHoursOnly bool     `json:"workingHoursOnly"`
	Team             []string `json:"team"`
	Version          int      `json:"version"`
}

func defaultSettings(zone string) userSettings {
	if zone == "" || !knownZone(zone) {
		zone = "Europe/Oslo"
	}
	return userSettings{Zone: zone, WeekStart: 1, DefaultMinutes: 30, DefaultView: "week", ReminderMinutes: 10,
		SlotMinutes: 30, ShowWeekends: true, Team: []string{}, Version: 1}
}

func knownZone(name string) bool {
	if name == "" || name == "Local" || strings.Contains(name, "..") {
		return false
	}
	_, err := time.LoadLocation(name)
	return err == nil
}

func accountZone(c *Ctx) string {
	var raw string
	if err := c.tx.QueryRow("SELECT record FROM users WHERE email=?", c.user.Email).Scan(&raw); err != nil {
		return ""
	}
	var u user
	if json.Unmarshal([]byte(raw), &u) != nil {
		return ""
	}
	return u.TimeZone
}

// loadSettings reads the user's settings and preferences; a missing row means defaults.
func loadSettings(c *Ctx) (userSettings, object, error) {
	s := defaultSettings(accountZone(c))
	prefs := object{}
	var raw, rawPrefs string
	var version int
	err := c.tx.QueryRow("SELECT json,preferences,version FROM user_settings WHERE email=?", c.user.Email).Scan(&raw, &rawPrefs, &version)
	if err == sql.ErrNoRows {
		return s, prefs, nil
	}
	if err != nil {
		return s, prefs, err
	}
	// Stored fields win over the defaults; a field the row lacks keeps its default.
	_ = json.Unmarshal([]byte(raw), &s)
	_ = json.Unmarshal([]byte(rawPrefs), &prefs)
	if s.Team == nil {
		s.Team = []string{}
	}
	s.Version = version
	return s, prefs, nil
}

func sessionRoute(c *Ctx) (any, error) {
	s, prefs, err := loadSettings(c)
	if err != nil {
		return nil, err
	}
	zones := object{}
	sites, err := readSites(c.tx)
	if err != nil {
		return nil, err
	}
	org, err := readOrganisation(c.tx)
	if err != nil {
		return nil, err
	}
	me, err := loadPerson(c, c.user.Email)
	if err != nil {
		return nil, err
	}
	names := append([]string{s.Zone, s.SecondZone}, siteZones...)
	siteList := []object{}
	for _, st := range sites {
		names = append(names, st.Zone)
		siteList = append(siteList, st.view())
	}
	for _, name := range names {
		if eras, ok := cachedEras(name); ok {
			zones[name] = eras
		}
	}
	var demoWeek any
	if c.a.demo {
		demoWeek = demoWeekOf(c.now())
	}
	return object{
		"user":        object{"email": c.user.Email, "name": c.user.Name, "timeZone": accountZone(c)},
		"role":        c.user.Role,
		"permissions": permissionsOf(c.user.Role),
		"preferences": prefs,
		"settings":    s,
		"zones":       zones,
		"demoWeek":    demoWeek,
		"company":     companyNameOf(c.tx),
		"sites":       siteList,
		"org":         object{"speedyMeetings": org.Speedy},
		// The hours the grid shades: the person's own, or the organisation's.
		"workingHours": hourRows(me.week()),
	}, nil
}

// demoWeekOf is the Monday of the week of today in Oslo; on a Saturday or Sunday it is
// the next Monday. N7b refines it for holiday-thinned weeks.
func demoWeekOf(now time.Time) string {
	return demoWeekStart(now).Format("2006-01-02")
}

func permissionsRoute(c *Ctx) (any, error) {
	table := object{}
	for name, roles := range permissionRoles {
		table[name] = roles
	}
	return object{"roles": organisationRoles, "table": table, "mine": permissionsOf(c.user.Role)}, nil
}

func invalid(c *Ctx, fields map[string]string) error {
	p := newProblem(422, "validation", c.say("validation"))
	for k, v := range fields {
		p.Fields[k] = v
	}
	return p
}

func putPreferences(c *Ctx) (any, error) {
	var in struct {
		Locale  *string `json:"locale"`
		Mode    *string `json:"mode"`
		Density *string `json:"density"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	_, prefs, err := loadSettings(c)
	if err != nil {
		return nil, err
	}
	before, err := json.Marshal(prefs)
	if err != nil {
		return nil, err
	}
	bad := map[string]string{}
	set := func(field string, value *string, allowed []string) {
		if value == nil {
			return
		}
		if !oneOf(*value, allowed) {
			bad[field] = c.say("fieldInvalid")
			return
		}
		prefs[field] = *value
	}
	set("locale", in.Locale, preferenceLocales)
	set("mode", in.Mode, preferenceModes)
	set("density", in.Density, preferenceDensities)
	if len(bad) > 0 {
		return nil, invalid(c, bad)
	}
	raw, err := json.Marshal(prefs)
	if err != nil {
		return nil, err
	}
	if string(raw) == string(before) {
		c.unchanged()
		return prefs, nil
	}
	if _, err = c.tx.Exec(`INSERT INTO user_settings(email,json,preferences,version) VALUES(?,'{}',?,1)
ON CONFLICT(email) DO UPDATE SET preferences=excluded.preferences`, c.user.Email, string(raw)); err != nil {
		return nil, err
	}
	if err = c.audit("preferences.update", "user", c.user.Email, "preferences", prefs); err != nil {
		return nil, err
	}
	return prefs, nil
}

func putSettings(c *Ctx) (any, error) {
	var in struct {
		Zone             *string   `json:"zone"`
		WeekStart        *int      `json:"weekStart"`
		DefaultMinutes   *int      `json:"defaultMinutes"`
		DefaultView      *string   `json:"defaultView"`
		SecondZone       *string   `json:"secondZone"`
		ReminderMinutes  *int      `json:"reminderMinutes"`
		SlotMinutes      *int      `json:"slotMinutes"`
		ShowWeekends     *bool     `json:"showWeekends"`
		ShowDeclined     *bool     `json:"showDeclined"`
		WorkingHoursOnly *bool     `json:"workingHoursOnly"`
		Team             *[]string `json:"team"`
		Version          *int      `json:"version"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	s, _, err := loadSettings(c)
	if err != nil {
		return nil, err
	}
	if in.Version == nil {
		return nil, invalid(c, map[string]string{"version": c.say("versionRequired")})
	}
	if *in.Version != s.Version {
		p := newProblem(409, "conflict", c.say("conflict"))
		p.Current = s
		return nil, p
	}
	bad := map[string]string{}
	if in.Zone != nil && *in.Zone == "" {
		s.Zone, s.ZoneChosen = defaultSettings(accountZone(c)).Zone, false
	} else if in.Zone != nil {
		if !knownZone(*in.Zone) {
			bad["zone"] = c.say("unknownZone")
		} else {
			s.Zone, s.ZoneChosen = *in.Zone, true
		}
	}
	if in.SecondZone != nil {
		if *in.SecondZone != "" && !knownZone(*in.SecondZone) {
			bad["secondZone"] = c.say("unknownZone")
		} else {
			s.SecondZone = *in.SecondZone
		}
	}
	if in.WeekStart != nil {
		if *in.WeekStart < 0 || *in.WeekStart > 6 {
			bad["weekStart"] = c.say("fieldInvalid")
		} else {
			s.WeekStart = *in.WeekStart
		}
	}
	length := func(field string, value *int, target *int, low, high int) {
		if value == nil {
			return
		}
		if *value < low || *value > high {
			bad[field] = c.say("fieldRange", low, high)
			return
		}
		*target = *value
	}
	length("defaultMinutes", in.DefaultMinutes, &s.DefaultMinutes, 5, 480)
	length("reminderMinutes", in.ReminderMinutes, &s.ReminderMinutes, 0, 10080)
	if in.SlotMinutes != nil {
		if *in.SlotMinutes != 15 && *in.SlotMinutes != 30 && *in.SlotMinutes != 60 {
			bad["slotMinutes"] = c.say("fieldInvalid")
		} else {
			s.SlotMinutes = *in.SlotMinutes
		}
	}
	if in.DefaultView != nil {
		if !oneOf(*in.DefaultView, settingsViews) {
			bad["defaultView"] = c.say("fieldInvalid")
		} else {
			s.DefaultView = *in.DefaultView
		}
	}
	if in.ShowWeekends != nil {
		s.ShowWeekends = *in.ShowWeekends
	}
	if in.ShowDeclined != nil {
		s.ShowDeclined = *in.ShowDeclined
	}
	if in.WorkingHoursOnly != nil {
		s.WorkingHoursOnly = *in.WorkingHoursOnly
	}
	if in.Team != nil {
		if len(*in.Team) > 8 {
			bad["team"] = c.say("fieldRange", 0, 8)
		} else {
			s.Team = []string{}
			for _, email := range *in.Team {
				s.Team = append(s.Team, strings.ToLower(strings.TrimSpace(email)))
			}
		}
	}
	if len(bad) > 0 {
		return nil, invalid(c, bad)
	}
	next := s.Version + 1
	stored := s
	stored.Version = 0
	raw, err := json.Marshal(stored)
	if err != nil {
		return nil, err
	}
	if _, err = c.tx.Exec(`INSERT INTO user_settings(email,json,preferences,version) VALUES(?,?,'{}',?)
ON CONFLICT(email) DO UPDATE SET json=excluded.json, version=excluded.version`, c.user.Email, string(raw), next); err != nil {
		return nil, err
	}
	s.Version = next
	if err = c.audit("settings.update", "user", c.user.Email, "settings", nil); err != nil {
		return nil, err
	}
	return s, nil
}

func listParam(c *Ctx) (string, error) {
	name := c.params["list"]
	if !savedViewListName.MatchString(name) {
		return "", newProblem(404, "notFound", c.say("notFound"))
	}
	return name, nil
}

func getSavedViews(c *Ctx) (any, error) {
	list, err := listParam(c)
	if err != nil {
		return nil, err
	}
	raw := "[]"
	err = c.tx.QueryRow("SELECT json FROM saved_views WHERE owner_email=? AND list=?", c.user.Email, list).Scan(&raw)
	if err != nil && err != sql.ErrNoRows {
		return nil, err
	}
	return object{"list": list, "views": json.RawMessage(raw)}, nil
}

func putSavedViews(c *Ctx) (any, error) {
	list, err := listParam(c)
	if err != nil {
		return nil, err
	}
	var in struct {
		Views json.RawMessage `json:"views"`
	}
	if err = c.decode(&in); err != nil {
		return nil, err
	}
	text := strings.TrimSpace(string(in.Views))
	if len(text) > savedViewsLimit {
		return nil, newProblem(413, "payloadTooLarge", c.say("tooLarge"))
	}
	var views []json.RawMessage
	if json.Unmarshal([]byte(text), &views) != nil || text == "null" {
		return nil, invalid(c, map[string]string{"views": c.say("fieldInvalid")})
	}
	before := "[]"
	if err = c.tx.QueryRow("SELECT json FROM saved_views WHERE owner_email=? AND list=?", c.user.Email, list).Scan(&before); err != nil && err != sql.ErrNoRows {
		return nil, err
	}
	if text == before {
		c.unchanged()
		return object{"list": list, "views": json.RawMessage(text)}, nil
	}
	if _, err = c.tx.Exec(`INSERT INTO saved_views(owner_email,list,json) VALUES(?,?,?)
ON CONFLICT(owner_email,list) DO UPDATE SET json=excluded.json`, c.user.Email, list, text); err != nil {
		return nil, err
	}
	if err = c.audit("savedViews.update", "savedViews", list, list, nil); err != nil {
		return nil, err
	}
	return object{"list": list, "views": json.RawMessage(text)}, nil
}
