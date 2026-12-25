package main

import (
	"strconv"
	"time"
)

// Reports (screens 23 and 24). Every report takes `from`, `to` (both days included, at most 731
// days) and an optional `queue`, reads the tickets created in that period through visibleTickets
// and the stamps the SLA engine wrote, and sends with each number the list parameters (`query`)
// that open exactly the tickets it counts. The period is applied to created_at the way the
// ticket list's from/to are, so a number and the list behind it agree.

const maxReportDays = 731

// reportRange is the period of a request and the condition over the alias t that holds it.
type reportRange struct {
	From, To  string
	Days      int
	Queue     int64
	Monthly   bool
	cond      string
	args      []any
	fromStamp time.Time
	toStamp   time.Time // the first moment after the last day
}

func (c *Ctx) reportRange() (reportRange, error) {
	r := reportRange{}
	from, err := c.Date("from")
	if err != nil {
		return r, err
	}
	to, err := c.Date("to")
	if err != nil {
		return r, err
	}
	today := c.Now().In(osloZone).Format("2006-01-02")
	if to == "" {
		to = today
	}
	if from == "" {
		t, _ := time.Parse("2006-01-02", to)
		from = t.AddDate(0, 0, -29).Format("2006-01-02")
	}
	f, _ := time.Parse("2006-01-02", from)
	t, _ := time.Parse("2006-01-02", to)
	r.Days = int(t.Sub(f)/(24*time.Hour)) + 1
	if r.Days < 1 {
		return r, c.Invalid("from", "The start date cannot be after the end date.", "Startdatoen kan ikke være etter sluttdatoen.")
	}
	if r.Days > maxReportDays {
		return r, c.Invalid("to", "A report covers at most 731 days.", "En rapport dekker høyst 731 dager.")
	}
	r.From, r.To, r.Monthly = from, to, r.Days > 120
	r.fromStamp, r.toStamp = f, t.AddDate(0, 0, 1)
	r.cond = `t.created_at>=? AND t.created_at<? AND ` + c.visibleTickets()
	r.args = []any{stamp(r.fromStamp), stamp(r.toStamp)}
	if v := c.Param("queue"); v != "" {
		id, err := parseID(v)
		if err != nil {
			return r, c.Invalid("queue", "Queue must be a number.", "Kø må være et tall.")
		}
		r.Queue = id
		r.cond += ` AND t.queue_id=?`
		r.args = append(r.args, id)
	}
	return r, nil
}

// link is the list parameters of the period (and the queue filter) plus extra.
func (r reportRange) link(extra string) string {
	q := "from=" + r.From + "&to=" + r.To
	if r.Queue != 0 {
		q += "&queue=" + strconv.FormatInt(r.Queue, 10)
	}
	if extra != "" {
		q = extra + "&" + q
	}
	return q
}

// linkQueue is like link for a row that names its own queue.
func (r reportRange) linkQueue(extra string, queue int64) string {
	r.Queue = queue
	return r.link(extra)
}

// ---- SLA ----

type SlaRow struct {
	Key     string  `json:"key"`
	Name    string  `json:"name"`
	Met     int     `json:"met"`
	Missed  int     `json:"missed"`
	Breach  int     `json:"breached"`
	Total   int     `json:"total"`
	Percent float64 `json:"percent"`
	Query   string  `json:"query"`
}

type SlaClock struct {
	Hit     int     `json:"hit"`
	Miss    int     `json:"miss"`
	Percent float64 `json:"percent"`
}

type SlaBreach struct {
	ID       int64  `json:"id"`
	Subject  string `json:"subject"`
	Queue    string `json:"queue"`
	Priority string `json:"priority"`
	Kind     string `json:"kind"`
}

type SlaReport struct {
	From          string      `json:"from"`
	To            string      `json:"to"`
	Target        int         `json:"target"`
	Total         SlaRow      `json:"total"`
	ByQueue       []SlaRow    `json:"byQueue"`
	ByPriority    []SlaRow    `json:"byPriority"`
	FirstResponse SlaClock    `json:"firstResponse"`
	Resolution    SlaClock    `json:"resolution"`
	Breaches      []SlaBreach `json:"breaches"`
	BreachQuery   string      `json:"breachQuery"`
}

const slaCounted = "met,missed,breached"

// The two outcomes of a ticket's first response, for the SLA report and the dashboard's tile.
const (
	firstResponseHit  = `(t.first_responded_at IS NOT NULL AND t.first_response_breached_at='')`
	firstResponseMiss = `t.first_response_breached_at<>''`
)

func percentOf(part, whole int) float64 {
	if whole == 0 {
		return 0
	}
	return float64(part) * 100 / float64(whole)
}

func finishRow(row *SlaRow) {
	row.Total = row.Met + row.Missed + row.Breach
	row.Percent = percentOf(row.Met, row.Total)
}

func slaReport(c *Ctx) (any, error) {
	r, err := c.reportRange()
	if err != nil {
		return nil, err
	}
	now := c.Now()
	met, _, _ := slaWhere("met", now)
	missed, _, _ := slaWhere("missed", now)
	breached, bArgs, _ := slaWhere("breached", now)
	// One grouped query serves both dimensions: the three counted states per queue and priority.
	query := `SELECT t.queue_id,qu.name,t.priority,
	  COUNT(CASE WHEN ` + met + ` THEN 1 END),COUNT(CASE WHEN ` + missed + ` THEN 1 END),COUNT(CASE WHEN ` + breached + ` THEN 1 END)
	  FROM tickets t JOIN queues qu ON qu.id=t.queue_id WHERE ` + r.cond + ` GROUP BY t.queue_id,t.priority ORDER BY qu.id`
	rows, err := c.DB.Query(query, append(append([]any{}, bArgs...), r.args...)...)
	if err != nil {
		return nil, err
	}
	out := SlaReport{From: r.From, To: r.To, Target: 90, ByQueue: []SlaRow{}, ByPriority: []SlaRow{}, Breaches: []SlaBreach{}}
	queues := map[int64]*SlaRow{}
	var queueOrder []int64
	priorities := map[string]*SlaRow{}
	for rows.Next() {
		var qid int64
		var qname, priority string
		var m, x, b int
		if err = rows.Scan(&qid, &qname, &priority, &m, &x, &b); err != nil {
			rows.Close()
			return nil, err
		}
		q := queues[qid]
		if q == nil {
			q = &SlaRow{Key: strconv.FormatInt(qid, 10), Name: qname, Query: r.linkQueue("sla="+slaCounted, qid)}
			queues[qid] = q
			queueOrder = append(queueOrder, qid)
		}
		p := priorities[priority]
		if p == nil {
			p = &SlaRow{Key: priority, Name: priority, Query: r.link("priority=" + priority + "&sla=" + slaCounted)}
			priorities[priority] = p
		}
		for _, row := range []*SlaRow{q, p, &out.Total} {
			row.Met, row.Missed, row.Breach = row.Met+m, row.Missed+x, row.Breach+b
		}
	}
	if err = rows.Err(); err != nil {
		rows.Close()
		return nil, err
	}
	rows.Close()
	for _, id := range queueOrder {
		finishRow(queues[id])
		out.ByQueue = append(out.ByQueue, *queues[id])
	}
	for _, name := range []string{"urgent", "high", "normal", "low"} {
		if p := priorities[name]; p != nil {
			finishRow(p)
			out.ByPriority = append(out.ByPriority, *p)
		}
	}
	out.Total.Key, out.Total.Name, out.Total.Query = "all", "all", r.link("sla="+slaCounted)
	finishRow(&out.Total)
	// First response and resolution are two clocks of the same tickets.
	if err = c.DB.QueryRow(`SELECT COUNT(CASE WHEN `+firstResponseHit+` THEN 1 END),
	  COUNT(CASE WHEN `+firstResponseMiss+` THEN 1 END),
	  COUNT(CASE WHEN t.status IN ('solved','closed') AND t.resolution_breached_at='' THEN 1 END),
	  COUNT(CASE WHEN t.resolution_breached_at<>'' THEN 1 END) FROM tickets t WHERE `+r.cond, r.args...).
		Scan(&out.FirstResponse.Hit, &out.FirstResponse.Miss, &out.Resolution.Hit, &out.Resolution.Miss); err != nil {
		return nil, err
	}
	out.FirstResponse.Percent = percentOf(out.FirstResponse.Hit, out.FirstResponse.Hit+out.FirstResponse.Miss)
	out.Resolution.Percent = percentOf(out.Resolution.Hit, out.Resolution.Hit+out.Resolution.Miss)
	// The breaches: the newest tickets that missed or are breached now. NOT INDEXED walks the
	// tickets from the newest and stops at 15; the planner would read all of them and sort.
	out.BreachQuery = r.link("sla=missed,breached")
	list, err := c.DB.Query(`SELECT t.id,t.subject,qu.name,t.priority,CASE WHEN `+breached+` THEN 'breached' ELSE 'missed' END
	  FROM tickets t NOT INDEXED JOIN queues qu ON qu.id=t.queue_id WHERE `+r.cond+` AND (`+missed+` OR `+breached+`) ORDER BY t.id DESC LIMIT 15`,
		append(append([]any{}, bArgs...), append(append([]any{}, r.args...), bArgs...)...)...)
	if err != nil {
		return nil, err
	}
	defer list.Close()
	for list.Next() {
		var b SlaBreach
		if err = list.Scan(&b.ID, &b.Subject, &b.Queue, &b.Priority, &b.Kind); err != nil {
			return nil, err
		}
		out.Breaches = append(out.Breaches, b)
	}
	return out, list.Err()
}
