package klar

import (
	"errors"
	"fmt"
	"reflect"
	"strconv"
	"strings"
)

const changesSchema = `
CREATE TABLE IF NOT EXISTS klar_changes(
  seq INTEGER PRIMARY KEY AUTOINCREMENT,
  tenant_id INTEGER NOT NULL DEFAULT 0,
  entity TEXT NOT NULL,
  entity_id TEXT NOT NULL,
  action TEXT NOT NULL,
  summary TEXT NOT NULL DEFAULT '',
  actor TEXT NOT NULL DEFAULT '',
  at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS klar_changes_tenant_seq ON klar_changes(tenant_id, seq);
`

// ChangeEvent is one entry in the tenant-scoped live changes feed (GET /api/changes).
type ChangeEvent struct {
	Seq      int64  `json:"seq"`
	Entity   string `json:"entity"`
	EntityID string `json:"entityId"`
	Action   string `json:"action"`
	Summary  string `json:"summary"`
	Actor    string `json:"actor"`
	At       string `json:"at"`
}

const (
	maxChangeEntities = 50
	maxChangeScanRows = 2000
)

// EnableChanges creates the klar_changes table and registers GET /api/changes for
// signed-in users, strictly scoped to Ctx.Tenant.
//
// Note: EnableChanges exposes all tenant change summaries to any signed-in user in
// that tenant. When different entity types require distinct read permissions, use
// EnableChangesGuarded instead.
func (a *App[U]) EnableChanges() error {
	return a.enableChanges(nil)
}

// EnableChangesGuarded creates the klar_changes table and registers GET /api/changes
// for signed-in users, scoped to Ctx.Tenant and filtered per entity with canRead.
// Both the optional entity query parameter and returned change rows are filtered so
// a caller only receives events for entities where canRead(c, entity) returns true.
func (a *App[U]) EnableChangesGuarded(canRead func(c *Ctx[U], entity string) bool) error {
	if canRead == nil {
		return errors.New("klar: EnableChangesGuarded requires a non-nil canRead predicate")
	}
	return a.enableChanges(canRead)
}

func (a *App[U]) enableChanges(canRead func(c *Ctx[U], entity string) bool) error {
	if _, err := a.db.Exec(changesSchema); err != nil {
		return err
	}
	a.Route("GET /api/changes", SignedIn, func(c *Ctx[U]) (any, error) {
		return a.listChanges(c, canRead)
	})
	return nil
}

// EmitChange appends a change event to klar_changes inside Ctx.DB (participating in the
// active request or App.Run transaction), scoped to Ctx.Tenant, and returns its sequence
// number.
func (c *Ctx[U]) EmitChange(entity string, id any, action, summary string) (int64, error) {
	entity = strings.TrimSpace(entity)
	action = strings.TrimSpace(action)
	if entity == "" {
		return 0, errors.New("klar: EmitChange entity is empty")
	}
	if action == "" {
		return 0, errors.New("klar: EmitChange action is empty")
	}
	entityID, err := formatChangeID(id)
	if err != nil {
		return 0, err
	}
	actor := c.system
	if c.signedIn {
		actor = c.User.AuditName()
	}
	res, err := c.DB.Exec(`
		INSERT INTO klar_changes(tenant_id, entity, entity_id, action, summary, actor, at)
		VALUES(?, ?, ?, ?, ?, ?, ?)`,
		c.Tenant(), entity, entityID, action, summary, actor, stamp(c.Now()),
	)
	if err != nil {
		return 0, err
	}
	return res.LastInsertId()
}

func (a *App[U]) listChanges(c *Ctx[U], canRead func(c *Ctx[U], entity string) bool) (any, error) {
	var since int64
	if v := c.Param("since"); v != "" {
		n, err := strconv.ParseInt(v, 10, 64)
		if err != nil || n < 0 {
			c.badParam("since", "Must be 0 or more.", "Må være 0 eller mer.")
		} else {
			since = n
		}
	}
	entities, _ := c.Values("entity")
	if len(entities) > maxChangeEntities {
		c.badParam("entity", "At most 50 entities may be requested.", "Høyst 50 entiteter kan forespørres.")
	}
	limit := 100
	if v := c.Param("limit"); v != "" {
		n, err := strconv.Atoi(v)
		if err != nil || n < 1 || n > 500 {
			c.badParam("limit", "Must be 1 to 500.", "Må være 1 til 500.")
		} else {
			limit = n
		}
	}
	if c.params != nil {
		return nil, c.params.Err()
	}

	var allowedCache map[string]bool
	entityAllowed := func(entity string) bool {
		if canRead == nil {
			return true
		}
		if allowedCache == nil {
			allowedCache = make(map[string]bool)
		}
		if ok, cached := allowedCache[entity]; cached {
			return ok
		}
		ok := canRead(c, entity)
		allowedCache[entity] = ok
		return ok
	}

	var filterEntities []string
	if len(entities) > 0 {
		seen := make(map[string]bool, len(entities))
		for _, e := range entities {
			if seen[e] {
				continue
			}
			seen[e] = true
			if entityAllowed(e) {
				filterEntities = append(filterEntities, e)
			}
		}
		if len(filterEntities) == 0 {
			return map[string]any{
				"items":   []ChangeEvent{},
				"cursor":  since,
				"hasMore": false,
			}, nil
		}
	}

	items := []ChangeEvent{}
	cursor := since
	hasMore := false
	scanned := 0
	batchSize := limit + 1

	for {
		query := `SELECT seq, entity, entity_id, action, summary, actor, at FROM klar_changes WHERE tenant_id = ? AND seq > ?`
		args := []any{c.Tenant(), cursor}
		if len(filterEntities) > 0 {
			query += ` AND entity IN (` + strings.TrimSuffix(strings.Repeat("?,", len(filterEntities)), ",") + `)`
			for _, e := range filterEntities {
				args = append(args, e)
			}
		}
		query += ` ORDER BY seq ASC LIMIT ?`
		args = append(args, batchSize)

		rows, err := c.DB.Query(query, args...)
		if err != nil {
			return nil, err
		}
		batchCount := 0
		stopped := false
		for rows.Next() {
			var ev ChangeEvent
			if err := rows.Scan(&ev.Seq, &ev.Entity, &ev.EntityID, &ev.Action, &ev.Summary, &ev.Actor, &ev.At); err != nil {
				rows.Close()
				return nil, err
			}
			batchCount++
			scanned++
			if !entityAllowed(ev.Entity) {
				cursor = ev.Seq
				continue
			}
			if len(items) >= limit {
				hasMore = true
				stopped = true
				break
			}
			items = append(items, ev)
			cursor = ev.Seq
		}
		if err := rows.Err(); err != nil {
			rows.Close()
			return nil, err
		}
		rows.Close()

		if stopped || batchCount < batchSize {
			break
		}
		if scanned >= maxChangeScanRows {
			hasMore = true
			break
		}
	}

	return map[string]any{
		"items":   items,
		"cursor":  cursor,
		"hasMore": hasMore,
	}, nil
}

func formatChangeID(id any) (string, error) {
	if id == nil {
		return "", nil
	}
	v := reflect.ValueOf(id)
	switch v.Kind() {
	case reflect.Int, reflect.Int8, reflect.Int16, reflect.Int32, reflect.Int64:
		return strconv.FormatInt(v.Int(), 10), nil
	case reflect.Uint, reflect.Uint8, reflect.Uint16, reflect.Uint32, reflect.Uint64, reflect.Uintptr:
		return strconv.FormatUint(v.Uint(), 10), nil
	case reflect.String:
		return v.String(), nil
	}
	return "", fmt.Errorf("klar: EmitChange takes an integer, string, or nil as id, got %T", id)
}
