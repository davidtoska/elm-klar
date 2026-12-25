package main

import (
	"database/sql"
	"fmt"
	"sort"
	"strconv"
	"strings"
	"time"
)

// Who is on call (plan 3.2): an override covering the moment wins; otherwise the layer with the
// highest position that has a shift at that moment, inside its restriction; otherwise nobody (a gap).
// A shift boundary is a local wall-clock time in the schedule's zone, so one shift a year is 23 hours
// and one is 25.

type layerData struct {
	ID           int64
	Position     int
	Name         string
	RRule        string
	PeriodDays   int
	Handoff      int // minutes after local midnight
	StartsOn     string
	EndsOn       string
	RestrictFrom *int
	RestrictTo   *int
	Members      []int64
}

type overrideData struct {
	ID         int64
	UserID     int64
	Start, End time.Time
}

type scheduleData struct {
	ID        int64
	Name      string
	TeamID    int64
	Zone      string
	Loc       *time.Location
	Layers    []layerData
	Overrides []overrideData
	// Left holds the deactivated people and since when: nobody is paged for them, so from that moment their
	// shifts are gaps. The zero time means it is not known when.
	Left map[int64]time.Time
}

// span is one stretch of time with one person (UserID 0 means nobody) and where it comes from.
type span struct {
	Start, End time.Time
	UserID     int64
	LayerID    int64 // 0 for an override or a gap
	OverrideID int64
}

// parseRRule accepts only FREQ=DAILY;INTERVAL=n and FREQ=WEEKLY;INTERVAL=n;BYDAY=<one day>. It returns
// the period in days and, for a weekly rule, the weekday the shift changes on.
func parseRRule(text string) (periodDays int, weekday time.Weekday, hasDay bool, err error) {
	parts := map[string]string{}
	for _, p := range strings.Split(strings.TrimPrefix(text, "RRULE:"), ";") {
		k, v, ok := strings.Cut(p, "=")
		if !ok || v == "" {
			return 0, 0, false, fmt.Errorf("malformed")
		}
		if _, dup := parts[k]; dup {
			return 0, 0, false, fmt.Errorf("repeated %s", k)
		}
		parts[k] = v
	}
	interval := 1
	if v, ok := parts["INTERVAL"]; ok {
		n, e := strconv.Atoi(v)
		if e != nil || n < 1 || n > 52 {
			return 0, 0, false, fmt.Errorf("interval")
		}
		interval = n
	}
	switch parts["FREQ"] {
	case "DAILY":
		for k := range parts {
			if k != "FREQ" && k != "INTERVAL" {
				return 0, 0, false, fmt.Errorf("unsupported %s", k)
			}
		}
		return interval, 0, false, nil
	case "WEEKLY":
		for k := range parts {
			if k != "FREQ" && k != "INTERVAL" && k != "BYDAY" {
				return 0, 0, false, fmt.Errorf("unsupported %s", k)
			}
		}
		days := map[string]time.Weekday{"SU": time.Sunday, "MO": time.Monday, "TU": time.Tuesday, "WE": time.Wednesday, "TH": time.Thursday, "FR": time.Friday, "SA": time.Saturday}
		d, ok := days[parts["BYDAY"]]
		if !ok {
			return 0, 0, false, fmt.Errorf("byday")
		}
		return 7 * interval, d, true, nil
	}
	return 0, 0, false, fmt.Errorf("freq")
}

func parseLocalDay(s string, loc *time.Location) (time.Time, bool) {
	t, err := time.ParseInLocation("2006-01-02", s, loc)
	return t, err == nil
}

// restricted cuts a shift to the daily window [from, to) in local time (a window with from > to
// runs past midnight).
func restricted(start, end time.Time, from, to int, loc *time.Location) [][2]time.Time {
	var out [][2]time.Time
	s := start.In(loc)
	day := time.Date(s.Year(), s.Month(), s.Day()-1, 0, 0, 0, 0, loc)
	for ; day.Before(end); day = time.Date(day.Year(), day.Month(), day.Day()+1, 0, 0, 0, 0, loc) {
		ws := time.Date(day.Year(), day.Month(), day.Day(), 0, from, 0, 0, loc)
		var we time.Time
		if from < to {
			we = time.Date(day.Year(), day.Month(), day.Day(), 0, to, 0, 0, loc)
		} else {
			we = time.Date(day.Year(), day.Month(), day.Day()+1, 0, to, 0, 0, loc)
		}
		a, b := maxTime(ws, start), minTime(we, end)
		if a.Before(b) {
			out = append(out, [2]time.Time{a, b})
		}
	}
	return out
}

func maxTime(a, b time.Time) time.Time {
	if a.After(b) {
		return a
	}
	return b
}

func minTime(a, b time.Time) time.Time {
	if a.Before(b) {
		return a
	}
	return b
}

// layerSpans lists the shifts of one layer that touch [from, to), cut to the layer's restriction.
func (sc *scheduleData) layerSpans(l layerData, from, to time.Time) []span {
	if len(l.Members) == 0 {
		return nil
	}
	first, ok := parseLocalDay(l.StartsOn, sc.Loc)
	if !ok {
		return nil
	}
	var last time.Time
	hasEnd := false
	if l.EndsOn != "" {
		if d, ok := parseLocalDay(l.EndsOn, sc.Loc); ok {
			last, hasEnd = time.Date(d.Year(), d.Month(), d.Day()+1, 0, 0, 0, 0, sc.Loc), true
		}
	}
	startOf := func(k int) time.Time {
		return time.Date(first.Year(), first.Month(), first.Day()+k*l.PeriodDays, 0, l.Handoff, 0, 0, sc.Loc)
	}
	days := int(from.Sub(first).Hours() / 24)
	k := days/l.PeriodDays - 1
	if k < 0 {
		k = 0
	}
	var out []span
	for ; ; k++ {
		start := startOf(k)
		if !start.Before(to) || (hasEnd && !start.Before(last)) {
			break
		}
		end := startOf(k + 1)
		if hasEnd && end.After(last) {
			end = last
		}
		if !end.After(from) {
			continue
		}
		user := l.Members[k%len(l.Members)]
		if l.RestrictFrom != nil && l.RestrictTo != nil {
			for _, piece := range restricted(start, end, *l.RestrictFrom, *l.RestrictTo, sc.Loc) {
				if piece[1].After(from) && piece[0].Before(to) {
					out = append(out, span{Start: piece[0], End: piece[1], UserID: user, LayerID: l.ID})
				}
			}
			continue
		}
		out = append(out, span{Start: start, End: end, UserID: user, LayerID: l.ID})
	}
	return out
}

// layerView is what the schedule screen draws per layer.
func (sc *scheduleData) layerView(from, to time.Time) map[int64][]span {
	out := map[int64][]span{}
	for _, l := range sc.Layers {
		out[l.ID] = clip(sc.layerSpans(l, from, to), from, to)
	}
	return out
}

func clip(in []span, from, to time.Time) []span {
	out := []span{}
	for _, s := range in {
		if s.End.After(from) && s.Start.Before(to) {
			out = append(out, s)
		}
	}
	return out
}

func sameSource(a, b span) bool {
	return a.UserID == b.UserID && a.LayerID == b.LayerID && a.OverrideID == b.OverrideID
}

// whole is final with the first and the last shift uncut: a shift that touches [from, to) keeps the time it
// begins and ends, whatever period was asked for. A gap stays cut.
func (sc *scheduleData) whole(from, to time.Time) []span {
	out := sc.final(from, to, true)
	if len(out) == 0 {
		return out
	}
	if first := &out[0]; first.UserID != 0 && first.Start.Equal(from) {
		if own := sc.shiftAt(*first, from); own.Start.Before(from) {
			if before := sc.final(own.Start, from, true); len(before) > 0 && sameSource(before[len(before)-1], *first) {
				first.Start = before[len(before)-1].Start
			}
		}
	}
	if last := &out[len(out)-1]; last.UserID != 0 && last.End.Equal(to) {
		if own := sc.shiftAt(*last, to.Add(-time.Second)); own.End.After(to) {
			if after := sc.final(to, own.End, true); len(after) > 0 && sameSource(after[0], *last) {
				last.End = after[0].End
			}
		}
	}
	return out
}

// shiftAt is the layer's own shift, or the override, that a span at t comes from; the span itself when it
// has none.
func (sc *scheduleData) shiftAt(sp span, t time.Time) span {
	for _, o := range sc.Overrides {
		if o.ID == sp.OverrideID {
			return span{Start: o.Start, End: o.End}
		}
	}
	for _, l := range sc.Layers {
		if l.ID != sp.LayerID {
			continue
		}
		for _, s := range sc.layerSpans(l, t, t.Add(time.Second)) {
			if !s.Start.After(t) && s.End.After(t) {
				return s
			}
		}
	}
	return sp
}

// final is the schedule as it is: for [from, to) the person on call at every moment, with gaps as spans
// whose UserID is 0. Neighbouring spans of one person and one source are joined. withOverrides false
// leaves the overrides out (the schedule as the layers alone make it).
func (sc *scheduleData) final(from, to time.Time, withOverrides bool) []span {
	var layers []span
	rank := map[int64]int{}
	for _, l := range sc.Layers {
		rank[l.ID] = l.Position
		layers = append(layers, sc.layerSpans(l, from, to)...)
	}
	var overs []span
	if withOverrides {
		for _, o := range sc.Overrides {
			if o.End.After(from) && o.Start.Before(to) {
				overs = append(overs, span{Start: o.Start, End: o.End, UserID: o.UserID, OverrideID: o.ID})
			}
		}
	}
	cuts := []time.Time{from, to}
	for _, s := range append(append([]span{}, layers...), overs...) {
		for _, t := range []time.Time{s.Start, s.End} {
			if t.After(from) && t.Before(to) {
				cuts = append(cuts, t)
			}
		}
	}
	for _, t := range sc.Left {
		if t.After(from) && t.Before(to) {
			cuts = append(cuts, t)
		}
	}
	sort.Slice(cuts, func(i, j int) bool { return cuts[i].Before(cuts[j]) })
	var out []span
	for i := 0; i+1 < len(cuts); i++ {
		a, b := cuts[i], cuts[i+1]
		if !a.Before(b) {
			continue
		}
		cur := span{Start: a, End: b}
		best := -1
		for _, o := range overs {
			if !o.Start.After(a) && o.End.After(a) {
				cur.UserID, cur.OverrideID, cur.LayerID = o.UserID, o.OverrideID, 0
				best = 1 << 30
			}
		}
		if best < 0 {
			for _, s := range layers {
				if !s.Start.After(a) && s.End.After(a) && rank[s.LayerID] > best {
					best = rank[s.LayerID]
					cur.UserID, cur.LayerID, cur.OverrideID = s.UserID, s.LayerID, 0
				}
			}
		}
		if since, left := sc.Left[cur.UserID]; left && !a.Before(since) {
			cur.UserID, cur.LayerID, cur.OverrideID = 0, 0, 0
		}
		if n := len(out); n > 0 && sameSource(out[n-1], cur) {
			out[n-1].End = b
			continue
		}
		out = append(out, cur)
	}
	return out
}

// gaps are the stretches of final with nobody on call.
func gapsOf(final []span) []span {
	out := []span{}
	for _, s := range final {
		if s.UserID == 0 {
			out = append(out, s)
		}
	}
	return out
}

// onCall answers who is on call at t: the span that holds t (UserID 0 for a gap).
func (sc *scheduleData) onCall(t time.Time) span {
	t = t.UTC()
	f := sc.final(t, t.Add(time.Minute), true)
	if len(f) == 0 {
		return span{Start: t, End: t}
	}
	return f[0]
}

// stretch follows the same person forward from t, however many layers or overrides they pass through,
// and returns when it ends (looking at most 'ahead' forward) and the span that follows.
func (sc *scheduleData) stretch(t time.Time, ahead time.Duration) (cur span, next *span) {
	spans := sc.final(t, t.Add(ahead), true)
	if len(spans) == 0 {
		return span{Start: t, End: t}, nil
	}
	cur = spans[0]
	i := 1
	for ; i < len(spans) && spans[i].UserID == cur.UserID && cur.UserID != 0; i++ {
		cur.End = spans[i].End
	}
	for ; i < len(spans); i++ {
		if spans[i].UserID != 0 {
			s := spans[i]
			return cur, &s
		}
	}
	return cur, nil
}

// loadSchedule reads one schedule with its layers and the overrides that end after 'since'.
func loadSchedule(db DB, id int64, since time.Time) (*scheduleData, error) {
	sc := &scheduleData{ID: id}
	err := db.QueryRow(`SELECT name,team_id,time_zone FROM schedules WHERE id=?`, id).Scan(&sc.Name, &sc.TeamID, &sc.Zone)
	if err != nil {
		return nil, err
	}
	return sc, sc.fill(db, since)
}

func (sc *scheduleData) fill(db DB, since time.Time) error {
	loc, err := time.LoadLocation(sc.Zone)
	if err != nil {
		loc = time.UTC
	}
	sc.Loc = loc
	if sc.Left, err = deactivated(db); err != nil {
		return err
	}
	rows, err := db.Query(`SELECT id,position,name,rrule,period_days,handoff_minute,starts_on,COALESCE(ends_on,''),restrict_from,restrict_to FROM schedule_layers WHERE schedule_id=? ORDER BY position`, sc.ID)
	if err != nil {
		return err
	}
	for rows.Next() {
		var l layerData
		var rf, rt sql.NullInt64
		if err = rows.Scan(&l.ID, &l.Position, &l.Name, &l.RRule, &l.PeriodDays, &l.Handoff, &l.StartsOn, &l.EndsOn, &rf, &rt); err != nil {
			rows.Close()
			return err
		}
		if rf.Valid && rt.Valid {
			a, b := int(rf.Int64), int(rt.Int64)
			l.RestrictFrom, l.RestrictTo = &a, &b
		}
		sc.Layers = append(sc.Layers, l)
	}
	rows.Close()
	for i := range sc.Layers {
		m, err := db.Query(`SELECT user_id FROM layer_members WHERE layer_id=? ORDER BY position`, sc.Layers[i].ID)
		if err != nil {
			return err
		}
		for m.Next() {
			var u int64
			if err = m.Scan(&u); err != nil {
				m.Close()
				return err
			}
			sc.Layers[i].Members = append(sc.Layers[i].Members, u)
		}
		m.Close()
	}
	o, err := db.Query(`SELECT id,user_id,starts_at,ends_at FROM overrides WHERE schedule_id=? AND ends_at>? ORDER BY starts_at`, sc.ID, stamp(since))
	if err != nil {
		return err
	}
	defer o.Close()
	for o.Next() {
		var x overrideData
		var a, b string
		if err = o.Scan(&x.ID, &x.UserID, &a, &b); err != nil {
			return err
		}
		x.Start, x.End = parseStamp(a), parseStamp(b)
		sc.Overrides = append(sc.Overrides, x)
	}
	return o.Err()
}

// deactivated is the people whose account is closed, and when it was (from the audit trail).
func deactivated(db DB) (map[int64]time.Time, error) {
	rows, err := db.Query(`SELECT u.id,COALESCE((SELECT MAX(a.at) FROM klar_audit a WHERE a.entity='user' AND a.entity_id=u.id AND a.action='user.deactivate'),'') FROM users u WHERE u.active=0`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := map[int64]time.Time{}
	for rows.Next() {
		var id int64
		var at string
		if err = rows.Scan(&id, &at); err != nil {
			return nil, err
		}
		out[id] = time.Time{}
		if at != "" {
			out[id] = parseStamp(at)
		}
	}
	return out, rows.Err()
}

// loadSchedules reads every schedule (for "now" and "mine").
func loadSchedules(db DB, since time.Time) ([]*scheduleData, error) {
	rows, err := db.Query(`SELECT id,name,team_id,time_zone FROM schedules ORDER BY name,id`)
	if err != nil {
		return nil, err
	}
	var out []*scheduleData
	for rows.Next() {
		sc := &scheduleData{}
		if err = rows.Scan(&sc.ID, &sc.Name, &sc.TeamID, &sc.Zone); err != nil {
			rows.Close()
			return nil, err
		}
		out = append(out, sc)
	}
	rows.Close()
	for _, sc := range out {
		if err = sc.fill(db, since); err != nil {
			return nil, err
		}
	}
	return out, nil
}
