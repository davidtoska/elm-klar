package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"net/http"
	"strings"
)

var componentStates = []string{"operational", "degraded", "partial_outage", "major_outage", "maintenance"}

type StatusPage struct {
	Title      string `json:"title"`
	Intro      string `json:"intro"`
	SupportURL string `json:"supportUrl"`
	Published  bool   `json:"published"`
	UpdatedAt  string `json:"updatedAt"`
}

type Component struct {
	ID          int64  `json:"id"`
	Name        string `json:"name"`
	Group       string `json:"group"`
	Description string `json:"description"`
	Status      string `json:"status"`
	Service     string `json:"service"`
	Position    int    `json:"position"`
	UpdatedAt   string `json:"updatedAt"`
}

type StatusPost struct {
	ID        int64  `json:"id"`
	Kind      string `json:"kind"`
	Title     string `json:"title"`
	Body      string `json:"body"`
	Published bool   `json:"published"`
	StartsAt  string `json:"startsAt"`
	EndsAt    string `json:"endsAt"`
	CreatedAt string `json:"createdAt"`
	UpdatedAt string `json:"updatedAt"`
}

func readPage(db DB) (StatusPage, error) {
	var p StatusPage
	err := db.QueryRow(`SELECT title,intro,support_url,published,updated_at FROM status_page WHERE id=1`).Scan(&p.Title, &p.Intro, &p.SupportURL, &p.Published, &p.UpdatedAt)
	if errors.Is(err, sql.ErrNoRows) {
		return StatusPage{Title: "Status", Published: false}, nil
	}
	return p, err
}

const componentSelect = `SELECT c.id,c.name,c.grp,c.description,c.status,COALESCE(s.key,''),c.position,c.updated_at FROM status_components c LEFT JOIN services s ON s.id=c.service `

func scanComponent(r interface{ Scan(...any) error }) (Component, error) {
	var c Component
	err := r.Scan(&c.ID, &c.Name, &c.Group, &c.Description, &c.Status, &c.Service, &c.Position, &c.UpdatedAt)
	return c, err
}

func readComponents(db DB) ([]Component, error) {
	rows, err := db.Query(componentSelect + `ORDER BY c.grp,c.position,c.id`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []Component{}
	for rows.Next() {
		c, err := scanComponent(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, c)
	}
	return out, rows.Err()
}

func readPosts(db DB, onlyPublished bool) ([]StatusPost, error) {
	q := `SELECT id,kind,title,body,published,starts_at,ends_at,created_at,updated_at FROM status_posts`
	if onlyPublished {
		q += ` WHERE published=1`
	}
	rows, err := db.Query(q + ` ORDER BY created_at DESC,id DESC`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []StatusPost{}
	for rows.Next() {
		var p StatusPost
		if err = rows.Scan(&p.ID, &p.Kind, &p.Title, &p.Body, &p.Published, &p.StartsAt, &p.EndsAt, &p.CreatedAt, &p.UpdatedAt); err != nil {
			return nil, err
		}
		out = append(out, p)
	}
	return out, rows.Err()
}

// overall is the worst state of any component.
func overall(cs []Component) string {
	worst := 0
	for _, c := range cs {
		for i, st := range componentStates {
			if st == c.Status && i > worst && st != "maintenance" {
				worst = i
			}
		}
	}
	return componentStates[worst]
}

func (s *Server) getStatusPage(c *Ctx) (any, error) {
	p, err := readPage(c.db)
	if err != nil {
		return nil, err
	}
	cs, err := readComponents(c.db)
	if err != nil {
		return nil, err
	}
	posts, err := readPosts(c.db, false)
	if err != nil {
		return nil, err
	}
	return map[string]any{"page": p, "components": cs, "posts": posts, "overall": overall(cs)}, nil
}

// publicStatus is what the world sees: no sign-in, published content only.
func (s *Server) publicStatus(w http.ResponseWriter, r *http.Request) {
	p, err := readPage(s.store.db)
	if err != nil {
		respondError(w, err)
		return
	}
	if !p.Published {
		respondError(w, fail(404, "not_found", "The status page is not published."))
		return
	}
	cs, err := readComponents(s.store.db)
	if err != nil {
		respondError(w, err)
		return
	}
	posts, err := readPosts(s.store.db, true)
	if err != nil {
		respondError(w, err)
		return
	}
	respond(w, 200, map[string]any{"page": map[string]any{"title": p.Title, "intro": p.Intro, "supportUrl": p.SupportURL, "updatedAt": p.UpdatedAt}, "components": cs, "posts": posts, "overall": overall(cs)})
}

func (s *Server) putStatusPage(c *Ctx) (int, any, error) {
	var in struct {
		Title      string `json:"title"`
		Intro      string `json:"intro"`
		SupportURL string `json:"supportUrl"`
		Published  bool   `json:"published"`
	}
	if err := c.decode(&in); err != nil {
		return 0, nil, err
	}
	f := check{}
	title := f.text("title", in.Title, true, 100)
	intro := f.text("intro", in.Intro, false, 1000)
	url := f.text("supportUrl", in.SupportURL, false, 300)
	if url != "" && !strings.HasPrefix(url, "https://") && !strings.HasPrefix(url, "http://") {
		f["supportUrl"] = "Start with https://."
	}
	if err := f.err(); err != nil {
		return 0, nil, err
	}
	if _, err := c.db.Exec(`INSERT INTO status_page(id,title,intro,support_url,published,updated_at) VALUES(1,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET title=excluded.title,intro=excluded.intro,support_url=excluded.support_url,published=excluded.published,updated_at=excluded.updated_at`,
		title, intro, url, in.Published, now()); err != nil {
		return 0, nil, err
	}
	c.note("update", "status_page", 1, "Edited the status page")
	p, err := readPage(c.db)
	return 200, p, err
}

type componentInput struct {
	Name        string `json:"name"`
	Group       string `json:"group"`
	Description string `json:"description"`
	Status      string `json:"status"`
	Service     string `json:"service"`
	Position    int    `json:"position"`
}

func (s *Server) saveComponent(c *Ctx, id int64) (int, any, error) {
	var in componentInput
	if err := c.decode(&in); err != nil {
		return 0, nil, err
	}
	f := check{}
	name := f.text("name", in.Name, true, 80)
	grp := f.text("group", in.Group, false, 80)
	desc := f.text("description", in.Description, false, 300)
	status := in.Status
	if status == "" {
		status = "operational"
	}
	f.oneOf("status", status, componentStates...)
	svc := s.lookupService(c.db, in.Service, f)
	if err := f.err(); err != nil {
		return 0, nil, err
	}
	var err error
	code := 200
	if id == 0 {
		var res sql.Result
		res, err = c.db.Exec(`INSERT INTO status_components(name,grp,description,status,service,position,updated_at) VALUES(?,?,?,?,?,?,?)`, name, grp, desc, status, svc, in.Position, now())
		if err == nil {
			id, _ = res.LastInsertId()
		}
		code = 201
	} else {
		var res sql.Result
		res, err = c.db.Exec(`UPDATE status_components SET name=?,grp=?,description=?,status=?,service=?,position=?,updated_at=? WHERE id=?`, name, grp, desc, status, svc, in.Position, now(), id)
		if err == nil {
			if n, _ := res.RowsAffected(); n == 0 {
				return 0, nil, errNotFound
			}
		}
	}
	if err != nil {
		if strings.Contains(err.Error(), "UNIQUE") {
			return 0, nil, fieldError("name", "A component with this name exists.")
		}
		return 0, nil, err
	}
	c.note("save", "status_component", id, "Saved component "+name+" ("+status+")")
	comp, err := scanComponent(c.db.QueryRow(componentSelect+`WHERE c.id=?`, id))
	return code, comp, err
}

func (s *Server) createComponent(c *Ctx) (int, any, error) { return s.saveComponent(c, 0) }

func (s *Server) updateComponent(c *Ctx) (int, any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return 0, nil, err
	}
	return s.saveComponent(c, id)
}

// setComponentStatus is the responder's part of the editor: only the state changes.
func (s *Server) setComponentStatus(c *Ctx) (int, any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return 0, nil, err
	}
	var in struct {
		Status string `json:"status"`
	}
	if err = c.decode(&in); err != nil {
		return 0, nil, err
	}
	f := check{}
	f.oneOf("status", in.Status, componentStates...)
	if err = f.err(); err != nil {
		return 0, nil, err
	}
	res, err := c.db.Exec(`UPDATE status_components SET status=?,updated_at=? WHERE id=?`, in.Status, now(), id)
	if err != nil {
		return 0, nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return 0, nil, errNotFound
	}
	c.note("update", "status_component", id, "Set component "+itoa(id)+" to "+in.Status)
	comp, err := scanComponent(c.db.QueryRow(componentSelect+`WHERE c.id=?`, id))
	return 200, comp, err
}

func (s *Server) deleteComponent(c *Ctx) (int, any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return 0, nil, err
	}
	res, err := c.db.Exec(`DELETE FROM status_components WHERE id=?`, id)
	if err != nil {
		return 0, nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return 0, nil, errNotFound
	}
	c.note("delete", "status_component", id, "Deleted component "+itoa(id))
	return 204, nil, nil
}

type postInput struct {
	Kind      string `json:"kind"`
	Title     string `json:"title"`
	Body      string `json:"body"`
	Published bool   `json:"published"`
	StartsAt  string `json:"startsAt"`
	EndsAt    string `json:"endsAt"`
}

func (s *Server) savePost(c *Ctx, id int64) (int, any, error) {
	var in postInput
	if err := c.decode(&in); err != nil {
		return 0, nil, err
	}
	f := check{}
	f.oneOf("kind", in.Kind, "incident", "maintenance", "notice")
	title := f.text("title", in.Title, true, 160)
	body := f.text("body", in.Body, false, 4000)
	var starts, ends string
	for field, v := range map[string]*string{"startsAt": &in.StartsAt, "endsAt": &in.EndsAt} {
		if *v == "" {
			continue
		}
		t, ok := parseMoment(*v)
		if !ok {
			f[field] = "Use RFC 3339."
			continue
		}
		if field == "startsAt" {
			starts = rfc(t)
		} else {
			ends = rfc(t)
		}
	}
	if in.Kind == "maintenance" && f["startsAt"] == "" && starts == "" {
		f["startsAt"] = "Maintenance needs a start."
	}
	if starts != "" && ends != "" && ends <= starts {
		f["endsAt"] = "End must be after the start."
	}
	if err := f.err(); err != nil {
		return 0, nil, err
	}
	stamp := now()
	code := 200
	if id == 0 {
		res, err := c.db.Exec(`INSERT INTO status_posts(kind,title,body,published,starts_at,ends_at,created_by,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?,?)`, in.Kind, title, body, in.Published, starts, ends, c.actor.ID, stamp, stamp)
		if err != nil {
			return 0, nil, err
		}
		id, _ = res.LastInsertId()
		code = 201
	} else {
		res, err := c.db.Exec(`UPDATE status_posts SET kind=?,title=?,body=?,published=?,starts_at=?,ends_at=?,updated_at=? WHERE id=?`, in.Kind, title, body, in.Published, starts, ends, stamp, id)
		if err != nil {
			return 0, nil, err
		}
		if n, _ := res.RowsAffected(); n == 0 {
			return 0, nil, errNotFound
		}
	}
	verb := "Saved"
	if in.Published {
		verb = "Published"
	}
	c.note("save", "status_post", id, verb+" status post "+title)
	posts, err := readPosts(c.db, false)
	if err != nil {
		return 0, nil, err
	}
	for _, p := range posts {
		if p.ID == id {
			return code, p, nil
		}
	}
	return 0, nil, errNotFound
}

func (s *Server) createPost(c *Ctx) (int, any, error) { return s.savePost(c, 0) }

func (s *Server) updatePost(c *Ctx) (int, any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return 0, nil, err
	}
	return s.savePost(c, id)
}

func (s *Server) deletePost(c *Ctx) (int, any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return 0, nil, err
	}
	res, err := c.db.Exec(`DELETE FROM status_posts WHERE id=?`, id)
	if err != nil {
		return 0, nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return 0, nil, errNotFound
	}
	c.note("delete", "status_post", id, "Deleted status post "+itoa(id))
	return 204, nil, nil
}

// ---- saved views and audit

type SavedView struct {
	ID    int64           `json:"id"`
	Scope string          `json:"scope"`
	Name  string          `json:"name"`
	Query json.RawMessage `json:"query"`
}

func (s *Server) listViews(c *Ctx) (any, error) {
	rows, err := c.db.Query(`SELECT id,scope,name,query FROM saved_views WHERE user=? AND (?='' OR scope=?) ORDER BY name`, c.actor.ID, c.q("scope"), c.q("scope"))
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []SavedView{}
	for rows.Next() {
		var v SavedView
		var q string
		if err = rows.Scan(&v.ID, &v.Scope, &v.Name, &q); err != nil {
			return nil, err
		}
		v.Query = json.RawMessage(q)
		out = append(out, v)
	}
	return map[string]any{"items": out}, rows.Err()
}

func (s *Server) createView(c *Ctx) (int, any, error) {
	var in SavedView
	if err := c.decode(&in); err != nil {
		return 0, nil, err
	}
	f := check{}
	name := f.text("name", in.Name, true, 80)
	f.oneOf("scope", in.Scope, "logs", "incidents", "alerts")
	if len(in.Query) == 0 || !json.Valid(in.Query) {
		f["query"] = "A JSON query is required."
	}
	if err := f.err(); err != nil {
		return 0, nil, err
	}
	res, err := c.db.Exec(`INSERT INTO saved_views(user,scope,name,query,created_at) VALUES(?,?,?,?,?)`, c.actor.ID, in.Scope, name, string(in.Query), now())
	if err != nil {
		if strings.Contains(err.Error(), "UNIQUE") {
			return 0, nil, fieldError("name", "You already have a view with this name.")
		}
		return 0, nil, err
	}
	id, _ := res.LastInsertId()
	c.note("create", "saved_view", id, "Saved view "+name)
	in.ID, in.Name = id, name
	return 201, in, nil
}

func (s *Server) deleteView(c *Ctx) (int, any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return 0, nil, err
	}
	res, err := c.db.Exec(`DELETE FROM saved_views WHERE id=? AND user=?`, id, c.actor.ID)
	if err != nil {
		return 0, nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return 0, nil, errNotFound
	}
	c.note("delete", "saved_view", id, "Deleted saved view")
	return 204, nil, nil
}

func (s *Server) listAudit(c *Ctx) (any, error) {
	if err := requireRole(c.actor, roleAdmin); err != nil {
		return nil, err
	}
	w := &where{}
	w.in("a.entity", c.csv("entity"))
	if u := c.q("user"); u != "" {
		w.add("a.user=?", u)
	}
	if q := c.q("q"); q != "" {
		w.add(`a.summary LIKE ? ESCAPE '\'`, likePattern(q))
	}
	p := c.paging(50)
	var total int
	if err := c.db.QueryRow(`SELECT count(*) FROM audit a`+w.sql(), w.args...).Scan(&total); err != nil {
		return nil, err
	}
	rows, err := c.db.Query(`SELECT a.id,a.at,COALESCE(u.name,''),a.method,a.path,a.action,a.entity,a.entity_id,a.summary FROM audit a LEFT JOIN users u ON u.id=a.user`+w.sql()+` ORDER BY a.id DESC LIMIT ? OFFSET ?`, append(w.args, p.Size, p.Offset)...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	type row struct {
		ID       int64  `json:"id"`
		At       string `json:"at"`
		User     string `json:"user"`
		Method   string `json:"method"`
		Path     string `json:"path"`
		Action   string `json:"action"`
		Entity   string `json:"entity"`
		EntityID int64  `json:"entityId"`
		Summary  string `json:"summary"`
	}
	items := []row{}
	for rows.Next() {
		var r row
		if err = rows.Scan(&r.ID, &r.At, &r.User, &r.Method, &r.Path, &r.Action, &r.Entity, &r.EntityID, &r.Summary); err != nil {
			return nil, err
		}
		items = append(items, r)
	}
	return Page{items, total, p.Page, p.Size}, rows.Err()
}

func (s *Server) routes() {
	m := s.mux
	m.HandleFunc("POST /api/v1/session", s.signIn)
	m.HandleFunc("DELETE /api/v1/session", s.signOut)
	m.HandleFunc("GET /api/v1/health", func(w http.ResponseWriter, r *http.Request) {
		respond(w, 200, map[string]any{"ok": true, "schema": s.store.schemaVersion()})
	})
	m.HandleFunc("GET /api/v1/public/status", s.publicStatus)
	if s.demo {
		m.HandleFunc("GET /api/v1/demo-users", s.demoUsers)
	}
	s.read("/api/v1/session", s.getSession)
	s.write("PUT /api/v1/preferences", roleViewer, s.putPreferences)
	s.read("/api/v1/users", s.listUsers)

	s.read("/api/v1/services", s.listServices)
	s.read("/api/v1/services/{id}", s.getService)
	s.write("POST /api/v1/services", roleAdmin, s.createService)
	s.write("PUT /api/v1/services/{id}", roleAdmin, s.updateService)

	s.read("/api/v1/overview", s.overview)
	s.read("/api/v1/metrics/catalog", s.metricCatalog)
	s.read("/api/v1/metrics/series", s.metricSeries)

	s.read("/api/v1/logs", s.listLogs)
	s.read("/api/v1/logs/histogram", s.logHistogram)
	s.read("/api/v1/logs/facets", s.logFacets)
	s.read("/api/v1/logs/{id}", s.getLog)

	s.read("/api/v1/alert-rules", s.listAlerts)
	s.read("/api/v1/alert-rules/{id}", s.getAlert)
	s.read("/api/v1/alert-rules/{id}/evaluate", s.evaluateAlert)
	s.write("POST /api/v1/alert-rules", roleAdmin, s.createAlert)
	s.write("PUT /api/v1/alert-rules/{id}", roleAdmin, s.updateAlert)
	s.write("DELETE /api/v1/alert-rules/{id}", roleAdmin, s.deleteAlert)

	s.read("/api/v1/incidents", s.listIncidents)
	s.read("/api/v1/incidents/{id}", s.getIncident)
	s.write("POST /api/v1/incidents", roleResponder, s.createIncident)
	s.write("PUT /api/v1/incidents/{id}", roleResponder, s.updateIncident)
	s.write("POST /api/v1/incidents/{id}/events", roleResponder, s.addIncidentEvent)

	s.read("/api/v1/oncall/shifts", s.listShifts)
	s.read("/api/v1/oncall/now", s.oncallNow)
	s.write("POST /api/v1/oncall/shifts", roleAdmin, s.createShift)
	s.write("PUT /api/v1/oncall/shifts/{id}", roleAdmin, s.updateShift)
	s.write("DELETE /api/v1/oncall/shifts/{id}", roleAdmin, s.deleteShift)

	s.read("/api/v1/status/page", s.getStatusPage)
	s.write("PUT /api/v1/status/page", roleAdmin, s.putStatusPage)
	s.write("POST /api/v1/status/components", roleAdmin, s.createComponent)
	s.write("PUT /api/v1/status/components/{id}", roleAdmin, s.updateComponent)
	s.write("PUT /api/v1/status/components/{id}/status", roleResponder, s.setComponentStatus)
	s.write("DELETE /api/v1/status/components/{id}", roleAdmin, s.deleteComponent)
	s.write("POST /api/v1/status/posts", roleAdmin, s.createPost)
	s.write("PUT /api/v1/status/posts/{id}", roleAdmin, s.updatePost)
	s.write("DELETE /api/v1/status/posts/{id}", roleAdmin, s.deletePost)

	s.read("/api/v1/saved-views", s.listViews)
	s.write("POST /api/v1/saved-views", roleViewer, s.createView)
	s.write("DELETE /api/v1/saved-views/{id}", roleViewer, s.deleteView)
	s.read("/api/v1/audit", s.listAudit)
}
