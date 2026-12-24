package main

import (
	"database/sql"
	"strings"
	"time"
	"unicode/utf8"
)

// The status page, write side (plan 5.6): a public update on an incident creates or updates its post in
// the same transaction; a silence marked "show on the status page" keeps a maintenance post in step; the
// tick moves maintenance posts through their states.

var (
	incidentStates    = []string{"investigating", "identified", "monitoring", "resolved"}
	maintenanceStates = []string{"scheduled", "in_progress", "completed"}
)

func closed(state string) bool { return state == "resolved" || state == "completed" }

type updateBody struct {
	State        string  `json:"state"`
	Body         string  `json:"body"`
	Impact       string  `json:"impact"`
	ComponentIDs []int64 `json:"componentIds"`
	Kind         string  `json:"kind"`
	Title        string  `json:"title"`
	StartsAt     int64   `json:"startsAt"`
	EndsAt       int64   `json:"endsAt"`
}

// addStatusUpdate writes one update and moves the post to its state; a closing state ends the post.
func addStatusUpdate(db DB, now time.Time, postID int64, state, body string, author int64) error {
	if _, err := db.Exec(`INSERT INTO status_updates(post_id,at,state,body_md,author_id) VALUES(?,?,?,?,?)`, postID, stamp(now), state, body, author); err != nil {
		return err
	}
	_, err := db.Exec(`UPDATE status_posts SET state=?,ends_at=CASE WHEN ? AND kind='incident' THEN ? ELSE ends_at END,version=version+1 WHERE id=?`, state, closed(state), stamp(now), postID)
	return err
}

func setPostComponents(db DB, postID int64, ids []int64) error {
	if _, err := db.Exec(`DELETE FROM status_post_components WHERE post_id=?`, postID); err != nil {
		return err
	}
	for _, id := range ids {
		if _, err := db.Exec(`INSERT OR IGNORE INTO status_post_components(post_id,component_id) VALUES(?,?)`, postID, id); err != nil {
			return err
		}
	}
	return nil
}

// componentsOfServices answers the components linked to any of the services.
func componentsOfServices(db DB, serviceIDs []int64) ([]int64, error) {
	if len(serviceIDs) == 0 {
		return nil, nil
	}
	args := make([]any, len(serviceIDs))
	for i, id := range serviceIDs {
		args[i] = id
	}
	rows, err := db.Query(`SELECT DISTINCT c.id FROM status_component_services x JOIN status_components c ON c.id=x.component_id
WHERE x.service_id IN (`+placeholders(len(args))+`) ORDER BY c.position,c.id`, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []int64
	for rows.Next() {
		var id int64
		if err = rows.Scan(&id); err != nil {
			return nil, err
		}
		out = append(out, id)
	}
	return out, rows.Err()
}

func (c *Ctx) checkComponents(ids []int64) error {
	for _, id := range ids {
		var one int
		if c.DB.QueryRow(`SELECT 1 FROM status_components WHERE id=?`, id).Scan(&one) != nil {
			return c.invalid(map[string]string{"componentIds": c.Say("No such component.", "Ingen slik komponent.")})
		}
	}
	return nil
}

func (c *Ctx) checkUpdateText(b *updateBody, states []string) error {
	f := map[string]string{}
	if !contains(states, b.State) {
		f["state"] = c.Say("Choose a status.", "Velg en status.")
	}
	b.Body = strings.TrimSpace(b.Body)
	if n := utf8.RuneCountInString(b.Body); n < 1 || n > 2000 {
		f["body"] = c.Say("Write 1 to 2000 characters.", "Skriv 1 til 2000 tegn.")
	}
	if _, ok := impactRank[b.Impact]; b.Impact != "" && !ok {
		f["impact"] = c.Say("Choose an impact.", "Velg en påvirkning.")
	}
	if len(f) > 0 {
		return c.invalid(f)
	}
	return nil
}

func defaultImpact(severity string) string {
	switch severity {
	case "sev1":
		return "major"
	case "sev2":
		return "partial"
	}
	return "degraded"
}

// postIncidentUpdate is POST /incidents/:number/updates: the first public update creates the post, the
// next ones add to it until it is resolved; a later update after that starts a new post.
func (s *Server) postIncidentUpdate(c *Ctx) (any, error) {
	n, err := c.numberParam()
	if err != nil {
		return nil, err
	}
	o, err := c.incidentByNumber(n)
	if err != nil {
		return nil, err
	}
	var b updateBody
	if err = c.Decode(&b); err != nil {
		return nil, err
	}
	if err = c.checkUpdateText(&b, incidentStates); err != nil {
		return nil, err
	}
	now := c.Now()
	var postID int64
	var state string
	err = c.DB.QueryRow(`SELECT id,state FROM status_posts WHERE incident_id=? AND kind='incident' ORDER BY id DESC LIMIT 1`, o.id).Scan(&postID, &state)
	if err != nil && err != sql.ErrNoRows {
		return nil, err
	}
	if err == sql.ErrNoRows || closed(state) {
		ids := b.ComponentIDs
		if len(ids) == 0 {
			rows, e := c.DB.Query(`SELECT service_id FROM incident_services WHERE incident_id=? UNION SELECT ?`, o.id, o.serviceID)
			if e != nil {
				return nil, e
			}
			var services []int64
			for rows.Next() {
				var id int64
				if e = rows.Scan(&id); e != nil {
					rows.Close()
					return nil, e
				}
				services = append(services, id)
			}
			rows.Close()
			if ids, err = componentsOfServices(c.DB, services); err != nil {
				return nil, err
			}
		}
		if len(ids) == 0 {
			return nil, c.invalid(map[string]string{"componentIds": c.Say("Choose at least one component.", "Velg minst én komponent.")})
		}
		if err = c.checkComponents(ids); err != nil {
			return nil, err
		}
		impact := b.Impact
		if impact == "" {
			impact = defaultImpact(o.Severity)
		}
		res, e := c.DB.Exec(`INSERT INTO status_posts(incident_id,kind,title,state,impact,starts_at,created_by) VALUES(?,?,?,?,?,?,?)`,
			o.id, "incident", o.Title, "investigating", impact, stamp(now), c.User.ID)
		if e != nil {
			return nil, e
		}
		postID, _ = res.LastInsertId()
		if err = setPostComponents(c.DB, postID, ids); err != nil {
			return nil, err
		}
	} else if b.Impact != "" {
		if _, err = c.DB.Exec(`UPDATE status_posts SET impact=? WHERE id=?`, b.Impact, postID); err != nil {
			return nil, err
		}
	}
	if err = addStatusUpdate(c.DB, now, postID, b.State, b.Body, c.User.ID); err != nil {
		return nil, err
	}
	id, err := addIncidentEvent(c.DB, o.id, now, "update", c.User.ID, b.Body, map[string]any{"state": b.State, "postId": postID})
	if err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`UPDATE incident_events SET is_public=1 WHERE id=?`, id); err != nil {
		return nil, err
	}
	if err = c.auditIncident("incident.update", &o, c.User.Name+" posted a public update on "+incidentLabel(n), map[string]any{"state": b.State}); err != nil {
		return nil, err
	}
	c.Status = 201
	posts, err := loadPosts(c.DB, `p.id=?`, []any{postID}, 1, true)
	if err != nil || len(posts) == 0 {
		return nil, err
	}
	return posts[0], nil
}

// createStatusPost is POST /status-posts: a post without an incident (a planned maintenance, or a
// disturbance nobody declared).
func (s *Server) createStatusPost(c *Ctx) (any, error) {
	var b updateBody
	if err := c.Decode(&b); err != nil {
		return nil, err
	}
	states := incidentStates
	if b.Kind == "maintenance" {
		states = maintenanceStates
	} else if b.Kind != "incident" {
		return nil, c.invalid(map[string]string{"kind": c.Say("Choose incident or maintenance.", "Velg hendelse eller vedlikehold.")})
	}
	// A maintenance with no state gets the one its times say.
	fromTimes := b.Kind == "maintenance" && b.State == ""
	if fromTimes {
		b.State = "scheduled"
	}
	if err := c.checkUpdateText(&b, states); err != nil {
		return nil, err
	}
	f := map[string]string{}
	b.Title = strings.TrimSpace(b.Title)
	if n := utf8.RuneCountInString(b.Title); n < 3 || n > 140 {
		f["title"] = c.Say("Write 3 to 140 characters.", "Skriv 3 til 140 tegn.")
	}
	if len(b.ComponentIDs) == 0 {
		f["componentIds"] = c.Say("Choose at least one component.", "Velg minst én komponent.")
	}
	now := c.Now()
	starts, ends := now, sql.NullString{}
	if b.StartsAt > 0 {
		starts = time.UnixMilli(b.StartsAt).UTC()
	}
	if b.EndsAt > 0 {
		e := time.UnixMilli(b.EndsAt).UTC()
		if !e.After(starts) {
			f["endsAt"] = c.Say("It must end after it starts.", "Den må slutte etter at den starter.")
		}
		ends = sql.NullString{String: stamp(e), Valid: true}
		if fromTimes {
			b.State = maintenanceState(now, starts, e)
		}
	} else if b.Kind == "maintenance" {
		f["endsAt"] = c.Say("Choose when it ends.", "Velg når den slutter.")
	}
	if len(f) > 0 {
		return nil, c.invalid(f)
	}
	if err := c.checkComponents(b.ComponentIDs); err != nil {
		return nil, err
	}
	impact := b.Impact
	if impact == "" || b.Kind == "maintenance" {
		impact = map[bool]string{true: "none", false: "degraded"}[b.Kind == "maintenance"]
	}
	res, err := c.DB.Exec(`INSERT INTO status_posts(kind,title,state,impact,starts_at,ends_at,created_by) VALUES(?,?,?,?,?,?,?)`,
		b.Kind, b.Title, b.State, impact, stamp(starts), ends, c.User.ID)
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err = setPostComponents(c.DB, id, b.ComponentIDs); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`INSERT INTO status_updates(post_id,at,state,body_md,author_id) VALUES(?,?,?,?,?)`, id, stamp(now), b.State, b.Body, c.User.ID); err != nil {
		return nil, err
	}
	if err = c.Audit("status.post", "status_post", fmtID(id), "Posted on the status page: "+b.Title, nil); err != nil {
		return nil, err
	}
	c.Status = 201
	posts, err := loadPosts(c.DB, `p.id=?`, []any{id}, 1, true)
	if err != nil || len(posts) == 0 {
		return nil, err
	}
	return posts[0], nil
}

// addStatusPostUpdate is POST /status-posts/:id/updates.
func (s *Server) addStatusPostUpdate(c *Ctx) (any, error) {
	id, err := c.idParam("id")
	if err != nil {
		return nil, err
	}
	var kind, state string
	if c.DB.QueryRow(`SELECT kind,state FROM status_posts WHERE id=?`, id).Scan(&kind, &state) != nil {
		return nil, c.NotFound()
	}
	var b updateBody
	if err = c.Decode(&b); err != nil {
		return nil, err
	}
	states := incidentStates
	if kind == "maintenance" {
		states = maintenanceStates
	}
	if err = c.checkUpdateText(&b, states); err != nil {
		return nil, err
	}
	if closed(state) {
		return nil, c.Fail(409, "postClosed", "That post is closed.", "Det innlegget er avsluttet.")
	}
	if b.Impact != "" && kind == "incident" {
		if _, err = c.DB.Exec(`UPDATE status_posts SET impact=? WHERE id=?`, b.Impact, id); err != nil {
			return nil, err
		}
	}
	if err = addStatusUpdate(c.DB, c.Now(), id, b.State, b.Body, c.User.ID); err != nil {
		return nil, err
	}
	if err = c.Audit("status.update", "status_post", fmtID(id), "Updated a status post", map[string]any{"state": b.State}); err != nil {
		return nil, err
	}
	c.Status = 201
	posts, err := loadPosts(c.DB, `p.id=?`, []any{id}, 1, true)
	if err != nil || len(posts) == 0 {
		return nil, err
	}
	return posts[0], nil
}

func maintenanceState(now, start, end time.Time) string {
	switch {
	case !now.Before(end):
		return "completed"
	case !now.Before(start):
		return "in_progress"
	}
	return "scheduled"
}

// syncMaintenance keeps the maintenance post of a silence in step (plan 3.2): it creates it when the
// silence is marked for the status page, follows its times and scope, and removes it when the mark goes.
// A silence that ended before it began takes its post away; one that ended in the middle completes it.
func syncMaintenance(db DB, now time.Time, silenceID, userID int64) error {
	var name, scope, reason, a, b string
	var onPage bool
	var postID sql.NullInt64
	if err := db.QueryRow(`SELECT name,scope_json,reason,starts_at,ends_at,on_status_page,status_post_id FROM silences WHERE id=?`, silenceID).
		Scan(&name, &scope, &reason, &a, &b, &onPage, &postID); err != nil {
		return err
	}
	start, end := parseStamp(a), parseStamp(b)
	if !onPage || (postID.Valid && !end.After(start)) {
		if postID.Valid {
			if _, err := db.Exec(`DELETE FROM status_posts WHERE id=?`, postID.Int64); err != nil {
				return err
			}
			_, err := db.Exec(`UPDATE silences SET status_post_id=NULL WHERE id=?`, silenceID)
			return err
		}
		return nil
	}
	var ids []int64
	if n, err := parseRule(scope); err == nil {
		services, e := scopeServices(db, n, "")
		if e != nil {
			return e
		}
		if ids, err = componentsOfServices(db, services); err != nil {
			return err
		}
	}
	state := maintenanceState(now, start, end)
	text := strings.TrimSpace(reason)
	if text == "" {
		text = "Planned maintenance: " + name + "."
	}
	if !postID.Valid {
		res, err := db.Exec(`INSERT INTO status_posts(kind,title,state,impact,starts_at,ends_at,created_by) VALUES('maintenance',?,?,'none',?,?,?)`, name, state, a, b, userID)
		if err != nil {
			return err
		}
		id, _ := res.LastInsertId()
		if err = setPostComponents(db, id, ids); err != nil {
			return err
		}
		if _, err = db.Exec(`INSERT INTO status_updates(post_id,at,state,body_md,author_id) VALUES(?,?,?,?,?)`, id, stamp(now), state, text, userID); err != nil {
			return err
		}
		_, err = db.Exec(`UPDATE silences SET status_post_id=? WHERE id=?`, id, silenceID)
		return err
	}
	var old string
	if err := db.QueryRow(`SELECT state FROM status_posts WHERE id=?`, postID.Int64).Scan(&old); err != nil {
		return err
	}
	if _, err := db.Exec(`UPDATE status_posts SET title=?,starts_at=?,ends_at=?,version=version+1 WHERE id=?`, name, a, b, postID.Int64); err != nil {
		return err
	}
	if err := setPostComponents(db, postID.Int64, ids); err != nil {
		return err
	}
	if old != state {
		return addStatusUpdate(db, now, postID.Int64, state, maintenanceText(state), userID)
	}
	return nil
}

func maintenanceText(state string) string {
	switch state {
	case "in_progress":
		return "The maintenance has started."
	case "completed":
		return "The maintenance is complete."
	}
	return "The maintenance is planned."
}

// advanceMaintenance is the tick's part: scheduled posts start at their time and end at theirs.
func advanceMaintenance(db DB, now time.Time) error {
	sys, err := systemUser(db)
	if err != nil {
		return nil
	}
	rows, err := db.Query(`SELECT id,state,starts_at,ends_at FROM status_posts WHERE kind='maintenance' AND state IN('scheduled','in_progress') AND ends_at IS NOT NULL`)
	if err != nil {
		return err
	}
	type due struct {
		id    int64
		state string
	}
	var list []due
	for rows.Next() {
		var id int64
		var state, a, b string
		if err = rows.Scan(&id, &state, &a, &b); err != nil {
			rows.Close()
			return err
		}
		if next := maintenanceState(now, parseStamp(a), parseStamp(b)); next != state {
			list = append(list, due{id, next})
		}
	}
	rows.Close()
	for _, d := range list {
		if err = addStatusUpdate(db, now, d.id, d.state, maintenanceText(d.state), sys); err != nil {
			return err
		}
	}
	return nil
}
