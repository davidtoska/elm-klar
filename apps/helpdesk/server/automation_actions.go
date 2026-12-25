package main

import (
	"database/sql"
	"fmt"
	"strconv"
	"strings"
	"time"
)

// The fifteen action kinds of an automation (plan F4). Every action writes with direct SQL
// and the history of the ticket; none calls a trigger hook.

type autoCur struct {
	status, priority, typ, waiting string
	queue, assignee, topic         int64
}

func readCur(db DB, id int64) (autoCur, error) {
	var c autoCur
	err := db.QueryRow(`SELECT status,priority,queue_id,COALESCE(assignee_id,0),type,COALESCE(topic_id,0),waiting_on FROM tickets WHERE id=?`, id).
		Scan(&c.status, &c.priority, &c.queue, &c.assignee, &c.typ, &c.topic, &c.waiting)
	return c, err
}

func nameOf(db DB, table string, id int64) string {
	if id == 0 {
		return "none"
	}
	var n string
	if err := db.QueryRow(`SELECT name FROM `+table+` WHERE id=?`, id).Scan(&n); err != nil {
		return strconv.FormatInt(id, 10)
	}
	return n
}

func autoWho(r autoRule) actor { return actor{name: "Automation: " + r.Name} }

func autoCause(r autoRule) string { return "automation:" + strconv.FormatInt(r.ID, 10) }

// pickRoundRobin chooses among the active members of the queue who are online and under
// their capacity: those on shift in the queue now first (shifts.go), then the fewest active
// tickets, then the oldest last_assigned_at. Nobody on shift, or no plan at all, leaves the
// others in turn: a ticket never waits because a plan was not made.
func pickRoundRobin(db DB, now time.Time, queue int64) (int64, bool, error) {
	var id int64
	err := db.QueryRow(`SELECT u.id FROM users u JOIN queue_members m ON m.user_id=u.id AND m.queue_id=?
	  WHERE u.active=1 AND u.availability='online' AND u.role_name<>'observer'
	  AND (SELECT COUNT(*) FROM tickets t WHERE t.assignee_id=u.id AND t.status IN ('new','open','pending'))<u.capacity
	  ORDER BY EXISTS(SELECT 1 FROM shifts s WHERE s.agent_id=u.id AND s.queue_id=m.queue_id AND s.starts_at<=? AND s.ends_at>?) DESC,
	    (SELECT COUNT(*) FROM tickets t WHERE t.assignee_id=u.id AND t.status IN ('new','open','pending')), u.last_assigned_at, u.id LIMIT 1`, queue, stamp(now), stamp(now)).Scan(&id)
	if err == sql.ErrNoRows {
		return 0, false, nil
	}
	return id, err == nil, err
}

// assignAuto sets the assignee and writes the event; it reports the change.
func assignAuto(db DB, now time.Time, r autoRule, ticket int64, cur autoCur, to int64) ([]autoChange, error) {
	if cur.assignee == to {
		return nil, nil
	}
	var v any
	if to != 0 {
		v = to
	}
	if _, err := db.Exec(`UPDATE tickets SET assignee_id=? WHERE id=?`, v, ticket); err != nil {
		return nil, err
	}
	from, text := "none", "none"
	if cur.assignee != 0 {
		from = strconv.FormatInt(cur.assignee, 10)
	}
	if to != 0 {
		text = strconv.FormatInt(to, 10)
		if _, err := db.Exec(`UPDATE users SET last_assigned_at=? WHERE id=?`, stamp(now), to); err != nil {
			return nil, err
		}
	}
	if err := addEvent(db, ticket, now, autoWho(r), "assignee", from, text, autoCause(r)); err != nil {
		return nil, err
	}
	return []autoChange{{"assignee", nameOf(db, "users", cur.assignee), nameOf(db, "users", to)}}, nil
}

// applyAutoAction applies one action. It answers the changes made, a skip reason (nothing
// could be done, for instance nobody eligible) or an error that fails the whole rule.
func applyAutoAction(db DB, env *slaEnv, now time.Time, r autoRule, f *autoFacts, a autoAction) ([]autoChange, string, error) {
	id := f.t.ID
	cur, err := readCur(db, id)
	if err != nil {
		return nil, "", err
	}
	who, cause := autoWho(r), autoCause(r)
	num := func() (int64, error) {
		n, err := strconv.ParseInt(strings.TrimSpace(a.Value), 10, 64)
		if err != nil {
			return 0, fmt.Errorf("%s needs an id, got %q", a.Kind, a.Value)
		}
		return n, nil
	}
	switch a.Kind {
	case "setStatus":
		if !contains(allStatuses, a.Value) || a.Value == "new" {
			return nil, "", fmt.Errorf("setStatus: %q is not a status a rule may set", a.Value)
		}
		if cur.status == a.Value {
			return nil, "", nil
		}
		waiting := ""
		if a.Value == "pending" {
			waiting = "customer"
		}
		if err = applySLA(db, env, id, now, slaChange{move: true, status: a.Value, waitingOn: waiting, who: who, cause: cause}); err != nil {
			return nil, "", err
		}
		return []autoChange{{"status", cur.status, a.Value}}, "", nil
	case "setPriority":
		if !contains(allPriorities, a.Value) {
			return nil, "", fmt.Errorf("setPriority: %q is not a priority", a.Value)
		}
		if cur.priority == a.Value {
			return nil, "", nil
		}
		if _, err = db.Exec(`UPDATE tickets SET priority=? WHERE id=?`, a.Value, id); err != nil {
			return nil, "", err
		}
		if err = applySLA(db, env, id, now, slaChange{who: who, cause: cause}); err != nil {
			return nil, "", err
		}
		if err = addEvent(db, id, now, who, "priority", cur.priority, a.Value, cause); err != nil {
			return nil, "", err
		}
		return []autoChange{{"priority", cur.priority, a.Value}}, "", nil
	case "setQueue":
		n, err := num()
		if err != nil {
			return nil, "", err
		}
		if !exists(db, `SELECT COUNT(*) FROM queues WHERE id=?`, n) {
			return nil, "", fmt.Errorf("setQueue: queue %d does not exist", n)
		}
		if cur.queue == n {
			return nil, "", nil
		}
		if _, err = db.Exec(`UPDATE tickets SET queue_id=? WHERE id=?`, n, id); err != nil {
			return nil, "", err
		}
		if err = applySLA(db, env, id, now, slaChange{replan: true, who: who, cause: cause}); err != nil {
			return nil, "", err
		}
		if err = addEvent(db, id, now, who, "queue", strconv.FormatInt(cur.queue, 10), strconv.FormatInt(n, 10), cause); err != nil {
			return nil, "", err
		}
		out := []autoChange{{"queue", nameOf(db, "queues", cur.queue), nameOf(db, "queues", n)}}
		if err = releaseUnfit(db, now, who, cause, id); err != nil {
			return nil, "", err
		}
		if after, err := readCur(db, id); err != nil {
			return nil, "", err
		} else if after.assignee != cur.assignee {
			out = append(out, autoChange{"assignee", nameOf(db, "users", cur.assignee), "none"})
		}
		return out, "", nil
	case "setType":
		if !contains([]string{"question", "incident", "problem", "task"}, a.Value) {
			return nil, "", fmt.Errorf("setType: %q is not a type", a.Value)
		}
		if cur.typ == a.Value {
			return nil, "", nil
		}
		if _, err = db.Exec(`UPDATE tickets SET type=? WHERE id=?`, a.Value, id); err != nil {
			return nil, "", err
		}
		return []autoChange{{"type", cur.typ, a.Value}}, "", nil
	case "setTopic":
		n, err := num()
		if err != nil {
			return nil, "", err
		}
		if !exists(db, `SELECT COUNT(*) FROM topics WHERE id=?`, n) {
			return nil, "", fmt.Errorf("setTopic: topic %d does not exist", n)
		}
		if cur.topic == n {
			return nil, "", nil
		}
		if _, err = db.Exec(`UPDATE tickets SET topic_id=? WHERE id=?`, n, id); err != nil {
			return nil, "", err
		}
		return []autoChange{{"topic", nameOf(db, "topics", cur.topic), nameOf(db, "topics", n)}}, "", nil
	case "setWaitingOn":
		if !contains([]string{"customer", "vendor"}, a.Value) {
			return nil, "", fmt.Errorf("setWaitingOn: choose customer or vendor")
		}
		if cur.status != "pending" || cur.waiting == a.Value {
			return nil, "", nil
		}
		if err = applySLA(db, env, id, now, slaChange{move: true, status: "pending", waitingOn: a.Value, who: who, cause: cause}); err != nil {
			return nil, "", err
		}
		return []autoChange{{"waitingOn", cur.waiting, a.Value}}, "", nil
	case "assignTo":
		n, err := num()
		if err != nil {
			return nil, "", err
		}
		if !exists(db, `SELECT COUNT(*) FROM users WHERE id=? AND active=1`, n) {
			return nil, "", fmt.Errorf("assignTo: user %d does not exist or is inactive", n)
		}
		if !mayTake(db, n, cur.queue) {
			return nil, nameOf(db, "users", n) + " cannot take tickets in the queue.", nil
		}
		ch, err := assignAuto(db, now, r, id, cur, n)
		return ch, "", err
	case "unassign":
		ch, err := assignAuto(db, now, r, id, cur, 0)
		return ch, "", err
	case "assignRoundRobin":
		queue := cur.queue
		if n, err := strconv.ParseInt(a.Value, 10, 64); err == nil && n > 0 {
			queue = n
		}
		who, ok, err := pickRoundRobin(db, now, queue)
		if err != nil {
			return nil, "", err
		}
		if !ok || !mayTake(db, who, cur.queue) {
			return nil, "Nobody is available in the queue.", nil
		}
		ch, err := assignAuto(db, now, r, id, cur, who)
		return ch, "", err
	case "addTag", "removeTag":
		n, err := num()
		if err != nil {
			return nil, "", err
		}
		if !exists(db, `SELECT COUNT(*) FROM tags WHERE id=?`, n) {
			return nil, "", fmt.Errorf("%s: tag %d does not exist", a.Kind, n)
		}
		name := nameOf(db, "tags", n)
		if a.Kind == "addTag" {
			res, err := db.Exec(`INSERT OR IGNORE INTO ticket_tags(ticket_id,tag_id) VALUES(?,?)`, id, n)
			if err != nil {
				return nil, "", err
			}
			if k, _ := res.RowsAffected(); k == 0 {
				return nil, "", nil
			}
			return []autoChange{{"tag", "", name}}, "", addEvent(db, id, now, who, "tag.add", "", name, cause)
		}
		res, err := db.Exec(`DELETE FROM ticket_tags WHERE ticket_id=? AND tag_id=?`, id, n)
		if err != nil {
			return nil, "", err
		}
		if k, _ := res.RowsAffected(); k == 0 {
			return nil, "", nil
		}
		return []autoChange{{"tag", name, ""}}, "", addEvent(db, id, now, who, "tag.remove", name, "", cause)
	case "addFollower":
		n, err := num()
		if err != nil {
			return nil, "", err
		}
		if !exists(db, `SELECT COUNT(*) FROM users WHERE id=? AND active=1`, n) {
			return nil, "", fmt.Errorf("addFollower: user %d does not exist or is inactive", n)
		}
		if !maySee(db, n, id) {
			return nil, nameOf(db, "users", n) + " may not see the ticket.", nil
		}
		res, err := db.Exec(`INSERT OR IGNORE INTO ticket_followers(ticket_id,user_id) VALUES(?,?)`, id, n)
		if err != nil {
			return nil, "", err
		}
		if k, _ := res.RowsAffected(); k == 0 {
			return nil, "", nil
		}
		return []autoChange{{"follower", "", nameOf(db, "users", n)}}, "", nil
	case "addNote":
		if strings.TrimSpace(a.Value) == "" {
			return nil, "", fmt.Errorf("addNote: the note is empty")
		}
		if _, err = db.Exec(`INSERT INTO messages(ticket_id,author_kind,author_name,internal,body,created_at,via) VALUES(?,?,?,?,?,?,?)`,
			id, "system", "Automation: "+r.Name, 1, a.Value, stamp(now), "automation"); err != nil {
			return nil, "", err
		}
		return []autoChange{{"note", "", a.Value}}, "", nil
	case "sendReply":
		body, err := autoReplyBody(db, f, a.Value)
		if err != nil {
			return nil, "", err
		}
		n := stamp(now)
		if _, err = db.Exec(`INSERT INTO messages(ticket_id,author_kind,author_name,internal,body,created_at,via) VALUES(?,?,?,?,?,?,?)`,
			id, "system", "Tindra Support", 0, body, n, "automation"); err != nil {
			return nil, "", err
		}
		if _, err = db.Exec(`UPDATE tickets SET last_agent_message_at=?,first_responded_at=COALESCE(first_responded_at,?) WHERE id=?`, n, n, id); err != nil {
			return nil, "", err
		}
		if err = applySLA(db, env, id, now, slaChange{who: who, cause: cause}); err != nil {
			return nil, "", err
		}
		if f.t.FirstRespondedAt == nil {
			if err = addEvent(db, id, now, who, "sla.met", "", "firstResponse", cause); err != nil {
				return nil, "", err
			}
		}
		return []autoChange{{"reply", "", body}}, "", nil
	case "notify":
		return autoNotify(db, now, r, f, a.Value)
	}
	return nil, "", fmt.Errorf("unknown action %q", a.Kind)
}

// autoReplyBody is a macro (an id) or a literal text, "English text||Norsk tekst" for two
// languages; the customer's language picks one and English is the fallback.
func autoReplyBody(db DB, f *autoFacts, value string) (string, error) {
	text := value
	if n, err := strconv.ParseInt(value, 10, 64); err == nil {
		if err = db.QueryRow(`SELECT body FROM macros WHERE id=?`, n).Scan(&text); err != nil {
			return "", fmt.Errorf("sendReply: macro %d does not exist", n)
		}
	}
	if en, nb, ok := strings.Cut(text, "||"); ok {
		text = en
		if f.lang == "nb" {
			text = nb
		}
	}
	return strings.NewReplacer("{{customer.firstName}}", firstWord(f.t.Customer), "{{customer.name}}", f.t.Customer,
		"{{ticket.id}}", strconv.FormatInt(f.t.ID, 10), "{{agent.name}}", "Tindra Support").Replace(text), nil
}

// autoNotify notifies the assignee, the leads of the ticket's queue, or one user ("user:<id>").
func autoNotify(db DB, now time.Time, r autoRule, f *autoFacts, value string) ([]autoChange, string, error) {
	var targets []int64
	switch {
	case value == "assignee":
		if f.t.AssigneeID != nil {
			targets = append(targets, *f.t.AssigneeID)
		}
	case value == "leads":
		rows, err := db.Query(`SELECT u.id FROM users u JOIN queue_members m ON m.user_id=u.id AND m.queue_id=? WHERE u.active=1 AND u.role_name IN ('lead','admin') ORDER BY u.id`, f.t.QueueID)
		if err != nil {
			return nil, "", err
		}
		for rows.Next() {
			var id int64
			if err = rows.Scan(&id); err != nil {
				rows.Close()
				return nil, "", err
			}
			targets = append(targets, id)
		}
		rows.Close()
	case strings.HasPrefix(value, "user:"):
		n, err := strconv.ParseInt(strings.TrimPrefix(value, "user:"), 10, 64)
		if err != nil || !exists(db, `SELECT COUNT(*) FROM users WHERE id=? AND active=1`, n) {
			return nil, "", fmt.Errorf("notify: unknown user in %q", value)
		}
		targets = append(targets, n)
	default:
		return nil, "", fmt.Errorf("notify: choose assignee, leads or user:<id>")
	}
	var names []string
	for _, u := range targets {
		u := u
		if !maySee(db, u, f.t.ID) {
			continue
		}
		if err := notify(db, now, &u, "automation", f.t.ID, f.t.Subject, r.Name); err != nil {
			return nil, "", err
		}
		names = append(names, nameOf(db, "users", u))
	}
	if len(names) == 0 {
		return nil, "Nobody to notify.", nil
	}
	return []autoChange{{"notify", "", strings.Join(names, ", ")}}, "", nil
}
