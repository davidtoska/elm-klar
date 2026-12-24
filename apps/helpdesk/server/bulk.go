package main

import (
	"database/sql"
	"errors"
	klar "github.com/davidtoska/elm-klar/klar-go"
	"net/url"
	"sort"
	"strconv"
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
	l := &klar.List{From: `tickets t JOIN customers cu ON cu.id=t.customer_id JOIN organisations o ON o.id=cu.org_id JOIN queues qu ON qu.id=t.queue_id LEFT JOIN users u ON u.id=t.assignee_id LEFT JOIN topics tp ON tp.id=t.topic_id `, Sorts: map[string]string{"id": "t.id"}, Sort: "id", Key: "t.id", Columns: "t.id"}
	switch {
	case in.Filter != nil && len(in.IDs) > 0:
		return nil, c.Invalid("filter", "Send ids or a filter, not both.", "Send ids eller et filter, ikke begge.")
	case in.Filter != nil:
		// The list address may carry paging and sort; a bulk action takes every match in id order.
		saved := c.R.URL.RawQuery
		q, _ := url.ParseQuery(*in.Filter)
		for _, k := range []string{"page", "pageSize", "sort", "dir"} {
			q.Del(k)
		}
		c.R.URL.RawQuery = q.Encode()
		defer func() { c.R.URL.RawQuery = saved }()
		if err := c.ticketFilter(l); err != nil {
			return nil, err
		}
	case len(in.IDs) > 0:
		strs := make([]string, len(in.IDs))
		for i, id := range in.IDs {
			strs[i] = strconv.FormatInt(id, 10)
		}
		l.Where("t.id IN ("+placeholders(len(strs))+")", anySlice(strs)...)
	default:
		return nil, c.Invalid("ids", "Choose tickets.", "Velg saker.")
	}
	l.Where(c.visibleTickets())
	skip := map[int64]bool{}
	for _, id := range in.Except {
		skip[id] = true
	}
	var ids []int64
	if _, err := c.All(l, bulkLimit+1+len(in.Except), func(rows *sql.Rows) error {
		var id int64
		if err := rows.Scan(&id); err != nil {
			return err
		}
		if !skip[id] {
			ids = append(ids, id)
		}
		return nil
	}); err != nil {
		return nil, err
	}
	if len(ids) > bulkLimit {
		return nil, c.Invalid("filter", "A bulk change touches at most 5 000 tickets. Narrow the filter.", "En massehandling kan gjelde høyst 5 000 saker. Snevre inn filteret.")
	}
	return ids, nil
}

// reasonOf is the message a refused ticket is skipped with.
func reasonOf(err error) (string, bool) {
	var p *klar.Problem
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
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	var macro Macro
	switch in.Action {
	case "assign":
		if in.AssigneeID != nil && !exists(c.DB, `SELECT COUNT(*) FROM users WHERE id=? AND active=1`, *in.AssigneeID) {
			return nil, c.Invalid("assigneeId", "That agent does not exist or is inactive.", "Den agenten finnes ikke eller er deaktivert.")
		}
	case "status":
		if !contains([]string{"open", "pending", "solved", "closed"}, in.Status) {
			return nil, c.Invalid("status", "Choose open, pending, solved or closed.", "Velg open, pending, solved eller closed.")
		}
	case "priority":
		if !contains(allPriorities, in.Priority) {
			return nil, c.Invalid("priority", "Choose a priority.", "Velg en prioritet.")
		}
	case "addTag", "removeTag":
		if !exists(c.DB, `SELECT COUNT(*) FROM tags WHERE id=?`, in.TagID) {
			return nil, c.Invalid("tagId", "Unknown tag.", "Ukjent merke.")
		}
	case "roundRobin":
		// each ticket picks its own agent in bulkOne
	case "macro":
		if !c.User.Can("macro.use") {
			return nil, c.Require("macro.use")
		}
		var err error
		if macro, err = c.macro(in.MacroID); err != nil {
			return nil, err
		}
	default:
		return nil, c.Invalid("action", "Choose assign, roundRobin, status, priority, addTag or macro.", "Velg assign, roundRobin, status, priority, addTag eller macro.")
	}
	ids, err := c.bulkTargets(&in)
	if err != nil {
		return nil, err
	}
	c.cause = "bulk"
	if _, err = c.DB.Exec(`SAVEPOINT bulk_all`); err != nil {
		return nil, err
	}
	changed, skipped, replies := []int64{}, []bulkSkip{}, 0
	previous := []bulkPrevious{}
	for _, id := range ids {
		if _, err = c.DB.Exec(`SAVEPOINT bulk_one`); err != nil {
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
			if _, err = c.DB.Exec(`ROLLBACK TO bulk_one`); err != nil {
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
		if _, err = c.DB.Exec(`RELEASE bulk_one`); err != nil {
			return nil, err
		}
	}
	if in.Preview {
		if _, err = c.DB.Exec(`ROLLBACK TO bulk_all`); err != nil {
			return nil, err
		}
	}
	if _, err = c.DB.Exec(`RELEASE bulk_all`); err != nil {
		return nil, err
	}
	if in.Preview {
		// KLAR-GO GAP: a change always leaves an audit row and klar-go has no way to say "this one
		// wrote nothing", so a preview leaves a row of its own (before, it left none).
		if err = c.Audit("ticket.bulkPreview", "ticket", 0, "Bulk "+in.Action+" previewed: "+strconv.Itoa(len(changed))+" tickets", nil); err != nil {
			return nil, err
		}
		return map[string]any{"wouldChange": len(changed), "wouldSendReplies": replies, "skipped": skipped}, nil
	}
	if err = c.Audit("ticket.bulk", "ticket", 0, "Bulk "+in.Action+": "+strconv.Itoa(len(changed))+" tickets", nil); err != nil {
		return nil, err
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
	if t.MergedIntoID != nil {
		return c.Say("The ticket was merged into #"+strconv.FormatInt(*t.MergedIntoID, 10)+".", "Saken er slått sammen med #"+strconv.FormatInt(*t.MergedIntoID, 10)+"."), nil
	}
	if t.Status == "closed" {
		return c.Say("The ticket is closed.", "Saken er lukket."), nil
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
	env, err := loadSlaEnv(c.DB)
	if err != nil {
		return "", err
	}
	touch := func() error {
		_, err := c.DB.Exec(`UPDATE tickets SET updated_at=?,version=version+1 WHERE id=?`, stamp(c.Now()), id)
		return err
	}
	if in.Action == "roundRobin" {
		who, ok, err := pickRoundRobin(c.DB, c.Now(), t.QueueID)
		if err != nil {
			return "", err
		}
		if !ok {
			return c.Say("Nobody is available in the queue.", "Ingen er tilgjengelig i køen."), nil
		}
		if _, err = c.DB.Exec(`UPDATE users SET last_assigned_at=? WHERE id=?`, stamp(c.Now()), who); err != nil {
			return "", err
		}
		one := *in
		one.Action, one.AssigneeID = "assign", &who
		return c.bulkOne(&one, macro, id)
	}
	switch in.Action {
	case "assign":
		if idText(t.AssigneeID) == idText(in.AssigneeID) {
			return c.Say("Already assigned that way.", "Allerede tildelt slik."), nil
		}
		if !c.canAssign(t.AssigneeID, in.AssigneeID) {
			return c.Say("Only a team lead can reassign another agent's ticket.", "Bare en teamleder kan gi en annen agents sak til noen andre."), nil
		}
		if _, err = c.DB.Exec(`UPDATE tickets SET assignee_id=? WHERE id=?`, in.AssigneeID, id); err != nil {
			return "", err
		}
		if err = c.event(id, "assignee", idText(t.AssigneeID), idText(in.AssigneeID)); err != nil {
			return "", err
		}
	case "status":
		if t.Status == in.Status {
			return c.Say("Already "+in.Status+".", "Allerede "+in.Status+"."), nil
		}
		waitingOn := ""
		if in.Status == "pending" {
			waitingOn = "customer"
		}
		waiting, err := c.checkMove(t, in.Status, waitingOn, hasPublicAgentMessage(c.DB, id), t.AssigneeID, t.TopicID)
		if err != nil {
			return refuse(err)
		}
		if err = applySLA(c.DB, env, id, c.Now(), slaChange{move: true, status: in.Status, waitingOn: waiting, who: userActor(c.User), cause: c.cause}); err != nil {
			return "", err
		}
	case "priority":
		if t.Priority == in.Priority {
			return c.Say("Already "+in.Priority+".", "Allerede "+in.Priority+"."), nil
		}
		if _, err = c.DB.Exec(`UPDATE tickets SET priority=? WHERE id=?`, in.Priority, id); err != nil {
			return "", err
		}
		if err = applySLA(c.DB, env, id, c.Now(), slaChange{who: userActor(c.User), cause: c.cause}); err != nil {
			return "", err
		}
		if err = c.event(id, "priority", t.Priority, in.Priority); err != nil {
			return "", err
		}
	case "addTag":
		res, err := c.DB.Exec(`INSERT OR IGNORE INTO ticket_tags(ticket_id,tag_id) VALUES(?,?)`, id, in.TagID)
		if err != nil {
			return "", err
		}
		if n, _ := res.RowsAffected(); n == 0 {
			return c.Say("Already has the tag.", "Har allerede merket."), nil
		}
		var name string
		if err = c.DB.QueryRow(`SELECT name FROM tags WHERE id=?`, in.TagID).Scan(&name); err != nil {
			return "", err
		}
		if err = c.event(id, "tag.add", "", name); err != nil {
			return "", err
		}
	case "removeTag":
		res, err := c.DB.Exec(`DELETE FROM ticket_tags WHERE ticket_id=? AND tag_id=?`, id, in.TagID)
		if err != nil {
			return "", err
		}
		if n, _ := res.RowsAffected(); n == 0 {
			return c.Say("Does not have the tag.", "Har ikke merket."), nil
		}
		var name string
		if err = c.DB.QueryRow(`SELECT name FROM tags WHERE id=?`, in.TagID).Scan(&name); err != nil {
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
