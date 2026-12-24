package main

import (
	"sort"
	"strconv"
	"time"
)

// The CSAT report and the agents report (screens 25 and 26), and csatOf: the one definition
// of customer satisfaction. The dashboard tile, both reports and the organisation page call
// it, so two screens about the same tickets cannot disagree.

const csatGood = 4 // a rating of 4 or 5 is a good one

// CsatScore is the share of ratings that are good, with how many were asked and answered.
type CsatScore struct {
	GoodPercent  float64 `json:"goodPercent"`
	Ratings      int     `json:"ratings"`
	Requests     int     `json:"requests"`
	ResponseRate float64 `json:"responseRate"`
}

// csatColumns are the three sums a score is made of, over the alias t.
const csatColumns = `COUNT(t.csat),COALESCE(SUM(t.csat>=4),0),COUNT(CASE WHEN t.csat IS NOT NULL OR t.csat_requested_at<>'' THEN 1 END)`

func csatScore(ratings, good, requests int) CsatScore {
	return CsatScore{GoodPercent: percentOf(good, ratings), Ratings: ratings, Requests: requests, ResponseRate: percentOf(ratings, requests)}
}

// csatOf is the score of the tickets that meet cond, a condition over the alias t.
func csatOf(c *Ctx, cond string, args ...any) (CsatScore, error) {
	var ratings, good, requests int
	err := c.DB.QueryRow(`SELECT `+csatColumns+` FROM tickets t WHERE `+cond, args...).Scan(&ratings, &good, &requests)
	return csatScore(ratings, good, requests), err
}

// lastDays is the period a report shows for the last n days, today included: the dashboard
// uses it for CSAT so its number is the report's.
func lastDays(now time.Time, days int) (from, to time.Time) {
	today, _ := time.Parse("2006-01-02", now.In(osloZone).Format("2006-01-02"))
	return today.AddDate(0, 0, 1-days), today.AddDate(0, 0, 1)
}

type CsatBucket struct {
	Key     string  `json:"key"`
	Ratings int     `json:"ratings"`
	Percent float64 `json:"goodPercent"`
}

type CsatComment struct {
	ID       int64  `json:"id"`
	Subject  string `json:"subject"`
	Customer string `json:"customer"`
	Score    int    `json:"score"`
	Comment  string `json:"comment"`
	At       moment `json:"at"`
}

type CsatReport struct {
	From        string `json:"from"`
	To          string `json:"to"`
	Granularity string `json:"granularity"`
	CsatScore
	Scores   []int         `json:"scores"` // how many gave 1, 2, 3, 4 and 5
	Buckets  []CsatBucket  `json:"buckets"`
	Comments []CsatComment `json:"comments"`
	Bad      int           `json:"bad"`
	BadQuery string        `json:"badQuery"`
}

func csatReport(c *Ctx) (any, error) {
	r, err := c.reportRange()
	if err != nil {
		return nil, err
	}
	out := CsatReport{From: r.From, To: r.To, Granularity: "day", Scores: make([]int, 5), Buckets: []CsatBucket{}, Comments: []CsatComment{}, BadQuery: r.link("rating=bad")}
	if r.Monthly {
		out.Granularity = "month"
	}
	if out.CsatScore, err = csatOf(c, r.cond, r.args...); err != nil {
		return nil, err
	}
	rows, err := c.DB.Query(`SELECT substr(t.created_at,1,`+r.keyLength()+`),t.csat,COUNT(*) FROM tickets t WHERE t.csat IS NOT NULL AND `+r.cond+` GROUP BY 1,2`, r.args...)
	if err != nil {
		return nil, err
	}
	total, good := map[string]int{}, map[string]int{}
	for rows.Next() {
		var key string
		var score, n int
		if err = rows.Scan(&key, &score, &n); err != nil {
			rows.Close()
			return nil, err
		}
		if score >= 1 && score <= 5 {
			out.Scores[score-1] += n
		}
		total[key] += n
		if score >= csatGood {
			good[key] += n
		}
	}
	rows.Close()
	if err = rows.Err(); err != nil {
		return nil, err
	}
	out.Bad = out.Scores[0] + out.Scores[1]
	for _, key := range r.bucketKeys() {
		out.Buckets = append(out.Buckets, CsatBucket{Key: key, Ratings: total[key], Percent: percentOf(good[key], total[key])})
	}
	list, err := c.DB.Query(`SELECT t.id,t.subject,cu.name,t.csat,t.csat_comment,t.csat_at FROM tickets t INDEXED BY tickets_commented JOIN customers cu ON cu.id=t.customer_id
	  WHERE t.csat IS NOT NULL AND t.csat_comment<>'' AND `+r.cond+` ORDER BY t.csat_at DESC,t.id DESC LIMIT 100`, r.args...)
	if err != nil {
		return nil, err
	}
	defer list.Close()
	for list.Next() {
		var m CsatComment
		if err = list.Scan(&m.ID, &m.Subject, &m.Customer, &m.Score, &m.Comment, &m.At); err != nil {
			return nil, err
		}
		out.Comments = append(out.Comments, m)
	}
	return out, list.Err()
}

// ---- agents ----

// AgentResult is one agent's tickets of the period. A share is over the agent's solved tickets;
// MedianFirstResponse is in business minutes of each ticket's own SLA calendar, null when
// the agent answered none.
type AgentResult struct {
	ID                  int64     `json:"id"`
	Name                string    `json:"name"`
	Tickets             int       `json:"tickets"`
	Solved              int       `json:"solved"`
	MedianFirstResponse *int      `json:"medianFirstResponseMinutes"`
	OneTouchPercent     float64   `json:"oneTouchPercent"`
	ReopenPercent       float64   `json:"reopenPercent"`
	Csat                CsatScore `json:"csat"`
	Proposals           int       `json:"proposals"` // decided by the agent in the period
	ProposalsAccepted   int       `json:"proposalsAccepted"`
	Query               string    `json:"query"`
	SolvedQuery         string    `json:"solvedQuery"`
	oneTouch, reopened  int
	responses           []int
}

func agentsReport(c *Ctx) (any, error) {
	r, err := c.reportRange()
	if err != nil {
		return nil, err
	}
	env, err := loadSlaEnv(c.DB)
	if err != nil {
		return nil, err
	}
	agents := map[int64]*AgentResult{}
	rows, err := c.DB.Query(`SELECT n.*,u.name FROM (SELECT t.assignee_id,COUNT(*),
	  COUNT(CASE WHEN t.status IN ('solved','closed') THEN 1 END),
	  COUNT(CASE WHEN t.status IN ('solved','closed') AND t.reopen_count>0 THEN 1 END),
	  COUNT(CASE WHEN t.status IN ('solved','closed') AND t.reopen_count=0 AND t.id IN (
	    SELECT m.ticket_id FROM messages m WHERE m.author_kind='agent' AND m.internal=0 GROUP BY m.ticket_id HAVING COUNT(*)=1) THEN 1 END),
	  COUNT(t.csat),COUNT(CASE WHEN t.csat>=? THEN 1 END),COUNT(CASE WHEN t.csat IS NOT NULL OR t.csat_requested_at<>'' THEN 1 END)
	  FROM tickets t WHERE t.assignee_id IS NOT NULL AND `+r.cond+` GROUP BY t.assignee_id) n JOIN users u ON u.id=n.assignee_id`, append([]any{csatGood}, r.args...)...)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		a := &AgentResult{}
		var ratings, good, requests int
		if err = rows.Scan(&a.ID, &a.Tickets, &a.Solved, &a.reopened, &a.oneTouch, &ratings, &good, &requests, &a.Name); err != nil {
			rows.Close()
			return nil, err
		}
		who := "assignee=" + strconv.FormatInt(a.ID, 10)
		a.Query, a.SolvedQuery = r.link(who), r.link(who+"&status=solved,closed")
		a.Csat = csatScore(ratings, good, requests)
		agents[a.ID] = a
	}
	rows.Close()
	if err = rows.Err(); err != nil {
		return nil, err
	}
	// First responses are counted in the open minutes of each plan's calendar, so row by row.
	answered, err := c.DB.Query(`SELECT t.assignee_id,t.sla_plan_id,t.created_at,t.first_responded_at FROM tickets t
	  WHERE t.assignee_id IS NOT NULL AND t.first_responded_at<>'' AND `+r.cond, r.args...)
	if err != nil {
		return nil, err
	}
	for answered.Next() {
		var id int64
		var plan int
		var created, first string
		if err = answered.Scan(&id, &plan, &created, &first); err != nil {
			answered.Close()
			return nil, err
		}
		if a, p := agents[id], env.planByID(plan); a != nil && p != nil {
			a.responses = append(a.responses, env.cals[p.CalendarID].minutesBetween(parseStamp(created), parseStamp(first)))
		}
	}
	answered.Close()
	if err = answered.Err(); err != nil {
		return nil, err
	}
	// Proposals of the assistant are counted by who decided them and when, on tickets I may see.
	queue, args := "", []any{stamp(r.fromStamp), stamp(r.toStamp)}
	if r.Queue != 0 {
		queue, args = " AND t.queue_id=?", append(args, r.Queue)
	}
	props, err := c.DB.Query(`SELECT s.decided_by,COUNT(*),COALESCE(SUM(s.approved),0) FROM suggestions s JOIN tickets t ON t.id=s.ticket_id
	  WHERE s.decided_by IS NOT NULL AND s.decided_at>=? AND s.decided_at<? AND `+c.visibleTickets()+queue+` GROUP BY s.decided_by`, args...)
	if err != nil {
		return nil, err
	}
	defer props.Close()
	for props.Next() {
		var id int64
		var n, ok int
		if err = props.Scan(&id, &n, &ok); err != nil {
			return nil, err
		}
		if a := agents[id]; a != nil {
			a.Proposals, a.ProposalsAccepted = n, ok
		}
	}
	if err = props.Err(); err != nil {
		return nil, err
	}
	items := []AgentResult{}
	for _, a := range agents {
		a.OneTouchPercent, a.ReopenPercent = percentOf(a.oneTouch, a.Solved), percentOf(a.reopened, a.Solved)
		a.MedianFirstResponse = median(a.responses)
		items = append(items, *a)
	}
	sort.Slice(items, func(i, j int) bool {
		return items[i].Solved > items[j].Solved || (items[i].Solved == items[j].Solved && items[i].Name < items[j].Name)
	})
	return map[string]any{"from": r.From, "to": r.To, "items": items}, nil
}

// median is the middle value, or the mean of the two middle ones rounded down.
func median(values []int) *int {
	if len(values) == 0 {
		return nil
	}
	sort.Ints(values)
	m := values[len(values)/2]
	if len(values)%2 == 0 {
		m = (m + values[len(values)/2-1]) / 2
	}
	return &m
}
