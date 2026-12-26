package main

import (
	"encoding/json"
	"fmt"
	"sort"
	"strconv"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// The changes of an audit row, as a person reads them: the ids that a row stores (a queue, a
// colleague, a contact reason) are answered as names. The codes of a status or a priority stay
// codes, which the client has words for in both languages.

// eventFields are the kinds of ticket event the History tab shows as a change of a field.
var eventFields = map[string]string{"status": "status", "priority": "priority", "queue": "queueId", "assignee": "assigneeId", "topic": "topicId", "tag.add": "tags", "tag.remove": "tags"}

// changesOf are the changes for an audit row: of {field, before, after}, those that differ.
func changesOf(fields [][3]string) []klar.Change {
	var out []klar.Change
	for _, f := range fields {
		if f[1] != f[2] {
			out = append(out, klar.Change{Field: f[0], From: f[1], To: f[2]})
		}
	}
	return out
}

// withoutEvents leaves out the changes that ticketTrail reads from the ticket's events when
// they have a cause: the audit row would say them twice.
func withoutEvents(changes []klar.Change) []klar.Change {
	var out []klar.Change
	for _, ch := range changes {
		if ch.Field != "status" && ch.Field != "assigneeId" {
			out = append(out, ch)
		}
	}
	return out
}

type changeNames struct {
	c    *Ctx
	seen map[string]string
}

func (c *Ctx) changeNames() *changeNames { return &changeNames{c, map[string]string{}} }

// value is one side of a change; nothing is "".
func (n *changeNames) value(field, raw string) string {
	if raw == "none" || raw == "" {
		return ""
	}
	if field == "snoozedUntil" { // a stored stamp goes out as every moment does, in milliseconds
		return strconv.FormatInt(millis(raw), 10)
	}
	if one, list := listFields[field]; list { // ids with commas between, each by its name
		names := strings.Split(raw, ",")
		for i, id := range names {
			names[i] = n.value(one, id)
		}
		return strings.Join(names, ", ")
	}
	id, err := strconv.ParseInt(raw, 10, 64)
	if err != nil {
		return raw
	}
	key := field + " " + raw
	if name, ok := n.seen[key]; ok {
		return name
	}
	name := raw
	switch field {
	case "assigneeId":
		_ = n.c.DB.QueryRow(`SELECT name FROM users WHERE id=?`, id).Scan(&name)
	case "queueId", "matchQueue":
		if n.c.queueVisible(id) {
			name = n.c.queueName(id)
		} else {
			name = hiddenQueueName(n.c)
		}
	case "topicId", "parentId":
		var en, nb string
		if n.c.DB.QueryRow(`SELECT name,name_nb FROM topics WHERE id=?`, id).Scan(&en, &nb) == nil {
			name = n.c.Say(en, nb)
		}
	}
	n.seen[key] = name
	return name
}

// listFields are the fields that store several ids, and the field whose names those ids have.
var listFields = map[string]string{"queues": "queueId", "membersAdded": "assigneeId", "membersRemoved": "assigneeId"}

// idsText is a list of ids as an audit row stores it, in one order whatever way it was read.
func idsText(ids []int64) string {
	sorted := append([]int64{}, ids...)
	sort.Slice(sorted, func(i, j int) bool { return sorted[i] < sorted[j] })
	parts := make([]string, len(sorted))
	for i, id := range sorted {
		parts[i] = strconv.FormatInt(id, 10)
	}
	return strings.Join(parts, ",")
}

// without are the ids that the other list does not have.
func without(ids, others []int64) []int64 {
	known, out := map[int64]bool{}, []int64{}
	for _, id := range others {
		known[id] = true
	}
	for _, id := range ids {
		if !known[id] {
			out = append(out, id)
		}
	}
	return out
}

func hiddenQueueName(c *Ctx) string { return c.Say("a restricted queue", "en begrenset kø") }

// detail is the stored detail of a row with its ids answered as names.
func (n *changeNames) detail(raw string) string {
	var d struct {
		Changes []klar.Change `json:"changes"`
	}
	if json.Unmarshal([]byte(raw), &d) != nil || len(d.Changes) == 0 {
		return raw
	}
	for i := range d.Changes {
		ch := &d.Changes[i]
		if from, ok := ch.From.(string); ok {
			ch.From = n.value(ch.Field, from)
		}
		if to, ok := ch.To.(string); ok {
			ch.To = n.value(ch.Field, to)
		}
	}
	out, err := json.Marshal(d)
	if err != nil {
		return raw
	}
	return string(out)
}

// text is the changes of a row in one cell of a file: "role: agent -> editor; active: yes -> no".
func (n *changeNames) text(raw string) string {
	var d struct {
		Changes []klar.Change `json:"changes"`
	}
	if json.Unmarshal([]byte(n.detail(raw)), &d) != nil {
		return ""
	}
	parts := make([]string, len(d.Changes))
	for i, ch := range d.Changes {
		parts[i] = fmt.Sprintf("%s: %v -> %v", ch.Field, ch.From, ch.To)
	}
	return strings.Join(parts, "; ")
}

// ticketTrail is the history of one ticket, newest first, at most 100 rows: its audit rows,
// and the changes that a macro, a bulk change, the assistant or an automation made, or a
// person's loss of the ticket (returnTickets), which leave no audit row of their own but an
// event with its cause. Of one moment the creation is the oldest, and what followed from a
// change is newer than the change.
func (c *Ctx) ticketTrail(id int64) ([]HistoryEntry, error) {
	rows, err := c.DB.Query(`SELECT at,who,action,summary,detail,kind,from_value,to_value FROM (
	  SELECT at,user_name AS who,action,summary,detail,'' AS kind,'' AS from_value,'' AS to_value,1 AS source,id FROM klar_audit WHERE entity='ticket' AND entity_id=?
	  UNION ALL
	  SELECT at,actor_name,'ticket.update','','',kind,from_value,to_value,0,id FROM ticket_events
	   WHERE ticket_id=? AND cause NOT IN ('','merge') AND kind IN ('status','priority','queue','assignee','topic','tag.add','tag.remove'))
	  ORDER BY at DESC, action='ticket.create', source, id DESC LIMIT 100`, id, id)
	if err != nil {
		return nil, err
	}
	out := []HistoryEntry{}
	for rows.Next() {
		var h HistoryEntry
		var kind, from, to string
		if err = rows.Scan(&h.At, &h.User, &h.Action, &h.Summary, &h.Detail, &kind, &from, &to); err != nil {
			rows.Close()
			return nil, err
		}
		if kind != "" {
			raw, _ := json.Marshal(map[string]any{"changes": []klar.Change{{Field: eventFields[kind], From: from, To: to}}})
			h.Detail = string(raw)
		}
		out = append(out, h)
	}
	rows.Close()
	if err = rows.Err(); err != nil {
		return nil, err
	}
	names := c.changeNames()
	for i := range out {
		out[i].Detail = names.detail(out[i].Detail)
	}
	return out, nil
}

// runWords puts what a run of an automation wrote in the reader's language: a contact reason in
// the changes by its name in that language, a queue the reader may not know of without its name,
// nothing as "", and the answered detail.
func (c *Ctx) runWords(changes []autoChange, detail string) string {
	for i := range changes {
		for _, side := range []*string{&changes[i].From, &changes[i].To} {
			if *side == "none" {
				*side = ""
			}
			if changes[i].Field == "queue" && c.hiddenByName(*side) {
				*side = hiddenQueueName(c)
			}
			if changes[i].Field == "topic" && *side != "" {
				var nb string
				if c.DB.QueryRow(`SELECT name_nb FROM topics WHERE name=? LIMIT 1`, *side).Scan(&nb) == nil {
					*side = c.Say(*side, nb)
				}
			}
		}
	}
	for en, nb := range map[string]string{
		"Nobody is available in the queue.":                          "Ingen er tilgjengelige i køen.",
		"Nobody to notify.":                                          "Ingen å varsle.",
		"The ticket was changed by someone else while the rule ran.": "Noen andre endret saken mens regelen kjørte.",
		" cannot take tickets in the queue.":                         " kan ikke ta saker i køen.",
		" may not see the ticket.":                                   " har ikke lov til å se saken.",
	} {
		if strings.HasSuffix(detail, en) {
			return c.Say(detail, strings.TrimSuffix(detail, en)+nb)
		}
	}
	return detail
}

// hiddenByName says whether a queue's name is one the person may not know.
func (c *Ctx) hiddenByName(name string) bool {
	return name != "" && !exists(c.DB, `SELECT COUNT(*) FROM queues q WHERE q.name=? AND `+c.visibleQueues(), name) &&
		exists(c.DB, `SELECT COUNT(*) FROM queues WHERE name=?`, name)
}

// tagText is the tags of a ticket in one text, for the change of an audit row.
func tagText(tags []TagRef) string {
	out := ""
	for i, g := range tags {
		if i > 0 {
			out += ", "
		}
		out += g.Name
	}
	return out
}
