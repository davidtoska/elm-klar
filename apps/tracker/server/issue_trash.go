package main

import (
	"database/sql"
	"encoding/json"
	"fmt"
	"net/http"
	"time"
)

// Soft delete, restore and the undo of a bulk operation (plan 5.4, 5.5). A deleted issue keeps its
// row with deleted_at set; every read goes through issueScope, which leaves it out.

const (
	restoreWindow = 60 * time.Second
	undoWindow    = 24 * time.Hour
)

func (s *Server) deleteIssue(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	if err = requireIssueVisible(c, id); err != nil {
		return nil, err
	}
	rec, err := loadIssue(c.DB, id)
	if err != nil {
		return nil, err
	}
	var archived int
	_ = c.DB.QueryRow(`SELECT archived FROM projects WHERE id=?`, rec.Project).Scan(&archived)
	if archived == 1 {
		return nil, c.Fail(409, "projectArchived", "The project is archived. Nothing in it can change.", "Prosjektet er arkivert. Ingenting i det kan endres.")
	}
	var children int
	_ = c.DB.QueryRow(`SELECT count(*) FROM issues WHERE parent=? AND deleted_at=''`, id).Scan(&children)
	if children > 0 {
		p := c.Fail(409, "hasChildren", fmt.Sprintf("%s still has %d child issue(s). Move or delete them first.", rec.key(), children), fmt.Sprintf("%s har fortsatt %d underordnede sak(er). Flytt eller slett dem først.", rec.key(), children))
		p.Fields["id"] = p.Message
		return nil, p
	}
	if _, err = c.DB.Exec(`UPDATE issues SET deleted_at=?,deleted_by=? WHERE id=?`, stamp(c.Now()), c.User.ID, id); err != nil {
		return nil, err
	}
	if err = c.Audit("delete", "issue", id, "Deleted "+rec.key()+" "+rec.Title, request(c)); err != nil {
		return nil, err
	}
	c.Status = http.StatusNoContent
	return nil, nil
}

// trashed describes a deleted issue the caller may look at and restore.
type trashed struct {
	project   int64
	deletedAt string
	deletedBy sql.NullInt64
}

func loadTrashed(c *Ctx, id int64) (*trashed, error) {
	var t trashed
	err := c.DB.QueryRow(`SELECT project,deleted_at,deleted_by FROM issues WHERE id=?`, id).Scan(&t.project, &t.deletedAt, &t.deletedBy)
	if err != nil || t.deletedAt == "" {
		return nil, errMissing
	}
	if err = requireProjectVisible(c, t.project); err != nil {
		return nil, err
	}
	return &t, nil
}

// mayRestore is the rule of the plan: a holder of trash.restore, or the person who deleted it
// within a minute.
func mayRestore(c *Ctx, t *trashed) bool {
	if c.User.Can("trash.restore") {
		return true
	}
	if !t.deletedBy.Valid || t.deletedBy.Int64 != c.User.ID {
		return false
	}
	at, err := time.Parse(time.RFC3339, t.deletedAt)
	return err == nil && c.Now().Sub(at) <= restoreWindow
}

func (s *Server) restoreIssue(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	t, err := loadTrashed(c, id)
	if err != nil {
		return nil, err
	}
	if !mayRestore(c, t) {
		return nil, c.Require("trash.restore")
	}
	// A child does not come back under an epic that is itself deleted.
	var epic string
	if c.DB.QueryRow(`SELECT p.key||'-'||e.number FROM issues i JOIN issues e ON e.id=i.parent JOIN projects p ON p.id=e.project WHERE i.id=? AND e.deleted_at<>''`, id).Scan(&epic) == nil {
		return nil, c.Fail(409, "parentDeleted", "Its epic "+epic+" is deleted too. Restore the epic first.", "Epicen "+epic+" er også slettet. Gjenopprett den først.")
	}
	if _, err = c.DB.Exec(`UPDATE issues SET deleted_at='',deleted_by=NULL WHERE id=?`, id); err != nil {
		return nil, err
	}
	rec, err := loadIssue(c.DB, id)
	if err != nil {
		return nil, err
	}
	if err = c.Audit("restore", "issue", id, "Restored "+rec.key()+" "+rec.Title, request(c)); err != nil {
		return nil, err
	}
	return visibleDetail(c, id)
}

// trashedDetail answers the detail of a deleted issue to a person who may restore it, so the page can
// offer the restore. Anyone else gets the 404 of any missing issue.
func trashedDetail(c *Ctx, id int64) (any, error) {
	t, err := loadTrashed(c, id)
	if err != nil || !mayRestore(c, t) {
		return nil, errMissing
	}
	d, err := issueDetail(c.DB, id)
	if err != nil {
		return nil, err
	}
	d.DescriptionLinked = d.Description
	d.Deleted = true
	return d, nil
}

// ---- undo of a bulk operation ---------------------------------------------------------------------

type undoResult struct {
	Undone      int        `json:"undone"`
	Skipped     []bulkSkip `json:"skipped"`
	OperationID int64      `json:"operationId"`
}

func (s *Server) undoBulk(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var user int64
	var at, action, changesJSON, undoneAt string
	err = c.DB.QueryRow(`SELECT user,at,action,changes,undone_at FROM bulk_ops WHERE id=?`, id).Scan(&user, &at, &action, &changesJSON, &undoneAt)
	if err != nil || user != c.User.ID {
		return nil, c.NotFound()
	}
	if undoneAt != "" {
		return nil, c.Fail(409, "alreadyUndone", "This change was already undone.", "Denne endringen er allerede angret.")
	}
	when, perr := time.Parse(time.RFC3339, at)
	if perr != nil || c.Now().Sub(when) > undoWindow {
		return nil, c.Fail(409, "undoExpired", "This change can no longer be undone.", "Denne endringen kan ikke lenger angres.")
	}
	if action == "delete" {
		if err = c.Require("issue.delete"); err != nil {
			return nil, err
		}
	}
	var list []bulkChange
	if err = json.Unmarshal([]byte(changesJSON), &list); err != nil {
		return nil, err
	}
	res := &undoResult{Skipped: []bulkSkip{}, OperationID: id}
	var skips skipper
	for _, ch := range list {
		if ch.Deleted != "" {
			var now string
			if c.DB.QueryRow(`SELECT deleted_at FROM issues WHERE id=?`, ch.ID).Scan(&now) != nil || now != ch.Deleted {
				skips.add("touched", ch.Key)
				continue
			}
			if _, err = c.DB.Exec(`UPDATE issues SET deleted_at='',deleted_by=NULL WHERE id=?`, ch.ID); err != nil {
				return nil, err
			}
			res.Undone++
			continue
		}
		before, err := loadIssue(c.DB, ch.ID)
		if err != nil || before.Version != ch.VersionAfter {
			skips.add("touched", ch.Key)
			continue
		}
		raw, _ := json.Marshal(ch.Before)
		var p issuePatch
		if err = json.Unmarshal(raw, &p); err != nil {
			return nil, err
		}
		rec := *before
		rec.Labels = append([]string{}, before.Labels...)
		if bad := applyPatch(c, &rec, p, false); len(bad) > 0 {
			skips.add(bulkReason(c.DB, &rec, bad), ch.Key)
			continue
		}
		if err = writeIssueFields(c.DB, c, before, &rec, "undone"); err != nil {
			return nil, err
		}
		res.Undone++
	}
	res.Skipped = skips.list()
	if _, err = c.DB.Exec(`UPDATE bulk_ops SET undone_at=? WHERE id=?`, stamp(c.Now()), id); err != nil {
		return nil, err
	}
	if err = c.Audit("bulk.undo", "issue", 0, fmt.Sprintf("Undid a bulk change of %d issues", res.Undone), map[string]any{"operation": id, "undone": res.Undone, "skipped": res.Skipped}); err != nil {
		return nil, err
	}
	return res, nil
}
