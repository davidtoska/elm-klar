package main

import (
	"database/sql"
	"errors"
	"strconv"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// The deploy feed (plan X11, screen 9): every deploy anywhere, and the two records that say what a
// deploy changed.

const deployFeedFrom = deployFrom + ` JOIN teams t ON t.id=s.team_id`

// deployFeedFields adds the service and the team to the fields of a service's own deploy list.
var deployFeedFields = map[string]ruleField{
	"status":  deployFields["status"],
	"author":  deployFields["author"],
	"version": deployFields["version"],
	"service": {kind: kindText, column: "s.key"},
	"team":    {kind: kindText, column: "t.key"},
}

// followedByFaultSQL is true when a fault started on the deploy's service within 15 minutes after it.
const followedByFaultSQL = `EXISTS(SELECT 1 FROM fault_episodes e WHERE e.service_id=d.service_id AND e.started_at>=d.at AND e.started_at<=strftime('%Y-%m-%dT%H:%M:%SZ', d.at, '+15 minutes'))`

type feedDeploy struct {
	deployRow
	TeamKey         string `json:"teamKey"`
	FollowedByFault bool   `json:"followedByFault"`
}

// listDeploys is GET /deploys, newest first by default.
func (s *Server) listDeploys(c *Ctx) (any, error) {
	l := &klar.List{
		Columns: deployColumns + `,t.key,` + followedByFaultSQL, From: deployFeedFrom, Key: "d.id",
		Sorts: map[string]string{"at": "d.at", "service": "s.name COLLATE NOCASE", "version": "d.version_tag", "author": "u.name COLLATE NOCASE", "status": "d.status"},
		Sort:  "at", Desc: true,
	}
	l.Where("d.at <= ?", stamp(c.Now().Add(time.Second)))
	l.Search(c.Param("q"), "d.version_tag", "d.commit_sha", "d.note", "u.name", "s.name", "s.key")
	if err := c.ruleList(l, deployFeedFields); err != nil {
		return nil, err
	}
	return c.Page(l, func(rows *sql.Rows) (any, error) {
		var r feedDeploy
		var at string
		var rb sql.NullString
		if err := rows.Scan(&r.ID, &r.ServiceKey, &r.ServiceName, &r.VersionTag, &r.CommitSha, &r.AuthorID, &r.AuthorName, &at, &r.Status, &r.Note, &rb, &r.RolledBackBy, &r.TeamKey, &r.FollowedByFault); err != nil {
			return nil, err
		}
		r.At = stampMillis(at)
		if rb.Valid {
			ms := stampMillis(rb.String)
			r.RolledBackAt = &ms
		}
		return r, nil
	})
}

// impactWindow is the mean of four metrics over the 30 minutes on one side of a deploy.
type impactWindow struct {
	From      int64    `json:"from"`
	To        int64    `json:"to"`
	Minutes   int      `json:"minutes"`
	ErrorRate *float64 `json:"errorRate"`
	P95       *float64 `json:"p95"`
	Requests  *float64 `json:"requests"`
	CPU       *float64 `json:"cpu"`
}

type impactIncident struct {
	Number   int    `json:"number"`
	Title    string `json:"title"`
	Severity string `json:"severity"`
	Status   string `json:"status"`
}

const impactMinutes = 30

// windowOf reads the model, which stored telemetry equals, over [from, to) minutes and not past now.
func windowOf(ms *modelService, fromMin, toMin, nowMin int64) impactWindow {
	w := impactWindow{From: fromMin * 60000, To: toMin * 60000}
	var req, errs, p95, cpu float64
	for m := fromMin; m < toMin && m <= nowMin; m++ {
		req += valueAt(ms, "requests", m)
		errs += valueAt(ms, "errors", m)
		p95 += valueAt(ms, "latency_p95", m)
		cpu += valueAt(ms, "cpu", m)
		w.Minutes++
	}
	if w.Minutes == 0 {
		return w
	}
	n := float64(w.Minutes)
	if req > 0 {
		w.ErrorRate = roundTo(100*errs/req, 4)
	}
	w.P95 = roundTo(p95/n, 2)
	w.Requests = roundTo(req/n, 1)
	w.CPU = roundTo(cpu/n, 2)
	return w
}

// deployImpact is GET /deploys/:id/impact: two records, 30 minutes before and 30 minutes after.
func (s *Server) deployImpact(c *Ctx) (any, error) {
	id, err := strconv.ParseInt(c.R.PathValue("id"), 10, 64)
	if err != nil || id < 1 {
		return nil, c.NotFound()
	}
	var svc int64
	var at string
	err = c.DB.QueryRow(`SELECT service_id,at FROM deploys WHERE id=?`, id).Scan(&svc, &at)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	model, err := loadModel(c.DB)
	if err != nil {
		return nil, err
	}
	ms := model.byID[svc]
	if ms == nil {
		return nil, c.NotFound()
	}
	deployMin := parseStamp(at).Unix() / 60
	nowMin := minuteOf(c.Now())
	out := map[string]any{
		"deployId": id,
		"before":   windowOf(ms, deployMin-impactMinutes, deployMin, nowMin),
		"after":    windowOf(ms, deployMin, deployMin+impactMinutes, nowMin),
	}
	rows, err := c.DB.Query(`SELECT i.number,i.title,i.severity,i.status FROM incidents i JOIN incident_services x ON x.incident_id=i.id
WHERE x.service_id=? AND i.merged_into_id IS NULL AND i.opened_at>=? AND i.opened_at<=? ORDER BY i.opened_at,i.number`,
		svc, at, stamp(parseStamp(at).Add(90*time.Minute)))
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	incidents := []impactIncident{}
	for rows.Next() {
		var i impactIncident
		if err = rows.Scan(&i.Number, &i.Title, &i.Severity, &i.Status); err != nil {
			return nil, err
		}
		incidents = append(incidents, i)
	}
	out["incidents"] = incidents
	return out, rows.Err()
}
