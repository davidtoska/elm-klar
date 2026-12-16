package main

import (
	"database/sql"
	"encoding/json"
	"strconv"
	"strings"
)

// Saved views (S11a): the lists a person keeps by name. The server holds each view as the
// JSON that Klar.SavedViews.encode writes and reads only what it must decide on: the name,
// the shared flag and the locked flag. A shared view belongs to nobody (user_id 0) and
// reaches everyone locked; a person's own views are replaced as a whole by a PUT.

// savedLists are the lists that keep views.
var savedLists = []string{"leave"}

func sharedView(name, note, rule string) string {
	b, _ := json.Marshal(name)
	n, _ := json.Marshal(note)
	return `{"v":1,"name":` + string(b) + `,"rule":` + rule + `,"note":` + string(n) + `,"default":false,"shared":true,"query":null,"key":null,"locked":false,"layout":null}`
}

func conditionRule(field, operator, value string) string {
	return `{"type":"group","combinator":"all","not":false,"children":[{"type":"condition","field":"` + field + `","operator":"` + operator + `","values":["` + value + `"]}]}`
}

// seedSharedViews gives the leave list its three shared views, owned by the HR account.
func seedSharedViews(tx *sql.Tx) error {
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
		b, _ := json.Marshal(v)
		out = append(out, b)
	}
	return out, rows.Err()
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
	type own struct {
		name   string
		shared bool
		raw    []byte
	}
	var mine []own
	seen := map[string]bool{}
	for _, raw := range in {
		var v map[string]any
		if err := json.Unmarshal(raw, &v); err != nil {
			return nil, fieldErrors(map[string]string{"views": q.say("A view could not be read.", "En visning kunne ikke leses.")})
		}
		if locked, _ := v["locked"].(bool); locked {
			continue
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
		delete(v, "key")
		delete(v, "locked")
		b, _ := json.Marshal(v)
		mine = append(mine, own{name, shared, b})
	}
	if _, err := db.Exec(`DELETE FROM saved_views WHERE list=? AND user_id=?`, list, q.user.ID); err != nil {
		return nil, err
	}
	for i, m := range mine {
		shared := 0
		if m.shared {
			shared = 1
		}
		if _, err := db.Exec(`INSERT INTO saved_views(user_id,list,name,json,is_shared,position) VALUES(?,?,?,?,?,?)`, q.user.ID, list, m.name, string(m.raw), shared, i); err != nil {
			return nil, err
		}
	}
	views, err := s.viewsOf(db, q.user.ID, list)
	if err != nil {
		return nil, err
	}
	return map[string]any{"items": views}, nil
}
