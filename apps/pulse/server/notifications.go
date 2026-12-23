package main

import (
	"database/sql"
	"errors"
	"strconv"
	"time"
)

// Notifications (plan 6.1) and what the shell needs about pages: pagedFor in the session answer, and
// the incident figures of the overview.

type notificationOut struct {
	ID       int64  `json:"id"`
	Kind     string `json:"kind"`
	Title    string `json:"title"`
	Body     string `json:"body"`
	Entity   string `json:"entity"`
	EntityID string `json:"entityId"`
	At       int64  `json:"at"`
	Read     bool   `json:"read"`
}

// listNotifications is GET /notifications: the person's own, newest first, dismissed ones left out.
func (s *Server) listNotifications(c *Ctx) (any, error) {
	rows, err := c.DB.Query(`SELECT id,kind,title,body,entity,entity_id,at,read_at IS NOT NULL FROM notifications WHERE user_id=? AND dismissed_at IS NULL ORDER BY at DESC, id DESC LIMIT 100`, c.User.ID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []notificationOut{}
	unread := 0
	for rows.Next() {
		var n notificationOut
		var at string
		if err = rows.Scan(&n.ID, &n.Kind, &n.Title, &n.Body, &n.Entity, &n.EntityID, &at, &n.Read); err != nil {
			return nil, err
		}
		n.At = stampMillis(at)
		if !n.Read {
			unread++
		}
		out = append(out, n)
	}
	return map[string]any{"items": out, "unread": unread}, rows.Err()
}

// readNotifications is POST /notifications/read: all of the person's, or the ids given.
func (s *Server) readNotifications(c *Ctx) (any, error) {
	var in struct {
		IDs []int64 `json:"ids"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	at := stamp(c.Now())
	if len(in.IDs) == 0 {
		if _, err := c.DB.Exec(`UPDATE notifications SET read_at=? WHERE user_id=? AND read_at IS NULL`, at, c.User.ID); err != nil {
			return nil, err
		}
	}
	for _, id := range in.IDs {
		if _, err := c.DB.Exec(`UPDATE notifications SET read_at=? WHERE id=? AND user_id=? AND read_at IS NULL`, at, id, c.User.ID); err != nil {
			return nil, err
		}
	}
	return map[string]any{"ok": true}, nil
}

// dismissNotification is POST /notifications/:id/dismiss. Somebody else's row is a 404.
func (s *Server) dismissNotification(c *Ctx) (any, error) {
	id, err := strconv.ParseInt(c.R.PathValue("id"), 10, 64)
	if err != nil {
		return nil, c.NotFound()
	}
	res, err := c.DB.Exec(`UPDATE notifications SET dismissed_at=?,read_at=COALESCE(read_at,?) WHERE id=? AND user_id=?`, stamp(c.Now()), stamp(c.Now()), id, c.User.ID)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return nil, c.NotFound()
	}
	return map[string]any{"ok": true}, nil
}

type pagedOut struct {
	Number   int64  `json:"number"`
	Title    string `json:"title"`
	Severity string `json:"severity"`
	Level    int    `json:"level"`
	Channel  string `json:"channel"`
	SentAt   int64  `json:"sentAt"`
}

// pagedFor lists the pages of a person on incidents that still wait for somebody to answer.
func pagedFor(db DB, userID int64) ([]pagedOut, error) {
	rows, err := db.Query(`SELECT i.number,i.title,i.severity,p.level,p.channel,p.sent_at FROM pages p JOIN incidents i ON i.id=p.incident_id
WHERE p.user_id=? AND p.acked_at IS NULL AND i.status='triggered' ORDER BY p.sent_at DESC, p.id DESC`, userID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []pagedOut{}
	for rows.Next() {
		var p pagedOut
		var at string
		if err = rows.Scan(&p.Number, &p.Title, &p.Severity, &p.Level, &p.Channel, &at); err != nil {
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

// getOverviewMe is GET /overview/me: the "For you" row, what waits for this person.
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
	var unread int
	if err = c.DB.QueryRow(`SELECT COUNT(*) FROM notifications WHERE user_id=? AND read_at IS NULL AND dismissed_at IS NULL`, c.User.ID).Scan(&unread); err != nil && !errors.Is(err, sql.ErrNoRows) {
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
	return map[string]any{"pages": paged, "incidents": mine, "unreadNotifications": unread, "onCallNow": onCall, "nextShift": next, "reviews": reviews, "actionItems": items}, nil
}
