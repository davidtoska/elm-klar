package main

import (
	"database/sql"
	"errors"
	"net/http"
	"strconv"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// The shift plan (X3): who works in a queue, and when. Everyone who reads tickets sees the
// plan of the queues they may see; a team lead changes it. Round robin gives a ticket to
// somebody on shift before anybody else (pickRoundRobin). Days are the desk's own (Oslo).

const (
	minShift = 15 * time.Minute
	maxShift = 12 * time.Hour
)

// Shift is one person's working period in one queue.
type Shift struct {
	ID       int64  `json:"id"`
	QueueID  int64  `json:"queueId"`
	AgentID  int64  `json:"agentId"`
	Agent    string `json:"agent"`
	StartsAt moment `json:"startsAt"`
	EndsAt   moment `json:"endsAt"`
	Version  int    `json:"version"`
}

const shiftColumns = `s.id,s.queue_id,s.agent_id,u.name,s.starts_at,s.ends_at,s.version FROM shifts s JOIN users u ON u.id=s.agent_id`

func scanShift(row interface{ Scan(...any) error }) (Shift, error) {
	var s Shift
	err := row.Scan(&s.ID, &s.QueueID, &s.AgentID, &s.Agent, &s.StartsAt, &s.EndsAt, &s.Version)
	return s, err
}

func readShifts(db DB, where string, args ...any) ([]Shift, error) {
	rows, err := db.Query(`SELECT `+shiftColumns+` WHERE `+where+` ORDER BY s.starts_at,u.name,s.id`, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []Shift{}
	for rows.Next() {
		s, err := scanShift(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, s)
	}
	return out, rows.Err()
}

// planScope reads ?queue= and ?date=. Without them: the first queue the person is a member
// of (else the first they see), and today.
func (c *Ctx) planScope() (int64, time.Time, error) {
	day := localDay(c.Now())
	if text := c.Param("date"); text != "" {
		d, err := time.ParseInLocation("2006-01-02", text, osloZone)
		if err != nil || d.Year() < 2000 || d.Year() > 2100 {
			return 0, day, c.Invalid("date", "Use a date such as 2026-12-24.", "Bruk en dato som 2026-12-24.")
		}
		day = d
	}
	var queue int64
	if text := c.Param("queue"); text != "" {
		var err error
		if queue, err = strconv.ParseInt(text, 10, 64); err != nil {
			return 0, day, c.Invalid("queue", "Choose a queue.", "Velg en kø.")
		}
	} else {
		err := c.DB.QueryRow(`SELECT q.id FROM queues q LEFT JOIN queue_members m ON m.queue_id=q.id AND m.user_id=? WHERE `+c.visibleQueues()+` ORDER BY m.user_id IS NULL,q.id LIMIT 1`, c.User.ID).Scan(&queue)
		if err != nil && !errors.Is(err, sql.ErrNoRows) {
			return 0, day, err
		}
	}
	if err := c.seenQueue(queue); err != nil {
		return 0, day, err
	}
	return queue, day.In(osloZone), nil
}

// seenQueue is a 404 for a queue that does not exist or that the person may not know exists.
func (c *Ctx) seenQueue(id int64) error {
	if !c.queueVisible(id) || !exists(c.DB, `SELECT COUNT(*) FROM queues WHERE id=?`, id) {
		return c.Fail(404, "notFound", "That queue does not exist.", "Køen finnes ikke.")
	}
	return nil
}

// listShifts is GET /shifts?queue=&date=: the week (Monday to Sunday) of the date, with the
// people who may have shifts in the queue and those who have one that week.
func listShifts(c *Ctx) (any, error) {
	queue, day, err := c.planScope()
	if err != nil {
		return nil, err
	}
	monday := day.AddDate(0, 0, 1-isoWeekday(day))
	next := monday.AddDate(0, 0, 7)
	shifts, err := readShifts(c.DB, `s.queue_id=? AND s.starts_at<? AND s.ends_at>?`, queue, stamp(next), stamp(monday))
	if err != nil {
		return nil, err
	}
	type person struct {
		ID   int64  `json:"id"`
		Name string `json:"name"`
	}
	rows, err := c.DB.Query(`SELECT u.id,u.name FROM users u WHERE
	  (u.active=1 AND u.role_name<>'observer' AND u.id IN (SELECT user_id FROM queue_members WHERE queue_id=?))
	  OR u.id IN (SELECT agent_id FROM shifts WHERE queue_id=? AND starts_at<? AND ends_at>?) ORDER BY u.name,u.id`, queue, queue, stamp(next), stamp(monday))
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	agents := []person{}
	for rows.Next() {
		var p person
		if err = rows.Scan(&p.ID, &p.Name); err != nil {
			return nil, err
		}
		agents = append(agents, p)
	}
	return map[string]any{"queueId": queue, "from": monday.Format("2006-01-02"), "to": next.AddDate(0, 0, -1).Format("2006-01-02"), "agents": agents, "shifts": shifts}, rows.Err()
}

// Gap is a part of the opening hours with nobody on shift.
type Gap struct {
	StartsAt moment `json:"startsAt"`
	EndsAt   moment `json:"endsAt"`
}

// shiftCoverage is GET /shifts/coverage?queue=&date=: how many people work that day, and the
// opening hours nobody covers. The hours are those of the queue's own SLA plan, or of the
// last plan, which is the one for customers no other plan is for.
func shiftCoverage(c *Ctx) (any, error) {
	queue, day, err := c.planScope()
	if err != nil {
		return nil, err
	}
	next := day.AddDate(0, 0, 1)
	shifts, err := readShifts(c.DB, `s.queue_id=? AND s.starts_at<? AND s.ends_at>?`, queue, stamp(next), stamp(day))
	if err != nil {
		return nil, err
	}
	people := map[int64]bool{}
	for _, s := range shifts {
		people[s.AgentID] = true
	}
	var calendar int
	gaps := []Gap{}
	open := false
	err = c.DB.QueryRow(`SELECT calendar_id FROM sla_plans WHERE active=1 AND (match_queue_id=? OR match_queue_id IS NULL) ORDER BY match_queue_id IS NULL,position DESC LIMIT 1`, queue).Scan(&calendar)
	if err != nil && !errors.Is(err, sql.ErrNoRows) {
		return nil, err
	}
	if err == nil {
		cal, err := loadCalendar(c.DB, calendar)
		if err != nil {
			return nil, err
		}
		for _, seg := range cal.daySegments(day.Year(), day.Month(), day.Day()) {
			open = true
			gaps = append(gaps, uncovered(seg[0], seg[1], shifts)...)
		}
	}
	return map[string]any{"date": day.Format("2006-01-02"), "agents": len(people), "open": open, "gaps": gaps}, nil
}

// uncovered answers the parts of [from, to) that no shift covers. The shifts come in the
// order of their start.
func uncovered(from, to time.Time, shifts []Shift) []Gap {
	out := []Gap{}
	for _, s := range shifts {
		start, end := fromMillis(millis(string(s.StartsAt))), fromMillis(millis(string(s.EndsAt)))
		if !end.After(from) || !start.Before(to) {
			continue
		}
		if start.After(from) {
			out = append(out, Gap{moment(stamp(from)), moment(stamp(start))})
		}
		from = end
	}
	if from.Before(to) {
		out = append(out, Gap{moment(stamp(from)), moment(stamp(to))})
	}
	return out
}

type shiftInput struct {
	QueueID  int64 `json:"queueId"`
	AgentID  int64 `json:"agentId"`
	StartsAt int64 `json:"startsAt"`
	EndsAt   int64 `json:"endsAt"`
	Version  int   `json:"version"`
}

func (c *Ctx) checkShift(in *shiftInput, id int64) error {
	if err := c.seenQueue(in.QueueID); err != nil {
		return err
	}
	f := c.Fields()
	start, end := fromMillis(in.StartsAt), fromMillis(in.EndsAt)
	switch length := end.Sub(start); {
	case start.Year() < 2000 || start.Year() > 2100:
		f.Add("startsAt", "Choose when the shift starts.", "Velg når vakten starter.")
	case length < minShift:
		f.Add("endsAt", "A shift is at least 15 minutes.", "En vakt er minst 15 minutter.")
	case length > maxShift:
		f.Add("endsAt", "A shift is at most 12 hours.", "En vakt er høyst 12 timer.")
	}
	if !exists(c.DB, `SELECT COUNT(*) FROM users u JOIN queue_members m ON m.user_id=u.id WHERE u.id=? AND m.queue_id=? AND u.active=1 AND u.role_name<>'observer'`, in.AgentID, in.QueueID) {
		f.Add("agentId", "Choose an active member of the queue.", "Velg et aktivt medlem av køen.")
	} else {
		others, err := readShifts(c.DB, `s.agent_id=? AND s.id<>? AND s.starts_at<? AND s.ends_at>?`, in.AgentID, id, stamp(end), stamp(start))
		if err != nil {
			return err
		}
		if len(others) > 0 {
			c.addClash(f, others[0], start)
		}
	}
	return f.Err()
}

// addClash says which shift is in the way: its queue, unless this person may not see that one,
// and its times, with the date when it starts on another day.
func (c *Ctx) addClash(f *klar.Fields, other Shift, start time.Time) {
	from, to := fromMillis(millis(string(other.StartsAt))).In(osloZone), fromMillis(millis(string(other.EndsAt))).In(osloZone)
	times := from.Format("15:04") + "–" + to.Format("15:04")
	en, nb := times, times
	if from.Format("2006-01-02") != start.In(osloZone).Format("2006-01-02") {
		en, nb = from.Format("2006-01-02 ")+times, from.Format("02.01.2006 ")+times
	}
	queueEn, queueNb := "a restricted queue", "en begrenset kø"
	if c.queueVisible(other.QueueID) {
		queueEn = c.queueName(other.QueueID)
		queueNb = queueEn
	}
	f.Add("agentId", "This person has another shift at that time: "+queueEn+", "+en+".", "Personen har en annen vakt på det tidspunktet: "+queueNb+", "+nb+".")
}

func (c *Ctx) shift(id int64) (Shift, error) {
	s, err := scanShift(c.DB.QueryRow(`SELECT `+shiftColumns+` WHERE s.id=?`, id))
	if errors.Is(err, sql.ErrNoRows) || (err == nil && !c.queueVisible(s.QueueID)) {
		return s, c.Fail(404, "notFound", "That shift does not exist.", "Vakten finnes ikke.")
	}
	return s, err
}

func shiftSummary(s Shift) string {
	start, end := fromMillis(millis(string(s.StartsAt))).In(osloZone), fromMillis(millis(string(s.EndsAt))).In(osloZone)
	return s.Agent + ", " + start.Format("2006-01-02 15:04") + "-" + end.Format("15:04")
}

func createShift(c *Ctx) (any, error) {
	var in shiftInput
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if err := c.checkShift(&in, 0); err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`INSERT INTO shifts(queue_id,agent_id,starts_at,ends_at) VALUES(?,?,?,?)`, in.QueueID, in.AgentID, stamp(fromMillis(in.StartsAt)), stamp(fromMillis(in.EndsAt)))
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	s, err := c.shift(id)
	if err != nil {
		return nil, err
	}
	c.Status = http.StatusCreated
	return s, c.Audit("shift.create", "shift", id, shiftSummary(s), nil)
}

// updateShift moves a shift in time or to somebody else; it stays in its queue.
func updateShift(c *Ctx) (any, error) {
	before, in, err := c.shiftOfPath()
	if err != nil {
		return nil, err
	}
	if in.Version != before.Version {
		return nil, &klar.Problem{Status: 409, Code: "conflict", Fields: map[string]string{},
			Message: c.Say("Somebody else changed this shift. The plan now shows their change.", "Noen andre endret vakten. Planen viser nå endringen deres.")}
	}
	in.QueueID = before.QueueID
	if err = c.checkShift(&in, before.ID); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`UPDATE shifts SET agent_id=?,starts_at=?,ends_at=?,version=version+1 WHERE id=?`, in.AgentID, stamp(fromMillis(in.StartsAt)), stamp(fromMillis(in.EndsAt)), before.ID); err != nil {
		return nil, err
	}
	after, err := c.shift(before.ID)
	if err != nil {
		return nil, err
	}
	return after, c.Audit("shift.update", "shift", before.ID, shiftSummary(after), changesOf([][3]string{{"shift", shiftSummary(before), shiftSummary(after)}}))
}

func (c *Ctx) shiftOfPath() (Shift, shiftInput, error) {
	var in shiftInput
	id, err := c.PathID("id")
	if err != nil {
		return Shift{}, in, err
	}
	s, err := c.shift(id)
	if err != nil {
		return s, in, err
	}
	return s, in, c.Decode(&in)
}

func deleteShift(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	s, err := c.shift(id)
	if err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`DELETE FROM shifts WHERE id=?`, id); err != nil {
		return nil, err
	}
	return map[string]any{"ok": true}, c.Audit("shift.delete", "shift", id, shiftSummary(s), nil)
}

func init() {
	extraSeedAreas = append(extraSeedAreas, seedArea{"shifts", 1, seedShifts})
}

// seedShifts plans last week, this week and the next two: each person works Monday to
// Friday in one of their queues, eight hours from 8, 9 or 10, with a day off now and then.
func seedShifts(db DB, now time.Time, _ seedSize) error {
	rows, err := db.Query(`SELECT m.user_id,m.queue_id FROM queue_members m JOIN users u ON u.id=m.user_id WHERE u.active=1 AND u.role_name<>'observer' ORDER BY m.user_id,m.queue_id`)
	if err != nil {
		return err
	}
	queues := map[int64][]int64{}
	people := []int64{}
	for rows.Next() {
		var user, queue int64
		if err = rows.Scan(&user, &queue); err != nil {
			rows.Close()
			return err
		}
		if queues[user] == nil {
			people = append(people, user)
		}
		queues[user] = append(queues[user], queue)
	}
	if err = rows.Close(); err != nil {
		return err
	}
	today := localDay(now).In(osloZone)
	monday := today.AddDate(0, 0, -6-isoWeekday(today))
	for i, user := range people {
		queue := queues[user][i%len(queues[user])]
		for week := 0; week < 4; week++ {
			for day := 0; day < 5; day++ {
				if (i*3+week*5+day)%11 == 0 {
					continue
				}
				y, m, d := monday.AddDate(0, 0, week*7+day).Date()
				start := time.Date(y, m, d, 8+(i/len(queues[user]))%3, 0, 0, 0, osloZone)
				if _, err = db.Exec(`INSERT INTO shifts(queue_id,agent_id,starts_at,ends_at) VALUES(?,?,?,?)`, queue, user, stamp(start), stamp(start.Add(8*time.Hour))); err != nil {
					return err
				}
			}
		}
	}
	return nil
}
