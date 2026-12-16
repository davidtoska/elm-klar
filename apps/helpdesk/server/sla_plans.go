package main

// SLA plans (plan section 3): which plan applies to a ticket, and its targets. The
// arithmetic is in calendar.go; handlers do not use any of this before slice S8.

// Target is the three clocks' targets of one priority, in business minutes of the plan's
// calendar.
type Target struct {
	Priority             string `json:"priority"`
	FirstResponseMinutes int    `json:"firstResponseMinutes"`
	NextResponseMinutes  int    `json:"nextResponseMinutes"`
	ResolutionMinutes    int    `json:"resolutionMinutes"`
}

// SlaPlan is a plan with its targets, in priority order urgent, high, normal, low.
type SlaPlan struct {
	ID           int      `json:"id"`
	Name         string   `json:"name"`
	Position     int      `json:"position"`
	CalendarID   int      `json:"calendarId"`
	CalendarName string   `json:"calendarName"`
	MatchPlan    string   `json:"matchPlan"`
	MatchQueueID *int     `json:"matchQueueId"`
	Active       bool     `json:"active"`
	Version      int      `json:"version"`
	Targets      []Target `json:"targets"`
}

// slaPriorityOrder is the order targets are listed in.
var slaPriorityOrder = []string{"urgent", "high", "normal", "low"}

// loadSlaPlans reads every plan by position with its targets.
func loadSlaPlans(db DB) ([]SlaPlan, error) {
	rows, err := db.Query(`SELECT p.id, p.name, p.position, p.calendar_id, c.name, p.match_plan, p.match_queue_id, p.active, p.version
		FROM sla_plans p JOIN calendars c ON c.id = p.calendar_id ORDER BY p.position, p.id`)
	if err != nil {
		return nil, err
	}
	plans := []SlaPlan{}
	for rows.Next() {
		var p SlaPlan
		var active int
		if err = rows.Scan(&p.ID, &p.Name, &p.Position, &p.CalendarID, &p.CalendarName, &p.MatchPlan, &p.MatchQueueID, &active, &p.Version); err != nil {
			rows.Close()
			return nil, err
		}
		p.Active = active != 0
		p.Targets = []Target{}
		plans = append(plans, p)
	}
	if err = rows.Err(); err != nil {
		rows.Close()
		return nil, err
	}
	rows.Close()
	for i := range plans {
		trows, err := db.Query(`SELECT priority, first_response_minutes, next_response_minutes, resolution_minutes
			FROM sla_targets WHERE plan_id=? ORDER BY CASE priority WHEN 'urgent' THEN 0 WHEN 'high' THEN 1 WHEN 'normal' THEN 2 ELSE 3 END`, plans[i].ID)
		if err != nil {
			return nil, err
		}
		for trows.Next() {
			var t Target
			if err = trows.Scan(&t.Priority, &t.FirstResponseMinutes, &t.NextResponseMinutes, &t.ResolutionMinutes); err != nil {
				trows.Close()
				return nil, err
			}
			plans[i].Targets = append(plans[i].Targets, t)
		}
		if err = trows.Err(); err != nil {
			trows.Close()
			return nil, err
		}
		trows.Close()
	}
	return plans, nil
}

// choosePlan returns the first active plan, in the order given (by position), whose
// organisation-plan and queue matches are empty or equal to the ticket's. The last plan
// matches everything, so a seeded desk always finds one; nil only when none is active.
func choosePlan(plans []SlaPlan, orgPlan string, queueID int) *SlaPlan {
	for i := range plans {
		p := &plans[i]
		if !p.Active {
			continue
		}
		if p.MatchPlan != "" && p.MatchPlan != orgPlan {
			continue
		}
		if p.MatchQueueID != nil && *p.MatchQueueID != queueID {
			continue
		}
		return p
	}
	return nil
}

// targetFor is the plan's targets for a priority.
func (p *SlaPlan) targetFor(priority string) (Target, bool) {
	for _, t := range p.Targets {
		if t.Priority == priority {
			return t, true
		}
	}
	return Target{}, false
}

func listSlaPlans(c *Ctx) (any, error) {
	plans, err := loadSlaPlans(c.DB)
	if err != nil {
		return nil, err
	}
	return map[string]any{"items": plans}, nil
}
