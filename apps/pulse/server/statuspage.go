package main

import (
	"database/sql"
	"math"
	"sort"
	"strconv"
	"time"
)

// The status page, read side (plan 5.6). A component's state is derived: the worst impact of the open
// incident posts on it, else "maintenance" while a maintenance post is in progress, else operational.
// The 90-day row is computed on read from posts: a cell is 0 (nothing), 1 (degraded), 2 (partial) or 3
// (major); only partial and major minutes count as downtime for the uptime percentage.

const statusDays = 90

var impactRank = map[string]int{"none": 0, "degraded": 1, "partial": 2, "major": 3}
var rankStatus = []string{"operational", "degraded", "partial", "major"}

type componentOut struct {
	ID            int64   `json:"id"`
	Group         string  `json:"group"`
	Name          string  `json:"name"`
	Description   string  `json:"description"`
	Status        string  `json:"status"`
	UptimePercent float64 `json:"uptimePercent"`
	Days          []int   `json:"days"`
	// Services is filled for the editor only; the public answer never names a service.
	Services []serviceLink `json:"services,omitempty"`
}

type updateOut struct {
	At     int64   `json:"at"`
	State  string  `json:"state"`
	Body   string  `json:"body"`
	Author *string `json:"author,omitempty"`
}

type compRef struct {
	ID   int64  `json:"id"`
	Name string `json:"name"`
}

// postOut is a post as the public sees it; the internal list fills the two optional fields.
type postOut struct {
	ID             int64       `json:"id"`
	IncidentNumber *int64      `json:"incidentNumber,omitempty"`
	Kind           string      `json:"kind"`
	Title          string      `json:"title"`
	State          string      `json:"state"`
	Impact         string      `json:"impact"`
	StartsAt       int64       `json:"startsAt"`
	EndsAt         *int64      `json:"endsAt"`
	Components     []compRef   `json:"components"`
	Updates        []updateOut `json:"updates"`
}

type statusOut struct {
	Title      string         `json:"title"`
	Intro      string         `json:"intro"`
	Status     string         `json:"status"`
	Now        int64          `json:"now"`
	Version    int            `json:"version,omitempty"`
	Components []componentOut `json:"components"`
	Active     []postOut      `json:"active"`
	Scheduled  []postOut      `json:"scheduled"`
	Past       []postOut      `json:"past"`
}

// componentStates answers the derived state of every component with a post on it.
func componentStates(db DB, now time.Time) (map[int64]string, error) {
	rows, err := db.Query(`SELECT pc.component_id,p.kind,p.impact FROM status_post_components pc JOIN status_posts p ON p.id=pc.post_id
WHERE p.state IN('investigating','identified','monitoring','in_progress') AND p.starts_at<=?`, stamp(now))
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	worst, maint := map[int64]int{}, map[int64]bool{}
	for rows.Next() {
		var id int64
		var kind, impact string
		if err = rows.Scan(&id, &kind, &impact); err != nil {
			return nil, err
		}
		if kind == "maintenance" {
			maint[id] = true
		} else if impactRank[impact] > worst[id] {
			worst[id] = impactRank[impact]
		}
	}
	out := map[int64]string{}
	for id, r := range worst {
		out[id] = rankStatus[r]
	}
	for id := range maint {
		if worst[id] == 0 {
			out[id] = "maintenance"
		}
	}
	return out, rows.Err()
}

type dspan struct {
	from, to time.Time
	rank     int
}

// ninetyDays answers, per component, the 90 cells (oldest first, the last one is today in UTC) and the
// uptime percent with two decimals.
func ninetyDays(db DB, now time.Time) (map[int64][]int, map[int64]float64, error) {
	now = now.UTC()
	first := now.Truncate(24*time.Hour).AddDate(0, 0, -(statusDays - 1))
	rows, err := db.Query(`SELECT pc.component_id,p.impact,p.starts_at,COALESCE(p.ends_at,'') FROM status_post_components pc
JOIN status_posts p ON p.id=pc.post_id WHERE p.kind='incident' AND p.impact<>'none' AND p.starts_at<?`, stamp(now))
	if err != nil {
		return nil, nil, err
	}
	spans := map[int64][]dspan{}
	for rows.Next() {
		var id int64
		var impact, a, b string
		if err = rows.Scan(&id, &impact, &a, &b); err != nil {
			rows.Close()
			return nil, nil, err
		}
		s := dspan{from: parseStamp(a), to: now, rank: impactRank[impact]}
		if b != "" && parseStamp(b).Before(now) {
			s.to = parseStamp(b)
		}
		spans[id] = append(spans[id], s)
	}
	rows.Close()
	ids, err := componentIDs(db)
	if err != nil {
		return nil, nil, err
	}
	cells, uptime := map[int64][]int{}, map[int64]float64{}
	for _, id := range ids {
		row, down := make([]int, statusDays), 0.0
		for d := 0; d < statusDays; d++ {
			ds := first.AddDate(0, 0, d)
			de := ds.AddDate(0, 0, 1)
			var hit []dspan
			for _, s := range spans[id] {
				a, b := laterOf(s.from, ds), earlierOf(s.to, de)
				if b.After(a) {
					hit = append(hit, dspan{a, b, s.rank})
					if s.rank > row[d] {
						row[d] = s.rank
					}
				}
			}
			down += downMinutes(hit)
		}
		cells[id] = row
		uptime[id] = math.Round((1-down/float64(statusDays*1440))*10000) / 100
	}
	return cells, uptime, nil
}

// downMinutes is the length of the union of the partial and major spans, in minutes.
func downMinutes(spans []dspan) float64 {
	var down []dspan
	for _, s := range spans {
		if s.rank >= 2 {
			down = append(down, s)
		}
	}
	sort.Slice(down, func(i, j int) bool { return down[i].from.Before(down[j].from) })
	total := 0.0
	var end time.Time
	for _, s := range down {
		from := s.from
		if from.Before(end) {
			from = end
		}
		if s.to.After(from) {
			total += s.to.Sub(from).Minutes()
		}
		if s.to.After(end) {
			end = s.to
		}
	}
	return total
}

func laterOf(a, b time.Time) time.Time {
	if a.After(b) {
		return a
	}
	return b
}

func earlierOf(a, b time.Time) time.Time {
	if a.Before(b) {
		return a
	}
	return b
}

func componentIDs(db DB) ([]int64, error) {
	rows, err := db.Query(`SELECT id FROM status_components ORDER BY position,id`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var ids []int64
	for rows.Next() {
		var id int64
		if err = rows.Scan(&id); err != nil {
			return nil, err
		}
		ids = append(ids, id)
	}
	return ids, rows.Err()
}

// loadPosts reads posts with their components and updates. Internal posts carry the incident number
// and the author of each update; the public ones never do.
func loadPosts(db DB, where string, args []any, limit int, internal bool) ([]postOut, error) {
	rows, err := db.Query(`SELECT p.id,i.number,p.kind,p.title,p.state,p.impact,p.starts_at,COALESCE(p.ends_at,'') FROM status_posts p
LEFT JOIN incidents i ON i.id=p.incident_id WHERE `+where+` ORDER BY p.starts_at DESC,p.id DESC LIMIT `+strconv.Itoa(limit), args...)
	if err != nil {
		return nil, err
	}
	out := []postOut{}
	for rows.Next() {
		var p postOut
		var num sql.NullInt64
		var a, b string
		if err = rows.Scan(&p.ID, &num, &p.Kind, &p.Title, &p.State, &p.Impact, &a, &b); err != nil {
			rows.Close()
			return nil, err
		}
		p.StartsAt = stampMillis(a)
		if b != "" {
			e := stampMillis(b)
			p.EndsAt = &e
		}
		if internal && num.Valid {
			p.IncidentNumber = &num.Int64
		}
		out = append(out, p)
	}
	rows.Close()
	for i := range out {
		p := &out[i]
		p.Components, p.Updates = []compRef{}, []updateOut{}
		cr, err := db.Query(`SELECT c.id,c.name FROM status_post_components pc JOIN status_components c ON c.id=pc.component_id WHERE pc.post_id=? ORDER BY c.position,c.id`, p.ID)
		if err != nil {
			return nil, err
		}
		for cr.Next() {
			var r compRef
			if err = cr.Scan(&r.ID, &r.Name); err != nil {
				cr.Close()
				return nil, err
			}
			p.Components = append(p.Components, r)
		}
		cr.Close()
		ur, err := db.Query(`SELECT u.at,u.state,u.body_md,a.name FROM status_updates u JOIN users a ON a.id=u.author_id WHERE u.post_id=? ORDER BY u.at DESC,u.id DESC`, p.ID)
		if err != nil {
			return nil, err
		}
		for ur.Next() {
			var u updateOut
			var at, who string
			if err = ur.Scan(&at, &u.State, &u.Body, &who); err != nil {
				ur.Close()
				return nil, err
			}
			u.At = stampMillis(at)
			if internal {
				u.Author = &who
			}
			p.Updates = append(p.Updates, u)
		}
		ur.Close()
	}
	return out, nil
}

// statusSnapshot is the whole page: the public answer, and with internal the editor's version too.
func statusSnapshot(db DB, now time.Time, internal bool) (*statusOut, error) {
	out := &statusOut{Now: millis(now), Status: "operational"}
	if err := db.QueryRow(`SELECT title,intro_md,version FROM status_page WHERE id=1`).Scan(&out.Title, &out.Intro, &out.Version); err != nil && err != sql.ErrNoRows {
		return nil, err
	}
	if !internal {
		out.Version = 0
	}
	states, err := componentStates(db, now)
	if err != nil {
		return nil, err
	}
	cells, uptime, err := ninetyDays(db, now)
	if err != nil {
		return nil, err
	}
	rows, err := db.Query(`SELECT id,group_name,name,description FROM status_components ORDER BY position,id`)
	if err != nil {
		return nil, err
	}
	out.Components = []componentOut{}
	worst := 0
	for rows.Next() {
		var c componentOut
		if err = rows.Scan(&c.ID, &c.Group, &c.Name, &c.Description); err != nil {
			rows.Close()
			return nil, err
		}
		c.Status = states[c.ID]
		if c.Status == "" {
			c.Status = "operational"
		}
		c.Days, c.UptimePercent = cells[c.ID], uptime[c.ID]
		for r, name := range rankStatus {
			if name == c.Status && r > worst {
				worst = r
			}
		}
		out.Components = append(out.Components, c)
	}
	rows.Close()
	if internal {
		links, err := linkedServices(db)
		if err != nil {
			return nil, err
		}
		for i := range out.Components {
			out.Components[i].Services = links[out.Components[i].ID]
		}
	}
	out.Status = rankStatus[worst]
	if out.Status == "operational" {
		for _, c := range out.Components {
			if c.Status == "maintenance" {
				out.Status = "maintenance"
			}
		}
	}
	if out.Active, err = loadPosts(db, `p.state IN('investigating','identified','monitoring','in_progress')`, nil, 30, internal); err != nil {
		return nil, err
	}
	if out.Scheduled, err = loadPosts(db, `p.state='scheduled'`, nil, 30, internal); err != nil {
		return nil, err
	}
	out.Past, err = loadPosts(db, `p.state IN('resolved','completed') AND p.starts_at>=?`, []any{stamp(now.AddDate(0, 0, -14))}, 20, internal)
	return out, err
}

// publicStatus is GET /public/status: no session, only published content.
func (s *Server) publicStatus(c *Ctx) (any, error) {
	return statusSnapshot(c.DB, c.Now(), false)
}

// getStatusPage is GET /status-page.
func (s *Server) getStatusPage(c *Ctx) (any, error) {
	return statusSnapshot(c.DB, c.Now(), true)
}

// listStatusPosts is GET /status-posts?incident=<number>&open=1.
func (s *Server) listStatusPosts(c *Ctx) (any, error) {
	where, args := `1=1`, []any{}
	if v := c.Param("incident"); v != "" {
		n, err := strconv.ParseInt(v, 10, 64)
		if err != nil {
			return nil, c.Invalid("incident", "Use an incident number.", "Bruk et saksnummer.")
		}
		where += ` AND i.number=?`
		args = append(args, n)
	}
	if c.Param("open") == "1" {
		where += ` AND p.state NOT IN('resolved','completed')`
	}
	items, err := loadPosts(c.DB, where, args, 100, true)
	if err != nil {
		return nil, err
	}
	return map[string]any{"items": items}, nil
}
