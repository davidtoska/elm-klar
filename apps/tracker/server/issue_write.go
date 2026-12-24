package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"sort"
	"strconv"
	"strings"
	"unicode/utf8"
)

// Opt tells a missing JSON field from an explicit null.
type Opt[T any] struct {
	Set, Null bool
	Value     T
}

func (o *Opt[T]) UnmarshalJSON(b []byte) error {
	o.Set = true
	if string(b) == "null" {
		o.Null = true
		return nil
	}
	return json.Unmarshal(b, &o.Value)
}

// issuePatch carries the fields of a create or an update. Only the fields present change.
type issuePatch struct {
	Project     Opt[int64]    `json:"projectId"`
	Type        Opt[string]   `json:"type"`
	Title       Opt[string]   `json:"title"`
	Description Opt[string]   `json:"description"`
	Status      Opt[string]   `json:"status"`
	Priority    Opt[string]   `json:"priority"`
	Estimate    Opt[int]      `json:"estimate"`
	Assignee    Opt[int64]    `json:"assigneeId"`
	Sprint      Opt[int64]    `json:"sprintId"`
	Parent      Opt[int64]    `json:"parentId"`
	Release     Opt[int64]    `json:"releaseId"`
	Labels      Opt[[]string] `json:"labels"`
	StartDate   Opt[string]   `json:"startDate"`
	DueDate     Opt[string]   `json:"dueDate"`
	Version     Opt[int]      `json:"version"`
	Override    bool          `json:"override"`
	Reason      string        `json:"reason"`
}

// touchesMoreThanText reports whether the patch sets anything besides title, description and version.
func (p issuePatch) touchesMoreThanText() bool {
	return p.Project.Set || p.Type.Set || p.Status.Set || p.Priority.Set || p.Estimate.Set || p.Assignee.Set ||
		p.Sprint.Set || p.Parent.Set || p.Release.Set || p.Labels.Set || p.StartDate.Set || p.DueDate.Set
}

type issueRec struct {
	ID, Project             int64
	Number                  int
	Type, Title, Desc       string
	Status                  string
	Priority, Estimate      int
	Assignee, Sprint, Par   sql.NullInt64
	Release                 sql.NullInt64
	Reporter                int64
	Start, Due              string
	Version                 int
	Created, Updated        string
	Labels                  []string
	Resolution              string
	StartedAt, ClosedAt     string
	statusCategory, project string
}

func loadIssue(db DB, id int64) (*issueRec, error) {
	var r issueRec
	err := db.QueryRow(`SELECT i.id,i.project,p.key,i.number,i.type,i.title,i.description,i.status,i.priority,i.estimate,i.assignee,i.sprint,i.parent,i.release,i.reporter,i.start_date,i.due_date,i.version,i.created_at,i.updated_at,i.resolution,i.started_at,i.closed_at FROM issues i JOIN projects p ON p.id=i.project WHERE i.id=?`, id).
		Scan(&r.ID, &r.Project, &r.project, &r.Number, &r.Type, &r.Title, &r.Desc, &r.Status, &r.Priority, &r.Estimate, &r.Assignee, &r.Sprint, &r.Par, &r.Release, &r.Reporter, &r.Start, &r.Due, &r.Version, &r.Created, &r.Updated, &r.Resolution, &r.StartedAt, &r.ClosedAt)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, errMissing
	}
	if err != nil {
		return nil, err
	}
	rows, err := db.Query(`SELECT l.name FROM issue_labels il JOIN labels l ON l.id=il.label WHERE il.issue=? ORDER BY l.name`, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var n string
		if err = rows.Scan(&n); err != nil {
			return nil, err
		}
		r.Labels = append(r.Labels, n)
	}
	return &r, rows.Err()
}

func (r *issueRec) key() string { return fmt.Sprintf("%s-%d", r.project, r.Number) }

func oneOf(v string, allowed []string) bool {
	for _, a := range allowed {
		if a == v {
			return true
		}
	}
	return false
}

// applyPatch validates a patch against the domain rules and applies it to rec.
// It returns a message per field name; nothing is written.
func applyPatch(c *Ctx, rec *issueRec, p issuePatch, creating bool) map[string]string {
	db := c.DB
	bad := map[string]string{}
	if p.Project.Set && !creating && p.Project.Value != rec.Project {
		bad["projectId"] = c.Say("An issue cannot move to another project.", "En sak kan ikke flyttes til et annet prosjekt.")
	}
	if p.Type.Set {
		if !oneOf(p.Type.Value, issueTypes) {
			bad["type"] = c.Say("Choose epic, story, task or bug.", "Velg epic, story, task eller bug.")
		} else {
			rec.Type = p.Type.Value
		}
	}
	if p.Title.Set {
		t := strings.TrimSpace(p.Title.Value)
		switch {
		case t == "":
			bad["title"] = c.Say("Enter a title.", "Skriv inn en tittel.")
		case utf8.RuneCountInString(t) > 200:
			bad["title"] = c.Say("Use at most 200 characters.", "Bruk høyst 200 tegn.")
		default:
			rec.Title = t
		}
	} else if creating {
		bad["title"] = c.Say("Enter a title.", "Skriv inn en tittel.")
	}
	if p.Description.Set {
		if utf8.RuneCountInString(p.Description.Value) > 20000 {
			bad["description"] = c.Say("Use at most 20 000 characters.", "Bruk høyst 20 000 tegn.")
		} else {
			rec.Desc = p.Description.Value
		}
	}
	if p.Status.Set {
		if _, ok := statusCategory(db, rec.Project, p.Status.Value); !ok {
			bad["status"] = c.Say("That status is not in the project's workflow.", "Den statusen finnes ikke i prosjektets arbeidsflyt.")
		} else {
			rec.Status = p.Status.Value
		}
	}
	if p.Priority.Set {
		if v := priorityValue(p.Priority.Value); v == 0 {
			bad["priority"] = c.Say("Choose low, medium, high or urgent.", "Velg low, medium, high eller urgent.")
		} else {
			rec.Priority = v
		}
	}
	if p.Estimate.Set {
		if p.Estimate.Null || p.Estimate.Value < 0 || p.Estimate.Value > 100 {
			bad["estimate"] = c.Say("Enter whole points from 0 to 100.", "Skriv inn hele poeng fra 0 til 100.")
		} else {
			rec.Estimate = p.Estimate.Value
		}
	}
	if p.Assignee.Set {
		if p.Assignee.Null {
			rec.Assignee = sql.NullInt64{}
		} else {
			var n int
			_ = db.QueryRow(`SELECT count(*) FROM users WHERE id=? AND active=1`, p.Assignee.Value).Scan(&n)
			if n == 0 {
				bad["assigneeId"] = c.Say("That person does not exist.", "Den personen finnes ikke.")
			} else {
				rec.Assignee = sql.NullInt64{Int64: p.Assignee.Value, Valid: true}
			}
		}
	}
	if p.Sprint.Set {
		if p.Sprint.Null {
			rec.Sprint = sql.NullInt64{}
		} else {
			var project int64
			var state string
			err := db.QueryRow(`SELECT project,state FROM sprints WHERE id=?`, p.Sprint.Value).Scan(&project, &state)
			switch {
			case err != nil:
				bad["sprintId"] = c.Say("That sprint does not exist.", "Den sprinten finnes ikke.")
			case project != rec.Project:
				bad["sprintId"] = c.Say("That sprint belongs to another project.", "Den sprinten hører til et annet prosjekt.")
			case state == "closed" && !(rec.Sprint.Valid && rec.Sprint.Int64 == p.Sprint.Value):
				bad["sprintId"] = c.Say("A closed sprint cannot take issues.", "En avsluttet sprint kan ikke ta imot saker.")
			default:
				rec.Sprint = sql.NullInt64{Int64: p.Sprint.Value, Valid: true}
			}
		}
	}
	if p.Parent.Set {
		if p.Parent.Null {
			rec.Par = sql.NullInt64{}
		} else {
			var project int64
			var typ string
			err := db.QueryRow(`SELECT project,type FROM issues WHERE id=?`, p.Parent.Value).Scan(&project, &typ)
			switch {
			case err != nil:
				bad["parentId"] = c.Say("That epic does not exist.", "Den epicen finnes ikke.")
			case p.Parent.Value == rec.ID:
				bad["parentId"] = c.Say("An issue cannot be its own parent.", "En sak kan ikke være sin egen overordnede.")
			case project != rec.Project:
				bad["parentId"] = c.Say("The epic belongs to another project.", "Epicen hører til et annet prosjekt.")
			case typ != "epic":
				bad["parentId"] = c.Say("The parent must be an epic.", "Den overordnede må være en epic.")
			default:
				rec.Par = sql.NullInt64{Int64: p.Parent.Value, Valid: true}
			}
		}
	}
	if p.Release.Set {
		if p.Release.Null {
			rec.Release = sql.NullInt64{}
		} else {
			var project int64
			var state string
			err := db.QueryRow(`SELECT project,state FROM releases WHERE id=?`, p.Release.Value).Scan(&project, &state)
			switch {
			case err != nil:
				bad["releaseId"] = c.Say("That release does not exist.", "Den utgivelsen finnes ikke.")
			case project != rec.Project:
				bad["releaseId"] = c.Say("That release belongs to another project.", "Den utgivelsen hører til et annet prosjekt.")
			case state != "planned" && !(rec.Release.Valid && rec.Release.Int64 == p.Release.Value):
				bad["releaseId"] = c.Say("That release is out. It cannot take issues.", "Den utgivelsen er ute. Den kan ikke ta imot saker.")
			default:
				rec.Release = sql.NullInt64{Int64: p.Release.Value, Valid: true}
			}
		}
	}
	if rec.Type == "epic" && rec.Par.Valid {
		bad["parentId"] = c.Say("An epic cannot have a parent.", "En epic kan ikke ha en overordnet.")
	}
	if p.StartDate.Set {
		if p.StartDate.Value != "" {
			if _, ok := parseDate(p.StartDate.Value); !ok {
				bad["startDate"] = c.Say("Use the form 2026-03-31.", "Bruk formen 2026-03-31.")
			}
		}
		rec.Start = p.StartDate.Value
	}
	if p.DueDate.Set {
		if p.DueDate.Value != "" {
			if _, ok := parseDate(p.DueDate.Value); !ok {
				bad["dueDate"] = c.Say("Use the form 2026-03-31.", "Bruk formen 2026-03-31.")
			}
		}
		rec.Due = p.DueDate.Value
	}
	if _, bs := bad["startDate"]; !bs {
		if _, bd := bad["dueDate"]; !bd && rec.Start != "" && rec.Due != "" && rec.Due < rec.Start {
			bad["dueDate"] = c.Say("The due date is before the start date.", "Fristen er før startdatoen.")
		}
	}
	if p.Labels.Set {
		names := []string{}
		seen := map[string]bool{}
		if !p.Labels.Null {
			for _, n := range p.Labels.Value {
				n = strings.TrimSpace(n)
				if n == "" || seen[n] {
					continue
				}
				var cnt int
				_ = db.QueryRow(`SELECT count(*) FROM labels WHERE project=? AND name=?`, rec.Project, n).Scan(&cnt)
				if cnt == 0 {
					bad["labels"] = c.Say("The label \"", "Etiketten «") + n + c.Say("\" does not exist in this project.", "» finnes ikke i dette prosjektet.")
					break
				}
				seen[n] = true
				names = append(names, n)
			}
		}
		sort.Strings(names)
		rec.Labels = names
	}
	if creating && rec.Status == "" {
		_ = db.QueryRow(`SELECT key FROM workflow_statuses WHERE project=? ORDER BY position LIMIT 1`, rec.Project).Scan(&rec.Status)
	}
	if _, has := bad["status"]; !has && rec.Type == "epic" {
		if cat, _ := statusCategory(db, rec.Project, rec.Status); cat == "done" && !creating {
			var open int
			_ = db.QueryRow(`SELECT count(*) FROM issues c JOIN workflow_statuses w ON w.project=c.project AND w.key=c.status WHERE c.parent=? AND c.deleted_at='' AND w.category<>'done'`, rec.ID).Scan(&open)
			if open > 0 {
				bad["status"] = fmt.Sprintf(c.Say("%d issue(s) in this epic are still open.", "%d sak(er) i denne epicen er fortsatt åpne."), open)
			}
		}
	}
	if p.Type.Set && !creating && p.Type.Value != "epic" {
		var children int
		_ = db.QueryRow(`SELECT count(*) FROM issues WHERE parent=? AND deleted_at=''`, rec.ID).Scan(&children)
		if children > 0 {
			bad["type"] = c.Say("An epic with children cannot change type.", "En epic med underordnede saker kan ikke bytte type.")
		}
	}
	return bad
}

// ---- writing -----------------------------------------------------------------------------

func writeLabels(db DB, rec *issueRec) error {
	if _, err := db.Exec(`DELETE FROM issue_labels WHERE issue=?`, rec.ID); err != nil {
		return err
	}
	for _, n := range rec.Labels {
		if _, err := db.Exec(`INSERT INTO issue_labels(issue,label) SELECT ?,id FROM labels WHERE project=? AND name=?`, rec.ID, rec.Project, n); err != nil {
			return err
		}
	}
	return nil
}

func label(db DB, query string, id sql.NullInt64) string {
	if !id.Valid {
		return ""
	}
	var s string
	_ = db.QueryRow(query, id.Int64).Scan(&s)
	return s
}

// changes lists the field-level differences that go into the activity history.
func changes(db DB, before, after *issueRec) [][3]string {
	var out [][3]string
	add := func(field, a, b string) {
		if a != b {
			out = append(out, [3]string{field, a, b})
		}
	}
	add("type", before.Type, after.Type)
	add("title", before.Title, after.Title)
	if before.Desc != after.Desc {
		out = append(out, [3]string{"description", before.Desc, after.Desc})
	}
	add("status", before.Status, after.Status)
	add("priority", priorityNames[before.Priority], priorityNames[after.Priority])
	add("estimate", strconv.Itoa(before.Estimate), strconv.Itoa(after.Estimate))
	add("assignee", label(db, `SELECT name FROM users WHERE id=?`, before.Assignee), label(db, `SELECT name FROM users WHERE id=?`, after.Assignee))
	add("sprint", label(db, `SELECT name FROM sprints WHERE id=?`, before.Sprint), label(db, `SELECT name FROM sprints WHERE id=?`, after.Sprint))
	add("parent", label(db, `SELECT p.key||'-'||i.number FROM issues i JOIN projects p ON p.id=i.project WHERE i.id=?`, before.Par), label(db, `SELECT p.key||'-'||i.number FROM issues i JOIN projects p ON p.id=i.project WHERE i.id=?`, after.Par))
	add("release", label(db, `SELECT name FROM releases WHERE id=?`, before.Release), label(db, `SELECT name FROM releases WHERE id=?`, after.Release))
	add("startDate", before.Start, after.Start)
	add("dueDate", before.Due, after.Due)
	add("labels", strings.Join(before.Labels, ", "), strings.Join(after.Labels, ", "))
	return out
}

// writeIssueFields is the one writer of an issue's fields (plan section 3, "One writer"). PATCH, PUT,
// bulk edit, undo and the closing of a sprint all call it. It bumps the version by one, keeps the
// derived columns (started_at, closed_at, resolution) in step with the status, and writes one
// activity row per changed field, each carrying the version it produced. kind is "changed", or
// "undone" for an undo. Version and updated_at never change without such a row.
func writeIssueFields(db DB, c *Ctx, before, rec *issueRec, kind string) error {
	stamp := stamp(c.Now())
	list := changes(db, before, rec)
	if len(list) == 0 {
		return nil
	}
	reopened := false
	if before.Status != rec.Status {
		catBefore, _ := statusCategory(db, rec.Project, before.Status)
		catAfter, _ := statusCategory(db, rec.Project, rec.Status)
		switch {
		case catAfter == "done" && catBefore != "done":
			rec.ClosedAt = stamp
			var res string
			_ = db.QueryRow(`SELECT resolution FROM workflow_statuses WHERE project=? AND key=?`, rec.Project, rec.Status).Scan(&res)
			if res == "" {
				res = "done"
			}
			rec.Resolution = res
		case catBefore == "done" && catAfter != "done":
			rec.ClosedAt, rec.Resolution = "", ""
			reopened = true
		}
		if catAfter == "doing" && rec.StartedAt == "" {
			rec.StartedAt = stamp
		}
	}
	rec.Version = before.Version + 1
	rec.Updated = stamp
	_, err := db.Exec(`UPDATE issues SET type=?,title=?,description=?,status=?,priority=?,has_estimate=CASE WHEN estimate<>? THEN ?>0 ELSE has_estimate END,estimate=?,assignee=?,sprint=?,parent=?,release=?,start_date=?,due_date=?,resolution=?,started_at=?,closed_at=?,version=?,updated_at=? WHERE id=?`,
		rec.Type, rec.Title, rec.Desc, rec.Status, rec.Priority, rec.Estimate, rec.Estimate, rec.Estimate, nullInt(rec.Assignee), nullInt(rec.Sprint), nullInt(rec.Par), nullInt(rec.Release), rec.Start, rec.Due, rec.Resolution, rec.StartedAt, rec.ClosedAt, rec.Version, stamp, rec.ID)
	if err != nil {
		return err
	}
	if err = writeLabels(db, rec); err != nil {
		return err
	}
	if err = syncSprintMembership(db, c, rec.ID, before.Sprint, rec.Sprint); err != nil {
		return err
	}
	for _, ch := range list {
		if _, err = db.Exec(`INSERT INTO activity(issue,actor,kind,field,old_value,new_value,at,version_after) VALUES(?,?,?,?,?,?,?,?)`, rec.ID, c.User.ID, kind, ch[0], ch[1], ch[2], stamp, rec.Version); err != nil {
			return err
		}
	}
	if reopened {
		if _, err = db.Exec(`INSERT INTO activity(issue,actor,kind,field,old_value,new_value,at,version_after) VALUES(?,?,'reopened','',?,?,?,?)`, rec.ID, c.User.ID, before.Status, rec.Status, stamp, rec.Version); err != nil {
			return err
		}
	}
	return notifyAfterWrite(db, c, before, rec)
}

// finishIssueRank gives a new issue its rank (the rank helper of the plan: rank never bumps the version).
func finishIssueRank(db DB, id int64) error {
	_, err := db.Exec(`UPDATE issues SET rank=id*1024 WHERE id=?`, id)
	return err
}

func (s *Server) createIssue(c *Ctx) (any, error) {
	var p issuePatch
	if err := c.Decode(&p); err != nil {
		return nil, err
	}
	if p.Version.Set {
		return nil, c.Invalid("version", "A new issue has no version.", "En ny sak har ingen versjon.")
	}
	if c.User.Role == roleGuest && (p.Status.Set || p.Priority.Set || p.Estimate.Set || p.Assignee.Set || p.Sprint.Set || p.Parent.Set || p.Release.Set || p.Labels.Set || p.StartDate.Set || p.DueDate.Set) {
		// A customer writes a request: project, type, title and description. Planning is the team's.
		return nil, c.Require("issue.edit")
	}
	if !p.Project.Set || p.Project.Null {
		return nil, c.Invalid("projectId", "Choose a project.", "Velg et prosjekt.")
	}
	if err := requireWritable(c, p.Project.Value); err != nil {
		return nil, err
	}
	var n int
	var key string
	// A project the caller cannot see (a private one, or any but a guest's own) answers like a missing one.
	vis, visArgs := visibleProjects(c, "p")
	err := c.DB.QueryRow(`SELECT next_number,key FROM projects p WHERE p.id=? AND p.archived=0 AND `+vis, append([]any{p.Project.Value}, visArgs...)...).Scan(&n, &key)
	if err != nil {
		return nil, c.Invalid("projectId", "That project does not exist or is archived.", "Prosjektet finnes ikke eller er arkivert.")
	}
	rec := &issueRec{Project: p.Project.Value, Number: n, Type: "task", Priority: 2, Reporter: c.User.ID, project: key}
	if bad := applyPatch(c, rec, p, true); len(bad) > 0 {
		return nil, invalid(c, bad)
	}
	stamp := stamp(c.Now())
	res, err := c.DB.Exec(`INSERT INTO issues(project,number,type,title,description,status,priority,estimate,assignee,reporter,sprint,parent,release,start_date,due_date,version,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,1,?,?)`,
		rec.Project, n, rec.Type, rec.Title, rec.Desc, rec.Status, rec.Priority, rec.Estimate, nullInt(rec.Assignee), rec.Reporter, nullInt(rec.Sprint), nullInt(rec.Par), nullInt(rec.Release), rec.Start, rec.Due, stamp, stamp)
	if err != nil {
		return nil, err
	}
	rec.ID, _ = res.LastInsertId()
	if err = finishIssue(c.DB, rec.ID, c.User.Role == roleGuest); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`UPDATE projects SET next_number=next_number+1 WHERE id=?`, rec.Project); err != nil {
		return nil, err
	}
	if err = writeLabels(c.DB, rec); err != nil {
		return nil, err
	}
	if err = syncSprintMembership(c.DB, c, rec.ID, sql.NullInt64{}, rec.Sprint); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`INSERT INTO activity(issue,actor,kind,field,old_value,new_value,at) VALUES(?,?,'created','','',?,?)`, rec.ID, c.User.ID, rec.Title, stamp); err != nil {
		return nil, err
	}
	if err := c.Audit("create", "issue", rec.ID, fmt.Sprintf("Created %s-%d %s", key, n, rec.Title), request(c)); err != nil {
		return nil, err
	}
	d, err := issueDetail(c.DB, rec.ID)
	c.Status = http.StatusCreated
	return d, err
}

func conflict(c *Ctx, id int64, fields []string) error {
	cur, err := visibleDetail(c, id)
	if err != nil {
		cur = nil
	}
	p := c.Fail(409, "conflict", "Someone else changed this issue. Review the current version and apply your change again.", "Noen andre har endret denne saken. Se gjennom den nåværende versjonen og gjør endringen på nytt.")
	p.Fields["version"] = c.Say("The issue changed after you opened it.", "Saken ble endret etter at du åpnet den.")
	p.Current = cur
	return withChangedFields(c, p, fields)
}

func (s *Server) updateIssue(c *Ctx) (any, error) {
	if err := requireAny(c, "issue.edit", "issue.editOwn"); err != nil {
		return nil, err
	}
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var p issuePatch
	if err = c.Decode(&p); err != nil {
		return nil, err
	}
	before, err := loadIssue(c.DB, id)
	if err != nil {
		return nil, err
	}
	if !c.User.Can("issue.edit") {
		// issue.editOwn: the reporter may change the title and the description, nothing else.
		if before.Reporter != c.User.ID || p.touchesMoreThanText() {
			return nil, c.Require("issue.edit")
		}
	}
	if !p.Version.Set || p.Version.Null {
		return nil, c.Invalid("version", "Send the version you edited.", "Send versjonen du redigerte.")
	}
	if p.Version.Value != before.Version {
		return nil, conflict(c, id, nil)
	}
	rec := *before
	rec.Labels = append([]string{}, before.Labels...)
	if bad := applyPatch(c, &rec, p, false); len(bad) > 0 {
		return nil, invalid(c, bad)
	}
	if err = checkTransition(c, before.Project, before.Status, rec.Status); err != nil {
		return nil, err
	}
	overridden, err := checkWip(c, &rec, before.Status, rec.Status, p.Override, p.Reason)
	if err != nil {
		return nil, err
	}
	diff := changes(c.DB, before, &rec)
	if err = writeIssueFields(c.DB, c, before, &rec, "changed"); err != nil {
		return nil, err
	}
	if overridden {
		if err = auditOverride(c, &rec, rec.Status, p.Reason); err != nil {
			return nil, err
		}
	}
	if err := c.Audit("update", "issue", id, "Updated "+rec.key(), changeDetail(c, diff)); err != nil {
		return nil, err
	}
	d, err := issueDetail(c.DB, id)
	return d, err
}

// ---- the only other statements that update issue columns ---------------------------------

// Everything that updates an issue after the seed goes through writeIssueFields; the statements below
// are the derived-column backfills, the rank helper and the seed's own touch-ups, kept here so that
// `grep -n "UPDATE issues SET" server/*.go` finds issue updates in this file only.

const derivedIssueColumns = `UPDATE issues SET rank=id*1024 WHERE rank=0;
UPDATE issues SET has_estimate=1 WHERE estimate>0 AND has_estimate=0;
UPDATE issues SET triaged_at=created_at WHERE triaged_at='';
UPDATE issues SET resolution='done', closed_at=updated_at WHERE closed_at='' AND EXISTS(SELECT 1 FROM workflow_statuses w WHERE w.project=issues.project AND w.key=issues.status AND w.category='done');
UPDATE issues SET comment_count=(SELECT count(*) FROM comments WHERE comments.issue=issues.id) WHERE comment_count<>(SELECT count(*) FROM comments WHERE comments.issue=issues.id);
`

// seedPlannedRelease puts the running sprint in the project's next planned release.
const seedPlannedRelease = `UPDATE issues SET release=(SELECT r.id FROM releases r WHERE r.project=issues.project AND r.state='planned' ORDER BY r.target_date LIMIT 1)
 WHERE type<>'epic' AND sprint IN (SELECT id FROM sprints WHERE state='active')`

const seedReleaseLinks = `UPDATE issues SET release=(SELECT r.id FROM releases r WHERE r.project=issues.project AND r.target_date>=substr(issues.closed_at,1,10) ORDER BY r.target_date LIMIT 1) WHERE closed_at<>'' AND type<>'epic' AND id%2=0`

const seedCommentCounts = `UPDATE issues SET comment_count=(SELECT count(*) FROM comments WHERE comments.issue=issues.id)`

const seedMarkDuplicate = `UPDATE issues SET resolution='duplicate' WHERE id=?`

// finishIssue gives a new issue its rank, estimate flag and triage stamp. Created by a member,
// lead or admin, it is triaged at creation (the guest rule arrives with S13).
func finishIssue(db DB, id int64, untriaged bool) error {
	_, err := db.Exec(`UPDATE issues SET rank=id*1024, has_estimate=(estimate>0), triaged_at=CASE WHEN ? THEN '' ELSE created_at END WHERE id=?`, untriaged, id)
	return err
}
