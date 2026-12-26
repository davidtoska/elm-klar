package main

import (
	"database/sql"
	"errors"
	"fmt"
	"strings"
	"time"
)

// The term calendar (S32): holidays, exams and events, and the no-school rule of 3.2. A day marked
// "no school" cancels its lessons and remembers what they were; taking the mark away sets exactly
// those lessons back. A day with a register taken cannot be marked.

// maxEventDays is the longest event; a year is a typing mistake.
const maxEventDays = 120

// calendarSQL (migration 14) remembers what a lesson was before a no-school day cancelled it.
const calendarSQL = `ALTER TABLE lessons ADD COLUMN status_before TEXT NOT NULL DEFAULT '';
CREATE INDEX lessons_calendar_event ON lessons(calendar_event_id) WHERE calendar_event_id IS NOT NULL;
`

var eventKinds = []string{"holiday", "exam", "event", "parents", "deadline"}

type calendarEvent struct {
	ID          int64  `json:"id"`
	Version     int64  `json:"version"`
	Title       string `json:"title"`
	Kind        string `json:"kind"`
	From        string `json:"fromDate"`
	To          string `json:"toDate"`
	StartsMin   *int   `json:"startsMin"`
	EndsMin     *int   `json:"endsMin"`
	NoSchool    bool   `json:"noSchool"`
	Audience    string `json:"audience"`
	Description string `json:"description"`
}

func (c *Ctx) loadEvent(id int64) (calendarEvent, error) {
	var e calendarEvent
	err := c.DB.QueryRow(`SELECT id,version,title,kind,from_date,to_date,starts_min,ends_min,no_school,audience,description FROM calendar_events WHERE id=?`, id).
		Scan(&e.ID, &e.Version, &e.Title, &e.Kind, &e.From, &e.To, &e.StartsMin, &e.EndsMin, &e.NoSchool, &e.Audience, &e.Description)
	if errors.Is(err, sql.ErrNoRows) {
		return e, c.NotFound()
	}
	return e, err
}

func (c *Ctx) validateEvent(e *calendarEvent) error {
	v := c.Fields()
	e.Title, e.Description = strings.TrimSpace(e.Title), strings.TrimSpace(e.Description)
	if n := len([]rune(e.Title)); n == 0 || n > 120 {
		v.Add("title", "Give a title of at most 120 characters.", "Oppgi en tittel på høyst 120 tegn.")
	}
	if len([]rune(e.Description)) > 1000 {
		v.Add("description", "At most 1000 characters.", "Høyst 1000 tegn.")
	}
	if !contains(eventKinds, e.Kind) {
		v.Add("kind", "Choose a kind.", "Velg en type.")
	}
	if e.Audience != "all" && e.Audience != "staff" {
		v.Add("audience", "Choose who it is for.", "Velg hvem den gjelder.")
	}
	a, errA := time.Parse("2006-01-02", e.From)
	b, errB := time.Parse("2006-01-02", e.To)
	if errA != nil {
		v.Add("fromDate", "Give the first day.", "Oppgi første dag.")
	}
	if errB != nil {
		v.Add("toDate", "Give the last day.", "Oppgi siste dag.")
	}
	if errA == nil && errB == nil {
		if b.Before(a) {
			v.Add("toDate", "The last day is before the first.", "Siste dag er før første.")
		} else if int(b.Sub(a).Hours()/24)+1 > maxEventDays {
			v.Add("toDate", fmt.Sprintf("At most %d days in one event.", maxEventDays), fmt.Sprintf("Høyst %d dager i én hendelse.", maxEventDays))
		}
	}
	minute := func(m *int) bool { return m == nil || *m >= 0 && *m < 24*60 }
	switch {
	case !minute(e.StartsMin):
		v.Add("startsMin", "Give a time of day.", "Oppgi et klokkeslett.")
	case !minute(e.EndsMin):
		v.Add("endsMin", "Give a time of day.", "Oppgi et klokkeslett.")
	case e.StartsMin == nil && e.EndsMin != nil:
		v.Add("startsMin", "Give the start as well.", "Oppgi også starten.")
	case e.StartsMin != nil && e.EndsMin != nil && e.From == e.To && *e.EndsMin <= *e.StartsMin:
		v.Add("endsMin", "The end is not after the start.", "Slutten er ikke etter starten.")
	}
	if e.NoSchool && e.StartsMin != nil {
		v.Add("noSchool", "A no-school day lasts the whole day: leave the times empty.", "En skolefri dag varer hele dagen: la klokkeslettene stå tomme.")
	}
	return v.Err()
}

// lessonsTouched counts what saving the event would do: the lessons it cancels, those it gives back
// (event id 0 is a new event) and the registers that stop it.
func (c *Ctx) lessonsTouched(id int64, e calendarEvent) (cancels, restores, registers int, err error) {
	if e.NoSchool {
		if err = c.DB.QueryRow(`SELECT count(*) FROM lessons WHERE date BETWEEN ? AND ? AND status<>'cancelled'`, e.From, e.To).Scan(&cancels); err != nil {
			return
		}
		if err = c.DB.QueryRow(`SELECT count(*) FROM lessons WHERE date BETWEEN ? AND ? AND register_status='taken'`, e.From, e.To).Scan(&registers); err != nil {
			return
		}
	}
	err = c.DB.QueryRow(`SELECT count(*) FROM lessons l WHERE l.calendar_event_id=? AND NOT (? AND l.date BETWEEN ? AND ?)
		AND NOT EXISTS (SELECT 1 FROM calendar_events o WHERE o.id<>? AND o.no_school=1 AND l.date BETWEEN o.from_date AND o.to_date)`,
		id, e.NoSchool, e.From, e.To, id).Scan(&restores)
	return
}

// applyNoSchool makes the lessons follow the event as it is now saved. A lesson another no-school day
// also covers goes over to that one instead of coming back.
func (c *Ctx) applyNoSchool(id int64, e calendarEvent) (map[string]any, error) {
	cancels, restores, registers, err := c.lessonsTouched(id, e)
	if err != nil {
		return nil, err
	}
	if registers > 0 {
		return nil, c.Fail(409, "registersTaken",
			fmt.Sprintf("%d lessons on these days have a register, so the days cannot be marked as no school.", registers),
			fmt.Sprintf("%d timer disse dagene har ført oppmøte, så dagene kan ikke merkes som skolefri.", registers))
	}
	out := `l.calendar_event_id=? AND NOT (? AND l.date BETWEEN ? AND ?)`
	if _, err = c.DB.Exec(`UPDATE lessons AS l SET calendar_event_id=(SELECT o.id FROM calendar_events o WHERE o.id<>? AND o.no_school=1 AND l.date BETWEEN o.from_date AND o.to_date ORDER BY o.id LIMIT 1), version=version+1 WHERE `+out+`
		AND EXISTS (SELECT 1 FROM calendar_events o WHERE o.id<>? AND o.no_school=1 AND l.date BETWEEN o.from_date AND o.to_date)`,
		id, id, e.NoSchool, e.From, e.To, id); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`UPDATE lessons AS l SET status=CASE WHEN status_before='' THEN 'scheduled' ELSE status_before END,
		status_before='',cancel_reason='',calendar_event_id=NULL,version=version+1 WHERE `+out, id, e.NoSchool, e.From, e.To); err != nil {
		return nil, err
	}
	if e.NoSchool {
		if _, err = c.DB.Exec(`UPDATE lessons SET status_before=status,status='cancelled',cancel_reason=?,calendar_event_id=?,version=version+1
			WHERE date BETWEEN ? AND ? AND status<>'cancelled'`, e.Title, id, e.From, e.To); err != nil {
			return nil, err
		}
	}
	return map[string]any{"lessonsCancelled": cancels, "lessonsRestored": restores}, nil
}

// calendarPreview answers what a save or a removal would do to the lessons, for the question before it.
func (s *Server) calendarPreview(c *Ctx) (any, error) {
	var in calendarEvent
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if in.NoSchool {
		if err := c.validateEvent(&in); err != nil {
			return nil, err
		}
	}
	cancels, restores, registers, err := c.lessonsTouched(in.ID, in)
	if err != nil {
		return nil, err
	}
	return map[string]any{"cancels": cancels, "restores": restores, "registers": registers}, nil
}

func (s *Server) calendarCreate(c *Ctx) (any, error) {
	var in calendarEvent
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if err := c.validateEvent(&in); err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`INSERT INTO calendar_events(title,kind,from_date,to_date,starts_min,ends_min,no_school,audience,description) VALUES(?,?,?,?,?,?,?,?,?)`,
		in.Title, in.Kind, in.From, in.To, in.StartsMin, in.EndsMin, in.NoSchool, in.Audience, in.Description)
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	c.Status = 201
	return c.eventSaved("calendar.create", id, "added")
}

func (s *Server) calendarUpdate(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in calendarEvent
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	before, err := c.loadEvent(id)
	if err != nil {
		return nil, err
	}
	if in.Version < 1 {
		return nil, c.Invalid("version", "Send the version you read.", "Send versjonen du leste.")
	}
	if err = c.validateEvent(&in); err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`UPDATE calendar_events SET title=?,kind=?,from_date=?,to_date=?,starts_min=?,ends_min=?,no_school=?,audience=?,description=?,version=version+1 WHERE id=? AND version=?`,
		in.Title, in.Kind, in.From, in.To, in.StartsMin, in.EndsMin, in.NoSchool, in.Audience, in.Description, id, in.Version)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return nil, conflictOf(c, "event", before)
	}
	return c.eventSaved("calendar.update", id, "changed")
}

// eventSaved applies the lesson rule to the event as saved, audits it and answers it with the counts.
func (c *Ctx) eventSaved(action string, id int64, verb string) (any, error) {
	e, err := c.loadEvent(id)
	if err != nil {
		return nil, err
	}
	out, err := c.applyNoSchool(id, e)
	if err != nil {
		return nil, err
	}
	summary := fmt.Sprintf("%s %s, %s to %s", e.Title, verb, e.From, e.To)
	if err = c.Audit(action, "calendar_event", id, summary, map[string]any{"event": e, "lessons": out}); err != nil {
		return nil, err
	}
	out["event"] = e
	return out, nil
}

func (s *Server) calendarDelete(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in struct {
		Version int64 `json:"version"`
	}
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	e, err := c.loadEvent(id)
	if err != nil {
		return nil, err
	}
	if in.Version != e.Version {
		return nil, changedFirst(c, "event", e)
	}
	gone := e
	gone.NoSchool = false
	out, err := c.applyNoSchool(id, gone)
	if err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`DELETE FROM calendar_events WHERE id=?`, id); err != nil {
		return nil, err
	}
	if err = c.Audit("calendar.delete", "calendar_event", id, fmt.Sprintf("%s removed, %s to %s", e.Title, e.From, e.To), map[string]any{"event": e, "lessons": out}); err != nil {
		return nil, err
	}
	return out, nil
}
