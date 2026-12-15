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
	// WaitingOn says whom a "pending" status waits on: customer (the default) or vendor.
	WaitingOn string `json:"waitingOn"`
	Version   int    `json:"version"`
	// TopicID sets the contact reason in the same request (a solving reply needs one).
	TopicID *int64 `json:"topicId"`
}

// addMessage appends an agent message and applies its effect on the ticket: the
// first public reply stops the first-response clock, a new ticket becomes open,
// an unassigned ticket goes to the author, and an optional status is applied.
func (c *Ctx) addMessage(t Ticket, body string, internal bool, status, waitingOn string, topicID *int64) error {
	if t.Status == "closed" {
		return fail(409, "ticketClosed", "A closed ticket cannot take new messages. Reopen it first.", "En lukket sak kan ikke få nye meldinger. Gjenåpne den først.")
	}
	now := stamp(c.now)
	next := t.Status
	if status != "" {
		next = status
	} else if t.Status == "new" {
		next = "open"
	}
	// Validate the move before anything is written: the message itself counts as the reply
	// that a pending (customer) status needs, when it is public.
	var assignee any = t.AssigneeID
	assignID := t.AssigneeID
	if t.AssigneeID == nil && (!internal || next == "solved") {
		assignee, assignID = c.user.ID, &c.user.ID
	}
	if next == t.Status && waitingOn == "" {
		waitingOn = t.WaitingOn
	}
	topic, err := c.topicFor(t.TopicID, topicID)
	if err != nil {
		return err
	}
	waiting, err := c.checkMove(t, next, waitingOn, !internal || hasPublicAgentMessage(c.db, t.ID), assignID, topic)
	if err != nil {
		return err
	}
	if err = c.saveTopic(t.ID, t.TopicID, topic); err != nil {
		return err
	}
	if _, err = c.db.Exec(`INSERT INTO messages(ticket_id,author_kind,author_id,author_name,internal,body,created_at) VALUES(?,?,?,?,?,?,?)`,
		t.ID, "agent", c.user.ID, c.user.Name, boolInt(internal), body, now); err != nil {
		return err
	}
	if !internal {
		if _, err = c.db.Exec(`UPDATE tickets SET last_agent_message_at=?,first_responded_at=COALESCE(first_responded_at,?) WHERE id=?`, now, now, t.ID); err != nil {
			return err
		}
	}
	if _, err = c.db.Exec(`UPDATE tickets SET assignee_id=?,updated_at=?,version=version+1 WHERE id=?`, assignee, now, t.ID); err != nil {
		return err
	}
	env, err := loadSlaEnv(c.db)
	if err != nil {
		return err
	}
	if err = applySLA(c.db, env, t.ID, c.now, slaChange{move: true, status: next, waitingOn: waiting, who: userActor(c.user), cause: c.cause}); err != nil {
		return err
	}
	if idText(t.AssigneeID) != idText(assignID) {
		if err = c.event(t.ID, "assignee", idText(t.AssigneeID), idText(assignID)); err != nil {
			return err
		}
	}
	if !internal && t.FirstRespondedAt == nil {
		return c.event(t.ID, "sla.met", "", "firstResponse")
	}
	return nil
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
		f["body"] = c.say("Write 1 to 20 000 characters.", "Skriv 1 til 20 000 tegn.")
	}
	if in.Status != "" && !contains(allStatuses, in.Status) {
		f["status"] = c.say("Choose a status.", "Velg en status.")
	}
	if len(f) > 0 {
		return nil, invalid(f)
	}
	t, err := c.ticket(id)
	if err != nil {
		return nil, err
	}
	if in.Internal {
		if err = c.require("ticket.note"); err != nil {
			return nil, err
		}
	}
	if err = c.requireMember(t.QueueID); err != nil {
		return nil, err
	}
	if in.Version != 0 && in.Version != t.Version {
		return nil, &Problem{Status: 409, Code: "conflict", Message: c.say("Someone else changed this ticket. Review the current version.", "Noen andre har endret saken. Se gjennom den nåværende versjonen."), Fields: map[string]string{}, Current: t}
	}
	if in.WaitingOn != "" && in.WaitingOn != "customer" && in.WaitingOn != "vendor" {
		return nil, oneInvalid("waitingOn", c.say("Choose customer or vendor.", "Velg customer eller vendor."))
	}
	if err = c.addMessage(t, in.Body, in.Internal, in.Status, in.WaitingOn, in.TopicID); err != nil {
		return nil, err
	}
	action := "ticket.reply"
	if in.Internal {
		action = "ticket.note"
	}
	if err = c.audit(action, "ticket", id, fmt.Sprintf("%d characters", len(in.Body)), ""); err != nil {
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
		f["score"] = c.say("The score is 1 to 5.", "Karakteren er 1 til 5.")
	}
	if length(in.Comment) > 500 {
		f["comment"] = c.say("At most 500 characters.", "Høyst 500 tegn.")
	}
	if len(f) > 0 {
		return nil, invalid(f)
	}
	t, err := c.ticket(id)
	if err != nil {
		return nil, err
	}
	if err = c.requireMember(t.QueueID); err != nil {
		return nil, err
	}
	if activeStatuses[t.Status] {
		return nil, fail(409, "notResolved", "Only a solved ticket can be rated.", "Bare en løst sak kan vurderes.")
	}
	if t.Csat != nil {
		return nil, fail(409, "alreadyRated", "This ticket has already been rated.", "Denne saken er allerede vurdert.")
	}
	if _, err = c.db.Exec(`UPDATE tickets SET csat=?,csat_comment=?,version=version+1 WHERE id=?`, in.Score, strings.TrimSpace(in.Comment), id); err != nil {
		return nil, err
	}
	if err = c.event(id, "csat", "", strconv.Itoa(in.Score)); err != nil {
		return nil, err
	}
	if err = c.audit("ticket.csat", "ticket", id, strconv.Itoa(in.Score), ""); err != nil {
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
