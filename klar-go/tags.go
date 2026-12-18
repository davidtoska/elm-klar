package klar

import (
	"database/sql"
	"errors"
	"fmt"
	"net/http"
	"strings"
	"unicode/utf8"
)

const tagsSchema = `
CREATE TABLE IF NOT EXISTS klar_tags(
  id INTEGER PRIMARY KEY,
  tenant_id INTEGER NOT NULL DEFAULT 0,
  name TEXT NOT NULL,
  color TEXT NOT NULL DEFAULT '',
  UNIQUE(tenant_id, name)
);
CREATE TABLE IF NOT EXISTS klar_entity_tags(
  tenant_id INTEGER NOT NULL DEFAULT 0,
  entity TEXT NOT NULL,
  entity_id TEXT NOT NULL,
  tag_id INTEGER NOT NULL,
  PRIMARY KEY(tenant_id, entity, entity_id, tag_id)
);
CREATE INDEX IF NOT EXISTS klar_entity_tags_tag ON klar_entity_tags(tenant_id, tag_id);
`

// Tag is a tenant-scoped label that can be attached to any entity record.
type Tag struct {
	ID    int64  `json:"id"`
	Name  string `json:"name"`
	Color string `json:"color"`
}

// EnableTags creates klar_tags and klar_entity_tags and registers tenant-scoped,
// audited tag routes:
//   - GET /api/tags
//   - POST /api/tags
//   - DELETE /api/tags/{id}
//   - GET /api/tags/{entity}/{id}
//   - PUT /api/tags/{entity}/{id} (atomically replaces the record's tags)
func (a *App[U]) EnableTags(readPerm, writePerm string) error {
	if readPerm == "" || writePerm == "" {
		return fmt.Errorf("klar: EnableTags requires readPerm and writePerm")
	}
	if _, err := a.db.Exec(tagsSchema); err != nil {
		return err
	}

	a.Route("GET /api/tags", readPerm, func(c *Ctx[U]) (any, error) {
		rows, err := c.DB.Query(
			`SELECT id, name, color FROM klar_tags WHERE tenant_id = ? ORDER BY name ASC, id ASC LIMIT 1000`,
			c.Tenant(),
		)
		if err != nil {
			return nil, err
		}
		defer rows.Close()
		tags := []Tag{}
		for rows.Next() {
			var t Tag
			if err := rows.Scan(&t.ID, &t.Name, &t.Color); err != nil {
				return nil, err
			}
			tags = append(tags, t)
		}
		if err := rows.Err(); err != nil {
			return nil, err
		}
		return map[string]any{"items": tags}, nil
	})

	a.Route("POST /api/tags", writePerm, func(c *Ctx[U]) (any, error) {
		var in struct {
			Name  string `json:"name"`
			Color string `json:"color"`
		}
		if err := c.Decode(&in); err != nil {
			return nil, err
		}
		f := c.Fields()
		name := strings.TrimSpace(in.Name)
		color := strings.TrimSpace(in.Color)
		if name == "" {
			f.Add("name", "Enter a tag name.", "Skriv inn et navn på merkelappen.")
		} else if utf8.RuneCountInString(name) > 60 {
			f.Add("name", "Tag name must be at most 60 characters.", "Navnet på merkelappen kan være høyst 60 tegn.")
		}
		if utf8.RuneCountInString(color) > 32 {
			f.Add("color", "Color must be at most 32 characters.", "Fargen kan være høyst 32 tegn.")
		}
		if err := f.Err(); err != nil {
			return nil, err
		}

		res, err := c.DB.Exec(
			`INSERT INTO klar_tags(tenant_id, name, color) VALUES(?, ?, ?)`,
			c.Tenant(), name, color,
		)
		if err != nil {
			if strings.Contains(strings.ToLower(err.Error()), "unique") {
				return nil, c.Fail(409, "duplicateTag", "A tag with that name already exists.", "En merkelapp med det navnet finnes allerede.")
			}
			return nil, err
		}
		id, err := res.LastInsertId()
		if err != nil {
			return nil, err
		}
		if err := c.Audit("tag.create", "tag", id, "Tag "+name+" created", map[string]any{"name": name, "color": color}); err != nil {
			return nil, err
		}
		c.Status = http.StatusCreated
		return Tag{ID: id, Name: name, Color: color}, nil
	})

	a.Route("DELETE /api/tags/{id}", writePerm, func(c *Ctx[U]) (any, error) {
		id, err := c.PathID("id")
		if err != nil {
			return nil, err
		}
		var name string
		err = c.DB.QueryRow(`SELECT name FROM klar_tags WHERE id = ? AND tenant_id = ?`, id, c.Tenant()).Scan(&name)
		if errors.Is(err, sql.ErrNoRows) {
			return nil, c.NotFound()
		}
		if err != nil {
			return nil, err
		}
		if _, err := c.DB.Exec(`DELETE FROM klar_entity_tags WHERE tenant_id = ? AND tag_id = ?`, c.Tenant(), id); err != nil {
			return nil, err
		}
		if _, err := c.DB.Exec(`DELETE FROM klar_tags WHERE id = ? AND tenant_id = ?`, id, c.Tenant()); err != nil {
			return nil, err
		}
		if err := c.Audit("tag.delete", "tag", id, "Tag "+name+" deleted", nil); err != nil {
			return nil, err
		}
		c.Status = http.StatusNoContent
		return nil, nil
	})

	a.Route("GET /api/tags/{entity}/{id}", readPerm, func(c *Ctx[U]) (any, error) {
		entity := c.R.PathValue("entity")
		entityID := c.R.PathValue("id")
		if _, err := auditID(entityID); err != nil {
			return nil, c.NotFound()
		}
		tags, err := readEntityTags(c.DB, c.Tenant(), entity, entityID)
		if err != nil {
			return nil, err
		}
		return map[string]any{"items": tags}, nil
	})

	a.Route("PUT /api/tags/{entity}/{id}", writePerm, func(c *Ctx[U]) (any, error) {
		entity := c.R.PathValue("entity")
		entityID := c.R.PathValue("id")
		if _, err := auditID(entityID); err != nil {
			return nil, c.NotFound()
		}
		var in struct {
			TagIDs []int64 `json:"tagIds"`
		}
		if err := c.Decode(&in); err != nil {
			return nil, err
		}

		// Deduplicate and verify all requested tags belong to the caller's tenant.
		uniqueIDs := make([]int64, 0, len(in.TagIDs))
		seen := make(map[int64]bool, len(in.TagIDs))
		for _, tid := range in.TagIDs {
			if tid <= 0 {
				return nil, c.Invalid("tagIds", "Unknown tag.", "Ukjent merkelapp.")
			}
			if !seen[tid] {
				seen[tid] = true
				uniqueIDs = append(uniqueIDs, tid)
			}
		}

		for _, tid := range uniqueIDs {
			var count int
			if err := c.DB.QueryRow(`SELECT count(*) FROM klar_tags WHERE id = ? AND tenant_id = ?`, tid, c.Tenant()).Scan(&count); err != nil {
				return nil, err
			}
			if count == 0 {
				return nil, c.Invalid("tagIds", "Unknown tag.", "Ukjent merkelapp.")
			}
		}

		oldTags, err := readEntityTags(c.DB, c.Tenant(), entity, entityID)
		if err != nil {
			return nil, err
		}

		if _, err := c.DB.Exec(
			`DELETE FROM klar_entity_tags WHERE tenant_id = ? AND entity = ? AND entity_id = ?`,
			c.Tenant(), entity, entityID,
		); err != nil {
			return nil, err
		}
		for _, tid := range uniqueIDs {
			if _, err := c.DB.Exec(
				`INSERT INTO klar_entity_tags(tenant_id, entity, entity_id, tag_id) VALUES(?, ?, ?, ?)`,
				c.Tenant(), entity, entityID, tid,
			); err != nil {
				return nil, err
			}
		}

		newTags, err := readEntityTags(c.DB, c.Tenant(), entity, entityID)
		if err != nil {
			return nil, err
		}

		if err := c.Audit("tags.set", entity, entityID, "Tags updated", []Change{{
			Field: "tags",
			From:  tagNames(oldTags),
			To:    tagNames(newTags),
		}}); err != nil {
			return nil, err
		}
		return map[string]any{"items": newTags}, nil
	})

	return nil
}

func readEntityTags(db DB, tenantID int64, entity, entityID string) ([]Tag, error) {
	rows, err := db.Query(
		`SELECT t.id, t.name, t.color
		 FROM klar_entity_tags et
		 JOIN klar_tags t ON t.id = et.tag_id AND t.tenant_id = et.tenant_id
		 WHERE et.tenant_id = ? AND et.entity = ? AND et.entity_id = ?
		 ORDER BY t.name ASC, t.id ASC`,
		tenantID, entity, entityID,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	tags := []Tag{}
	for rows.Next() {
		var t Tag
		if err := rows.Scan(&t.ID, &t.Name, &t.Color); err != nil {
			return nil, err
		}
		tags = append(tags, t)
	}
	return tags, rows.Err()
}

func tagNames(tags []Tag) []string {
	out := make([]string, len(tags))
	for i, t := range tags {
		out[i] = t.Name
	}
	return out
}
