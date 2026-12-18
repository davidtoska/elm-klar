package klar

import (
	"database/sql"
	"encoding/json"
	"fmt"
	"strconv"
)

// HistoryEntry is one audit trail event for a record, with any structured
// field-by-field changes parsed from klar_audit.detail.
type HistoryEntry struct {
	ID       int64    `json:"id"`
	At       string   `json:"at"`
	UserID   *int64   `json:"userId,omitempty"`
	UserName string   `json:"userName"`
	Action   string   `json:"action"`
	Summary  string   `json:"summary"`
	Changes  []Change `json:"changes"`
}

const (
	defaultHistoryLimit = 50
	maxHistoryLimit     = 500
)

// ReadHistory reads audit history entries for one record from klar_audit, newest
// first. When tenantID > 0, only rows belonging to that tenant are returned.
func ReadHistory(db DB, tenantID int64, entity string, id any, limit int) ([]HistoryEntry, error) {
	normID, err := auditID(id)
	if err != nil {
		return nil, err
	}
	if limit <= 0 {
		limit = defaultHistoryLimit
	}
	if limit > maxHistoryLimit {
		limit = maxHistoryLimit
	}

	var rows *sql.Rows
	if tenantID > 0 {
		rows, err = db.Query(
			`SELECT id, at, user_id, user_name, action, summary, detail
			 FROM klar_audit
			 WHERE entity = ? AND entity_id = ? AND tenant_id = ?
			 ORDER BY at DESC, id DESC
			 LIMIT ?`,
			entity, normID, tenantID, limit,
		)
	} else {
		rows, err = db.Query(
			`SELECT id, at, user_id, user_name, action, summary, detail
			 FROM klar_audit
			 WHERE entity = ? AND entity_id = ?
			 ORDER BY at DESC, id DESC
			 LIMIT ?`,
			entity, normID, limit,
		)
	}
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	entries := []HistoryEntry{}
	for rows.Next() {
		var (
			e      HistoryEntry
			userID sql.NullInt64
			detail string
		)
		if err := rows.Scan(&e.ID, &e.At, &userID, &e.UserName, &e.Action, &e.Summary, &detail); err != nil {
			return nil, err
		}
		if userID.Valid {
			v := userID.Int64
			e.UserID = &v
		}
		e.Changes = parseAuditChanges(detail)
		entries = append(entries, e)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return entries, nil
}

func parseAuditChanges(detail string) []Change {
	if detail == "" || detail == "{}" {
		return []Change{}
	}
	var payload struct {
		Changes []Change `json:"changes"`
	}
	if err := json.Unmarshal([]byte(detail), &payload); err != nil || len(payload.Changes) == 0 {
		return []Change{}
	}
	return payload.Changes
}

// EnableHistory registers GET /api/history/{entity}/{id}, returning structured
// field-by-field history entries from klar_audit scoped to the caller's tenant.
// readPermission maps an entity name to the permission required to view its
// history; returning "" hides the entity (404).
func (a *App[U]) EnableHistory(readPermission func(entity string) string) error {
	if readPermission == nil {
		return fmt.Errorf("klar: EnableHistory requires a readPermission function")
	}
	a.Route("GET /api/history/{entity}/{id}", SignedIn, func(c *Ctx[U]) (any, error) {
		entity := c.R.PathValue("entity")
		rawID := c.R.PathValue("id")
		perm := readPermission(entity)
		if perm == "" {
			return nil, c.NotFound()
		}
		if perm != SignedIn && perm != Anyone && perm != Public {
			if err := c.Require(perm); err != nil {
				return nil, err
			}
		}
		if _, err := auditID(rawID); err != nil {
			return nil, c.NotFound()
		}
		limit := defaultHistoryLimit
		if v := c.Param("limit"); v != "" {
			n, err := strconv.Atoi(v)
			if err != nil || n < 1 || n > maxHistoryLimit {
				return nil, c.Invalid("limit", fmt.Sprintf("Must be 1 to %d.", maxHistoryLimit), fmt.Sprintf("Må være 1 til %d.", maxHistoryLimit))
			}
			limit = n
		}
		entries, err := ReadHistory(c.DB, c.Tenant(), entity, rawID, limit)
		if err != nil {
			return nil, err
		}
		return map[string]any{"items": entries}, nil
	})
	return nil
}
