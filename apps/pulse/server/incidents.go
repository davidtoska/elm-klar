package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"strconv"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Incidents, the read side (plan S16): the list, its CSV export, the detail with the suspect deploy,
// runbooks and similar incidents, and the events of the timeline, paged backwards.

var (
	incidentSeverities = []string{"sev1", "sev2", "sev3", "sev4"}
	incidentStatuses   = []string{"triggered", "acknowledged", "mitigated", "resolved"}
	incidentSources    = []string{"alert", "manual"}
)

type serviceRef struct {
	Key  string `json:"key"`
	Name string `json:"name"`
}

// incidentOut is one row of GET /incidents. The unexported fields are what the handlers need.
type incidentOut struct {
	id, serviceID    int64
	policyID         *int64
	summary          string
	Number           int64      `json:"number"`
	Title            string     `json:"title"`
	Severity         string     `json:"severity"`
	Status           string     `json:"status"`
	Service          serviceRef `json:"service"`
	Commander        *personOut `json:"commander"`
	Comms            *personOut `json:"comms"`
	OpenedAt         int64      `json:"openedAt"`
	AckedAt          *int64     `json:"ackedAt"`
	AckedBy          *personOut `json:"ackedBy"`
	MitigatedAt      *int64     `json:"mitigatedAt"`
	ResolvedAt       *int64     `json:"resolvedAt"`
	Source           string     `json:"source"`
	CustomerImpact   bool       `json:"customerImpact"`
	EscalationLevel  int        `json:"escalationLevel"`
	NextEscalationAt *int64     `json:"nextEscalationAt"`
	EpisodeID        *int64     `json:"episodeId"`
	MergedInto       *int64     `json:"mergedInto"`
	ServiceCount     int        `json:"serviceCount"`
	Version          int        `json:"version"`
	// Revision is the newest event of the timeline. Everything that happens to an incident writes one, also what
	// leaves the version alone (rule V), so it says which state of the incident a person looked at. See seen.
	Revision int64 `json:"revision"`
}

// seen is what a person looked at when they pressed: the client sends it with a change that can be wanted again
// later in the same words. No handler reads it. It is part of the request, so that the same press again after a
// lost answer is a repeat (the same Idempotency-Key), and a press after something has happened is a new change
// and not answered with the outcome of the old one. Decode refuses a field that no body names, hence the type.
type seen struct {
	Seen string `json:"seen"`
}

const incidentFrom = `incidents i JOIN services s ON s.id=i.service_id LEFT JOIN users cu ON cu.id=i.commander_id LEFT JOIN users mu ON mu.id=i.comms_id LEFT JOIN users au ON au.id=i.acked_by LEFT JOIN incidents mi ON mi.id=i.merged_into_id`

const incidentColumns = `i.id,i.number,i.title,i.severity,i.status,i.service_id,s.key,s.name,i.commander_id,cu.name,i.comms_id,mu.name,i.acked_by,au.name,i.opened_at,i.acked_at,i.mitigated_at,i.resolved_at,i.source,i.customer_impact,i.escalation_level,i.next_escalation_at,i.policy_id,i.episode_id,mi.number,i.version,i.summary_md,(SELECT COUNT(*) FROM incident_services x WHERE x.incident_id=i.id),` + incidentRevision

const incidentRevision = `(SELECT COALESCE(MAX(y.id),0) FROM incident_events y WHERE y.incident_id=i.id)`

func optMillis(s sql.NullString) *int64 {
	if !s.Valid {
		return nil
	}
	ms := stampMillis(s.String)
	return &ms
}

func optPerson(id sql.NullInt64, name sql.NullString) *personOut {
	if !id.Valid {
		return nil
	}
	return &personOut{ID: id.Int64, Name: name.String}
}

func optInt(n sql.NullInt64) *int64 {
	if !n.Valid {
		return nil
	}
	return &n.Int64
}

func scanIncident(r interface{ Scan(...any) error }) (incidentOut, error) {
	var o incidentOut
	var cid, mid, aid, pid, eid, mnum sql.NullInt64
	var cname, mname, aname sql.NullString
	var opened string
	var acked, mit, res, next sql.NullString
	err := r.Scan(&o.id, &o.Number, &o.Title, &o.Severity, &o.Status, &o.serviceID, &o.Service.Key, &o.Service.Name, &cid, &cname, &mid, &mname, &aid, &aname,
		&opened, &acked, &mit, &res, &o.Source, &o.CustomerImpact, &o.EscalationLevel, &next, &pid, &eid, &mnum, &o.Version, &o.summary, &o.ServiceCount, &o.Revision)
	if err != nil {
		return o, err
	}
	o.Commander, o.Comms, o.AckedBy = optPerson(cid, cname), optPerson(mid, mname), optPerson(aid, aname)
	o.OpenedAt = stampMillis(opened)
	o.AckedAt, o.MitigatedAt, o.ResolvedAt, o.NextEscalationAt = optMillis(acked), optMillis(mit), optMillis(res), optMillis(next)
	o.policyID, o.EpisodeID, o.MergedInto = optInt(pid), optInt(eid), optInt(mnum)
	return o, nil
}

// incidentFields is the whitelist of the incident list's filter bar (rule=).
var incidentFields = map[string]ruleField{
	"status":    {kind: kindChoice, column: "i.status", choices: incidentStatuses},
	"severity":  {kind: kindChoice, column: "i.severity", choices: incidentSeverities},
	"source":    {kind: kindChoice, column: "i.source", choices: incidentSources},
	"service":   {kind: kindText, column: "s.key"},
	"title":     {kind: kindText, column: "i.title"},
	"commander": {kind: kindText, column: "COALESCE(cu.name,'')"},
	"opened":    {kind: kindDate, column: "CAST(strftime('%s',i.opened_at) AS INTEGER)"},
}

// incidentsList reads the request of the list, its export and the bulk target, which share parameters.
func (c *Ctx) incidentsList() (*klar.List, error) {
	l := &klar.List{
		Columns: incidentColumns, From: incidentFrom, Key: "i.id",
		Sorts: map[string]string{
			"number": "i.number", "opened": "i.opened_at", "title": "i.title COLLATE NOCASE", "service": "s.name COLLATE NOCASE",
			"severity":  "i.severity",
			"status":    "CASE i.status WHEN 'triggered' THEN 0 WHEN 'acknowledged' THEN 1 WHEN 'mitigated' THEN 2 ELSE 3 END",
			"commander": "COALESCE(cu.name,'') COLLATE NOCASE",
		},
		Sort: "opened", Desc: true,
	}
	l.Search(c.Param("q"), "i.title", "s.name", "s.key", "('INC-'||i.number)")
	return l, c.ruleList(l, incidentFields)
}

func (s *Server) listIncidents(c *Ctx) (any, error) {
	l, err := c.incidentsList()
	if err != nil {
		return nil, err
	}
	return c.Page(l, func(rows *sql.Rows) (any, error) { return scanIncident(rows) })
}

// exportIncidents is GET /incidents/export.csv: every incident the list parameters match.
func (s *Server) exportIncidents(c *Ctx) (any, error) {
	l, err := c.incidentsList()
	if err != nil {
		return nil, err
	}
	var lines []incidentOut
	total, err := c.All(l, maxExportRows, func(rows *sql.Rows) error {
		o, err := scanIncident(rows)
		lines = append(lines, o)
		return err
	})
	if err != nil {
		return nil, err
	}
	if err = c.Audit("export.csv", "incident", "", "Exported the incidents list", map[string]any{"rows": len(lines)}); err != nil {
		return nil, err
	}
	w := c.csvWriter("pulse-incidents-"+c.Now().UTC().Format("2006-01-02")+".csv", []string{c.Say("Number", "Nummer"), c.Say("Title", "Tittel"), c.Say("Severity", "Alvorlighet"), "Status", c.Say("Service", "Tjeneste"),
		c.Say("Commander", "Leder"), c.Say("Opened", "Åpnet"), c.Say("Acknowledged", "Bekreftet"), c.Say("Resolved", "Løst"), c.Say("Source", "Kilde")})
	iso := func(ms *int64) string {
		if ms == nil {
			return ""
		}
		return stamp(time.UnixMilli(*ms))
	}
	for _, o := range lines {
		cmd := ""
		if o.Commander != nil {
			cmd = o.Commander.Name
		}
		_ = w.Write([]string{"INC-" + strconv.FormatInt(o.Number, 10), csvCell(o.Title), o.Severity, o.Status, csvCell(o.Service.Name), csvCell(cmd),
			stamp(time.UnixMilli(o.OpenedAt)), iso(o.AckedAt), iso(o.ResolvedAt), o.Source})
	}
	if total > maxExportRows {
		_ = w.Write([]string{c.Say("Cut at "+strconv.Itoa(maxExportRows)+" rows.", "Kuttet ved "+strconv.Itoa(maxExportRows)+" rader.")})
	}
	return w.file(), nil
}

type pageOut struct {
	ID      int64      `json:"id"`
	User    *personOut `json:"user"`
	Level   int        `json:"level"`
	Channel string     `json:"channel"`
	SentAt  int64      `json:"sentAt"`
	AckedAt *int64     `json:"ackedAt"`
	Result  string     `json:"result"`
}

type suspectOut struct {
	ID            int64      `json:"id"`
	ServiceKey    string     `json:"serviceKey"`
	ServiceName   string     `json:"serviceName"`
	Team          teamRef    `json:"team"` // who may roll it back
	VersionTag    string     `json:"versionTag"`
	CommitSha     string     `json:"commitSha"`
	Author        *personOut `json:"author"`
	At            int64      `json:"at"`
	MinutesBefore int        `json:"minutesBefore"`
	Note          string     `json:"note"`
	RolledBack    bool       `json:"rolledBack"`
	RolledBackAt  *int64     `json:"rolledBackAt"`
}

type runbookOut struct {
	Kind     string `json:"kind"` // rule or service
	Title    string `json:"title"`
	Markdown string `json:"markdown"`
	URL      string `json:"url"`
}

type similarOut struct {
	Number     int64  `json:"number"`
	Title      string `json:"title"`
	Severity   string `json:"severity"`
	Status     string `json:"status"`
	OpenedAt   int64  `json:"openedAt"`
	ResolvedAt *int64 `json:"resolvedAt"`
}

type policyRef struct {
	ID      int64  `json:"id"`
	Name    string `json:"name"`
	Levels  int    `json:"levels"`
	Repeat  int    `json:"repeat"`
	MaxStep int    `json:"maxStep"`
}

// incidentAlert is a linked alert event with the state of its (rule, service) pair now: the event says
// what happened when the incident took it in, `state` says whether it still is so.
type incidentAlert struct {
	alertEventRow
	State string `json:"state"`
}

// incidentDetail is GET /incidents/:number and the "current" of a conflict.
type incidentDetail struct {
	incidentOut
	Summary       string          `json:"summary"`
	Policy        *policyRef      `json:"policy"`
	Services      []serviceRef    `json:"services"`
	Alerts        []incidentAlert `json:"alerts"`
	Pages         []pageOut       `json:"pages"`
	SuspectDeploy *suspectOut     `json:"suspectDeploy"`
	Runbooks      []runbookOut    `json:"runbooks"`
	Similar       []similarOut    `json:"similar"`
	PostmortemID  *int64          `json:"postmortemId"`
	EventCount    int             `json:"eventCount"`
	// Paged is the page an escalation or Add responder just sent; no other answer has it.
	Paged *pageOut `json:"paged,omitempty"`
}

// incidentByNumber loads one incident by its number or answers 404.
func (c *Ctx) incidentByNumber(number int64) (incidentOut, error) {
	o, err := scanIncident(c.DB.QueryRow(`SELECT `+incidentColumns+` FROM `+incidentFrom+` WHERE i.number=?`, number))
	if errors.Is(err, sql.ErrNoRows) {
		return o, c.NotFound()
	}
	return o, err
}

func (c *Ctx) numberParam() (int64, error) {
	n, err := strconv.ParseInt(c.R.PathValue("number"), 10, 64)
	if err != nil || n < 1 {
		return 0, c.NotFound()
	}
	return n, nil
}

// suspectDeployOf is the newest deploy of one of the incident's services in the 90 minutes before it
// opened; the deploy that started the incident's own fault episode wins.
func suspectDeployOf(db DB, o *incidentOut, serviceIDs []int64) (*suspectOut, error) {
	opened := time.UnixMilli(o.OpenedAt).UTC()
	args := []any{stamp(opened.Add(-90 * time.Minute)), stamp(opened)}
	for _, id := range serviceIDs {
		args = append(args, id)
	}
	prefer := int64(0)
	if o.EpisodeID != nil {
		_ = db.QueryRow(`SELECT COALESCE(deploy_id,0) FROM fault_episodes WHERE id=?`, *o.EpisodeID).Scan(&prefer)
	}
	args = append(args, prefer)
	var d suspectOut
	var at string
	var rb sql.NullString
	var author int64
	var authorName string
	err := db.QueryRow(`SELECT d.id,s.key,s.name,t.id,t.key,t.name,t.color_hex,d.version_tag,d.commit_sha,d.author_id,u.name,d.at,d.note,d.status,d.rolled_back_at
FROM deploys d JOIN services s ON s.id=d.service_id JOIN teams t ON t.id=s.team_id JOIN users u ON u.id=d.author_id
WHERE d.at>=? AND d.at<=? AND d.service_id IN (`+placeholders(len(serviceIDs))+`)
ORDER BY (d.id=?) DESC, d.at DESC, d.id DESC LIMIT 1`, args...).
		Scan(&d.ID, &d.ServiceKey, &d.ServiceName, &d.Team.ID, &d.Team.Key, &d.Team.Name, &d.Team.ColorHex, &d.VersionTag, &d.CommitSha, &author, &authorName, &at, &d.Note, new(string), &rb)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	d.Author = &personOut{ID: author, Name: authorName}
	d.At = stampMillis(at)
	d.MinutesBefore = int(opened.Sub(parseStamp(at)).Minutes())
	d.RolledBack = rb.Valid
	d.RolledBackAt = optMillis(rb)
	return &d, nil
}

func (c *Ctx) incidentDetailOf(o incidentOut) (*incidentDetail, error) {
	d := &incidentDetail{incidentOut: o, Summary: o.summary, Services: []serviceRef{}, Alerts: []incidentAlert{}, Pages: []pageOut{}, Runbooks: []runbookOut{}, Similar: []similarOut{}}
	db := c.DB
	// Services, with their ids for the suspect deploy.
	var ids []int64
	rows, err := db.Query(`SELECT s.id,s.key,s.name,s.runbook_url FROM incident_services x JOIN services s ON s.id=x.service_id WHERE x.incident_id=? ORDER BY (s.id=?) DESC, s.name`, o.id, o.serviceID)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var id int64
		var ref serviceRef
		var url string
		if err = rows.Scan(&id, &ref.Key, &ref.Name, &url); err != nil {
			rows.Close()
			return nil, err
		}
		ids = append(ids, id)
		d.Services = append(d.Services, ref)
		if url != "" {
			d.Runbooks = append(d.Runbooks, runbookOut{Kind: "service", Title: ref.Name, URL: url})
		}
	}
	rows.Close()
	if len(ids) == 0 {
		ids = []int64{o.serviceID}
	}
	if o.policyID != nil {
		var p policyRef
		err = db.QueryRow(`SELECT p.id,p.name,p."repeat",(SELECT COUNT(*) FROM escalation_levels WHERE policy_id=p.id) FROM escalation_policies p WHERE p.id=?`, *o.policyID).Scan(&p.ID, &p.Name, &p.Repeat, &p.Levels)
		if err == nil {
			p.MaxStep = p.Levels * (p.Repeat + 1)
			d.Policy = &p
		} else if !errors.Is(err, sql.ErrNoRows) {
			return nil, err
		}
	}
	// Alerts and the runbooks of their rules.
	rows, err = db.Query(`SELECT `+alertEventColumns+` FROM `+alertEventFrom+` JOIN incident_alerts ia ON ia.alert_event_id=e.id WHERE ia.incident_id=? ORDER BY e.at,e.id`, o.id)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		a, err := scanAlertEvent(rows)
		if err != nil {
			rows.Close()
			return nil, err
		}
		d.Alerts = append(d.Alerts, incidentAlert{alertEventRow: a, State: a.To})
	}
	rows.Close()
	for i := range d.Alerts {
		var now string
		err := db.QueryRow(`SELECT st.state FROM alert_states st JOIN alert_events e ON e.rule_id=st.rule_id AND e.service_id=st.service_id WHERE e.id=?`, d.Alerts[i].ID).Scan(&now)
		if err == nil {
			d.Alerts[i].State = now
		} else if !errors.Is(err, sql.ErrNoRows) {
			return nil, err
		}
	}
	rows, err = db.Query(`SELECT DISTINCT r.id,r.name,r.runbook_md FROM incident_alerts ia JOIN alert_events e ON e.id=ia.alert_event_id JOIN alert_rules r ON r.id=e.rule_id WHERE ia.incident_id=? AND r.runbook_md<>'' ORDER BY r.id`, o.id)
	if err != nil {
		return nil, err
	}
	var rules []runbookOut
	for rows.Next() {
		var id int64
		var rb runbookOut
		if err = rows.Scan(&id, &rb.Title, &rb.Markdown); err != nil {
			rows.Close()
			return nil, err
		}
		rb.Kind = "rule"
		rules = append(rules, rb)
	}
	rows.Close()
	d.Runbooks = append(rules, d.Runbooks...)
	// Pages.
	rows, err = db.Query(`SELECT p.id,p.user_id,u.name,p.level,p.channel,p.sent_at,p.acked_at,p.result FROM pages p JOIN users u ON u.id=p.user_id WHERE p.incident_id=? ORDER BY p.sent_at,p.id`, o.id)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var p pageOut
		var uid int64
		var name, sent string
		var acked sql.NullString
		if err = rows.Scan(&p.ID, &uid, &name, &p.Level, &p.Channel, &sent, &acked, &p.Result); err != nil {
			rows.Close()
			return nil, err
		}
		p.User, p.SentAt, p.AckedAt = &personOut{ID: uid, Name: name}, stampMillis(sent), optMillis(acked)
		d.Pages = append(d.Pages, p)
	}
	rows.Close()
	// Similar: the newest earlier incidents on the same service.
	rows, err = db.Query(`SELECT number,title,severity,status,opened_at,resolved_at FROM incidents WHERE service_id=? AND id<>? AND opened_at<=? ORDER BY opened_at DESC,id DESC LIMIT 5`, o.serviceID, o.id, stamp(time.UnixMilli(o.OpenedAt)))
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var s similarOut
		var opened string
		var res sql.NullString
		if err = rows.Scan(&s.Number, &s.Title, &s.Severity, &s.Status, &opened, &res); err != nil {
			rows.Close()
			return nil, err
		}
		s.OpenedAt, s.ResolvedAt = stampMillis(opened), optMillis(res)
		d.Similar = append(d.Similar, s)
	}
	rows.Close()
	if d.SuspectDeploy, err = suspectDeployOf(db, &o, ids); err != nil {
		return nil, err
	}
	var postmortem sql.NullInt64
	if err = db.QueryRow(`SELECT (SELECT id FROM postmortems WHERE incident_id=?1),(SELECT COUNT(*) FROM incident_events WHERE incident_id=?1)`, o.id).Scan(&postmortem, &d.EventCount); err != nil {
		return nil, err
	}
	d.PostmortemID = optInt(postmortem)
	return d, nil
}

func (s *Server) getIncident(c *Ctx) (any, error) {
	n, err := c.numberParam()
	if err != nil {
		return nil, err
	}
	o, err := c.incidentByNumber(n)
	if err != nil {
		return nil, err
	}
	return c.incidentDetailOf(o)
}

type eventOut struct {
	ID       int64           `json:"id"`
	At       int64           `json:"at"`
	Kind     string          `json:"kind"`
	Actor    *personOut      `json:"actor"`
	Body     string          `json:"body"`
	Data     json.RawMessage `json:"data"`
	IsPublic bool            `json:"isPublic"`
}

const eventColumns = `e.id,e.at,e.kind,e.actor_id,u.name,e.body_md,e.data_json,e.is_public`

func scanEvent(r interface{ Scan(...any) error }) (eventOut, error) {
	var e eventOut
	var at, data string
	var aid sql.NullInt64
	var aname sql.NullString
	err := r.Scan(&e.ID, &at, &e.Kind, &aid, &aname, &e.Body, &data, &e.IsPublic)
	e.At = stampMillis(at)
	e.Actor, e.Data = optPerson(aid, aname), json.RawMessage(data)
	return e, err
}

// getIncidentEvents is GET /incidents/:number/events?before=<event id>&limit=: newest first, one
// page back from the cursor; hasMore says whether older events remain.
func (s *Server) getIncidentEvents(c *Ctx) (any, error) {
	n, err := c.numberParam()
	if err != nil {
		return nil, err
	}
	o, err := c.incidentByNumber(n)
	if err != nil {
		return nil, err
	}
	limit := 100
	if v := c.Param("limit"); v != "" {
		if limit, err = strconv.Atoi(v); err != nil || limit < 1 || limit > 200 {
			return nil, c.Invalid("limit", "Use 1 to 200.", "Bruk 1 til 200.")
		}
	}
	where, args := `e.incident_id=?`, []any{o.id}
	if v := c.Param("before"); v != "" {
		id, err := strconv.ParseInt(v, 10, 64)
		if err != nil || id < 1 {
			return nil, c.Invalid("before", "Use an event id.", "Bruk en hendelses-id.")
		}
		var at string
		if err = c.DB.QueryRow(`SELECT at FROM incident_events WHERE id=? AND incident_id=?`, id, o.id).Scan(&at); err != nil {
			return nil, c.Invalid("before", "No such event in this incident.", "Ingen slik hendelse i denne saken.")
		}
		where += ` AND (e.at<? OR (e.at=? AND e.id<?))`
		args = append(args, at, at, id)
	}
	rows, err := c.DB.Query(`SELECT `+eventColumns+` FROM incident_events e LEFT JOIN users u ON u.id=e.actor_id WHERE `+where+` ORDER BY e.at DESC,e.id DESC LIMIT ?`, append(args, limit+1)...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []eventOut{}
	for rows.Next() {
		e, err := scanEvent(rows)
		if err != nil {
			return nil, err
		}
		items = append(items, c.localEvent(e))
	}
	if err = rows.Err(); err != nil {
		return nil, err
	}
	more := len(items) > limit
	if more {
		items = items[:limit]
	}
	var total int
	if err = c.DB.QueryRow(`SELECT COUNT(*) FROM incident_events WHERE incident_id=?`, o.id).Scan(&total); err != nil {
		return nil, err
	}
	var next *int64
	if more {
		next = &items[len(items)-1].ID
	}
	return map[string]any{"items": items, "total": total, "hasMore": more, "nextBefore": next}, nil
}

func (c *Ctx) eventByID(id int64) (eventOut, error) {
	e, err := scanEvent(c.DB.QueryRow(`SELECT `+eventColumns+` FROM incident_events e LEFT JOIN users u ON u.id=e.actor_id WHERE e.id=?`, id))
	return c.localEvent(e), err
}

func incidentLabel(n int64) string { return fmt.Sprintf("INC-%d", n) }
