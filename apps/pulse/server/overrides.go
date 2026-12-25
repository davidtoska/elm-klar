package main

import (
	"database/sql"
	"errors"
	"time"
	"unicode/utf8"
)

// Overrides (plan 3.2, 6.1): one person takes a stretch of a schedule. Invariant O1: two overrides of
// one schedule never overlap. An engineer may create one only when they take the shift themselves or
// give away a stretch where they are scheduled for the whole span; lead (own team) and admin may create any.

type overrideOut struct {
	ID         int64      `json:"id"`
	ScheduleID int64      `json:"scheduleId"`
	User       *personOut `json:"user"`
	StartsAt   int64      `json:"startsAt"`
	EndsAt     int64      `json:"endsAt"`
	Reason     string     `json:"reason"`
	CreatedBy  *personOut `json:"createdBy"`
	Version    int        `json:"version"`
}

type overrideBody struct {
	UserID   int64  `json:"userId"`
	StartsAt int64  `json:"startsAt"`
	EndsAt   int64  `json:"endsAt"`
	Reason   string `json:"reason"`
	Version  int    `json:"version"`
}

const overrideColumns = `id,schedule_id,user_id,starts_at,ends_at,reason,created_by,version`

type overrideRow struct {
	overrideOut
	userID, createdBy int64
}

func scanOverride(r interface{ Scan(...any) error }, names userNames) (overrideRow, error) {
	var o overrideRow
	var a, b string
	err := r.Scan(&o.ID, &o.ScheduleID, &o.userID, &a, &b, &o.Reason, &o.createdBy, &o.Version)
	o.StartsAt, o.EndsAt = stampMillis(a), stampMillis(b)
	o.User, o.CreatedBy = names.person(o.userID), names.person(o.createdBy)
	return o, err
}

func (c *Ctx) overridesQuery(names userNames, where string, args ...any) ([]overrideOut, error) {
	rows, err := c.DB.Query(`SELECT `+overrideColumns+` FROM overrides WHERE `+where+` ORDER BY starts_at,id`, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []overrideOut{}
	for rows.Next() {
		o, err := scanOverride(rows, names)
		if err != nil {
			return nil, err
		}
		out = append(out, o.overrideOut)
	}
	return out, rows.Err()
}

// overridesOf lists the overrides of a schedule that have not ended.
func (c *Ctx) overridesOf(scheduleID int64, now time.Time, names userNames) ([]overrideOut, error) {
	return c.overridesQuery(names, `schedule_id=? AND ends_at>?`, scheduleID, stamp(now))
}

func (c *Ctx) overridesBetween(scheduleID int64, from, to time.Time, names userNames) ([]overrideOut, error) {
	return c.overridesQuery(names, `schedule_id=? AND ends_at>? AND starts_at<?`, scheduleID, stamp(from), stamp(to))
}

func (c *Ctx) loadOverride(id int64) (overrideRow, error) {
	names, err := loadUserNames(c.DB)
	if err != nil {
		return overrideRow{}, err
	}
	o, err := scanOverride(c.DB.QueryRow(`SELECT `+overrideColumns+` FROM overrides WHERE id=?`, id), names)
	if errors.Is(err, sql.ErrNoRows) {
		return o, c.NotFound()
	}
	return o, err
}

func (c *Ctx) loadOverrideOut(id int64) (any, error) {
	o, err := c.loadOverride(id)
	return o.overrideOut, err
}

const overrideStep = 15 * time.Minute

// checkOverride validates the body of a new or changed override against the schedule. exceptID is the
// override being changed (it may overlap itself).
func (c *Ctx) checkOverride(sc *scheduleData, b *overrideBody, exceptID int64) (time.Time, time.Time, error) {
	f := map[string]string{}
	b.Reason = trimSpace(b.Reason)
	if utf8.RuneCountInString(b.Reason) > 500 {
		f["reason"] = c.Say("Use at most 500 characters.", "Bruk høyst 500 tegn.")
	}
	var active int
	if err := c.DB.QueryRow(`SELECT COUNT(*) FROM users WHERE id=? AND active=1`, b.UserID).Scan(&active); err != nil {
		return time.Time{}, time.Time{}, err
	}
	if active == 0 {
		f["userId"] = c.Say("Choose an active person.", "Velg en aktiv person.")
	}
	start, end := time.UnixMilli(b.StartsAt).UTC(), time.UnixMilli(b.EndsAt).UTC()
	now := c.Now()
	step := overrideStep.Milliseconds()
	switch {
	case b.StartsAt <= 0:
		f["startsAt"] = c.Say("Choose when it starts.", "Velg når den starter.")
	case b.StartsAt%step != 0:
		f["startsAt"] = c.Say("Use a whole quarter of an hour.", "Bruk et helt kvarter.")
	}
	switch {
	case b.EndsAt <= 0:
		f["endsAt"] = c.Say("Choose when it ends.", "Velg når den slutter.")
	case b.EndsAt%step != 0:
		f["endsAt"] = c.Say("Use a whole quarter of an hour.", "Bruk et helt kvarter.")
	}
	if f["startsAt"] == "" && f["endsAt"] == "" {
		switch {
		case !end.After(start):
			f["endsAt"] = c.Say("It must end after it starts.", "Den må slutte etter at den starter.")
		case !end.After(now):
			f["endsAt"] = c.Say("It has already ended.", "Den er allerede over.")
		case end.After(now.Add(90 * 24 * time.Hour)):
			f["endsAt"] = c.Say("Plan at most 90 days ahead.", "Planlegg høyst 90 dager frem.")
		case end.Sub(start) > 31*24*time.Hour:
			f["endsAt"] = c.Say("An override lasts 31 days at most.", "Et vaktbytte varer høyst 31 dager.")
		default:
			var other int
			if err := c.DB.QueryRow(`SELECT COUNT(*) FROM overrides WHERE schedule_id=? AND id<>? AND starts_at<? AND ends_at>?`,
				sc.ID, exceptID, stamp(end), stamp(start)).Scan(&other); err != nil {
				return start, end, err
			}
			if other > 0 {
				p := c.Fail(422, "overlap", "Another override already covers part of this time.", "Et annet vaktbytte dekker allerede deler av dette tidsrommet.")
				p.Fields = map[string]string{"startsAt": p.Message}
				return start, end, p
			}
		}
	}
	if len(f) > 0 {
		return start, end, c.invalid(f)
	}
	return start, end, nil
}

// mayOverride is the per-record rule: the team (lead, engineer), then for an engineer the
// "take it or give away your own" rule.
func (c *Ctx) mayOverride(sc *scheduleData, userID int64, start, end time.Time, existing *overrideRow) error {
	if err := c.ownsTeam(sc.TeamID); err != nil {
		return err
	}
	if c.User.Role != roleEngineer {
		return nil
	}
	deny := c.Fail(403, "forbidden", "An engineer can take a shift or give away their own, not move someone else's.",
		"En ingeniør kan ta en vakt eller gi bort sin egen, ikke flytte en annens.")
	if existing != nil && existing.createdBy != c.User.ID && existing.userID != c.User.ID {
		return deny
	}
	if userID == c.User.ID {
		return nil
	}
	base := sc.final(start, end, false)
	if len(base) == 1 && base[0].UserID == c.User.ID {
		return nil
	}
	return deny
}

// notifyOverride tells the other people an override touches: the person who takes it and the person
// who was scheduled, except the one who made it.
func (c *Ctx) notifyOverride(sc *scheduleData, userID int64, start, end time.Time, verb string) error {
	who := map[int64]bool{userID: true}
	for _, sp := range sc.final(start, end, false) {
		if sp.UserID != 0 {
			who[sp.UserID] = true
		}
	}
	delete(who, c.User.ID)
	for id := range who {
		if _, err := c.DB.Exec(`INSERT INTO notifications(user_id,kind,title,body,entity,entity_id,at) VALUES(?,?,?,?,?,?,?)`,
			id, "oncall.override", c.Say("On-call change in "+sc.Name, "Endring i vaktplanen "+sc.Name),
			c.User.Name+" "+verb+" "+stamp(start)+" - "+stamp(end), "schedule", fmtID(sc.ID), stamp(c.Now())); err != nil {
			return err
		}
	}
	return nil
}

func (c *Ctx) scheduleOf(id int64) (*scheduleData, error) {
	sc, err := loadSchedule(c.DB, id, c.Now().Add(-90*24*time.Hour))
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	return sc, err
}

// POST /schedules/:id/overrides.
func (s *Server) createOverride(c *Ctx) (any, error) {
	id, err := c.idParam("id")
	if err != nil {
		return nil, err
	}
	sc, err := c.scheduleOf(id)
	if err != nil {
		return nil, err
	}
	var b overrideBody
	if err = c.Decode(&b); err != nil {
		return nil, err
	}
	start, end, err := c.checkOverride(sc, &b, 0)
	if err != nil {
		return nil, err
	}
	if err = c.mayOverride(sc, b.UserID, start, end, nil); err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`INSERT INTO overrides(schedule_id,user_id,starts_at,ends_at,reason,created_by) VALUES(?,?,?,?,?,?)`,
		id, b.UserID, stamp(start), stamp(end), b.Reason, c.User.ID)
	if err != nil {
		return nil, err
	}
	oid, _ := res.LastInsertId()
	if err = c.notifyOverride(sc, b.UserID, start, end, "overrode"); err != nil {
		return nil, err
	}
	if err = c.Audit("oncall.override.create", "schedule", fmtID(id), "Override on "+sc.Name, map[string]any{"overrideId": oid, "userId": b.UserID}); err != nil {
		return nil, err
	}
	c.Status = 201
	return c.loadOverrideOut(oid)
}

func (c *Ctx) overrideConflict(id int64) error {
	cur, err := c.loadOverrideOut(id)
	if err != nil {
		return err
	}
	return &Problem{Status: 409, Code: "conflict", Message: c.Say("Someone else changed this override first.", "Noen andre endret dette vaktbyttet først."), Fields: map[string]string{}, Current: cur}
}

// PUT /overrides/:id.
func (s *Server) updateOverride(c *Ctx) (any, error) {
	id, err := c.idParam("id")
	if err != nil {
		return nil, err
	}
	old, err := c.loadOverride(id)
	if err != nil {
		return nil, err
	}
	sc, err := c.scheduleOf(old.ScheduleID)
	if err != nil {
		return nil, err
	}
	var b overrideBody
	if err = c.Decode(&b); err != nil {
		return nil, err
	}
	if b.Version != old.Version {
		return nil, c.overrideConflict(id)
	}
	start, end, err := c.checkOverride(sc, &b, id)
	if err != nil {
		return nil, err
	}
	if err = c.mayOverride(sc, b.UserID, start, end, &old); err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`UPDATE overrides SET user_id=?,starts_at=?,ends_at=?,reason=?,version=version+1 WHERE id=? AND version=?`,
		b.UserID, stamp(start), stamp(end), b.Reason, id, b.Version)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return nil, c.overrideConflict(id)
	}
	if err = c.notifyOverride(sc, b.UserID, start, end, "changed the override"); err != nil {
		return nil, err
	}
	if err = c.Audit("oncall.override.update", "schedule", fmtID(old.ScheduleID), "Changed an override on "+sc.Name, map[string]any{"overrideId": id}); err != nil {
		return nil, err
	}
	return c.loadOverrideOut(id)
}

// DELETE /overrides/:id.
func (s *Server) deleteOverride(c *Ctx) (any, error) {
	id, err := c.idParam("id")
	if err != nil {
		return nil, err
	}
	old, err := c.loadOverride(id)
	if err != nil {
		return nil, err
	}
	sc, err := c.scheduleOf(old.ScheduleID)
	if err != nil {
		return nil, err
	}
	start, end := time.UnixMilli(old.StartsAt).UTC(), time.UnixMilli(old.EndsAt).UTC()
	if err = c.mayOverride(sc, old.userID, start, end, &old); err != nil {
		return nil, err
	}
	if !end.After(c.Now()) { // who was on call then is history, as for a change
		return nil, c.Fail(422, "ended", "This override has already ended.", "Dette vaktbyttet er allerede over.")
	}
	if _, err = c.DB.Exec(`DELETE FROM overrides WHERE id=?`, id); err != nil {
		return nil, err
	}
	if err = c.notifyOverride(sc, old.userID, start, end, "removed the override"); err != nil {
		return nil, err
	}
	if err = c.Audit("oncall.override.delete", "schedule", fmtID(old.ScheduleID), "Removed an override on "+sc.Name, map[string]any{"overrideId": id}); err != nil {
		return nil, err
	}
	return map[string]any{"id": id}, nil
}
