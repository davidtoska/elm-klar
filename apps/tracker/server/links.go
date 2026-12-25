package main

import (
	"database/sql"
	"strings"
)

// ---- relations --------------------------------------------------------------------------------

type LinkInfo struct {
	ID       int64  `json:"id"`
	Kind     string `json:"kind"`     // blocks, duplicates, relates
	Outgoing bool   `json:"outgoing"` // this issue is the source
	Hidden   bool   `json:"hidden"`   // the other end is outside the caller's scope
	OtherID  int64  `json:"otherId"`  // 0 when hidden
	Key      string `json:"otherKey"` // "" when hidden
	Title    string `json:"otherTitle"`
	Status   string `json:"otherStatus"`
	Done     bool   `json:"otherDone"`
}

// fillLinks adds the links of an issue; an end the caller may not see is only counted.
func fillLinks(c *Ctx, d *IssueDetail) error {
	d.Links = []LinkInfo{}
	rows, err := c.DB.Query(`SELECT l.id,l.kind,l.source=?1,o.id,p.key||'-'||o.number,o.title,o.status,w.category='done'
FROM issue_links l JOIN issues o ON o.id=CASE WHEN l.source=?1 THEN l.target ELSE l.source END
JOIN projects p ON p.id=o.project JOIN workflow_statuses w ON w.project=o.project AND w.key=o.status
WHERE (l.source=?1 OR l.target=?1) AND o.deleted_at='' ORDER BY l.kind,l.id`, d.ID)
	if err != nil {
		return err
	}
	var all []LinkInfo
	for rows.Next() {
		var l LinkInfo
		if err = rows.Scan(&l.ID, &l.Kind, &l.Outgoing, &l.OtherID, &l.Key, &l.Title, &l.Status, &l.Done); err != nil {
			rows.Close()
			return err
		}
		all = append(all, l)
	}
	rows.Close()
	for _, l := range all {
		if requireIssueVisible(c, l.OtherID) != nil {
			l = LinkInfo{ID: l.ID, Kind: l.Kind, Outgoing: l.Outgoing, Hidden: true}
		}
		d.Links = append(d.Links, l)
	}
	return nil
}

// resolveIssue finds an issue by id or key that the caller may see.
func resolveIssue(c *Ctx, ref string) (int64, error) {
	ref = strings.ToUpper(strings.TrimSpace(ref))
	var id int64
	dash := strings.LastIndex(ref, "-")
	var err error
	if dash > 0 {
		err = c.DB.QueryRow(`SELECT i.id FROM issues i JOIN projects p ON p.id=i.project WHERE p.key=? AND i.number=? AND i.deleted_at=''`, ref[:dash], ref[dash+1:]).Scan(&id)
	} else {
		err = c.DB.QueryRow(`SELECT id FROM issues WHERE id=? AND deleted_at=''`, ref).Scan(&id)
	}
	if err != nil || requireIssueVisible(c, id) != nil {
		return 0, c.Invalid("target", "No such issue.", "Fant ikke saken.")
	}
	return id, nil
}

// blocksPath finds a path of blocks links from one issue to another (depth first, 500 nodes).
func blocksPath(db DB, from, to int64) ([]int64, error) {
	visited := map[int64]bool{}
	var walk func(n int64, path []int64) ([]int64, error)
	walk = func(n int64, path []int64) ([]int64, error) {
		if n == to {
			return append(path, n), nil
		}
		if visited[n] || len(visited) >= 500 {
			return nil, nil
		}
		visited[n] = true
		rows, err := db.Query(`SELECT target FROM issue_links WHERE source=? AND kind='blocks'`, n)
		if err != nil {
			return nil, err
		}
		var next []int64
		for rows.Next() {
			var t int64
			if err = rows.Scan(&t); err != nil {
				rows.Close()
				return nil, err
			}
			next = append(next, t)
		}
		rows.Close()
		for _, t := range next {
			if p, err := walk(t, append(path, n)); p != nil || err != nil {
				return p, err
			}
		}
		return nil, nil
	}
	return walk(from, nil)
}

func keyOf(db DB, id int64) string {
	var k string
	_ = db.QueryRow(`SELECT p.key||'-'||i.number FROM issues i JOIN projects p ON p.id=i.project WHERE i.id=?`, id).Scan(&k)
	return k
}

func (s *Server) addLink(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	if err = requireIssueVisible(c, id); err != nil {
		return nil, err
	}
	var in struct {
		Kind   string `json:"kind"`
		Target string `json:"target"`
	}
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	if err = requireIssueWritable(c, id); err != nil {
		return nil, err
	}
	source, kind := id, in.Kind
	target, err := resolveIssue(c, in.Target)
	if err != nil {
		return nil, err
	}
	switch kind {
	case "blockedBy": // the other issue blocks this one
		source, target, kind = target, id, "blocks"
	case "blocks", "duplicates", "relates":
	default:
		return nil, c.Invalid("kind", "Use blocks, blockedBy, duplicates or relates.", "Bruk blocks, blockedBy, duplicates eller relates.")
	}
	if source == target {
		return nil, c.Invalid("target", "An issue cannot link to itself.", "En sak kan ikke lenke til seg selv.")
	}
	var n int
	_ = c.DB.QueryRow(`SELECT count(*) FROM issue_links WHERE kind=? AND ((source=? AND target=?) OR (?='relates' AND source=? AND target=?))`, kind, source, target, kind, target, source).Scan(&n)
	if n > 0 {
		return nil, c.Invalid("target", "These issues already have that link.", "Sakene har allerede den lenken.")
	}
	if kind == "blocks" {
		path, err := blocksPath(c.DB, target, source)
		if err != nil {
			return nil, err
		}
		if path != nil {
			var names []string
			for _, p := range append(path, target) {
				names = append(names, keyOf(c.DB, p))
			}
			return nil, c.Invalid("target", "That would make a cycle: "+strings.Join(names, " blocks "), "Det ville gitt en sirkel: "+strings.Join(names, " blokkerer "))
		}
	}
	res, err := c.DB.Exec(`INSERT INTO issue_links(source,target,kind,created_by,created_at) VALUES(?,?,?,?,?)`, source, target, kind, c.User.ID, stamp(c.Now()))
	if err != nil {
		return nil, err
	}
	lid, _ := res.LastInsertId()
	if kind == "duplicates" {
		if err = closeAs(c, source, "duplicate"); err != nil {
			return nil, err
		}
		if _, err = c.DB.Exec(`INSERT OR IGNORE INTO watchers(issue,user) SELECT ?,user FROM watchers WHERE issue=?`, target, source); err != nil {
			return nil, err
		}
	}
	if err = c.Audit("create", "link", lid, "Linked "+keyOf(c.DB, source)+" "+kind+" "+keyOf(c.DB, target), request(c)); err != nil {
		return nil, err
	}
	c.Status = 201
	return visibleDetail(c, id)
}

// deleteLink removes a relation of the issue in the address, which may be either end of it. The
// answer is that issue: the page that asked takes it as its new content.
func (s *Server) deleteLink(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	lid, err := c.PathID("link")
	if err != nil {
		return nil, err
	}
	if err = requireIssueVisible(c, id); err != nil {
		return nil, err
	}
	var src, tgt int64
	var kind string
	if err = c.DB.QueryRow(`SELECT source,target,kind FROM issue_links WHERE id=? AND ? IN (source,target)`, lid, id).Scan(&src, &tgt, &kind); err != nil || requireIssueVisible(c, src) != nil {
		return nil, errMissing
	}
	if err = requireIssueWritable(c, id); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`DELETE FROM issue_links WHERE id=?`, lid); err != nil {
		return nil, err
	}
	if err = c.Audit("delete", "link", lid, "Removed the link "+keyOf(c.DB, src)+" "+kind+" "+keyOf(c.DB, tgt), request(c)); err != nil {
		return nil, err
	}
	return visibleDetail(c, id)
}

// closeAs is the system close: duplicate or wontfix. It skips the transition table, runs the
// open-children check and writes through writeIssueFields.
func closeAs(c *Ctx, id int64, resolution string) error {
	before, err := loadIssue(c.DB, id)
	if err != nil {
		return err
	}
	if before.Type == "epic" {
		var open int
		_ = c.DB.QueryRow(`SELECT count(*) FROM issues i JOIN workflow_statuses w ON w.project=i.project AND w.key=i.status WHERE i.parent=? AND i.deleted_at='' AND w.category<>'done'`, id).Scan(&open)
		if open > 0 {
			return c.Fail(409, "openChildren", "The epic has open child issues.", "Epiken har åpne underoppgaver.")
		}
	}
	var status string
	err = c.DB.QueryRow(`SELECT key FROM workflow_statuses WHERE project=? AND category='done' ORDER BY resolution='wontfix' DESC, position LIMIT 1`, before.Project).Scan(&status)
	if err != nil && err != sql.ErrNoRows {
		return err
	}
	rec := *before
	rec.Labels = append([]string{}, before.Labels...)
	if cat, _ := statusCategory(c.DB, before.Project, before.Status); cat != "done" {
		rec.Status = status
	}
	if err = writeIssueFields(c.DB, c, before, &rec, "changed"); err != nil {
		return err
	}
	if _, err = c.DB.Exec(`UPDATE issues SET resolution=? WHERE id=?`, resolution, id); err != nil {
		return err
	}
	_, err = c.DB.Exec(`INSERT INTO activity(issue,actor,kind,field,old_value,new_value,at) VALUES(?,?,'closedAs','resolution',?,?,?)`, id, c.User.ID, before.Resolution, resolution, stamp(c.Now()))
	return err
}

func (s *Server) triage(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	if err = requireIssueVisible(c, id); err != nil {
		return nil, err
	}
	var in struct {
		Action  string `json:"action"`
		Of      string `json:"of"`
		Comment string `json:"comment"`
	}
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	if err = requireIssueWritable(c, id); err != nil {
		return nil, err
	}
	var triaged string
	if err = c.DB.QueryRow(`SELECT triaged_at FROM issues WHERE id=?`, id).Scan(&triaged); err != nil {
		return nil, errMissing
	}
	if triaged != "" {
		return nil, c.Fail(409, "alreadyTriaged", "This issue is already triaged.", "Denne saken er allerede triagert.")
	}
	now := stamp(c.Now())
	switch in.Action {
	case "accept":
	case "duplicate":
		target, err := resolveIssue(c, in.Of)
		if err != nil {
			return nil, c.Invalid("of", "Name the issue it duplicates.", "Oppgi saken den dupliserer.")
		}
		if target == id {
			return nil, c.Invalid("of", "An issue cannot duplicate itself.", "En sak kan ikke duplisere seg selv.")
		}
		if _, err = c.DB.Exec(`INSERT OR IGNORE INTO issue_links(source,target,kind,created_by,created_at) VALUES(?,?,'duplicates',?,?)`, id, target, c.User.ID, now); err != nil {
			return nil, err
		}
		if err = closeAs(c, id, "duplicate"); err != nil {
			return nil, err
		}
		if _, err = c.DB.Exec(`INSERT OR IGNORE INTO watchers(issue,user) SELECT ?,user FROM watchers WHERE issue=?`, target, id); err != nil {
			return nil, err
		}
	case "decline":
		body, err := checkBody(c, in.Comment)
		if err != nil {
			return nil, c.Invalid("comment", "Say why you decline it.", "Si hvorfor du avviser den.")
		}
		if _, err = c.DB.Exec(`INSERT INTO comments(issue,author,body,created_at) VALUES(?,?,?,?)`, id, c.User.ID, body, now); err != nil {
			return nil, err
		}
		if _, err = c.DB.Exec(`UPDATE issues SET comment_count=comment_count+1 WHERE id=?`, id); err != nil {
			return nil, err
		}
		if err = closeAs(c, id, "wontfix"); err != nil {
			return nil, err
		}
	default:
		return nil, c.Invalid("action", "Use accept, duplicate or decline.", "Bruk accept, duplicate eller decline.")
	}
	if _, err = c.DB.Exec(`UPDATE issues SET triaged_at=? WHERE id=?`, now, id); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`INSERT INTO activity(issue,actor,kind,field,old_value,new_value,at) VALUES(?,?,'triaged','',?,?,?)`, id, c.User.ID, "", in.Action, now); err != nil {
		return nil, err
	}
	if err = c.Audit("triage", "issue", id, "Triaged "+keyOf(c.DB, id)+": "+in.Action, request(c)); err != nil {
		return nil, err
	}
	return visibleDetail(c, id)
}
