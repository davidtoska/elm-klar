package main

import (
	"time"
)

type DayCount struct {
	Day     string `json:"day"`
	Created int    `json:"created"`
	Solved  int    `json:"solved"`
}

type QueueLoad struct {
	ID       int64  `json:"id"`
	Name     string `json:"name"`
	Open     int    `json:"open"`
	Breached int    `json:"breached"`
}

type AgentLoad struct {
	ID       int64  `json:"id"`
	Name     string `json:"name"`
	Open     int    `json:"open"`
	Breached int    `json:"breached"`
}

type Dashboard struct {
	Open                    int            `json:"open"`
	Unassigned              int            `json:"unassigned"`
	Breached                int            `json:"breached"`
	AtRisk                  int            `json:"atRisk"`
	ByStatus                map[string]int `json:"byStatus"`
	ByPriority              map[string]int `json:"byPriority"`
	Queues                  []QueueLoad    `json:"queues"`
	Agents                  []AgentLoad    `json:"agents"`
	Daily                   []DayCount     `json:"daily"`
	CsatAverage             float64        `json:"csatAverage"`
	CsatCount               int            `json:"csatCount"`
	CsatDistribution        []int          `json:"csatDistribution"`
	FirstResponseCompliance float64        `json:"firstResponseCompliance"`
	ResolutionCompliance    float64        `json:"resolutionCompliance"`
	Days                    int            `json:"days"`
}

// dashboard answers the backlog and SLA picture for the last 30 days (days=7..90).
func dashboard(c *Ctx) (any, error) {
	days := 30
	if v := c.query("days"); v != "" {
		n := 0
		for _, ch := range v {
			if ch < '0' || ch > '9' {
				return nil, oneInvalid("days", c.say("Days must be a number from 7 to 90.", "Dager må være et tall fra 7 til 90."))
			}
			n = n*10 + int(ch-'0')
			if n > 1000 {
				break
			}
		}
		if n < 7 || n > 90 {
			return nil, oneInvalid("days", c.say("Days must be a number from 7 to 90.", "Dager må være et tall fra 7 til 90."))
		}
		days = n
	}
	d := Dashboard{Days: days, ByStatus: map[string]int{}, ByPriority: map[string]int{}, Queues: []QueueLoad{}, Agents: []AgentLoad{}, CsatDistribution: make([]int, 5)}
	now := stamp(c.now)
	soon := stamp(c.now.Add(time.Hour))
	late := stamp(c.now.Add(2 * time.Hour))
	breached := `(t.status IN ('new','open','pending') AND ((t.first_responded_at IS NULL AND t.first_response_due<?) OR t.resolution_due<?))`

	rows, err := c.db.Query(`SELECT status,COUNT(*) FROM tickets GROUP BY status`)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var s string
		var n int
		if err = rows.Scan(&s, &n); err != nil {
			rows.Close()
			return nil, err
		}
		d.ByStatus[s] = n
		if activeStatuses[s] {
			d.Open += n
		}
	}
	rows.Close()
	rows, err = c.db.Query(`SELECT priority,COUNT(*) FROM tickets WHERE status IN ('new','open','pending') GROUP BY priority`)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var s string
		var n int
		if err = rows.Scan(&s, &n); err != nil {
			rows.Close()
			return nil, err
		}
		d.ByPriority[s] = n
	}
	rows.Close()
	if err = c.db.QueryRow(`SELECT COUNT(*) FROM tickets WHERE assignee_id IS NULL AND status IN ('new','open','pending')`).Scan(&d.Unassigned); err != nil {
		return nil, err
	}
	if err = c.db.QueryRow(`SELECT COUNT(*) FROM tickets t WHERE `+breached, now, now).Scan(&d.Breached); err != nil {
		return nil, err
	}
	if err = c.db.QueryRow(`SELECT COUNT(*) FROM tickets t WHERE t.status IN ('new','open','pending') AND NOT `+breached+` AND ((t.first_responded_at IS NULL AND t.first_response_due<?) OR t.resolution_due<?)`, now, now, soon, late).Scan(&d.AtRisk); err != nil {
		return nil, err
	}

	rows, err = c.db.Query(`SELECT q.id,q.name,
	  COUNT(CASE WHEN t.status IN ('new','open','pending') THEN 1 END),
	  COUNT(CASE WHEN `+breached+` THEN 1 END)
	  FROM queues q LEFT JOIN tickets t ON t.queue_id=q.id GROUP BY q.id ORDER BY q.id`, now, now)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var q QueueLoad
		if err = rows.Scan(&q.ID, &q.Name, &q.Open, &q.Breached); err != nil {
			rows.Close()
			return nil, err
		}
		d.Queues = append(d.Queues, q)
	}
	rows.Close()

	rows, err = c.db.Query(`SELECT u.id,u.name,
	  COUNT(CASE WHEN t.status IN ('new','open','pending') THEN 1 END),
	  COUNT(CASE WHEN `+breached+` THEN 1 END)
	  FROM users u JOIN tickets t ON t.assignee_id=u.id WHERE u.active=1 GROUP BY u.id
	  HAVING COUNT(CASE WHEN t.status IN ('new','open','pending') THEN 1 END)>0 ORDER BY 3 DESC, u.name LIMIT 30`, now, now)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var a AgentLoad
		if err = rows.Scan(&a.ID, &a.Name, &a.Open, &a.Breached); err != nil {
			rows.Close()
			return nil, err
		}
		d.Agents = append(d.Agents, a)
	}
	rows.Close()

	// Daily created and solved; days without tickets are filled with zero.
	start := c.now.AddDate(0, 0, -(days - 1)).Format("2006-01-02")
	index := map[string]int{}
	for i := 0; i < days; i++ {
		day := c.now.AddDate(0, 0, -(days-1)+i).Format("2006-01-02")
		index[day] = i
		d.Daily = append(d.Daily, DayCount{Day: day})
	}
	rows, err = c.db.Query(`SELECT substr(created_at,1,10),COUNT(*) FROM tickets WHERE substr(created_at,1,10)>=? GROUP BY 1`, start)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var day string
		var n int
		if err = rows.Scan(&day, &n); err != nil {
			rows.Close()
			return nil, err
		}
		if i, ok := index[day]; ok {
			d.Daily[i].Created = n
		}
	}
	rows.Close()
	rows, err = c.db.Query(`SELECT substr(resolved_at,1,10),COUNT(*) FROM tickets WHERE resolved_at IS NOT NULL AND substr(resolved_at,1,10)>=? GROUP BY 1`, start)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var day string
		var n int
		if err = rows.Scan(&day, &n); err != nil {
			rows.Close()
			return nil, err
		}
		if i, ok := index[day]; ok {
			d.Daily[i].Solved = n
		}
	}
	rows.Close()

	rows, err = c.db.Query(`SELECT csat,COUNT(*) FROM tickets WHERE csat IS NOT NULL AND created_at>=? GROUP BY csat`, start)
	if err != nil {
		return nil, err
	}
	sum := 0
	for rows.Next() {
		var score, n int
		if err = rows.Scan(&score, &n); err != nil {
			rows.Close()
			return nil, err
		}
		d.CsatDistribution[score-1] = n
		d.CsatCount += n
		sum += score * n
	}
	rows.Close()
	if d.CsatCount > 0 {
		d.CsatAverage = float64(sum) / float64(d.CsatCount)
	}

	var answered, answeredInTime, resolved, resolvedInTime int
	if err = c.db.QueryRow(`SELECT COUNT(first_responded_at), COALESCE(SUM(first_responded_at<=first_response_due),0),
	  COUNT(resolved_at), COALESCE(SUM(resolved_at<=resolution_due),0) FROM tickets WHERE created_at>=?`, start).Scan(&answered, &answeredInTime, &resolved, &resolvedInTime); err != nil {
		return nil, err
	}
	if answered > 0 {
		d.FirstResponseCompliance = float64(answeredInTime) * 100 / float64(answered)
	}
	if resolved > 0 {
		d.ResolutionCompliance = float64(resolvedInTime) * 100 / float64(resolved)
	}
	return d, nil
}
