package main

import (
	"strconv"
	"strings"
	"time"
)

// The dashboard answers one tile per request (plan section 6), so a tile that fails leaves the
// others drawn. Every count goes through visibleTickets and slaWhere, the conditions of the
// ticket list, and every item carries `query`: the list parameters that open exactly those
// tickets, so the number on the tile equals the total of the list it links to.

// dashScope is the scope of a request: the person's own tickets, the tickets of the queues the
// person belongs to, or every ticket the person may see.
type dashScope struct {
	name  string
	cond  string
	args  []any
	query string // list parameters that restrict a list to the scope
}

func (c *Ctx) dashScope() (dashScope, error) {
	switch v := c.Param("scope"); v {
	case "", "me":
		return dashScope{name: "me", cond: `t.assignee_id=?`, args: []any{c.User.ID}, query: "assignee=me"}, nil
	case "queues":
		rows, err := c.DB.Query(`SELECT queue_id FROM queue_members WHERE user_id=? ORDER BY queue_id`, c.User.ID)
		if err != nil {
			return dashScope{}, err
		}
		defer rows.Close()
		var ids []string
		for rows.Next() {
			var id int64
			if err = rows.Scan(&id); err != nil {
				return dashScope{}, err
			}
			ids = append(ids, strconv.FormatInt(id, 10))
		}
		if len(ids) == 0 {
			return dashScope{name: "queues", cond: `0=1`, query: "queue=0"}, rows.Err()
		}
		list := strings.Join(ids, ",")
		return dashScope{name: "queues", cond: `t.queue_id IN (` + list + `)`, query: "queue=" + list}, rows.Err()
	case "all":
		return dashScope{name: "all", cond: `1=1`}, nil
	default:
		return dashScope{}, c.Invalid("scope", "Scope must be me, queues or all.", "Omfang må være me, queues eller all.")
	}
}

// where is the condition of the visible tickets in scope, over the alias t.
func (c *Ctx) scoped(s dashScope) string { return c.visibleTickets() + ` AND ` + s.cond }

// link joins list parameters with the scope's. A link that names one queue leaves the scope's
// queue list out; the person's own scope stays.
func (s dashScope) link(extra string, oneQueue bool) string {
	parts := []string{}
	if extra != "" {
		parts = append(parts, extra)
	}
	if s.query != "" && !(oneQueue && s.name == "queues") {
		parts = append(parts, s.query)
	}
	return strings.Join(parts, "&")
}

type CountTile struct {
	Count int    `json:"count"`
	Query string `json:"query"`
}

type CountsTile struct {
	NeedsReply  CountTile `json:"needsReply"`
	AtRisk      CountTile `json:"atRisk"`
	Breached    CountTile `json:"breached"`
	Unassigned  CountTile `json:"unassigned"`
	SolvedToday CountTile `json:"solvedToday"`
}

type ComplianceTile struct {
	Percent  float64 `json:"percent"`
	Answered int     `json:"answered"`
	InTime   int     `json:"inTime"`
	Target   int     `json:"target"`
	Days     int     `json:"days"`
}

type CsatTile struct {
	GoodPercent  float64 `json:"goodPercent"`
	Ratings      int     `json:"ratings"`
	Requests     int     `json:"requests"`
	ResponseRate float64 `json:"responseRate"`
	Days         int     `json:"days"`
}

type FlowDay struct {
	Day     string `json:"day"`
	Created int    `json:"created"`
	Solved  int    `json:"solved"`
	Backlog int    `json:"backlog"`
}

type FlowTile struct {
	Days []FlowDay `json:"days"`
}

type QueuePriorities struct {
	ID    int64  `json:"id"`
	Name  string `json:"name"`
	Low   int    `json:"low"`
	Norm  int    `json:"normal"`
	High  int    `json:"high"`
	Urg   int    `json:"urgent"`
	Query string `json:"query"`
}

type SlaSegment struct {
	State string `json:"state"`
	Count int    `json:"count"`
	Query string `json:"query"`
}

type QueueAge struct {
	ID      int64  `json:"id"`
	Name    string `json:"name"`
	Buckets []int  `json:"buckets"` // under 1 day, 1-3, 3-7, over 7
	Query   string `json:"query"`
}

type DueItem struct {
	ID       int64  `json:"id"`
	Subject  string `json:"subject"`
	Queue    string `json:"queue"`
	DueAt    moment `json:"dueAt"`
	Breached bool   `json:"breached"`
}

type BadRating struct {
	ID       int64  `json:"id"`
	Subject  string `json:"subject"`
	Customer string `json:"customer"`
	Score    int    `json:"score"`
	Comment  string `json:"comment"`
}

type AgentRow struct {
	ID           int64  `json:"id"`
	Name         string `json:"name"`
	Open         int    `json:"open"`
	Capacity     int    `json:"capacity"`
	Availability string `json:"availability"`
	Query        string `json:"query"`
}

type MrrTile struct {
	MrrMinor      int64  `json:"mrrMinor"`
	Currency      string `json:"currency"`
	Organisations int    `json:"organisations"`
	Query         string `json:"query"`
}

var dashboardTiles = []string{"counts", "compliance", "csat", "flow", "byQueue", "slaStates", "backlogAge", "dueNext", "badRatings", "agentLoad", "mrrAtRisk"}

// dashboardTile answers GET /api/dashboard/{tile}?scope=&days=.
func (s *Server) dashboardTile(c *Ctx) (any, error) {
	tile := c.R.PathValue("tile")
	if !contains(dashboardTiles, tile) {
		return nil, c.NotFound()
	}
	days := 30
	if v := c.Param("days"); v != "" {
		n, err := strconv.Atoi(v)
		if err != nil || n < 7 || n > 90 {
			return nil, c.Invalid("days", "Days must be a number from 7 to 90.", "Dager må være et tall fra 7 til 90.")
		}
		days = n
	}
	sc, err := c.dashScope()
	if err != nil {
		return nil, err
	}
	if s.demo && c.Param("fail") == "1" { // the demo's way to show one tile failing
		return nil, c.Fail(500, "demoFailure", "This tile was made to fail.", "Denne flisen er laget for å feile.")
	}
	switch tile {
	case "counts":
		return tileCounts(c, sc)
	case "compliance":
		return tileCompliance(c, sc, days)
	case "csat":
		return tileCsat(c, sc, days)
	case "flow":
		return tileFlow(c, sc, days)
	case "byQueue":
		return tileByQueue(c, sc)
	case "slaStates":
		return tileSlaStates(c, sc)
	case "backlogAge":
		return tileBacklogAge(c, sc)
	case "dueNext":
		return tileDueNext(c, sc)
	case "badRatings":
		return tileBadRatings(c, sc)
	case "agentLoad":
		return tileAgentLoad(c, sc)
	}
	return tileMrr(c, sc)
}

// startOfDay is the first moment of the Oslo calendar day of now.
func startOfDay(now time.Time) time.Time {
	l := now.In(osloZone)
	return time.Date(l.Year(), l.Month(), l.Day(), 0, 0, 0, 0, osloZone)
}

// solvedTodayWhere is the list's `when=solvedToday`.
func solvedTodayWhere(now time.Time) (string, []any) {
	return `(t.resolved_at IS NOT NULL AND t.resolved_at>=?)`, []any{stamp(startOfDay(now))}
}

func tileCounts(c *Ctx, sc dashScope) (any, error) {
	where := c.scoped(sc)
	n := func(cond string, args ...any) (int, error) {
		var v int
		err := c.DB.QueryRow(`SELECT COUNT(*) FROM tickets t WHERE `+where+` AND `+cond, append(append([]any{}, sc.args...), args...)...).Scan(&v)
		return v, err
	}
	var out CountsTile
	var err error
	needs := activeSQL + ` AND (t.status='new' OR t.last_customer_message_at>t.last_agent_message_at)`
	if out.NeedsReply.Count, err = n(needs); err != nil {
		return nil, err
	}
	out.NeedsReply.Query = sc.link("status=new,open,pending&awaiting=agent", false)
	cond, args, _ := slaWhere("atRisk", c.Now())
	if out.AtRisk.Count, err = n(cond, args...); err != nil {
		return nil, err
	}
	out.AtRisk.Query = sc.link("sla=atRisk", false)
	cond, args, _ = slaWhere("breached", c.Now())
	if out.Breached.Count, err = n(cond, args...); err != nil {
		return nil, err
	}
	out.Breached.Query = sc.link("sla=breached", false)
	if sc.name != "me" { // the tickets of a person are assigned: the tile is not shown for scope me
		if out.Unassigned.Count, err = n(activeSQL + ` AND t.assignee_id IS NULL`); err != nil {
			return nil, err
		}
		out.Unassigned.Query = sc.link("status=new,open,pending&assignee=none", false)
	}
	cond, args = solvedTodayWhere(c.Now())
	if out.SolvedToday.Count, err = n(cond, args...); err != nil {
		return nil, err
	}
	out.SolvedToday.Query = sc.link("when=solvedToday", false)
	return out, nil
}

func windowStart(c *Ctx, days int) string {
	return stamp(c.Now().AddDate(0, 0, -days))
}

func tileCompliance(c *Ctx, sc dashScope, days int) (any, error) {
	out := ComplianceTile{Target: 90, Days: days}
	err := c.DB.QueryRow(`SELECT COUNT(first_responded_at), COALESCE(SUM(first_responded_at<=first_response_due),0) FROM tickets t WHERE created_at>=? AND `+c.scoped(sc),
		append([]any{windowStart(c, days)}, sc.args...)...).Scan(&out.Answered, &out.InTime)
	if err != nil {
		return nil, err
	}
	if out.Answered > 0 {
		out.Percent = float64(out.InTime) * 100 / float64(out.Answered)
	}
	return out, nil
}

// csatOf is the one function behind the CSAT tile: the share of ratings that are 4 or 5,
// with the response rate (ratings over requests).
func csatOf(c *Ctx, sc dashScope, days int) (CsatTile, error) {
	out := CsatTile{Days: days}
	var good int
	err := c.DB.QueryRow(`SELECT COUNT(csat), COALESCE(SUM(csat>=4),0), COUNT(CASE WHEN csat IS NOT NULL OR csat_requested_at<>'' THEN 1 END)
	  FROM tickets t WHERE created_at>=? AND `+c.scoped(sc), append([]any{windowStart(c, days)}, sc.args...)...).Scan(&out.Ratings, &good, &out.Requests)
	if err != nil {
		return out, err
	}
	if out.Ratings > 0 {
		out.GoodPercent = float64(good) * 100 / float64(out.Ratings)
	}
	if out.Requests > 0 {
		out.ResponseRate = float64(out.Ratings) * 100 / float64(out.Requests)
	}
	return out, nil
}

func tileCsat(c *Ctx, sc dashScope, days int) (any, error) { return csatOf(c, sc, days) }

func tileFlow(c *Ctx, sc dashScope, days int) (any, error) {
	now := c.Now()
	start := now.AddDate(0, 0, -(days - 1)).Format("2006-01-02")
	out := FlowTile{Days: make([]FlowDay, days)}
	index := map[string]int{}
	for i := range out.Days {
		day := now.AddDate(0, 0, -(days-1)+i).Format("2006-01-02")
		out.Days[i].Day = day
		index[day] = i
	}
	where := c.scoped(sc)
	fill := func(column string, set func(*FlowDay, int)) error {
		rows, err := c.DB.Query(`SELECT substr(`+column+`,1,10),COUNT(*) FROM tickets t WHERE `+column+` IS NOT NULL AND substr(`+column+`,1,10)>=? AND `+where+` GROUP BY 1`, append([]any{start}, sc.args...)...)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var day string
			var n int
			if err = rows.Scan(&day, &n); err != nil {
				return err
			}
			if i, ok := index[day]; ok {
				set(&out.Days[i], n)
			}
		}
		return rows.Err()
	}
	if err := fill("created_at", func(d *FlowDay, n int) { d.Created = n }); err != nil {
		return nil, err
	}
	if err := fill("resolved_at", func(d *FlowDay, n int) { d.Solved = n }); err != nil {
		return nil, err
	}
	// The backlog line: tickets created and not yet solved at the end of each day.
	var base int
	if err := c.DB.QueryRow(`SELECT COUNT(*) FROM tickets t WHERE substr(created_at,1,10)<? AND (resolved_at IS NULL OR substr(resolved_at,1,10)>=?) AND `+where,
		append([]any{start, start}, sc.args...)...).Scan(&base); err != nil {
		return nil, err
	}
	for i := range out.Days {
		base += out.Days[i].Created - out.Days[i].Solved
		if base < 0 {
			base = 0
		}
		out.Days[i].Backlog = base
	}
	return out, nil
}

// queueRows runs a per-queue query over the queues the person may see.
func tileByQueue(c *Ctx, sc dashScope) (any, error) {
	rows, err := c.DB.Query(`SELECT q.id,q.name,
	  COUNT(CASE WHEN t.priority='low' THEN 1 END),COUNT(CASE WHEN t.priority='normal' THEN 1 END),
	  COUNT(CASE WHEN t.priority='high' THEN 1 END),COUNT(CASE WHEN t.priority='urgent' THEN 1 END)
	  FROM queues q JOIN tickets t ON t.queue_id=q.id AND `+activeSQL+` AND `+sc.cond+` WHERE `+c.visibleQueues()+` GROUP BY q.id ORDER BY q.id`, sc.args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []QueuePriorities{}
	for rows.Next() {
		var q QueuePriorities
		if err = rows.Scan(&q.ID, &q.Name, &q.Low, &q.Norm, &q.High, &q.Urg); err != nil {
			return nil, err
		}
		q.Query = sc.link("status=new,open,pending&queue="+strconv.FormatInt(q.ID, 10), true)
		out = append(out, q)
	}
	return map[string]any{"queues": out}, rows.Err()
}

func tileSlaStates(c *Ctx, sc dashScope) (any, error) {
	out := []SlaSegment{}
	for _, state := range []string{"breached", "atRisk", "paused", "ok"} {
		cond, args, _ := slaWhere(state, c.Now())
		var n int
		if err := c.DB.QueryRow(`SELECT COUNT(*) FROM tickets t WHERE `+c.scoped(sc)+` AND `+cond, append(append([]any{}, sc.args...), args...)...).Scan(&n); err != nil {
			return nil, err
		}
		out = append(out, SlaSegment{State: state, Count: n, Query: sc.link("sla="+state, false)})
	}
	return map[string]any{"segments": out}, nil
}
