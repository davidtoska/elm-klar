package main

import (
	"database/sql"
	"encoding/json"
	"sort"
	"sync"
)

// The legacy aggregate (users, calendars, per-calendar preferences) is still read whole by
// the legacy handlers, but it is no longer rewritten whole (N6c):
//
//   - loadState remembers the canonical JSON of every row it read (state.seen);
//   - saveState compares the state with what was read and upserts only the rows that
//     changed (record plus the derived columns), and deletes only the rows that went away,
//     so columns added to those tables by later migrations survive a legacy write;
//   - triggers give metadata.state_version a new random value whenever a row of users,
//     calendars or preferences changes, by whatever writer and in whatever process;
//   - store.cachedState reuses the rows read before when the version is unchanged.
//
// Sessions are not part of the aggregate: they are looked up and written by SQL.

// stateRow is one row of the aggregate as canonical JSON (json.Marshal of the decoded
// value, so a row that was read and not changed compares equal).
type stateRow struct {
	key, key2, json string
}

type stateRows struct {
	users, calendars, prefs []stateRow // users in rowid order; calendars by id; prefs by email, calendar
}

// stateCache is the process-wide copy of the aggregate's rows, valid for one version.
type stateCache struct {
	mu      sync.Mutex
	version string
	rows    *stateRows
}

// legacyStore is the JSON shape of the former Node store, read once by --import-json.
type legacyStore struct {
	Users     []*user                      `json:"users"`
	Sessions  map[string]string            `json:"sessions"`
	Calendars map[string]*calendar         `json:"calendars"`
	Prefs     map[string]map[string]object `json:"prefs"`
}

func calendarJSON(c *calendar) (string, error) {
	resource := *c
	resource.Events = nil
	raw, err := json.Marshal(resource)
	return string(raw), err
}

// rowsOf gives the canonical rows of a state.
func rowsOf(d *state) (*stateRows, error) {
	rows := &stateRows{}
	for _, u := range d.Users {
		raw, err := json.Marshal(u)
		if err != nil {
			return nil, err
		}
		rows.users = append(rows.users, stateRow{key: u.Email, json: string(raw)})
	}
	for _, c := range sortedCalendars(d) {
		raw, err := calendarJSON(c)
		if err != nil {
			return nil, err
		}
		rows.calendars = append(rows.calendars, stateRow{key: c.ID, json: raw})
	}
	emails := make([]string, 0, len(d.Prefs))
	for email := range d.Prefs {
		emails = append(emails, email)
	}
	sort.Strings(emails)
	for _, email := range emails {
		cals := make([]string, 0, len(d.Prefs[email]))
		for cal := range d.Prefs[email] {
			cals = append(cals, cal)
		}
		sort.Strings(cals)
		for _, cal := range cals {
			raw, err := json.Marshal(d.Prefs[email][cal])
			if err != nil {
				return nil, err
			}
			rows.prefs = append(rows.prefs, stateRow{key: email, key2: cal, json: string(raw)})
		}
	}
	return rows, nil
}

// stateFromRows decodes a fresh state (no memory shared with the rows or another state).
func stateFromRows(rows *stateRows) (*state, error) {
	d := emptyState()
	for _, r := range rows.users {
		var u user
		if err := json.Unmarshal([]byte(r.json), &u); err != nil {
			return nil, err
		}
		d.Users = append(d.Users, &u)
	}
	for _, r := range rows.calendars {
		var c calendar
		if err := json.Unmarshal([]byte(r.json), &c); err != nil {
			return nil, err
		}
		c.Events = map[string]object{}
		d.Calendars[r.key] = &c
	}
	for _, r := range rows.prefs {
		var p object
		if err := json.Unmarshal([]byte(r.json), &p); err != nil {
			return nil, err
		}
		if d.Prefs[r.key] == nil {
			d.Prefs[r.key] = map[string]object{}
		}
		d.Prefs[r.key][r.key2] = p
	}
	d.seen = rows
	return d, nil
}

// readStateRows reads the aggregate's tables and returns their canonical rows.
func readStateRows(connection queryer) (*stateRows, error) {
	d := emptyState()
	read := func(query string, consume func(*sql.Rows) error) error {
		rows, err := connection.Query(query)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			if err := consume(rows); err != nil {
				return err
			}
		}
		return rows.Err()
	}
	if err := read("SELECT record FROM users ORDER BY rowid", func(rows *sql.Rows) error {
		var raw string
		if err := rows.Scan(&raw); err != nil {
			return err
		}
		var u user
		if err := json.Unmarshal([]byte(raw), &u); err != nil {
			return err
		}
		d.Users = append(d.Users, &u)
		return nil
	}); err != nil {
		return nil, err
	}
	if err := read("SELECT record FROM calendars ORDER BY rowid", func(rows *sql.Rows) error {
		var raw string
		if err := rows.Scan(&raw); err != nil {
			return err
		}
		var c calendar
		if err := json.Unmarshal([]byte(raw), &c); err != nil {
			return err
		}
		d.Calendars[c.ID] = &c
		return nil
	}); err != nil {
		return nil, err
	}
	if err := read("SELECT email,calendar_id,record FROM preferences", func(rows *sql.Rows) error {
		var email, cal, raw string
		if err := rows.Scan(&email, &cal, &raw); err != nil {
			return err
		}
		var p object
		if err := json.Unmarshal([]byte(raw), &p); err != nil {
			return err
		}
		if d.Prefs[email] == nil {
			d.Prefs[email] = map[string]object{}
		}
		d.Prefs[email][cal] = p
		return nil
	}); err != nil {
		return nil, err
	}
	return rowsOf(d)
}

// loadState reads the aggregate from the database, without the cache.
func loadState(connection queryer) (*state, error) {
	rows, err := readStateRows(connection)
	if err != nil {
		return nil, err
	}
	return stateFromRows(rows)
}

// stateVersion is metadata.state_version, or "" before the migration made it.
func stateVersion(tx *sql.Tx) (string, error) {
	var version string
	err := tx.QueryRow("SELECT value FROM metadata WHERE key='state_version'").Scan(&version)
	if err == sql.ErrNoRows {
		return "", nil
	}
	return version, err
}

// cachedState is loadState through the process-wide copy: when state_version is the one
// the copy was read at, no table of the aggregate is read. A version is a random value
// that a rolled-back write cannot give again, so a copy is never taken for another state.
func (s *store) cachedState(tx *sql.Tx) (*state, error) {
	version, err := stateVersion(tx)
	if err != nil {
		return nil, err
	}
	s.cache.mu.Lock()
	rows := s.cache.rows
	hit := version != "" && version == s.cache.version && rows != nil
	s.cache.mu.Unlock()
	if !hit {
		if rows, err = readStateRows(tx); err != nil {
			return nil, err
		}
		if version != "" {
			s.cache.mu.Lock()
			s.cache.version, s.cache.rows = version, rows
			s.cache.mu.Unlock()
		}
	}
	return stateFromRows(rows)
}

// saveState writes the difference between the state and what was read into it. The
// caller holds one IMMEDIATE transaction from load through save, which also serializes
// writes from distinct server processes sharing the same database.
func saveState(tx *sql.Tx, d *state) error {
	now, err := rowsOf(d)
	if err != nil {
		return err
	}
	before := d.seen
	if before == nil {
		before = &stateRows{}
	}
	index := func(rows []stateRow) map[[2]string]string {
		m := make(map[[2]string]string, len(rows))
		for _, r := range rows {
			m[[2]string{r.key, r.key2}] = r.json
		}
		return m
	}
	changed := func(old map[[2]string]string, r stateRow) bool {
		raw, ok := old[[2]string{r.key, r.key2}]
		return !ok || raw != r.json
	}
	oldUsers, oldCalendars, oldPrefs := index(before.users), index(before.calendars), index(before.prefs)
	for _, r := range now.users {
		if changed(oldUsers, r) {
			if _, err = tx.Exec("INSERT INTO users(email,record) VALUES(?,?) ON CONFLICT(email) DO UPDATE SET record=excluded.record", r.key, r.json); err != nil {
				return err
			}
		}
	}
	for _, r := range now.calendars {
		if changed(oldCalendars, r) {
			if err = putCalendarRow(tx, d.Calendars[r.key], calendarKind(d, d.Calendars[r.key])); err != nil {
				return err
			}
		}
	}
	for _, r := range now.prefs {
		if changed(oldPrefs, r) {
			if _, err = tx.Exec("INSERT INTO preferences(email,calendar_id,record) VALUES(?,?,?) ON CONFLICT(email,calendar_id) DO UPDATE SET record=excluded.record", r.key, r.key2, r.json); err != nil {
				return err
			}
		}
	}
	newUsers, newCalendars, newPrefs := index(now.users), index(now.calendars), index(now.prefs)
	for _, r := range before.prefs {
		if _, ok := newPrefs[[2]string{r.key, r.key2}]; !ok {
			if _, err = tx.Exec("DELETE FROM preferences WHERE email=? AND calendar_id=?", r.key, r.key2); err != nil {
				return err
			}
		}
	}
	for _, r := range before.calendars {
		if _, ok := newCalendars[[2]string{r.key, r.key2}]; !ok {
			if _, err = tx.Exec("DELETE FROM calendars WHERE id=?", r.key); err != nil {
				return err
			}
		}
	}
	for _, r := range before.users {
		if _, ok := newUsers[[2]string{r.key, r.key2}]; !ok {
			if _, err = tx.Exec("DELETE FROM users WHERE email=?", r.key); err != nil {
				return err
			}
		}
	}
	if d.seen == nil {
		if _, err = tx.Exec("INSERT OR IGNORE INTO metadata(key,value) VALUES('initialized','1')"); err != nil {
			return err
		}
	}
	d.seen = now
	return nil
}

// calendarKind: external (a Google mirror), personal (the primary calendar of a user),
// otherwise team. Holiday calendars (N7a) keep their kind through putCalendarRow.
func calendarKind(d *state, c *calendar) string {
	switch {
	case c.External:
		return "external"
	case d.findUser(c.ID) != nil:
		return "personal"
	}
	return "team"
}

// calendarOwner is the first user with the owner role, else the first user in the ACL.
func calendarOwner(c *calendar) string {
	fallback := ""
	for _, r := range c.ACL {
		scope := obj(r["scope"])
		if str(scope["type"]) != "user" {
			continue
		}
		if str(r["role"]) == "owner" {
			return str(scope["value"])
		}
		if fallback == "" {
			fallback = str(scope["value"])
		}
	}
	return fallback
}

// putCalendarRow upserts one calendar: its record, its derived columns and its ACL rows.
// Columns it does not name (country, and any added later) keep their values.
func putCalendarRow(tx *sql.Tx, c *calendar, kind string) error {
	raw, err := calendarJSON(c)
	if err != nil {
		return err
	}
	if _, err = tx.Exec(`INSERT INTO calendars(id,record,kind,owner_email,summary,zone) VALUES(?,?,?,?,?,?)
ON CONFLICT(id) DO UPDATE SET record=excluded.record, kind=CASE WHEN calendars.kind='holiday' THEN 'holiday' ELSE excluded.kind END,
 owner_email=excluded.owner_email, summary=excluded.summary, zone=excluded.zone`,
		c.ID, raw, kind, calendarOwner(c), c.Summary, c.TimeZone); err != nil {
		return err
	}
	return putCalendarACL(tx, c)
}

func putCalendarACL(tx *sql.Tx, c *calendar) error {
	if _, err := tx.Exec("DELETE FROM calendar_acl WHERE calendar_id=?", c.ID); err != nil {
		return err
	}
	for _, r := range c.ACL {
		scope := obj(r["scope"])
		if _, err := tx.Exec("INSERT INTO calendar_acl(calendar_id,scope_type,scope_value,role) VALUES(?,?,?,?)", c.ID, str(scope["type"]), str(scope["value"]), str(r["role"])); err != nil {
			return err
		}
	}
	return nil
}

// backfillAggregateTables fills the derived calendar columns and calendar_acl of a
// database made before migration "aggregate tables".
func backfillAggregateTables(tx *sql.Tx) error {
	d, err := loadState(tx)
	if err != nil {
		return err
	}
	for _, c := range sortedCalendars(d) {
		if _, err = tx.Exec("UPDATE calendars SET kind=?, owner_email=?, summary=?, zone=? WHERE id=?", calendarKind(d, c), calendarOwner(c), c.Summary, c.TimeZone, c.ID); err != nil {
			return err
		}
		if err = putCalendarACL(tx, c); err != nil {
			return err
		}
	}
	return nil
}

// sessionUser is the address a session token belongs to, or "" for an unknown token.
func sessionUser(tx *sql.Tx, token string) (string, error) {
	var email string
	err := tx.QueryRow("SELECT email FROM sessions WHERE token=?", token).Scan(&email)
	if err == sql.ErrNoRows {
		return "", nil
	}
	return email, err
}

func insertSession(tx *sql.Tx, token, email string, createdUtc int64) error {
	_, err := tx.Exec("INSERT OR REPLACE INTO sessions(token,email,created_utc) VALUES(?,?,?)", token, email, createdUtc)
	return err
}

func deleteSession(tx *sql.Tx, token string) error {
	_, err := tx.Exec("DELETE FROM sessions WHERE token=?", token)
	return err
}
