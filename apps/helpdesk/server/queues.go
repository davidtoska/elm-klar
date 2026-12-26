package main

import (
	"database/sql"
	"errors"
	klar "github.com/davidtoska/elm-klar/klar-go"
	"strconv"
	"strings"
	"time"
)

// Queue membership and the per-record rules of plan section 2. A queue marked restricted
// is invisible to everyone who is not a member, except an administrator. Every query that
// reads tickets, or rows keyed by a ticket id, starts from visibleTickets.

// hiddenQueues are the restricted queues this user may not know exist. The answer is
// kept on the request. A failure hides every restricted queue: the safe side.
func (c *Ctx) hiddenQueues() []int64 {
	if c.hiddenKnown {
		return c.hidden
	}
	c.hiddenKnown = true
	if c.User == nil || c.User.Role == "admin" {
		return nil
	}
	rows, err := c.DB.Query(`SELECT id FROM queues WHERE restricted=1 AND id NOT IN (SELECT queue_id FROM queue_members WHERE user_id=?)`, c.User.ID)
	if err != nil {
		c.hiddenFailed = true
		return nil
	}
	defer rows.Close()
	for rows.Next() {
		var id int64
		if rows.Scan(&id) == nil {
			c.hidden = append(c.hidden, id)
		}
	}
	if rows.Err() != nil {
		c.hiddenFailed = true
	}
	return c.hidden
}

// hiddenList is the text of a SQL list of the hidden queue ids. The ids are numbers the
// server read from its own table, never text from the request.
func (c *Ctx) hiddenList() (string, bool) {
	ids := c.hiddenQueues()
	if c.hiddenFailed {
		return "", false
	}
	parts := make([]string, len(ids))
	for i, id := range ids {
		parts[i] = strconv.FormatInt(id, 10)
	}
	return strings.Join(parts, ","), len(ids) > 0
}

// inVisibleQueue is the SQL condition that a column with a queue id names a queue this user may see.
func (c *Ctx) inVisibleQueue(column string) string {
	list, some := c.hiddenList()
	switch {
	case c.hiddenFailed:
		return column + ` IN (SELECT id FROM queues WHERE restricted=0)`
	case !some:
		return `1=1`
	}
	return column + ` NOT IN (` + list + `)`
}

// visibleTickets is the one SQL condition every ticket read starts from, over the alias t.
func (c *Ctx) visibleTickets() string { return c.inVisibleQueue("t.queue_id") }

// visibleQueues is the same condition over the alias q of the queues table.
func (c *Ctx) visibleQueues() string { return c.inVisibleQueue("q.id") }

// visibleMacros is the same condition over the alias m of the macros table: a macro belongs to
// one queue, or to all of them.
func (c *Ctx) visibleMacros() string {
	return `(m.queue_id IS NULL OR ` + c.inVisibleQueue("m.queue_id") + `)`
}

func (c *Ctx) queueVisible(queueID int64) bool {
	for _, id := range c.hiddenQueues() {
		if id == queueID {
			return false
		}
	}
	if c.hiddenFailed {
		return !exists(c.DB, `SELECT COUNT(*) FROM queues WHERE id=? AND restricted=1`, queueID)
	}
	return true
}

// offersQueue says whether this user may choose the queue: it exists, and is none that is hidden.
func (c *Ctx) offersQueue(queueID int64) bool {
	return exists(c.DB, `SELECT COUNT(*) FROM queues WHERE id=?`, queueID) && c.queueVisible(queueID)
}

func (c *Ctx) isMember(queueID int64) bool {
	return exists(c.DB, `SELECT COUNT(*) FROM queue_members WHERE queue_id=? AND user_id=?`, queueID, c.User.ID)
}

// requireMember is the rule for changing a ticket: membership of its queue, or
// ticket.assignAny. A restricted queue's ticket the user may not see is a 404 before this.
func (c *Ctx) requireMember(queueID int64) error {
	if c.User.Can("ticket.assignAny") || c.isMember(queueID) {
		return nil
	}
	var name string
	_ = c.DB.QueryRow(`SELECT name FROM queues WHERE id=?`, queueID).Scan(&name)
	return &klar.Problem{Status: 403, Code: "notQueueMember",
		Message: c.Say("You are not a member of "+name+".", "Du er ikke medlem av "+name+"."), Fields: map[string]string{}}
}

// ticket reads a ticket the user may see; any other is "not found".
func (c *Ctx) ticket(id int64) (Ticket, error) {
	t, err := getTicket(c.DB, id, c.Now())
	if errors.Is(err, sql.ErrNoRows) {
		return t, c.Fail(404, "notFound", "That ticket does not exist.", "Saken finnes ikke.")
	}
	if err != nil {
		return t, err
	}
	if !c.queueVisible(t.QueueID) {
		return Ticket{}, c.Fail(404, "notFound", "That ticket does not exist.", "Saken finnes ikke.")
	}
	return t, nil
}

// ---- ticket events ----

// actor is who a ticket event is written for: nobody (the system) or a person.
type actor struct {
	id   int64
	name string
}

func userActor(u *User) actor {
	if u == nil {
		return actor{}
	}
	return actor{u.ID, u.Name}
}

// addEvent writes one row of a ticket's history (plan section 3). Every ticket change
// writes its rows in the transaction of the change.
func addEvent(db DB, ticket int64, now time.Time, who actor, kind, from, to, cause string) error {
	var id any
	name := "System"
	if who.id != 0 {
		id = who.id
	}
	if who.name != "" {
		name = who.name
	}
	_, err := db.Exec(`INSERT INTO ticket_events(ticket_id,at,actor_id,actor_name,kind,from_value,to_value,cause) VALUES(?,?,?,?,?,?,?,?)`,
		ticket, stamp(now), id, name, kind, from, to, cause)
	return err
}

// event is addEvent for the signed-in user of the request.
func (c *Ctx) event(ticket int64, kind, from, to string) error {
	return addEvent(c.DB, ticket, c.Now(), userActor(c.User), kind, from, to, c.cause)
}

// setTagsLogged replaces a ticket's tags and writes one tag.add or tag.remove event for
// each tag that changed.
func (c *Ctx) setTagsLogged(ticket int64, tags []int64) error {
	before := map[int64]string{}
	var order []int64
	rows, err := c.DB.Query(`SELECT g.id,g.name FROM ticket_tags tt JOIN tags g ON g.id=tt.tag_id WHERE tt.ticket_id=? ORDER BY g.id`, ticket)
	if err != nil {
		return err
	}
	for rows.Next() {
		var id int64
		var name string
		if err = rows.Scan(&id, &name); err != nil {
			rows.Close()
			return err
		}
		before[id] = name
		order = append(order, id)
	}
	rows.Close()
	if err = setTags(c.DB, ticket, tags); err != nil {
		return err
	}
	kept := map[int64]bool{}
	for _, id := range tags {
		kept[id] = true
		if _, had := before[id]; had {
			continue
		}
		var name string
		if err = c.DB.QueryRow(`SELECT name FROM tags WHERE id=?`, id).Scan(&name); err != nil {
			return err
		}
		before[id] = name
		if err = c.event(ticket, "tag.add", "", name); err != nil {
			return err
		}
	}
	for _, id := range order {
		if !kept[id] {
			if err = c.event(ticket, "tag.remove", before[id], ""); err != nil {
				return err
			}
		}
	}
	return nil
}

// ---- counts ----

// counts answers the numbers on the inbox tabs and in the navigation, through visibleTickets.
func counts(c *Ctx) (any, error) {
	vis := c.visibleTickets()
	n := func(cond string, args ...any) (int, error) {
		var v int
		err := c.DB.QueryRow(`SELECT COUNT(*) FROM tickets t WHERE `+vis+` AND `+cond, args...).Scan(&v)
		return v, err
	}
	out := map[string]int{}
	var err error
	if out["open"], err = n(activeSQL); err != nil {
		return nil, err
	}
	if out["mine"], err = n(activeSQL+` AND t.assignee_id=?`, c.User.ID); err != nil {
		return nil, err
	}
	if out["unassigned"], err = n(activeSQL + ` AND t.assignee_id IS NULL`); err != nil {
		return nil, err
	}
	if out["needsReply"], err = n(activeSQL + ` AND (t.status='new' OR t.last_customer_message_at>t.last_agent_message_at)`); err != nil {
		return nil, err
	}
	for _, state := range []string{"breached", "atRisk"} {
		cond, args, _ := slaWhere(state, c.Now())
		if out[state], err = n(cond, args...); err != nil {
			return nil, err
		}
	}
	if err = inboxCounts(c, out); err != nil {
		return nil, err
	}
	return out, nil
}

// myQueues are the queues the user is a member of, for GET /api/session.
func myQueues(db DB, userID int64) ([]map[string]any, error) {
	rows, err := db.Query(`SELECT q.id,q.name FROM queue_members m JOIN queues q ON q.id=m.queue_id WHERE m.user_id=? ORDER BY q.id`, userID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []map[string]any{}
	for rows.Next() {
		var id int64
		var name string
		if err = rows.Scan(&id, &name); err != nil {
			return nil, err
		}
		out = append(out, map[string]any{"id": id, "name": name})
	}
	return out, rows.Err()
}
