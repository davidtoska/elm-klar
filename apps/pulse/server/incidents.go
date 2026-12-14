package main

import (
	"database/sql"
	"errors"
)

type Person struct {
	ID   int64  `json:"id"`
	Name string `json:"name"`
}

type IncidentRow struct {
	ID          int64   `json:"id"`
	Title       string  `json:"title"`
	Summary     string  `json:"summary"`
	Severity    string  `json:"severity"`
	Status      string  `json:"status"`
	Service     string  `json:"service"`
	ServiceName string  `json:"serviceName"`
	Commander   *Person `json:"commander"`
	AlertRule   *int64  `json:"alertRule"`
	Version     int     `json:"version"`
	StartedAt   string  `json:"startedAt"`
	ResolvedAt  string  `json:"resolvedAt"`
	UpdatedAt   string  `json:"updatedAt"`
}

type IncidentEvent struct {
	ID       int64   `json:"id"`
	At       string  `json:"at"`
	Actor    *Person `json:"actor"`
	Kind     string  `json:"kind"`
	Body     string  `json:"body"`
	OldValue string  `json:"oldValue"`
	NewValue string  `json:"newValue"`
}

const incidentSelect = `SELECT i.id,i.title,i.summary,i.severity,i.status,COALESCE(s.key,''),COALESCE(s.name,''),i.commander,COALESCE(u.name,''),i.alert_rule,i.version,i.started_at,i.resolved_at,i.updated_at
FROM incidents i LEFT JOIN services s ON s.id=i.service LEFT JOIN users u ON u.id=i.commander `

func scanIncident(r interface{ Scan(...any) error }) (IncidentRow, error) {
	var i IncidentRow
	var cid, alert sql.NullInt64
	var cname string
	err := r.Scan(&i.ID, &i.Title, &i.Summary, &i.Severity, &i.Status, &i.Service, &i.ServiceName, &cid, &cname, &alert, &i.Version, &i.StartedAt, &i.ResolvedAt, &i.UpdatedAt)
	if cid.Valid {
		i.Commander = &Person{cid.Int64, cname}
	}
	if alert.Valid {
		i.AlertRule = &alert.Int64
	}
	return i, err
}

func listIncidentRows(db DB, cond string, args []any, order string, limit, offset int) ([]IncidentRow, error) {
	rows, err := db.Query(incidentSelect+cond+" "+order+` LIMIT ? OFFSET ?`, append(append([]any{}, args...), limit, offset)...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []IncidentRow{}
	for rows.Next() {
		i, err := scanIncident(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, i)
	}
	return out, rows.Err()
}

func (s *Server) listIncidents(c *Ctx) (any, error) {
	w := &where{}
	if q := c.q("q"); q != "" {
		w.add(`(i.title LIKE ? ESCAPE '\' OR i.summary LIKE ? ESCAPE '\')`, likePattern(q), likePattern(q))
	}
	w.in("i.status", c.csv("status"))
	w.in("i.severity", c.csv("severity"))
	w.in("s.key", c.csv("service"))
	if c.q("open") == "true" {
		w.add("i.status<>'resolved'")
	}
	if v := c.q("commander"); v != "" {
		w.add("i.commander=?", v)
	}
	p := c.paging(25)
	var total int
	if err := c.db.QueryRow(`SELECT count(*) FROM incidents i LEFT JOIN services s ON s.id=i.service`+w.sql(), w.args...).Scan(&total); err != nil {
		return nil, err
	}
	order := c.sortClause(map[string]string{"started": "i.started_at", "severity": "i.severity", "status": "i.status", "title": "i.title", "updated": "i.updated_at"}, "i.started_at DESC, i.id DESC")
	items, err := listIncidentRows(c.db, w.sql(), w.args, "ORDER BY "+order, p.Size, p.Offset)
	if err != nil {
		return nil, err
	}
	return Page{items, total, p.Page, p.Size}, nil
}

func incidentEvents(db DB, id int64) ([]IncidentEvent, error) {
	rows, err := db.Query(`SELECT e.id,e.at,e.actor,COALESCE(u.name,''),e.kind,e.body,e.old_value,e.new_value FROM incident_events e LEFT JOIN users u ON u.id=e.actor WHERE e.incident=? ORDER BY e.at,e.id`, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []IncidentEvent{}
	for rows.Next() {
		var e IncidentEvent
		var actor sql.NullInt64
		var name string
		if err = rows.Scan(&e.ID, &e.At, &actor, &name, &e.Kind, &e.Body, &e.OldValue, &e.NewValue); err != nil {
			return nil, err
		}
		if actor.Valid {
			e.Actor = &Person{actor.Int64, name}
		}
		out = append(out, e)
	}
	return out, rows.Err()
}

func (s *Server) getIncident(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	return incidentDetail(c.db, id)
}

func incidentDetail(db DB, id int64) (any, error) {
	inc, err := scanIncident(db.QueryRow(incidentSelect+`WHERE i.id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return nil, errNotFound
	}
	if err != nil {
		return nil, err
	}
	events, err := incidentEvents(db, id)
	if err != nil {
		return nil, err
	}
	return map[string]any{"incident": inc, "events": events}, nil
}

type incidentInput struct {
	Title     string `json:"title"`
	Summary   string `json:"summary"`
	Severity  string `json:"severity"`
	Status    string `json:"status"`
	Service   string `json:"service"`
	Commander *int64 `json:"commander"`
	AlertRule *int64 `json:"alertRule"`
	Version   int    `json:"version"`
}

func (s *Server) lookupService(db DB, key string, f check) any {
	if key == "" {
		return nil
	}
	var id int64
	if err := db.QueryRow(`SELECT id FROM services WHERE key=?`, key).Scan(&id); err != nil {
		f["service"] = "Unknown service."
		return nil
	}
	return id
}

func userName(db DB, id int64) (string, bool) {
	var name string
	err := db.QueryRow(`SELECT name FROM users WHERE id=? AND active=1`, id).Scan(&name)
	return name, err == nil
}

func (s *Server) createIncident(c *Ctx) (int, any, error) {
	var in incidentInput
	if err := c.decode(&in); err != nil {
		return 0, nil, err
	}
	f := check{}
	title := f.text("title", in.Title, true, 160)
	summary := f.text("summary", in.Summary, false, 2000)
	f.oneOf("severity", in.Severity, "sev1", "sev2", "sev3", "sev4")
	svc := s.lookupService(c.db, in.Service, f)
	var commander any
	if in.Commander != nil {
		if _, ok := userName(c.db, *in.Commander); !ok {
			f["commander"] = "Unknown user."
		}
		commander = *in.Commander
	}
	var alert any
	if in.AlertRule != nil {
		var x int64
		if c.db.QueryRow(`SELECT id FROM alert_rules WHERE id=?`, *in.AlertRule).Scan(&x) != nil {
			f["alertRule"] = "Unknown alert rule."
		}
		alert = *in.AlertRule
	}
	if err := f.err(); err != nil {
		return 0, nil, err
	}
	stamp := now()
	res, err := c.db.Exec(`INSERT INTO incidents(title,summary,severity,status,service,commander,alert_rule,started_at,created_by,updated_at) VALUES(?,?,?,?,?,?,?,?,?,?)`,
		title, summary, in.Severity, "investigating", svc, commander, alert, stamp, c.actor.ID, stamp)
	if err != nil {
		return 0, nil, err
	}
	id, _ := res.LastInsertId()
	if _, err = c.db.Exec(`INSERT INTO incident_events(incident,at,actor,kind,body,new_value) VALUES(?,?,?,?,?,?)`, id, stamp, c.actor.ID, "opened", "Incident opened at severity "+in.Severity+".", in.Severity); err != nil {
		return 0, nil, err
	}
	if alert != nil {
		if _, err = c.db.Exec(`INSERT INTO incident_events(incident,at,actor,kind,body) VALUES(?,?,?,?,?)`, id, stamp, c.actor.ID, "alert", "Opened from an alert rule."); err != nil {
			return 0, nil, err
		}
	}
	c.note("create", "incident", id, "Opened incident "+title)
	d, err := incidentDetail(c.db, id)
	return 201, d, err
}

func (s *Server) updateIncident(c *Ctx) (int, any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return 0, nil, err
	}
	var in incidentInput
	if err = c.decode(&in); err != nil {
		return 0, nil, err
	}
	cur, err := scanIncident(c.db.QueryRow(incidentSelect+`WHERE i.id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return 0, nil, errNotFound
	}
	if err != nil {
		return 0, nil, err
	}
	f := check{}
	title := f.text("title", in.Title, true, 160)
	summary := f.text("summary", in.Summary, false, 2000)
	f.oneOf("severity", in.Severity, "sev1", "sev2", "sev3", "sev4")
	f.oneOf("status", in.Status, "investigating", "identified", "monitoring", "resolved")
	svc := s.lookupService(c.db, in.Service, f)
	var commander any
	var commanderName string
	if in.Commander != nil {
		name, ok := userName(c.db, *in.Commander)
		if !ok {
			f["commander"] = "Unknown user."
		}
		commander, commanderName = *in.Commander, name
	}
	if err = f.err(); err != nil {
		return 0, nil, err
	}
	if in.Version != cur.Version {
		d, _ := incidentDetail(c.db, id)
		return 0, nil, &Problem{Status: 409, Code: "conflict", Message: "Someone else changed this incident. Review the current version.", Fields: map[string]string{}, Current: d}
	}
	stamp := now()
	resolvedAt := cur.ResolvedAt
	if in.Status == "resolved" && cur.Status != "resolved" {
		resolvedAt = stamp
	} else if in.Status != "resolved" {
		resolvedAt = ""
	}
	if _, err = c.db.Exec(`UPDATE incidents SET title=?,summary=?,severity=?,status=?,service=?,commander=?,resolved_at=?,version=version+1,updated_at=? WHERE id=?`,
		title, summary, in.Severity, in.Status, svc, commander, resolvedAt, stamp, id); err != nil {
		return 0, nil, err
	}
	ev := func(kind, body, oldV, newV string) error {
		_, e := c.db.Exec(`INSERT INTO incident_events(incident,at,actor,kind,body,old_value,new_value) VALUES(?,?,?,?,?,?,?)`, id, stamp, c.actor.ID, kind, body, oldV, newV)
		return e
	}
	if cur.Status != in.Status {
		kind := "status"
		if in.Status == "resolved" {
			kind = "resolved"
		}
		if err = ev(kind, "", cur.Status, in.Status); err != nil {
			return 0, nil, err
		}
	}
	if cur.Severity != in.Severity {
		if err = ev("severity", "", cur.Severity, in.Severity); err != nil {
			return 0, nil, err
		}
	}
	oldCommander, newCommander := int64(0), int64(0)
	if cur.Commander != nil {
		oldCommander = cur.Commander.ID
	}
	if in.Commander != nil {
		newCommander = *in.Commander
	}
	if oldCommander != newCommander {
		oldName := ""
		if cur.Commander != nil {
			oldName = cur.Commander.Name
		}
		if err = ev("assign", "", oldName, commanderName); err != nil {
			return 0, nil, err
		}
	}
	if cur.Title != title || cur.Summary != summary {
		if err = ev("update", "Title or summary changed.", "", ""); err != nil {
			return 0, nil, err
		}
	}
	c.note("update", "incident", id, "Updated incident "+title+" ("+in.Status+")")
	d, err := incidentDetail(c.db, id)
	return 200, d, err
}

func (s *Server) addIncidentEvent(c *Ctx) (int, any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return 0, nil, err
	}
	var in struct {
		Body string `json:"body"`
	}
	if err = c.decode(&in); err != nil {
		return 0, nil, err
	}
	f := check{}
	body := f.text("body", in.Body, true, 2000)
	if err = f.err(); err != nil {
		return 0, nil, err
	}
	var x int64
	if err = c.db.QueryRow(`SELECT id FROM incidents WHERE id=?`, id).Scan(&x); errors.Is(err, sql.ErrNoRows) {
		return 0, nil, errNotFound
	} else if err != nil {
		return 0, nil, err
	}
	stamp := now()
	res, err := c.db.Exec(`INSERT INTO incident_events(incident,at,actor,kind,body) VALUES(?,?,?,?,?)`, id, stamp, c.actor.ID, "note", body)
	if err != nil {
		return 0, nil, err
	}
	if _, err = c.db.Exec(`UPDATE incidents SET updated_at=? WHERE id=?`, stamp, id); err != nil {
		return 0, nil, err
	}
	eid, _ := res.LastInsertId()
	c.note("create", "incident_event", eid, "Added a note to incident "+itoa(id))
	events, err := incidentEvents(c.db, id)
	return 201, map[string]any{"events": events}, err
}
