package main

import (
	"database/sql"
	"errors"
	"strings"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// The inbox (plan screen 3, F2): five views over the caller's work, ordered by the next
// due time, "Take next" as one statement, and snooze.

// inboxViews are the views of GET /api/inbox, in the order of the tabs.
var inboxViews = []string{"needsReply", "mine", "unassigned", "breaching", "snoozed"}

// awaitingAgentSQL is the derived "the customer waits for us" of plan section 3.
const awaitingAgentSQL = `(t.status='new' OR t.last_customer_message_at>t.last_agent_message_at)`

// notSnoozedSQL takes the moment now as its one argument.
const notSnoozedSQL = `(t.snoozed_until='' OR t.snoozed_until<=?)`

// myQueuesSQL is the condition "the ticket is in one of my queues"; its argument is the user id.
const myQueuesSQL = `t.queue_id IN (SELECT queue_id FROM queue_members WHERE user_id=?)`

// inboxWhere is the condition of one view, with its arguments; ok is false for an unknown view.
func inboxWhere(view string, me int64, now time.Time) (string, []any, bool) {
	n := stamp(now)
	switch view {
	case "needsReply":
		return activeSQL + ` AND t.assignee_id=? AND ` + awaitingAgentSQL + ` AND ` + notSnoozedSQL, []any{me, n}, true
	case "mine":
		return activeSQL + ` AND t.assignee_id=? AND ` + notSnoozedSQL, []any{me, n}, true
	case "unassigned":
		return `t.status IN ('new','open') AND t.assignee_id IS NULL AND ` + myQueuesSQL, []any{me}, true
	case "breaching":
		breached, a1, _ := slaWhere("breached", now)
		risk, a2, _ := slaWhere("atRisk", now)
		args := append([]any{me, me}, a1...)
		return `(t.assignee_id=? OR (t.assignee_id IS NULL AND ` + myQueuesSQL + `)) AND (` + breached + ` OR ` + risk + `)`, append(args, a2...), true
	case "snoozed":
		return activeSQL + ` AND t.assignee_id=? AND t.snoozed_until>?`, []any{me, n}, true
	}
	return "", nil, false
}

// InboxItem is a ticket as an inbox row: the ticket, the last customer message as a
// preview, whether the caller has a draft on it, and its snooze.
type InboxItem struct {
	Ticket
	Preview        string  `json:"preview"`
	HasDraft       bool    `json:"hasDraft"`
	SnoozedUntilAt *moment `json:"snoozedUntilAt"`
}

func listInbox(c *Ctx) (any, error) {
	view := c.Param("view")
	if view == "" {
		view = "needsReply"
	}
	l := &klar.List{Columns: strings.TrimPrefix(ticketColumns, "SELECT ") + `,t.snoozed_until`, From: strings.TrimPrefix(ticketFrom, " FROM "),
		Sorts: map[string]string{"due": "t.next_due_at"}, Sort: "due", Key: "t.id"}
	l.Where(c.visibleTickets())
	if cond, args, ok := inboxWhere(view, c.User.ID, c.Now()); ok {
		l.Where(cond, args...)
	} else if err := c.savedViewWhere(l, view); err != nil {
		return nil, err
	}
	page, err := c.Page(l, func(rows *sql.Rows) (any, error) {
		var snoozed string
		t, err := scanTicketPlus(rows, &snoozed)
		item := InboxItem{Ticket: t}
		if snoozed != "" {
			m := moment(snoozed)
			item.SnoozedUntilAt = &m
		}
		return item, err
	})
	if err != nil {
		return nil, err
	}
	raw := page.Items.([]any)
	tickets := make([]Ticket, len(raw))
	for i, it := range raw {
		tickets[i] = it.(InboxItem).Ticket
	}
	if err = loadTags(c.DB, tickets); err != nil {
		return nil, err
	}
	env, err := loadSlaEnv(c.DB)
	if err != nil {
		return nil, err
	}
	for i := range tickets {
		env.fill(&tickets[i], c.Now())
		item := raw[i].(InboxItem)
		item.Ticket = tickets[i]
		if err = c.DB.QueryRow(`SELECT COALESCE((SELECT body FROM messages WHERE ticket_id=? AND author_kind='customer' ORDER BY id DESC LIMIT 1),''),
		  EXISTS(SELECT 1 FROM drafts WHERE ticket_id=? AND user_id=? AND body<>'')`, item.ID, item.ID, c.User.ID).Scan(&item.Preview, &item.HasDraft); err != nil {
			return nil, err
		}
		item.Preview = preview(item.Preview)
		raw[i] = item
	}
	return page, nil
}

// preview is the first 140 characters of a message on one line.
func preview(body string) string {
	s := strings.Join(strings.Fields(body), " ")
	if r := []rune(s); len(r) > 140 {
		return string(r[:139]) + "…"
	}
	return s
}

// scanTicketPlus scans the ticket columns and one more text column.
func scanTicketPlus(rows *sql.Rows, extra *string) (Ticket, error) {
	return scanTicket(scanWithExtra{rows, extra})
}

type scanWithExtra struct {
	rows  *sql.Rows
	extra *string
}

func (s scanWithExtra) Scan(dest ...any) error {
	return s.rows.Scan(append(dest, s.extra)...)
}

// inboxCounts is the count of each inbox view, for GET /api/counts.
func inboxCounts(c *Ctx, out map[string]int) error {
	vis := c.visibleTickets()
	for _, view := range inboxViews {
		cond, args, _ := inboxWhere(view, c.User.ID, c.Now())
		var n int
		if err := c.DB.QueryRow(`SELECT COUNT(*) FROM tickets t WHERE `+vis+` AND `+cond, args...).Scan(&n); err != nil {
			return err
		}
		out["inbox."+view] = n
	}
	return pinnedCounts(c, out)
}

// takeNext assigns the most urgent unassigned ticket of the caller's queues to the caller.
// The pick and the assignment are one statement in the write transaction, and the outer
// condition repeats "unassigned", so two agents never get the same ticket.
func takeNext(c *Ctx) (any, error) {
	n := stamp(c.Now())
	var id int64
	err := c.DB.QueryRow(`UPDATE tickets SET assignee_id=?,status=CASE status WHEN 'new' THEN 'open' ELSE status END,updated_at=?,version=version+1
	  WHERE id=(SELECT t.id FROM tickets t WHERE `+c.visibleTickets()+` AND t.assignee_id IS NULL AND `+myQueuesSQL+` AND t.status IN ('new','open')
	    ORDER BY t.next_due_at, t.id LIMIT 1) AND assignee_id IS NULL RETURNING id`, c.User.ID, n, c.User.ID).Scan(&id)
	if errors.Is(err, sql.ErrNoRows) {
		return map[string]any{"ticket": nil}, nil
	}
	if err != nil {
		return nil, err
	}
	if err = c.event(id, "assignee", "none", idText(&c.User.ID)); err != nil {
		return nil, err
	}
	t, err := getTicket(c.DB, id, c.Now())
	if err != nil {
		return nil, err
	}
	if err = c.Audit("ticket.takeNext", "ticket", id, "Took the next ticket", []klar.Change{{Field: "assigneeId", From: "none", To: idText(&c.User.ID)}}); err != nil {
		return nil, err
	}
	return map[string]any{"ticket": t}, nil
}

type snoozeInput struct {
	SnoozedUntilAt *int64 `json:"snoozedUntilAt"`
}

// snoozeTicket hides a ticket from Needs reply and Mine until a time or the next customer
// message. It does not pause the SLA.
func snoozeTicket(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in snoozeInput
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	cur, err := c.writable(id)
	if err != nil {
		return nil, err
	}
	if err = c.requireMember(cur.QueueID); err != nil {
		return nil, err
	}
	until := ""
	if in.SnoozedUntilAt != nil {
		at := fromMillis(*in.SnoozedUntilAt)
		if !at.After(c.Now()) {
			return nil, c.Invalid("snoozedUntilAt", "Choose a time in the future.", "Velg et tidspunkt fram i tid.")
		}
		if at.After(c.Now().Add(30 * 24 * time.Hour)) {
			return nil, c.Invalid("snoozedUntilAt", "Snooze for at most 30 days.", "Utsett i høyst 30 dager.")
		}
		if !activeStatuses[cur.Status] {
			return nil, c.Invalid("snoozedUntilAt", "Only an active ticket can be snoozed.", "Bare en aktiv sak kan utsettes.")
		}
		until = stamp(at)
	}
	var before string
	if err = c.DB.QueryRow(`SELECT snoozed_until FROM tickets WHERE id=?`, id).Scan(&before); err != nil {
		return nil, err
	}
	if before == until {
		return c.asItIs(getDetail(c, id))
	}
	if _, err = c.DB.Exec(`UPDATE tickets SET snoozed_until=?,updated_at=?,version=version+1 WHERE id=?`, until, stamp(c.Now()), id); err != nil {
		return nil, err
	}
	if err = c.event(id, "snoozed", before, until); err != nil {
		return nil, err
	}
	summary := "Snoozed until " + until
	if until == "" {
		summary = "Snooze cleared"
	}
	if err = c.Audit("ticket.snooze", "ticket", id, summary, []klar.Change{{Field: "snoozedUntil", From: before, To: until}}); err != nil {
		return nil, err
	}
	return getDetail(c, id)
}

// snoozedUntil is when a ticket that is snoozed now comes back, or nil.
func snoozedUntil(db DB, id int64, now time.Time) (*moment, error) {
	var until string
	if err := db.QueryRow(`SELECT snoozed_until FROM tickets WHERE id=?`, id).Scan(&until); err != nil || until <= stamp(now) {
		return nil, err
	}
	m := moment(until)
	return &m, nil
}

// wakeSnoozed clears the snoozes that ended, one "snoozed" event each (scheduler part 3).
func wakeSnoozed(db DB, now time.Time) error {
	n := stamp(now)
	rows, err := db.Query(`SELECT id,snoozed_until FROM tickets WHERE snoozed_until<>'' AND snoozed_until<=? ORDER BY id`, n)
	if err != nil {
		return err
	}
	type woke struct {
		id    int64
		until string
	}
	var found []woke
	for rows.Next() {
		var w woke
		if err = rows.Scan(&w.id, &w.until); err != nil {
			rows.Close()
			return err
		}
		found = append(found, w)
	}
	rows.Close()
	if err = rows.Err(); err != nil {
		return err
	}
	for _, w := range found {
		if _, err = db.Exec(`UPDATE tickets SET snoozed_until='',version=version+1 WHERE id=?`, w.id); err != nil {
			return err
		}
		if err = addEvent(db, w.id, now, actor{}, "snoozed", w.until, "", ""); err != nil {
			return err
		}
	}
	return nil
}
