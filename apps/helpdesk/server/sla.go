package main

import (
	"time"
)

// slaState derives the SLA label from the stored timestamps. Pending tickets keep
// their clock running (documented in SPEC.md).
func slaState(t Ticket, now time.Time) string {
	n := stamp(now)
	if !activeStatuses[t.Status] {
		missed := (t.FirstRespondedAt == nil || string(*t.FirstRespondedAt) > string(t.FirstResponseDueAt)) || (t.ResolvedAt != nil && string(*t.ResolvedAt) > string(t.ResolutionDueAt))
		if missed {
			return "missed"
		}
		return "met"
	}
	if (t.FirstRespondedAt == nil && string(t.FirstResponseDueAt) < n) || string(t.ResolutionDueAt) < n {
		return "breached"
	}
	soon := stamp(now.Add(time.Hour))
	late := stamp(now.Add(2 * time.Hour))
	if (t.FirstRespondedAt == nil && string(t.FirstResponseDueAt) < soon) || string(t.ResolutionDueAt) < late {
		return "atRisk"
	}
	return "ok"
}

func (c *Ctx) policy(priority string) (first, resolve time.Duration, err error) {
	var a, b int
	if err = c.db.QueryRow(`SELECT first_response_minutes,resolution_minutes FROM sla_policies WHERE priority=?`, priority).Scan(&a, &b); err != nil {
		return
	}
	return time.Duration(a) * time.Minute, time.Duration(b) * time.Minute, nil
}

type Policy struct {
	Priority             string `json:"priority"`
	FirstResponseMinutes int    `json:"firstResponseMinutes"`
	ResolutionMinutes    int    `json:"resolutionMinutes"`
}

func listPolicies(c *Ctx) (any, error) {
	rows, err := c.db.Query(`SELECT priority,first_response_minutes,resolution_minutes FROM sla_policies ORDER BY resolution_minutes DESC`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []Policy{}
	for rows.Next() {
		var p Policy
		if err = rows.Scan(&p.Priority, &p.FirstResponseMinutes, &p.ResolutionMinutes); err != nil {
			return nil, err
		}
		items = append(items, p)
	}
	return map[string]any{"items": items}, rows.Err()
}

// savePolicies replaces the four policies. Existing tickets keep the due times they
// were given: a policy change applies to tickets created or re-prioritised afterwards.
func savePolicies(c *Ctx) (any, error) {
	var in struct {
		Items []Policy `json:"items"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	f := map[string]string{}
	seen := map[string]bool{}
	for _, p := range in.Items {
		key := p.Priority
		if !contains(allPriorities, p.Priority) || seen[key] {
			f["items"] = c.say("Send each of low, normal, high and urgent once.", "Send hver av low, normal, high og urgent én gang.")
			continue
		}
		seen[key] = true
		if p.FirstResponseMinutes < 1 || p.FirstResponseMinutes > 43200 {
			f[key+".firstResponseMinutes"] = c.say("Between 1 and 43 200 minutes.", "Mellom 1 og 43 200 minutter.")
		}
		if p.ResolutionMinutes < 1 || p.ResolutionMinutes > 129600 {
			f[key+".resolutionMinutes"] = c.say("Between 1 and 129 600 minutes.", "Mellom 1 og 129 600 minutter.")
		} else if p.ResolutionMinutes <= p.FirstResponseMinutes {
			f[key+".resolutionMinutes"] = c.say("Resolution must be later than the first response.", "Løsning må komme etter første svar.")
		}
	}
	if len(seen) != len(allPriorities) {
		f["items"] = c.say("Send each of low, normal, high and urgent once.", "Send hver av low, normal, high og urgent én gang.")
	}
	if len(f) > 0 {
		return nil, invalid(f)
	}
	for _, p := range in.Items {
		if _, err := c.db.Exec(`UPDATE sla_policies SET first_response_minutes=?,resolution_minutes=? WHERE priority=?`, p.FirstResponseMinutes, p.ResolutionMinutes, p.Priority); err != nil {
			return nil, err
		}
	}
	if err := c.audit("sla.update", "sla", 0, "policies replaced", ""); err != nil {
		return nil, err
	}
	return listPolicies(c)
}
