package main

import (
	"database/sql"
	"errors"
	"fmt"
	"strings"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Postmortems, the read side (plan X3): the list, one postmortem with its reviews, comments and
// action items, and the draft a new one starts from. A postmortem belongs to one resolved incident.

var (
	postmortemStatuses = []string{"draft", "in_review", "published"}
	rootCauses         = []string{"deploy", "capacity", "dependency", "config", "external", "unknown"}
)

type postmortemRow struct {
	incidentID  int64
	authorID    int64
	ID          int64      `json:"id"`
	Number      int64      `json:"number"`
	Title       string     `json:"title"`
	Severity    string     `json:"severity"`
	Service     serviceRef `json:"service"`
	Team        teamRef    `json:"team"`
	Status      string     `json:"status"`
	RootCause   string     `json:"rootCause"`
	Author      personOut  `json:"author"`
	OpenedAt    int64      `json:"openedAt"`
	PublishedAt *int64     `json:"publishedAt"`
	OpenItems   int        `json:"openItems"`
	Version     int        `json:"version"`
}

type reviewOut struct {
	User     personOut `json:"user"`
	Decision string    `json:"decision"` // pending, approved or rejected
	Comment  string    `json:"comment"`
	At       int64     `json:"at"`
}

type commentOut struct {
	ID       int64     `json:"id"`
	ParentID *int64    `json:"parentId"`
	Author   personOut `json:"author"`
	Body     string    `json:"body"`
	At       int64     `json:"at"`
	Resolved bool      `json:"resolved"`
}

type postmortemDetail struct {
	postmortemRow
	Body              string       `json:"body"`
	DurationSeconds   int64        `json:"durationSeconds"`
	AckSeconds        *int64       `json:"ackSeconds"`
	MitigateSeconds   *int64       `json:"mitigateSeconds"`
	ServiceCount      int          `json:"serviceCount"`
	Reviews           []reviewOut  `json:"reviews"`
	Comments          []commentOut `json:"comments"`
	ActionItems       []actionItem `json:"actionItems"`
	CanReview         bool         `json:"canReview"`
	UnresolvedThreads int          `json:"unresolvedThreads"`
	Timeline          string       `json:"timeline"` // the incident's events as a Markdown table, for the editor's Insert timeline
}

const postmortemFrom = `postmortems p JOIN incidents i ON i.id=p.incident_id JOIN services s ON s.id=i.service_id JOIN teams t ON t.id=s.team_id JOIN users a ON a.id=p.author_id`

const openItemsOf = `(SELECT COUNT(*) FROM action_items x WHERE x.postmortem_id=p.id AND x.status='open')`

const postmortemColumns = `p.id,p.incident_id,i.number,i.title,i.severity,s.key,s.name,t.id,t.key,t.name,t.color_hex,p.status,p.root_cause,p.author_id,a.name,i.opened_at,p.published_at,` + openItemsOf + `,p.version`

func scanPostmortem(r interface{ Scan(...any) error }) (postmortemRow, error) {
	var p postmortemRow
	var opened string
	var published sql.NullString
	err := r.Scan(&p.ID, &p.incidentID, &p.Number, &p.Title, &p.Severity, &p.Service.Key, &p.Service.Name, &p.Team.ID, &p.Team.Key, &p.Team.Name, &p.Team.ColorHex, &p.Status, &p.RootCause,
		&p.authorID, &p.Author.Name, &opened, &published, &p.OpenItems, &p.Version)
	p.Author.ID = p.authorID
	p.OpenedAt, p.PublishedAt = stampMillis(opened), optMillis(published)
	return p, err
}

// postmortemFields is the whitelist of the list's filter bar (rule=).
var postmortemFields = map[string]ruleField{
	"status":    {kind: kindChoice, column: "p.status", choices: postmortemStatuses},
	"rootCause": {kind: kindChoice, column: "p.root_cause", choices: rootCauses},
	"team":      {kind: kindText, column: "t.name"},
	"severity":  {kind: kindChoice, column: "i.severity", choices: incidentSeverities},
	"author":    {kind: kindText, column: "a.name"},
}

// listPostmortems is GET /postmortems.
func (s *Server) listPostmortems(c *Ctx) (any, error) {
	l := &klar.List{
		Columns: postmortemColumns, From: postmortemFrom, Key: "p.id",
		Sorts: map[string]string{
			"incident": "i.number", "title": "i.title COLLATE NOCASE", "author": "a.name COLLATE NOCASE", "opened": "i.opened_at",
			"status":    "CASE p.status WHEN 'draft' THEN 0 WHEN 'in_review' THEN 1 ELSE 2 END",
			"rootCause": "p.root_cause", "published": "COALESCE(p.published_at,'')", "openItems": openItemsOf,
		},
		Sort: "opened", Desc: true,
	}
	l.Search(c.Param("q"), "i.title", "s.name", "a.name", "('INC-'||i.number)", "p.body_md")
	if err := c.ruleList(l, postmortemFields); err != nil {
		return nil, err
	}
	return c.Page(l, func(rows *sql.Rows) (any, error) { return scanPostmortem(rows) })
}

func (c *Ctx) postmortemByID(id int64) (postmortemRow, string, error) {
	p, err := scanPostmortem(c.DB.QueryRow(`SELECT `+postmortemColumns+` FROM `+postmortemFrom+` WHERE p.id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return p, "", c.NotFound()
	}
	if err != nil {
		return p, "", err
	}
	var body string
	err = c.DB.QueryRow(`SELECT body_md FROM postmortems WHERE id=?`, id).Scan(&body)
	return p, body, err
}

func (s *Server) getPostmortem(c *Ctx) (any, error) {
	id, err := c.idParam("id")
	if err != nil {
		return nil, err
	}
	return c.postmortemDetailOf(id)
}

func (c *Ctx) postmortemDetailOf(id int64) (*postmortemDetail, error) {
	p, body, err := c.postmortemByID(id)
	if err != nil {
		return nil, err
	}
	o, err := loadIncidentByID(c.DB, p.incidentID)
	if err != nil {
		return nil, err
	}
	d := &postmortemDetail{postmortemRow: p, Body: body, ServiceCount: o.ServiceCount, Reviews: []reviewOut{}, Comments: []commentOut{}, ActionItems: []actionItem{}}
	span := func(end *int64) *int64 {
		if end == nil {
			return nil
		}
		n := (*end - o.OpenedAt) / 1000
		return &n
	}
	if n := span(o.ResolvedAt); n != nil {
		d.DurationSeconds = *n
	}
	d.AckSeconds, d.MitigateSeconds = span(o.AckedAt), span(o.MitigatedAt)

	rows, err := c.DB.Query(`SELECT r.user_id,u.name,r.decision,r.comment,r.at FROM postmortem_reviews r JOIN users u ON u.id=r.user_id WHERE r.postmortem_id=? ORDER BY u.name`, id)
	if err != nil {
		return nil, err
	}
	named := false
	for rows.Next() {
		var r reviewOut
		var at string
		if err = rows.Scan(&r.User.ID, &r.User.Name, &r.Decision, &r.Comment, &at); err != nil {
			rows.Close()
			return nil, err
		}
		r.At = stampMillis(at)
		named = named || r.User.ID == c.User.ID && r.Decision == "pending"
		d.Reviews = append(d.Reviews, r)
	}
	rows.Close()
	d.CanReview = p.Status == "in_review" && p.authorID != c.User.ID && (named || c.User.Can("postmortem.review") && !reviewedBy(d.Reviews, c.User.ID))

	rows, err = c.DB.Query(`SELECT m.id,m.parent_id,m.author_id,u.name,m.body_md,m.at,m.resolved FROM postmortem_comments m JOIN users u ON u.id=m.author_id WHERE m.postmortem_id=? ORDER BY m.at,m.id`, id)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var m commentOut
		var at string
		var parent sql.NullInt64
		if err = rows.Scan(&m.ID, &parent, &m.Author.ID, &m.Author.Name, &m.Body, &at, &m.Resolved); err != nil {
			rows.Close()
			return nil, err
		}
		m.ParentID, m.At = optInt(parent), stampMillis(at)
		if m.ParentID == nil && !m.Resolved {
			d.UnresolvedThreads++
		}
		d.Comments = append(d.Comments, m)
	}
	rows.Close()
	if d.ActionItems, err = c.itemsOfPostmortem(id); err != nil {
		return nil, err
	}
	d.Timeline, err = c.timelineTable(p.incidentID)
	return d, err
}

func reviewedBy(reviews []reviewOut, user int64) bool {
	for _, r := range reviews {
		if r.User.ID == user && r.Decision != "pending" {
			return true
		}
	}
	return false
}

// zone is the signed-in person's time zone, for the times a document is written with.
func (c *Ctx) zone() *time.Location {
	if loc, err := time.LoadLocation(c.User.TimeZone); err == nil {
		return loc
	}
	return time.UTC
}

const timelineRows = 40

// timelineTable is the incident's events, oldest first, as a Markdown table in the reader's language and
// zone. Notes come last in the choice: a long incident keeps its turning points.
func (c *Ctx) timelineTable(incidentID int64) (string, error) {
	rows, err := c.DB.Query(`SELECT at,kind,body_md FROM (
  SELECT id,at,kind,body_md FROM incident_events WHERE incident_id=? AND kind<>'update' ORDER BY kind='note',at,id LIMIT ?) ORDER BY at,id`, incidentID, timelineRows)
	if err != nil {
		return "", err
	}
	defer rows.Close()
	zone, nb := c.zone(), c.Say("en", "nb") == "nb"
	var sb strings.Builder
	fmt.Fprintf(&sb, "| %s (%s) | %s |\n| --- | --- |\n", c.Say("Time", "Tid"), zone, c.Say("What happened", "Hva skjedde"))
	for rows.Next() {
		var at, kind, body string
		if err = rows.Scan(&at, &kind, &body); err != nil {
			return "", err
		}
		text := strings.Join(strings.Fields(eventText(nb, kind, body)), " ")
		fmt.Fprintf(&sb, "| %s | %s |\n", parseStamp(at).In(zone).Format("02.01 15:04"), strings.ReplaceAll(text, "|", "\\|"))
	}
	return sb.String(), rows.Err()
}

func (c *Ctx) spell(seconds int64) string { return spellSeconds(seconds, c.Say("en", "nb") == "nb") }

// spellSeconds writes a duration in words that read well in a sentence: "1 h 35 min".
func spellSeconds(seconds int64, nb bool) string {
	hour, minute := "h", "min"
	if nb {
		hour = "t"
	}
	switch h, m := seconds/3600, seconds%3600/60; {
	case h > 0 && m > 0:
		return fmt.Sprintf("%d %s %d %s", h, hour, m, minute)
	case h > 0:
		return fmt.Sprintf("%d %s", h, hour)
	case m > 0:
		return fmt.Sprintf("%d %s", m, minute)
	}
	return fmt.Sprintf("%d s", seconds)
}

// draftBody is the document a new postmortem starts from: the template with the impact in numbers and
// the timeline filled in, and a line to replace under every other heading.
func (c *Ctx) draftBody(d *incidentDetail) (string, error) {
	timeline, err := c.timelineTable(d.id)
	if err != nil {
		return "", err
	}
	names := make([]string, len(d.Services))
	for i, s := range d.Services {
		names[i] = s.Name
	}
	since := func(end *int64) string {
		if end == nil {
			return "-"
		}
		return c.spell((*end - d.OpenedAt) / 1000)
	}
	section := func(en, nb, body string) string { return "## " + c.Say(en, nb) + "\n\n" + body + "\n\n" }
	todo := func(en, nb string) string { return "_" + c.Say(en, nb) + "_" }
	trigger := todo("What set it off?", "Hva utløste det?")
	if d.SuspectDeploy != nil {
		trigger = c.Say(fmt.Sprintf("%s was deployed to %s %d minutes before the incident opened.", d.SuspectDeploy.VersionTag, d.SuspectDeploy.ServiceName, d.SuspectDeploy.MinutesBefore),
			fmt.Sprintf("%s ble rullet ut på %s %d minutter før hendelsen ble åpnet.", d.SuspectDeploy.VersionTag, d.SuspectDeploy.ServiceName, d.SuspectDeploy.MinutesBefore))
	}
	impact := fmt.Sprintf("- %s: %s\n- %s: %s\n- %s: %s\n- %s: %s\n- %s: %s",
		c.Say("Duration", "Varighet"), since(d.ResolvedAt), c.Say("Time to acknowledge", "Tid til bekreftelse"), since(d.AckedAt),
		c.Say("Time to mitigate", "Tid til begrensning"), since(d.MitigatedAt), c.Say("Affected services", "Berørte tjenester"), strings.Join(names, ", "),
		c.Say("Customers affected", "Kunder berørt"), map[bool]string{true: c.Say("yes", "ja"), false: c.Say("no", "nei")}[d.CustomerImpact])
	return strings.TrimSpace(section("Summary", "Sammendrag", d.Title+".")+
		section("Impact", "Konsekvens", impact)+
		section("Timeline", "Tidslinje", strings.TrimSpace(timeline))+
		section("Root cause", "Rotårsak", todo("Why did it happen?", "Hvorfor skjedde det?"))+
		section("Trigger", "Utløser", trigger)+
		section("Resolution", "Løsning", todo("What ended it?", "Hva gjorde slutt på det?"))+
		section("What went well", "Hva gikk bra", todo("Write at least one thing.", "Skriv minst én ting."))+
		section("What went badly", "Hva gikk dårlig", todo("Write at least one thing.", "Skriv minst én ting."))) + "\n", nil
}
