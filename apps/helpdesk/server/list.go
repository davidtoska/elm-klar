package main

import (
	"strconv"
	"strings"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// ---- helpers of the filters; the list itself is klar-go's List ----

func likePattern(q string) string {
	r := strings.NewReplacer(`\`, `\\`, `%`, `\%`, `_`, `\_`)
	return "%" + r.Replace(q) + "%"
}

func csv(v string) []string {
	var out []string
	for _, p := range strings.Split(v, ",") {
		if p = strings.TrimSpace(p); p != "" {
			out = append(out, p)
		}
	}
	return out
}

func anySlice(s []string) []any {
	out := make([]any, len(s))
	for i, v := range s {
		out[i] = v
	}
	return out
}

func parseID(v string) (int64, error) { return strconv.ParseInt(v, 10, 64) }

// intList reads a comma-separated list of numbers; ok is false for anything else.
func intList(v string) ([]any, bool) {
	var out []any
	for _, p := range csv(v) {
		n, err := strconv.ParseInt(p, 10, 64)
		if err != nil {
			return nil, false
		}
		out = append(out, n)
	}
	return out, len(out) > 0
}

// dateRange applies from and to (YYYY-MM-DD, both days included) to a stored-moment column.
func (c *Ctx) dateRange(l *klar.List, column string) error {
	from, err := c.Date("from")
	if err != nil {
		return err
	}
	to, err := c.Date("to")
	if err != nil {
		return err
	}
	if from != "" {
		t, _ := time.Parse("2006-01-02", from)
		l.Where(column+">=?", stamp(t))
	}
	if to != "" {
		t, _ := time.Parse("2006-01-02", to)
		l.Where(column+"<?", stamp(t.AddDate(0, 0, 1)))
	}
	return nil
}

// ---- the ticket list's filters ----

var ticketSorts = map[string]string{
	"id": "t.id", "subject": "t.subject COLLATE NOCASE", "status": "t.status",
	"priority": "CASE t.priority WHEN 'urgent' THEN 4 WHEN 'high' THEN 3 WHEN 'normal' THEN 2 ELSE 1 END",
	"queue":    "qu.name", "assignee": "u.name", "customer": "cu.name COLLATE NOCASE", "org": "o.name",
	"topic": "tp.name COLLATE NOCASE", "created": "t.created_at", "updated": "t.updated_at", "due": "t.next_due_at",
}

// ticketFilters are the names ticketFilter reads; a stored view with any other is refused.
var ticketFilters = []string{"status", "priority", "queue", "customer", "org", "organisation", "topic", "assignee", "tag", "problem", "ids", "type",
	"channel", "plan", "awaiting", "rating", "when", "sla", "from", "to", "q"}

func (c *Ctx) ticketFilter(l *klar.List) error {
	numbers := func(param, column string) error {
		v := c.Param(param)
		if v == "" {
			return nil
		}
		ids, ok := intList(v)
		if !ok {
			return c.Invalid(param, "Use a list of numbers.", "Bruk en liste med tall.")
		}
		l.Where(column+" IN ("+placeholders(len(ids))+")", ids...)
		return nil
	}
	statuses, err := c.Values("status", allStatuses...)
	if err != nil {
		return err
	}
	klar.In(l, "t.status", statuses)
	priorities, err := c.Values("priority", allPriorities...)
	if err != nil {
		return err
	}
	klar.In(l, "t.priority", priorities)
	if err = numbers("queue", "t.queue_id"); err != nil {
		return err
	}
	if err = numbers("customer", "t.customer_id"); err != nil {
		return err
	}
	if err = numbers("org", "cu.org_id"); err != nil {
		return err
	}
	if v := c.Param("topic"); v != "" { // reason ids; an area id matches all its reasons
		ids, ok := intList(v)
		if !ok {
			return c.Invalid("topic", "Use a list of numbers.", "Bruk en liste med tall.")
		}
		ph := placeholders(len(ids))
		l.Where("(t.topic_id IN ("+ph+") OR t.topic_id IN (SELECT id FROM topics WHERE parent_id IN ("+ph+")))", append(append([]any{}, ids...), ids...)...)
	}
	if v := c.Param("assignee"); v != "" {
		var conds []string
		var args []any
		for _, part := range csv(v) {
			switch part {
			case "me":
				conds, args = append(conds, "t.assignee_id=?"), append(args, c.User.ID)
			case "none":
				conds = append(conds, "t.assignee_id IS NULL")
			default:
				n, err := parseID(part)
				if err != nil {
					return c.Invalid("assignee", "Assignee must be me, none or a user id.", "Ansvarlig må være me, none eller en bruker-id.")
				}
				conds, args = append(conds, "t.assignee_id=?"), append(args, n)
			}
		}
		if len(conds) > 0 {
			l.Where("("+strings.Join(conds, " OR ")+")", args...)
		}
	}
	if v := c.Param("tag"); v != "" {
		ids, ok := intList(v)
		if !ok {
			return c.Invalid("tag", "Use a list of numbers.", "Bruk en liste med tall.")
		}
		l.Where("EXISTS(SELECT 1 FROM ticket_tags tt WHERE tt.ticket_id=t.id AND tt.tag_id IN ("+placeholders(len(ids))+"))", ids...)
	}
	if err = numbers("organisation", "cu.org_id"); err != nil {
		return err
	}
	switch v := c.Param("problem"); v {
	case "":
	case "linked":
		l.Where("t.problem_id IS NOT NULL")
	case "none":
		l.Where("t.problem_id IS NULL")
	default:
		if err = numbers("problem", "t.problem_id"); err != nil {
			return err
		}
	}
	if err = numbers("ids", "t.id"); err != nil {
		return err
	}
	types, err := c.Values("type", []string{"question", "incident", "problem", "task"}...)
	if err != nil {
		return err
	}
	klar.In(l, "t.type", types)
	channels, err := c.Values("channel", allChannels...)
	if err != nil {
		return err
	}
	klar.In(l, "t.channel", channels)
	plans, err := c.Values("plan", []string{"standard", "business", "enterprise"}...)
	if err != nil {
		return err
	}
	klar.In(l, "o.plan", plans)
	switch v := c.Param("awaiting"); v {
	case "":
	case "agent":
		l.Where("(t.status='new' OR t.last_customer_message_at>t.last_agent_message_at)")
	case "customer":
		l.Where("NOT (t.status='new' OR t.last_customer_message_at>t.last_agent_message_at)")
	default:
		return c.Invalid("awaiting", "Awaiting must be agent or customer.", "Venter på må være agent eller customer.")
	}
	switch v := c.Param("rating"); v {
	case "":
	case "bad":
		l.Where("(t.csat IS NOT NULL AND t.csat<=2)")
	default:
		return c.Invalid("rating", "Rating must be bad.", "Vurdering må være bad.")
	}
	switch v := c.Param("when"); v {
	case "":
	case "pending3":
		l.Where("(t.status='pending' AND t.status_since<?)", stamp(c.Now().AddDate(0, 0, -3)))
	case "solvedToday":
		cond, args := solvedTodayWhere(c.Now())
		l.Where(cond, args...)
	case "solvedWeek":
		l.Where("(t.resolved_at IS NOT NULL AND t.resolved_at>=?)", stamp(c.Now().AddDate(0, 0, -7)))
	default:
		return c.Invalid("when", "When must be pending3, solvedToday or solvedWeek.", "Når må være pending3, solvedToday eller solvedWeek.")
	}
	if v := c.Param("sla"); v != "" {
		var conds []string
		var condArgs []any
		for _, state := range csv(v) {
			cond, args, ok := slaWhere(state, c.Now())
			if !ok {
				return c.Invalid("sla", "SLA must be breached, atRisk, paused, ok, met or missed.", "SLA må være breached, atRisk, paused, ok, met eller missed.")
			}
			conds = append(conds, cond)
			condArgs = append(condArgs, args...)
		}
		if len(conds) == 0 {
			return c.Invalid("sla", "Choose an SLA state.", "Velg en SLA-tilstand.")
		}
		l.Where("("+strings.Join(conds, " OR ")+")", condArgs...)
	}
	if err = c.dateRange(l, "t.created_at"); err != nil {
		return err
	}
	if v := c.Param("q"); v != "" {
		if strings.HasPrefix(v, "#") {
			if n, err := parseID(v[1:]); err == nil {
				l.Where("t.id=?", n)
				return nil
			}
		}
		l.Search(v, "t.subject", "cu.name", "cu.email", "o.name")
	}
	return nil
}
