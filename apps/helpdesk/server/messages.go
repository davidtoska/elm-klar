package main

import (
	"fmt"
	"sort"
	"strconv"
	"strings"
)

type messageInput struct {
	Body     string `json:"body"`
	Internal bool   `json:"internal"`
	Status   string `json:"status"`
	Revision int    `json:"revision"`
}

// addMessage appends an agent message and applies its effect on the ticket: the
// first public reply stops the first-response clock, a new ticket becomes open,
// an unassigned ticket goes to the author, and an optional status is applied.
func (c *Ctx) addMessage(t Ticket, body string, internal bool, status string) error {
	if t.Status == "closed" {
		return fail(409, "ticketClosed", "A closed ticket cannot take new messages. Reopen it first.")
	}
	now := c.now.Format(timeLayout)
	if _, err := c.db.Exec(`INSERT INTO messages(ticket_id,author_kind,author_id,author_name,internal,body,created_at) VALUES(?,?,?,?,?,?,?)`,
		t.ID, "agent", c.user.ID, c.user.Name, boolInt(internal), body, now); err != nil {
		return err
	}
	next := t.Status
	if status != "" {
		next = status
	} else if t.Status == "new" {
		next = "open"
	}
	if next == "new" && t.FirstRespondedAt != nil {
		next = t.Status
	}
	var first any = t.FirstRespondedAt
	if t.FirstRespondedAt == nil && !internal {
		first = now
	}
	var resolved any = t.ResolvedAt
	if activeStatuses[next] {
		resolved = nil
	} else if t.ResolvedAt == nil {
		resolved = now
	}
	var assignee any = t.AssigneeID
	if t.AssigneeID == nil && !internal {
		assignee = c.user.ID
	}
	_, err := c.db.Exec(`UPDATE tickets SET status=?,first_responded_at=?,resolved_at=?,assignee_id=?,updated_at=?,revision=revision+1 WHERE id=?`, next, first, resolved, assignee, now, t.ID)
	return err
}

func boolInt(b bool) int {
	if b {
		return 1
	}
	return 0
}

func postMessage(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	var in messageInput
	if err = c.decode(&in); err != nil {
		return nil, err
	}
	f := map[string]string{}
	in.Body = strings.TrimSpace(in.Body)
	if n := length(in.Body); n < 1 || n > 20000 {
		f["body"] = "Write 1 to 20 000 characters."
	}
	if in.Status != "" && !contains(allStatuses, in.Status) {
		f["status"] = "Choose a status."
	}
	if len(f) > 0 {
		return nil, invalid(f)
	}
	t, err := getTicket(c.db, id, c.now)
	if err != nil {
		return nil, err
	}
	if in.Revision != 0 && in.Revision != t.Revision {
		return nil, &Problem{Status: 409, Code: "conflict", Message: "Someone else changed this ticket. Review the current version.", Fields: map[string]string{}, Current: t}
	}
	if err = c.addMessage(t, in.Body, in.Internal, in.Status); err != nil {
		return nil, err
	}
	action := "ticket.reply"
	if in.Internal {
		action = "ticket.note"
	}
	if err = c.audit(action, "ticket", id, fmt.Sprintf("%d characters", len(in.Body))); err != nil {
		return nil, err
	}
	d, err := getDetail(c, id)
	if err != nil {
		return nil, err
	}
	return created{d}, nil
}

type csatInput struct {
	Score   int    `json:"score"`
	Comment string `json:"comment"`
}

func rateTicket(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	var in csatInput
	if err = c.decode(&in); err != nil {
		return nil, err
	}
	f := map[string]string{}
	if in.Score < 1 || in.Score > 5 {
		f["score"] = "The score is 1 to 5."
	}
	if length(in.Comment) > 500 {
		f["comment"] = "At most 500 characters."
	}
	if len(f) > 0 {
		return nil, invalid(f)
	}
	t, err := getTicket(c.db, id, c.now)
	if err != nil {
		return nil, err
	}
	if activeStatuses[t.Status] {
		return nil, fail(409, "notResolved", "Only a solved ticket can be rated.")
	}
	if t.Csat != nil {
		return nil, fail(409, "alreadyRated", "This ticket has already been rated.")
	}
	if _, err = c.db.Exec(`UPDATE tickets SET csat=?,csat_comment=?,revision=revision+1 WHERE id=?`, in.Score, strings.TrimSpace(in.Comment), id); err != nil {
		return nil, err
	}
	if err = c.audit("ticket.csat", "ticket", id, strconv.Itoa(in.Score)); err != nil {
		return nil, err
	}
	return getDetail(c, id)
}

// sortedKeys is a small helper for stable output in tests and messages.
func sortedKeys(m map[string]string) []string {
	out := make([]string, 0, len(m))
	for k := range m {
		out = append(out, k)
	}
	sort.Strings(out)
	return out
}
