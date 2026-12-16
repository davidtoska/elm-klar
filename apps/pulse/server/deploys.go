package main

import (
	"database/sql"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

type deployRow struct {
	ID           int64  `json:"id"`
	ServiceKey   string `json:"serviceKey"`
	ServiceName  string `json:"serviceName"`
	VersionTag   string `json:"versionTag"`
	CommitSha    string `json:"commitSha"`
	AuthorID     int64  `json:"authorId"`
	AuthorName   string `json:"authorName"`
	At           int64  `json:"at"`
	Status       string `json:"status"`
	Note         string `json:"note"`
	RolledBackAt *int64 `json:"rolledBackAt"`
	RolledBackBy string `json:"rolledBackBy"`
}

// deployFields is the whitelist of the deploy lists' filter bar.
var deployFields = map[string]ruleField{
	"status":  {kind: kindChoice, column: "d.status", choices: []string{"succeeded", "rolled_back"}},
	"author":  {kind: kindText, column: "u.name"},
	"version": {kind: kindText, column: "d.version_tag"},
}

const deployFrom = `deploys d JOIN services s ON s.id=d.service_id JOIN users u ON u.id=d.author_id LEFT JOIN users rb ON rb.id=d.rolled_back_by`
const deployColumns = `d.id,s.key,s.name,d.version_tag,d.commit_sha,d.author_id,u.name,d.at,d.status,d.note,d.rolled_back_at,COALESCE(rb.name,'')`

func scanDeploy(rows *sql.Rows) (any, error) {
	var r deployRow
	var at string
	var rb sql.NullString
	if err := rows.Scan(&r.ID, &r.ServiceKey, &r.ServiceName, &r.VersionTag, &r.CommitSha, &r.AuthorID, &r.AuthorName, &at, &r.Status, &r.Note, &rb, &r.RolledBackBy); err != nil {
		return nil, err
	}
	r.At = stampMillis(at)
	if rb.Valid {
		ms := stampMillis(rb.String)
		r.RolledBackAt = &ms
	}
	return r, nil
}

// listServiceDeploys is GET /services/:key/deploys, newest first by default.
func (s *Server) listServiceDeploys(c *Ctx) (any, error) {
	id, _, err := c.serviceID(c.R.PathValue("key"))
	if err != nil {
		return nil, err
	}
	l := &klar.List{
		Columns: deployColumns, From: deployFrom, Key: "d.id",
		Sorts: map[string]string{"at": "d.at", "version": "d.version_tag", "author": "u.name COLLATE NOCASE", "status": "d.status"},
		Sort:  "at", Desc: true,
	}
	l.Where("d.service_id=?", id)
	l.Search(c.Param("q"), "d.version_tag", "d.commit_sha", "d.note", "u.name")
	if err = c.ruleList(l, deployFields); err != nil {
		return nil, err
	}
	from, err := c.Date("from")
	if err != nil {
		return nil, err
	}
	to, err := c.Date("to")
	if err != nil {
		return nil, err
	}
	if from != "" {
		l.Where("d.at >= ?", stamp(parseDay(from)))
	}
	if to != "" {
		l.Where("d.at < ?", stamp(parseDay(to).AddDate(0, 0, 1)))
	}
	return c.Page(l, scanDeploy)
}
