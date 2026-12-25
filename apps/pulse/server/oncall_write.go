package main

import (
	"database/sql"
	"errors"
	"fmt"
	"slices"
	"time"
	"unicode/utf8"
)

// Writing schedules and escalation policies (plan 6.1). A schedule with a gap is saved all the same:
// the answer carries `warnings` so the editor can show them.

type layerBody struct {
	Name          string  `json:"name"`
	RRule         string  `json:"rrule"`
	HandoffMinute int     `json:"handoffMinute"`
	StartsOn      string  `json:"startsOn"`
	EndsOn        *string `json:"endsOn"`
	RestrictFrom  *int    `json:"restrictFrom"`
	RestrictTo    *int    `json:"restrictTo"`
	Members       []int64 `json:"members"`
}

type scheduleBody struct {
	Name        string      `json:"name"`
	TeamID      int64       `json:"teamId"`
	TimeZone    string      `json:"timeZone"`
	Description string      `json:"description"`
	Layers      []layerBody `json:"layers"`
	Version     int         `json:"version"`
}

func (c *Ctx) activeUser(id int64) bool {
	var n int
	return c.DB.QueryRow(`SELECT COUNT(*) FROM users WHERE id=? AND active=1`, id).Scan(&n) == nil && n > 0
}

func (c *Ctx) teamExists(id int64) bool {
	var n int
	return c.DB.QueryRow(`SELECT COUNT(*) FROM teams WHERE id=?`, id).Scan(&n) == nil && n > 0
}

// checkSchedule returns the period of each layer (derived from its RRULE, never sent by the client).
func (c *Ctx) checkSchedule(b *scheduleBody) ([]int, error) {
	f := map[string]string{}
	b.Name, b.Description = trimSpace(b.Name), trimSpace(b.Description)
	if n := utf8.RuneCountInString(b.Name); n < 1 || n > 120 {
		f["name"] = c.Say("Enter a name of 1 to 120 characters.", "Skriv et navn på 1 til 120 tegn.")
	}
	if utf8.RuneCountInString(b.Description) > 1000 {
		f["description"] = c.Say("Use at most 1000 characters.", "Bruk høyst 1000 tegn.")
	}
	if !c.teamExists(b.TeamID) {
		f["teamId"] = c.Say("Choose a team.", "Velg et team.")
	}
	var loc *time.Location
	if !slices.Contains(timeZones, b.TimeZone) {
		f["timeZone"] = c.Say("Choose one of the listed time zones.", "Velg en av tidssonene i listen.")
	} else {
		loc, _ = time.LoadLocation(b.TimeZone)
	}
	if n := len(b.Layers); n < 1 || n > 5 {
		f["layers"] = c.Say("A schedule has 1 to 5 layers.", "En vaktplan har 1 til 5 lag.")
	}
	periods := make([]int, len(b.Layers))
	for i, l := range b.Layers {
		key := func(name string) string { return fmt.Sprintf("layers.%d.%s", i, name) }
		if n := utf8.RuneCountInString(trimSpace(l.Name)); n < 1 || n > 80 {
			f[key("name")] = c.Say("Enter a name of 1 to 80 characters.", "Skriv et navn på 1 til 80 tegn.")
		}
		days, weekday, hasDay, err := parseRRule(l.RRule)
		if err != nil {
			f[key("rrule")] = c.Say("Use a daily rotation or a weekly one on one weekday.", "Bruk daglig rotasjon, eller ukentlig på én ukedag.")
		}
		periods[i] = days
		if l.HandoffMinute < 0 || l.HandoffMinute > 1439 {
			f[key("handoffMinute")] = c.Say("Use a time of day.", "Bruk et klokkeslett.")
		}
		var start time.Time
		ok := false
		if loc != nil {
			start, ok = parseLocalDay(l.StartsOn, loc)
		}
		switch {
		case !ok && loc != nil:
			f[key("startsOn")] = c.Say("Use a date as YYYY-MM-DD.", "Bruk en dato som ÅÅÅÅ-MM-DD.")
		case ok && err == nil && hasDay && start.Weekday() != weekday:
			f[key("startsOn")] = c.Say("The first handoff must fall on "+weekday.String()+".", "Første vaktskifte må være på "+weekday.String()+".")
		}
		if l.EndsOn != nil && loc != nil {
			if end, eok := parseLocalDay(*l.EndsOn, loc); !eok {
				f[key("endsOn")] = c.Say("Use a date as YYYY-MM-DD.", "Bruk en dato som ÅÅÅÅ-MM-DD.")
			} else if ok && end.Before(start) {
				f[key("endsOn")] = c.Say("The end must not be before the start.", "Slutten kan ikke være før starten.")
			}
		}
		if (l.RestrictFrom == nil) != (l.RestrictTo == nil) {
			f[key("restrictTo")] = c.Say("Give both ends of the daily window, or neither.", "Oppgi begge ender av tidsvinduet, eller ingen.")
		} else if l.RestrictFrom != nil {
			a, z := *l.RestrictFrom, *l.RestrictTo
			if a < 0 || a > 1439 || z < 0 || z > 1439 || a == z {
				f[key("restrictTo")] = c.Say("Use two different times of day.", "Bruk to ulike klokkeslett.")
			}
		}
		if n := len(l.Members); n < 1 || n > 30 {
			f[key("members")] = c.Say("A layer has 1 to 30 people.", "Et lag har 1 til 30 personer.")
		}
		for j, m := range l.Members {
			if !c.activeUser(m) {
				f[fmt.Sprintf("layers.%d.members.%d", i, j)] = c.Say("Choose an active person.", "Velg en aktiv person.")
			}
		}
	}
	if len(f) > 0 {
		return nil, c.invalid(f)
	}
	return periods, nil
}

func (c *Ctx) writeLayers(scheduleID int64, b *scheduleBody, periods []int) error {
	if _, err := c.DB.Exec(`DELETE FROM schedule_layers WHERE schedule_id=?`, scheduleID); err != nil {
		return err
	}
	for i, l := range b.Layers {
		var ends any
		if l.EndsOn != nil {
			ends = *l.EndsOn
		}
		var rf, rt any
		if l.RestrictFrom != nil {
			rf, rt = *l.RestrictFrom, *l.RestrictTo
		}
		res, err := c.DB.Exec(`INSERT INTO schedule_layers(schedule_id,position,name,rrule,period_days,handoff_minute,starts_on,ends_on,restrict_from,restrict_to) VALUES(?,?,?,?,?,?,?,?,?,?)`,
			scheduleID, i, trimSpace(l.Name), l.RRule, periods[i], l.HandoffMinute, l.StartsOn, ends, rf, rt)
		if err != nil {
			return err
		}
		lid, _ := res.LastInsertId()
		for j, m := range l.Members {
			if _, err = c.DB.Exec(`INSERT INTO layer_members(layer_id,position,user_id) VALUES(?,?,?)`, lid, j, m); err != nil {
				return err
			}
		}
	}
	return nil
}

// POST /schedules.
func (s *Server) createSchedule(c *Ctx) (any, error) {
	var b scheduleBody
	if err := c.Decode(&b); err != nil {
		return nil, err
	}
	if b.TeamID > 0 && c.teamExists(b.TeamID) {
		if err := c.ownsTeam(b.TeamID); err != nil {
			return nil, err
		}
	}
	periods, err := c.checkSchedule(&b)
	if err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`INSERT INTO schedules(name,team_id,time_zone,description) VALUES(?,?,?,?)`, b.Name, b.TeamID, b.TimeZone, b.Description)
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err = c.writeLayers(id, &b, periods); err != nil {
		return nil, err
	}
	if err = c.Audit("schedule.create", "schedule", fmtID(id), "Created schedule "+b.Name, nil); err != nil {
		return nil, err
	}
	c.Status = 201
	return c.buildSchedule(id, true)
}

// PUT /schedules/:id.
func (s *Server) updateSchedule(c *Ctx) (any, error) {
	id, err := c.idParam("id")
	if err != nil {
		return nil, err
	}
	var team int64
	var version int
	err = c.DB.QueryRow(`SELECT team_id,version FROM schedules WHERE id=?`, id).Scan(&team, &version)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	if err = c.ownsTeam(team); err != nil {
		return nil, err
	}
	var b scheduleBody
	if err = c.Decode(&b); err != nil {
		return nil, err
	}
	if b.Version != version {
		cur, e := c.buildSchedule(id, true)
		if e != nil {
			return nil, e
		}
		return nil, &Problem{Status: 409, Code: "conflict", Message: c.Say("Someone else saved this schedule first.", "Noen andre lagret denne vaktplanen først."), Fields: map[string]string{}, Current: cur}
	}
	if b.TeamID != team && b.TeamID > 0 && c.teamExists(b.TeamID) {
		if err = c.ownsTeam(b.TeamID); err != nil {
			return nil, err
		}
	}
	periods, err := c.checkSchedule(&b)
	if err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`UPDATE schedules SET name=?,team_id=?,time_zone=?,description=?,version=version+1 WHERE id=?`, b.Name, b.TeamID, b.TimeZone, b.Description, id); err != nil {
		return nil, err
	}
	if err = c.writeLayers(id, &b, periods); err != nil {
		return nil, err
	}
	if err = c.Audit("schedule.update", "schedule", fmtID(id), "Changed schedule "+b.Name, nil); err != nil {
		return nil, err
	}
	return c.buildSchedule(id, true)
}

// ---- escalation policies ----

type levelBody struct {
	DelayMinutes int    `json:"delayMinutes"`
	TargetKind   string `json:"targetKind"`
	ScheduleID   *int64 `json:"scheduleId"`
	UserID       *int64 `json:"userId"`
}

type policyBody struct {
	Name    string      `json:"name"`
	TeamID  int64       `json:"teamId"`
	Repeat  int         `json:"repeat"`
	Levels  []levelBody `json:"levels"`
	Version int         `json:"version"`
}

type levelOut struct {
	Position     int        `json:"position"`
	DelayMinutes int        `json:"delayMinutes"`
	TargetKind   string     `json:"targetKind"`
	ScheduleID   *int64     `json:"scheduleId"`
	ScheduleName string     `json:"scheduleName"`
	UserID       *int64     `json:"userId"`
	UserName     string     `json:"userName"`
	User         *personOut `json:"user,omitempty"`
	Gap          bool       `json:"gap,omitempty"`
}

type policyOut struct {
	ID       int64      `json:"id"`
	Name     string     `json:"name"`
	TeamID   int64      `json:"teamId"`
	TeamName string     `json:"teamName"`
	Repeat   int        `json:"repeat"`
	Version  int        `json:"version"`
	Services int        `json:"services"`
	Levels   []levelOut `json:"levels"`
}

func (c *Ctx) loadPolicy(id int64) (*policyOut, error) {
	var p policyOut
	err := c.DB.QueryRow(`SELECT p.id,p.name,p.team_id,t.name,p."repeat",p.version,(SELECT COUNT(*) FROM services WHERE policy_id=p.id AND archived_at IS NULL) FROM escalation_policies p JOIN teams t ON t.id=p.team_id WHERE p.id=?`, id).
		Scan(&p.ID, &p.Name, &p.TeamID, &p.TeamName, &p.Repeat, &p.Version, &p.Services)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	rows, err := c.DB.Query(`SELECT l.position,l.delay_minutes,l.target_kind,l.schedule_id,COALESCE(s.name,''),l.user_id,COALESCE(u.name,'') FROM escalation_levels l
LEFT JOIN schedules s ON s.id=l.schedule_id LEFT JOIN users u ON u.id=l.user_id WHERE l.policy_id=? ORDER BY l.position`, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	p.Levels = []levelOut{}
	for rows.Next() {
		var l levelOut
		var sid, uid sql.NullInt64
		if err = rows.Scan(&l.Position, &l.DelayMinutes, &l.TargetKind, &sid, &l.ScheduleName, &uid, &l.UserName); err != nil {
			return nil, err
		}
		if sid.Valid {
			l.ScheduleID = &sid.Int64
		}
		if uid.Valid {
			l.UserID = &uid.Int64
		}
		p.Levels = append(p.Levels, l)
	}
	return &p, rows.Err()
}

func (s *Server) listPolicies(c *Ctx) (any, error) {
	rows, err := c.DB.Query(`SELECT id FROM escalation_policies ORDER BY name,id`)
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
	out := []*policyOut{}
	for _, id := range ids {
		p, err := c.loadPolicy(id)
		if err != nil {
			return nil, err
		}
		out = append(out, p)
	}
	return map[string]any{"items": out, "total": len(out)}, nil
}

func (s *Server) getPolicy(c *Ctx) (any, error) {
	id, err := c.idParam("id")
	if err != nil {
		return nil, err
	}
	return c.loadPolicy(id)
}

// policyNow is the policy with the people on call at t: the levels a page would reach right now.
func (c *Ctx) policyNow(id int64, t time.Time) (*policyOut, error) {
	p, err := c.loadPolicy(id)
	if err != nil {
		return nil, err
	}
	names, err := loadUserNames(c.DB)
	if err != nil {
		return nil, err
	}
	for i := range p.Levels {
		l := &p.Levels[i]
		switch {
		case l.TargetKind == "user" && l.UserID != nil:
			if l.Gap = !c.activeUser(*l.UserID); !l.Gap {
				l.User = names.person(*l.UserID)
			}
		case l.ScheduleID != nil:
			sc, err := loadSchedule(c.DB, *l.ScheduleID, t)
			if err != nil {
				return nil, err
			}
			if u := sc.onCall(t).UserID; u != 0 {
				l.User = names.person(u)
			} else {
				l.Gap = true
			}
		}
	}
	return p, nil
}

// GET /policies/:id/now.
func (s *Server) getPolicyNow(c *Ctx) (any, error) {
	id, err := c.idParam("id")
	if err != nil {
		return nil, err
	}
	return c.policyNow(id, c.Now())
}

func (c *Ctx) checkPolicy(b *policyBody) error {
	f := map[string]string{}
	b.Name = trimSpace(b.Name)
	if n := utf8.RuneCountInString(b.Name); n < 1 || n > 120 {
		f["name"] = c.Say("Enter a name of 1 to 120 characters.", "Skriv et navn på 1 til 120 tegn.")
	}
	if !c.teamExists(b.TeamID) {
		f["teamId"] = c.Say("Choose a team.", "Velg et team.")
	}
	if b.Repeat < 0 || b.Repeat > 5 {
		f["repeat"] = c.Say("Repeat 0 to 5 times.", "Gjenta 0 til 5 ganger.")
	}
	if n := len(b.Levels); n < 1 || n > 5 {
		f["levels"] = c.Say("A policy has 1 to 5 levels.", "En policy har 1 til 5 nivåer.")
	}
	for i, l := range b.Levels {
		key := func(name string) string { return fmt.Sprintf("levels.%d.%s", i, name) }
		if l.DelayMinutes < 1 || l.DelayMinutes > 120 {
			f[key("delayMinutes")] = c.Say("Wait 1 to 120 minutes.", "Vent 1 til 120 minutter.")
		}
		switch l.TargetKind {
		case "schedule":
			var n int
			if l.ScheduleID == nil || l.UserID != nil || c.DB.QueryRow(`SELECT COUNT(*) FROM schedules WHERE id=?`, *l.ScheduleID).Scan(&n) != nil || n == 0 {
				f[key("scheduleId")] = c.Say("Choose a schedule.", "Velg en vaktplan.")
			}
		case "user":
			if l.UserID == nil || l.ScheduleID != nil || !c.activeUser(*l.UserID) {
				f[key("userId")] = c.Say("Choose an active person.", "Velg en aktiv person.")
			}
		default:
			f[key("targetKind")] = c.Say("Choose a schedule or a person.", "Velg en vaktplan eller en person.")
		}
	}
	if len(f) > 0 {
		return c.invalid(f)
	}
	return nil
}

func (c *Ctx) writeLevels(id int64, b *policyBody) error {
	if _, err := c.DB.Exec(`DELETE FROM escalation_levels WHERE policy_id=?`, id); err != nil {
		return err
	}
	for i, l := range b.Levels {
		if _, err := c.DB.Exec(`INSERT INTO escalation_levels(policy_id,position,delay_minutes,target_kind,schedule_id,user_id) VALUES(?,?,?,?,?,?)`,
			id, i+1, l.DelayMinutes, l.TargetKind, l.ScheduleID, l.UserID); err != nil {
			return err
		}
	}
	return nil
}

// POST /policies.
func (s *Server) createPolicy(c *Ctx) (any, error) {
	var b policyBody
	if err := c.Decode(&b); err != nil {
		return nil, err
	}
	if b.TeamID > 0 && c.teamExists(b.TeamID) {
		if err := c.ownsTeam(b.TeamID); err != nil {
			return nil, err
		}
	}
	if err := c.checkPolicy(&b); err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`INSERT INTO escalation_policies(name,team_id,"repeat") VALUES(?,?,?)`, b.Name, b.TeamID, b.Repeat)
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err = c.writeLevels(id, &b); err != nil {
		return nil, err
	}
	if err = c.Audit("policy.create", "policy", fmtID(id), "Created escalation policy "+b.Name, nil); err != nil {
		return nil, err
	}
	c.Status = 201
	return c.loadPolicy(id)
}

// PUT /policies/:id.
func (s *Server) updatePolicy(c *Ctx) (any, error) {
	id, err := c.idParam("id")
	if err != nil {
		return nil, err
	}
	old, err := c.loadPolicy(id)
	if err != nil {
		return nil, err
	}
	if err = c.ownsTeam(old.TeamID); err != nil {
		return nil, err
	}
	var b policyBody
	if err = c.Decode(&b); err != nil {
		return nil, err
	}
	if b.Version != old.Version {
		return nil, &Problem{Status: 409, Code: "conflict", Message: c.Say("Someone else saved this policy first.", "Noen andre lagret denne policyen først."), Fields: map[string]string{}, Current: old}
	}
	if b.TeamID != old.TeamID && b.TeamID > 0 && c.teamExists(b.TeamID) {
		if err = c.ownsTeam(b.TeamID); err != nil {
			return nil, err
		}
	}
	if err = c.checkPolicy(&b); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`UPDATE escalation_policies SET name=?,team_id=?,"repeat"=?,version=version+1 WHERE id=?`, b.Name, b.TeamID, b.Repeat, id); err != nil {
		return nil, err
	}
	if err = c.writeLevels(id, &b); err != nil {
		return nil, err
	}
	if err = c.Audit("policy.update", "policy", fmtID(id), "Changed escalation policy "+b.Name, nil); err != nil {
		return nil, err
	}
	return c.loadPolicy(id)
}
