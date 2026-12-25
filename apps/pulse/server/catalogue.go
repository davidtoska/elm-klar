package main

import (
	"database/sql"
	"errors"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

type teamRef struct {
	ID       int64  `json:"id"`
	Key      string `json:"key"`
	Name     string `json:"name"`
	ColorHex string `json:"colorHex"`
}

// serviceRow is one row of GET /services (plan 6.1). errorRate, p95 and spark come from the metric
// reader, openIncidents from the unresolved incidents that name the service.
type serviceRow struct {
	id            int64
	Key           string    `json:"key"`
	Name          string    `json:"name"`
	Kind          string    `json:"kind"`
	Tier          int       `json:"tier"`
	Team          teamRef   `json:"team"`
	Status        string    `json:"status"`
	StatusSince   int64     `json:"statusSince"`
	ErrorRate     float64   `json:"errorRate"`
	P95           float64   `json:"p95"`
	Spark         []float64 `json:"spark"`
	OpenIncidents int       `json:"openIncidents"`
	Tags          []string  `json:"tags"`
	Language      string    `json:"language"`
	Version       int       `json:"version"`
}

// depRef is one edge seen from either end.
type depRef struct {
	Key      string `json:"key"`
	Name     string `json:"name"`
	Kind     string `json:"kind"`
	Tier     int    `json:"tier"`
	Status   string `json:"status"`
	Mode     string `json:"mode"`
	Critical bool   `json:"critical"`
}

type hostRow struct {
	ID     int64  `json:"id"`
	Name   string `json:"name"`
	Region string `json:"region"`
	Zone   string `json:"zone"`
}

type serviceCounts struct {
	Hosts         int `json:"hosts"`
	Deploys       int `json:"deploys"`
	Dependencies  int `json:"dependencies"`
	Dependents    int `json:"dependents"`
	OpenIncidents int `json:"openIncidents"`
}

// serviceDetail is GET /services/:key and the body of a conflict's "current".
type serviceDetail struct {
	serviceRow
	Description string        `json:"description"`
	RunbookURL  string        `json:"runbookUrl"`
	Repo        string        `json:"repo"`
	PolicyID    *int64        `json:"policyId"`
	ArchivedAt  *int64        `json:"archivedAt"`
	DependsOn   []depRef      `json:"dependsOn"`
	Dependents  []depRef      `json:"dependents"`
	Hosts       []hostRow     `json:"hosts"`
	Counts      serviceCounts `json:"counts"`
	Trail       []auditNote   `json:"trail"`
}

var serviceKinds = []string{"service", "datastore", "queue", "external"}
var serviceStatuses = []string{"operational", "degraded", "outage", "maintenance"}

func tierValue(v string) (any, bool) {
	switch strings.TrimSpace(v) {
	case "1":
		return 1, true
	case "2":
		return 2, true
	case "3":
		return 3, true
	}
	return nil, false
}

// serviceFields is the whitelist of the services list and of alert-rule scopes (plan 5.3): the
// names a rule may use and the column each one means.
var serviceFields = map[string]ruleField{
	"service": {kind: kindText, column: "s.key"},
	"team":    {kind: kindText, column: "t.key"},
	"tier":    {kind: kindChoice, column: "s.tier", convert: tierValue},
	"kind":    {kind: kindChoice, column: "s.kind", choices: serviceKinds},
	"status":  {kind: kindChoice, column: "COALESCE(st.status,'operational')", choices: serviceStatuses},
	"tag":     {kind: kindText, column: "g.tag", exists: "SELECT 1 FROM service_tags g WHERE g.service_id=s.id"},
}

const serviceFrom = `services s JOIN teams t ON t.id=s.team_id LEFT JOIN service_status st ON st.service_id=s.id`
const serviceColumns = `s.id,s.key,s.name,s.kind,s.tier,s.language,s.version,t.id,t.key,t.name,t.color_hex,COALESCE(st.status,'operational'),COALESCE(st.since,'')`

func scanServiceRow(rows interface{ Scan(...any) error }) (serviceRow, error) {
	var r serviceRow
	var since string
	err := rows.Scan(&r.id, &r.Key, &r.Name, &r.Kind, &r.Tier, &r.Language, &r.Version, &r.Team.ID, &r.Team.Key, &r.Team.Name, &r.Team.ColorHex, &r.Status, &since)
	if since != "" {
		r.StatusSince = stampMillis(since)
	}
	r.Spark = make([]float64, 24)
	r.Tags = []string{}
	return r, err
}

// sortMatch ranks the answer to a typed search: the same name or key, one that starts with the text, one
// that holds it, then the rest (the text stands in the description).
const sortMatch = `CASE WHEN lower(s.name)=asked.text OR s.key=asked.text THEN 0 WHEN instr(lower(s.name),asked.text)=1 OR instr(s.key,asked.text)=1 THEN 1 WHEN instr(lower(s.name),asked.text)>0 OR instr(s.key,asked.text)>0 THEN 2 ELSE 3 END, s.name COLLATE NOCASE`

// servicesList reads the request of the list and of its CSV export, which share every parameter.
func (c *Ctx) servicesList() (*klar.List, error) {
	from := serviceFrom
	if sort := c.Param("sort"); strings.Contains(sort, "errorRate") || strings.Contains(sort, "p95") {
		from += telemetryJoin(c.Now()) // it reads an hour of points per service: only for the sorts that need it
	}
	var fromArgs []any
	if c.Param("sort") == "match" { // the service whose name or key fits q comes before one that only mentions it
		from += " JOIN (SELECT ? AS text) asked"
		fromArgs = append(fromArgs, strings.ToLower(strings.TrimSpace(c.Param("q"))))
	}
	l := &klar.List{
		Columns: serviceColumns, From: from, FromArgs: fromArgs, Key: "s.id",
		Sorts: map[string]string{
			"name": "s.name COLLATE NOCASE", "key": "s.key", "tier": "s.tier", "kind": "s.kind", "team": "t.name COLLATE NOCASE",
			"status":    "CASE COALESCE(st.status,'operational') WHEN 'outage' THEN 0 WHEN 'degraded' THEN 1 WHEN 'maintenance' THEN 2 ELSE 3 END",
			"errorRate": sortErrorRate, "p95": sortP95, "match": sortMatch,
		},
		Sort: "name",
	}
	l.Where("s.archived_at IS NULL")
	l.Search(c.Param("q"), "s.name", "s.key", "s.description")
	return l, c.ruleList(l, serviceFields)
}

func (s *Server) listServices(c *Ctx) (any, error) {
	l, err := c.servicesList()
	if err != nil {
		return nil, err
	}
	page, err := c.Page(l, func(rows *sql.Rows) (any, error) { return scanServiceRow(rows) })
	if err != nil {
		return nil, err
	}
	items := page.Items.([]any)
	if err = fillTags(c.DB, items); err != nil {
		return nil, err
	}
	open, err := openIncidentCounts(c.DB)
	if err != nil {
		return nil, err
	}
	reader := &metricReader{db: c.DB, now: c.Now()}
	for i, it := range items {
		row := it.(serviceRow)
		row.OpenIncidents = open[row.id]
		if err = reader.summary(&row); err != nil {
			return nil, err
		}
		items[i] = row
	}
	return page, nil
}

// fillTags adds the tags to the rows of one page with a single query.
func fillTags(db DB, items []any) error {
	if len(items) == 0 {
		return nil
	}
	index := map[int64]int{}
	args := make([]any, len(items))
	for i, it := range items {
		id := it.(serviceRow).id
		index[id] = i
		args[i] = id
	}
	rows, err := db.Query(`SELECT service_id,tag FROM service_tags WHERE service_id IN (`+placeholders(len(args))+`) ORDER BY tag`, args...)
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var id int64
		var tag string
		if err = rows.Scan(&id, &tag); err != nil {
			return err
		}
		r := items[index[id]].(serviceRow)
		r.Tags = append(r.Tags, tag)
		items[index[id]] = r
	}
	return rows.Err()
}

// openIncidentsOf counts the unresolved incidents that name the service.
func openIncidentsOf(db DB, serviceID int64) (int, error) {
	open, err := openIncidentCounts(db)
	return open[serviceID], err
}

// openIncidentCounts is, per service id, how many unresolved incidents name it: as the service they are
// on, or as one of the services they touch.
func openIncidentCounts(db DB) (map[int64]int, error) {
	rows, err := db.Query(`SELECT service_id,COUNT(*) FROM (
 SELECT id,service_id FROM incidents WHERE status<>'resolved'
 UNION SELECT i.id,x.service_id FROM incidents i JOIN incident_services x ON x.incident_id=i.id WHERE i.status<>'resolved') GROUP BY service_id`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := map[int64]int{}
	for rows.Next() {
		var id int64
		var n int
		if err = rows.Scan(&id, &n); err != nil {
			return nil, err
		}
		out[id] = n
	}
	return out, rows.Err()
}

func edgesOf(db DB, query string, id int64) ([]depRef, error) {
	rows, err := db.Query(query, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []depRef{}
	for rows.Next() {
		var d depRef
		if err = rows.Scan(&d.Key, &d.Name, &d.Kind, &d.Tier, &d.Status, &d.Mode, &d.Critical); err != nil {
			return nil, err
		}
		out = append(out, d)
	}
	return out, rows.Err()
}

const edgeColumns = `s.key,s.name,s.kind,s.tier,COALESCE(st.status,'operational'),d.mode,d.critical`

// loadService reads one service by key with everything the detail page shows. It returns notFound
// for an unknown key; an archived service is still readable.
func (c *Ctx) loadService(key string) (*serviceDetail, error) {
	row := c.DB.QueryRow(`SELECT `+serviceColumns+`,s.description,s.runbook_url,s.repo,s.policy_id,s.archived_at FROM `+serviceFrom+` WHERE s.key=?`, key)
	var d serviceDetail
	var since, archived sql.NullString
	var policy sql.NullInt64
	var stat string
	err := row.Scan(&d.id, &d.Key, &d.Name, &d.Kind, &d.Tier, &d.Language, &d.Version, &d.Team.ID, &d.Team.Key, &d.Team.Name, &d.Team.ColorHex, &stat, &since,
		&d.Description, &d.RunbookURL, &d.Repo, &policy, &archived)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	d.Status = stat
	if since.String != "" {
		d.StatusSince = stampMillis(since.String)
	}
	d.Spark = make([]float64, 24)
	if policy.Valid {
		d.PolicyID = &policy.Int64
	}
	if archived.Valid {
		ms := stampMillis(archived.String)
		d.ArchivedAt = &ms
	}
	tags, err := c.DB.Query(`SELECT tag FROM service_tags WHERE service_id=? ORDER BY tag`, d.id)
	if err != nil {
		return nil, err
	}
	d.Tags = []string{}
	for tags.Next() {
		var t string
		if err = tags.Scan(&t); err != nil {
			tags.Close()
			return nil, err
		}
		d.Tags = append(d.Tags, t)
	}
	tags.Close()
	if d.DependsOn, err = edgesOf(c.DB, `SELECT `+edgeColumns+` FROM service_dependencies d JOIN services s ON s.id=d.depends_on_id LEFT JOIN service_status st ON st.service_id=s.id WHERE d.service_id=? ORDER BY d.critical DESC, s.name`, d.id); err != nil {
		return nil, err
	}
	if d.Dependents, err = edgesOf(c.DB, `SELECT `+edgeColumns+` FROM service_dependencies d JOIN services s ON s.id=d.service_id LEFT JOIN service_status st ON st.service_id=s.id WHERE d.depends_on_id=? AND s.archived_at IS NULL ORDER BY d.critical DESC, s.name`, d.id); err != nil {
		return nil, err
	}
	hosts, err := c.DB.Query(`SELECT id,name,region,zone FROM hosts WHERE service_id=? ORDER BY id`, d.id)
	if err != nil {
		return nil, err
	}
	d.Hosts = []hostRow{}
	for hosts.Next() {
		var h hostRow
		if err = hosts.Scan(&h.ID, &h.Name, &h.Region, &h.Zone); err != nil {
			hosts.Close()
			return nil, err
		}
		d.Hosts = append(d.Hosts, h)
	}
	hosts.Close()
	d.Counts = serviceCounts{Hosts: len(d.Hosts), Dependencies: len(d.DependsOn), Dependents: len(d.Dependents)}
	if err = c.DB.QueryRow(`SELECT COUNT(*) FROM deploys WHERE service_id=?`, d.id).Scan(&d.Counts.Deploys); err != nil {
		return nil, err
	}
	if d.Counts.OpenIncidents, err = openIncidentsOf(c.DB, d.id); err != nil {
		return nil, err
	}
	d.OpenIncidents = d.Counts.OpenIncidents
	if err = (&metricReader{db: c.DB, now: c.Now()}).summary(&d.serviceRow); err != nil {
		return nil, err
	}
	if d.Trail, err = trailOf(c.DB, "service", key); err != nil {
		return nil, err
	}
	return &d, nil
}

func (s *Server) getService(c *Ctx) (any, error) {
	return c.loadService(c.R.PathValue("key"))
}
