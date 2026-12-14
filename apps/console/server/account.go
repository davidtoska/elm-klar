package main

import (
	"database/sql"
	"encoding/json"
	"strings"
)

func health(c *Ctx) (any, error) {
	var one int
	if err := c.db.QueryRow(`SELECT 1`).Scan(&one); err != nil {
		return nil, err
	}
	return healthAnswer{Status: "ok", App: "console", Schema: lastSchema()}, nil
}

// healthAnswer keeps the key order of COMMON 1.7.
type healthAnswer struct {
	Status string `json:"status"`
	App    string `json:"app"`
	Schema int    `json:"schema"`
}

// The ten theme keys of Klar.Theme, and the other values a preference may take.
var themeKeys = []string{"klar", "ocean", "teal", "indigo", "violet", "plum", "slate", "graphite", "sand", "contrast"}

var preferenceValues = map[string][]string{
	"locale":  {"en", "nb"},
	"mode":    {"light", "dark", "system"},
	"density": {"compact", "normal", "comfortable"},
	"theme":   themeKeys,
	"zone":    {"browser", "utc"},
}

func defaultPreferences() map[string]string {
	return map[string]string{"locale": "en", "mode": "system", "density": "normal", "theme": "klar", "zone": "browser"}
}

// loadPreferences returns the five keys, the stored ones over the defaults.
func loadPreferences(db DB, userID int64) (map[string]string, error) {
	out := defaultPreferences()
	var raw string
	err := db.QueryRow(`SELECT json FROM preferences WHERE user_id=?`, userID).Scan(&raw)
	if err == sql.ErrNoRows {
		return out, nil
	}
	if err != nil {
		return nil, err
	}
	stored := map[string]string{}
	if json.Unmarshal([]byte(raw), &stored) == nil {
		for k, v := range stored {
			if _, known := out[k]; known {
				out[k] = v
			}
		}
	}
	return out, nil
}

// putPreferences takes any of the five keys; an unknown key or value is 422.
func putPreferences(c *Ctx) (any, error) {
	in := map[string]any{}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	v := fieldErrors{}
	for key, val := range in {
		allowed, known := preferenceValues[key]
		text, isText := val.(string)
		if !known {
			v.add(key, c.say("Unknown setting.", "Ukjent innstilling."))
			continue
		}
		ok := false
		for _, a := range allowed {
			ok = ok || (isText && a == text)
		}
		if !ok {
			v.add(key, c.say("This value is not allowed.", "Denne verdien er ikke tillatt."))
		}
	}
	if err := v.err(); err != nil {
		return nil, err
	}
	prefs, err := loadPreferences(c.db, c.user.ID)
	if err != nil {
		return nil, err
	}
	var diff []change
	for key, val := range in {
		text := val.(string)
		if prefs[key] != text {
			diff = append(diff, change{Field: key, From: prefs[key], To: text})
			prefs[key] = text
		}
	}
	raw, err := json.Marshal(prefs)
	if err != nil {
		return nil, err
	}
	if _, err := c.db.Exec(`INSERT INTO preferences(user_id,json) VALUES(?,?) ON CONFLICT(user_id) DO UPDATE SET json=excluded.json`, c.user.ID, string(raw)); err != nil {
		return nil, err
	}
	if err := c.audit("preferences.update", "user", c.user.ID, c.user.Name+" changed their settings", changes(diff...)); err != nil {
		return nil, err
	}
	return prefs, nil
}

// getPermissions is the tenant permission catalogue with the five system roles' cells.
func getPermissions(c *Ctx) (any, error) {
	roles := []map[string]any{}
	for _, r := range systemRoles() {
		roles = append(roles, map[string]any{"id": r.ID, "key": r.Key, "name": r.Name, "description": r.Description,
			"locked": true, "permissions": r.Permissions})
	}
	return map[string]any{"groups": tenantGroups, "roles": roles}, nil
}

type demoAccount struct {
	Email, Name, Kind, Role, Tenant, Password string
}

// demoAccounts are the eight demo users (section 2). Passwords are synthetic and listed in the README.
var demoAccounts = []demoAccount{
	{"astrid@fjordbase.example", "Astrid Lund", "staff", "admin", "", "console-admin-1"},
	{"ingrid@fjordbase.example", "Ingrid Solberg", "staff", "support", "", "console-support-1"},
	{"jonas@fjordbase.example", "Jonas Berg", "staff", "billing", "", "console-billing-1"},
	{"marte@fjordbase.example", "Marte Nilsen", "staff", "engineer", "", "console-engineer-1"},
	{"sindre@fjordbase.example", "Sindre Aas", "staff", "viewer", "", "console-viewer-1"},
	{"kari@nordlys.example", "Kari Nordmann", "member", "owner", "nordlys", "console-owner-1"},
	{"ola@nordlys.example", "Ola Hansen", "member", "integrations", "nordlys", "console-integrations-1"},
	{"emma@nordlys.example", "Emma Dahl", "member", "member", "nordlys", "console-member-1"},
}

// demoUsersList exists only with --demo: name, email, scope and role of the eight demo users.
func demoUsersList(c *Ctx) (any, error) {
	items := []map[string]any{}
	for _, d := range demoAccounts {
		var roleName, tenantName string
		var tenantID int64
		err := c.db.QueryRow(`SELECT COALESCE(r.name,''), COALESCE(t.name,''), COALESCE(t.id,0) FROM users u
LEFT JOIN roles r ON r.id=u.role_id LEFT JOIN tenants t ON t.id=u.tenant_id WHERE u.email=?`, d.Email).Scan(&roleName, &tenantName, &tenantID)
		if err != nil {
			continue
		}
		if d.Kind == "staff" {
			roleName = strings.ToUpper(d.Role[:1]) + d.Role[1:]
		}
		items = append(items, map[string]any{"name": d.Name, "email": d.Email, "scope": d.Kind, "role": d.Role,
			"roleName": roleName, "tenantId": nullable(tenantID), "tenantName": tenantName})
	}
	return map[string]any{"items": items}, nil
}
