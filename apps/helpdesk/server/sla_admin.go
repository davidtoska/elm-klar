package main

import (
	"database/sql"
	"errors"
	"fmt"
	"slices"
	"strconv"
	"strings"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// SLA administration (screen 22, S36): the plans with their targets, their order, the
// calendars with business hours and holidays, and the explicit recalculation of the active
// tickets. A saved change applies to tickets created or re-prioritised afterwards; only
// recalculateSLA moves the due times of the tickets that exist.

const maxTargetMinutes = 100_000

type slaPlanInput struct {
	Name         string   `json:"name"`
	CalendarID   int      `json:"calendarId"`
	MatchPlan    string   `json:"matchPlan"`
	MatchQueueID *int     `json:"matchQueueId"`
	Active       bool     `json:"active"`
	Version      int      `json:"version"`
	Targets      []Target `json:"targets"`
}

func (p *SlaPlan) matchesAll() bool {
	return p.Active && p.MatchPlan == "" && p.MatchQueueID == nil
}

func (c *Ctx) slaPlan(id int64) (*SlaPlan, []SlaPlan, error) {
	plans, err := loadSlaPlans(c.DB)
	if err != nil {
		return nil, nil, err
	}
	for i := range plans {
		if int64(plans[i].ID) == id {
			return &plans[i], plans, nil
		}
	}
	return nil, nil, c.Fail(404, "notFound", "That SLA plan does not exist.", "SLA-avtalen finnes ikke.")
}

func (c *Ctx) validateSlaPlan(in *slaPlanInput, cur *SlaPlan, plans []SlaPlan) error {
	f := c.Fields()
	in.Name = strings.TrimSpace(in.Name)
	if n := length(in.Name); n < 2 || n > 60 {
		f.Add("name", "The name must have 2 to 60 characters.", "Navnet må ha 2 til 60 tegn.")
	}
	for _, p := range plans {
		if p.ID != cur.ID && strings.EqualFold(p.Name, in.Name) {
			f.Add("name", "Another plan has this name.", "En annen avtale har dette navnet.")
		}
	}
	if !exists(c.DB, `SELECT COUNT(*) FROM calendars WHERE id=?`, in.CalendarID) {
		f.Add("calendarId", "Choose a calendar.", "Velg en kalender.")
	}
	if in.MatchPlan != "" && !slices.Contains(organisationPlans, in.MatchPlan) {
		f.Add("matchPlan", "Choose an organisation plan.", "Velg en organisasjonsplan.")
	}
	if in.MatchQueueID != nil && queueText(in.MatchQueueID) != queueText(cur.MatchQueueID) && !c.offersQueue(int64(*in.MatchQueueID)) {
		f.Add("matchQueueId", "Choose a queue.", "Velg en kø.")
	}
	// The last plan catches every ticket, so every ticket has a plan.
	if last := plans[len(plans)-1]; last.ID == cur.ID && !(in.Active && in.MatchPlan == "" && in.MatchQueueID == nil) {
		f.Add("active", "The last plan must be active and apply to every ticket.", "Den siste avtalen må være aktiv og gjelde alle saker.")
	}
	seen := map[string]bool{}
	for _, t := range in.Targets {
		if !contains(allPriorities, t.Priority) || seen[t.Priority] {
			f.Add("targets", "Send each priority once.", "Send hver prioritet én gang.")
			continue
		}
		seen[t.Priority] = true
		for _, m := range []struct {
			field string
			value int
		}{{"firstResponseMinutes", t.FirstResponseMinutes}, {"nextResponseMinutes", t.NextResponseMinutes}, {"resolutionMinutes", t.ResolutionMinutes}} {
			if m.value < 1 || m.value > maxTargetMinutes {
				f.Add("targets."+t.Priority+"."+m.field, "From 1 to 100 000 minutes.", "Fra 1 til 100 000 minutter.")
			}
		}
		if t.ResolutionMinutes >= 1 && t.FirstResponseMinutes > t.ResolutionMinutes {
			f.Add("targets."+t.Priority+".firstResponseMinutes", "The first response cannot be later than the resolution.", "Første svar kan ikke være senere enn løsningen.")
		}
	}
	if len(seen) != len(allPriorities) {
		f.Add("targets", "Send each priority once.", "Send hver prioritet én gang.")
	}
	return f.Err()
}

func queueText(id *int) string {
	if id == nil {
		return "any"
	}
	return strconv.Itoa(*id)
}

// updateSlaPlan saves one plan with its twelve targets.
func updateSlaPlan(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in slaPlanInput
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	cur, plans, err := c.slaPlan(id)
	if err != nil {
		return nil, err
	}
	if cur.Version != in.Version {
		return nil, &klar.Problem{Status: 409, Code: "conflict", Message: c.Say("Someone else changed this SLA plan. The current version is loaded.", "Noen andre har endret SLA-avtalen. Den nåværende versjonen er hentet."), Fields: map[string]string{}, Current: cur}
	}
	if err = c.validateSlaPlan(&in, cur, plans); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`UPDATE sla_plans SET name=?,calendar_id=?,match_plan=?,match_queue_id=?,active=?,version=version+1 WHERE id=?`,
		in.Name, in.CalendarID, in.MatchPlan, in.MatchQueueID, in.Active, id); err != nil {
		return nil, err
	}
	var changes []klar.Change
	changed := func(field, from, to string) {
		if from != to {
			changes = append(changes, klar.Change{Field: field, From: from, To: to})
		}
	}
	changed("name", cur.Name, in.Name)
	changed("matchPlan", cur.MatchPlan, in.MatchPlan)
	changed("matchQueue", queueText(cur.MatchQueueID), queueText(in.MatchQueueID))
	changed("active", strconv.FormatBool(cur.Active), strconv.FormatBool(in.Active))
	for _, t := range in.Targets {
		if _, err = c.DB.Exec(`UPDATE sla_targets SET first_response_minutes=?,next_response_minutes=?,resolution_minutes=? WHERE plan_id=? AND priority=?`,
			t.FirstResponseMinutes, t.NextResponseMinutes, t.ResolutionMinutes, id, t.Priority); err != nil {
			return nil, err
		}
		old, _ := cur.targetFor(t.Priority)
		changed(t.Priority+".firstResponse", strconv.Itoa(old.FirstResponseMinutes), strconv.Itoa(t.FirstResponseMinutes))
		changed(t.Priority+".nextResponse", strconv.Itoa(old.NextResponseMinutes), strconv.Itoa(t.NextResponseMinutes))
		changed(t.Priority+".resolution", strconv.Itoa(old.ResolutionMinutes), strconv.Itoa(t.ResolutionMinutes))
	}
	next, _, err := c.slaPlan(id)
	if err != nil {
		return nil, err
	}
	changed("calendar", cur.CalendarName, next.CalendarName)
	if err = c.Audit("sla.plan", "sla_plan", id, next.Name, changes); err != nil {
		return nil, err
	}
	return next, nil
}

// orderSlaPlans saves the order the plans are tried in: the first that matches wins, so the
// last one must match every ticket.
func orderSlaPlans(c *Ctx) (any, error) {
	var in struct {
		IDs []int `json:"ids"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	plans, err := loadSlaPlans(c.DB)
	if err != nil {
		return nil, err
	}
	byID := map[int]*SlaPlan{}
	for i := range plans {
		byID[plans[i].ID] = &plans[i]
	}
	var from, to []string
	for _, p := range plans {
		from = append(from, p.Name)
	}
	seen := map[int]bool{}
	for _, id := range in.IDs {
		if byID[id] == nil || seen[id] {
			return nil, c.Invalid("ids", "Every id is a plan, once.", "Hver id er en avtale, én gang.")
		}
		seen[id] = true
		to = append(to, byID[id].Name)
	}
	if len(in.IDs) != len(plans) {
		return nil, c.Invalid("ids", "Send every plan in the new order.", "Send alle avtalene i ny rekkefølge.")
	}
	if !byID[in.IDs[len(in.IDs)-1]].matchesAll() {
		return nil, c.Invalid("ids", "The last plan must be active and apply to every ticket.", "Den siste avtalen må være aktiv og gjelde alle saker.")
	}
	if slices.EqualFunc(in.IDs, plans, func(id int, p SlaPlan) bool { return p.ID == id }) {
		return c.asItIs(listSlaPlans(c))
	}
	for i, id := range in.IDs {
		if _, err = c.DB.Exec(`UPDATE sla_plans SET position=? WHERE id=?`, i+1, id); err != nil {
			return nil, err
		}
	}
	if err = c.Audit("sla.order", "sla_plan", int64(in.IDs[0]), "Changed the order of the SLA plans",
		[]klar.Change{{Field: "order", From: strings.Join(from, ", "), To: strings.Join(to, ", ")}}); err != nil {
		return nil, err
	}
	return listSlaPlans(c)
}

type calendarInput struct {
	Hours    []hoursJSON `json:"hours"`
	Holidays []Holiday   `json:"holidays"`
	Version  int         `json:"version"`
}

func (c *Ctx) calendarByID(id int64) (calendarJSON, error) {
	cal := calendarJSON{Hours: []hoursJSON{}, Holidays: []Holiday{}}
	err := c.DB.QueryRow(`SELECT id,name,zone,version FROM calendars WHERE id=?`, id).Scan(&cal.ID, &cal.Name, &cal.Zone, &cal.Version)
	if errors.Is(err, sql.ErrNoRows) {
		return cal, c.Fail(404, "notFound", "That calendar does not exist.", "Kalenderen finnes ikke.")
	}
	if err != nil {
		return cal, err
	}
	return cal, fillCalendar(c.DB, &cal)
}

func (c *Ctx) validateCalendar(in *calendarInput) error {
	f := c.Fields()
	if len(in.Hours) == 0 {
		f.Add("hours", "Open at least one day.", "Åpne minst én dag.")
	}
	slices.SortStableFunc(in.Hours, func(a, b hoursJSON) int {
		if a.Weekday != b.Weekday {
			return a.Weekday - b.Weekday
		}
		return a.OpenMinute - b.OpenMinute
	})
	for i, h := range in.Hours {
		key := fmt.Sprintf("hours.%d", h.Weekday)
		switch {
		case h.Weekday < 1 || h.Weekday > 7:
			f.Add("hours", "A weekday is 1 (Monday) to 7 (Sunday).", "En ukedag er 1 (mandag) til 7 (søndag).")
		case h.OpenMinute < 0 || h.CloseMinute > 1440 || h.OpenMinute >= h.CloseMinute:
			f.Add(key, "Closing must be after opening.", "Stengetid må være etter åpningstid.")
		case i > 0 && in.Hours[i-1].Weekday == h.Weekday && in.Hours[i-1].CloseMinute > h.OpenMinute:
			f.Add(key, "The periods of a day cannot overlap.", "Periodene på en dag kan ikke overlappe.")
		}
	}
	if len(in.Holidays) > 200 {
		f.Add("holidays", "At most 200 holidays.", "Høyst 200 fridager.")
	}
	seen := map[string]bool{}
	for i := range in.Holidays {
		h := &in.Holidays[i]
		h.Name = strings.TrimSpace(h.Name)
		if _, err := time.Parse("2006-01-02", h.Date); err != nil {
			f.Add("holidays", "A holiday needs a date.", "En fridag må ha en dato.")
			continue
		}
		if seen[h.Date] {
			f.Add("holidays."+h.Date, "This date is in the list twice.", "Datoen står to ganger i listen.")
		}
		seen[h.Date] = true
		if n := length(h.Name); n < 1 || n > 80 {
			f.Add("holidays."+h.Date, "Give the holiday a name of at most 80 characters.", "Gi fridagen et navn på høyst 80 tegn.")
		}
	}
	return f.Err()
}

// updateCalendar replaces the hours and the holidays of a calendar.
func updateCalendar(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in calendarInput
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	cur, err := c.calendarByID(id)
	if err != nil {
		return nil, err
	}
	if cur.Version != in.Version {
		return nil, &klar.Problem{Status: 409, Code: "conflict", Message: c.Say("Someone else changed this calendar. The current version is loaded.", "Noen andre har endret kalenderen. Den nåværende versjonen er hentet."), Fields: map[string]string{}, Current: cur}
	}
	if err = c.validateCalendar(&in); err != nil {
		return nil, err
	}
	for _, q := range []string{`DELETE FROM calendar_hours WHERE calendar_id=?`, `DELETE FROM holidays WHERE calendar_id=?`, `UPDATE calendars SET version=version+1 WHERE id=?`} {
		if _, err = c.DB.Exec(q, id); err != nil {
			return nil, err
		}
	}
	for _, h := range in.Hours {
		if _, err = c.DB.Exec(`INSERT INTO calendar_hours(calendar_id,weekday,open_minute,close_minute) VALUES(?,?,?,?)`, id, h.Weekday, h.OpenMinute, h.CloseMinute); err != nil {
			return nil, err
		}
	}
	for _, h := range in.Holidays {
		if _, err = c.DB.Exec(`INSERT INTO holidays(calendar_id,date,name) VALUES(?,?,?)`, id, h.Date, h.Name); err != nil {
			return nil, err
		}
	}
	next, err := c.calendarByID(id)
	if err != nil {
		return nil, err
	}
	if err = c.Audit("sla.calendar", "calendar", id, cur.Name, calendarChanges(cur, next)); err != nil {
		return nil, err
	}
	return next, nil
}

func calendarChanges(from, to calendarJSON) []klar.Change {
	var out []klar.Change
	hours := func(cal calendarJSON) string {
		var parts []string
		for _, h := range cal.Hours {
			parts = append(parts, fmt.Sprintf("%d %02d:%02d-%02d:%02d", h.Weekday, h.OpenMinute/60, h.OpenMinute%60, h.CloseMinute/60, h.CloseMinute%60))
		}
		return strings.Join(parts, ", ")
	}
	if a, b := hours(from), hours(to); a != b {
		out = append(out, klar.Change{Field: "hours", From: a, To: b})
	}
	only := func(a, b calendarJSON) string {
		var parts []string
		for _, h := range a.Holidays {
			if !slices.Contains(b.Holidays, h) {
				parts = append(parts, h.Date+" "+h.Name)
			}
		}
		return strings.Join(parts, ", ")
	}
	if a, b := only(from, to), only(to, from); a != b {
		out = append(out, klar.Change{Field: "holidays", From: a, To: b})
	}
	return out
}

// activeClocks reads what a recalculation can move, per active ticket, in id order. It
// covers every queue: a plan belongs to the desk, not to a queue.
func activeClocks(db DB) ([]int64, map[int64]string, error) {
	rows, err := db.Query(`SELECT t.id,t.sla_plan_id||'|'||t.first_response_due||'|'||t.next_response_due||'|'||t.resolution_due FROM tickets t WHERE ` + activeSQL + ` ORDER BY t.id`)
	if err != nil {
		return nil, nil, err
	}
	defer rows.Close()
	var ids []int64
	clocks := map[int64]string{}
	for rows.Next() {
		var id int64
		var clock string
		if err = rows.Scan(&id, &clock); err != nil {
			return nil, nil, err
		}
		ids = append(ids, id)
		clocks[id] = clock
	}
	return ids, clocks, rows.Err()
}

// recalculateCount answers the confirmation: how many tickets would be derived again.
func recalculateCount(c *Ctx) (any, error) {
	ids, _, err := activeClocks(c.DB)
	return map[string]any{"active": len(ids)}, err
}

// recalculateSLA chooses the plan of every active ticket again and derives its clocks from
// the plans and calendars as they are now.
func recalculateSLA(c *Ctx) (any, error) {
	ids, before, err := activeClocks(c.DB)
	if err != nil {
		return nil, err
	}
	env, err := loadSlaEnv(c.DB)
	if err != nil {
		return nil, err
	}
	for _, id := range ids {
		if err = applySLA(c.DB, env, id, c.Now(), slaChange{replan: true, who: userActor(c.User)}); err != nil {
			return nil, err
		}
	}
	_, after, err := activeClocks(c.DB)
	if err != nil {
		return nil, err
	}
	moved := 0
	for id, clock := range before {
		if after[id] != clock {
			moved++
		}
	}
	if moved == 0 {
		return c.asItIs(map[string]any{"active": len(ids), "changed": 0}, nil)
	}
	if err = c.Audit("sla.recalculate", "sla_plan", 0, fmt.Sprintf("Recalculated %d active tickets, %d got new due times", len(ids), moved), nil); err != nil {
		return nil, err
	}
	return map[string]any{"active": len(ids), "changed": moved}, nil
}

// nextOpen is the moment the calendar opens again; ok is false when it is open now, or
// never opens.
func (c *Calendar) nextOpen(now time.Time) (time.Time, bool) {
	y, m, d := now.In(c.loc).Date()
	for i := 0; i < maxDays; i++ {
		for _, seg := range c.daySegments(y, m, d+i) {
			if !seg[1].After(now) {
				continue
			}
			return seg[0], seg[0].After(now)
		}
	}
	return time.Time{}, false
}
