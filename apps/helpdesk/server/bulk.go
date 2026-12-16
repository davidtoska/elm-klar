package main

import (
	"errors"
	"sort"
	"strconv"
	"strings"
)

// bulkLimit is the most tickets one bulk request may touch (plan section 6).
const bulkLimit = 5000

type bulkInput struct {
	IDs        []int64 `json:"ids"`
	Filter     *string `json:"filter"`
	Except     []int64 `json:"except"`
	Action     string  `json:"action"`
	AssigneeID *int64  `json:"assigneeId"`
	Status     string  `json:"status"`
	Priority   string  `json:"priority"`
	TagID      int64   `json:"tagId"`
	MacroID    int64   `json:"macroId"`
	Preview    bool    `json:"preview"`
}

// bulkPrevious is what a changed ticket had before, so the client can offer Undo.
type bulkPrevious struct {
	ID         int64  `json:"id"`
	AssigneeID *int64 `json:"assigneeId"`
	Status     string `json:"status"`
	Priority   string `json:"priority"`
}

type bulkSkip struct {
	ID     int64  `json:"id"`
	Reason string `json:"reason"`
}

// bulkTargets resolves the request's tickets: the ids picked, or every ticket the list's
// filter matches, minus the exceptions; only tickets the user may see, in id order.
func (c *Ctx) bulkTargets(in *bulkInput) ([]int64, error) {
	l := &listSpec{from: ` FROM tickets t JOIN customers cu ON cu.id=t.customer_id JOIN organisations o ON o.id=cu.org_id JOIN queues qu ON qu.id=t.queue_id LEFT JOIN users u ON u.id=t.assignee_id LEFT JOIN topics tp ON tp.id=t.topic_id `}
	switch {
	case in.Filter != nil && len(in.IDs) > 0:
		return nil, oneInvalid("filter", c.say("Send ids or a filter, not both.", "Send ids eller et filter, ikke begge."))
	case in.Filter != nil:
		saved := c.r.URL.RawQuery
		c.r.URL.RawQuery = *in.Filter
		defer func() { c.r.URL.RawQuery = saved }()
		if err := c.ticketFilter(l); err != nil {
			return nil, err
		}
	case len(in.IDs) > 0:
		strs := make([]string, len(in.IDs))
		for i, id := range in.IDs {
			strs[i] = strconv.FormatInt(id, 10)
		}
		l.and("t.id IN ("+placeholders(len(strs))+")", anySlice(strs)...)
	default:
		return nil, oneInvalid("ids", c.say("Choose tickets.", "Velg saker."))
	}
	l.and(c.visibleTickets())
	rows, err := c.db.Query(`SELECT t.id`+l.from+` WHERE `+strings.Join(l.where, " AND ")+` ORDER BY t.id LIMIT ?`, append(append([]any{}, l.args...), bulkLimit+1+len(in.Except))...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	skip := map[int64]bool{}
	for _, id := range in.Except {
		skip[id] = true
	}
	var ids []int64
	for rows.Next() {
		var id int64
		if err = rows.Scan(&id); err != nil {
			return nil, err
		}
		if !skip[id] {
			ids = append(ids, id)
		}
	}
	if len(ids) > bulkLimit {
		return nil, oneInvalid("filter", c.say("A bulk change touches at most 5 000 tickets. Narrow the filter.", "En massehandling kan gjelde høyst 5 000 saker. Snevre inn filteret."))
	}
	return ids, rows.Err()
}

// reasonOf is the message a refused ticket is skipped with.
func reasonOf(err error) (string, bool) {
	var p *Problem
	if !errors.As(err, &p) {
		return "", false
	}
	keys := make([]string, 0, len(p.Fields))
	for k := range p.Fields {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	if len(keys) > 0 {
		return p.Fields[keys[0]], true
	}
	return p.Message, true
}

// bulkTickets is POST /tickets/bulk. With preview it does exactly what it would do and
// rolls it back, so the preview and the result cannot differ.
func bulkTickets(c *Ctx) (any, error) {
	var in bulkInput
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	var macro Macro
	switch in.Action {
	case "assign":
		if in.AssigneeID != nil && !exists(c.db, `SELECT COUNT(*) FROM users WHERE id=? AND active=1`, *in.AssigneeID) {
			return nil, oneInvalid("assigneeId", c.say("That agent does not exist or is inactive.", "Den agenten finnes ikke eller er deaktivert."))
		}
	case "status":
		if !contains([]string{"open", "pending", "solved", "closed"}, in.Status) {
			return nil, oneInvalid("status", c.say("Choose open, pending, solved or closed.", "Velg open, pending, solved eller closed."))
		}
	case "priority":
		if !contains(allPriorities, in.Priority) {
			return nil, oneInvalid("priority", c.say("Choose a priority.", "Velg en prioritet."))
		}
	case "addTag", "removeTag":
		if !exists(c.db, `SELECT COUNT(*) FROM tags WHERE id=?`, in.TagID) {
			return nil, oneInvalid("tagId", c.say("Unknown tag.", "Ukjent merke."))
		}
	case "macro":
		if !c.user.can("macro.use") {
			return nil, c.require("macro.use")
		}
		var err error
		if macro, err = getMacro(c.db, in.MacroID); err != nil {
			return nil, err
		}
	default:
		return nil, oneInvalid("action", c.say("Choose assign, status, priority, addTag or macro.", "Velg assign, status, priority, addTag eller macro."))
	}
	ids, err := c.bulkTargets(&in)
	if err != nil {
		return nil, err
	}
	c.cause = "bulk"
	if _, err = c.db.Exec(`SAVEPOINT bulk_all`); err != nil {
		return nil, err
	}
	changed, skipped, replies := []int64{}, []bulkSkip{}, 0
	previous := []bulkPrevious{}
	for _, id := range ids {
		if _, err = c.db.Exec(`SAVEPOINT bulk_one`); err != nil {
			return nil, err
		}
		var before *Ticket
		if !in.Preview {
			if t, terr := c.ticket(id); terr == nil {
				before = &t
			}
		}
		reason, err := c.bulkOne(&in, macro, id)
		if err != nil {
			return nil, err
		}
		if reason != "" {
			if _, err = c.db.Exec(`ROLLBACK TO bulk_one`); err != nil {
				return nil, err
			}
			skipped = append(skipped, bulkSkip{id, reason})
		} else {
			changed = append(changed, id)
			if before != nil {
				previous = append(previous, bulkPrevious{ID: id, AssigneeID: before.AssigneeID, Status: before.Status, Priority: before.Priority})
			}
			if in.Action == "macro" && !macro.Internal {
				replies++
			}
		}
		if _, err = c.db.Exec(`RELEASE bulk_one`); err != nil {
			return nil, err
		}
	}
	if in.Preview {
		if _, err = c.db.Exec(`ROLLBACK TO bulk_all`); err != nil {
			return nil, err
		}
	}
	if _, err = c.db.Exec(`RELEASE bulk_all`); err != nil {
		return nil, err
	}
	if in.Preview {
		c.audited = true // a preview writes nothing, not even an audit row
		return map[string]any{"wouldChange": len(changed), "wouldSendReplies": replies, "skipped": skipped}, nil
	}
	if len(changed) > 0 {
		if err = c.audit("ticket.bulk", "ticket", 0, "Bulk "+in.Action+": "+strconv.Itoa(len(changed))+" tickets", ""); err != nil {
			return nil, err
		}
	} else {
		c.audited = true
	}
	return map[string]any{"changed": changed, "skipped": skipped, "sentReplies": replies, "previous": previous}, nil
}

// bulkOne changes one ticket and returns "" or the reason it was left alone. A refusal
// returns before anything is written, or the caller rolls the savepoint back.
func (c *Ctx) bulkOne(in *bulkInput, macro Macro, id int64) (string, error) {
	t, err := c.ticket(id)
	if err != nil {
		if reason, ok := reasonOf(err); ok {
			return reason, nil
		}
		return "", err
	}
	if t.Status == "closed" {
		return c.say("The ticket is closed.", "Saken er lukket."), nil
	}
	if err = c.requireMember(t.QueueID); err != nil {
		reason, _ := reasonOf(err)
		return reason, nil
	}
	refuse := func(err error) (string, error) {
		if reason, ok := reasonOf(err); ok {
			return reason, nil
		}
		return "", err
	}
	env, err := loadSlaEnv(c.db)
	if err != nil {
		return "", err
	}
	touch := func() error {
		_, err := c.db.Exec(`UPDATE tickets SET updated_at=?,version=version+1 WHERE id=?`, stamp(c.now), id)
		return err
	}
	switch in.Action {
	case "assign":
		if idText(t.AssigneeID) == idText(in.AssigneeID) {
			return c.say("Already assigned that way.", "Allerede tildelt slik."), nil
		}
		if !c.canAssign(t.AssigneeID, in.AssigneeID) {
			return c.say("Only a team lead can reassign another agent's ticket.", "Bare en teamleder kan gi en annen agents sak til noen andre."), nil
		}
		if _, err = c.db.Exec(`UPDATE tickets SET assignee_id=? WHERE id=?`, in.AssigneeID, id); err != nil {
			return "", err
		}
		if err = c.event(id, "assignee", idText(t.AssigneeID), idText(in.AssigneeID)); err != nil {
			return "", err
		}
	case "status":
		if t.Status == in.Status {
			return c.say("Already "+in.Status+".", "Allerede "+in.Status+"."), nil
		}
		waitingOn := ""
		if in.Status == "pending" {
			waitingOn = "customer"
		}
		waiting, err := c.checkMove(t, in.Status, waitingOn, hasPublicAgentMessage(c.db, id), t.AssigneeID, t.TopicID)
		if err != nil {
			return refuse(err)
		}
		if err = applySLA(c.db, env, id, c.now, slaChange{move: true, status: in.Status, waitingOn: waiting, who: userActor(c.user), cause: c.cause}); err != nil {
			return "", err
		}
	case "priority":
		if t.Priority == in.Priority {
			return c.say("Already "+in.Priority+".", "Allerede "+in.Priority+"."), nil
		}
		if _, err = c.db.Exec(`UPDATE tickets SET priority=? WHERE id=?`, in.Priority, id); err != nil {
			return "", err
		}
		if err = applySLA(c.db, env, id, c.now, slaChange{who: userActor(c.user), cause: c.cause}); err != nil {
			return "", err
		}
		if err = c.event(id, "priority", t.Priority, in.Priority); err != nil {
			return "", err
		}
	case "addTag":
		res, err := c.db.Exec(`INSERT OR IGNORE INTO ticket_tags(ticket_id,tag_id) VALUES(?,?)`, id, in.TagID)
		if err != nil {
			return "", err
		}
		if n, _ := res.RowsAffected(); n == 0 {
			return c.say("Already has the tag.", "Har allerede merket."), nil
		}
		var name string
		if err = c.db.QueryRow(`SELECT name FROM tags WHERE id=?`, in.TagID).Scan(&name); err != nil {
			return "", err
		}
		if err = c.event(id, "tag.add", "", name); err != nil {
			return "", err
		}
	case "removeTag":
		res, err := c.db.Exec(`DELETE FROM ticket_tags WHERE ticket_id=? AND tag_id=?`, id, in.TagID)
		if err != nil {
			return "", err
		}
		if n, _ := res.RowsAffected(); n == 0 {
			return c.say("Does not have the tag.", "Har ikke merket."), nil
		}
		var name string
		if err = c.db.QueryRow(`SELECT name FROM tags WHERE id=?`, in.TagID).Scan(&name); err != nil {
			return "", err
		}
		if err = c.event(id, "tag.remove", name, ""); err != nil {
			return "", err
		}
	case "macro":
		if err = c.applyMacroTo(t, macro); err != nil {
			return refuse(err)
		}
	}
	return "", touch()
}
