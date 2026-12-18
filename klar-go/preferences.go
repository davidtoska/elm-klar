package klar

import (
	"bytes"
	"database/sql"
	"encoding/json"
	"errors"
)

const preferencesSchema = `
CREATE TABLE IF NOT EXISTS klar_preferences(
  user_id INTEGER NOT NULL,
  tenant_id INTEGER NOT NULL DEFAULT 0,
  locale TEXT NOT NULL DEFAULT '',
  theme TEXT NOT NULL DEFAULT '',
  density TEXT NOT NULL DEFAULT '',
  extra TEXT NOT NULL DEFAULT '{}',
  updated_at TEXT NOT NULL,
  PRIMARY KEY(user_id, tenant_id)
);
`

const maxPreferencesExtra = 32 << 10 // 32 KiB

// Preferences holds a user's UI preferences and optional application-specific JSON extras.
type Preferences struct {
	Locale  string          `json:"locale"`
	Theme   string          `json:"theme"`
	Density string          `json:"density"`
	Extra   json.RawMessage `json:"extra"`
}

var (
	validPrefLocales = map[string]bool{
		"":   true,
		"en": true,
		"nb": true,
	}
	validPrefThemes = map[string]bool{
		"":         true,
		"light":    true,
		"dark":     true,
		"system":   true,
		"klar":     true,
		"ocean":    true,
		"teal":     true,
		"indigo":   true,
		"violet":   true,
		"plum":     true,
		"slate":    true,
		"graphite": true,
		"sand":     true,
		"contrast": true,
	}
	validPrefDensities = map[string]bool{
		"":            true,
		"compact":     true,
		"normal":      true,
		"comfortable": true,
	}
)

// EnablePreferences creates the klar_preferences table and registers GET and PUT
// /api/preferences for signed-in users, scoped per (user, tenant).
func (a *App[U]) EnablePreferences() error {
	if _, err := a.db.Exec(preferencesSchema); err != nil {
		return err
	}
	a.Route("GET /api/preferences", SignedIn, a.getPreferences)
	a.Route("PUT /api/preferences", SignedIn, a.putPreferences)
	return nil
}

func (a *App[U]) getPreferences(c *Ctx[U]) (any, error) {
	var p Preferences
	var extra string
	err := c.DB.QueryRow(
		`SELECT locale, theme, density, extra FROM klar_preferences WHERE user_id = ? AND tenant_id = ?`,
		c.userID, c.Tenant(),
	).Scan(&p.Locale, &p.Theme, &p.Density, &extra)
	if errors.Is(err, sql.ErrNoRows) {
		return Preferences{Extra: json.RawMessage(`{}`)}, nil
	}
	if err != nil {
		return nil, err
	}
	if extra == "" {
		extra = "{}"
	}
	p.Extra = json.RawMessage(extra)
	return p, nil
}

func (a *App[U]) putPreferences(c *Ctx[U]) (any, error) {
	var in Preferences
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	f := c.Fields()
	if !validPrefLocales[in.Locale] {
		f.Add("locale", "Use en, nb, or leave empty.", "Bruk en, nb, eller la feltet stå tomt.")
	}
	if !validPrefThemes[in.Theme] {
		f.Add("theme", "Unknown theme or mode.", "Ukjent tema eller modus.")
	}
	if !validPrefDensities[in.Density] {
		f.Add("density", "Use compact, normal, comfortable, or leave empty.", "Bruk compact, normal, comfortable, eller la feltet stå tomt.")
	}
	extra, ok := normalizeJSONObject(in.Extra, maxPreferencesExtra)
	if !ok {
		f.Add("extra", "Must be a JSON object of at most 32 KiB.", "Må være et JSON-objekt på høyst 32 KiB.")
	}
	if err := f.Err(); err != nil {
		return nil, err
	}
	now := stamp(c.Now())
	if _, err := c.DB.Exec(`
		INSERT INTO klar_preferences(user_id, tenant_id, locale, theme, density, extra, updated_at)
		VALUES(?, ?, ?, ?, ?, ?, ?)
		ON CONFLICT(user_id, tenant_id) DO UPDATE SET
			locale = excluded.locale,
			theme = excluded.theme,
			density = excluded.density,
			extra = excluded.extra,
			updated_at = excluded.updated_at`,
		c.userID, c.Tenant(), in.Locale, in.Theme, in.Density, extra, now,
	); err != nil {
		return nil, err
	}
	detail := map[string]string{
		"locale":  in.Locale,
		"theme":   in.Theme,
		"density": in.Density,
	}
	if err := c.Audit("preferences.update", "preferences", c.userID, "Preferences updated", detail); err != nil {
		return nil, err
	}
	return Preferences{
		Locale:  in.Locale,
		Theme:   in.Theme,
		Density: in.Density,
		Extra:   json.RawMessage(extra),
	}, nil
}

// normalizeJSONObject validates that raw is empty (normalized to "{}") or a valid JSON
// object within maxBytes, returning its compact JSON encoding.
func normalizeJSONObject(raw json.RawMessage, maxBytes int) (string, bool) {
	trimmed := bytes.TrimSpace(raw)
	if len(trimmed) == 0 {
		return "{}", true
	}
	if len(trimmed) > maxBytes {
		return "", false
	}
	if trimmed[0] != '{' {
		return "", false
	}
	var obj map[string]any
	if err := json.Unmarshal(trimmed, &obj); err != nil || obj == nil {
		return "", false
	}
	var buf bytes.Buffer
	if err := json.Compact(&buf, trimmed); err != nil {
		return "", false
	}
	if buf.Len() > maxBytes {
		return "", false
	}
	return buf.String(), true
}
