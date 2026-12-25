package main

import (
	"database/sql"
	"strconv"
	"strings"
)

// Decisions on the assistant's proposals (plan F6). One request carries a decision for
// each proposal it names; the approved ones are applied in one transaction, the rejected
// ones are only recorded, with the reason. A proposal made at another version of the
// ticket than the one now is stale: the whole request is a 409 and nothing is written.
// The proposals that a decision leaves open move along to the version it makes.

type decisionInput struct {
	ID       int64  `json:"id"`
	Revision int    `json:"revision"`
	Approved bool   `json:"approved"`
	Reason   string `json:"reason"`
}

type pendingSuggestion struct {
	decisionInput
	kind, value string
}

func decideSuggestions(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in struct {
		Decisions []decisionInput `json:"decisions"`
	}
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	if len(in.Decisions) == 0 {
		return nil, c.Invalid("decisions", "Decide at least one proposal.", "Avgjør minst ett forslag.")
	}
	for _, d := range in.Decisions {
		if !d.Approved && length(d.Reason) == 0 {
			return nil, c.Invalid("reason", "A rejection needs a reason.", "Et avslag trenger en begrunnelse.")
		}
	}
	t, err := c.writable(id)
	if err != nil {
		return nil, err
	}
	var todo []pendingSuggestion
	seen := map[int64]bool{}
	for _, d := range in.Decisions {
		var p pendingSuggestion
		var revision int
		var decided sql.NullInt64
		err = c.DB.QueryRow(`SELECT kind,value,revision,decided_by FROM suggestions WHERE id=? AND ticket_id=?`, d.ID, id).Scan(&p.kind, &p.value, &revision, &decided)
		if err == sql.ErrNoRows || seen[d.ID] {
			return nil, c.Invalid("decisions", "Unknown proposal.", "Ukjent forslag.")
		}
		if err != nil {
			return nil, err
		}
		seen[d.ID] = true
		if decided.Valid || revision != d.Revision || revision != t.Version {
			return nil, c.Fail(409, "stale", "The ticket changed after these proposals were made. Generate them again.", "Saken er endret etter at forslagene ble laget. Lag dem på nytt.")
		}
		p.decisionInput = d
		todo = append(todo, p)
	}
	approved := 0
	for _, p := range todo {
		if p.Approved {
			approved++
		}
	}
	if approved > 0 {
		if t.Status == "closed" {
			return nil, c.refuseClosed()
		}
		if err = c.requireMember(t.QueueID); err != nil {
			return nil, err
		}
		c.cause = "assistant"
		if err = c.applyProposals(t, todo); err != nil {
			return nil, err
		}
	}
	for _, p := range todo {
		if _, err = c.DB.Exec(`UPDATE suggestions SET decided_by=?,approved=?,reason=?,decided_at=? WHERE id=?`,
			c.User.ID, boolInt(p.Approved), strings.TrimSpace(p.Reason), stamp(c.Now()), p.ID); err != nil {
			return nil, err
		}
	}
	if approved > 0 {
		if err = c.keepOpenProposals(t); err != nil {
			return nil, err
		}
	}
	summary := strconv.Itoa(approved) + " approved, " + strconv.Itoa(len(todo)-approved) + " rejected"
	if err = c.Audit("ticket.assist", "ticket", id, summary, nil); err != nil {
		return nil, err
	}
	t, err = c.ticket(id)
	if err != nil {
		return nil, err
	}
	return c.suggestionsOf(t)
}

// keepOpenProposals takes the undecided proposals that were good for the ticket before a
// decision to the version after it. One whose own field changed, by an automation the decision
// set off, stays where it was and is stale.
func (c *Ctx) keepOpenProposals(before Ticket) error {
	after, err := getTicket(c.DB, before.ID, c.Now())
	if err != nil {
		return err
	}
	for kind, same := range map[string]bool{
		"queue":    before.QueueID == after.QueueID,
		"priority": before.Priority == after.Priority,
		"topic":    idText(before.TopicID) == idText(after.TopicID),
		"tags":     tagText(before.Tags) == tagText(after.Tags),
		"reply":    true,
	} {
		if !same {
			continue
		}
		if _, err = c.DB.Exec(`UPDATE suggestions SET revision=? WHERE ticket_id=? AND revision=? AND kind=? AND decided_by IS NULL`,
			after.Version, before.ID, before.Version, kind); err != nil {
			return err
		}
	}
	return nil
}

// applyProposals writes the approved proposals on the ticket: the field changes first, one
// version bump for all of them, and the reply last (a message bumps the version itself).
func (c *Ctx) applyProposals(t Ticket, todo []pendingSuggestion) error {
	id, changed := t.ID, false
	var reply string
	for _, p := range todo {
		if !p.Approved {
			continue
		}
		switch p.kind {
		case "queue":
			q, _ := strconv.ParseInt(p.value, 10, 64)
			if !c.queueVisible(q) {
				return c.Invalid("queueId", "Choose a queue.", "Velg en kø.")
			}
			if err := c.requireMember(q); err != nil {
				return err
			}
			if _, err := c.DB.Exec(`UPDATE tickets SET queue_id=? WHERE id=?`, q, id); err != nil {
				return err
			}
			env, err := loadSlaEnv(c.DB)
			if err != nil {
				return err
			}
			if err = applySLA(c.DB, env, id, c.Now(), slaChange{replan: true, who: userActor(c.User), cause: c.cause}); err != nil {
				return err
			}
			if err = c.event(id, "queue", strconv.FormatInt(t.QueueID, 10), p.value); err != nil {
				return err
			}
			if err = releaseUnfit(c.DB, c.Now(), userActor(c.User), c.cause, id); err != nil {
				return err
			}
		case "priority":
			if _, err := c.DB.Exec(`UPDATE tickets SET priority=? WHERE id=?`, p.value, id); err != nil {
				return err
			}
			env, err := loadSlaEnv(c.DB)
			if err != nil {
				return err
			}
			if err = applySLA(c.DB, env, id, c.Now(), slaChange{who: userActor(c.User), cause: c.cause}); err != nil {
				return err
			}
			if err = c.event(id, "priority", t.Priority, p.value); err != nil {
				return err
			}
		case "topic":
			n, _ := strconv.ParseInt(p.value, 10, 64)
			topic, err := c.topicFor(t.TopicID, &n)
			if err != nil {
				return err
			}
			if err := c.saveTopic(id, t.TopicID, topic); err != nil {
				return err
			}
			if err := c.event(id, "topic", idText(t.TopicID), p.value); err != nil {
				return err
			}
		case "tags":
			var tags []int64
			for _, g := range t.Tags {
				tags = append(tags, g.ID)
			}
			for _, part := range strings.Split(p.value, ",") {
				if g, err := strconv.ParseInt(part, 10, 64); err == nil {
					tags = append(tags, g)
				}
			}
			if err := c.setTagsLogged(id, tags); err != nil {
				return err
			}
		case "reply":
			reply = p.value
		}
		changed = changed || p.kind != "reply"
	}
	if changed {
		if _, err := c.DB.Exec(`UPDATE tickets SET updated_at=?,version=version+1 WHERE id=?`, stamp(c.Now()), id); err != nil {
			return err
		}
	}
	if reply != "" {
		fresh, err := getTicket(c.DB, id, c.Now())
		if err != nil {
			return err
		}
		if _, err = c.addMessage(fresh, reply, false, "", "", nil, "assistant", nil); err != nil {
			return err
		}
	}
	if changed {
		return runTriggers(c.DB, c.Now(), "ticket.updated", id, lastEventID(c.DB, id))
	}
	return nil
}
