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
	// SolveAnyway confirms solving an incident whose problem is not solved (S32).
	SolveAnyway bool `json:"solveAnyway"`
	// ArticleIDs are the knowledge-base articles a public reply links to (S34).
	ArticleIDs []int64 `json:"articleIds"`
	// AttachmentIDs are my files that wait on this ticket (S41).
	AttachmentIDs []int64 `json:"attachmentIds"`
}

// addMessage appends an agent message and applies its effect on the ticket: the
// first public reply stops the first-response clock, a new ticket becomes open,
// an unassigned ticket goes to the author, and an optional status is applied. It answers what
// the message changed, for the audit row of the request.
func (c *Ctx) addMessage(t Ticket, body string, internal bool, status, waitingOn string, topicID *int64, via string, macroID *int64) ([]klar.Change, error) {
	if t.Status == "closed" {
		return nil, c.Fail(409, "ticketClosed", "A closed ticket cannot take new messages. Reopen it first.", "En lukket sak kan ikke få nye meldinger. Gjenåpne den først.")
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
	topic := topicID // the caller has checked it
	if topic == nil {
		topic = t.TopicID
	}
	waiting, err := c.checkMove(t, next, waitingOn, !internal || hasPublicAgentMessage(c.DB, t.ID), assignID, topic)
	if err != nil {
		return nil, err
	}
	if err = c.saveTopic(t.ID, t.TopicID, topic); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`INSERT INTO messages(ticket_id,author_kind,author_id,author_name,internal,body,created_at,via,macro_id) VALUES(?,?,?,?,?,?,?,?,?)`,
		t.ID, "agent", c.User.ID, c.User.Name, boolInt(internal), body, now, via, macroID); err != nil {
		return nil, err
	}
	if !internal {
		if _, err = c.DB.Exec(`UPDATE tickets SET last_agent_message_at=?,first_responded_at=COALESCE(first_responded_at,?) WHERE id=?`, now, now, t.ID); err != nil {
			return nil, err
		}
	}
	if _, err = c.DB.Exec(`UPDATE tickets SET assignee_id=?,updated_at=?,version=version+1 WHERE id=?`, assignee, now, t.ID); err != nil {
		return nil, err
	}
	env, err := loadSlaEnv(c.DB)
	if err != nil {
		return nil, err
	}
	if err = applySLA(c.DB, env, t.ID, c.Now(), slaChange{move: true, status: next, waitingOn: waiting, who: userActor(c.User), cause: c.cause}); err != nil {
		return nil, err
	}
	if idText(t.AssigneeID) != idText(assignID) {
		if err = c.event(t.ID, "assignee", idText(t.AssigneeID), idText(assignID)); err != nil {
			return nil, err
		}
	}
	if !internal && t.FirstRespondedAt == nil {
		if err = c.event(t.ID, "sla.met", "", "firstResponse"); err != nil {
			return nil, err
		}
	}
	changes := changesOf([][3]string{
		{"status", t.Status, next},
		{"waitingOn", t.WaitingOn, waiting},
		{"assigneeId", idText(t.AssigneeID), idText(assignID)},
		{"topicId", idText(t.TopicID), idText(topic)},
	})
	if internal {
		return changes, nil
	}
	return changes, runTriggers(c.DB, c.Now(), "message.agent", t.ID, lastMessageID(c.DB, t.ID))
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
	t, err := c.writable(id)
	if err != nil {
		return nil, err
	}
	c.solveAnyway = in.SolveAnyway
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
	if in.TopicID, err = c.topicFor(t.TopicID, in.TopicID); err != nil {
		return nil, err
	}
	changes, err := c.addMessage(t, in.Body, in.Internal, in.Status, in.WaitingOn, in.TopicID, via, in.MacroID)
	if err != nil {
		return nil, err
	}
	if c.cause != "" {
		changes = withoutEvents(changes) // the trail shows the events of a macro by themselves
	}
	if len(in.AttachmentIDs) > 0 {
		var mine int64
		if err = c.DB.QueryRow(`SELECT MAX(id) FROM messages WHERE ticket_id=? AND author_kind='agent' AND author_id=?`, id, c.User.ID).Scan(&mine); err != nil {
			return nil, err
		}
		if err = c.attach(in.AttachmentIDs, &id, id, mine); err != nil {
			return nil, err
		}
	}
	if !in.Internal {
		linked, err := c.helpArticles(in.Body)
		if err != nil {
			return nil, err
		}
		if err = c.linkArticles(id, append(in.ArticleIDs, linked...)); err != nil {
			return nil, err
		}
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
	summary := fmt.Sprintf("%d characters", len(in.Body))
	if n := len(in.AttachmentIDs); n > 0 {
		summary += fmt.Sprintf(", %d files", n)
	}
	if err = c.Audit(action, "ticket", id, summary, changes); err != nil {
		return nil, err
	}
	d, err := getDetail(c, id)
	if err != nil {
		return nil, err
	}
	c.Status = http.StatusCreated
	return d, nil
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
