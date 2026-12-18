package klar

import (
	"database/sql"
	"errors"
	"fmt"
	"net/http"
	"strings"
	"unicode/utf8"
)

const commentsSchema = `
CREATE TABLE IF NOT EXISTS klar_comments(
  id INTEGER PRIMARY KEY,
  tenant_id INTEGER NOT NULL DEFAULT 0,
  entity TEXT NOT NULL,
  entity_id TEXT NOT NULL,
  parent_id INTEGER,
  user_id INTEGER NOT NULL,
  author_name TEXT NOT NULL,
  body TEXT NOT NULL,
  edited_at TEXT,
  deleted_at TEXT,
  created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS klar_comments_entity ON klar_comments(tenant_id, entity, entity_id, created_at, id);
`

const maxCommentRunes = 10000

// Comment is one entry in a record's threaded discussion. Soft-deleted comments
// keep their thread position with Deleted=true and an empty Body.
type Comment struct {
	ID         int64   `json:"id"`
	Entity     string  `json:"entity"`
	EntityID   string  `json:"entityId"`
	ParentID   *int64  `json:"parentId,omitempty"`
	UserID     int64   `json:"userId"`
	AuthorName string  `json:"authorName"`
	Body       string  `json:"body"`
	EditedAt   *string `json:"editedAt,omitempty"`
	DeletedAt  *string `json:"deletedAt,omitempty"`
	Deleted    bool    `json:"deleted"`
	CreatedAt  string  `json:"createdAt"`
}

// EnableComments creates klar_comments and registers tenant-scoped, audited
// threaded comment routes:
//   - GET /api/comments/{entity}/{id}
//   - POST /api/comments/{entity}/{id}
//   - PATCH /api/comments/{id} (author only)
//   - DELETE /api/comments/{id} (soft-delete by author or moderatePerm)
func (a *App[U]) EnableComments(readPerm, writePerm, moderatePerm string) error {
	if readPerm == "" || writePerm == "" {
		return fmt.Errorf("klar: EnableComments requires readPerm and writePerm")
	}
	if _, err := a.db.Exec(commentsSchema); err != nil {
		return err
	}

	a.Route("GET /api/comments/{entity}/{id}", readPerm, func(c *Ctx[U]) (any, error) {
		entity := c.R.PathValue("entity")
		entityID := c.R.PathValue("id")
		if _, err := auditID(entityID); err != nil {
			return nil, c.NotFound()
		}
		rows, err := c.DB.Query(
			`SELECT id, entity, entity_id, parent_id, user_id, author_name, body, edited_at, deleted_at, created_at
			 FROM klar_comments
			 WHERE tenant_id = ? AND entity = ? AND entity_id = ?
			 ORDER BY created_at ASC, id ASC
			 LIMIT 500`,
			c.Tenant(), entity, entityID,
		)
		if err != nil {
			return nil, err
		}
		defer rows.Close()

		items := []Comment{}
		for rows.Next() {
			cm, err := scanComment(rows)
			if err != nil {
				return nil, err
			}
			items = append(items, cm)
		}
		if err := rows.Err(); err != nil {
			return nil, err
		}
		return map[string]any{"items": items}, nil
	})

	a.Route("POST /api/comments/{entity}/{id}", writePerm, func(c *Ctx[U]) (any, error) {
		entity := c.R.PathValue("entity")
		entityID := c.R.PathValue("id")
		if _, err := auditID(entityID); err != nil {
			return nil, c.NotFound()
		}
		var in struct {
			Body     string `json:"body"`
			ParentID *int64 `json:"parentId"`
		}
		if err := c.Decode(&in); err != nil {
			return nil, err
		}
		f := c.Fields()
		body := strings.TrimSpace(in.Body)
		if body == "" {
			f.Add("body", "Enter a comment.", "Skriv en kommentar.")
		} else if utf8.RuneCountInString(body) > maxCommentRunes {
			f.Add("body", "Comment must be at most 10 000 characters.", "Kommentaren kan være høyst 10 000 tegn.")
		}
		if in.ParentID != nil {
			if *in.ParentID <= 0 {
				f.Add("parentId", "Unknown parent comment.", "Ukjent overordnet kommentar.")
			} else {
				var exists int
				err := c.DB.QueryRow(
					`SELECT count(*) FROM klar_comments WHERE id = ? AND tenant_id = ? AND entity = ? AND entity_id = ?`,
					*in.ParentID, c.Tenant(), entity, entityID,
				).Scan(&exists)
				if err != nil {
					return nil, err
				}
				if exists == 0 {
					f.Add("parentId", "Unknown parent comment.", "Ukjent overordnet kommentar.")
				}
			}
		}
		if err := f.Err(); err != nil {
			return nil, err
		}

		now := stamp(c.Now())
		authorName := c.User.AuditName()
		var parentArg any
		if in.ParentID != nil {
			parentArg = *in.ParentID
		}
		res, err := c.DB.Exec(
			`INSERT INTO klar_comments(tenant_id, entity, entity_id, parent_id, user_id, author_name, body, created_at)
			 VALUES(?, ?, ?, ?, ?, ?, ?, ?)`,
			c.Tenant(), entity, entityID, parentArg, c.userID, authorName, body, now,
		)
		if err != nil {
			return nil, err
		}
		id, err := res.LastInsertId()
		if err != nil {
			return nil, err
		}
		if err := c.Audit("comment.create", entity, entityID, "Comment added", map[string]any{"commentId": id}); err != nil {
			return nil, err
		}
		c.Status = http.StatusCreated
		return Comment{
			ID:         id,
			Entity:     entity,
			EntityID:   entityID,
			ParentID:   in.ParentID,
			UserID:     c.userID,
			AuthorName: authorName,
			Body:       body,
			CreatedAt:  now,
		}, nil
	})

	a.Route("PATCH /api/comments/{id}", writePerm, func(c *Ctx[U]) (any, error) {
		id, err := c.PathID("id")
		if err != nil {
			return nil, err
		}
		var in struct {
			Body string `json:"body"`
		}
		if err := c.Decode(&in); err != nil {
			return nil, err
		}
		body := strings.TrimSpace(in.Body)
		if body == "" {
			return nil, c.Invalid("body", "Enter a comment.", "Skriv en kommentar.")
		}
		if utf8.RuneCountInString(body) > maxCommentRunes {
			return nil, c.Invalid("body", "Comment must be at most 10 000 characters.", "Kommentaren kan være høyst 10 000 tegn.")
		}

		cm, rawBody, err := loadCommentByID(c.DB, c.Tenant(), id)
		if errors.Is(err, sql.ErrNoRows) {
			return nil, c.NotFound()
		}
		if err != nil {
			return nil, err
		}
		if cm.Deleted {
			return nil, c.Fail(409, "commentDeleted", "Deleted comments cannot be edited.", "Slettede kommentarer kan ikke redigeres.")
		}
		if cm.UserID != c.userID {
			return nil, c.Fail(403, "forbidden", "Only the author may edit this comment.", "Bare forfatteren kan redigere denne kommentaren.")
		}

		editedAt := stamp(c.Now())
		if _, err := c.DB.Exec(
			`UPDATE klar_comments SET body = ?, edited_at = ? WHERE id = ? AND tenant_id = ?`,
			body, editedAt, id, c.Tenant(),
		); err != nil {
			return nil, err
		}
		if err := c.Audit("comment.edit", cm.Entity, cm.EntityID, "Comment edited", []Change{{Field: "body", From: rawBody, To: body}}); err != nil {
			return nil, err
		}
		cm.Body = body
		cm.EditedAt = &editedAt
		return cm, nil
	})

	a.Route("DELETE /api/comments/{id}", SignedIn, func(c *Ctx[U]) (any, error) {
		id, err := c.PathID("id")
		if err != nil {
			return nil, err
		}
		canWrite := writePerm == SignedIn || writePerm == Anyone || c.User.Can(writePerm)
		canModerate := moderatePerm != "" && c.User.Can(moderatePerm)
		if !canWrite && !canModerate {
			return nil, c.Fail(403, "forbidden", "Your role may not do this.", "Rollen din har ikke lov til dette.")
		}

		cm, _, err := loadCommentByID(c.DB, c.Tenant(), id)
		if errors.Is(err, sql.ErrNoRows) {
			return nil, c.NotFound()
		}
		if err != nil {
			return nil, err
		}
		isAuthor := cm.UserID == c.userID && canWrite
		if !isAuthor && !canModerate {
			return nil, c.Fail(403, "forbidden", "Only the author or a moderator may delete this comment.", "Bare forfatteren eller en moderator kan slette denne kommentaren.")
		}

		now := stamp(c.Now())
		if _, err := c.DB.Exec(
			`UPDATE klar_comments SET deleted_at = ? WHERE id = ? AND tenant_id = ? AND deleted_at IS NULL`,
			now, id, c.Tenant(),
		); err != nil {
			return nil, err
		}
		if err := c.Audit("comment.delete", cm.Entity, cm.EntityID, "Comment deleted", map[string]any{"commentId": id}); err != nil {
			return nil, err
		}
		c.Status = http.StatusNoContent
		return nil, nil
	})

	return nil
}

func scanComment(rows *sql.Rows) (Comment, error) {
	var (
		cm        Comment
		parentID  sql.NullInt64
		editedAt  sql.NullString
		deletedAt sql.NullString
	)
	if err := rows.Scan(&cm.ID, &cm.Entity, &cm.EntityID, &parentID, &cm.UserID, &cm.AuthorName, &cm.Body, &editedAt, &deletedAt, &cm.CreatedAt); err != nil {
		return Comment{}, err
	}
	if parentID.Valid {
		v := parentID.Int64
		cm.ParentID = &v
	}
	if editedAt.Valid {
		v := editedAt.String
		cm.EditedAt = &v
	}
	if deletedAt.Valid {
		v := deletedAt.String
		cm.DeletedAt = &v
		cm.Deleted = true
		cm.Body = ""
	}
	return cm, nil
}

func loadCommentByID(db DB, tenantID, id int64) (Comment, string, error) {
	var (
		cm        Comment
		parentID  sql.NullInt64
		editedAt  sql.NullString
		deletedAt sql.NullString
		rawBody   string
	)
	err := db.QueryRow(
		`SELECT id, entity, entity_id, parent_id, user_id, author_name, body, edited_at, deleted_at, created_at
		 FROM klar_comments
		 WHERE id = ? AND tenant_id = ?`,
		id, tenantID,
	).Scan(&cm.ID, &cm.Entity, &cm.EntityID, &parentID, &cm.UserID, &cm.AuthorName, &rawBody, &editedAt, &deletedAt, &cm.CreatedAt)
	if err != nil {
		return Comment{}, "", err
	}
	cm.Body = rawBody
	if parentID.Valid {
		v := parentID.Int64
		cm.ParentID = &v
	}
	if editedAt.Valid {
		v := editedAt.String
		cm.EditedAt = &v
	}
	if deletedAt.Valid {
		v := deletedAt.String
		cm.DeletedAt = &v
		cm.Deleted = true
		cm.Body = ""
	}
	return cm, rawBody, nil
}
