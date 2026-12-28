package main

import (
	"encoding/json"
	"slices"
	"strconv"
	"strings"
)

// Saved views (S11a): the lists a person keeps by name. The server holds each view as the
// JSON that Klar.SavedViews.encode writes and reads only what it must decide on: the name,
// the shared flag and the locked flag. A shared view belongs to nobody (user_id 0) and
// reaches everyone locked; a person's own views are replaced as a whole by a PUT.

// savedLists are the lists that keep views.
var savedLists = []string{"leave", "directory"}

func sharedView(name, note, rule string) string {
	b, _ := json.Marshal(name)
	n, _ := json.Marshal(note)
	return `{"v":1,"name":` + string(b) + `,"rule":` + rule + `,"note":` + string(n) + `,"default":false,"shared":true,"query":null,"key":null,"locked":false,"layout":null}`
}

func conditionRule(field, operator, value string) string {
	return `{"type":"group","combinator":"all","not":false,"children":[{"type":"condition","field":"` + field + `","operator":"` + operator + `","values":["` + value + `"]}]}`
}

// seedSharedViews gives the leave list its three shared views, owned by the HR account.
func seedSharedViews(tx *seedTx) error {
	var owner int64
	if err := tx.QueryRow("SELECT id FROM users WHERE role='hr' ORDER BY id LIMIT 1").Scan(&owner); err != nil {
		return err
	}
	seeds := []struct{ name, note, rule string }{
		{"Waiting for my decision", "Pending requests where I am a named approver", conditionRule("waiting", "is", "me")},
		{"Missing certificate", "Requests that need a medical certificate", conditionRule("certificate", "is", "missing")},
		{"Rejected", "Requests that were turned down", conditionRule("status", "is", "rejected")},
	}
	for i, v := range seeds {
		if _, err := tx.Exec("INSERT INTO saved_views(user_id,list,name,json,is_shared,is_default,position) VALUES(?,?,?,?,1,0,?)", owner, "leave", v.name, sharedView(v.name, v.note, v.rule), i); err != nil {
			return err
		}
	}
	// The Directory's four (S8b): the condition fields are the ones of its filter bar.
	people := []struct{ name, note, rule string }{
		{"Starting soon", "People whose first day has not come", conditionRule("state", "is", "starting")},
		{"On probation", "People still in their probation period", conditionRule("probation", "is", "on")},
		{"Leaving", "People with a last day ahead", conditionRule("state", "is", "leaving")},
		{"My reports", "The people who report to me", conditionRule("manager", "is", "me")},
	}
	for i, v := range people {
		if _, err := tx.Exec("INSERT INTO saved_views(user_id,list,name,json,is_shared,is_default,position) VALUES(?,?,?,?,1,0,?)", owner, "directory", v.name, sharedView(v.name, v.note, v.rule), i); err != nil {
			return err
		}
	}
	return nil
}

func (q *req) listName() (string, error) {
	list := q.param("list")
	if !oneOf(list, savedLists) {
		return "", fieldErrors(map[string]string{"list": q.say("list must be one of: "+strings.Join(savedLists, ", "), "list må være en av: "+strings.Join(savedLists, ", "))})
	}
	return list, nil
}

// viewsOf answers the shared views and then the person's own, each with its key and
// whether it is locked (a shared view that someone else owns).
func (s *Server) viewsOf(db DB, user int64, list string) ([]json.RawMessage, error) {
	chosen := s.sharedDefault(db, user, list)
	rows, err := db.Query(`SELECT id,user_id,is_shared,json FROM saved_views WHERE list=? AND (user_id=? OR is_shared=1) ORDER BY is_shared DESC, position, id`, list, user)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []json.RawMessage{}
	for rows.Next() {
		var id, owner int64
		var shared int
		var raw string
		if err := rows.Scan(&id, &owner, &shared, &raw); err != nil {
			return nil, err
		}
		var v map[string]any
		if err := json.Unmarshal([]byte(raw), &v); err != nil {
			continue
		}
		v["key"] = strconv.FormatInt(id, 10)
		v["locked"] = owner != user
		v["shared"] = shared == 1
		if owner != user {
			// A shared view belongs to nobody: whether it is this person's default is theirs.
			v["default"] = chosen == id
		}
		b, _ := json.Marshal(v)
		out = append(out, b)
	}
	return out, rows.Err()
}

// The default view of a locked shared view is per person: it lives in meta under
// "viewdefault:<user>:<list>" as the view's id, so one person's choice never changes
// another's and the shared row itself stays as HR wrote it.
func defaultKey(user int64, list string) string {
	return "viewdefault:" + strconv.FormatInt(user, 10) + ":" + list
}

// sharedDefault is the id of the shared view this person made their default, or 0.
func (s *Server) sharedDefault(db DB, user int64, list string) int64 {
	var v string
	if err := db.QueryRow(`SELECT value FROM meta WHERE key=?`, defaultKey(user, list)).Scan(&v); err != nil {
		return 0
	}
	id, _ := strconv.ParseInt(v, 10, 64)
	return id
}

func (s *Server) listViews(q *req, db DB) (any, error) {
	list, err := q.listName()
	if err != nil {
		return nil, err
	}
	views, err := s.viewsOf(db, q.user.ID, list)
	if err != nil {
		return nil, err
	}
	return map[string]any{"items": views}, nil
}

// ownViews are the names of the views the person has in a list, by id.
func ownViews(db DB, user int64, list string) (map[int64]string, error) {
	rows, err := db.Query(`SELECT id,name FROM saved_views WHERE list=? AND user_id=?`, list, user)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := map[int64]string{}
	for rows.Next() {
		var id int64
		var name string
		if err := rows.Scan(&id, &name); err != nil {
			return nil, err
		}
		out[id] = name
	}
	return out, rows.Err()
}

// ownView is a view of the person as the table keeps it.
type ownView struct {
	id     int64
	name   string
	shared bool
	raw    string
}

// storedViews are the person's own views of a list, in their order.
func storedViews(db DB, user int64, list string) ([]ownView, error) {
	rows, err := db.Query(`SELECT id,name,is_shared,json FROM saved_views WHERE list=? AND user_id=? ORDER BY position, id`, list, user)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []ownView
	for rows.Next() {
		var v ownView
		if err := rows.Scan(&v.id, &v.name, &v.shared, &v.raw); err != nil {
			return nil, err
		}
		out = append(out, v)
	}
	return out, rows.Err()
}

// saveViews replaces the person's own views of a list with the ones sent. A locked view is
// not theirs and is skipped; a shared one needs org.manage.
func (s *Server) saveViews(q *req, db DB) (any, error) {
	list, err := q.listName()
	if err != nil {
		return nil, err
	}
	var in []json.RawMessage
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	if len(in) > 100 {
		return nil, fieldErrors(map[string]string{"views": q.say("At most 100 views.", "Høyst 100 visninger.")})
	}
	var mine []ownView
	keys := []string{}
	var lockedDefault int64
	ownDefault := false
	seen := map[string]bool{}
	for _, raw := range in {
		var v map[string]any
		if err := json.Unmarshal(raw, &v); err != nil {
			return nil, fieldErrors(map[string]string{"views": q.say("A view could not be read.", "En visning kunne ikke leses.")})
		}
		if locked, _ := v["locked"].(bool); locked {
			// Not theirs to change, but the default is: remember it if it names a shared view.
			if d, _ := v["default"].(bool); d {
				if key, _ := v["key"].(string); key != "" {
					if id, err := strconv.ParseInt(key, 10, 64); err == nil {
						var one int
						if db.QueryRow(`SELECT 1 FROM saved_views WHERE id=? AND list=? AND is_shared=1 AND user_id<>?`, id, list, q.user.ID).Scan(&one) == nil {
							lockedDefault = id
						}
					}
				}
			}
			continue
		}
		if d, _ := v["default"].(bool); d {
			ownDefault = true
		}
		name, _ := v["name"].(string)
		name = strings.TrimSpace(name)
		if name == "" || len([]rune(name)) > 80 {
			return nil, fieldErrors(map[string]string{"name": q.say("A view needs a name of 1 to 80 characters.", "En visning trenger et navn på 1 til 80 tegn.")})
		}
		if seen[strings.ToLower(name)] {
			return nil, fieldErrors(map[string]string{"name": q.say("Two views have the same name.", "To visninger har samme navn.")})
		}
		seen[strings.ToLower(name)] = true
		shared, _ := v["shared"].(bool)
		if shared && !q.user.can("org.manage") {
			return nil, forbidden()
		}
		v["name"] = name
		key, _ := v["key"].(string)
		keys = append(keys, key)
		delete(v, "key")
		delete(v, "locked")
		b, _ := json.Marshal(v)
		mine = append(mine, ownView{0, name, shared, string(b)})
	}
	before, err := ownViews(db, q.user.ID, list)
	if err != nil {
		return nil, err
	}
	// A view keeps its id, for the default of another person points at it: the row its key names,
	// else the row that had its name.
	for i := range mine {
		if id, err := strconv.ParseInt(keys[i], 10, 64); err == nil {
			if _, there := before[id]; there {
				mine[i].id = id
				delete(before, id)
			}
		}
	}
	for i := range mine {
		for id, name := range before {
			if mine[i].id == 0 && strings.EqualFold(name, mine[i].name) {
				mine[i].id = id
				delete(before, id)
			}
		}
	}
	if ownDefault {
		lockedDefault = 0
	}
	stored, err := storedViews(db, q.user.ID, list)
	if err != nil {
		return nil, err
	}
	if slices.Equal(mine, stored) && lockedDefault == s.sharedDefault(db, q.user.ID, list) {
		views, err := s.viewsOf(db, q.user.ID, list)
		return q.asItIs(map[string]any{"items": views}, err)
	}
	if _, err := db.Exec(`DELETE FROM saved_views WHERE list=? AND user_id=?`, list, q.user.ID); err != nil {
		return nil, err
	}
	for id := range before {
		// SQLite may give the number of a view that is gone to the next one, which nobody chose.
		if _, err := db.Exec(`DELETE FROM meta WHERE key LIKE 'viewdefault:%' AND value=?`, strconv.FormatInt(id, 10)); err != nil {
			return nil, err
		}
	}
	for i, m := range mine {
		shared := 0
		if m.shared {
			shared = 1
		}
		if _, err := db.Exec(`INSERT INTO saved_views(id,user_id,list,name,json,is_shared,position) VALUES(NULLIF(?,0),?,?,?,?,?,?)`, m.id, q.user.ID, list, m.name, m.raw, shared, i); err != nil {
			return nil, err
		}
	}
	if lockedDefault != 0 {
		if _, err := db.Exec(`INSERT INTO meta(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value`, defaultKey(q.user.ID, list), strconv.FormatInt(lockedDefault, 10)); err != nil {
			return nil, err
		}
	} else if _, err := db.Exec(`DELETE FROM meta WHERE key=?`, defaultKey(q.user.ID, list)); err != nil {
		return nil, err
	}
	if err := q.audit(db, "savedViews.update", "savedViews", 0, "Saved views changed: "+list); err != nil {
		return nil, err
	}
	views, err := s.viewsOf(db, q.user.ID, list)
	if err != nil {
		return nil, err
	}
	return map[string]any{"items": views}, nil
}
