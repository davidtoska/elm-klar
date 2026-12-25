package main

import (
	"database/sql"
	"errors"
	"fmt"
	"net/http"
	"strings"
	"unicode/utf8"
)

// Releases (E3, screen 30): versions of a project. Issues point at a release; a planned release is
// marked released once, and from then on it is read-only and takes no issues.

// ReleaseRow is one release with the sums of its issues.
type ReleaseRow struct {
	ID         int64  `json:"id"`
	ProjectID  int64  `json:"projectId"`
	ProjectKey string `json:"projectKey"`
	Name       string `json:"name"`
	State      string `json:"state"` // planned, released, archived
	TargetDate string `json:"targetDate"`
	ReleasedAt Moment `json:"releasedAt"`
	Notes      string `json:"notes"`
	Version    int    `json:"version"`
	Issues     int    `json:"issueCount"`
	DoneIssues int    `json:"doneCount"`
	Points     int    `json:"points"`
	DonePoints int    `json:"donePoints"`
	Archived   bool   `json:"archived"` // of the project: the release can be read, not changed
}

// ReleaseDetail adds the issues, at most maxReleaseIssues of them.
type ReleaseDetail struct {
	*ReleaseRow
	Items     []IssueRow `json:"issues"`
	Truncated bool       `json:"truncated"`
}

const (
	maxReleases      = 200
	maxReleaseIssues = 500
	maxReleaseNotes  = 20000
)

const releaseSelect = `SELECT r.id,r.project,p.key,r.name,r.state,r.target_date,r.released_at,r.notes,r.version,
 count(i.id),COALESCE(SUM(CASE WHEN w.category='done' THEN 1 ELSE 0 END),0),COALESCE(SUM(i.estimate),0),COALESCE(SUM(CASE WHEN w.category='done' THEN i.estimate ELSE 0 END),0),p.archived
 FROM releases r JOIN projects p ON p.id=r.project
 LEFT JOIN issues i ON i.release=r.id AND i.deleted_at=''
 LEFT JOIN workflow_statuses w ON w.project=i.project AND w.key=i.status `

func scanRelease(sc interface{ Scan(...any) error }) (*ReleaseRow, error) {
	var r ReleaseRow
	err := sc.Scan(&r.ID, &r.ProjectID, &r.ProjectKey, &r.Name, &r.State, &r.TargetDate, &r.ReleasedAt, &r.Notes, &r.Version, &r.Issues, &r.DoneIssues, &r.Points, &r.DonePoints, &r.Archived)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, errMissing
	}
	return &r, err
}

func releaseByID(db DB, id int64) (*ReleaseRow, error) {
	return scanRelease(db.QueryRow(releaseSelect+`WHERE r.id=? GROUP BY r.id`, id))
}

// listReleases is GET /api/releases?project=KEY: the releases of one project, planned first by
// target date, then the released ones, newest first. The notes are left out.
func (s *Server) listReleases(c *Ctx) (any, error) {
	project, ok := projectID(c.DB, c.Param("project"))
	if !ok {
		return nil, c.Invalid("project", "Name one project by its key.", "Oppgi ett prosjekt med nøkkelen.")
	}
	if err := requireProjectVisible(c, project); err != nil {
		return nil, err
	}
	rows, err := c.DB.Query(releaseSelect+`WHERE r.project=? GROUP BY r.id
 ORDER BY r.state<>'planned', CASE WHEN r.state='planned' THEN r.target_date END, r.target_date DESC, r.id LIMIT ?`, project, maxReleases)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []*ReleaseRow{}
	for rows.Next() {
		r, e := scanRelease(rows)
		if e != nil {
			return nil, e
		}
		r.Notes = ""
		items = append(items, r)
	}
	return map[string]any{"items": items}, rows.Err()
}

// visibleRelease reads the release of the path when the caller may see its project.
func visibleRelease(c *Ctx) (*ReleaseRow, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	r, err := releaseByID(c.DB, id)
	if err != nil {
		return nil, err
	}
	return r, requireProjectVisible(c, r.ProjectID)
}

// getRelease is GET /api/releases/{id} and GET /api/print/release/{id}.
func (s *Server) getRelease(c *Ctx) (any, error) {
	r, err := visibleRelease(c)
	if err != nil {
		return nil, err
	}
	return releaseDetail(c.DB, r)
}

func releaseDetail(db DB, r *ReleaseRow) (any, error) {
	rows, err := db.Query(issueSelect+issueFrom+`WHERE i.release=? AND i.deleted_at='' ORDER BY ws.position, i.priority DESC, i.id LIMIT ?`, r.ID, maxReleaseIssues)
	if err != nil {
		return nil, err
	}
	items, err := scanIssues(rows)
	return &ReleaseDetail{r, items, r.Issues > len(items)}, err
}

type releaseInput struct {
	ProjectID  Opt[int64]  `json:"projectId"`
	Name       Opt[string] `json:"name"`
	TargetDate Opt[string] `json:"targetDate"`
	Notes      Opt[string] `json:"notes"`
	Version    Opt[int]    `json:"version"`
}

// checkRelease validates the input and applies it to r. A name is unique in its project, whatever its case.
func checkRelease(c *Ctx, in releaseInput, r *ReleaseRow, creating bool) map[string]string {
	bad := map[string]string{}
	if in.Name.Set || creating {
		r.Name = strings.TrimSpace(in.Name.Value)
		if r.Name == "" || utf8.RuneCountInString(r.Name) > 60 {
			bad["name"] = c.Say("Enter a name of 1 to 60 characters.", "Skriv inn et navn på 1 til 60 tegn.")
		} else {
			var n int
			_ = c.DB.QueryRow(`SELECT count(*) FROM releases WHERE project=? AND lower(name)=lower(?) AND id<>?`, r.ProjectID, r.Name, r.ID).Scan(&n)
			if n > 0 {
				bad["name"] = c.Say("The project has a release with this name.", "Prosjektet har en utgivelse med dette navnet.")
			}
		}
	}
	if in.TargetDate.Set {
		r.TargetDate = in.TargetDate.Value
		if _, ok := parseDate(r.TargetDate); !ok && r.TargetDate != "" {
			bad["targetDate"] = c.Say("Use the form 2026-03-31.", "Bruk formen 2026-03-31.")
		}
	}
	if in.Notes.Set {
		r.Notes = in.Notes.Value
		if utf8.RuneCountInString(r.Notes) > maxReleaseNotes {
			bad["notes"] = c.Say("Use at most 20 000 characters.", "Bruk høyst 20 000 tegn.")
		}
	}
	return bad
}

func (s *Server) createRelease(c *Ctx) (any, error) {
	var in releaseInput
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if !in.ProjectID.Set || in.ProjectID.Null {
		return nil, c.Invalid("projectId", "Choose a project.", "Velg et prosjekt.")
	}
	if err := requireProject(c, "release.manage", in.ProjectID.Value); err != nil {
		return nil, err
	}
	if err := requireWritable(c, in.ProjectID.Value); err != nil {
		return nil, err
	}
	r := &ReleaseRow{ProjectID: in.ProjectID.Value}
	if bad := checkRelease(c, in, r, true); len(bad) > 0 {
		return nil, invalid(c, bad)
	}
	res, err := c.DB.Exec(`INSERT INTO releases(project,name,target_date,notes) VALUES(?,?,?,?)`, r.ProjectID, r.Name, r.TargetDate, r.Notes)
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err = c.Audit("create", "release", id, "Created release "+r.Name, request(c)); err != nil {
		return nil, err
	}
	c.Status = http.StatusCreated
	return releaseByID(c.DB, id)
}

// writableRelease reads the release of the path for a write: the caller manages its project, the
// project is not archived, the release is still planned and the version is the current one.
func writableRelease(c *Ctx, version Opt[int]) (*ReleaseRow, error) {
	r, err := visibleRelease(c)
	if err != nil {
		return nil, err
	}
	if err = requireProject(c, "release.manage", r.ProjectID); err != nil {
		return nil, err
	}
	if err = requireWritable(c, r.ProjectID); err != nil {
		return nil, err
	}
	if r.State != "planned" {
		return nil, c.Fail(409, "releaseReleased", "This release is out. It can no longer change.", "Denne utgivelsen er ute. Den kan ikke lenger endres.")
	}
	if !version.Set || version.Null {
		return nil, c.Invalid("version", "Send the version you edited.", "Send versjonen du redigerte.")
	}
	if version.Value != r.Version {
		p := c.Fail(409, "conflict", "Someone else changed this release. Reload it and apply your change again.", "Noen andre har endret denne utgivelsen. Last den på nytt og gjør endringen på nytt.")
		p.Fields["version"] = c.Say("The release changed after you opened it.", "Utgivelsen ble endret etter at du åpnet den.")
		return nil, p
	}
	return r, nil
}

func (s *Server) updateRelease(c *Ctx) (any, error) {
	var in releaseInput
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	r, err := writableRelease(c, in.Version)
	if err != nil {
		return nil, err
	}
	if in.ProjectID.Set {
		return nil, c.Invalid("projectId", "A release cannot move to another project.", "En utgivelse kan ikke flyttes til et annet prosjekt.")
	}
	if bad := checkRelease(c, in, r, false); len(bad) > 0 {
		return nil, invalid(c, bad)
	}
	if _, err = c.DB.Exec(`UPDATE releases SET name=?,target_date=?,notes=?,version=version+1 WHERE id=?`, r.Name, r.TargetDate, r.Notes, r.ID); err != nil {
		return nil, err
	}
	if err = c.Audit("update", "release", r.ID, "Updated release "+r.Name, request(c)); err != nil {
		return nil, err
	}
	if r, err = releaseByID(c.DB, r.ID); err != nil {
		return nil, err
	}
	return releaseDetail(c.DB, r)
}

// openInRelease lists the open issues of a release, oldest first.
func openInRelease(db DB, id int64) (ids []int64, names []string, err error) {
	rows, err := db.Query(`SELECT i.id,p.key||'-'||i.number||' '||i.title FROM issues i JOIN projects p ON p.id=i.project
 LEFT JOIN workflow_statuses w ON w.project=i.project AND w.key=i.status WHERE i.release=? AND i.deleted_at='' AND COALESCE(w.category,'todo')<>'done' ORDER BY i.id`, id)
	if err != nil {
		return nil, nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var n int64
		var name string
		if err = rows.Scan(&n, &name); err != nil {
			return nil, nil, err
		}
		ids, names = append(ids, n), append(names, name)
	}
	return ids, names, rows.Err()
}

// markReleased is POST /api/releases/{id}/release { version, moveOpenTo }. Open issues must go
// somewhere: moveOpenTo is another planned release of the project, or 0 for no release.
func (s *Server) markReleased(c *Ctx) (any, error) {
	var in struct {
		Version    Opt[int]   `json:"version"`
		MoveOpenTo Opt[int64] `json:"moveOpenTo"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	r, err := writableRelease(c, in.Version)
	if err != nil {
		return nil, err
	}
	open, names, err := openInRelease(c.DB, r.ID)
	if err != nil {
		return nil, err
	}
	if len(open) > 0 {
		if !in.MoveOpenTo.Set || in.MoveOpenTo.Null {
			p := c.Fail(409, "openIssues",
				fmt.Sprintf("%d open issue(s) are in this release. Choose where they go.", len(open)),
				fmt.Sprintf("%d åpne sak(er) ligger i denne utgivelsen. Velg hvor de skal.", len(open)))
			p.Current = map[string]any{"openIssues": names[:min(len(names), 20)]}
			return nil, p
		}
		to := sql.NullInt64{Int64: in.MoveOpenTo.Value, Valid: in.MoveOpenTo.Value != 0}
		if to.Valid {
			var ok int
			_ = c.DB.QueryRow(`SELECT count(*) FROM releases WHERE id=? AND project=? AND state='planned' AND id<>?`, to.Int64, r.ProjectID, r.ID).Scan(&ok)
			if ok == 0 {
				return nil, c.Invalid("moveOpenTo", "Choose another planned release of this project.", "Velg en annen planlagt utgivelse i dette prosjektet.")
			}
		}
		for _, id := range open {
			before, e := loadIssue(c.DB, id)
			if e != nil {
				return nil, e
			}
			rec := *before
			rec.Release = to
			if e = writeIssueFields(c.DB, c, before, &rec, "changed"); e != nil {
				return nil, e
			}
		}
	}
	if _, err = c.DB.Exec(`UPDATE releases SET state='released',released_at=?,version=version+1 WHERE id=?`, stamp(c.Now()), r.ID); err != nil {
		return nil, err
	}
	if err = c.Audit("release", "release", r.ID, fmt.Sprintf("Released %s and moved %d open issue(s)", r.Name, len(open)), request(c)); err != nil {
		return nil, err
	}
	if r, err = releaseByID(c.DB, r.ID); err != nil {
		return nil, err
	}
	return releaseDetail(c.DB, r)
}

// notesDraft is GET /api/releases/{id}/notes-draft: Markdown of the finished issues by type, in the
// caller's language. Duplicates and declined requests are not news, so they are left out.
func (s *Server) notesDraft(c *Ctx) (any, error) {
	r, err := visibleRelease(c)
	if err != nil {
		return nil, err
	}
	rows, err := c.DB.Query(`SELECT i.type,p.key||'-'||i.number,i.title FROM issues i JOIN projects p ON p.id=i.project
 JOIN workflow_statuses w ON w.project=i.project AND w.key=i.status
 WHERE i.release=? AND i.deleted_at='' AND w.category='done' AND i.resolution NOT IN ('duplicate','declined') ORDER BY i.id LIMIT ?`, r.ID, maxReleaseIssues)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	lines := map[string][]string{}
	for rows.Next() {
		var typ, key, title string
		if err = rows.Scan(&typ, &key, &title); err != nil {
			return nil, err
		}
		lines[typ] = append(lines[typ], "- "+plainMarkdown(title)+" ("+key+")")
	}
	if err = rows.Err(); err != nil {
		return nil, err
	}
	var parts []string
	for _, group := range []struct{ typ, en, nb string }{{"epic", "Highlights", "Høydepunkter"}, {"story", "New", "Nytt"}, {"bug", "Fixed", "Rettet"}, {"task", "Other changes", "Andre endringer"}} {
		if l := lines[group.typ]; len(l) > 0 {
			parts = append(parts, "## "+c.Say(group.en, group.nb)+"\n\n"+strings.Join(l, "\n"))
		}
	}
	return map[string]any{"markdown": strings.Join(parts, "\n\n")}, nil
}

// plainMarkdown keeps the signs of a title from being read as Markdown.
func plainMarkdown(s string) string {
	return strings.NewReplacer(`\`, `\\`, "*", `\*`, "_", `\_`, "`", "\\`", "[", `\[`, "]", `\]`, "<", `\<`, "#", `\#`).Replace(s)
}
