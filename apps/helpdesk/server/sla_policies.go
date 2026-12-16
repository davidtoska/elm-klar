package main

// The old one-table SLA policies (slice S2c). The screen and these two routes stay until
// slice S36 replaces them with plans and business hours; the table is no longer read by
// tickets (slice S8): their due times come from sla_plans.

type Policy struct {
	Priority             string `json:"priority"`
	FirstResponseMinutes int    `json:"firstResponseMinutes"`
	ResolutionMinutes    int    `json:"resolutionMinutes"`
}

func listPolicies(c *Ctx) (any, error) {
	rows, err := c.DB.Query(`SELECT priority,first_response_minutes,resolution_minutes FROM sla_policies ORDER BY resolution_minutes DESC`)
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

// savePolicies replaces the four policies.
func savePolicies(c *Ctx) (any, error) {
	var in struct {
		Items []Policy `json:"items"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	f := c.Fields()
	seen := map[string]bool{}
	for _, p := range in.Items {
		key := p.Priority
		if !contains(allPriorities, p.Priority) || seen[key] {
			f.Add("items", "Send each of low, normal, high and urgent once.", "Send hver av low, normal, high og urgent én gang.")
			continue
		}
		seen[key] = true
		if p.FirstResponseMinutes < 1 || p.FirstResponseMinutes > 43200 {
			f.Add(key+".firstResponseMinutes", "Between 1 and 43 200 minutes.", "Mellom 1 og 43 200 minutter.")
		}
		if p.ResolutionMinutes < 1 || p.ResolutionMinutes > 129600 {
			f.Add(key+".resolutionMinutes", "Between 1 and 129 600 minutes.", "Mellom 1 og 129 600 minutter.")
		} else if p.ResolutionMinutes <= p.FirstResponseMinutes {
			f.Add(key+".resolutionMinutes", "Resolution must be later than the first response.", "Løsning må komme etter første svar.")
		}
	}
	if len(seen) != len(allPriorities) {
		f.Add("items", "Send each of low, normal, high and urgent once.", "Send hver av low, normal, high og urgent én gang.")
	}
	if err := f.Err(); err != nil {
		return nil, err
	}
	for _, p := range in.Items {
		if _, err := c.DB.Exec(`UPDATE sla_policies SET first_response_minutes=?,resolution_minutes=? WHERE priority=?`, p.FirstResponseMinutes, p.ResolutionMinutes, p.Priority); err != nil {
			return nil, err
		}
	}
	if err := c.Audit("sla.update", "sla", 0, "policies replaced", nil); err != nil {
		return nil, err
	}
	return listPolicies(c)
}
