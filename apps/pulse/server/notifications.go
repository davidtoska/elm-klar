package main

import (
	"time"
)

// What the shell needs about pages: pagedFor in the session answer, and the incident figures of the
// overview. The notifications themselves (plan 6.1) are kept and served by klar-go, and each place that
// has something to tell sends a code and its values with klar.Notify; the client words them (Copy.Notices).

type pagedOut struct {
	Number   int64  `json:"number"`
	Title    string `json:"title"`
	Severity string `json:"severity"`
	Level    int    `json:"level"`
	Channel  string `json:"channel"`
	SentAt   int64  `json:"sentAt"`
	Revision int64  `json:"revision"`
}

// pagedFor lists the pages of a person on incidents that still wait for somebody to answer.
func pagedFor(db DB, userID int64) ([]pagedOut, error) {
	rows, err := db.Query(`SELECT i.number,i.title,i.severity,p.level,p.channel,p.sent_at,`+incidentRevision+` FROM pages p JOIN incidents i ON i.id=p.incident_id
WHERE p.user_id=? AND p.acked_at IS NULL AND i.status='triggered' ORDER BY p.sent_at DESC, p.id DESC`, userID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []pagedOut{}
	for rows.Next() {
		var p pagedOut
		var at string
		if err = rows.Scan(&p.Number, &p.Title, &p.Severity, &p.Level, &p.Channel, &at, &p.Revision); err != nil {
			return nil, err
		}
		p.SentAt = stampMillis(at)
		out = append(out, p)
	}
	return out, rows.Err()
}

// firingCount is the number of (rule, service) pairs firing now.
func firingCount(db DB) (int, error) {
	var n int
	err := db.QueryRow(`SELECT COUNT(*) FROM alert_states WHERE state='firing'`).Scan(&n)
	return n, err
}

// incidentTile is the incidents tile: open incidents by severity.
func incidentTile(db DB) (map[string]any, error) {
	rows, err := db.Query(`SELECT severity,COUNT(*) FROM incidents WHERE status<>'resolved' AND merged_into_id IS NULL GROUP BY severity`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	by := map[string]int{"sev1": 0, "sev2": 0, "sev3": 0, "sev4": 0}
	total := 0
	for rows.Next() {
		var sev string
		var n int
		if err = rows.Scan(&sev, &n); err != nil {
			return nil, err
		}
		by[sev] = n
		total += n
	}
	return map[string]any{"name": "incidents", "value": total, "bySeverity": by}, rows.Err()
}

// getOverviewIncidents is GET /overview/incidents: the open incidents, worst first.
func (s *Server) getOverviewIncidents(c *Ctx) (any, error) {
	rows, err := c.DB.Query(`SELECT ` + incidentColumns + ` FROM ` + incidentFrom + ` WHERE i.status<>'resolved' AND i.merged_into_id IS NULL ORDER BY i.severity, i.opened_at DESC, i.id DESC LIMIT 20`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []incidentOut{}
	for rows.Next() {
		o, err := scanIncident(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, o)
	}
	return out, rows.Err()
}

// getOverviewMe is GET /overview/me: the "For you" row, what waits for this person. The unread count and
// the newest notice tell the shell, which polls this, when to ask for the inbox again.
func (s *Server) getOverviewMe(c *Ctx) (any, error) {
	paged, err := pagedFor(c.DB, c.User.ID)
	if err != nil {
		return nil, err
	}
	rows, err := c.DB.Query(`SELECT `+incidentColumns+` FROM `+incidentFrom+` WHERE i.status<>'resolved' AND i.merged_into_id IS NULL AND (i.commander_id=? OR i.acked_by=?) ORDER BY i.severity, i.opened_at DESC LIMIT 10`, c.User.ID, c.User.ID)
	if err != nil {
		return nil, err
	}
	mine := []incidentOut{}
	for rows.Next() {
		o, err := scanIncident(rows)
		if err != nil {
			rows.Close()
			return nil, err
		}
		mine = append(mine, o)
	}
	rows.Close()
	unread, newest, err := c.Unread()
	if err != nil {
		return nil, err
	}
	now := c.Now().UTC().Truncate(time.Minute)
	// One look ahead of 30 days: the spans that cover now are "on call now" (with their true end), the first
	// that starts later is the next shift, null when there is none.
	ahead, err := c.mineSpans(now, now.Add(30*24*time.Hour))
	if err != nil {
		return nil, err
	}
	onCall := []mineItem{}
	var next *mineItem
	for i := range ahead {
		switch {
		case ahead[i].StartsAt <= millis(now):
			onCall = append(onCall, ahead[i])
		case next == nil:
			next = &ahead[i]
		}
	}
	reviews, items, err := c.postmortemsForMe()
	if err != nil {
		return nil, err
	}
	return map[string]any{"pages": paged, "incidents": mine, "unreadNotifications": unread, "newestNotification": newest, "onCallNow": onCall, "nextShift": next, "reviews": reviews, "actionItems": items}, nil
}
