package main

import (
	"encoding/json"
	"strings"
)

// Preferences are the object Settings.encodePreferences writes (COMMON 1.14), stored per
// user. Only the nine tokens are accepted; a missing key keeps the client's own value.
type Preferences struct {
	Locale  string `json:"locale,omitempty"`
	Mode    string `json:"mode,omitempty"`
	Density string `json:"density,omitempty"`
}

// words is what the audit log says about the choices, in the words of the settings page. The
// client has the Norwegian (Copy.Trail).
func (p Preferences) words() string {
	parts := []string{}
	add := func(setting, value string, names map[string]string) {
		if name := names[value]; name != "" {
			parts = append(parts, setting+": "+name)
		}
	}
	add("Language", p.Locale, map[string]string{"en": "English", "nb": "Norwegian"})
	add("Appearance", p.Mode, map[string]string{"light": "Light", "dark": "Dark", "system": "Follow the system"})
	add("Density", p.Density, map[string]string{"compact": "Compact", "normal": "Normal", "comfortable": "Comfortable"})
	return strings.Join(parts, ", ")
}

// preferencesOf is the stored object of a user, or nil when there is none (the client then
// keeps what it has).
func preferencesOf(db DB, userID int64) *Preferences {
	var text string
	if err := db.QueryRow(`SELECT json FROM preferences WHERE user_id=?`, userID).Scan(&text); err != nil {
		return nil
	}
	var p Preferences
	if json.Unmarshal([]byte(text), &p) != nil {
		return nil
	}
	return &p
}

func putPreferences(c *Ctx) (any, error) {
	var in Preferences
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	v := fieldErrors{}
	check := func(field, value string, allowed ...string) {
		if value == "" {
			return
		}
		for _, a := range allowed {
			if value == a {
				return
			}
		}
		v.add(field, c.say("Unknown value.", "Ukjent verdi."))
	}
	check("locale", in.Locale, "en", "nb")
	check("mode", in.Mode, "light", "dark", "system")
	check("density", in.Density, "compact", "normal", "comfortable")
	if err := v.err(); err != nil {
		return nil, err
	}
	text, err := json.Marshal(in)
	if err != nil {
		return nil, err
	}
	if _, err := c.db.Exec(`INSERT INTO preferences(user_id,json) VALUES(?,?) ON CONFLICT(user_id) DO UPDATE SET json=excluded.json`, c.user.ID, string(text)); err != nil {
		return nil, err
	}
	if err := c.audit("user.preferences", "user", c.user.ID, in.words()); err != nil {
		return nil, err
	}
	return in, nil
}
