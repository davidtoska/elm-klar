package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"time"
	"unicode/utf8"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Silences (plan 3.2, 6.1): planned work. While one covers a (rule, service) pair the alert is
// silenced, which writes no event and pages nobody. Fourteen days at most. The maintenance post of a
// silence that is on the status page arrives with S21.

const maxSilence = 14 * 24 * time.Hour

type silenceBody struct {
	seen
	Name         string          `json:"name"`
	Scope        json.RawMessage `json:"scope"`
	RuleID       *int64          `json:"ruleId"`
	StartsAt     int64           `json:"startsAt"`
	EndsAt       int64           `json:"endsAt"`
	Reason       string          `json:"reason"`
	OnStatusPage bool            `json:"onStatusPage"`
	Version      int             `json:"version"`
	// Minutes in place of the two moments: from now on, by the server's clock. A new silence only.
	Minutes int `json:"minutes"`
}

type silenceRow struct {
	ID           int64           `json:"id"`
	Name         string          `json:"name"`
	Scope        json.RawMessage `json:"scope"`
	RuleID       *int64          `json:"ruleId"`
	RuleName     string          `json:"ruleName"`
	StartsAt     int64           `json:"startsAt"`
	EndsAt       int64           `json:"endsAt"`
	Reason       string          `json:"reason"`
	OnStatusPage bool            `json:"onStatusPage"`
	CreatedBy    string          `json:"createdBy"`
	Version      int             `json:"version"`
	State        string          `json:"state"`
	Services     int             `json:"services"`
}

const silenceFrom = `silences x LEFT JOIN alert_rules r ON r.id=x.rule_id JOIN users u ON u.id=x.created_by`
const silenceColumns = `x.id,x.name,x.scope_json,x.rule_id,COALESCE(r.name,''),x.starts_at,x.ends_at,x.reason,x.on_status_page,u.name,x.version`

func (c *Ctx) scanSilence(rows interface{ Scan(...any) error }) (silenceRow, error) {
	var s silenceRow
	var scope, starts, ends string
	var rule sql.NullInt64
	err := rows.Scan(&s.ID, &s.Name, &scope, &rule, &s.RuleName, &starts, &ends, &s.Reason, &s.OnStatusPage, &s.CreatedBy, &s.Version)
	s.Scope = json.RawMessage(scope)
	if rule.Valid {
		s.RuleID = &rule.Int64
	}
	s.StartsAt, s.EndsAt = stampMillis(starts), stampMillis(ends)
	now := c.Now().UnixMilli()
	switch {
	case s.EndsAt <= now:
		s.State = "ended"
	case s.StartsAt > now:
		s.State = "scheduled"
	default:
		s.State = "active"
	}
	if n, e := parseRule(scope); e == nil {
		ids, _ := scopeServices(c.DB, n, "")
		s.Services = len(ids)
	}
	return s, err
}

func (c *Ctx) loadSilence(id int64) (silenceRow, error) {
	s, err := c.scanSilence(c.DB.QueryRow(`SELECT `+silenceColumns+` FROM `+silenceFrom+` WHERE x.id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return s, c.NotFound()
	}
	return s, err
}

func (s *Server) listSilences(c *Ctx) (any, error) {
	l := &klar.List{
		Columns: silenceColumns, From: silenceFrom, Key: "x.id",
		Sorts: map[string]string{"name": "x.name COLLATE NOCASE", "startsAt": "x.starts_at", "endsAt": "x.ends_at"},
		Sort:  "startsAt", Desc: true,
	}
	now := stamp(c.Now())
	var parts []string
	var args []any
	states, err := c.Values("state", "active", "scheduled", "ended")
	if err != nil {
		return nil, err
	}
	for _, st := range states {
		switch st {
		case "active":
			parts = append(parts, "(x.starts_at<=? AND x.ends_at>?)")
			args = append(args, now, now)
		case "scheduled":
			parts = append(parts, "x.starts_at>?")
			args = append(args, now)
		case "ended":
			parts = append(parts, "x.ends_at<=?")
			args = append(args, now)
		}
	}
	if len(parts) > 0 {
		cond := parts[0]
		for _, p := range parts[1:] {
			cond += " OR " + p
		}
		l.Where("("+cond+")", args...)
	}
	l.Search(c.Param("q"), "x.name", "x.reason")
	return c.Page(l, func(rows *sql.Rows) (any, error) { return c.scanSilence(rows) })
}

type silenceChecked struct {
	scope      string
	start, end time.Time
	rule       any
}

func (c *Ctx) checkSilence(b *silenceBody) (*silenceChecked, error) {
	f := map[string]string{}
	out := &silenceChecked{}
	b.Name = trimSpace(b.Name)
	if n := utf8.RuneCountInString(b.Name); n < 1 || n > 120 {
		f["name"] = c.Say("Enter a name of 1 to 120 characters.", "Skriv et navn på 1 til 120 tegn.")
	}
	if utf8.RuneCountInString(b.Reason) > 1000 {
		f["reason"] = c.Say("Use at most 1000 characters.", "Bruk høyst 1000 tegn.")
	}
	if problem := c.checkRuleJSON(b.Scope, scopeFields, true); problem != "" {
		f["scope"] = problem
	} else {
		out.scope = compactJSON(b.Scope)
	}
	if b.RuleID != nil {
		var one int
		if err := c.DB.QueryRow(`SELECT 1 FROM alert_rules WHERE id=?`, *b.RuleID).Scan(&one); err != nil {
			f["ruleId"] = c.Say("No such rule.", "Ingen slik regel.")
		} else {
			out.rule = *b.RuleID
		}
	}
	if b.StartsAt <= 0 {
		f["startsAt"] = c.Say("Choose when it starts.", "Velg når den starter.")
	}
	if b.EndsAt <= 0 {
		f["endsAt"] = c.Say("Choose when it ends.", "Velg når den slutter.")
	}
	if b.StartsAt > 0 && b.EndsAt > 0 {
		out.start, out.end = time.UnixMilli(b.StartsAt).UTC().Truncate(time.Second), time.UnixMilli(b.EndsAt).UTC().Truncate(time.Second)
		switch {
		case !out.end.After(out.start):
			f["endsAt"] = c.Say("It must end after it starts.", "Den må slutte etter at den starter.")
		case out.end.Sub(out.start) > maxSilence:
			f["endsAt"] = c.Say("A silence lasts 14 days at most.", "En demping varer høyst 14 dager.")
		}
	}
	if len(f) > 0 {
		return nil, c.invalid(f)
	}
	return out, nil
}

func (s *Server) createSilence(c *Ctx) (any, error) {
	var b silenceBody
	if err := c.Decode(&b); err != nil {
		return nil, err
	}
	if b.Minutes != 0 {
		if b.Minutes < 1 || b.Minutes > int(maxSilence/time.Minute) || b.StartsAt != 0 || b.EndsAt != 0 {
			return nil, c.invalid(map[string]string{"minutes": c.Say("Use 1 minute to 14 days, without a start and an end.", "Bruk 1 minutt til 14 dager, uten start og slutt.")})
		}
		now := c.Now()
		b.StartsAt, b.EndsAt = now.UnixMilli(), now.Add(time.Duration(b.Minutes)*time.Minute).UnixMilli()
	}
	ck, err := c.checkSilence(&b)
	if err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`INSERT INTO silences(name,scope_json,rule_id,starts_at,ends_at,reason,on_status_page,created_by) VALUES(?,?,?,?,?,?,?,?)`,
		b.Name, ck.scope, ck.rule, stamp(ck.start), stamp(ck.end), b.Reason, b.OnStatusPage, c.User.ID)
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err = syncMaintenance(c.DB, c.Now(), id, c.User.ID); err != nil {
		return nil, err
	}
	if err = c.Audit("silence.create", "silence", fmtID(id), "Silenced alerts: "+b.Name, nil); err != nil {
		return nil, err
	}
	c.Status = 201
	return c.loadSilence(id)
}

func (c *Ctx) silenceConflict(id int64) error {
	cur, e := c.loadSilence(id)
	if e != nil {
		return e
	}
	return &Problem{Status: 409, Code: "conflict", Message: c.Say("Someone else saved this silence first.", "Noen andre lagret denne dempingen først."), Fields: map[string]string{}, Current: cur}
}

// updateSilence is PUT /silences/:id: a silence that has not ended can change.
func (s *Server) updateSilence(c *Ctx) (any, error) {
	id, err := c.idParam("id")
	if err != nil {
		return nil, err
	}
	old, err := c.loadSilence(id)
	if err != nil {
		return nil, err
	}
	var b silenceBody
	if err = c.Decode(&b); err != nil {
		return nil, err
	}
	if old.State == "ended" {
		return nil, c.Fail(409, "alreadyEnded", "That silence has ended and cannot change.", "Den dempingen er avsluttet og kan ikke endres.")
	}
	if b.Version != old.Version {
		return nil, c.silenceConflict(id)
	}
	if b.Minutes != 0 {
		return nil, c.invalid(map[string]string{"minutes": c.Say("Send the start and the end.", "Send start og slutt.")})
	}
	ck, err := c.checkSilence(&b)
	if err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`UPDATE silences SET name=?,scope_json=?,rule_id=?,starts_at=?,ends_at=?,reason=?,on_status_page=?,version=version+1 WHERE id=? AND version=?`,
		b.Name, ck.scope, ck.rule, stamp(ck.start), stamp(ck.end), b.Reason, b.OnStatusPage, id, b.Version)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return nil, c.silenceConflict(id)
	}
	if err = syncMaintenance(c.DB, c.Now(), id, c.User.ID); err != nil {
		return nil, err
	}
	if err = c.Audit("silence.update", "silence", fmtID(id), "Changed silence "+b.Name, nil); err != nil {
		return nil, err
	}
	return c.loadSilence(id)
}

// endSilence is POST /silences/:id/end: it ends now, or never starts when it was only planned.
func (s *Server) endSilence(c *Ctx) (any, error) {
	id, err := c.idParam("id")
	if err != nil {
		return nil, err
	}
	old, err := c.loadSilence(id)
	if err != nil {
		return nil, err
	}
	if old.State == "ended" {
		return nil, c.Fail(409, "alreadyEnded", "That silence has already ended.", "Den dempingen er allerede avsluttet.")
	}
	now := c.Now().UTC().Truncate(time.Second)
	if _, err = c.DB.Exec(`UPDATE silences SET ends_at=?,starts_at=MIN(starts_at,?),version=version+1 WHERE id=?`, stamp(now), stamp(now), id); err != nil {
		return nil, err
	}
	if err = syncMaintenance(c.DB, now, id, c.User.ID); err != nil {
		return nil, err
	}
	if err = c.Audit("silence.end", "silence", fmtID(id), "Ended silence "+old.Name, nil); err != nil {
		return nil, err
	}
	return c.loadSilence(id)
}
