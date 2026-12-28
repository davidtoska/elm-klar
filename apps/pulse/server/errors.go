package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"net/url"
	"slices"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Screen 29 (X14): the list of error groups, one group with where its events come from, and the decisions people
// make about it. How groups follow the log lines is in errors_sync.go.

var (
	errorStatuses = []string{"unresolved", "resolved", "ignored"}
	errorLevels   = []string{"error", "fatal"}
)

var errorFields = map[string]ruleField{
	"status":    {kind: kindChoice, column: "g.status", choices: errorStatuses},
	"level":     {kind: kindChoice, column: "g.level", choices: errorLevels},
	"service":   {kind: kindText, column: "s.key"},
	"team":      {kind: kindText, column: "t.key"},
	"assignee":  {kind: kindText, column: "COALESCE(u.name,'')"},
	"regressed": {kind: kindChoice, column: "CASE k.regressed WHEN 1 THEN 'yes' ELSE 'no' END", choices: []string{"yes", "no"}},
}

type errorDeploy struct {
	ID         int64  `json:"id"`
	VersionTag string `json:"versionTag"`
	AuthorName string `json:"authorName"`
	At         int64  `json:"at"`
}

type errorRow struct {
	ID          int64   `json:"id"`
	Title       string  `json:"title"`
	Culprit     string  `json:"culprit"`
	Level       string  `json:"level"`
	ServiceKey  string  `json:"serviceKey"`
	ServiceName string  `json:"serviceName"`
	TeamKey     string  `json:"teamKey"`
	Status      string  `json:"status"`
	InNext      bool    `json:"inNextDeploy"`
	Regressed   bool    `json:"regressed"`
	AssigneeID  *int64  `json:"assigneeId"`
	AssigneeNme string  `json:"assigneeName"`
	Events      int64   `json:"events"`
	FirstSeen   int64   `json:"firstSeen"`
	LastSeen    int64   `json:"lastSeen"`
	Version     int     `json:"version"`
	Days        []int64 `json:"days"` // events in each of the last seven days of 24 hours, the newest last

	finger, service, template  int64
	firstDeploy, regressDeploy sql.NullInt64
	regressedAt                sql.NullInt64
}

const errorColumns = `g.id,g.title,g.culprit,g.level,s.key,s.name,t.key,g.status,g.resolved_next,k.regressed,g.assignee_id,COALESCE(u.name,''),k.events,g.first_seen,k.last_seen,g.version,g.fingerprint,g.service_id,g.template_id,g.first_seen_deploy_id,k.regressed_deploy_id,k.regressed_at`
const errorFrom = `error_groups g JOIN error_group_counters k ON k.group_id=g.id JOIN services s ON s.id=g.service_id JOIN teams t ON t.id=s.team_id LEFT JOIN users u ON u.id=g.assignee_id`

func scanError(rows interface{ Scan(...any) error }) (*errorRow, error) {
	r := errorRow{Days: make([]int64, 7)}
	err := rows.Scan(&r.ID, &r.Title, &r.Culprit, &r.Level, &r.ServiceKey, &r.ServiceName, &r.TeamKey, &r.Status, &r.InNext, &r.Regressed, &r.AssigneeID, &r.AssigneeNme, &r.Events, &r.FirstSeen, &r.LastSeen, &r.Version,
		&r.finger, &r.service, &r.template, &r.firstDeploy, &r.regressDeploy, &r.regressedAt)
	return &r, err
}

const dayMs = int64(24 * 3600 * 1000)

func (c *Ctx) fillDays(list []*errorRow) error {
	from := c.Now().UnixMilli() - 7*dayMs
	for _, r := range list {
		rows, err := c.DB.Query(`SELECT (ts-?)/?,COUNT(*) FROM logs WHERE fingerprint=? AND ts>=? GROUP BY 1`, from, dayMs, r.finger, from)
		if err != nil {
			return err
		}
		for rows.Next() {
			var day, n int64
			if err = rows.Scan(&day, &n); err != nil {
				rows.Close()
				return err
			}
			r.Days[min(day, 6)] += n
		}
		rows.Close()
	}
	return nil
}

func (c *Ctx) errorsList() (*klar.List, error) {
	l := &klar.List{
		Columns: errorColumns, From: errorFrom, Key: "g.id",
		Sorts: map[string]string{
			"title": "g.title COLLATE NOCASE", "service": "s.name COLLATE NOCASE", "level": "g.level", "status": "g.status",
			"events": "k.events", "firstSeen": "g.first_seen", "lastSeen": "k.last_seen", "assignee": "COALESCE(u.name,'') COLLATE NOCASE",
		},
		Sort: "lastSeen", Desc: true,
	}
	l.Search(c.Param("q"), "g.title", "g.culprit", "s.name", "s.key")
	return l, c.ruleList(l, errorFields)
}

func (s *Server) listErrors(c *Ctx) (any, error) {
	l, err := c.errorsList()
	if err != nil {
		return nil, err
	}
	var shown []*errorRow
	page, err := c.Page(l, func(rows *sql.Rows) (any, error) {
		r, err := scanError(rows)
		shown = append(shown, r)
		return r, err
	})
	if err != nil {
		return nil, err
	}
	return page, c.fillDays(shown)
}

func (c *Ctx) errorByID(id int64) (*errorRow, error) {
	r, err := scanError(c.DB.QueryRow(`SELECT `+errorColumns+` FROM `+errorFrom+` WHERE g.id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	return r, err
}

func (c *Ctx) errorDeploy(id sql.NullInt64) (*errorDeploy, error) {
	if !id.Valid {
		return nil, nil
	}
	d := errorDeploy{ID: id.Int64}
	var at string
	if err := c.DB.QueryRow(`SELECT d.version_tag,u.name,d.at FROM deploys d JOIN users u ON u.id=d.author_id WHERE d.id=?`, d.ID).Scan(&d.VersionTag, &d.AuthorName, &at); err != nil {
		return nil, err
	}
	d.At = stampMillis(at)
	return &d, nil
}

type errorHour struct {
	At      int64 `json:"at"`
	Events  int64 `json:"events"`
	Deploys int64 `json:"deploys"`
}

type errorShare struct {
	Name string `json:"name"`
	N    int64  `json:"n"`
}

type errorDetail struct {
	*errorRow
	Frames      []errorFrame  `json:"frames"`
	Introduced  *errorDeploy  `json:"introduced"`
	RegressedBy *errorDeploy  `json:"regressedBy"`
	RegressedAt *int64        `json:"regressedAt"`
	Hours       []errorHour   `json:"hours"`
	ByHost      []errorShare  `json:"byHost"`
	ByVersion   []errorShare  `json:"byVersion"`
	Newest      *LogLine      `json:"newest"`
	Incidents   []sloIncident `json:"incidents"`
}

const errorHours = 48

func (c *Ctx) errorDetail(id int64) (*errorDetail, error) {
	r, err := c.errorByID(id)
	if err != nil {
		return nil, err
	}
	d := &errorDetail{errorRow: r, ByHost: []errorShare{}, ByVersion: []errorShare{}, Incidents: []sloIncident{}}
	if err = c.fillDays([]*errorRow{r}); err != nil {
		return nil, err
	}
	var raw string
	if err = c.DB.QueryRow(`SELECT frames_json FROM error_templates WHERE id=?`, r.template).Scan(&raw); err != nil {
		return nil, err
	}
	if err = json.Unmarshal([]byte(raw), &d.Frames); err != nil {
		return nil, err
	}
	if d.Introduced, err = c.errorDeploy(r.firstDeploy); err != nil {
		return nil, err
	}
	if r.Regressed && r.regressedAt.Valid {
		d.RegressedAt = &r.regressedAt.Int64
		if d.RegressedBy, err = c.errorDeploy(r.regressDeploy); err != nil {
			return nil, err
		}
	}
	if err = c.errorEvents(d); err != nil {
		return nil, err
	}
	lines, err := queryLogLines(c.DB, `SELECT `+logColumns+` FROM `+logFrom+` WHERE l.fingerprint=? ORDER BY l.ts DESC,l.id DESC LIMIT 1`, r.finger)
	if err != nil {
		return nil, err
	}
	if len(lines) > 0 {
		d.Newest = &lines[0]
	}
	seen := stamp(time.UnixMilli(r.LastSeen))
	rows, err := c.DB.Query(`SELECT number,title,severity,status,opened_at FROM incidents WHERE service_id=? AND merged_into_id IS NULL AND opened_at<=? AND (resolved_at IS NULL OR resolved_at>=?) ORDER BY opened_at DESC LIMIT 5`, r.service, seen, seen)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var i sloIncident
		var at string
		if err = rows.Scan(&i.Number, &i.Title, &i.Severity, &i.Status, &at); err != nil {
			return nil, err
		}
		i.OpenedAt = stampMillis(at)
		d.Incidents = append(d.Incidents, i)
	}
	return d, rows.Err()
}

// errorEvents counts the kept events by hour (the last 48), by host and by the version in force.
func (c *Ctx) errorEvents(d *errorDetail) error {
	type version struct {
		at  int64
		tag string
	}
	var versions []version
	rows, err := c.DB.Query(`SELECT at,version_tag FROM deploys WHERE service_id=? ORDER BY at,id`, d.service)
	if err != nil {
		return err
	}
	for rows.Next() {
		var at string
		var v version
		if err = rows.Scan(&at, &v.tag); err != nil {
			rows.Close()
			return err
		}
		v.at = stampMillis(at)
		versions = append(versions, v)
	}
	rows.Close()
	const hour = int64(3600 * 1000)
	first := (c.Now().UnixMilli()/hour - errorHours + 1) * hour
	d.Hours = make([]errorHour, errorHours)
	for i := range d.Hours {
		d.Hours[i].At = first + int64(i)*hour
	}
	for _, v := range versions {
		if i := (v.at - first) / hour; v.at >= first && i < errorHours {
			d.Hours[i].Deploys++
		}
	}
	hosts, tags := map[string]int64{}, map[string]int64{}
	rows, err = c.DB.Query(`SELECT l.ts,h.name FROM logs l JOIN hosts h ON h.id=l.host_id WHERE l.fingerprint=?`, d.finger)
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var ts int64
		var host string
		if err = rows.Scan(&ts, &host); err != nil {
			return err
		}
		hosts[host]++
		if i := (ts - first) / hour; ts >= first && i < errorHours {
			d.Hours[i].Events++
		}
		i, _ := slices.BinarySearchFunc(versions, ts, func(v version, ts int64) int {
			if v.at <= ts {
				return -1
			}
			return 1
		})
		if i > 0 {
			tags[versions[i-1].tag]++
		}
	}
	d.ByHost, d.ByVersion = topShares(hosts), topShares(tags)
	return rows.Err()
}

func topShares(m map[string]int64) []errorShare {
	out := []errorShare{}
	for name, n := range m {
		out = append(out, errorShare{name, n})
	}
	slices.SortFunc(out, func(a, b errorShare) int {
		if a.N != b.N {
			return int(b.N - a.N)
		}
		if a.Name < b.Name {
			return -1
		}
		return 1
	})
	return out[:min(len(out), 10)]
}

func (s *Server) getError(c *Ctx) (any, error) {
	id, err := c.idParam("id")
	if err != nil {
		return nil, err
	}
	return c.errorDetail(id)
}

// listErrorEvents is GET /errors/:id/events: the newest lines of the group, at most 100, and how many are kept.
func (s *Server) listErrorEvents(c *Ctx) (any, error) {
	id, err := c.idParam("id")
	if err != nil {
		return nil, err
	}
	r, err := c.errorByID(id)
	if err != nil {
		return nil, err
	}
	lines, err := queryLogLines(c.DB, `SELECT `+logColumns+` FROM `+logFrom+` WHERE l.fingerprint=? ORDER BY l.ts DESC,l.id DESC LIMIT 100`, r.finger)
	return map[string]any{"items": lines, "total": r.Events}, err
}

type errorPatch struct {
	Status     *string `json:"status"`
	InNext     bool    `json:"inNextDeploy"`
	AssigneeID *int64  `json:"assigneeId"` // 0 takes the assignee away
	Version    int     `json:"version"`
}

func (c *Ctx) checkErrorPatch(p *errorPatch) error {
	f := map[string]string{}
	if p.Status == nil && p.AssigneeID == nil {
		f["status"] = c.Say("Say what to change.", "Si hva som skal endres.")
	}
	if p.Status != nil && !slices.Contains(errorStatuses, *p.Status) {
		f["status"] = c.Say("Use unresolved, resolved or ignored.", "Bruk unresolved, resolved eller ignored.")
	}
	if p.InNext && (p.Status == nil || *p.Status != "resolved") {
		f["inNextDeploy"] = c.Say("Only a resolved error can wait for the next deploy.", "Bare en løst feil kan vente på neste utrulling.")
	}
	if p.AssigneeID != nil && *p.AssigneeID != 0 && !c.activeUser(*p.AssigneeID) {
		f["assigneeId"] = c.Say("Choose an active person.", "Velg en aktiv person.")
	}
	if len(f) > 0 {
		return c.invalid(f)
	}
	return nil
}

// saveError writes a decision. A decision about the status ends "regressed": someone has looked at it.
func (c *Ctx) saveError(r *errorRow, p *errorPatch) error {
	if p.Status != nil {
		var at, deploy any
		if *p.Status == "resolved" {
			at = stamp(c.Now())
			var err error
			if deploy, err = deployAt(c.DB, r.service, c.Now().UnixMilli()); err != nil {
				return err
			}
		}
		if _, err := c.DB.Exec(`UPDATE error_groups SET status=?,resolved_at=?,resolved_next=?,resolved_deploy_id=? WHERE id=?`, *p.Status, at, p.InNext, deploy, r.ID); err != nil {
			return err
		}
		if _, err := c.DB.Exec(`UPDATE error_group_counters SET regressed=0,regressed_at=NULL,regressed_deploy_id=NULL WHERE group_id=?`, r.ID); err != nil {
			return err
		}
	}
	if p.AssigneeID != nil {
		var who any
		if *p.AssigneeID != 0 {
			who = *p.AssigneeID
		}
		if _, err := c.DB.Exec(`UPDATE error_groups SET assignee_id=? WHERE id=?`, who, r.ID); err != nil {
			return err
		}
	}
	_, err := c.DB.Exec(`UPDATE error_groups SET version=version+1 WHERE id=?`, r.ID)
	return err
}

func (s *Server) patchError(c *Ctx) (any, error) {
	id, err := c.idParam("id")
	if err != nil {
		return nil, err
	}
	r, err := c.errorByID(id)
	if err != nil {
		return nil, err
	}
	var p errorPatch
	if err = c.Decode(&p); err != nil {
		return nil, err
	}
	if err = c.checkErrorPatch(&p); err != nil {
		return nil, err
	}
	if p.Version != r.Version {
		current, err := c.errorDetail(id)
		if err != nil {
			return nil, err
		}
		return nil, &Problem{Status: 409, Code: "conflict", Message: c.Say("Someone else changed this error first.", "Noen andre endret denne feilen først."), Fields: map[string]string{}, Current: current}
	}
	if err = c.saveError(r, &p); err != nil {
		return nil, err
	}
	if err = c.Audit("error.update", "error", fmtID(id), "Changed error "+r.Title+" in "+r.ServiceName, map[string]any{"status": p.Status, "inNextDeploy": p.InNext, "assigneeId": p.AssigneeID}); err != nil {
		return nil, err
	}
	return c.errorDetail(id)
}

const bulkErrorLimit = 500

// bulkErrors is POST /errors/bulk: one decision about many groups. It needs no version. A group that already has the
// status is left alone. The answer lists what changed and, when they all had the same status, which: then an Undo can bring
// back exactly that.
func (s *Server) bulkErrors(c *Ctx) (any, error) {
	var b struct {
		seen
		IDs     []int64 `json:"ids"`
		Matches bool    `json:"matching"`
		Q       string  `json:"q"`
		Rule    string  `json:"rule"`
		Except  []int64 `json:"except"`
		Status  string  `json:"status"`
	}
	if err := c.Decode(&b); err != nil {
		return nil, err
	}
	if b.Matches {
		saved := c.R.URL.RawQuery
		c.R.URL.RawQuery = url.Values{"q": {b.Q}, "rule": {b.Rule}}.Encode()
		l, err := c.errorsList()
		c.R.URL.RawQuery = saved
		if err != nil {
			return nil, err
		}
		l.Columns, b.IDs = "g.id", nil
		if _, err = c.All(l, bulkErrorLimit+len(b.Except)+1, func(rows *sql.Rows) error {
			var id int64
			if err := rows.Scan(&id); err != nil {
				return err
			}
			if !slices.Contains(b.Except, id) {
				b.IDs = append(b.IDs, id)
			}
			return nil
		}); err != nil {
			return nil, err
		}
	}
	if len(b.IDs) == 0 || len(b.IDs) > bulkErrorLimit {
		return nil, c.invalid(map[string]string{"ids": c.Say("Choose 1 to 500 errors.", "Velg 1 til 500 feil.")})
	}
	p := errorPatch{Status: &b.Status}
	if err := c.checkErrorPatch(&p); err != nil {
		return nil, err
	}
	done, before := []int64{}, map[string]bool{}
	for _, id := range b.IDs {
		r, err := c.errorByID(id)
		if err != nil {
			return nil, err
		}
		if r.Status == b.Status || slices.Contains(done, id) {
			continue
		}
		if err = c.saveError(r, &p); err != nil {
			return nil, err
		}
		done = append(done, id)
		before[r.Status] = true
	}
	was := ""
	if len(before) == 1 {
		for status := range before {
			was = status
		}
	}
	if err := c.Audit("error.bulk", "error", "", fmt.Sprintf("%s: %s %d of %d errors", c.User.Name, b.Status, len(done), len(b.IDs)), map[string]any{"status": b.Status, "ids": done}); err != nil {
		return nil, err
	}
	return map[string]any{"done": done, "before": was, "unchanged": len(b.IDs) - len(done)}, nil
}
