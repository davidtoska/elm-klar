package main

import (
	"fmt"
	klar "github.com/davidtoska/elm-klar/klar-go"
	"net/http"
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
	// MacroID names the macro whose preview the reply started from: its other actions
	// (priority, tag, assign to me) apply with the reply, and its status unless Status is set.
	MacroID *int64 `json:"macroId"`
	// LastMessageID is the newest message the person has seen; a newer one from someone
	// else is a 409 newActivity, unless Force says to send anyway (S16).
	LastMessageID int64 `json:"lastMessageId"`
	Force         bool  `json:"force"`
}

// addMessage appends an agent message and applies its effect on the ticket: the
// first public reply stops the first-response clock, a new ticket becomes open,
// an unassigned ticket goes to the author, and an optional status is applied.
func (c *Ctx) addMessage(t Ticket, body string, internal bool, status, waitingOn string, topicID *int64, via string, macroID *int64) error {
	if t.Status == "closed" {
		return c.Fail(409, "ticketClosed", "A closed ticket cannot take new messages. Reopen it first.", "En lukket sak kan ikke få nye meldinger. Gjenåpne den først.")
	}
	now := stamp(c.Now())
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
		assignee, assignID = c.User.ID, &c.User.ID
	}
	if next == t.Status && waitingOn == "" {
		waitingOn = t.WaitingOn
	}
	topic, err := c.topicFor(t.TopicID, topicID)
	if err != nil {
		return err
	}
	waiting, err := c.checkMove(t, next, waitingOn, !internal || hasPublicAgentMessage(c.DB, t.ID), assignID, topic)
	if err != nil {
		return err
	}
	if err = c.saveTopic(t.ID, t.TopicID, topic); err != nil {
		return err
	}
	if _, err = c.DB.Exec(`INSERT INTO messages(ticket_id,author_kind,author_id,author_name,internal,body,created_at,via,macro_id) VALUES(?,?,?,?,?,?,?,?,?)`,
		t.ID, "agent", c.User.ID, c.User.Name, boolInt(internal), body, now, via, macroID); err != nil {
		return err
	}
	if !internal {
		if _, err = c.DB.Exec(`UPDATE tickets SET last_agent_message_at=?,first_responded_at=COALESCE(first_responded_at,?) WHERE id=?`, now, now, t.ID); err != nil {
			return err
		}
	}
	if _, err = c.DB.Exec(`UPDATE tickets SET assignee_id=?,updated_at=?,version=version+1 WHERE id=?`, assignee, now, t.ID); err != nil {
		return err
	}
	env, err := loadSlaEnv(c.DB)
	if err != nil {
		return err
	}
	if err = applySLA(c.DB, env, t.ID, c.Now(), slaChange{move: true, status: next, waitingOn: waiting, who: userActor(c.User), cause: c.cause}); err != nil {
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
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in messageInput
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	f := c.Fields()
	in.Body = strings.TrimSpace(in.Body)
	if n := length(in.Body); n < 1 || n > 20000 {
		f.Add("body", "Write 1 to 20 000 characters.", "Skriv 1 til 20 000 tegn.")
	}
	if in.Status != "" && !contains(allStatuses, in.Status) {
		f.Add("status", "Choose a status.", "Velg en status.")
	}
	if err := f.Err(); err != nil {
		return nil, err
	}
	t, err := c.ticket(id)
	if err != nil {
		return nil, err
	}
	if in.Internal {
		if err = c.Require("ticket.note"); err != nil {
			return nil, err
		}
	}
	if err = c.requireMember(t.QueueID); err != nil {
		return nil, err
	}
	if in.LastMessageID > 0 && !in.Force {
		problem, err := c.newActivity(id, in.LastMessageID)
		if err != nil {
			return nil, err
		}
		if problem != nil {
			return nil, problem
		}
	}
	if in.Version != 0 && in.Version != t.Version {
		return nil, &klar.Problem{Status: 409, Code: "conflict", Message: c.Say("Someone else changed this ticket. Review the current version.", "Noen andre har endret saken. Se gjennom den nåværende versjonen."), Fields: map[string]string{}, Current: t}
	}
	if in.WaitingOn != "" && in.WaitingOn != "customer" && in.WaitingOn != "vendor" {
		return nil, c.Invalid("waitingOn", "Choose customer or vendor.", "Velg customer eller vendor.")
	}
	via := "web"
	var macro Macro
	if in.MacroID != nil {
		if err = c.Require("macro.use"); err != nil {
			return nil, err
		}
		if macro, err = c.macro(*in.MacroID); err != nil {
			return nil, err
		}
		via = "macro"
		c.cause = "macro:" + strconv.FormatInt(macro.ID, 10)
		if in.Status == "" {
			in.Status = macro.SetStatus
			if in.Status == "pending" && in.WaitingOn == "" {
				in.WaitingOn = "customer"
			}
		}
	}
	if err = c.addMessage(t, in.Body, in.Internal, in.Status, in.WaitingOn, in.TopicID, via, in.MacroID); err != nil {
		return nil, err
	}
	if in.MacroID != nil {
		if err = c.macroActions(t, macro); err != nil {
			return nil, err
		}
	}
	if _, err = c.DB.Exec(`DELETE FROM drafts WHERE user_id=? AND ticket_id=?`, c.User.ID, id); err != nil {
		return nil, err
	}
	action := "ticket.reply"
	if in.Internal {
		action = "ticket.note"
	}
	if err = c.Audit(action, "ticket", id, fmt.Sprintf("%d characters", len(in.Body)), nil); err != nil {
		return nil, err
	}
	d, err := getDetail(c, id)
	if err != nil {
		return nil, err
	}
	c.Status = http.StatusCreated
	return d, nil
}

type csatInput struct {
	Score   int    `json:"score"`
	Comment string `json:"comment"`
}

func rateTicket(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in csatInput
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	f := c.Fields()
	if in.Score < 1 || in.Score > 5 {
		f.Add("score", "The score is 1 to 5.", "Karakteren er 1 til 5.")
	}
	if length(in.Comment) > 500 {
		f.Add("comment", "At most 500 characters.", "Høyst 500 tegn.")
	}
	if err := f.Err(); err != nil {
		return nil, err
	}
	t, err := c.ticket(id)
	if err != nil {
		return nil, err
	}
	if err = c.requireMember(t.QueueID); err != nil {
		return nil, err
	}
	if activeStatuses[t.Status] {
		return nil, c.Fail(409, "notResolved", "Only a solved ticket can be rated.", "Bare en løst sak kan vurderes.")
	}
	if t.Csat != nil {
		return nil, c.Fail(409, "alreadyRated", "This ticket has already been rated.", "Denne saken er allerede vurdert.")
	}
	if _, err = c.DB.Exec(`UPDATE tickets SET csat=?,csat_comment=?,version=version+1 WHERE id=?`, in.Score, strings.TrimSpace(in.Comment), id); err != nil {
		return nil, err
	}
	if err = c.event(id, "csat", "", strconv.Itoa(in.Score)); err != nil {
		return nil, err
	}
	if err = c.Audit("ticket.csat", "ticket", id, strconv.Itoa(in.Score), nil); err != nil {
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
