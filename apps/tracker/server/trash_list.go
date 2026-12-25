package main

import (
	"database/sql"
	"fmt"
	"net/http"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// The trash (E4, screen 32): deleted issues of the projects the caller sees, newest first. Restoring
// is POST /api/issues/{id}/restore; deleting for good is an administrator's.

var trashRule = &listRule{filters: map[string][]string{"project": nil}, valid: map[string]func(string) bool{"project": projectValue}}

type TrashRow struct {
	ID         int64  `json:"id"`
	Key        string `json:"key"`
	ProjectKey string `json:"projectKey"`
	Type       string `json:"type"`
	Title      string `json:"title"`
	StatusName string `json:"statusName"`
	DeletedAt  Moment `json:"deletedAt"`
	DeletedBy  string `json:"deletedBy"`
	Archived   bool   `json:"archived"` // of the project: the issue can be neither restored nor deleted for good
}

func (s *Server) listTrash(c *Ctx) (any, error) {
	l := &klar.List{
		Columns: `i.id,p.key||'-'||i.number,p.key,i.type,i.title,COALESCE(w.name,i.status),i.deleted_at,COALESCE(u.name,''),p.archived`,
		From:    `issues i JOIN projects p ON p.id=i.project LEFT JOIN workflow_statuses w ON w.project=i.project AND w.key=i.status LEFT JOIN users u ON u.id=i.deleted_by`,
		Sorts:   map[string]string{"key": issueSorts["key"], "title": issueSorts["title"], "deleted": "i.deleted_at", "by": "u.name COLLATE NOCASE"},
		Sort:    "deleted", Desc: true, Key: "i.id", PageSize: listPageSize,
	}
	w := &where{}
	w.add(`i.deleted_at<>''`)
	w.scopeProjects(c, "p")
	w.in("p.key", csv(c, "project"))
	w.into(l)
	l.Search(c.Param("q"), "i.title", "p.key||'-'||i.number")
	return c.Page(l, func(rows *sql.Rows) (any, error) {
		var r TrashRow
		err := rows.Scan(&r.ID, &r.Key, &r.ProjectKey, &r.Type, &r.Title, &r.StatusName, &r.DeletedAt, &r.DeletedBy, &r.Archived)
		return r, err
	})
}

// purgeIssue is DELETE /api/trash/{id}: the row and all that hangs on it goes. Only an issue that is in
// the trash; an epic waits until no issue points at it, deleted ones included.
func (s *Server) purgeIssue(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	if _, err = loadTrashed(c, id); err != nil {
		return nil, err
	}
	rec, err := loadIssue(c.DB, id)
	if err != nil {
		return nil, err
	}
	if err = requireWritable(c, rec.Project); err != nil {
		return nil, err
	}
	var children int
	if err = c.DB.QueryRow(`SELECT count(*) FROM issues WHERE parent=?`, id).Scan(&children); err != nil {
		return nil, err
	}
	if children > 0 {
		return nil, c.Fail(409, "hasChildren", fmt.Sprintf("%s still has %d child issue(s), some perhaps in the trash. Delete them for good first.", rec.key(), children),
			fmt.Sprintf("%s har fortsatt %d underordnede sak(er), kanskje noen i papirkurven. Slett dem for godt først.", rec.key(), children))
	}
	if _, err = c.DB.Exec(`DELETE FROM issues WHERE id=?`, id); err != nil {
		return nil, err
	}
	if err = c.Audit("purge", "issue", id, "Deleted for good "+rec.key()+" "+rec.Title, request(c)); err != nil {
		return nil, err
	}
	c.Status = http.StatusNoContent
	return nil, nil
}
