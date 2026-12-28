package klar

import (
	"bytes"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"maps"
	"regexp"
	"slices"
	"strings"
	"time"
	"unicode/utf8"
)

// What the package keeps for each user: preferences, saved views and notifications. All of
// it belongs to the user of the session (Ctx.userID), never to c.User, whom Config.Tenant
// may have swapped for the one they act for.

const (
	maxViews       = 100
	maxViewBytes   = 64 << 10
	maxDefaultView = 200 // characters
	maxNoticeIDs   = 500
)

// The queries of this file, in constants so that a test can ask SQLite for their plans.
const (
	preferencesQuery = `SELECT json FROM klar_preferences WHERE user_id=?`
	viewsQuery       = `SELECT views,default_view FROM klar_saved_views WHERE user_id=? AND list=?`
	// The newest hundred, and the newest hundred that are unread: marking what is shown as
	// read, again and again, then empties an inbox of any size. How many are unread is in the
	// same statement, so that the two are of one moment: an unread notice is always a row.
	inboxQuery = `SELECT id,at,kind,params,entity,entity_id,read_at IS NULL,(` + unreadQuery + `) FROM klar_notifications WHERE id IN (
  SELECT id FROM (SELECT id FROM klar_notifications WHERE user_id=?1 AND dismissed_at IS NULL ORDER BY id DESC LIMIT 100)
  UNION
  SELECT id FROM (SELECT id FROM klar_notifications WHERE user_id=?1 AND dismissed_at IS NULL AND read_at IS NULL ORDER BY id DESC LIMIT 100))
ORDER BY id DESC`
	unreadQuery = `SELECT count(*) FROM klar_notifications WHERE user_id=?1 AND dismissed_at IS NULL AND read_at IS NULL`
	newestQuery = `SELECT id FROM klar_notifications WHERE user_id=? AND dismissed_at IS NULL ORDER BY id DESC LIMIT 1`
	// ?1 is the moment, ?2 the user and ?3 the ids as a JSON array. The + keeps SQLite on
	// the ids: by the user's index it would read the whole inbox.
	readUpdate    = `UPDATE klar_notifications SET read_at=?1 WHERE id IN (SELECT value FROM json_each(?3)) AND +user_id=?2 AND read_at IS NULL`
	dismissUpdate = `UPDATE klar_notifications SET dismissed_at=?1,read_at=COALESCE(read_at,?1) WHERE id IN (SELECT value FROM json_each(?3)) AND +user_id=?2 AND dismissed_at IS NULL`
)

// ServePreferences adds PUT /api/preferences, which keeps the signed-in user's choice of
// locale ("en", "nb"), mode ("light", "dark", "system") and density ("compact", "normal",
// "comfortable"). more are the application's own keys, each with every value it may have;
// nil for none. A key that is not declared is a 400, a value that is not allowed a 422.
//
// The request is any part of the preferences, laid over what is stored; the answer is all
// of them. Config.Session answers them to the client from [Ctx.Preferences]. The stored
// locale is then the language of every request with a session (see Language in the package
// documentation). A request that changes nothing writes no audit row.
//
// Call it after Open, beside App.Route, and once. It panics on a key of the package's own,
// an empty key or a key without values.
//
//	app.ServePreferences(map[string][]string{"zone": {"browser", "utc"}})
func (a *App[U]) ServePreferences(more map[string][]string) {
	declared := map[string][]string{
		"locale":  {"en", "nb"},
		"mode":    {"light", "dark", "system"},
		"density": {"compact", "normal", "comfortable"},
	}
	for key, values := range more {
		switch {
		case key == "":
			panic("klar: ServePreferences got an empty key")
		case key == "locale" || key == "mode" || key == "density":
			panic("klar: ServePreferences got the key " + key + ", which is the package's own")
		case len(values) == 0:
			panic("klar: ServePreferences got the key " + key + " with no values")
		}
		declared[key] = slices.Clone(values)
	}
	a.Route("PUT /api/preferences", SignedIn, a.putPreferences)
	a.preferences = declared
}

// Preferences is what the user of the session has chosen, for Config.Session to answer: only
// declared keys with allowed values. It is nil (null in JSON) when they never chose
// anything, when the request has no session, and when the stored text is not a JSON object;
// the client then keeps the browser's choice. After Ctx.SignIn it is the new user's. While
// Config.Tenant lets the user act for someone else, it is still the real user's. The map is
// the caller's to change.
//
// It is an error in an application that has not called [App.ServePreferences].
//
//	Session: func(c *klar.Ctx[*User]) (any, error) {
//		preferences, err := c.Preferences()
//		return map[string]any{"name": c.User.Name, "preferences": preferences}, err
//	},
func (c *Ctx[U]) Preferences() (map[string]string, error) {
	if c.app.preferences == nil {
		return nil, errors.New("klar: Ctx.Preferences in an application that has not called App.ServePreferences")
	}
	if !c.signedIn {
		return nil, nil
	}
	return c.app.storedPreferences(c.DB, c.userID)
}

func (a *App[U]) storedPreferences(db DB, userID int64) (map[string]string, error) {
	var text string
	err := db.QueryRow(preferencesQuery, userID).Scan(&text)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	var stored map[string]any
	if json.Unmarshal([]byte(text), &stored) != nil || stored == nil {
		return nil, nil
	}
	out := map[string]string{}
	for key, value := range stored {
		if s, ok := value.(string); ok && contains(a.preferences[key], s) {
			out[key] = s
		}
	}
	return out, nil
}

// storedLanguage is the locale the user has stored, "" when they have none or when the
// application has not called ServePreferences.
func (a *App[U]) storedLanguage(db DB, userID int64) (string, error) {
	if a.preferences == nil {
		return "", nil
	}
	stored, err := a.storedPreferences(db, userID)
	return stored["locale"], err
}

// putPreferences is PUT /api/preferences.
func (a *App[U]) putPreferences(c *Ctx[U]) (any, error) {
	var in map[string]json.RawMessage
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if in == nil { // the body was null
		return nil, c.Fail(400, "badRequest", "The request body is not valid.", "Forespørselen er ugyldig.")
	}
	keys := slices.Sorted(maps.Keys(in))
	for _, key := range keys {
		if a.preferences[key] == nil {
			return nil, c.Fail(400, "badRequest", fmt.Sprintf("There is no preference %.60q.", key), fmt.Sprintf("Det finnes ingen innstilling %.60q.", key))
		}
	}
	stored, err := c.Preferences()
	if err != nil {
		return nil, err
	}
	if stored == nil {
		stored = map[string]string{}
	}
	f := c.Fields()
	var changes []Change
	for _, key := range keys {
		var value *string // stays nil for null
		if json.Unmarshal(in[key], &value) != nil || value == nil || !contains(a.preferences[key], *value) {
			allowed := strings.Join(a.preferences[key], ", ")
			f.Add(key, "Choose one of: "+allowed+".", "Velg en av: "+allowed+".")
			continue
		}
		if old, ok := stored[key]; !ok || old != *value {
			changes = append(changes, Change{Field: key, From: old, To: *value})
			stored[key] = *value
		}
	}
	if err = f.Err(); err != nil {
		return nil, err
	}
	if len(changes) == 0 {
		c.NoAudit()
		return stored, nil
	}
	text, err := json.Marshal(stored)
	if err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`INSERT INTO klar_preferences(user_id,json) VALUES(?,?) ON CONFLICT(user_id) DO UPDATE SET json=excluded.json`, c.userID, string(text)); err != nil {
		return nil, err
	}
	c.stored = stored["locale"]
	c.setLanguage()
	return stored, c.Audit("preferences.update", "preferences", c.userID, "Preferences changed", changes)
}

var listName = regexp.MustCompile(`^[a-z][a-z0-9-]{0,40}$`)

// ServeViews adds GET and PUT /api/saved-views/{list}, which keep each user's own saved
// views of the lists named here; any other list is a 404. A list is lower-case letters,
// digits and hyphens, at most 41 characters, and starts with a letter.
//
// The answer of both is {"views", "default"}. views is what the client stored, or null when
// this user never saved that list ([] is a list saved as empty). default names a view that is
// not among them (a fixed one of the client's own), or is null. The package reads no more of
// a view than that it is an object with a name. A PUT of what is stored already writes no
// audit row.
//
// Call it after Open, beside App.Route, once with every list. It panics with no list, a list
// that is not named so, or one named twice.
//
//	app.ServeViews("orders", "customers")
func (a *App[U]) ServeViews(lists ...string) {
	if len(lists) == 0 {
		panic("klar: ServeViews got no list")
	}
	known := map[string]bool{}
	for _, list := range lists {
		if !listName.MatchString(list) {
			panic(fmt.Sprintf("klar: ServeViews got the list %q; use a-z, 0-9 and -, a letter first and at most 41 characters", list))
		}
		if known[list] {
			panic("klar: ServeViews got the list " + list + " twice")
		}
		known[list] = true
	}
	of := func(h func(c *Ctx[U], list string) (any, error)) Handler[U] {
		return func(c *Ctx[U]) (any, error) {
			list := c.R.PathValue("list")
			if !known[list] {
				return nil, c.NotFound()
			}
			return h(c, list)
		}
	}
	a.Route("GET /api/saved-views/{list}", SignedIn, of(getViews[U]))
	a.Route("PUT /api/saved-views/{list}", SignedIn, of(putViews[U]))
}

// savedViews is the body of both routes of ServeViews. Views is a JSON array, or null in the
// answer to a user who never saved the list.
type savedViews struct {
	Views   json.RawMessage `json:"views"`
	Default *string         `json:"default"`
}

func getViews[U Account](c *Ctx[U], list string) (any, error) { return storedViews(c, list) }

func storedViews[U Account](c *Ctx[U], list string) (savedViews, error) {
	var text string
	var chosen sql.NullString
	err := c.DB.QueryRow(viewsQuery, c.userID, list).Scan(&text, &chosen)
	if errors.Is(err, sql.ErrNoRows) {
		return savedViews{}, nil
	}
	if err != nil {
		return savedViews{}, err
	}
	out := savedViews{}
	// Text that is no array can only come from a migration or a seed, and nobody can read it.
	var views []json.RawMessage
	if json.Unmarshal([]byte(text), &views) == nil && views != nil {
		out.Views = json.RawMessage(text)
	}
	if chosen.Valid {
		out.Default = &chosen.String
	}
	return out, nil
}

func putViews[U Account](c *Ctx[U], list string) (any, error) {
	var in savedViews
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	f := c.Fields()
	var views []json.RawMessage
	switch err := json.Unmarshal(in.Views, &views); {
	case err != nil || views == nil: // left out and null too
		f.Add("views", "Send a list of views.", "Send en liste med visninger.")
	case len(views) > maxViews:
		f.Add("views", "At most 100 views.", "Høyst 100 visninger.")
	case len(in.Views) > maxViewBytes:
		f.Add("views", "The views take too much space.", "Visningene tar for mye plass.")
	default:
		for _, view := range views {
			var members map[string]any
			if json.Unmarshal(view, &members) != nil {
				members = nil
			}
			if name, _ := members["name"].(string); strings.TrimSpace(name) == "" {
				f.Add("views", "A view needs a name.", "En visning trenger et navn.")
				break
			}
		}
	}
	if in.Default != nil && utf8.RuneCountInString(*in.Default) > maxDefaultView {
		f.Add("default", "At most 200 characters.", "Høyst 200 tegn.")
	}
	if err := f.Err(); err != nil {
		return nil, err
	}
	// The client sends its list again when an answer was lost: that is no change to record.
	old, err := storedViews(c, list)
	if err != nil {
		return nil, err
	}
	if bytes.Equal(old.Views, in.Views) && (old.Default == nil) == (in.Default == nil) && (in.Default == nil || *old.Default == *in.Default) {
		c.NoAudit()
		return in, nil
	}
	if _, err = c.DB.Exec(`INSERT INTO klar_saved_views(user_id,list,views,default_view) VALUES(?,?,?,?)
ON CONFLICT(user_id,list) DO UPDATE SET views=excluded.views,default_view=excluded.default_view`, c.userID, list, string(in.Views), in.Default); err != nil {
		return nil, err
	}
	return in, c.Audit("savedViews.update", "savedViews", 0, "Saved views changed: "+list, nil)
}

// Notification is one notice to a user: a code and its values, never a finished sentence,
// since the client words it in the reader's language and shows it long after it was sent.
type Notification struct {
	// Kind is a code the client has words for, such as "invoice.overdue". It is required.
	Kind string
	// Params are the values of the sentence: texts, numbers and booleans. A nil one is left
	// out; a list or an object is an error.
	Params map[string]any
	// Entity and EntityID are the record the notice opens; "" and 0 for none.
	Entity   string
	EntityID int64
}

// Notify sends a notice to each of the users (a user named twice gets one; no users is no
// work). It writes with db, so with c.DB in a change or a Run the notice is sent only when
// the change is. at is the moment it shows, usually c.Now().
//
// An empty Kind, a user id of 0 or less and a param that is a list or an object are mistakes
// of the program: an error, before anything is written. Notify writes no audit row; a change
// that does nothing else still calls Ctx.Audit or Ctx.NoAudit. The rows are there also in an
// application that has not called [App.ServeNotifications].
//
//	err := klar.Notify(c.DB, c.Now(), klar.Notification{
//		Kind: "bill.rejected", Entity: "bill", EntityID: b.ID,
//		Params: map[string]any{"number": b.Number, "by": c.User.Name, "reason": comment},
//	}, b.EnteredBy)
func Notify(db DB, at time.Time, n Notification, users ...int64) error {
	if n.Kind == "" {
		return errors.New("klar: Notify got a Notification without a Kind")
	}
	params := map[string]json.RawMessage{}
	for name, value := range n.Params {
		raw, err := json.Marshal(value)
		if err != nil {
			return fmt.Errorf("klar: Notify %s: the param %s: %w", n.Kind, name, err)
		}
		switch {
		case raw[0] == '[' || raw[0] == '{':
			return fmt.Errorf("klar: Notify %s: the param %s is a list or an object; use texts, numbers and booleans", n.Kind, name)
		case string(raw) != "null":
			params[name] = raw
		}
	}
	text, err := json.Marshal(params)
	if err != nil {
		return err
	}
	for _, user := range users {
		if user <= 0 {
			return fmt.Errorf("klar: Notify %s: %d is not the id of a user", n.Kind, user)
		}
	}
	sent := map[int64]bool{}
	for _, user := range users {
		if sent[user] {
			continue
		}
		sent[user] = true
		if _, err = db.Exec(`INSERT INTO klar_notifications(user_id,at,kind,params,entity,entity_id) VALUES(?,?,?,?,?,?)`,
			user, stamp(at), n.Kind, string(text), n.Entity, n.EntityID); err != nil {
			return err
		}
	}
	return nil
}

// ServeNotifications adds the inbox of the signed-in user: GET /api/notifications, and POST
// /api/notifications/read and /api/notifications/dismiss with {"ids":[1,2]}, at most 500.
// All three answer the inbox, {"items","unread"}: the newest 100 notices not dismissed
// together with the newest 100 of them that are unread, the newest first, and how many are
// unread in all. An id that is not the user's own is ignored. The two changes write no
// audit row. [Notify] sends a notice, and [Ctx.Unread] tells whether there is a new one.
//
// Call it after Open, beside App.Route, and once.
func (a *App[U]) ServeNotifications() {
	a.Route("GET /api/notifications", SignedIn, inboxOf[U])
	a.Route("POST /api/notifications/read", SignedIn, markWith[U](readUpdate))
	a.Route("POST /api/notifications/dismiss", SignedIn, markWith[U](dismissUpdate))
}

// Unread is the state of the session user's inbox, for the route the client polls: how many
// notices are neither read nor dismissed, and the highest id that is not dismissed (0 for
// none). The client asks for the inbox again when either differs from what it last saw.
// Without a session both are 0.
//
//	unread, newest, err := c.Unread()
//	return map[string]any{"latest": latest, "unread": unread, "newestNotification": newest}, err
func (c *Ctx[U]) Unread() (count int, newest int64, err error) {
	if !c.signedIn {
		return 0, 0, nil
	}
	if err = c.DB.QueryRow(unreadQuery, c.userID).Scan(&count); err != nil {
		return 0, 0, err
	}
	if err = c.DB.QueryRow(newestQuery, c.userID).Scan(&newest); err != nil && !errors.Is(err, sql.ErrNoRows) {
		return 0, 0, err
	}
	return count, newest, nil
}

type notice struct {
	ID       int64           `json:"id"`
	At       int64           `json:"at"` // Unix milliseconds
	Kind     string          `json:"kind"`
	Params   json.RawMessage `json:"params"`
	Entity   string          `json:"entity"`
	EntityID int64           `json:"entityId"`
	Unread   bool            `json:"unread"`
}

type inbox struct {
	Items  []notice `json:"items"`
	Unread int      `json:"unread"`
}

func inboxOf[U Account](c *Ctx[U]) (any, error) {
	out := inbox{Items: []notice{}}
	rows, err := c.DB.Query(inboxQuery, c.userID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var n notice
		var at, params string
		if err = rows.Scan(&n.ID, &at, &n.Kind, &params, &n.Entity, &n.EntityID, &n.Unread, &out.Unread); err != nil {
			return nil, err
		}
		n.At = moment(at).UnixMilli()
		n.Params = json.RawMessage("{}")
		if raw := bytes.TrimSpace([]byte(params)); len(raw) > 0 && raw[0] == '{' && json.Valid(raw) {
			n.Params = raw
		}
		out.Items = append(out.Items, n)
	}
	return out, rows.Err()
}

// markWith is the change that runs the update on the notices whose ids the request names.
func markWith[U Account](update string) Handler[U] {
	return func(c *Ctx[U]) (any, error) {
		var in struct {
			IDs []int64 `json:"ids"`
		}
		if err := c.Decode(&in); err != nil {
			return nil, err
		}
		if len(in.IDs) > maxNoticeIDs {
			return nil, c.Invalid("ids", "At most 500 at a time.", "Høyst 500 om gangen.")
		}
		c.NoAudit()
		if len(in.IDs) > 0 {
			ids, err := json.Marshal(in.IDs)
			if err != nil {
				return nil, err
			}
			if _, err = c.DB.Exec(update, stamp(c.Now()), c.userID, string(ids)); err != nil {
				return nil, err
			}
		}
		return inboxOf(c)
	}
}
