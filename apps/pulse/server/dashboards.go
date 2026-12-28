package main

import (
	"database/sql"
	"encoding/json"
	"strconv"
	"strings"
	"unicode/utf8"
)

// Dashboards (plan 3.1 `dashboards`, screen 27, X13). A dashboard is a list of panels, and a panel is one
// metric query with a way to draw it: the numbers themselves come from GET /metrics/query, one request per
// panel, so a panel that fails leaves the others alone. A dashboard belongs to a team; a star is one
// person's own.

const (
	maxPanels     = 24
	maxDashboards = 200
)

var panelKinds = []string{"line", "area", "bar", "stat", "gauge", "heatmap", "top"}

type panel struct {
	ID      int64           `json:"id"`
	Title   string          `json:"title"`
	Kind    string          `json:"kind"`
	Metric  string          `json:"metric"`
	Agg     string          `json:"agg"`
	Scope   json.RawMessage `json:"scope"` // a rule over the service fields, or null
	GroupBy string          `json:"groupBy"`
	Span    int             `json:"span"`
}

type dashboardRow struct {
	ID          int64   `json:"id"`
	Title       string  `json:"title"`
	Description string  `json:"description"`
	Team        teamRef `json:"team"`
	OwnerName   string  `json:"ownerName"`
	PanelCount  int     `json:"panelCount"`
	Starred     bool    `json:"starred"`
	Version     int     `json:"version"`
}

type dashboardOut struct {
	dashboardRow
	Panels []panel `json:"panels"`
}

type dashboardBody struct {
	Title       string  `json:"title"`
	Description string  `json:"description"`
	TeamID      int64   `json:"teamId"`
	Panels      []panel `json:"panels"`
	Version     int     `json:"version"`
}

const dashboardSelect = `SELECT d.id,d.title,d.description,d.version,t.id,t.key,t.name,t.color_hex,u.name,
  (SELECT COUNT(*) FROM panels p WHERE p.dashboard_id=d.id),
  EXISTS(SELECT 1 FROM dashboard_stars x WHERE x.dashboard_id=d.id AND x.user_id=?)
  FROM dashboards d JOIN teams t ON t.id=d.team_id JOIN users u ON u.id=d.owner_id`

func scanDashboard(row interface{ Scan(...any) error }) (dashboardRow, error) {
	var d dashboardRow
	err := row.Scan(&d.ID, &d.Title, &d.Description, &d.Version, &d.Team.ID, &d.Team.Key, &d.Team.Name, &d.Team.ColorHex, &d.OwnerName, &d.PanelCount, &d.Starred)
	return d, err
}

func (s *Server) listDashboards(c *Ctx) (any, error) {
	rows, err := c.DB.Query(dashboardSelect+` ORDER BY 11 DESC, d.title COLLATE NOCASE, d.id LIMIT ?`, c.User.ID, maxDashboards)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []dashboardRow{}
	for rows.Next() {
		d, err := scanDashboard(rows)
		if err != nil {
			return nil, err
		}
		items = append(items, d)
	}
	return map[string]any{"items": items}, rows.Err()
}

func (c *Ctx) loadDashboard(id int64) (dashboardOut, error) {
	out := dashboardOut{Panels: []panel{}}
	row, err := scanDashboard(c.DB.QueryRow(dashboardSelect+` WHERE d.id=?`, c.User.ID, id))
	if err == sql.ErrNoRows {
		return out, c.NotFound()
	}
	if err != nil {
		return out, err
	}
	out.dashboardRow = row
	rows, err := c.DB.Query(`SELECT id,title,kind,metric,agg,scope_json,group_by,span FROM panels WHERE dashboard_id=? ORDER BY position,id`, id)
	if err != nil {
		return out, err
	}
	defer rows.Close()
	for rows.Next() {
		var p panel
		var scope string
		if err = rows.Scan(&p.ID, &p.Title, &p.Kind, &p.Metric, &p.Agg, &scope, &p.GroupBy, &p.Span); err != nil {
			return out, err
		}
		p.Scope = json.RawMessage(scope)
		out.Panels = append(out.Panels, p)
	}
	return out, rows.Err()
}

func (s *Server) getDashboard(c *Ctx) (any, error) {
	id, err := c.idParam("id")
	if err != nil {
		return nil, err
	}
	return c.loadDashboard(id)
}

// checkPanel tidies one panel and writes what is wrong with it under prefix+field.
func (c *Ctx) checkPanel(p *panel, prefix string, f map[string]string) {
	p.Title = strings.TrimSpace(p.Title)
	if n := utf8.RuneCountInString(p.Title); n < 1 || n > 80 {
		f[prefix+"title"] = c.Say("Give the panel a title of 1 to 80 characters.", "Gi panelet en tittel på 1 til 80 tegn.")
	}
	if !contains(panelKinds, p.Kind) {
		f[prefix+"kind"] = c.Say("Unknown kind of panel: "+p.Kind, "Ukjent paneltype: "+p.Kind)
	}
	if p.Metric != "error_rate" && metricIndex(p.Metric) < 0 {
		f[prefix+"metric"] = c.Say("Unknown metric: "+p.Metric, "Ukjent måling: "+p.Metric)
	}
	if !contains([]string{"sum", "avg", "max", "min"}, p.Agg) {
		f[prefix+"agg"] = c.Say("Use sum, avg, max or min.", "Bruk sum, avg, max eller min.")
	}
	if !contains([]string{"service", "team", "tier", "kind", "none"}, p.GroupBy) {
		f[prefix+"groupBy"] = c.Say("Use service, team, tier, kind or none.", "Bruk service, team, tier, kind eller none.")
	}
	if p.Span < 1 || p.Span > 3 {
		f[prefix+"span"] = c.Say("A panel is 1, 2 or 3 columns wide.", "Et panel er 1, 2 eller 3 kolonner bredt.")
	}
	raw := strings.TrimSpace(string(p.Scope))
	if raw == "" || raw == "null" {
		p.Scope = json.RawMessage("null")
		return
	}
	if len(raw) > 8192 {
		f[prefix+"scope"] = c.Say("The filter is too long.", "Filteret er for langt.")
		return
	}
	n, err := parseRule(raw)
	if err != nil {
		f[prefix+"scope"] = c.Say("The filter is not a valid rule.", "Filteret er ikke en gyldig regel.")
	} else if problem := n.validate(serviceFields, true); problem != nil {
		f[prefix+"scope"] = c.Say(problem.en, problem.nb)
	}
}

func (c *Ctx) checkDashboard(b *dashboardBody) error {
	f := map[string]string{}
	b.Title, b.Description = strings.TrimSpace(b.Title), strings.TrimSpace(b.Description)
	if n := utf8.RuneCountInString(b.Title); n < 1 || n > 80 {
		f["title"] = c.Say("Give the dashboard a title of 1 to 80 characters.", "Gi dashbordet en tittel på 1 til 80 tegn.")
	}
	if utf8.RuneCountInString(b.Description) > 300 {
		f["description"] = c.Say("The description is at most 300 characters.", "Beskrivelsen er høyst 300 tegn.")
	}
	if len(b.Panels) > maxPanels {
		f["panels"] = c.tooManyPanels()
	} else {
		for i := range b.Panels {
			c.checkPanel(&b.Panels[i], "panels."+strconv.Itoa(i)+".", f)
		}
	}
	if len(f) > 0 {
		return c.invalid(f)
	}
	return nil
}

func (c *Ctx) tooManyPanels() string {
	return c.Say("A dashboard has at most 24 panels.", "Et dashbord har høyst 24 paneler.")
}

func (c *Ctx) insertPanel(dashboard int64, position int, p panel) error {
	_, err := c.DB.Exec(`INSERT INTO panels(dashboard_id,position,title,kind,metric,agg,scope_json,group_by,span) VALUES(?,?,?,?,?,?,?,?,?)`,
		dashboard, position, p.Title, p.Kind, p.Metric, p.Agg, string(p.Scope), p.GroupBy, p.Span)
	return err
}

func (s *Server) createDashboard(c *Ctx) (any, error) {
	var b dashboardBody
	if err := c.Decode(&b); err != nil {
		return nil, err
	}
	if b.TeamID == 0 {
		return nil, c.invalid(map[string]string{"teamId": c.Say("Choose a team.", "Velg et team.")})
	}
	if err := c.ownsTeam(b.TeamID); err != nil {
		return nil, err
	}
	if err := c.checkDashboard(&b); err != nil {
		return nil, err
	}
	var n int
	if err := c.DB.QueryRow(`SELECT COUNT(*) FROM dashboards`).Scan(&n); err != nil {
		return nil, err
	}
	if n >= maxDashboards {
		return nil, c.invalid(map[string]string{"": c.Say("There are already 200 dashboards. Delete one first.", "Det er allerede 200 dashbord. Slett ett først.")})
	}
	res, err := c.DB.Exec(`INSERT INTO dashboards(title,description,team_id,owner_id) VALUES(?,?,?,?)`, b.Title, b.Description, b.TeamID, c.User.ID)
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	for i, p := range b.Panels {
		if err = c.insertPanel(id, i, p); err != nil {
			return nil, err
		}
	}
	if err = c.Audit("dashboard.create", "dashboard", fmtID(id), "Created dashboard "+b.Title, nil); err != nil {
		return nil, err
	}
	c.Status = 201
	return c.loadDashboard(id)
}

// ownDashboard loads the dashboard of the address and refuses a person outside its team.
func (c *Ctx) ownDashboard() (dashboardOut, error) {
	id, err := c.idParam("id")
	if err != nil {
		return dashboardOut{}, err
	}
	d, err := c.loadDashboard(id)
	if err != nil {
		return d, err
	}
	return d, c.ownsTeam(d.Team.ID)
}

// updateDashboard saves the whole dashboard. A panel with an id the dashboard has is changed, one without (or
// with another) is new, and one the body leaves out is gone. The answer lists them in the order that was sent.
func (s *Server) updateDashboard(c *Ctx) (any, error) {
	old, err := c.ownDashboard()
	if err != nil {
		return nil, err
	}
	var b dashboardBody
	if err = c.Decode(&b); err != nil {
		return nil, err
	}
	if b.Version != old.Version {
		return nil, &Problem{Status: 409, Code: "conflict", Message: c.Say("Someone else saved this dashboard first.", "Noen andre lagret dette dashbordet først."), Fields: map[string]string{}, Current: old}
	}
	if err = c.checkDashboard(&b); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`UPDATE dashboards SET title=?,description=?,version=version+1 WHERE id=?`, b.Title, b.Description, old.ID); err != nil {
		return nil, err
	}
	left := map[int64]bool{}
	for _, p := range old.Panels {
		left[p.ID] = true
	}
	for i, p := range b.Panels {
		if left[p.ID] {
			delete(left, p.ID)
			_, err = c.DB.Exec(`UPDATE panels SET position=?,title=?,kind=?,metric=?,agg=?,scope_json=?,group_by=?,span=? WHERE id=?`,
				i, p.Title, p.Kind, p.Metric, p.Agg, string(p.Scope), p.GroupBy, p.Span, p.ID)
		} else {
			err = c.insertPanel(old.ID, i, p)
		}
		if err != nil {
			return nil, err
		}
	}
	for id := range left {
		if _, err = c.DB.Exec(`DELETE FROM panels WHERE id=?`, id); err != nil {
			return nil, err
		}
	}
	if err = c.Audit("dashboard.update", "dashboard", fmtID(old.ID), "Changed dashboard "+b.Title, nil); err != nil {
		return nil, err
	}
	return c.loadDashboard(old.ID)
}

// addPanel appends one panel ("Save to dashboard" of the explorer). It needs no version: nothing another person
// wrote is replaced.
func (s *Server) addPanel(c *Ctx) (any, error) {
	d, err := c.ownDashboard()
	if err != nil {
		return nil, err
	}
	var p panel
	if err = c.Decode(&p); err != nil {
		return nil, err
	}
	f := map[string]string{}
	c.checkPanel(&p, "", f)
	if len(d.Panels) >= maxPanels {
		f["dashboard"] = c.tooManyPanels()
	}
	if len(f) > 0 {
		return nil, c.invalid(f)
	}
	if _, err = c.DB.Exec(`INSERT INTO panels(dashboard_id,position,title,kind,metric,agg,scope_json,group_by,span)
		SELECT ?,COALESCE(MAX(position),-1)+1,?,?,?,?,?,?,? FROM panels WHERE dashboard_id=?`,
		d.ID, p.Title, p.Kind, p.Metric, p.Agg, string(p.Scope), p.GroupBy, p.Span, d.ID); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`UPDATE dashboards SET version=version+1 WHERE id=?`, d.ID); err != nil {
		return nil, err
	}
	if err = c.Audit("dashboard.panel.add", "dashboard", fmtID(d.ID), "Added panel "+p.Title+" to "+d.Title, nil); err != nil {
		return nil, err
	}
	c.Status = 201
	return c.loadDashboard(d.ID)
}

func (s *Server) deleteDashboard(c *Ctx) (any, error) {
	d, err := c.ownDashboard()
	if err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`DELETE FROM dashboards WHERE id=?`, d.ID); err != nil {
		return nil, err
	}
	if err = c.Audit("dashboard.delete", "dashboard", fmtID(d.ID), "Deleted dashboard "+d.Title, nil); err != nil {
		return nil, err
	}
	c.Status = 204
	return nil, nil
}

// starDashboard sets or takes away the person's own star; everyone who reads dashboards may have them.
func (s *Server) starDashboard(c *Ctx) (any, error) {
	id, err := c.idParam("id")
	if err != nil {
		return nil, err
	}
	if _, err = c.loadDashboard(id); err != nil {
		return nil, err
	}
	var b struct {
		Starred bool `json:"starred"`
	}
	if err = c.Decode(&b); err != nil {
		return nil, err
	}
	var res sql.Result
	if b.Starred {
		res, err = c.DB.Exec(`INSERT OR IGNORE INTO dashboard_stars(user_id,dashboard_id) VALUES(?,?)`, c.User.ID, id)
	} else {
		res, err = c.DB.Exec(`DELETE FROM dashboard_stars WHERE user_id=? AND dashboard_id=?`, c.User.ID, id)
	}
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 { // pressed again after a lost answer: nothing to tell in the log
		c.NoAudit()
	}
	return map[string]bool{"starred": b.Starred}, nil
}
