package main

import (
	"fmt"
	"time"
)

// SLA on tickets (plan section 3, "SLA rules"). Three clocks run on business minutes of the
// plan's calendar: first response (from creation to the first public agent message), next
// response (from each customer message to the next public agent message) and resolution
// (from creation to solved, paused while the desk waits on the customer). applySLA is the
// one function that derives the stored due times from a ticket's state; every handler that
// changes status, priority, queue or messages calls it, and nothing computes at read time
// except the remaining minutes of an answer.

// noClock is the sentinel of next_due_at and at_risk_at when no clock runs: it sorts last.
const noClock = "9999-12-31T00:00:00Z"

const activeSQL = `t.status IN ('new','open','pending')`

// slaEnv is the plans and calendars of one request, loaded once.
type slaEnv struct {
	plans []SlaPlan
	cals  map[int]*Calendar
}

func loadSlaEnv(db DB) (*slaEnv, error) {
	plans, err := loadSlaPlans(db)
	if err != nil {
		return nil, err
	}
	env := &slaEnv{plans: plans, cals: map[int]*Calendar{}}
	for _, p := range plans {
		if _, ok := env.cals[p.CalendarID]; ok {
			continue
		}
		cal, err := loadCalendar(db, p.CalendarID)
		if err != nil {
			return nil, err
		}
		env.cals[p.CalendarID] = cal
	}
	return env, nil
}

func (e *slaEnv) planByID(id int) *SlaPlan {
	for i := range e.plans {
		if e.plans[i].ID == id {
			return &e.plans[i]
		}
	}
	return nil
}

// SlaInfo is the sla object on every ticket.
type SlaInfo struct {
	State            string `json:"state"`
	Clock            string `json:"clock"`
	DueAt            *int64 `json:"dueAt"`
	RemainingMinutes int    `json:"remainingMinutes"`
	Running          bool   `json:"running"`
	PlanName         string `json:"planName"`
	CalendarName     string `json:"calendarName"`
	AsOf             int64  `json:"asOf"` // the server's moment of the answer, so the client counts down from it
	// ResumesAt is when a running clock moves again, while the plan's calendar is closed.
	ResumesAt *int64 `json:"resumesAt"`
	// PausedMinutes are the business minutes spent waiting for the customer, the present wait
	// included: the resolution time has moved, or will move, by them.
	PausedMinutes int `json:"pausedMinutes"`
}

// slaStored is what a ticket row keeps for its clocks; it does not go to the client.
type slaStored struct {
	planID                                         int
	pausedMinutes                                  int
	nextDueAt, atRiskAt, nextResponseDue, pausedAt string
	frBreached, resBreached, lastCust, lastAgent   string
}

func isPaused(status, waitingOn string) bool { return status == "pending" && waitingOn == "customer" }

// slaStateOf is the display state of a ticket. It mirrors slaWhere condition by condition
// (TestSlaWhereStates proves they agree): breached, atRisk, paused, ok while active; met or
// missed once solved or closed.
func slaStateOf(t *Ticket, now time.Time) string {
	n := stamp(now)
	if !activeStatuses[t.Status] {
		if t.st.frBreached != "" || t.st.resBreached != "" {
			return "missed"
		}
		return "met"
	}
	switch {
	case t.st.nextDueAt <= n || t.st.resBreached != "":
		return "breached"
	case t.st.atRiskAt <= n:
		return "atRisk"
	case isPaused(t.Status, t.WaitingOn):
		return "paused"
	}
	return "ok"
}

// slaWhere is the one SQL condition per display state, over the alias t of the ticket
// list. The list, the counts and the dashboard all use it.
func slaWhere(state string, now time.Time) (string, []any, bool) {
	n := stamp(now)
	broken := `(t.next_due_at<=? OR t.resolution_breached_at<>'')`
	switch state {
	case "breached":
		return `(` + activeSQL + ` AND ` + broken + `)`, []any{n}, true
	case "atRisk":
		return `(` + activeSQL + ` AND NOT ` + broken + ` AND t.at_risk_at<=?)`, []any{n, n}, true
	case "paused":
		return `(` + activeSQL + ` AND NOT ` + broken + ` AND t.at_risk_at>? AND t.status='pending' AND t.waiting_on='customer')`, []any{n, n}, true
	case "ok":
		return `(` + activeSQL + ` AND NOT ` + broken + ` AND t.at_risk_at>? AND NOT (t.status='pending' AND t.waiting_on='customer'))`, []any{n, n}, true
	case "met":
		return `(t.status IN ('solved','closed') AND t.first_response_breached_at='' AND t.resolution_breached_at='')`, nil, true
	case "missed":
		return `(t.status IN ('solved','closed') AND (t.first_response_breached_at<>'' OR t.resolution_breached_at<>''))`, nil, true
	}
	return "", nil, false
}

// fill sets awaiting and the sla object of a ticket scanned from the database.
func (e *slaEnv) fill(t *Ticket, now time.Time) {
	t.Awaiting = "customer"
	if t.Status == "new" || t.st.lastCust > t.st.lastAgent {
		t.Awaiting = "agent"
	}
	info := SlaInfo{State: slaStateOf(t, now), Clock: "resolution", AsOf: now.UnixMilli(), PausedMinutes: t.st.pausedMinutes}
	plan := e.planByID(t.st.planID)
	var cal *Calendar
	if plan != nil {
		info.PlanName = plan.Name
		cal = e.cals[plan.CalendarID]
		if cal != nil {
			info.CalendarName = cal.Name
			if t.st.pausedAt != "" && isPaused(t.Status, t.WaitingOn) {
				info.PausedMinutes += cal.minutesBetween(parseStamp(t.st.pausedAt), now)
			}
		}
	}
	switch {
	case !activeStatuses[t.Status]:
		info.DueAt = dueMillis(string(t.ResolutionDueAt))
	case isPaused(t.Status, t.WaitingOn) || t.st.nextDueAt == noClock:
		// no clock runs: no due time
	default:
		info.Running = true
		info.DueAt = dueMillis(t.st.nextDueAt)
		switch {
		case t.FirstRespondedAt == nil && t.st.nextDueAt == string(t.FirstResponseDueAt):
			info.Clock = "firstResponse"
		case t.st.nextResponseDue != "" && t.st.nextDueAt == t.st.nextResponseDue:
			info.Clock = "nextResponse"
		}
		due, err := time.Parse(timeLayout, t.st.nextDueAt)
		if cal != nil {
			if at, closed := cal.nextOpen(now); closed {
				v := at.UnixMilli()
				info.ResumesAt = &v
			}
		}
		if err == nil {
			switch {
			case cal == nil && due.After(now):
				info.RemainingMinutes = int(due.Sub(now) / time.Minute)
			case cal == nil:
				info.RemainingMinutes = -int(now.Sub(due) / time.Minute)
			case due.After(now):
				info.RemainingMinutes = cal.minutesBetween(now, due)
			default:
				info.RemainingMinutes = -cal.minutesBetween(due, now)
			}
		}
	}
	t.Sla = info
}

func dueMillis(stored string) *int64 {
	if stored == "" || stored == noClock {
		return nil
	}
	v := millis(stored)
	return &v
}

func parseStamp(s string) time.Time {
	t, _ := time.Parse(timeLayout, s)
	return t
}

// slaChange says what happened to a ticket before its clocks are derived again.
type slaChange struct {
	move      bool // the status moves to status / waitingOn
	status    string
	waitingOn string
	replan    bool // choose the plan again (a new ticket, or its queue changed)
	// who and cause are written on the ticket events this change makes (queues.go).
	who   actor
	cause string
	quiet bool // write no events: the seed and the backfill (history comes from the seed itself)
}

// applySLA reads a ticket's state, applies a status move (pause bookkeeping, the solved
// time, a reopen) and writes the three due times, next_due_at, at_risk_at and the breach
// stamps of clocks that have stopped. It is the only writer of those columns.
func applySLA(db DB, env *slaEnv, id int64, now time.Time, ch slaChange) error {
	var created, priority, orgPlan, status, waitingOn, firstResp, resolvedAt, pausedAt string
	var queueID, pausedMin, reopens int
	var s slaStored
	// "=+?" and not "=?": with a bare parameter SQLite plans this join again for every value, which
	// costs five times the read when the seed and the scheduler walk many tickets.
	err := db.QueryRow(`SELECT t.created_at,t.priority,t.queue_id,o.plan,t.status,t.waiting_on,COALESCE(t.first_responded_at,''),COALESCE(t.resolved_at,''),
	  t.last_customer_message_at,t.last_agent_message_at,t.sla_paused_at,t.sla_paused_minutes,t.sla_plan_id,t.first_response_breached_at,t.resolution_breached_at,t.reopen_count
	  FROM tickets t JOIN customers cu ON cu.id=t.customer_id JOIN organisations o ON o.id=cu.org_id WHERE t.id=+?`, id).
		Scan(&created, &priority, &queueID, &orgPlan, &status, &waitingOn, &firstResp, &resolvedAt, &s.lastCust, &s.lastAgent, &pausedAt, &pausedMin, &s.planID, &s.frBreached, &s.resBreached, &reopens)
	if err != nil {
		return err
	}
	plan := env.planByID(s.planID)
	if plan == nil || ch.replan {
		plan = choosePlan(env.plans, orgPlan, queueID)
	}
	if plan == nil {
		return fmt.Errorf("no active SLA plan for ticket %d", id)
	}
	cal := env.cals[plan.CalendarID]
	tg, ok := plan.targetFor(priority)
	if !ok {
		return fmt.Errorf("plan %q has no target for %s", plan.Name, priority)
	}
	n := stamp(now)
	statusSince, closedAt, resolvedDay := "", "", ""
	moved := false
	oldStatus, wasPaused := status, pausedAt != ""
	if ch.move {
		waiting := ""
		if ch.status == "pending" {
			waiting = ch.waitingOn
		}
		if ch.status != status || waiting != waitingOn {
			moved = true
		}
		// Leaving the pause adds the business minutes it lasted; entering it starts it.
		if pausedAt != "" && !isPaused(ch.status, waiting) {
			pausedMin += cal.minutesBetween(parseStamp(pausedAt), now)
			pausedAt = ""
		}
		if isPaused(ch.status, waiting) && pausedAt == "" {
			pausedAt = n
		}
		wasActive, nowActive := activeStatuses[status], activeStatuses[ch.status]
		switch {
		case !wasActive && nowActive: // a reopen: the time spent solved counts as paused
			if resolvedAt != "" {
				pausedMin += cal.minutesBetween(parseStamp(resolvedAt), now)
			}
			resolvedAt = ""
			reopens++
		case wasActive && !nowActive:
			resolvedAt = n
		}
		if !nowActive && resolvedAt == "" {
			resolvedAt = n
		}
		if ch.status == "closed" && status != "closed" {
			closedAt = n
		}
		if resolvedAt != "" {
			resolvedDay, _, _ = deriveDays(parseStamp(resolvedAt))
		}
		status, waitingOn = ch.status, waiting
		if moved {
			statusSince = n
		}
	}
	active := activeStatuses[status]
	paused := isPaused(status, waitingOn)
	createdT := parseStamp(created)
	firstDue := cal.addMinutes(createdT, tg.FirstResponseMinutes)
	resDue := cal.addMinutes(createdT, tg.ResolutionMinutes+pausedMin)
	fdS, rdS := stamp(firstDue), stamp(resDue)

	type clock struct{ due, risk time.Time }
	var running []clock
	nextResp := ""
	if active {
		if firstResp == "" {
			running = append(running, clock{firstDue, cal.atRiskAt(createdT, tg.FirstResponseMinutes, 0)})
		}
		if firstResp != "" && !paused && s.lastCust > s.lastAgent && s.lastCust > firstResp {
			start := parseStamp(s.lastCust)
			nd := cal.addMinutes(start, tg.NextResponseMinutes)
			nextResp = stamp(nd)
			running = append(running, clock{nd, cal.atRiskAt(start, tg.NextResponseMinutes, 0)})
		}
		if !paused {
			running = append(running, clock{resDue, cal.atRiskAt(createdT, tg.ResolutionMinutes, pausedMin)})
		}
	}
	nextDue, atRisk := noClock, noClock
	for i, c := range running {
		if i == 0 || stamp(c.due) < nextDue {
			nextDue, atRisk = stamp(c.due), stamp(c.risk)
		}
	}
	// A stopped clock that stopped after its due time is stamped; a running one is stamped
	// by the scheduler, and loses a stale stamp when its due time moved past now.
	fr, res := s.frBreached, s.resBreached
	switch {
	case firstResp != "":
		fr = ""
		if firstResp > fdS {
			fr = fdS
		}
	case !active && resolvedAt != "":
		fr = ""
		if resolvedAt > fdS {
			fr = fdS
		}
	case fr != "" && fdS > n:
		fr = ""
	}
	switch {
	case !active && resolvedAt != "":
		res = ""
		if resolvedAt > rdS {
			res = rdS
		}
	case active && !paused && res != "" && rdS > n:
		res = ""
	}
	if ch.move {
		if _, err = db.Exec(`UPDATE tickets SET status=?,waiting_on=?,sla_paused_at=?,sla_paused_minutes=?,reopen_count=?,resolved_at=NULLIF(?,''),resolved_day=?,
		  closed_at=CASE WHEN ?<>'' THEN ? ELSE closed_at END,status_since=CASE WHEN ?<>'' THEN ? ELSE status_since END,
		  csat_requested_at=CASE WHEN ?='solved' AND csat_requested_at='' THEN ? ELSE csat_requested_at END WHERE id=?`,
			status, waitingOn, pausedAt, pausedMin, reopens, resolvedAt, resolvedDay, closedAt, closedAt, statusSince, statusSince, status, n, id); err != nil {
			return err
		}
	}
	if _, err = db.Exec(`UPDATE tickets SET sla_plan_id=?,first_response_due=?,next_response_due=?,resolution_due=?,next_due_at=?,at_risk_at=?,
	  first_response_breached_at=?,resolution_breached_at=? WHERE id=?`, plan.ID, fdS, nextResp, rdS, nextDue, atRisk, fr, res, id); err != nil {
		return err
	}
	// The ticket's history (ticket_events): what this change did to status and clocks.
	var events [][3]string
	if ch.move && status != oldStatus {
		events = append(events, [3]string{"status", oldStatus, status})
	}
	if ch.move && !wasPaused && pausedAt != "" {
		events = append(events, [3]string{"sla.paused", "", "resolution"})
	}
	if ch.move && wasPaused && pausedAt == "" {
		events = append(events, [3]string{"sla.resumed", "", "resolution"})
	}
	if s.frBreached == "" && fr != "" {
		events = append(events, [3]string{"sla.breached", "", "firstResponse"})
	}
	if s.resBreached == "" && res != "" {
		events = append(events, [3]string{"sla.breached", "", "resolution"})
	}
	for _, e := range events {
		if ch.quiet {
			break
		}
		if err = addEvent(db, id, now, ch.who, e[0], e[1], e[2], ch.cause); err != nil {
			return err
		}
	}
	return nil
}

var osloZone = func() *time.Location {
	loc, err := time.LoadLocation("Europe/Oslo")
	if err != nil {
		return time.UTC
	}
	return loc
}()

// deriveDays is the Oslo calendar day, hour and weekday (Monday 1) of a moment: the
// buckets every report and chart group by (plan section 3).
func deriveDays(t time.Time) (day string, hour, weekday int) {
	l := t.In(osloZone)
	return l.Format("2006-01-02"), l.Hour(), isoWeekday(l)
}

// ---- preview ----

func slaPreview(c *Ctx) (any, error) {
	f := c.Fields()
	var orgPlan string
	cust, err := parseID(c.Param("customer"))
	if err != nil || c.DB.QueryRow(`SELECT o.plan FROM customers cu JOIN organisations o ON o.id=cu.org_id WHERE cu.id=?`, cust).Scan(&orgPlan) != nil {
		f.Add("customer", "Choose a customer.", "Velg en kunde.")
	}
	queue, err := parseID(c.Param("queue"))
	if err != nil || !exists(c.DB, `SELECT COUNT(*) FROM queues WHERE id=?`, queue) {
		f.Add("queue", "Choose a queue.", "Velg en kø.")
	}
	priority, channel := c.Param("priority"), c.Param("channel")
	if !contains(allPriorities, priority) {
		f.Add("priority", "Choose low, normal, high or urgent.", "Velg low, normal, high eller urgent.")
	}
	if channel == "" {
		channel = "email"
	}
	if !contains(allChannels, channel) {
		f.Add("channel", "Choose email, web, chat or phone.", "Velg email, web, chat eller phone.")
	}
	if err := f.Err(); err != nil {
		return nil, err
	}
	env, err := loadSlaEnv(c.DB)
	if err != nil {
		return nil, err
	}
	plan := choosePlan(env.plans, orgPlan, int(queue))
	if plan == nil {
		return nil, c.Fail(404, "notFound", "No SLA plan applies.", "Ingen SLA-avtale gjelder.")
	}
	tg, _ := plan.targetFor(priority)
	cal := env.cals[plan.CalendarID]
	met := channel == "phone" || channel == "chat"
	out := map[string]any{
		"planId": plan.ID, "planName": plan.Name, "calendar": cal.Name,
		"firstResponseMinutes": tg.FirstResponseMinutes, "nextResponseMinutes": tg.NextResponseMinutes, "resolutionMinutes": tg.ResolutionMinutes,
		"firstResponseMet": met, "firstResponseDueAt": nil,
		"resolutionDueAt": cal.addMinutes(c.Now(), tg.ResolutionMinutes).UnixMilli(),
	}
	if !met {
		out["firstResponseDueAt"] = cal.addMinutes(c.Now(), tg.FirstResponseMinutes).UnixMilli()
	}
	return out, nil
}

// ---- the display zone ----

type zoneEra struct {
	StartMinutes int64 `json:"startMinutes"`
	Offset       int   `json:"offset"`
}

// zoneAnswer is the desk's display zone for the years today-2 to today+1, in the shape of
// Time.customZone: the offset before the first change and the changes, newest first.
func zoneAnswer(now time.Time) map[string]any {
	t := time.Date(now.Year()-2, 1, 1, 0, 0, 0, 0, osloZone)
	end := time.Date(now.Year()+2, 1, 1, 0, 0, 0, 0, osloZone)
	_, off := t.Zone()
	first, prev := off, off
	eras := []zoneEra{}
	// Clock changes fall on whole UTC hours, so an hourly scan finds each one exactly.
	for ; t.Before(end); t = t.Add(time.Hour) {
		if _, o := t.Zone(); o != prev {
			eras = append([]zoneEra{{t.Unix() / 60, o / 60}}, eras...)
			prev = o
		}
	}
	return map[string]any{"name": osloZone.String(), "defaultOffset": first / 60, "eras": eras}
}
