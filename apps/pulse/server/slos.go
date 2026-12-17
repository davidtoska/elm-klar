package main

import (
	"database/sql"
	"errors"
	"math"
	"time"
	"unicode/utf8"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// SLOs (plan 3.1 `slos`, 3.2 "SLO", X12). An availability SLO is `1 - sum(errors) / sum(requests)` over
// the window from the one-hour tier; a latency SLO is the share of one-hour slices whose p95 peak stays
// under latency_ms. Budget = (1 - target) * window. Burn rate over 1 h and 6 h = the bad share in that
// span divided by (1 - target). Hours the store does not hold are skipped, never counted as good or bad.

const (
	sloAvailability = "availability"
	sloLatency      = "latency"
	sloBurnPoints   = 48
)

type sloHour struct {
	ts        int64
	req, errs float64
	peak      float64
	hasReq    bool
	hasPeak   bool
}

type sloBody struct {
	Name       string `json:"name"`
	ServiceKey string `json:"serviceKey"`
	SLI        string `json:"sli"`
	LatencyMs  *int   `json:"latencyMs"`
	TargetPpm  int    `json:"targetPpm"`
	WindowDays int    `json:"windowDays"`
	Version    int    `json:"version"`
}

type sloRow struct {
	ID          int64    `json:"id"`
	Name        string   `json:"name"`
	ServiceKey  string   `json:"serviceKey"`
	ServiceName string   `json:"serviceName"`
	Team        teamRef  `json:"team"`
	SLI         string   `json:"sli"`
	LatencyMs   *int     `json:"latencyMs"`
	TargetPpm   int      `json:"targetPpm"`
	WindowDays  int      `json:"windowDays"`
	Version     int      `json:"version"`
	Unit        string   `json:"unit"` // minutes for availability, hours for latency
	Budget      float64  `json:"budget"`
	Consumed    float64  `json:"consumed"`
	Remaining   float64  `json:"remaining"`
	Share       float64  `json:"consumedShare"`
	Sli         *float64 `json:"sliValue"` // good share over the window, 0..1
	Burn1h      *float64 `json:"burn1h"`
	Burn6h      *float64 `json:"burn6h"`
	Status      string   `json:"status"` // ok, burning, outOfBudget, noData
}

type sloBurnPoint struct {
	At        int64    `json:"at"`
	Burn1h    *float64 `json:"burn1h"`
	Burn6h    *float64 `json:"burn6h"`
	Remaining *float64 `json:"remaining"` // share of the budget left, 1 = untouched, below 0 = overspent
}

type sloIncident struct {
	Number   int    `json:"number"`
	Title    string `json:"title"`
	Severity string `json:"severity"`
	Status   string `json:"status"`
	OpenedAt int64  `json:"openedAt"`
}

type sloDetail struct {
	sloRow
	Burn      []sloBurnPoint `json:"burn"`
	BurnDown  []sloBurnPoint `json:"burnDown"`
	Incidents []sloIncident  `json:"incidents"`
}

// badShare is the bad share of the hours in (to-span, to], and whether any hour counted.
func badShare(hours []sloHour, sli string, latencyMs float64, from, to int64) (float64, bool) {
	var req, errs, bad, n float64
	for _, h := range hours {
		if h.ts <= from || h.ts > to {
			continue
		}
		if sli == sloAvailability && h.hasReq {
			req += h.req
			errs += h.errs
		}
		if sli == sloLatency && h.hasPeak {
			n++
			if h.peak > latencyMs {
				bad++
			}
		}
	}
	if sli == sloAvailability {
		if req <= 0 {
			return 0, false
		}
		return errs / req, true
	}
	if n == 0 {
		return 0, false
	}
	return bad / n, true
}

func ptr(f float64) *float64 { f = math.Round(f*10000) / 10000; return &f }

// sloNumbers fills the computed fields of a row from the hours up to and including nowHour (a unix
// second, hour aligned).
func sloNumbers(r *sloRow, hours []sloHour, nowHour int64) {
	window := int64(r.WindowDays) * 24
	lat := 0.0
	if r.LatencyMs != nil {
		lat = float64(*r.LatencyMs)
	}
	allowed := 1 - float64(r.TargetPpm)/1e6
	r.Unit = "minutes"
	scale := float64(r.WindowDays) * 1440
	if r.SLI == sloLatency {
		r.Unit, scale = "hours", float64(r.WindowDays)*24
	}
	r.Budget = math.Round(allowed*scale*100) / 100
	r.Status = "noData"
	bad, ok := badShare(hours, r.SLI, lat, nowHour-window*3600, nowHour)
	if !ok {
		r.Remaining = r.Budget
		return
	}
	r.Sli = ptr(1 - bad)
	r.Share = math.Round(bad/allowed*10000) / 10000
	r.Consumed = math.Round(bad*scale*100) / 100
	r.Remaining = math.Round((r.Budget-r.Consumed)*100) / 100
	if b, ok := badShare(hours, r.SLI, lat, nowHour-3600, nowHour); ok {
		r.Burn1h = ptr(b / allowed)
	}
	if b, ok := badShare(hours, r.SLI, lat, nowHour-6*3600, nowHour); ok {
		r.Burn6h = ptr(b / allowed)
	}
	r.Status = "ok"
	switch {
	case r.Share >= 1:
		r.Status = "outOfBudget"
	case r.Burn6h != nil && *r.Burn6h >= 6:
		r.Status = "burning"
	}
}

// loadSloHours reads the hourly points of a service from `from` (exclusive) up to `to`.
func loadSloHours(db DB, serviceID, from, to int64) ([]sloHour, error) {
	rows, err := db.Query(`SELECT p.ts,se.metric,p.value,p.peak FROM metric_points p JOIN metric_series se ON se.id=p.series_id
WHERE se.service_id=? AND p.tier=? AND se.metric IN('requests','errors','latency_p95') AND p.ts>? AND p.ts<=? ORDER BY p.ts`, serviceID, tierHour, from, to)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []sloHour
	for rows.Next() {
		var ts int64
		var metric string
		var v, peak float64
		if err = rows.Scan(&ts, &metric, &v, &peak); err != nil {
			return nil, err
		}
		if len(out) == 0 || out[len(out)-1].ts != ts {
			out = append(out, sloHour{ts: ts})
		}
		h := &out[len(out)-1]
		switch metric {
		case "requests":
			h.req, h.hasReq = v, true
		case "errors":
			h.errs = v
		case "latency_p95":
			h.peak, h.hasPeak = peak, true
		}
	}
	return out, rows.Err()
}

const sloFrom = `slos o JOIN services s ON s.id=o.service_id JOIN teams t ON t.id=s.team_id`
const sloColumns = `o.id,o.name,s.id,s.key,s.name,t.id,t.name,o.sli,o.latency_ms,o.target_ppm,o.window_days,o.version`

func (c *Ctx) scanSlo(rows interface{ Scan(...any) error }) (sloRow, int64, error) {
	var r sloRow
	var sid int64
	var lat sql.NullInt64
	if err := rows.Scan(&r.ID, &r.Name, &sid, &r.ServiceKey, &r.ServiceName, &r.Team.ID, &r.Team.Name, &r.SLI, &lat, &r.TargetPpm, &r.WindowDays, &r.Version); err != nil {
		return r, 0, err
	}
	if lat.Valid {
		v := int(lat.Int64)
		r.LatencyMs = &v
	}
	return r, sid, nil
}

func (c *Ctx) nowHour() int64 { return c.Now().UTC().Unix() / 3600 * 3600 }

func (c *Ctx) computeSlo(r *sloRow, sid int64) error {
	nowHour := c.nowHour()
	hours, err := loadSloHours(c.DB, sid, nowHour-int64(r.WindowDays)*24*3600, nowHour)
	if err != nil {
		return err
	}
	sloNumbers(r, hours, nowHour)
	return nil
}

func (s *Server) listSlos(c *Ctx) (any, error) {
	l := &klar.List{
		Columns: sloColumns, From: sloFrom, Key: "o.id",
		Sorts: map[string]string{"name": "o.name COLLATE NOCASE", "service": "s.name COLLATE NOCASE", "target": "o.target_ppm", "window": "o.window_days"},
		Sort:  "name",
	}
	if key := c.Param("service"); key != "" {
		l.Where("s.key=?", key)
	}
	if sli := c.Param("sli"); sli == sloAvailability || sli == sloLatency {
		l.Where("o.sli=?", sli)
	}
	l.Search(c.Param("q"), "o.name", "s.name", "s.key")
	return c.Page(l, func(rows *sql.Rows) (any, error) {
		r, sid, err := c.scanSlo(rows)
		if err != nil {
			return nil, err
		}
		return r, c.computeSlo(&r, sid)
	})
}

func (c *Ctx) loadSlo(id int64) (sloRow, int64, error) {
	r, sid, err := c.scanSlo(c.DB.QueryRow(`SELECT `+sloColumns+` FROM `+sloFrom+` WHERE o.id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return r, 0, c.NotFound()
	}
	if err != nil {
		return r, 0, err
	}
	return r, sid, c.computeSlo(&r, sid)
}

func (s *Server) getSlo(c *Ctx) (any, error) {
	id, err := c.idParam("id")
	if err != nil {
		return nil, err
	}
	r, sid, err := c.loadSlo(id)
	if err != nil {
		return nil, err
	}
	nowHour := c.nowHour()
	window := int64(r.WindowDays) * 24 * 3600
	hours, err := loadSloHours(c.DB, sid, nowHour-window-sloBurnPoints*3600, nowHour)
	if err != nil {
		return nil, err
	}
	lat, allowed := 0.0, 1-float64(r.TargetPpm)/1e6
	if r.LatencyMs != nil {
		lat = float64(*r.LatencyMs)
	}
	d := sloDetail{sloRow: r, Burn: []sloBurnPoint{}, BurnDown: []sloBurnPoint{}, Incidents: []sloIncident{}}
	for i := sloBurnPoints - 1; i >= 0; i-- {
		at := nowHour - int64(i)*3600
		p := sloBurnPoint{At: at * 1000}
		if b, ok := badShare(hours, r.SLI, lat, at-3600, at); ok {
			p.Burn1h = ptr(b / allowed)
		}
		if b, ok := badShare(hours, r.SLI, lat, at-6*3600, at); ok {
			p.Burn6h = ptr(b / allowed)
		}
		if b, ok := badShare(hours, r.SLI, lat, at-window, at); ok {
			p.Remaining = ptr(1 - b/allowed)
		}
		d.Burn = append(d.Burn, p)
		d.BurnDown = append(d.BurnDown, p)
	}
	rows, err := c.DB.Query(`SELECT number,title,severity,status,opened_at FROM incidents WHERE service_id=? AND merged_into_id IS NULL AND opened_at>=?
ORDER BY opened_at DESC,id DESC LIMIT 10`, sid, stamp(c.Now().Add(-time.Duration(window)*time.Second)))
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var in sloIncident
		var at string
		if err = rows.Scan(&in.Number, &in.Title, &in.Severity, &in.Status, &at); err != nil {
			return nil, err
		}
		in.OpenedAt = stampMillis(at)
		d.Incidents = append(d.Incidents, in)
	}
	return d, rows.Err()
}

func (c *Ctx) checkSlo(b *sloBody) (serviceID, teamID int64, err error) {
	f := map[string]string{}
	b.Name = trimSpace(b.Name)
	if n := utf8.RuneCountInString(b.Name); n < 1 || n > 120 {
		f["name"] = c.Say("Enter a name of 1 to 120 characters.", "Skriv et navn på 1 til 120 tegn.")
	}
	if e := c.DB.QueryRow(`SELECT id,team_id FROM services WHERE key=? AND archived_at IS NULL`, b.ServiceKey).Scan(&serviceID, &teamID); e != nil {
		f["serviceKey"] = c.Say("Choose a service.", "Velg en tjeneste.")
	}
	switch b.SLI {
	case sloAvailability:
		b.LatencyMs = nil
		if b.TargetPpm < 900000 || b.TargetPpm > 999990 {
			f["targetPpm"] = c.Say("An availability target is 90 to 99.999 %.", "Et tilgjengelighetsmål er 90 til 99,999 %.")
		}
	case sloLatency:
		if b.LatencyMs == nil || *b.LatencyMs < 10 || *b.LatencyMs > 60000 {
			f["latencyMs"] = c.Say("Enter a threshold of 10 to 60 000 ms.", "Skriv en grense på 10 til 60 000 ms.")
		}
		if b.TargetPpm < 900000 || b.TargetPpm > 995000 {
			f["targetPpm"] = c.Say("A latency target is 90 to 99.5 %.", "Et responstidsmål er 90 til 99,5 %.")
		}
	default:
		f["sli"] = c.Say("Choose availability or latency.", "Velg tilgjengelighet eller responstid.")
	}
	if b.WindowDays != 7 && b.WindowDays != 28 && b.WindowDays != 30 {
		f["windowDays"] = c.Say("The window is 7, 28 or 30 days.", "Vinduet er 7, 28 eller 30 dager.")
	}
	if len(f) > 0 {
		return 0, 0, c.invalid(f)
	}
	return serviceID, teamID, nil
}

func (s *Server) createSlo(c *Ctx) (any, error) {
	var b sloBody
	if err := c.Decode(&b); err != nil {
		return nil, err
	}
	sid, team, err := c.checkSlo(&b)
	if err != nil {
		return nil, err
	}
	if err = c.ownsTeam(team); err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`INSERT INTO slos(name,service_id,sli,latency_ms,target_ppm,window_days) VALUES(?,?,?,?,?,?)`, b.Name, sid, b.SLI, b.LatencyMs, b.TargetPpm, b.WindowDays)
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err = c.Audit("slo.create", "slo", fmtID(id), "Created SLO "+b.Name, nil); err != nil {
		return nil, err
	}
	c.Status = 201
	r, _, err := c.loadSlo(id)
	return r, err
}

func (s *Server) updateSlo(c *Ctx) (any, error) {
	id, err := c.idParam("id")
	if err != nil {
		return nil, err
	}
	old, _, err := c.loadSlo(id)
	if err != nil {
		return nil, err
	}
	if err = c.ownsTeam(old.Team.ID); err != nil {
		return nil, err
	}
	var b sloBody
	if err = c.Decode(&b); err != nil {
		return nil, err
	}
	conflict := func() error {
		cur, _, e := c.loadSlo(id)
		if e != nil {
			return e
		}
		return &Problem{Status: 409, Code: "conflict", Message: c.Say("Someone else saved this SLO first.", "Noen andre lagret dette målet først."), Fields: map[string]string{}, Current: cur}
	}
	if b.Version != old.Version {
		return nil, conflict()
	}
	sid, team, err := c.checkSlo(&b)
	if err != nil {
		return nil, err
	}
	if err = c.ownsTeam(team); err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`UPDATE slos SET name=?,service_id=?,sli=?,latency_ms=?,target_ppm=?,window_days=?,version=version+1 WHERE id=? AND version=?`,
		b.Name, sid, b.SLI, b.LatencyMs, b.TargetPpm, b.WindowDays, id, b.Version)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return nil, conflict()
	}
	if err = c.Audit("slo.update", "slo", fmtID(id), "Changed SLO "+b.Name, nil); err != nil {
		return nil, err
	}
	r, _, err := c.loadSlo(id)
	return r, err
}

func (s *Server) deleteSlo(c *Ctx) (any, error) {
	id, err := c.idParam("id")
	if err != nil {
		return nil, err
	}
	old, _, err := c.loadSlo(id)
	if err != nil {
		return nil, err
	}
	if err = c.ownsTeam(old.Team.ID); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`DELETE FROM slos WHERE id=?`, id); err != nil {
		return nil, err
	}
	if err = c.Audit("slo.delete", "slo", fmtID(id), "Deleted SLO "+old.Name, nil); err != nil {
		return nil, err
	}
	c.Status = 204
	return nil, nil
}
