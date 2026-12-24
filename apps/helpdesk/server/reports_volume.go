package main

import (
	"sort"
	"strconv"
	"time"
)

// The volume report (screen 24): created, solved and backlog per bucket (days up to 120 days,
// months above), tickets by channel, a weekday-by-hour heat map and the top contact reasons
// with the change against the period of the same length just before.

type VolumeBucket struct {
	Key     string `json:"key"`
	Created int    `json:"created"`
	Solved  int    `json:"solved"`
	Backlog int    `json:"backlog"`
}

type ChannelRow struct {
	Channel string `json:"channel"`
	Count   int    `json:"count"`
	Query   string `json:"query"`
}

type ReasonRow struct {
	ID       int64  `json:"id"`
	Name     string `json:"name"`
	NameNb   string `json:"nameNb"`
	Count    int    `json:"count"`
	Previous int    `json:"previous"`
	Change   int    `json:"change"` // count minus previous
	Query    string `json:"query"`
}

type VolumeReport struct {
	From        string         `json:"from"`
	To          string         `json:"to"`
	Granularity string         `json:"granularity"`
	Buckets     []VolumeBucket `json:"buckets"`
	Created     int            `json:"created"`
	Solved      int            `json:"solved"`
	Backlog     int            `json:"backlog"`
	Channels    []ChannelRow   `json:"channels"`
	Heat        [][]int        `json:"heat"` // Monday first, 24 hours
	Reasons     []ReasonRow    `json:"reasons"`
	Gaps        []GapRow       `json:"gaps"`
	PreviousTo  string         `json:"previousTo"`
	Query       string         `json:"query"`
}

// bucketKeys lists the keys of the buckets from the first day to the last.
func (r reportRange) bucketKeys() []string {
	f, _ := time.Parse("2006-01-02", r.From)
	t, _ := time.Parse("2006-01-02", r.To)
	var keys []string
	if r.Monthly {
		for m := time.Date(f.Year(), f.Month(), 1, 0, 0, 0, 0, time.UTC); !m.After(t); m = m.AddDate(0, 1, 0) {
			keys = append(keys, m.Format("2006-01"))
		}
		return keys
	}
	for d := f; !d.After(t); d = d.AddDate(0, 0, 1) {
		keys = append(keys, d.Format("2006-01-02"))
	}
	return keys
}

func (r reportRange) keyLength() string {
	if r.Monthly {
		return "7"
	}
	return "10"
}

// on is the period's condition over another stored-moment column of the tickets.
func (c *Ctx) on(r reportRange, column string) (string, []any) {
	cond := `t.` + column + `>=? AND t.` + column + `<? AND ` + c.visibleTickets()
	args := []any{stamp(r.fromStamp), stamp(r.toStamp)}
	if r.Queue != 0 {
		cond += ` AND t.queue_id=?`
		args = append(args, r.Queue)
	}
	return cond, args
}

func volumeReport(c *Ctx) (any, error) {
	r, err := c.reportRange()
	if err != nil {
		return nil, err
	}
	keys := r.bucketKeys()
	index := map[string]int{}
	out := VolumeReport{From: r.From, To: r.To, Granularity: "day", Buckets: make([]VolumeBucket, len(keys)),
		Channels: []ChannelRow{}, Reasons: []ReasonRow{}, Query: r.link("")}
	if r.Monthly {
		out.Granularity = "month"
	}
	for i, k := range keys {
		out.Buckets[i].Key = k
		index[k] = i
	}
	fill := func(column string, set func(*VolumeBucket, int)) error {
		cond, args := c.on(r, column)
		rows, err := c.DB.Query(`SELECT substr(t.`+column+`,1,`+r.keyLength()+`),COUNT(*) FROM tickets t WHERE `+cond+` GROUP BY 1`, args...)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var key string
			var n int
			if err = rows.Scan(&key, &n); err != nil {
				return err
			}
			if i, ok := index[key]; ok {
				set(&out.Buckets[i], n)
			}
		}
		return rows.Err()
	}
	if err = fill("created_at", func(b *VolumeBucket, n int) { b.Created = n }); err != nil {
		return nil, err
	}
	if err = fill("resolved_at", func(b *VolumeBucket, n int) { b.Solved = n }); err != nil {
		return nil, err
	}
	// The backlog line starts from the tickets created before the period and not solved at its start.
	base := 0
	baseArgs := []any{stamp(r.fromStamp), stamp(r.fromStamp)}
	baseCond := `t.created_at<? AND (t.resolved_at IS NULL OR t.resolved_at>=?) AND ` + c.visibleTickets()
	if r.Queue != 0 {
		baseCond += ` AND t.queue_id=?`
		baseArgs = append(baseArgs, r.Queue)
	}
	if err = c.DB.QueryRow(`SELECT COUNT(*) FROM tickets t WHERE `+baseCond, baseArgs...).Scan(&base); err != nil {
		return nil, err
	}
	for i := range out.Buckets {
		b := &out.Buckets[i]
		base += b.Created - b.Solved
		if base < 0 {
			base = 0
		}
		b.Backlog = base
		out.Created += b.Created
		out.Solved += b.Solved
	}
	out.Backlog = base

	// The channels and the heat map come from one count: the same tickets, read once.
	// created_weekday is the ISO weekday (Monday = 1), so the heat map starts on Monday.
	out.Heat = make([][]int, 7)
	for i := range out.Heat {
		out.Heat[i] = make([]int, 24)
	}
	channels := map[string]int{}
	heat, err := c.DB.Query(`SELECT t.channel,t.created_weekday,t.created_hour,COUNT(*) FROM tickets t WHERE `+r.cond+` GROUP BY 1,2,3`, r.args...)
	if err != nil {
		return nil, err
	}
	for heat.Next() {
		var channel string
		var wd, hour, n int
		if err = heat.Scan(&channel, &wd, &hour, &n); err != nil {
			heat.Close()
			return nil, err
		}
		channels[channel] += n
		if wd >= 1 && wd <= 7 && hour >= 0 && hour < 24 {
			out.Heat[wd-1][hour] += n
		}
	}
	if err = heat.Err(); err != nil {
		heat.Close()
		return nil, err
	}
	heat.Close()
	for channel, n := range channels {
		out.Channels = append(out.Channels, ChannelRow{Channel: channel, Count: n, Query: r.link("channel=" + channel)})
	}
	sort.Slice(out.Channels, func(i, j int) bool {
		a, b := out.Channels[i], out.Channels[j]
		return a.Count > b.Count || (a.Count == b.Count && a.Channel < b.Channel)
	})

	out.Reasons, out.Gaps, out.PreviousTo, err = topReasons(c, r)
	if err != nil {
		return nil, err
	}
	return out, nil
}

// topReasons are the ten contact reasons with the most tickets in the period, each with the
// count of the period of the same length just before, and the ten largest of the reasons
// with no ticket linked to an article ("Reasons with many tickets and no linked article").
func topReasons(c *Ctx, r reportRange) ([]ReasonRow, []GapRow, string, error) {
	prev := r
	prev.toStamp = r.fromStamp
	prev.fromStamp = r.fromStamp.AddDate(0, 0, -r.Days)
	prev.To = r.fromStamp.AddDate(0, 0, -1).Format("2006-01-02")
	cond, args := c.on(prev, "created_at")
	previous := map[int64]int{}
	rows, err := c.DB.Query(`SELECT t.topic_id,COUNT(*) FROM tickets t WHERE t.topic_id IS NOT NULL AND `+cond+` GROUP BY 1`, args...)
	if err != nil {
		return nil, nil, "", err
	}
	for rows.Next() {
		var id int64
		var n int
		if err = rows.Scan(&id, &n); err != nil {
			rows.Close()
			return nil, nil, "", err
		}
		previous[id] = n
	}
	if err = rows.Err(); err != nil {
		rows.Close()
		return nil, nil, "", err
	}
	rows.Close()
	// One count of the period's tickets per reason answers both lists: the largest reasons, and
	// the largest of those where no ticket was linked to an article.
	top, err := c.DB.Query(`SELECT tp.id,tp.name,tp.name_nb,n.tickets,n.linked,(SELECT COUNT(*) FROM kb_articles a WHERE a.topic_id=tp.id AND a.status='published')
	  FROM (SELECT t.topic_id,COUNT(*) AS tickets,COUNT(CASE WHEN t.id IN (SELECT ticket_id FROM ticket_articles) THEN 1 END) AS linked
	    FROM tickets t WHERE t.topic_id IS NOT NULL AND `+r.cond+` GROUP BY 1) n
	  JOIN topics tp ON tp.id=n.topic_id ORDER BY 4 DESC,tp.id`, r.args...)
	if err != nil {
		return nil, nil, "", err
	}
	defer top.Close()
	reasons, gaps := []ReasonRow{}, []GapRow{}
	for top.Next() {
		var row ReasonRow
		var linked, articles int
		if err = top.Scan(&row.ID, &row.Name, &row.NameNb, &row.Count, &linked, &articles); err != nil {
			return nil, nil, "", err
		}
		row.Previous = previous[row.ID]
		row.Change = row.Count - row.Previous
		row.Query = r.link("topic=" + strconv.FormatInt(row.ID, 10))
		if len(reasons) < 10 {
			reasons = append(reasons, row)
		}
		if linked == 0 && len(gaps) < 10 {
			gaps = append(gaps, GapRow{ID: row.ID, Name: row.Name, NameNb: row.NameNb, Count: row.Count, Articles: articles, Query: row.Query})
		}
	}
	return reasons, gaps, prev.To, top.Err()
}
