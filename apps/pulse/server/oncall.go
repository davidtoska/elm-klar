package main

import (
	"database/sql"
	"errors"
	"fmt"
	"strings"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// On call (plan S15): the read side. Who is on call now and next, a person's own shifts and their
// calendar feed, the schedules with their layers, and the shifts of one schedule for a range.

const maxShiftRange = 62 * 24 * time.Hour
const lookAhead = 62 * 24 * time.Hour

// lookBack is how far behind a period the overrides are read, so a shift that began before it is cut where an
// override that is over cut it.
const lookBack = 366 * 24 * time.Hour

type personOut struct {
	ID   int64  `json:"id"`
	Name string `json:"name"`
}

type spanOut struct {
	StartsAt   int64      `json:"startsAt"`
	EndsAt     int64      `json:"endsAt"`
	User       *personOut `json:"user"`
	LayerID    *int64     `json:"layerId"`
	LayerName  string     `json:"layerName"`
	OverrideID *int64     `json:"overrideId"`
}

type userNames map[int64]string

func loadUserNames(db DB) (userNames, error) {
	rows, err := db.Query(`SELECT id,name FROM users`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := userNames{}
	for rows.Next() {
		var id int64
		var n string
		if err = rows.Scan(&id, &n); err != nil {
			return nil, err
		}
		out[id] = n
	}
	return out, rows.Err()
}

func (n userNames) person(id int64) *personOut {
	if id == 0 {
		return nil
	}
	return &personOut{ID: id, Name: n[id]}
}

func (n userNames) span(sc *scheduleData, s span) spanOut {
	o := spanOut{StartsAt: millis(s.Start), EndsAt: millis(s.End), User: n.person(s.UserID)}
	if s.LayerID != 0 {
		id := s.LayerID
		o.LayerID = &id
		for _, l := range sc.Layers {
			if l.ID == id {
				o.LayerName = l.Name
			}
		}
	}
	if s.OverrideID != 0 {
		id := s.OverrideID
		o.OverrideID = &id
	}
	return o
}

func teamNames(db DB) (map[int64]string, error) {
	rows, err := db.Query(`SELECT id,name FROM teams`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := map[int64]string{}
	for rows.Next() {
		var id int64
		var n string
		if err = rows.Scan(&id, &n); err != nil {
			return nil, err
		}
		out[id] = n
	}
	return out, rows.Err()
}

type nowEntry struct {
	ScheduleID   int64    `json:"scheduleId"`
	ScheduleName string   `json:"scheduleName"`
	TeamID       int64    `json:"teamId"`
	TeamName     string   `json:"teamName"`
	TimeZone     string   `json:"timeZone"`
	Gap          bool     `json:"gap"`
	Current      *spanOut `json:"current"`
	Next         *spanOut `json:"next"`
}

// nowEntries answers, per schedule, who is on call at t, until when, and who is next.
func nowEntries(db DB, t time.Time) ([]nowEntry, error) {
	scs, err := loadSchedules(db, t)
	if err != nil {
		return nil, err
	}
	names, err := loadUserNames(db)
	if err != nil {
		return nil, err
	}
	teams, err := teamNames(db)
	if err != nil {
		return nil, err
	}
	out := []nowEntry{}
	for _, sc := range scs {
		e := nowEntry{ScheduleID: sc.ID, ScheduleName: sc.Name, TeamID: sc.TeamID, TeamName: teams[sc.TeamID], TimeZone: sc.Zone}
		cur, next := sc.stretch(t, lookAhead)
		if cur.UserID == 0 {
			e.Gap = true
		} else {
			o := names.span(sc, cur)
			e.Current = &o
		}
		if next != nil {
			o := names.span(sc, *next)
			e.Next = &o
		}
		out = append(out, e)
	}
	return out, nil
}

// GET /oncall/now and GET /overview/oncall.
func (s *Server) oncallNow(c *Ctx) (any, error) {
	items, err := nowEntries(c.DB, c.Now())
	return map[string]any{"items": items, "now": millis(c.Now())}, err
}

// rangeParams reads from and to as Unix milliseconds; the range is 62 days at most.
func (c *Ctx) rangeParams(defFrom time.Time, defLen time.Duration) (time.Time, time.Time, error) {
	from, to := defFrom, defFrom.Add(defLen)
	f := map[string]string{}
	read := func(name string, into *time.Time) {
		if v := c.Param(name); v != "" {
			var ms int64
			if _, err := fmt.Sscanf(v, "%d", &ms); err != nil || ms < 0 || fmt.Sprint(ms) != v {
				f[name] = c.Say("Use Unix milliseconds.", "Bruk Unix-millisekunder.")
				return
			}
			*into = time.UnixMilli(ms).UTC()
		}
	}
	if c.Param("from") != "" && c.Param("to") == "" {
		read("from", &from)
		to = from.Add(defLen)
	} else {
		read("from", &from)
		read("to", &to)
	}
	if len(f) == 0 {
		switch {
		case !to.After(from):
			f["to"] = c.Say("The end must be after the start.", "Slutten må være etter starten.")
		case to.Sub(from) > maxShiftRange:
			f["to"] = c.Say("Ask for 62 days at most.", "Be om høyst 62 dager.")
		}
	}
	if len(f) > 0 {
		return from, to, c.invalid(f)
	}
	return from, to, nil
}

type mineItem struct {
	ScheduleID   int64  `json:"scheduleId"`
	ScheduleName string `json:"scheduleName"`
	spanOut
}

// mineSpans are the whole shifts of the signed-in person that touch [from, to).
func (c *Ctx) mineSpans(from, to time.Time) ([]mineItem, error) {
	scs, err := loadSchedules(c.DB, from.Add(-lookBack))
	if err != nil {
		return nil, err
	}
	names, err := loadUserNames(c.DB)
	if err != nil {
		return nil, err
	}
	out := []mineItem{}
	for _, sc := range scs {
		for _, sp := range sc.whole(from, to) {
			if sp.UserID == c.User.ID {
				out = append(out, mineItem{sc.ID, sc.Name, names.span(sc, sp)})
			}
		}
	}
	for i := 1; i < len(out); i++ { // insertion sort by start: the lists are short
		for j := i; j > 0 && out[j].StartsAt < out[j-1].StartsAt; j-- {
			out[j], out[j-1] = out[j-1], out[j]
		}
	}
	return out, nil
}

// GET /oncall/mine?from=&to=: the signed-in person's shifts, 30 days from now by default.
func (s *Server) oncallMine(c *Ctx) (any, error) {
	from, to, err := c.rangeParams(c.Now(), 30*24*time.Hour)
	if err != nil {
		return nil, err
	}
	items, err := c.mineSpans(from, to)
	return map[string]any{"items": items, "from": millis(from), "to": millis(to)}, err
}

func icsText(s string) string {
	return strings.NewReplacer(`\`, `\\`, ";", `\;`, ",", `\,`, "\n", `\n`).Replace(s)
}

// GET /oncall/mine.ics: the next 60 days as a calendar feed.
func (s *Server) oncallMineICS(c *Ctx) (any, error) {
	from := c.Now().UTC().Truncate(time.Minute)
	items, err := c.mineSpans(from, from.Add(60*24*time.Hour))
	if err != nil {
		return nil, err
	}
	const f = "20060102T150405Z"
	var b strings.Builder
	line := func(s string) { b.WriteString(s + "\r\n") }
	line("BEGIN:VCALENDAR")
	line("VERSION:2.0")
	line("PRODID:-//Brygga Commerce//Pulse//EN")
	line("CALSCALE:GREGORIAN")
	for _, it := range items {
		start, end := time.UnixMilli(it.StartsAt).UTC(), time.UnixMilli(it.EndsAt).UTC()
		line("BEGIN:VEVENT")
		line(fmt.Sprintf("UID:pulse-%d-%d@pulse.brygga.example", it.ScheduleID, it.StartsAt))
		line("DTSTAMP:" + from.Format(f))
		line("DTSTART:" + start.Format(f))
		line("DTEND:" + end.Format(f))
		line("SUMMARY:" + icsText(c.Say("On call: ", "På vakt: ")+it.ScheduleName))
		line("END:VEVENT")
	}
	line("END:VCALENDAR")
	return klar.File{Name: "pulse-oncall.ics", Type: "text/calendar; charset=utf-8", Body: []byte(b.String())}, nil
}

// ---- schedules ----

type layerOut struct {
	ID            int64       `json:"id"`
	Position      int         `json:"position"`
	Name          string      `json:"name"`
	RRule         string      `json:"rrule"`
	PeriodDays    int         `json:"periodDays"`
	HandoffMinute int         `json:"handoffMinute"`
	StartsOn      string      `json:"startsOn"`
	EndsOn        *string     `json:"endsOn"`
	RestrictFrom  *int        `json:"restrictFrom"`
	RestrictTo    *int        `json:"restrictTo"`
	Members       []personOut `json:"members"`
}

type scheduleOut struct {
	ID          int64         `json:"id"`
	Name        string        `json:"name"`
	TeamID      int64         `json:"teamId"`
	TeamName    string        `json:"teamName"`
	TimeZone    string        `json:"timeZone"`
	Description string        `json:"description"`
	Version     int           `json:"version"`
	Layers      []layerOut    `json:"layers"`
	OnCall      *personOut    `json:"onCall"`
	Overrides   []overrideOut `json:"overrides"`
	Warnings    []warningOut  `json:"warnings"`
}

type warningOut struct {
	Kind     string `json:"kind"`
	StartsAt int64  `json:"startsAt"`
	EndsAt   int64  `json:"endsAt"`
}

func (c *Ctx) buildSchedule(id int64, withOverrides bool) (*scheduleOut, error) {
	var o scheduleOut
	err := c.DB.QueryRow(`SELECT s.id,s.name,s.team_id,t.name,s.time_zone,s.description,s.version FROM schedules s JOIN teams t ON t.id=s.team_id WHERE s.id=?`, id).
		Scan(&o.ID, &o.Name, &o.TeamID, &o.TeamName, &o.TimeZone, &o.Description, &o.Version)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	now := c.Now()
	sc, err := loadSchedule(c.DB, id, now)
	if err != nil {
		return nil, err
	}
	names, err := loadUserNames(c.DB)
	if err != nil {
		return nil, err
	}
	o.Layers = []layerOut{}
	for _, l := range sc.Layers {
		lo := layerOut{ID: l.ID, Position: l.Position, Name: l.Name, RRule: l.RRule, PeriodDays: l.PeriodDays, HandoffMinute: l.Handoff,
			StartsOn: l.StartsOn, RestrictFrom: l.RestrictFrom, RestrictTo: l.RestrictTo, Members: []personOut{}}
		if l.EndsOn != "" {
			e := l.EndsOn
			lo.EndsOn = &e
		}
		for _, m := range l.Members {
			lo.Members = append(lo.Members, *names.person(m))
		}
		o.Layers = append(o.Layers, lo)
	}
	o.OnCall = names.person(sc.onCall(now).UserID)
	o.Overrides = []overrideOut{}
	o.Warnings = []warningOut{}
	if withOverrides {
		if o.Overrides, err = c.overridesOf(id, now, names); err != nil {
			return nil, err
		}
	}
	for _, g := range gapsOf(sc.final(now, now.Add(14*24*time.Hour), true)) {
		o.Warnings = append(o.Warnings, warningOut{"gap", millis(g.Start), millis(g.End)})
	}
	return &o, nil
}

// GET /schedules: every schedule with its layers and who is on call now.
func (s *Server) listSchedules(c *Ctx) (any, error) {
	rows, err := c.DB.Query(`SELECT id FROM schedules ORDER BY name,id`)
	if err != nil {
		return nil, err
	}
	var ids []int64
	for rows.Next() {
		var id int64
		if err = rows.Scan(&id); err != nil {
			rows.Close()
			return nil, err
		}
		ids = append(ids, id)
	}
	rows.Close()
	out := []*scheduleOut{}
	for _, id := range ids {
		o, err := c.buildSchedule(id, false)
		if err != nil {
			return nil, err
		}
		out = append(out, o)
	}
	return map[string]any{"items": out, "total": len(out)}, nil
}

func (s *Server) getSchedule(c *Ctx) (any, error) {
	id, err := c.idParam("id")
	if err != nil {
		return nil, err
	}
	return c.buildSchedule(id, true)
}

type shiftsAnswer struct {
	From      int64         `json:"from"`
	To        int64         `json:"to"`
	TimeZone  string        `json:"timeZone"`
	Layers    []layerShifts `json:"layers"`
	Overrides []overrideOut `json:"overrides"`
	Final     []spanOut     `json:"final"`
	Gaps      []warningOut  `json:"gaps"`
}

type layerShifts struct {
	LayerID  int64     `json:"layerId"`
	Name     string    `json:"name"`
	Position int       `json:"position"`
	Shifts   []spanOut `json:"shifts"`
}

// GET /schedules/:id/shifts?from=&to=: shifts per layer, the overrides, the final schedule and its gaps.
func (s *Server) getShifts(c *Ctx) (any, error) {
	id, err := c.idParam("id")
	if err != nil {
		return nil, err
	}
	from, to, err := c.rangeParams(c.Now().Truncate(time.Hour), 7*24*time.Hour)
	if err != nil {
		return nil, err
	}
	sc, err := loadSchedule(c.DB, id, from.Add(-lookBack))
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	names, err := loadUserNames(c.DB)
	if err != nil {
		return nil, err
	}
	ans := shiftsAnswer{From: millis(from), To: millis(to), TimeZone: sc.Zone, Layers: []layerShifts{}, Final: []spanOut{}, Gaps: []warningOut{}}
	for _, l := range sc.Layers {
		ls := layerShifts{LayerID: l.ID, Name: l.Name, Position: l.Position, Shifts: []spanOut{}}
		for _, sp := range clip(sc.layerSpans(l, from, to), from, to) {
			ls.Shifts = append(ls.Shifts, names.span(sc, sp))
		}
		ans.Layers = append(ans.Layers, ls)
	}
	if ans.Overrides, err = c.overridesBetween(id, from, to, names); err != nil {
		return nil, err
	}
	final := sc.whole(from, to)
	for _, sp := range final {
		ans.Final = append(ans.Final, names.span(sc, sp))
	}
	for _, g := range gapsOf(final) {
		ans.Gaps = append(ans.Gaps, warningOut{"gap", millis(g.Start), millis(g.End)})
	}
	return ans, nil
}

func fmtDay(t time.Time) string { return t.Format("2006-01-02") }
